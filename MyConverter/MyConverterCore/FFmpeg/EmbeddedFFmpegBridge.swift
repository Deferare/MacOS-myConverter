#if os(iOS) && MYCONVERTER_IOS_FFMPEG_BRIDGE
import Darwin
import FFmpegSupport
import Foundation

extension EmbeddedFFmpegBridge {
    struct BridgeExecutionState: Sendable {
        var activeExecutionID: UUID?
        var activeWasCancelled = false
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

            let inputWriteDescriptor = executionState.inputWriteDescriptor
            if inputWriteDescriptor >= 0 {
                let bytes = Array("q\n".utf8)
                _ = bytes.withUnsafeBytes { buffer in
                    write(inputWriteDescriptor, buffer.baseAddress, buffer.count)
                }
            }

            if executionState.hasInstalledSignalHandler,
               let thread = executionThread(from: executionState.executionThreadRawValue) {
                pthread_kill(thread, SIGINT)
            }
        }
    }
}
// MARK: - SymbolResolution

extension EmbeddedFFmpegBridge {
    typealias CVoidFunction = @convention(c) () -> Void

    nonisolated static func resolveMutableInt32Symbol(_ name: String) -> UnsafeMutablePointer<Int32>? {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else {
            return nil
        }
        return symbol.assumingMemoryBound(to: Int32.self)
    }

    nonisolated static func resolveVoidFunction(_ name: String) -> CVoidFunction? {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else {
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
        let newline: UInt8 = 0x0A
        var lineStart = buffer.startIndex

        while let newlineIndex = buffer[lineStart...].firstIndex(of: newline) {
            let lineData = buffer[lineStart..<newlineIndex]
            let text = String(decoding: lineData, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                lines.append(text)
            }
            lineStart = buffer.index(after: newlineIndex)
        }

        if lineStart > buffer.startIndex {
            buffer.removeSubrange(buffer.startIndex..<lineStart)
        }

        return lines
    }
}
#endif
