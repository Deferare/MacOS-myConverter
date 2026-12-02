import Foundation

enum EmbeddedFFmpegBridge {
    #if os(iOS) && MYCONVERTER_IOS_FFMPEG_BRIDGE
    // Dedicated concurrent user-initiated queue keeps blocking in-process FFmpeg execution
    // and lock acquisition off Swift Concurrency's cooperative thread pool.
    nonisolated private static let executionQueue = DispatchQueue(
        label: "myconverter.ios.ffmpeg.exec",
        qos: .userInitiated,
        attributes: .concurrent
    )
    #endif

    nonisolated static var isConfigured: Bool {
        #if os(iOS) && MYCONVERTER_IOS_FFMPEG_BRIDGE
        true
        #else
        false
        #endif
    }

    nonisolated static func runCommand(
        arguments: [String],
        outputLineHandler: (@Sendable (String) -> Void)?
    ) async throws -> FFmpegCommandResult {
        #if os(iOS) && MYCONVERTER_IOS_FFMPEG_BRIDGE
        try Task.checkCancellation()
        let executionID = UUID()
        registerPendingExecution(executionID)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                executionQueue.async {
                    do {
                        let result = try runCapturedCommand(
                            executionID: executionID,
                            arguments: arguments,
                            outputLineHandler: outputLineHandler
                        )
                        continuation.resume(returning: result)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            cancelCommand(executionID: executionID)
        }
        #else
        throw FFmpegRuntimeError.unavailable(
            "The in-process FFmpeg bridge is not configured for this build."
        )
        #endif
    }

    nonisolated static func runCommandSync(arguments: [String]) -> FFmpegCommandResult {
        #if os(iOS) && MYCONVERTER_IOS_FFMPEG_BRIDGE
        do {
            return try runCapturedCommand(arguments: arguments, outputLineHandler: nil)
        } catch {
            return FFmpegCommandResult(
                terminationStatus: -1,
                output: error.localizedDescription
            )
        }
        #else
        FFmpegCommandResult(
            terminationStatus: -1,
            output: "The in-process FFmpeg bridge is not configured for this build."
        )
        #endif
    }
}

nonisolated struct InProcessFFmpegRuntime: FFmpegRuntime {
    nonisolated init() {}

    nonisolated static func makeIfAvailable() -> (any FFmpegRuntime)? {
        guard EmbeddedFFmpegBridge.isConfigured else {
            return nil
        }
        return InProcessFFmpegRuntime()
    }

    nonisolated var cacheIdentity: String {
        "inprocess:ffmpeg"
    }

    nonisolated var displayName: String {
        "embedded-ffmpeg"
    }

    nonisolated func runCommand(
        arguments: [String],
        outputLineHandler: (@Sendable (String) -> Void)?
    ) async throws -> FFmpegCommandResult {
        try await EmbeddedFFmpegBridge.runCommand(
            arguments: arguments,
            outputLineHandler: outputLineHandler
        )
    }

    nonisolated func runCommandSync(arguments: [String]) -> FFmpegCommandResult {
        EmbeddedFFmpegBridge.runCommandSync(arguments: arguments)
    }
}
