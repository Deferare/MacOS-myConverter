#if os(iOS) && MYCONVERTER_IOS_FFMPEG_BRIDGE
import Darwin
import FFmpegSupport
import Foundation

extension EmbeddedFFmpegBridge {
    struct BridgeExecutionState: Sendable {
        var activeExecutionID: UUID?
        var activeWasCancelled = false
        var didSendCancelSignal = false
        var executionThreadRawValue: UInt?
        var inputWriteDescriptor: Int32 = -1
        var hasInstalledSignalHandler = false
        var pendingExecutionIDs: Set<UUID> = []
        var cancelledExecutionIDs: Set<UUID> = []
    }

    nonisolated static let executionLock = NSLock()
    nonisolated static let stateQueue = DispatchQueue(label: "myconverter.ffmpeg.bridge.state")
    nonisolated(unsafe) static var executionState = BridgeExecutionState()

    nonisolated static func currentExecutionState() -> BridgeExecutionState {
        stateQueue.sync { executionState }
    }

    nonisolated static func updateExecutionState<Result>(
        _ update: (inout BridgeExecutionState) -> Result
    ) -> Result {
        stateQueue.sync {
            update(&executionState)
        }
    }

    nonisolated static func registerPendingExecution(_ executionID: UUID) {
        updateExecutionState { state in
            _ = state.pendingExecutionIDs.insert(executionID)
        }
    }

    nonisolated static func isExecutionCancelled(_ executionID: UUID) -> Bool {
        stateQueue.sync {
            if executionState.activeExecutionID == executionID {
                return executionState.activeWasCancelled
            }
            return executionState.cancelledExecutionIDs.contains(executionID)
        }
    }

    nonisolated static func executionThread(
        from rawValue: UInt?
    ) -> pthread_t? {
        rawValue.flatMap { pthread_t(bitPattern: $0) }
    }

    nonisolated static func hasCustomSIGINTAction() -> Bool {
        var action = sigaction()
        guard sigaction(SIGINT, nil, &action) == 0 else {
            return false
        }
        guard let handler = action.__sigaction_u.__sa_handler else {
            return false
        }
        // SIG_DFL is 0 (nil), SIG_IGN is 1; only send SIGINT when FFmpeg's handler is installed.
        let handlerAddress = unsafeBitCast(handler, to: Int.self)
        return handlerAddress != 0 && handlerAddress != 1
    }

    nonisolated static func resetFFmpegCancellationGlobals() {
        resolveMutableInt32Symbol("received_sigterm")?.pointee = 0
        resolveMutableInt32Symbol("received_nb_signals")?.pointee = 0
    }

    nonisolated static func cancelCurrentCommand() {
        cancelCommand(executionID: nil)
    }

    nonisolated static func cancelCommand(executionID: UUID?) {
        stateQueue.sync {
            if let executionID {
                if executionState.activeExecutionID == executionID {
                    executionState.activeWasCancelled = true
                } else {
                    if executionState.pendingExecutionIDs.contains(executionID) {
                        executionState.cancelledExecutionIDs.insert(executionID)
                    }
                    return
                }
            } else {
                guard executionState.activeExecutionID != nil else { return }
                executionState.activeWasCancelled = true
            }

            // Directly trip FFmpeg's cancellation flags when resolvable so both `transcode()`
            // and `decode_interrupt_cb()` abort immediately without risking `exit(123)`.
            if let receivedSigterm = resolveMutableInt32Symbol("received_sigterm") {
                receivedSigterm.pointee = SIGINT
            }
            if let receivedNbSignals = resolveMutableInt32Symbol("received_nb_signals") {
                if receivedNbSignals.pointee < 2 {
                    receivedNbSignals.pointee = 2
                }
            }

            let inputWriteDescriptor = executionState.inputWriteDescriptor
            if inputWriteDescriptor >= 0 {
                let bytes = Array("q\n".utf8)
                _ = bytes.withUnsafeBytes { buffer in
                    write(inputWriteDescriptor, buffer.baseAddress, buffer.count)
                }
            }

            // Send SIGINT at most once per execution (repeating > 3 times triggers FFmpeg's hard `exit(123)`).
            // Check live `sigaction` because `ffmpeg_main()` installs `sigterm_handler` internally even when
            // `dlsym("term_init")` returns nil on statically linked iOS builds.
            if !executionState.didSendCancelSignal,
               (executionState.hasInstalledSignalHandler || hasCustomSIGINTAction()),
               let thread = executionThread(from: executionState.executionThreadRawValue) {
                executionState.didSendCancelSignal = true
                pthread_kill(thread, SIGINT)
            }
        }
    }
}
// MARK: - SymbolResolution

extension EmbeddedFFmpegBridge {
    typealias CVoidFunction = @convention(c) () -> Void

    nonisolated private static func resolveRawSymbol(_ name: String) -> UnsafeMutableRawPointer? {
        if let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) {
            return symbol
        }
        // RTLD_MAIN_ONLY (-5 on Darwin) as fallback for statically linked symbols in the main executable.
        return dlsym(UnsafeMutableRawPointer(bitPattern: -5), name)
    }

    nonisolated static func resolveMutableInt32Symbol(_ name: String) -> UnsafeMutablePointer<Int32>? {
        guard let symbol = resolveRawSymbol(name) else {
            return nil
        }
        return symbol.assumingMemoryBound(to: Int32.self)
    }

    nonisolated static func resolveVoidFunction(_ name: String) -> CVoidFunction? {
        guard let symbol = resolveRawSymbol(name) else {
            return nil
        }
        return unsafeBitCast(symbol, to: CVoidFunction.self)
    }
}
// MARK: - OutputLines

extension EmbeddedFFmpegBridge {
    nonisolated static let maximumRetainedOutputBytes = 262_144
    nonisolated static let maximumLineBufferBytes = 65_536

    nonisolated static func appendBounded(
        _ buffer: inout Data,
        chunk: Data,
        maximumBytes: Int
    ) {
        guard maximumBytes > 0 else {
            buffer.removeAll(keepingCapacity: true)
            return
        }

        if chunk.count >= maximumBytes {
            buffer = Data(chunk.suffix(maximumBytes))
            return
        }

        buffer.append(chunk)
        let overflow = buffer.count - maximumBytes
        if overflow > 0 {
            buffer.removeSubrange(buffer.startIndex..<(buffer.startIndex + overflow))
        }
    }

    nonisolated static func consumeCompleteLines(from buffer: inout Data) -> [String] {
        var lines: [String] = []
        let lineFeed: UInt8 = 0x0A
        let carriageReturn: UInt8 = 0x0D
        var lineStart = buffer.startIndex

        while let delimiterIndex = buffer[lineStart...].firstIndex(where: { $0 == lineFeed || $0 == carriageReturn }) {
            let lineData = buffer[lineStart..<delimiterIndex]
            let text = String(decoding: lineData, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                lines.append(text)
            }
            lineStart = buffer.index(after: delimiterIndex)
        }

        if lineStart > buffer.startIndex {
            buffer.removeSubrange(buffer.startIndex..<lineStart)
        }

        return lines
    }
}
#endif
