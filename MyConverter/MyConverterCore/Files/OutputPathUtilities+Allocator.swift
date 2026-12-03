import Darwin
import Foundation

extension OutputPathUtilities {
    nonisolated static func pathEntryExists(atPath path: String) -> Bool {
        if FileManager.default.fileExists(atPath: path) {
            return true
        }
        var statInfo = stat()
        return lstat(path, &statInfo) == 0
    }

    struct ReservedOutputAllocator {
        private let outputDirectory: URL
        private let isCaseSensitive: Bool
        private let checksDirectoryContents: Bool
        private var reservedPaths: Set<String>
        private var nextSuffixByBaseKey: [String: Int]

        nonisolated
        init(
            outputDirectory: URL,
            reservedPaths: Set<String> = [],
            checksDirectoryContents: Bool = true,
            isCaseSensitive: Bool? = nil
        ) {
            let resolvedCaseSensitivity = isCaseSensitive
                ?? OutputPathUtilities.isCaseSensitiveVolume(at: outputDirectory)
            let normalizedReservedPaths = Set(
                reservedPaths.map {
                    Self.canonicalPathKey(forPath: $0, isCaseSensitive: resolvedCaseSensitivity)
                }
            )
            self.outputDirectory = outputDirectory
            self.isCaseSensitive = resolvedCaseSensitivity
            self.checksDirectoryContents = checksDirectoryContents
            self.reservedPaths = normalizedReservedPaths
            self.nextSuffixByBaseKey = Self.makeNextSuffixIndex(
                from: normalizedReservedPaths,
                isCaseSensitive: resolvedCaseSensitivity
            )
        }

        nonisolated
        static func preloaded(for outputDirectory: URL) -> Self {
            let isCaseSensitive = OutputPathUtilities.isCaseSensitiveVolume(at: outputDirectory)
            let preloadedReservedPaths = existingDirectoryEntryPaths(in: outputDirectory)
            return Self(
                outputDirectory: outputDirectory,
                reservedPaths: preloadedReservedPaths ?? [],
                checksDirectoryContents: true,
                isCaseSensitive: isCaseSensitive
            )
        }

        nonisolated
        mutating func markOccupied(_ url: URL) {
            let canonicalPath = Self.canonicalPathKey(
                for: url,
                isCaseSensitive: isCaseSensitive
            )
            reservedPaths.insert(canonicalPath)
        }

        nonisolated
        mutating func reserveUniqueOutputURL(
            forBaseName baseName: String,
            fileExtension: String
        ) -> URL {
            let (effectiveBaseName, ext) = OutputPathUtilities.normalizedOutputComponents(
                baseName: baseName,
                fileExtension: fileExtension
            )
            let baseKey = Self.baseKey(
                forBaseName: effectiveBaseName,
                fileExtension: ext,
                isCaseSensitive: isCaseSensitive
            )
            var suffix = nextSuffixByBaseKey[baseKey] ?? 0

            while true {
                let candidate = OutputPathUtilities.makeOutputCandidate(
                    forBaseName: effectiveBaseName,
                    fileExtension: ext,
                    in: outputDirectory,
                    suffix: suffix == 0 ? nil : suffix
                )

                if reserveCandidate(candidate, baseKey: baseKey, nextSuffix: suffix + 1) {
                    return candidate
                }

                suffix += 1
            }
        }

        nonisolated
        private mutating func reserveCandidate(
            _ candidate: URL,
            baseKey: String,
            nextSuffix: Int
        ) -> Bool {
            let canonicalPath = Self.canonicalPathKey(
                for: candidate,
                isCaseSensitive: isCaseSensitive
            )
            guard !reservedPaths.contains(canonicalPath) else {
                return false
            }

            if checksDirectoryContents
                && OutputPathUtilities.pathEntryExists(atPath: candidate.path(percentEncoded: false)) {
                reservedPaths.insert(canonicalPath)
                return false
            }

            reservedPaths.insert(canonicalPath)
            nextSuffixByBaseKey[baseKey] = max(nextSuffixByBaseKey[baseKey] ?? 0, nextSuffix)
            return true
        }

        nonisolated
        private static func makeNextSuffixIndex(
            from reservedPaths: Set<String>,
            isCaseSensitive: Bool
        ) -> [String: Int] {
            var indexByBaseKey: [String: Int] = [:]
            indexByBaseKey.reserveCapacity(reservedPaths.count)
            let marker = "_converted_"

            for path in reservedPaths {
                let reservedURL = URL(filePath: path, directoryHint: .notDirectory)
                let rawBaseName = reservedURL.deletingPathExtension().lastPathComponent
                let ext = reservedURL.pathExtension
                let directKey = baseKey(
                    forBaseName: rawBaseName,
                    fileExtension: ext,
                    isCaseSensitive: isCaseSensitive
                )
                indexByBaseKey[directKey] = max(indexByBaseKey[directKey] ?? 0, 1)

                if let markerRange = rawBaseName.range(of: marker, options: .backwards) {
                    let digitsPart = rawBaseName[markerRange.upperBound...]
                    if !digitsPart.isEmpty,
                       digitsPart.allSatisfy({ $0.isASCII && $0.isNumber }),
                       let parsedIndex = Int(digitsPart),
                       parsedIndex > 0,
                       parsedIndex < Int.max {
                        let stem = String(rawBaseName[..<markerRange.lowerBound])
                        if !stem.isEmpty {
                            let stemKey = baseKey(
                                forBaseName: stem,
                                fileExtension: ext,
                                isCaseSensitive: isCaseSensitive
                            )
                            indexByBaseKey[stemKey] = max(indexByBaseKey[stemKey] ?? 0, parsedIndex + 1)
                        }
                    }
                }
            }

            return indexByBaseKey
        }

        nonisolated
        private static func canonicalPathKey(for url: URL, isCaseSensitive: Bool) -> String {
            canonicalPathKey(forPath: url.standardizedFileURL.path(percentEncoded: false), isCaseSensitive: isCaseSensitive)
        }

        nonisolated
        private static func canonicalPathKey(forPath path: String, isCaseSensitive: Bool) -> String {
            isCaseSensitive ? path : path.lowercased()
        }

        nonisolated
        private static func baseKey(
            forBaseName baseName: String,
            fileExtension: String,
            isCaseSensitive: Bool
        ) -> String {
            let normalizedBase = isCaseSensitive ? baseName : baseName.lowercased()
            let ext = fileExtension.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return "\(normalizedBase)|\(ext)"
        }
    }

    nonisolated static func isCaseSensitiveVolume(at directoryURL: URL) -> Bool {
        let values = try? directoryURL.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
        return values?.volumeSupportsCaseSensitiveNames ?? false
    }

    nonisolated static func existingDirectoryEntryPaths(in directoryURL: URL) -> Set<String>? {
        guard let existingURLs = try? FileManager.default.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: nil,
            options: [.skipsSubdirectoryDescendants]
        ) else {
            return nil
        }

        return Set(existingURLs.map { $0.standardizedFileURL.path(percentEncoded: false) })
    }

    nonisolated static func makeOutputCandidate(
        forBaseName baseName: String,
        fileExtension: String,
        in outputDirectory: URL,
        suffix: Int?
    ) -> URL {
        let filename = generatedFilenameComponent(
            baseName: baseName,
            fileExtension: fileExtension,
            suffix: suffix.map { "_converted_\($0)" } ?? ""
        )
        return outputDirectory.appending(path: filename, directoryHint: .notDirectory)
    }

    nonisolated static func uniqueNonCollidingDestinationURL(
        for destinationURL: URL
    ) -> URL {
        guard pathEntryExists(atPath: destinationURL.path(percentEncoded: false)) else {
            return destinationURL
        }

        let directoryURL = destinationURL.deletingLastPathComponent()
        let baseName = sourceBaseName(for: destinationURL, fallback: "output")
        var allocator = ReservedOutputAllocator.preloaded(for: directoryURL)
        return allocator.reserveUniqueOutputURL(
            forBaseName: baseName,
            fileExtension: destinationURL.pathExtension
        )
    }
}
