#if os(macOS)
import Foundation

extension ProcessCommandRunner {
    nonisolated private static let maximumLineBufferBytes = 65_536

    private final class AsyncOutputBufferState: @unchecked Sendable {
        nonisolated(unsafe) var accumulated = Data()
        nonisolated(unsafe) var lineBuffer = Data()
        nonisolated(unsafe) var terminationStatus: Int32 = -1
        nonisolated(unsafe) var didFinishReading = false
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

                let outputPipe = Pipe()
                process.standardOutput = outputPipe
                process.standardError = outputPipe
                let outputHandle = outputPipe.fileHandleForReading
                let writeHandle = outputPipe.fileHandleForWriting
                let syncQueue = DispatchQueue(label: "myconverter.commandrunner.output")
                let state = AsyncOutputBufferState()

                let finishIfReady: @Sendable () -> Void = {
                    guard state.didFinishReading, state.didTerminate, !state.didResume else {
                        return
                    }
                    state.didResume = true
                    outputHandle.readabilityHandler = nil
                    process.terminationHandler = nil

                    let wasCancelled = cancellationController.wasCancelled
                    if !wasCancelled, let outputLineHandler {
                        let lines = consumeCompleteLines(from: &state.lineBuffer)
                        for line in lines {
                            outputLineHandler(line)
                        }

                        if !state.lineBuffer.isEmpty {
                            let trailingLine = String(decoding: state.lineBuffer, as: UTF8.self)
                                .trimmingCharacters(in: .whitespacesAndNewlines)
                            if !trailingLine.isEmpty {
                                outputLineHandler(trailingLine)
                            }
                        }
                    }

                    try? outputHandle.close()
                    cancellationController.clearProcess()
                    if wasCancelled {
                        continuation.resume(throwing: CancellationError())
                    } else {
                        let output = String(decoding: state.accumulated, as: UTF8.self)
                        continuation.resume(returning: (state.terminationStatus, output))
                    }
                }

                outputHandle.readabilityHandler = { handle in
                    let data = handle.availableData
                    if data.isEmpty {
                        handle.readabilityHandler = nil
                        syncQueue.async {
                            guard !state.didFinishReading else { return }
                            state.didFinishReading = true
                            finishIfReady()
                        }
                        return
                    }

                    syncQueue.async {
                        guard !state.didResume, !cancellationController.wasCancelled else { return }
                        appendRetainedOutput(
                            &state.accumulated,
                            chunk: data,
                            maximumRetainedOutputBytes: maximumRetainedOutputBytes
                        )
                        if let outputLineHandler {
                            appendToLineBuffer(&state.lineBuffer, chunk: data)
                            let lines = consumeCompleteLines(from: &state.lineBuffer)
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
                    try? writeHandle.close()
                    cancellationController.terminateIfCancelledAfterLaunch()
                } catch {
                    outputHandle.readabilityHandler = nil
                    process.terminationHandler = nil
                    try? writeHandle.close()
                    try? outputHandle.close()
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
