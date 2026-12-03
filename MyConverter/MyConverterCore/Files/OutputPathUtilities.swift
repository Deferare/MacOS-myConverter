import Foundation
import Synchronization

enum OutputPathUtilities {
    struct PreparedWorkingOutput: Sendable {
        let url: URL
        let strategy: WorkingOutputStrategy
    }

    enum SaveOutputError: Error {
        case outputSaveFailed(path: String, message: String)
    }

    enum StagedInputError: Error {
        case stagingDirectoryCreationFailed(path: String, message: String)
        case stagingCopyFailed(sourcePath: String, destinationPath: String, message: String)
    }
}

extension OutputPathUtilities.SaveOutputError: LocalizedError {
    var errorDescription: String? {
        guard case let .outputSaveFailed(_, message) = self else {
            return nil
        }
        if message.localizedCaseInsensitiveContains("no space left")
            || message.localizedCaseInsensitiveContains("out of space")
            || message.localizedCaseInsensitiveContains("ENOSPC") {
            return String(localized: "Not enough storage space to save the converted file.")
        }
        if message.localizedCaseInsensitiveContains("read-only")
            || message.localizedCaseInsensitiveContains("EROFS") {
            return String(localized: "The selected volume or drive is read-only.")
        }
        if message.localizedCaseInsensitiveContains("no such file")
            || message.localizedCaseInsensitiveContains("not configured")
            || message.localizedCaseInsensitiveContains("no such device")
            || message.localizedCaseInsensitiveContains("input/output error")
            || message.localizedCaseInsensitiveContains("volume") {
            return String(localized: "The output folder or external drive is no longer available.")
        }
        return String(localized: "Failed to save output file. Please check app storage permissions.")
    }
}

// MARK: - Naming

extension OutputPathUtilities {
    nonisolated private static let maximumGeneratedFilenameComponentBytes = 180

    nonisolated static func sourceBaseName(for sourceURL: URL, fallback: String) -> String {
        let rawBaseName = sourceURL.deletingPathExtension()
            .lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = normalizedGeneratedBaseName(rawBaseName, fallback: fallback)
        return boundedFilenameStem(
            normalized,
            maxUTF8Length: maximumGeneratedFilenameComponentBytes
        )
    }

    nonisolated static func temporaryOutputURL(
        for sourceURL: URL,
        fileExtension: String
    ) -> URL {
        let baseName = sourceBaseName(for: sourceURL, fallback: "output")
        let filename = generatedFilenameComponent(
            baseName: baseName,
            fileExtension: fileExtension,
            suffix: "_working_\(UUID().uuidString)"
        )
        return workingDirectoryURL()
            .appending(path: filename, directoryHint: .notDirectory)
    }

    nonisolated static func normalizedOutputComponents(
        baseName: String,
        fileExtension: String
    ) -> (baseName: String, fileExtension: String) {
        let effectiveBaseName = normalizedGeneratedBaseName(baseName, fallback: "output")
        let ext = fileExtension.trimmingCharacters(in: .whitespacesAndNewlines)
        return (effectiveBaseName, ext)
    }

    nonisolated static func hiddenWorkingFilename(for destinationURL: URL) -> String {
        let stem = destinationURL.pathExtension.isEmpty
            ? destinationURL.lastPathComponent
            : destinationURL.deletingPathExtension().lastPathComponent
        return generatedFilenameComponent(
            baseName: normalizedGeneratedBaseName(stem, fallback: "output"),
            fileExtension: destinationURL.pathExtension,
            prefix: ".",
            suffix: ".myconverter-working-\(UUID().uuidString)"
        )
    }

    nonisolated static func normalizedGeneratedBaseName(
        _ baseName: String,
        fallback: String
    ) -> String {
        var normalized = baseName.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.isEmpty {
            normalized = fallback
        }

        let generatedSuffixRegex = /(?:(?:_converted_\d+)+|_working_[0-9A-Fa-f-]+|\.myconverter-working-[0-9A-Fa-f-]+)$/

        while let match = normalized.firstMatch(of: generatedSuffixRegex) {
            normalized.removeSubrange(match.range)
            normalized = normalized.trimmingCharacters(in: CharacterSet(charactersIn: " ._-"))
        }

        return normalized.isEmpty ? fallback : normalized
    }

    nonisolated static func generatedFilenameComponent(
        baseName: String,
        fileExtension: String,
        prefix: String = "",
        suffix: String = ""
    ) -> String {
        let ext = fileExtension.trimmingCharacters(in: .whitespacesAndNewlines)
        let reservedBytes = prefix.utf8.count + suffix.utf8.count + (ext.isEmpty ? 0 : ext.utf8.count + 1)
        let maxStemBytes = max(32, maximumGeneratedFilenameComponentBytes - reservedBytes)
        let safeBaseName = boundedFilenameStem(baseName, maxUTF8Length: maxStemBytes)
        let filename = "\(prefix)\(safeBaseName)\(suffix)"
        guard !ext.isEmpty else { return filename }
        return "\(filename).\(ext)"
    }

    nonisolated static func boundedFilenameStem(
        _ stem: String,
        maxUTF8Length: Int
    ) -> String {
        let trimmed = stem.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.utf8.count > maxUTF8Length else { return trimmed }

        let hash = shortStableHash(for: trimmed)
        let separator = "-"
        let reservedBytes = hash.utf8.count + separator.utf8.count
        let prefixBytes = max(16, maxUTF8Length - reservedBytes)
        let safePrefix = utf8Prefix(of: trimmed, maxLength: prefixBytes)
        return "\(safePrefix)\(separator)\(hash)"
    }

    nonisolated static func utf8Prefix(of value: String, maxLength: Int) -> String {
        guard maxLength > 0 else { return "" }

        var utf8Count = 0
        var endIndex = value.startIndex

        for character in value {
            let characterLength = String(character).utf8.count
            if utf8Count + characterLength > maxLength {
                break
            }
            utf8Count += characterLength
            endIndex = value.index(after: endIndex)
        }

        return String(value[..<endIndex])
    }

    nonisolated static func shortStableHash(for value: String) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        let prime: UInt64 = 1_099_511_628_211

        for byte in value.utf8 {
            hash ^= UInt64(byte)
            hash &*= prime
        }

        return String(hash, radix: 16, uppercase: false)
    }
}

// MARK: - FileFingerprint

extension OutputPathUtilities {
    private struct CachedFileFingerprint: Sendable {
        let value: String
        let timestamp: ContinuousClock.Instant
    }

    nonisolated private static let fileFingerprintCache = Mutex<[String: CachedFileFingerprint]>([:])
    nonisolated private static let fileFingerprintCacheTTL: Duration = .milliseconds(500)
    nonisolated private static let maxFingerprintCacheEntries = 2_048

    nonisolated static func fileFingerprint(for url: URL) -> String {
        let standardizedURL = url.standardizedFileURL
        let path = standardizedURL.path(percentEncoded: false)
        let now = ContinuousClock.now

        if let cached = fileFingerprintCache.withLock({ $0[path] }) {
            if cached.timestamp.duration(to: now) < fileFingerprintCacheTTL {
                return cached.value
            }
        }

        let resourceValues = try? standardizedURL.resourceValues(
            forKeys: [.contentModificationDateKey, .fileSizeKey]
        )
        let fileSize = resourceValues?.fileSize ?? -1
        let modificationInterval = resourceValues?.contentModificationDate?.timeIntervalSinceReferenceDate ?? -1
        let fingerprint = "\(path)|\(fileSize)|\(modificationInterval)"

        if resourceValues != nil {
            fileFingerprintCache.withLock { cache in
                if cache.count >= maxFingerprintCacheEntries {
                    cache.removeAll(keepingCapacity: true)
                }
                cache[path] = CachedFileFingerprint(
                    value: fingerprint,
                    timestamp: now
                )
            }
        }

        return fingerprint
    }
}

// MARK: - DirectoryImportExpansion

extension OutputPathUtilities {
    struct ExpandedImportURLs: Sendable {
        let files: [URL]
        let expandedDirectories: [URL]
    }

    nonisolated static func expandImportedURLs(
        _ urls: [URL],
        maxFiles: Int = 500,
        maxDepth: Int = 8,
        fileManager: FileManager = .default
    ) -> ExpandedImportURLs {
        var files: [URL] = []
        var expandedDirectories: [URL] = []
        var seenFilePaths = Set<String>()
        var seenDirectoryPaths = Set<String>()

        func appendFileIfUnique(_ fileURL: URL) {
            guard files.count < maxFiles else { return }
            let key = fileURL.standardizedFileURL.path(percentEncoded: false)
            if seenFilePaths.insert(key).inserted {
                files.append(fileURL)
            }
        }

        for url in urls {
            guard files.count < maxFiles else { break }
            let didStartAccess = url.startAccessingSecurityScopedResource()
            defer {
                if didStartAccess {
                    url.stopAccessingSecurityScopedResource()
                }
            }

            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            let isPackage = values?.isPackage == true
            let isDirectory = (values?.isDirectory ?? url.hasDirectoryPath) && !isPackage

            guard isDirectory else {
                if !isPackage {
                    appendFileIfUnique(url)
                }
                continue
            }

            let dirKey = url.standardizedFileURL.path(percentEncoded: false)
            if seenDirectoryPaths.insert(dirKey).inserted {
                expandedDirectories.append(url)
            }

            guard let enumerator = fileManager.enumerator(
                at: url,
                includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isPackageKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else {
                continue
            }

            let remainingBudget = maxFiles - files.count
            let enumerationCap = max(remainingBudget * 4, 2_000)
            var directoryFiles: [URL] = []
            while let nextObject = enumerator.nextObject(), let entryURL = nextObject as? URL {
                if directoryFiles.count >= enumerationCap {
                    break
                }
                if enumerator.level > maxDepth {
                    enumerator.skipDescendants()
                    continue
                }
                let entryValues = try? entryURL.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isPackageKey])
                if entryValues?.isPackage == true {
                    enumerator.skipDescendants()
                    continue
                }
                if entryValues?.isDirectory == true {
                    if enumerator.level >= maxDepth {
                        enumerator.skipDescendants()
                    }
                    continue
                }
                if entryValues?.isRegularFile == true {
                    directoryFiles.append(entryURL)
                }
            }

            directoryFiles.sort {
                $0.standardizedFileURL.path(percentEncoded: false)
                    .localizedStandardCompare($1.standardizedFileURL.path(percentEncoded: false)) == .orderedAscending
            }
            for fileURL in directoryFiles {
                appendFileIfUnique(fileURL)
                if files.count >= maxFiles { break }
            }
        }

        return ExpandedImportURLs(
            files: files,
            expandedDirectories: expandedDirectories
        )
    }
}
