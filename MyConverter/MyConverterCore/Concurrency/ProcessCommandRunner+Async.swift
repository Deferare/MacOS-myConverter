#if os(macOS)
import Foundation
import Synchronization

extension ProcessCommandRunner {
    nonisolated private static let maximumLineBufferBytes = 65_536

    private struct AsyncOutputBufferState: Sendable {
        var stdoutAccumulated = Data()
        var stderrAccumulated = Data()
        var stdoutLineBuffer = Data()
        var stderrLineBuffer = Data()
        var terminationStatus: Int32 = -1
        var didFinishStdout = false
        var didFinishStderr = false
        var didTerminate = false
        var didResume = false
    }

    private enum CompletionOutcome: Sendable {
        case none
        case cancelled
        case completed(terminationStatus: Int32, output: String, trailingLines: [String])
    }

    nonisolated static func runCommand(
        path: String,
        arguments: [String],
        maximumRetainedOutputBytes: Int = 262_144,
        outputLineHandler: (@Sendable (String) -> Void)? = nil
    ) async throws -> (terminationStatus: Int32, output: String) {
        try Task.checkCancellation()
        let cancellationController = ProcessCancellationController()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<(Int32, String), Error>) in
                let process = Process()
                process.executableURL = URL(filePath: path, directoryHint: .notDirectory)
                process.arguments = arguments
                process.standardInput = FileHandle.nullDevice

                guard cancellationController.registerProcessIfNotCancelled(process) else {
                    continuation.resume(throwing: CancellationError())
                    return
                }

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe
                let stdoutReadHandle = stdoutPipe.fileHandleForReading
                let stdoutWriteHandle = stdoutPipe.fileHandleForWriting
                let stderrReadHandle = stderrPipe.fileHandleForReading
                let stderrWriteHandle = stderrPipe.fileHandleForWriting
                let state = Mutex(AsyncOutputBufferState())

                let drainTrailingLines: @Sendable (inout Data) -> [String] = { lineBuffer in
                    guard outputLineHandler != nil else { return [] }
                    var lines = consumeCompleteLines(from: &lineBuffer)
                    if !lineBuffer.isEmpty {
                        let trailingLine = String(decoding: lineBuffer, as: UTF8.self)
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trailingLine.isEmpty {
                            lines.append(trailingLine)
                        }
                        lineBuffer.removeAll(keepingCapacity: false)
                    }
                    return lines
                }

                let finishIfReadyLocked: @Sendable (inout AsyncOutputBufferState) -> CompletionOutcome = { current in
                    guard current.didFinishStdout,
                          current.didFinishStderr,
                          current.didTerminate,
                          !current.didResume else {
                        return .none
                    }
                    current.didResume = true

                    let wasCancelled = cancellationController.wasCancelled
                    if wasCancelled {
                        return .cancelled
                    }

                    let trailingLines = drainTrailingLines(&current.stdoutLineBuffer)
                        + drainTrailingLines(&current.stderrLineBuffer)
                    let retainedData: Data
                    if current.terminationStatus == 0 {
                        retainedData = current.stdoutAccumulated.isEmpty
                            ? current.stderrAccumulated
                            : current.stdoutAccumulated
                    } else {
                        retainedData = current.stderrAccumulated.isEmpty
                            ? current.stdoutAccumulated
                            : current.stderrAccumulated
                    }
                    let output = String(decoding: retainedData, as: UTF8.self)
                    return .completed(
                        terminationStatus: current.terminationStatus,
                        output: output,
                        trailingLines: trailingLines
                    )
                }

                let deliverOutcome: @Sendable (CompletionOutcome) -> Void = { outcome in
                    switch outcome {
                    case .none:
                        return
                    case .cancelled:
                        stdoutReadHandle.readabilityHandler = nil
                        stderrReadHandle.readabilityHandler = nil
                        process.terminationHandler = nil
                        try? stdoutReadHandle.close()
                        try? stderrReadHandle.close()
                        cancellationController.clearProcess()
                        continuation.resume(throwing: CancellationError())
                    case let .completed(terminationStatus, output, trailingLines):
                        stdoutReadHandle.readabilityHandler = nil
                        stderrReadHandle.readabilityHandler = nil
                        process.terminationHandler = nil
                        if let outputLineHandler {
                            for line in trailingLines {
                                outputLineHandler(line)
                            }
                        }
                        try? stdoutReadHandle.close()
                        try? stderrReadHandle.close()
                        cancellationController.clearProcess()
                        continuation.resume(returning: (terminationStatus, output))
                    }
                }

                stdoutReadHandle.readabilityHandler = { handle in
                    let data = handle.availableData
                    if data.isEmpty {
                        handle.readabilityHandler = nil
                        let outcome = state.withLock { current -> CompletionOutcome in
                            guard !current.didFinishStdout else { return .none }
                            current.didFinishStdout = true
                            return finishIfReadyLocked(&current)
                        }
                        deliverOutcome(outcome)
                        return
                    }

                    let lines = state.withLock { current -> [String] in
                        guard !current.didResume, !cancellationController.wasCancelled else { return [] }
                        appendRetainedOutput(
                            &current.stdoutAccumulated,
                            chunk: data,
                            maximumRetainedOutputBytes: maximumRetainedOutputBytes
                        )
                        guard outputLineHandler != nil else { return [] }
                        appendToLineBuffer(&current.stdoutLineBuffer, chunk: data)
                        return consumeCompleteLines(from: &current.stdoutLineBuffer)
                    }
                    if let outputLineHandler {
                        for line in lines {
                            outputLineHandler(line)
                        }
                    }
                }

                stderrReadHandle.readabilityHandler = { handle in
                    let data = handle.availableData
                    if data.isEmpty {
                        handle.readabilityHandler = nil
                        let outcome = state.withLock { current -> CompletionOutcome in
                            guard !current.didFinishStderr else { return .none }
                            current.didFinishStderr = true
                            return finishIfReadyLocked(&current)
                        }
                        deliverOutcome(outcome)
                        return
                    }

                    let lines = state.withLock { current -> [String] in
                        guard !current.didResume, !cancellationController.wasCancelled else { return [] }
                        appendRetainedOutput(
                            &current.stderrAccumulated,
                            chunk: data,
                            maximumRetainedOutputBytes: maximumRetainedOutputBytes
                        )
                        guard outputLineHandler != nil else { return [] }
                        appendToLineBuffer(&current.stderrLineBuffer, chunk: data)
                        return consumeCompleteLines(from: &current.stderrLineBuffer)
                    }
                    if let outputLineHandler {
                        for line in lines {
                            outputLineHandler(line)
                        }
                    }
                }

                process.terminationHandler = { proc in
                    let status = proc.terminationStatus
                    let outcome = state.withLock { current -> CompletionOutcome in
                        guard !current.didTerminate else { return .none }
                        current.terminationStatus = status
                        current.didTerminate = true
                        return finishIfReadyLocked(&current)
                    }
                    deliverOutcome(outcome)
                }

                do {
                    try process.run()
                    try? stdoutWriteHandle.close()
                    try? stderrWriteHandle.close()
                    cancellationController.terminateIfCancelledAfterLaunch()
                } catch {
                    stdoutReadHandle.readabilityHandler = nil
                    stderrReadHandle.readabilityHandler = nil
                    process.terminationHandler = nil
                    try? stdoutWriteHandle.close()
                    try? stderrWriteHandle.close()
                    try? stdoutReadHandle.close()
                    try? stderrReadHandle.close()
                    cancellationController.clearProcess()
                    let shouldResume = state.withLock { current -> Bool in
                        guard !current.didResume else { return false }
                        current.didResume = true
                        return true
                    }
                    if shouldResume {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            cancellationController.terminateIfNeeded()
        }
    }

    nonisolated private static func appendToLineBuffer(
        _ lineBuffer: inout Data,
        chunk: Data
    ) {
        if chunk.count >= maximumLineBufferBytes {
            lineBuffer = Data(chunk.suffix(maximumLineBufferBytes))
            return
        }

        lineBuffer.append(chunk)
        let overflow = lineBuffer.count - maximumLineBufferBytes
        if overflow > 0 {
            lineBuffer.removeSubrange(lineBuffer.startIndex..<(lineBuffer.startIndex + overflow))
        }
    }

    nonisolated private static func appendRetainedOutput(
        _ accumulated: inout Data,
        chunk: Data,
        maximumRetainedOutputBytes: Int
    ) {
        guard maximumRetainedOutputBytes > 0 else {
            accumulated.removeAll(keepingCapacity: true)
            return
        }

        if chunk.count >= maximumRetainedOutputBytes {
            accumulated = Data(chunk.suffix(maximumRetainedOutputBytes))
            return
        }

        accumulated.append(chunk)
        let overflow = accumulated.count - maximumRetainedOutputBytes
        if overflow > 0 {
            accumulated.removeSubrange(accumulated.startIndex..<(accumulated.startIndex + overflow))
        }
    }

    nonisolated private static func consumeCompleteLines(from buffer: inout Data) -> [String] {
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
