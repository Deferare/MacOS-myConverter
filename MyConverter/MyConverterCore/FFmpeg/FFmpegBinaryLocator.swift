import Foundation

enum FFmpegBinaryLocator {
    nonisolated private static let cacheQueue = DispatchQueue(label: "myconverter.ffmpeg.path.cache")
    nonisolated(unsafe) private static var cachedPath: String?? = nil
    nonisolated(unsafe) private static var lookupTime: UInt64 = 0
    nonisolated private static let pathCacheTTL: UInt64 = 30_000_000_000
    nonisolated private static let nilCacheTTL: UInt64 = 30_000_000_000

    nonisolated static func findPath() -> String? {
        let now = DispatchTime.now().uptimeNanoseconds
        let cacheSnapshot = cacheQueue.sync {
            (cachedPath, lookupTime)
        }

        if let cached = cacheSnapshot.0 {
            let cacheAge = now >= cacheSnapshot.1 ? now - cacheSnapshot.1 : 0

            if let path = cached {
                if cacheAge < pathCacheTTL {
                    return path
                }
                if FileManager.default.isExecutableFile(atPath: path) {
                    cacheQueue.sync {
                        lookupTime = now
                    }
                    return path
                }
            }

            if cached == nil && cacheAge < nilCacheTTL {
                return nil
            }
        }

        let resolved = resolvePath()
        cacheQueue.sync {
            cachedPath = resolved
            lookupTime = now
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
        if let resourcePath = Bundle.main.resourceURL?.path {
            candidates.append("\(resourcePath)/ffmpeg")
            candidates.append("\(resourcePath)/bin/ffmpeg")
        }
        if let executableDir = Bundle.main.executableURL?.deletingLastPathComponent().path {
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
