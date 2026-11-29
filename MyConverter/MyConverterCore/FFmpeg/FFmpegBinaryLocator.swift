import Foundation
import Synchronization

enum FFmpegBinaryLocator {
    private struct PathCacheState: Sendable {
        var cachedPath: String?? = nil
        var lookupTime: ContinuousClock.Instant? = nil
    }

    nonisolated private static let cacheState = Mutex(PathCacheState())
    nonisolated private static let pathCacheTTL: Duration = .seconds(30)
    nonisolated private static let nilCacheTTL: Duration = .seconds(30)

    nonisolated static func findPath() -> String? {
        let now = ContinuousClock.now
        let cacheSnapshot = cacheState.withLock { ($0.cachedPath, $0.lookupTime) }

        if let cached = cacheSnapshot.0, let lookupTime = cacheSnapshot.1 {
            let cacheAge = lookupTime.duration(to: now)

            if let path = cached {
                if cacheAge < pathCacheTTL {
                    return path
                }
                if FileManager.default.isExecutableFile(atPath: path) {
                    cacheState.withLock { $0.lookupTime = now }
                    return path
                }
            }

            if cached == nil && cacheAge < nilCacheTTL {
                return nil
            }
        }

        let resolved = resolvePath()
        cacheState.withLock { current in
            current.cachedPath = resolved
            current.lookupTime = now
        }
        return resolved
    }

    nonisolated static var isRunningInAppSandbox: Bool {
        ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
    }

    nonisolated private static func resolvePath() -> String? {
        resolvePath(
            isSandboxed: isRunningInAppSandbox,
            environmentPath: ProcessInfo.processInfo.environment["PATH"]
        )
    }

    nonisolated static func resolvePath(
        isSandboxed: Bool,
        environmentPath: String?,
        isExecutableFile: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> String? {
        var candidates: [String] = []

        if let bundled = Bundle.main.path(forResource: "ffmpeg", ofType: nil) {
            candidates.append(bundled)
        }
        if let resourcePath = Bundle.main.resourceURL?.path(percentEncoded: false) {
            candidates.append("\(resourcePath)/ffmpeg")
            candidates.append("\(resourcePath)/bin/ffmpeg")
        }
        if let executableDir = Bundle.main.executableURL?.deletingLastPathComponent().path(percentEncoded: false) {
            candidates.append("\(executableDir)/ffmpeg")
            candidates.append("\(executableDir)/bin/ffmpeg")
        }

        if !isSandboxed {
            candidates.append(contentsOf: [
                "/opt/homebrew/bin/ffmpeg",
                "/usr/local/bin/ffmpeg",
                "/usr/bin/ffmpeg"
            ])
        }

        if let fixed = candidates.first(where: isExecutableFile) {
            return fixed
        }

        if !isSandboxed, let path = environmentPath {
            for directory in path.split(separator: ":") {
                let dirPath = String(directory)
                guard dirPath.hasPrefix("/") else { continue }
                let candidate = "\(dirPath)/ffmpeg"
                if isExecutableFile(candidate) {
                    return candidate
                }
            }
        }

        return nil
    }
}
