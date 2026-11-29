import Foundation

nonisolated struct ProcessFFmpegRuntime: FFmpegRuntime {
    let path: String

    nonisolated var cacheIdentity: String {
        "process:\(path)"
    }

    nonisolated var displayName: String {
        URL(filePath: path, directoryHint: .notDirectory).lastPathComponent
    }

    nonisolated func runCommand(
        arguments: [String],
        outputLineHandler: (@Sendable (String) -> Void)?
    ) async throws -> FFmpegCommandResult {
        #if os(macOS)
        let result = try await ProcessCommandRunner.runCommand(
            path: path,
            arguments: arguments,
            outputLineHandler: outputLineHandler
        )
        return FFmpegCommandResult(
            terminationStatus: result.terminationStatus,
            output: result.output
        )
        #else
        throw FFmpegRuntimeError.unavailable(
            "Process-based FFmpeg execution is unavailable on this platform."
        )
        #endif
    }

    nonisolated func runCommandSync(arguments: [String]) -> FFmpegCommandResult {
        #if os(macOS)
        let result = ProcessCommandRunner.runCommandSync(path: path, arguments: arguments)
        return FFmpegCommandResult(
            terminationStatus: result.terminationStatus,
            output: result.output
        )
        #else
        return FFmpegCommandResult(
            terminationStatus: -1,
            output: "Process-based FFmpeg execution is unavailable on this platform."
        )
        #endif
    }
}
