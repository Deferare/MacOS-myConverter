#if os(macOS)
import Foundation

extension ProcessCommandRunner {
    nonisolated private static let maximumLineBufferBytes = 65_536

    private final class AsyncOutputBufferState: @unchecked Sendable {
        nonisolated(unsafe) var stdoutAccumulated = Data()
        nonisolated(unsafe) var stderrAccumulated = Data()
        nonisolated(unsafe) var stdoutLineBuffer = Data()
        nonisolated(unsafe) var stderrLineBuffer = Data()
        nonisolated(unsafe) var terminationStatus: Int32 = -1
        nonisolated(unsafe) var didFinishStdout = false
        nonisolated(unsafe) var didFinishStderr = false
        nonisolated(unsafe) var didTerminate = false
        nonisolated(unsafe) var didResume = false

        nonisolated init() {}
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
                process.executableURL = URL(fileURLWithPath: path)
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
                let syncQueue = DispatchQueue(label: "myconverter.commandrunner.output")
                let state = AsyncOutputBufferState()

                let flushLineBuffer: @Sendable (inout Data) -> Void = { lineBuffer in
                    guard let outputLineHandler else { return }
                    let lines = consumeCompleteLines(from: &lineBuffer)
                    for line in lines {
                        outputLineHandler(line)
                    }
                    if !lineBuffer.isEmpty {
                        let trailingLine = String(decoding: lineBuffer, as: UTF8.self)
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trailingLine.isEmpty {
                            outputLineHandler(trailingLine)
                        }
                        lineBuffer.removeAll(keepingCapacity: false)
                    }
                }

                let finishIfReady: @Sendable () -> Void = {
                    guard state.didFinishStdout,
                          state.didFinishStderr,
                          state.didTerminate,
                          !state.didResume else {
                        return
                    }
                    state.didResume = true
                    stdoutReadHandle.readabilityHandler = nil
                    stderrReadHandle.readabilityHandler = nil
                    process.terminationHandler = nil

                    let wasCancelled = cancellationController.wasCancelled
                    if !wasCancelled {
                        flushLineBuffer(&state.stdoutLineBuffer)
                        flushLineBuffer(&state.stderrLineBuffer)
                    }

                    try? stdoutReadHandle.close()
                    try? stderrReadHandle.close()
                    cancellationController.clearProcess()
                    if wasCancelled {
                        continuation.resume(throwing: CancellationError())
                    } else {
                        let retainedData: Data
                        if state.terminationStatus == 0 {
                            retainedData = state.stdoutAccumulated.isEmpty
                                ? state.stderrAccumulated
                                : state.stdoutAccumulated
                        } else {
                            retainedData = state.stderrAccumulated.isEmpty
                                ? state.stdoutAccumulated
                                : state.stderrAccumulated
                        }
                        let output = String(decoding: retainedData, as: UTF8.self)
                        continuation.resume(returning: (state.terminationStatus, output))
                    }
                }

                stdoutReadHandle.readabilityHandler = { handle in
                    let data = handle.availableData
                    if data.isEmpty {
                        handle.readabilityHandler = nil
                        syncQueue.async {
                            guard !state.didFinishStdout else { return }
                            state.didFinishStdout = true
                            finishIfReady()
                        }
                        return
                    }

                    syncQueue.async {
                        guard !state.didResume, !cancellationController.wasCancelled else { return }
                        appendRetainedOutput(
                            &state.stdoutAccumulated,
                            chunk: data,
                            maximumRetainedOutputBytes: maximumRetainedOutputBytes
                        )
                        if let outputLineHandler {
                            appendToLineBuffer(&state.stdoutLineBuffer, chunk: data)
                            let lines = consumeCompleteLines(from: &state.stdoutLineBuffer)
                            for line in lines {
                                outputLineHandler(line)
                            }
                        }
                    }
                }

                stderrReadHandle.readabilityHandler = { handle in
                    let data = handle.availableData
                    if data.isEmpty {
                        handle.readabilityHandler = nil
                        syncQueue.async {
                            guard !state.didFinishStderr else { return }
                            state.didFinishStderr = true
                            finishIfReady()
                        }
                        return
                    }

                    syncQueue.async {
                        guard !state.didResume, !cancellationController.wasCancelled else { return }
                        appendRetainedOutput(
                            &state.stderrAccumulated,
                            chunk: data,
                            maximumRetainedOutputBytes: maximumRetainedOutputBytes
                        )
                        if let outputLineHandler {
                            appendToLineBuffer(&state.stderrLineBuffer, chunk: data)
                            let lines = consumeCompleteLines(from: &state.stderrLineBuffer)
                            for line in lines {
                                outputLineHandler(line)
                            }
                        }
                    }
                }

                process.terminationHandler = { proc in
                    let status = proc.terminationStatus
                    syncQueue.async {
                        guard !state.didTerminate else { return }
                        state.terminationStatus = status
                        state.didTerminate = true
                        finishIfReady()
                    }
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
                    syncQueue.async {
                        guard !state.didResume else { return }
                        state.didResume = true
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
