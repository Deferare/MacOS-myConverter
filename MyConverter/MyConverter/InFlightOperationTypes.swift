import Foundation

final class InFlightGroupedResult<Value>: @unchecked Sendable {
    nonisolated let group: DispatchGroup
    nonisolated(unsafe) var result: Result<Value, Error>?

    nonisolated init() {
        group = DispatchGroup()
        group.enter()
    }
}

enum InFlightContinuationResolution<Value>: @unchecked Sendable {
    case value(Value)
    case cancelled(Value)
}

final class InFlightContinuation<Value>: @unchecked Sendable {
    nonisolated(unsafe) var resolution: InFlightContinuationResolution<Value>?
    nonisolated(unsafe) var continuations: [CheckedContinuation<InFlightContinuationResolution<Value>, Never>] = []

    nonisolated init() {}
}
