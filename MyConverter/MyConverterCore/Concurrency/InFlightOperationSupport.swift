import Foundation
import Synchronization

enum InFlightOperationSupport {}

// MARK: - InFlightOperationTypes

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

// MARK: - InFlightGroupedResultSupport

extension InFlightOperationSupport {
    nonisolated static func waitForGroupedResult<Value>(
        _ inFlight: InFlightGroupedResult<Value>,
        cachedValue: () -> Value?,
        missingResultError: @autoclosure () -> Error
    ) throws -> Value {
        inFlight.group.wait()
        if let result = inFlight.result {
            return try result.get()
        }

        if let cached = cachedValue() {
            return cached
        }

        throw missingResultError()
    }

    private enum GroupedLookup<Value> {
        case cached(Value)
        case wait(InFlightGroupedResult<Value>)
        case build(InFlightGroupedResult<Value>)
    }

    nonisolated static func loadCachedGroupedValue<State: Sendable, Value: Sendable>(
        using mutex: borrowing Mutex<State>,
        cachedValue: (inout State) -> Value?,
        existingInFlight: (borrowing State) -> InFlightGroupedResult<Value>?,
        storeInFlight: (inout State, InFlightGroupedResult<Value>?) -> Void,
        missingResultError: @autoclosure () -> Error,
        build: () throws -> Value,
        storeCachedValue: (inout State, Value) -> Void
    ) throws -> Value {
        let lookup: GroupedLookup<Value> = mutex.withLock { state in
            if let cached = cachedValue(&state) {
                return .cached(cached)
            }
            if let existing = existingInFlight(state) {
                return .wait(existing)
            }
            let created = InFlightGroupedResult<Value>()
            storeInFlight(&state, created)
            return .build(created)
        }

        switch lookup {
        case .cached(let cached):
            return cached
        case .wait(let inFlight):
            return try waitForGroupedResult(
                inFlight,
                cachedValue: { mutex.withLock { cachedValue(&$0) } },
                missingResultError: missingResultError()
            )
        case .build(let inFlight):
            do {
                let resolved = try build()
                mutex.withLock { state in
                    storeCachedValue(&state, resolved)
                    storeInFlight(&state, nil)
                    inFlight.result = .success(resolved)
                    inFlight.group.leave()
                }
                return resolved
            } catch {
                mutex.withLock { state in
                    storeInFlight(&state, nil)
                    inFlight.result = .failure(error)
                    inFlight.group.leave()
                }
                throw error
            }
        }
    }
}

// MARK: - InFlightContinuationSupport

extension InFlightOperationSupport {
    nonisolated static func awaitContinuation<State: Sendable, Value: Sendable>(
        _ inFlight: InFlightContinuation<Value>,
        using mutex: borrowing Mutex<State>
    ) async -> InFlightContinuationResolution<Value> {
        await withCheckedContinuation { continuation in
            let resolved: InFlightContinuationResolution<Value>? = mutex.withLock { _ in
                if let resolution = inFlight.resolution {
                    return resolution
                }
                inFlight.continuations.append(continuation)
                return nil
            }

            if let resolved {
                continuation.resume(returning: resolved)
            }
        }
    }

    private enum ContinuationLookup<Value> {
        case cached(Value)
        case wait(InFlightContinuation<Value>)
        case build(InFlightContinuation<Value>)
    }

    nonisolated static func loadCachedAsyncValue<State: Sendable, Value: Sendable>(
        using mutex: borrowing Mutex<State>,
        cachedValue: (inout State) -> Value?,
        existingInFlight: (borrowing State) -> InFlightContinuation<Value>?,
        storeInFlight: (inout State, InFlightContinuation<Value>?) -> Void,
        build: () async -> Value,
        shouldCache: (Value) -> Bool = { _ in true },
        storeCachedValue: (inout State, Value) -> Void
    ) async -> Value {
        while true {
            let lookup: ContinuationLookup<Value> = mutex.withLock { state in
                if let cached = cachedValue(&state) {
                    return .cached(cached)
                }
                if let existing = existingInFlight(state) {
                    return .wait(existing)
                }
                let created = InFlightContinuation<Value>()
                storeInFlight(&state, created)
                return .build(created)
            }

            switch lookup {
            case .cached(let cached):
                return cached
            case .wait(let inFlight):
                switch await awaitContinuation(inFlight, using: mutex) {
                case .value(let value):
                    return value
                case .cancelled(let fallback):
                    if Task.isCancelled {
                        return fallback
                    }
                    continue
                }
            case .build(let inFlight):
                let resolved = await build()
                let wasCancelled = Task.isCancelled
                let resolution: InFlightContinuationResolution<Value> = wasCancelled
                    ? .cancelled(resolved)
                    : .value(resolved)
                let continuations: [CheckedContinuation<InFlightContinuationResolution<Value>, Never>] = mutex.withLock { state in
                    inFlight.resolution = resolution
                    if !wasCancelled && shouldCache(resolved) {
                        storeCachedValue(&state, resolved)
                    }
                    if existingInFlight(state) === inFlight {
                        storeInFlight(&state, nil)
                    }
                    let pending = inFlight.continuations
                    inFlight.continuations.removeAll()
                    return pending
                }
                for continuation in continuations {
                    continuation.resume(returning: resolution)
                }
                return resolved
            }
        }
    }
}
