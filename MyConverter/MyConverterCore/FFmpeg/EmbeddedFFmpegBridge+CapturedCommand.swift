#if os(iOS) && MYCONVERTER_IOS_FFMPEG_BRIDGE
import Darwin
import FFmpegSupport
import Foundation

extension EmbeddedFFmpegBridge {
    private final class CapturedOutputState: @unchecked Sendable {
        nonisolated(unsafe) var accumulated = Data()
        nonisolated(unsafe) var lineBuffer = Data()

        nonisolated init() {}
    }

    nonisolated static func runCapturedCommand(
        executionID: UUID = UUID(),
        arguments: [String],
        outputLineHandler: (@Sendable (String) -> Void)?
    ) throws -> FFmpegCommandResult {
        executionLock.lock()
        defer {
            updateExecutionState { state in
                if state.activeExecutionID == executionID {
                    state.activeExecutionID = nil
                    state.activeWasCancelled = false
                    state.executionThreadRawValue = nil
                    state.inputWriteDescriptor = -1
                    state.hasInstalledSignalHandler = false
                }
                state.pendingExecutionIDs.remove(executionID)
                state.cancelledExecutionIDs.remove(executionID)
            }
            executionLock.unlock()
        }

        let alreadyCancelled = updateExecutionState { state in
            state.cancelledExecutionIDs.remove(executionID) != nil
        }
        if alreadyCancelled {
            throw CancellationError()
        }

        let commandArguments = arguments.first == "ffmpeg"
            ? arguments
            : ["ffmpeg"] + arguments

        let stdinInteractionPointer = resolveMutableInt32Symbol("stdin_interaction")
        let previousStdinInteraction = stdinInteractionPointer?.pointee
        stdinInteractionPointer?.pointee = 1
        let termInit = resolveVoidFunction("term_init")
        let termExit = resolveVoidFunction("term_exit")
        termInit?()

        var inputPipeDescriptors = [Int32](repeating: 0, count: 2)
        guard pipe(&inputPipeDescriptors) == 0 else {
            if let previousStdinInteraction {
                stdinInteractionPointer?.pointee = previousStdinInteraction
            }
            termExit?()
            throw FFmpegRuntimeError.unavailable("Failed to create FFmpeg input pipe.")
        }

        let inputReadDescriptor = inputPipeDescriptors[0]
        let inputWriteDescriptor = inputPipeDescriptors[1]
        let currentFlags = fcntl(inputWriteDescriptor, F_GETFL)
        if currentFlags >= 0 {
            _ = fcntl(inputWriteDescriptor, F_SETFL, currentFlags | O_NONBLOCK)
        }
        _ = fcntl(inputWriteDescriptor, F_SETNOSIGPIPE, 1)

        var pipeDescriptors = [Int32](repeating: 0, count: 2)
        guard pipe(&pipeDescriptors) == 0 else {
            if let previousStdinInteraction {
                stdinInteractionPointer?.pointee = previousStdinInteraction
            }
            termExit?()
            close(inputReadDescriptor)
            close(inputWriteDescriptor)
            throw FFmpegRuntimeError.unavailable("Failed to create FFmpeg output pipe.")
        }

        let readDescriptor = pipeDescriptors[0]
        let writeDescriptor = pipeDescriptors[1]
        let savedStdin = dup(STDIN_FILENO)
        let savedStdout = dup(STDOUT_FILENO)
        let savedStderr = dup(STDERR_FILENO)
        guard savedStdin >= 0, savedStdout >= 0, savedStderr >= 0 else {
            if savedStdin >= 0 { close(savedStdin) }
            if savedStdout >= 0 { close(savedStdout) }
            if savedStderr >= 0 { close(savedStderr) }
            if let previousStdinInteraction {
                stdinInteractionPointer?.pointee = previousStdinInteraction
            }
            termExit?()
            close(inputReadDescriptor)
            close(inputWriteDescriptor)
            close(readDescriptor)
            close(writeDescriptor)
            throw FFmpegRuntimeError.unavailable("Failed to duplicate output descriptors.")
        }

        let outputState = CapturedOutputState()
        let readerGroup = DispatchGroup()
        readerGroup.enter()

        DispatchQueue.global(qos: .userInitiated).async {
            defer {
                close(readDescriptor)
                readerGroup.leave()
            }

            var buffer = [UInt8](repeating: 0, count: 4096)
            while true {
                let bytesRead = read(readDescriptor, &buffer, buffer.count)
                if bytesRead > 0 {
                    let data = Data(buffer.prefix(Int(bytesRead)))
                    appendBounded(
                        &outputState.accumulated,
                        chunk: data,
                        maximumBytes: maximumRetainedOutputBytes
                    )
                    if let outputLineHandler, !isExecutionCancelled(executionID) {
                        appendBounded(
                            &outputState.lineBuffer,
                            chunk: data,
                            maximumBytes: maximumLineBufferBytes
                        )
                        let lines = consumeCompleteLines(from: &outputState.lineBuffer)
                        for line in lines {
                            outputLineHandler(line)
                        }
                    }
                } else if bytesRead < 0 && errno == EINTR {
                    continue
                } else {
                    break
                }
            }

            if let outputLineHandler,
               !isExecutionCancelled(executionID),
               !outputState.lineBuffer.isEmpty {
                let trailingLine = String(decoding: outputState.lineBuffer, as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !trailingLine.isEmpty {
                    outputLineHandler(trailingLine)
                }
            }
        }

        fflush(nil)
        dup2(inputReadDescriptor, STDIN_FILENO)
        dup2(writeDescriptor, STDOUT_FILENO)
        dup2(writeDescriptor, STDERR_FILENO)
        close(inputReadDescriptor)

        let currentThreadRawValue = UInt(bitPattern: pthread_self())
        let cancelledBeforeStart = updateExecutionState { state -> Bool in
            state.pendingExecutionIDs.remove(executionID)
            if state.cancelledExecutionIDs.remove(executionID) != nil {
                return true
            }
            state.activeExecutionID = executionID
            state.activeWasCancelled = false
            state.executionThreadRawValue = currentThreadRawValue
            state.inputWriteDescriptor = inputWriteDescriptor
            state.hasInstalledSignalHandler = termInit != nil
            return false
        }

        let status: Int
        if cancelledBeforeStart {
            status = -1
        } else {
            status = ffmpeg(commandArguments)
        }

        fflush(nil)
        let wasCancelledDuringRun = updateExecutionState { state -> Bool in
            guard state.activeExecutionID == executionID else { return false }
            let cancelled = state.activeWasCancelled
            state.activeExecutionID = nil
            state.activeWasCancelled = false
            state.executionThreadRawValue = nil
            state.inputWriteDescriptor = -1
            state.hasInstalledSignalHandler = false
            return cancelled
        }
        dup2(savedStdin, STDIN_FILENO)
        dup2(savedStdout, STDOUT_FILENO)
        dup2(savedStderr, STDERR_FILENO)
        close(savedStdin)
        close(savedStdout)
        close(savedStderr)
        close(inputWriteDescriptor)
        close(writeDescriptor)
        readerGroup.wait()
        termExit?()
        if let previousStdinInteraction {
            stdinInteractionPointer?.pointee = previousStdinInteraction
        }

        if cancelledBeforeStart || wasCancelledDuringRun {
            throw CancellationError()
        }

        return FFmpegCommandResult(
            terminationStatus: Int32(status),
            output: String(decoding: outputState.accumulated, as: UTF8.self)
        )
    }
}
#endif
