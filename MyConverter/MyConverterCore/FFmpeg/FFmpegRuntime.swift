import Foundation

struct FFmpegCommandResult: Sendable {
    let terminationStatus: Int32
    let output: String
}

nonisolated struct FFmpegIntrospection: Sendable, Codable {
    let videoEncoders: Set<String>
    let audioEncoders: Set<String>
    let muxers: Set<String>
    let muxerExtensions: [String: [String]]
}

struct FFmpegExecutionContext: Sendable {
    let runtime: any FFmpegRuntime
    let introspection: FFmpegIntrospection
}

protocol FFmpegRuntime: Sendable {
    nonisolated var cacheIdentity: String { get }
    nonisolated var displayName: String { get }

    nonisolated func runCommand(
        arguments: [String],
        outputLineHandler: (@Sendable (String) -> Void)?
    ) async throws -> FFmpegCommandResult

    nonisolated func runCommandSync(arguments: [String]) -> FFmpegCommandResult
}

protocol FFmpegRuntimeProviding: Sendable {
    nonisolated func makeRuntime() -> (any FFmpegRuntime)?
}

enum FFmpegRuntimeError: LocalizedError {
    case unavailable(String)

    var errorDescription: String? {
        if case .unavailable(let message) = self {
            return message
        }
        return nil
    }
}

enum FFmpegExecutionBudget {
    @TaskLocal nonisolated static var preferredThreadCount: Int?
    @TaskLocal nonisolated static var activeBatchWorkerCount: Int = 1

    nonisolated static func recommendedThreadsPerWorker(
        activeWorkers: Int,
        processorCount: Int = ProcessInfo.processInfo.activeProcessorCount,
        isMacOS: Bool = {
            #if os(macOS)
            true
            #else
            false
            #endif
        }()
    ) -> Int? {
        // On iOS/iPadOS, in-process FFmpeg-iOS is globally serialized behind EmbeddedFFmpegBridge.executionLock,
        // so capping per-worker threads during parallel CoreAudio/ImageIO batches would throttle FFmpeg to 1 core.
        guard isMacOS else { return nil }
        guard activeWorkers > 1 else { return nil }
        // Ceiling division avoids leaving fractional cores idle during multi-worker batches.
        return max(1, (processorCount + activeWorkers - 1) / activeWorkers)
    }

    nonisolated static var threadArguments: [String] {
        guard let threads = preferredThreadCount, threads > 0 else { return [] }
        return ["-threads", "\(threads)"]
    }

    nonisolated static var filterThreadArguments: [String] {
        let threads = (preferredThreadCount ?? 0) > 0 ? preferredThreadCount! : 0
        return ["-filter_threads", "\(threads)", "-filter_complex_threads", "\(threads)"]
    }

    nonisolated static func svtAV1Params(
        base: String = "tune=0",
        threadCount: Int? = preferredThreadCount
    ) -> String {
        guard let threadCount, threadCount > 0 else {
            return base
        }
        return base.isEmpty ? "lp=\(threadCount)" : "\(base):lp=\(threadCount)"
    }

    nonisolated static func x265Params(
        threadCount: Int? = preferredThreadCount
    ) -> String? {
        guard let threadCount, threadCount > 0 else {
            return nil
        }
        return "pools=\(threadCount)"
    }
}

// MARK: - FFmpegExecutionContextSupport

enum FFmpegExecutionContextSupport {
    nonisolated static func makeContext(
        using runtimeProvider: any FFmpegRuntimeProviding,
        inspect: (any FFmpegRuntime) throws -> FFmpegIntrospection
    ) -> FFmpegExecutionContext? {
        guard let runtime = runtimeProvider.makeRuntime(),
              let introspection = try? inspect(runtime) else {
            return nil
        }

        return FFmpegExecutionContext(
            runtime: runtime,
            introspection: introspection
        )
    }
}
