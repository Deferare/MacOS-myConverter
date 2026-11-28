import Foundation

enum FFmpegCommandCache {
    final class InFlightCommand: @unchecked Sendable {
        nonisolated let group: DispatchGroup
        nonisolated(unsafe) var result: FFmpegCommandResult?

        nonisolated init() {
            group = DispatchGroup()
            group.enter()
        }
    }

    nonisolated private static let cacheQueue = DispatchQueue(label: "myconverter.ffmpeg.command.cache")
    nonisolated(unsafe) private static var cache: [String: FFmpegCommandResult] = [:]
    nonisolated(unsafe) private static var inFlight: [String: InFlightCommand] = [:]

    nonisolated static func run(
        runtime: any FFmpegRuntime,
        arguments: [String]
    ) -> FFmpegCommandResult {
        let cacheKey = makeCacheKey(identity: runtime.cacheIdentity, arguments: arguments)

        enum Lookup {
            case cached(FFmpegCommandResult)
            case wait(InFlightCommand)
            case run(InFlightCommand)
        }

        let lookup = cacheQueue.sync { () -> Lookup in
            if let cached = cache[cacheKey] {
                return .cached(cached)
            }
            if let existing = inFlight[cacheKey] {
                return .wait(existing)
            }
            let created = InFlightCommand()
            inFlight[cacheKey] = created
            return .run(created)
        }

        switch lookup {
        case .cached(let cached):
            return cached
        case .wait(let command):
            command.group.wait()
            let resolved = cacheQueue.sync { command.result }
            return resolved ?? FFmpegCommandResult(terminationStatus: -1, output: "")
        case .run(let command):
            let result = runtime.runCommandSync(arguments: arguments)

            cacheQueue.sync {
                if result.terminationStatus == 0 {
                    cache[cacheKey] = result
                }
                command.result = result
                inFlight[cacheKey] = nil
                command.group.leave()
            }

            return result
        }
    }

    nonisolated static func run(
        path: String,
        arguments: [String]
    ) -> FFmpegCommandResult {
        run(runtime: ProcessFFmpegRuntime(path: path), arguments: arguments)
    }

    nonisolated private static func makeCacheKey(identity: String, arguments: [String]) -> String {
        let separator = "\u{1F}"
        return ([identity] + arguments).joined(separator: separator)
    }
}
