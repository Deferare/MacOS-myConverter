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
                process.qualityOfService = .userInitiated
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
                    var lines = OutputStreamBufferUtilities.consumeCompleteLines(from: &lineBuffer)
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

                    if cancellationController.wasCancelled {
                        return .cancelled
                    }

                    let trailingLines = drainTrailingLines(&current.stdoutLineBuffer)
                        + drainTrailingLines(&current.stderrLineBuffer)
                    let retainedData = if current.terminationStatus == 0 {
                        current.stdoutAccumulated.isEmpty
                            ? current.stderrAccumulated
                            : current.stdoutAccumulated
                    } else {
                        current.stderrAccumulated.isEmpty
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

                let makeReadabilityHandler: (_ isStdout: Bool) -> @Sendable (FileHandle) -> Void = { isStdout in
                    { handle in
                        let data = handle.availableData
                        if data.isEmpty {
                            handle.readabilityHandler = nil
                            let outcome = state.withLock { current -> CompletionOutcome in
                                if isStdout {
                                    guard !current.didFinishStdout else { return .none }
                                    current.didFinishStdout = true
                                } else {
                                    guard !current.didFinishStderr else { return .none }
                                    current.didFinishStderr = true
                                }
                                return finishIfReadyLocked(&current)
                            }
                            deliverOutcome(outcome)
                            return
                        }

                        let lines = state.withLock { current -> [String] in
                            guard !current.didResume, !cancellationController.wasCancelled else { return [] }
                            if isStdout {
                                OutputStreamBufferUtilities.appendBounded(
                                    &current.stdoutAccumulated,
                                    chunk: data,
                                    maximumBytes: maximumRetainedOutputBytes
                                )
                                guard outputLineHandler != nil else { return [] }
                                OutputStreamBufferUtilities.appendBounded(
                                    &current.stdoutLineBuffer,
                                    chunk: data,
                                    maximumBytes: maximumLineBufferBytes
                                )
                                return OutputStreamBufferUtilities.consumeCompleteLines(from: &current.stdoutLineBuffer)
                            } else {
                                OutputStreamBufferUtilities.appendBounded(
                                    &current.stderrAccumulated,
                                    chunk: data,
                                    maximumBytes: maximumRetainedOutputBytes
                                )
                                guard outputLineHandler != nil else { return [] }
                                OutputStreamBufferUtilities.appendBounded(
                                    &current.stderrLineBuffer,
                                    chunk: data,
                                    maximumBytes: maximumLineBufferBytes
                                )
                                return OutputStreamBufferUtilities.consumeCompleteLines(from: &current.stderrLineBuffer)
                            }
                        }
                        if let outputLineHandler {
                            for line in lines {
                                outputLineHandler(line)
                            }
                        }
                    }
                }

                stdoutReadHandle.readabilityHandler = makeReadabilityHandler(true)
                stderrReadHandle.readabilityHandler = makeReadabilityHandler(false)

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
}
#endif
