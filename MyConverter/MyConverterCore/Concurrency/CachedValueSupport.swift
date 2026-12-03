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

struct BoundedKeyedCache<Value: Sendable>: Sendable {
    nonisolated let maxEntries: Int
    nonisolated private var storage: [String: Value] = [:]
    nonisolated private var accessGeneration: [String: UInt64] = [:]
    nonisolated private var nextGeneration: UInt64 = 1

    nonisolated init(maxEntries: Int) {
        self.maxEntries = max(1, maxEntries)
    }

    nonisolated var count: Int {
        storage.count
    }

    nonisolated subscript(key: String) -> Value? {
        mutating get {
            guard let value = storage[key] else { return nil }
            touchKey(key)
            return value
        }
        set {
            if let newValue {
                insert(newValue, forKey: key)
            } else {
                removeValue(forKey: key)
            }
        }
    }

    nonisolated func peek(_ key: String) -> Value? {
        storage[key]
    }

    nonisolated mutating func insert(_ value: Value, forKey key: String) {
        if storage[key] != nil {
            storage[key] = value
            touchKey(key)
            return
        }

        if storage.count >= maxEntries {
            let evictCount = max(1, maxEntries / 4)
            let oldestKeys = accessGeneration
                .sorted { $0.value < $1.value }
                .prefix(evictCount)
                .map(\.key)
            for evictedKey in oldestKeys {
                storage.removeValue(forKey: evictedKey)
                accessGeneration.removeValue(forKey: evictedKey)
            }
        }

        storage[key] = value
        touchKey(key)
    }

    nonisolated mutating func removeValue(forKey key: String) {
        storage.removeValue(forKey: key)
        accessGeneration.removeValue(forKey: key)
    }

    nonisolated private mutating func touchKey(_ key: String) {
        accessGeneration[key] = nextGeneration
        nextGeneration &+= 1
    }
}

enum FFmpegAttemptErrorClassifier {
    nonisolated private static let fatalEnvironmentErrorMarkers: [String] = [
        "no space left on device",
        "disk quota exceeded",
        "read-only file system",
        "permission denied",
        "operation not permitted",
        "input/output error",
        "device not configured",
        "no such device"
    ]

    nonisolated private static let nonRetryableInputErrorMarkers: [String] = [
        "error opening input",
        "moov atom not found",
        "invalid data found when processing input",
        "hardware accelerated av1 decoding"
    ]

    nonisolated static func isFatalEnvironmentError(errorDescription: String) -> Bool {
        let normalized = errorDescription.lowercased()
        return fatalEnvironmentErrorMarkers.contains { normalized.contains($0) }
    }

    nonisolated static func shouldAbortCodecFallbackRetries(errorDescription: String) -> Bool {
        let normalized = errorDescription.lowercased()
        return fatalEnvironmentErrorMarkers.contains { normalized.contains($0) }
            || nonRetryableInputErrorMarkers.contains { normalized.contains($0) }
    }
}

enum OutputStreamBufferUtilities {
    nonisolated static func appendBounded(
        _ buffer: inout Data,
        chunk: Data,
        maximumBytes: Int
    ) {
        guard maximumBytes > 0 else {
            buffer.removeAll(keepingCapacity: true)
            return
        }

        if chunk.count >= maximumBytes {
            buffer = Data(chunk.suffix(maximumBytes))
            return
        }

        buffer.append(chunk)
        let overflow = buffer.count - maximumBytes
        if overflow > 0 {
            buffer.removeSubrange(buffer.startIndex..<(buffer.startIndex + overflow))
        }
    }

    nonisolated static func consumeCompleteLines(from buffer: inout Data) -> [String] {
        var lines: [String] = []
        let lineFeed: UInt8 = 0x0A
        let carriageReturn: UInt8 = 0x0D
        var lineStart = buffer.startIndex

        while let delimiterIndex = buffer[lineStart...].firstIndex(where: { $0 == lineFeed || $0 == carriageReturn }) {
            let lineData = buffer[lineStart..<delimiterIndex]
            let text = String(decoding: lineData, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                lines.append(text)
            }
            lineStart = buffer.index(after: delimiterIndex)
        }

        if lineStart > buffer.startIndex {
            buffer.removeSubrange(buffer.startIndex..<lineStart)
        }

        return lines
    }
}
