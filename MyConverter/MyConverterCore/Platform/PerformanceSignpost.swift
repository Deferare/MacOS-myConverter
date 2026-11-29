import Foundation
#if DEBUG
import OSLog
#endif

enum PerformanceSignpost {
#if DEBUG
    nonisolated private static let signposter = OSSignposter(
        subsystem: Bundle.main.bundleIdentifier ?? "MyConverter",
        category: "Performance"
    )

    typealias IntervalToken = OSSignpostIntervalState

    nonisolated static func event(_ name: StaticString, message: String = "") {
        let id = signposter.makeSignpostID()
        if message.isEmpty {
            signposter.emitEvent(name, id: id)
        } else {
            signposter.emitEvent(name, id: id, "\(message, privacy: .public)")
        }
    }

    nonisolated static func begin(_ name: StaticString, message: String = "") -> IntervalToken {
        let id = signposter.makeSignpostID()
        if message.isEmpty {
            return signposter.beginInterval(name, id: id)
        } else {
            return signposter.beginInterval(name, id: id, "\(message, privacy: .public)")
        }
    }

    nonisolated static func end(_ name: StaticString, token: IntervalToken, message: String = "") {
        if message.isEmpty {
            signposter.endInterval(name, token)
        } else {
            signposter.endInterval(name, token, "\(message, privacy: .public)")
        }
    }
#else
    nonisolated struct IntervalToken: Sendable {
        nonisolated init() {}
    }

    nonisolated static func event(_: StaticString, message _: String = "") {}

    nonisolated static func begin(_: StaticString, message _: String = "") -> IntervalToken {
        IntervalToken()
    }

    nonisolated static func end(_: StaticString, token _: IntervalToken, message _: String = "") {}
#endif
}
