import Foundation

struct FFmpegMuxerDescriptor: Sendable {
    let name: String
    let description: String
}

extension FFmpegParsingSupport {
    nonisolated static func parseMuxerDescriptors(
        from output: String,
        lowercaseDescription: Bool
    ) -> [FFmpegMuxerDescriptor] {
        var descriptors: [FFmpegMuxerDescriptor] = []
        let lines = output.split(separator: "\n", omittingEmptySubsequences: false)
        let containsSeparator = lines.contains {
            let trimmed = $0.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.count >= 2 && trimmed.allSatisfy({ $0 == "-" })
        }
        var hasPassedSeparator = false

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            if containsSeparator && !hasPassedSeparator {
                if trimmed.count >= 2 && trimmed.allSatisfy({ $0 == "-" }) {
                    hasPassedSeparator = true
                }
                continue
            }

            let parts = trimmed.split(maxSplits: 2, whereSeparator: { $0.isWhitespace })
            guard parts.count >= 2 else { continue }

            let flags = String(parts[0])
            guard flags.count <= 3,
                  flags.contains("E"),
                  flags.allSatisfy({ $0 == "D" || $0 == "E" || $0 == "." }) else {
                continue
            }

            let nameField = String(parts[1])
            guard nameField != "=" else { continue }

            var description = parts.count == 3
                ? String(parts[2]).trimmingCharacters(in: .whitespacesAndNewlines)
                : ""
            if lowercaseDescription {
                description = description.lowercased()
            }

            let names = nameField
                .split(separator: ",")
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty && $0 != "=" }

            for name in names {
                descriptors.append(FFmpegMuxerDescriptor(name: name, description: description))
            }
        }

        return descriptors
    }

    nonisolated static func parseMuxerExtensions(
        from output: String,
        maxTokenLength: Int?
    ) -> [String] {
        var collecting = false
        var buffer = ""

        for line in output.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            if !collecting {
                guard let range = trimmed.range(of: "Common extensions:", options: [.caseInsensitive]) else { continue }
                collecting = true
                buffer += String(trimmed[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                // Stop if FFmpeg starts the next metadata header or AVOptions section.
                if trimmed.contains(":") || trimmed.hasPrefix("-") {
                    break
                }
                buffer += " " + trimmed
            }

            if buffer.contains(".") {
                break
            }
        }

        guard !buffer.isEmpty else { return [] }
        if let periodIndex = buffer.firstIndex(of: ".") {
            buffer = String(buffer[..<periodIndex])
        }

        let allowed = CharacterSet.alphanumerics
        var seen = Set<String>()
        var result: [String] = []

        for token in buffer.split(separator: ",") {
            let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            let cleanedScalars = trimmed.unicodeScalars.filter { allowed.contains($0) }
            let normalized = String(String.UnicodeScalarView(cleanedScalars)).lowercased()
            guard !normalized.isEmpty else { continue }
            if let maxTokenLength, normalized.count > maxTokenLength {
                continue
            }
            guard seen.insert(normalized).inserted else { continue }
            result.append(normalized)
        }

        return result
    }

    nonisolated private struct CachedIntrospectionEnvelope: Codable, Sendable {
        let schemaVersion: Int
        let fingerprint: String
        let introspection: FFmpegIntrospection
    }

    private final class LockedMuxerExtensionMap: @unchecked Sendable {
        private let lock = NSLock()
        nonisolated(unsafe) private var storage: [String: [String]] = [:]

        nonisolated init() {}

        nonisolated func set(_ extensions: [String], forMuxer name: String) {
            lock.lock()
            storage[name] = extensions
            lock.unlock()
        }

        nonisolated func snapshot() -> [String: [String]] {
            lock.lock()
            defer { lock.unlock() }
            return storage
        }
    }

    nonisolated private static let introspectionCacheSchemaVersion = 1

    nonisolated static func loadOrBuildIntrospection(
        scope: String,
        runtime: any FFmpegRuntime,
        build: () throws -> FFmpegIntrospection
    ) throws -> FFmpegIntrospection {
        let fingerprint = introspectionFingerprint(for: runtime)
        let cacheURL = introspectionDiskCacheURL(scope: scope)

        if let cacheURL,
           let cached = readCachedIntrospection(from: cacheURL, expectedFingerprint: fingerprint) {
            return cached
        }

        let built = try build()
        if let cacheURL {
            writeCachedIntrospection(built, fingerprint: fingerprint, to: cacheURL)
        }
        return built
    }

    nonisolated private static func introspectionFingerprint(for runtime: any FFmpegRuntime) -> String {
        if let processRuntime = runtime as? ProcessFFmpegRuntime {
            let fileFingerprint = OutputPathUtilities.fileFingerprint(
                for: URL(fileURLWithPath: processRuntime.path)
            )
            return "\(runtime.cacheIdentity)|\(fileFingerprint)"
        }

        let shortVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        let buildVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        return "\(runtime.cacheIdentity)|\(shortVersion)|\(buildVersion)"
    }

    nonisolated private static func introspectionDiskCacheURL(scope: String) -> URL? {
        guard let cachesDirectory = FileManager.default.urls(
            for: .cachesDirectory,
            in: .userDomainMask
        ).first else {
            return nil
        }

        let identifier = Bundle.main.bundleIdentifier ?? "MyConverter"
        return cachesDirectory
            .appendingPathComponent(identifier, isDirectory: true)
            .appendingPathComponent("FFmpegIntrospection", isDirectory: true)
            .appendingPathComponent("\(scope)-v\(introspectionCacheSchemaVersion).json")
    }

    nonisolated private static func readCachedIntrospection(
        from url: URL,
        expectedFingerprint: String
    ) -> FFmpegIntrospection? {
        guard let data = try? Data(contentsOf: url),
              let envelope = try? JSONDecoder().decode(CachedIntrospectionEnvelope.self, from: data),
              envelope.schemaVersion == introspectionCacheSchemaVersion,
              envelope.fingerprint == expectedFingerprint else {
            return nil
        }
        return envelope.introspection
    }

    nonisolated private static func writeCachedIntrospection(
        _ introspection: FFmpegIntrospection,
        fingerprint: String,
        to url: URL
    ) {
        let directory = url.deletingLastPathComponent()
        guard OutputPathUtilities.ensureDirectoryExists(directory) else { return }

        let envelope = CachedIntrospectionEnvelope(
            schemaVersion: introspectionCacheSchemaVersion,
            fingerprint: fingerprint,
            introspection: introspection
        )
        guard let data = try? JSONEncoder().encode(envelope) else { return }
        try? data.write(to: url, options: .atomic)
    }

    nonisolated static func collectMuxerExtensions(
        runtime: any FFmpegRuntime,
        muxerDescriptors: [FFmpegMuxerDescriptor],
        maxTokenLength: Int?,
        shouldInclude: (FFmpegMuxerDescriptor) -> Bool,
        fallbackExtension: @escaping @Sendable (FFmpegMuxerDescriptor) -> String?
    ) -> [String: [String]] {
        var candidates: [FFmpegMuxerDescriptor] = []
        var visited = Set<String>()
        for descriptor in muxerDescriptors {
            guard visited.insert(descriptor.name).inserted else { continue }
            guard shouldInclude(descriptor) else { continue }
            candidates.append(descriptor)
        }

        guard !candidates.isEmpty else { return [:] }

        let resolveOne: @Sendable (FFmpegMuxerDescriptor) -> [String]? = { descriptor in
            let help = FFmpegCommandCache.run(
                runtime: runtime,
                arguments: ["-hide_banner", "-h", "muxer=\(descriptor.name)"]
            )
            guard help.terminationStatus == 0 else { return nil }

            var extensions = parseMuxerExtensions(
                from: help.output,
                maxTokenLength: maxTokenLength
            )
            if extensions.isEmpty, let fallback = fallbackExtension(descriptor) {
                extensions = [fallback]
            }
            return extensions.isEmpty ? nil : extensions
        }

        #if os(macOS)
        let maxConcurrency = min(6, max(2, ProcessInfo.processInfo.activeProcessorCount))
        if runtime is ProcessFFmpegRuntime, candidates.count > 1, maxConcurrency > 1 {
            let results = LockedMuxerExtensionMap()
            let semaphore = DispatchSemaphore(value: maxConcurrency)
            let group = DispatchGroup()
            let queue = DispatchQueue.global(qos: .userInitiated)

            for descriptor in candidates {
                semaphore.wait()
                group.enter()
                queue.async {
                    defer {
                        semaphore.signal()
                        group.leave()
                    }
                    if let extensions = resolveOne(descriptor) {
                        results.set(extensions, forMuxer: descriptor.name)
                    }
                }
            }

            group.wait()
            return results.snapshot()
        }
        #endif

        var byMuxer: [String: [String]] = [:]
        for descriptor in candidates {
            if let extensions = resolveOne(descriptor) {
                byMuxer[descriptor.name] = extensions
            }
        }
        return byMuxer
    }

    nonisolated static func discoveredFormats<Format>(
        from introspection: FFmpegIntrospection,
        includeExtension: (String) -> Bool = { _ in true },
        makeFormat: (String, String) -> Format
    ) -> [Format] {
        var formats: [Format] = []

        for muxer in introspection.muxerExtensions.keys.sorted() {
            guard let extensions = introspection.muxerExtensions[muxer] else { continue }
            for fileExtension in extensions where includeExtension(fileExtension) {
                formats.append(makeFormat(fileExtension, muxer))
            }
        }

        return formats
    }
}
