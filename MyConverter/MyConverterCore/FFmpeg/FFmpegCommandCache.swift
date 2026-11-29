import Foundation
import Synchronization

enum FFmpegCommandCache {
    final class InFlightCommand: @unchecked Sendable {
        nonisolated let group: DispatchGroup
        nonisolated(unsafe) var result: FFmpegCommandResult?

        nonisolated init() {
            group = DispatchGroup()
            group.enter()
        }
    }

    private struct CacheState: Sendable {
        var cache: [String: FFmpegCommandResult] = [:]
        var inFlight: [String: InFlightCommand] = [:]
    }

    nonisolated private static let state = Mutex(CacheState())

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

        let lookup = state.withLock { current -> Lookup in
            if let cached = current.cache[cacheKey] {
                return .cached(cached)
            }
            if let existing = current.inFlight[cacheKey] {
                return .wait(existing)
            }
            let created = InFlightCommand()
            current.inFlight[cacheKey] = created
            return .run(created)
        }

        switch lookup {
        case .cached(let cached):
            return cached
        case .wait(let command):
            command.group.wait()
            let resolved = state.withLock { _ in command.result }
            return resolved ?? FFmpegCommandResult(terminationStatus: -1, output: "")
        case .run(let command):
            let result = runtime.runCommandSync(arguments: arguments)

            state.withLock { current in
                if result.terminationStatus == 0 {
                    current.cache[cacheKey] = result
                }
                command.result = result
                current.inFlight[cacheKey] = nil
                command.group.leave()
            }

            return result
        }
    }

    nonisolated private static func makeCacheKey(identity: String, arguments: [String]) -> String {
        let separator = "\u{1F}"
        return ([identity] + arguments).joined(separator: separator)
    }
}
