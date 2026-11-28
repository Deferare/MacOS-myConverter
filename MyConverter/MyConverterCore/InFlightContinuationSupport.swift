import Foundation

extension InFlightOperationSupport {
    nonisolated static func awaitContinuation<Value>(
        _ inFlight: InFlightContinuation<Value>,
        on queue: DispatchQueue
    ) async -> InFlightContinuationResolution<Value> {
        await withCheckedContinuation { continuation in
            var resolved: InFlightContinuationResolution<Value>?

            queue.sync {
                if let resolution = inFlight.resolution {
                    resolved = resolution
                } else {
                    inFlight.continuations.append(continuation)
                }
            }

            if let resolved {
                continuation.resume(returning: resolved)
            }
        }
    }

    @discardableResult
    nonisolated static func finishContinuation<Value>(
        _ resolution: InFlightContinuationResolution<Value>,
        in inFlight: InFlightContinuation<Value>,
        on queue: DispatchQueue,
        updateState: () -> Void
    ) -> Value {
        let continuations: [CheckedContinuation<InFlightContinuationResolution<Value>, Never>] = queue.sync {
            inFlight.resolution = resolution
            updateState()
            let continuations = inFlight.continuations
            inFlight.continuations.removeAll()
            return continuations
        }

        for continuation in continuations {
            continuation.resume(returning: resolution)
        }

        switch resolution {
        case .value(let value), .cancelled(let value):
            return value
        }
    }

    private enum ContinuationLookup<Value> {
        case cached(Value)
        case wait(InFlightContinuation<Value>)
        case build(InFlightContinuation<Value>)
    }

    nonisolated static func loadCachedAsyncValue<Value>(
        cacheKey _: String,
        on queue: DispatchQueue,
        cachedValue: () -> Value?,
        existingInFlight: () -> InFlightContinuation<Value>?,
        storeInFlight: (InFlightContinuation<Value>?) -> Void,
        build: () async -> Value,
        shouldCache: (Value) -> Bool = { _ in true },
        storeCachedValue: (Value) -> Void
    ) async -> Value {
        while true {
            let lookup: ContinuationLookup<Value> = queue.sync {
                if let cached = cachedValue() {
                    return .cached(cached)
                }
                if let existing = existingInFlight() {
                    return .wait(existing)
                }
                let created = InFlightContinuation<Value>()
                storeInFlight(created)
                return .build(created)
            }

            switch lookup {
            case .cached(let cached):
                return cached
            case .wait(let inFlight):
                switch await awaitContinuation(inFlight, on: queue) {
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
                return finishContinuation(resolution, in: inFlight, on: queue) {
                    if !wasCancelled && shouldCache(resolved) {
                        storeCachedValue(resolved)
                    }
                    if existingInFlight() === inFlight {
                        storeInFlight(nil)
                    }
                }
            }
        }
    }
}
