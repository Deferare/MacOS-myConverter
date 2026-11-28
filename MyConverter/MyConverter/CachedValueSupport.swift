import Foundation

enum CachedValueSupport {
    nonisolated static func resolve<Value>(
        readCached: () -> Value?,
        storeCached: (Value) -> Void,
        shouldCache: (Value) -> Bool = { _ in true },
        build: () -> Value
    ) -> Value {
        if let cached = readCached() {
            return cached
        }

        let resolved = build()
        if shouldCache(resolved) {
            storeCached(resolved)
        }
        return resolved
    }
}
