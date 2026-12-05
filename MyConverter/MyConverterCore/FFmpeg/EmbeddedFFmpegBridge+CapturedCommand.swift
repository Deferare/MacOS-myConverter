#if os(iOS) && MYCONVERTER_IOS_FFMPEG_BRIDGE
import Darwin
import FFmpegSupport
import Foundation
import Synchronization

extension EmbeddedFFmpegBridge {
    private final class CapturedOutputState: Sendable {
        private struct BufferState: Sendable {
            var accumulated = Data()
            var lineBuffer = Data()
            var didFFmpegFinish = false
        }

        nonisolated private let mutex = Mutex(BufferState())

        nonisolated init() {}

        nonisolated func markFFmpegFinished() {
            mutex.withLock { $0.didFFmpegFinish = true }
        }

        nonisolated var isFFmpegFinished: Bool {
            mutex.withLock { $0.didFFmpegFinish }
        }

        nonisolated func appendChunk(
            _ chunk: Data,
            maximumRetainedBytes: Int,
            collectLines: Bool,
            maximumLineBytes: Int
        ) -> [String] {
            mutex.withLock { state in
                EmbeddedFFmpegBridge.appendBounded(
                    &state.accumulated,
                    chunk: chunk,
                    maximumBytes: maximumRetainedBytes
                )
                guard collectLines else { return [] }
                EmbeddedFFmpegBridge.appendBounded(
                    &state.lineBuffer,
                    chunk: chunk,
                    maximumBytes: maximumLineBytes
                )
                return EmbeddedFFmpegBridge.consumeCompleteLines(from: &state.lineBuffer)
            }
        }

        nonisolated func drainTrailingLine() -> String? {
            mutex.withLock { state in
                guard !state.lineBuffer.isEmpty else { return nil }
                let trailingLine = String(decoding: state.lineBuffer, as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                state.lineBuffer.removeAll(keepingCapacity: false)
                return trailingLine.isEmpty ? nil : trailingLine
            }
        }

        nonisolated func snapshotAccumulated() -> Data {
            mutex.withLock { $0.accumulated }
        }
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
                    state.didSendCancelSignal = false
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

        let baseArguments = arguments.first == "ffmpeg"
            ? Array(arguments.dropFirst())
            : arguments
        let specifiesLogLevel = baseArguments.contains { arg in
            arg == "-loglevel" || arg == "-v"
        }
        // In-process FFmpeg-iOS shares a global `av_log_level` across invocations.
        // Without resetting to `info`, any earlier `-loglevel error` call (e.g. MKV probing)
        // permanently suppresses `Input #0` / `Stream #` / `Duration:` output for all later calls.
        let commandArguments = specifiesLogLevel
            ? ["ffmpeg"] + baseArguments
            : ["ffmpeg", "-loglevel", "info"] + baseArguments

        resetFFmpegCancellationGlobals()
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
        let readFlags = fcntl(readDescriptor, F_GETFL)
        if readFlags >= 0 {
            _ = fcntl(readDescriptor, F_SETFL, readFlags | O_NONBLOCK)
        }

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
            var pollDescriptor = pollfd(fd: readDescriptor, events: Int16(POLLIN), revents: 0)

            while true {
                let isFinished = outputState.isFFmpegFinished
                pollDescriptor.revents = 0
                let pollResult = poll(&pollDescriptor, 1, isFinished ? 20 : 50)
                if pollResult < 0 {
                    if errno == EINTR { continue }
                    break
                }
                if pollResult == 0 {
                    if isFinished { break }
                    continue
                }

                let bytesRead = read(readDescriptor, &buffer, buffer.count)
                if bytesRead > 0 {
                    let data = Data(buffer.prefix(Int(bytesRead)))
                    let shouldCollectLines = outputLineHandler != nil && !isExecutionCancelled(executionID)
                    let lines = outputState.appendChunk(
                        data,
                        maximumRetainedBytes: maximumRetainedOutputBytes,
                        collectLines: shouldCollectLines,
                        maximumLineBytes: maximumLineBufferBytes
                    )
                    if let outputLineHandler {
                        for line in lines {
                            outputLineHandler(line)
                        }
                    }
                } else if bytesRead < 0 && (errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK) {
                    if isFinished { break }
                    continue
                } else {
                    break
                }
            }

            if let outputLineHandler,
               !isExecutionCancelled(executionID),
               let trailingLine = outputState.drainTrailingLine() {
                outputLineHandler(trailingLine)
            }
        }

        fflush(nil)
        dup2(inputReadDescriptor, STDIN_FILENO)
        dup2(writeDescriptor, STDOUT_FILENO)
        dup2(writeDescriptor, STDERR_FILENO)
        // Disable stdio block buffering on redirected pipes so `-progress pipe:1` flushes immediately.
        _ = setvbuf(stdout, nil, _IONBF, 0)
        _ = setvbuf(stderr, nil, _IONBF, 0)
        close(inputReadDescriptor)

        let currentThreadRawValue = UInt(bitPattern: pthread_self())
        let cancelledBeforeStart = updateExecutionState { state -> Bool in
            state.pendingExecutionIDs.remove(executionID)
            if state.cancelledExecutionIDs.remove(executionID) != nil {
                return true
            }
            state.activeExecutionID = executionID
            state.activeWasCancelled = false
            state.didSendCancelSignal = false
            state.executionThreadRawValue = currentThreadRawValue
            state.inputWriteDescriptor = inputWriteDescriptor
            state.hasInstalledSignalHandler = termInit != nil || hasCustomSIGINTAction()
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
            state.didSendCancelSignal = false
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
        outputState.markFFmpegFinished()
        _ = readerGroup.wait(timeout: .now() + .milliseconds(500))
        termExit?()
        resetFFmpegCancellationGlobals()
        if let previousStdinInteraction {
            stdinInteractionPointer?.pointee = previousStdinInteraction
        }

        if cancelledBeforeStart || wasCancelledDuringRun {
            throw CancellationError()
        }

        return FFmpegCommandResult(
            terminationStatus: Int32(clamping: status),
            output: String(decoding: outputState.snapshotAccumulated(), as: UTF8.self)
        )
    }
}
#endif
