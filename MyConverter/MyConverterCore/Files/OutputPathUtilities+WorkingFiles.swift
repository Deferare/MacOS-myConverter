import Foundation
import Synchronization

extension OutputPathUtilities {
    struct PreparedStagedInput: Sendable {
        let url: URL
        let ownsStagedFile: Bool

        nonisolated init(url: URL, ownsStagedFile: Bool) {
            self.url = url
            self.ownsStagedFile = ownsStagedFile
        }
    }

    nonisolated static func stagingDirectoryURL() -> URL {
        workingDirectoryURL().appending(path: "FFmpegInput", directoryHint: .isDirectory)
    }

    nonisolated static func isManagedStagingFileURL(_ url: URL) -> Bool {
        let dirPath = stagingDirectoryURL().resolvingSymlinksInPath().standardizedFileURL.path(percentEncoded: false)
        let filePath = url.resolvingSymlinksInPath().standardizedFileURL.path(percentEncoded: false)
        let prefix = dirPath.hasSuffix("/") ? dirPath : (dirPath + "/")
        return filePath.hasPrefix(prefix)
    }

    #if os(macOS)
    private struct CachedReadableDirectoryEntry: Sendable {
        let timestamp: ContinuousClock.Instant
    }

    nonisolated private static let sandboxReadableDirectoryCache = Mutex<[String: CachedReadableDirectoryEntry]>([:])
    nonisolated private static let sandboxReadableDirectoryCacheTTL: Duration = .seconds(10)
    #endif

    nonisolated static func canReadDirectlyWithoutStagingCopy(
        _ resolvedSourceURL: URL,
        using fileManager: FileManager = .default
    ) -> Bool {
        guard fileManager.isReadableFile(atPath: resolvedSourceURL.path(percentEncoded: false)) else {
            return false
        }

        #if os(macOS)
        if ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] == nil {
            return true
        }
        let parentDirectoryPath = resolvedSourceURL.deletingLastPathComponent()
            .standardizedFileURL
            .path(percentEncoded: false)
        let now = ContinuousClock.now
        if let cached = sandboxReadableDirectoryCache.withLock({ $0[parentDirectoryPath] }),
           cached.timestamp.duration(to: now) < sandboxReadableDirectoryCacheTTL {
            return true
        }
        let directoryProbe = ProcessCommandRunner.runCommandSync(
            path: "/bin/test",
            arguments: ["-r", parentDirectoryPath]
        )
        if directoryProbe.terminationStatus == 0 {
            sandboxReadableDirectoryCache.withLock { cache in
                if cache.count >= 128 {
                    cache.removeAll(keepingCapacity: true)
                }
                cache[parentDirectoryPath] = CachedReadableDirectoryEntry(timestamp: now)
            }
            return true
        }
        let probe = ProcessCommandRunner.runCommandSync(
            path: "/bin/test",
            arguments: ["-r", resolvedSourceURL.path(percentEncoded: false)]
        )
        return probe.terminationStatus == 0
        #else
        // InProcessFFmpegRuntime executes inside the app process and shares its active file permissions.
        return true
        #endif
    }

    nonisolated static func prepareStagedInput(
        for sourceURL: URL,
        allowDirectCrossVolumeRead: Bool = true
    ) throws(StagedInputError) -> PreparedStagedInput {
        let fileManager = FileManager.default
        let stagingDirectory = stagingDirectoryURL()
        do {
            try fileManager.createDirectory(
                at: stagingDirectory,
                withIntermediateDirectories: true,
                attributes: nil
            )
        } catch {
            throw StagedInputError.stagingDirectoryCreationFailed(
                path: stagingDirectory.path(percentEncoded: false),
                message: error.localizedDescription
            )
        }

        let baseName = sourceBaseName(for: sourceURL, fallback: "input")
        let stagedFilename = generatedFilenameComponent(
            baseName: baseName,
            fileExtension: sourceURL.pathExtension,
            suffix: "_\(UUID().uuidString)"
        )
        let stagedURL = stagingDirectory.appending(path: stagedFilename, directoryHint: .notDirectory)

        do {
            return try SecurityScopedResourceAccess.withAccess(to: sourceURL) {
                let resolvedSourceURL = sourceURL.resolvingSymlinksInPath()
                do {
                    // Hard links avoid copying large media files when the source is on the same volume.
                    try fileManager.linkItem(at: resolvedSourceURL, to: stagedURL)
                    return PreparedStagedInput(url: stagedURL, ownsStagedFile: true)
                } catch {
                    if fileManager.fileExists(atPath: stagedURL.path(percentEncoded: false)) {
                        try? fileManager.removeItem(at: stagedURL)
                    }
                    // When on an external SSD, NAS, or separate volume (EXDEV), stream directly without
                    // copying multi-GB media into internal temp storage whenever FFmpeg can read it directly.
                    if allowDirectCrossVolumeRead &&
                        canReadDirectlyWithoutStagingCopy(resolvedSourceURL, using: fileManager) {
                        return PreparedStagedInput(url: resolvedSourceURL, ownsStagedFile: false)
                    }
                    do {
                        try fileManager.copyItem(at: resolvedSourceURL, to: stagedURL)
                        return PreparedStagedInput(url: stagedURL, ownsStagedFile: true)
                    } catch {
                        try? fileManager.removeItem(at: stagedURL)
                        throw error
                    }
                }
            }
        } catch {
            throw StagedInputError.stagingCopyFailed(
                sourcePath: sourceURL.path(percentEncoded: false),
                destinationPath: stagedURL.path(percentEncoded: false),
                message: error.localizedDescription
            )
        }
    }

    nonisolated static func stageInputURL(for sourceURL: URL) throws(StagedInputError) -> URL {
        try prepareStagedInput(for: sourceURL, allowDirectCrossVolumeRead: false).url
    }
}

// MARK: - WorkingDirectory

extension OutputPathUtilities {
    nonisolated private static let currentLaunchSessionDirectoryName = "session-\(UUID().uuidString)"

    nonisolated private static let cachedWorkingRootDirectoryURL: URL = {
        resolveWorkingRootDirectoryURL()
    }()

    nonisolated private static let cachedWorkingDirectoryURL: URL = {
        resolveCurrentSessionWorkingDirectoryURL()
    }()

    nonisolated static func workingDirectoryURL() -> URL {
        let cached = cachedWorkingDirectoryURL
        if ensureDirectoryExists(cached) {
            return cached
        }
        return resolveCurrentSessionWorkingDirectoryURL()
    }

    nonisolated private static func resolveCurrentSessionWorkingDirectoryURL() -> URL {
        let root = cachedWorkingRootDirectoryURL
        _ = ensureDirectoryExists(root)
        let sessionDirectory = root.appending(
            path: currentLaunchSessionDirectoryName,
            directoryHint: .isDirectory
        )
        if ensureDirectoryExists(sessionDirectory) {
            markExcludedFromBackup(sessionDirectory)
            return sessionDirectory
        }
        return root
    }

    nonisolated private static func resolveWorkingRootDirectoryURL() -> URL {
        let fileManager = FileManager.default

        if let appSupportDirectory = try? fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ) {
            let identifier = Bundle.main.bundleIdentifier ?? "MyConverter"
            let workingDirectory = appSupportDirectory
                .appending(path: identifier, directoryHint: .isDirectory)
                .appending(path: "Working", directoryHint: .isDirectory)
            if ensureDirectoryExists(workingDirectory) {
                markExcludedFromBackup(workingDirectory)
                return workingDirectory
            }
        }

        let fallbackDirectory = fileManager.temporaryDirectory
            .appending(path: "MyConverterWorking", directoryHint: .isDirectory)
        if ensureDirectoryExists(fallbackDirectory) {
            markExcludedFromBackup(fallbackDirectory)
        }
        return fallbackDirectory
    }

    nonisolated static func markExcludedFromBackup(_ url: URL) {
        var mutableURL = url
        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        try? mutableURL.setResourceValues(resourceValues)
    }

    nonisolated static func cleanupOrphanedWorkingFiles() {
        let rootDirectory = cachedWorkingRootDirectoryURL
        guard ensureDirectoryExists(rootDirectory) else { return }
        markExcludedFromBackup(rootDirectory)

        let fileManager = FileManager.default
        guard let entries = try? fileManager.contentsOfDirectory(
            at: rootDirectory,
            includingPropertiesForKeys: nil,
            options: []
        ) else {
            return
        }

        for entry in entries where entry.lastPathComponent != currentLaunchSessionDirectoryName {
            try? fileManager.removeItem(at: entry)
        }
    }

    nonisolated static func cleanupCurrentSessionWorkingFiles() {
        let rootDirectory = cachedWorkingRootDirectoryURL
        let sessionDirectory = cachedWorkingDirectoryURL
        guard sessionDirectory.standardizedFileURL != rootDirectory.standardizedFileURL else {
            return
        }
        try? FileManager.default.removeItem(at: sessionDirectory)
    }

    nonisolated static func ensureDirectoryExists(_ url: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(
                at: url,
                withIntermediateDirectories: true,
                attributes: nil
            )
            return true
        } catch {
            return false
        }
    }
}
