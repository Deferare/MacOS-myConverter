import Foundation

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
        let sessionDirectory = root.appendingPathComponent(
            currentLaunchSessionDirectoryName,
            isDirectory: true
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
                .appendingPathComponent(identifier, isDirectory: true)
                .appendingPathComponent("Working", isDirectory: true)
            if ensureDirectoryExists(workingDirectory) {
                markExcludedFromBackup(workingDirectory)
                return workingDirectory
            }
        }

        let fallbackDirectory = fileManager.temporaryDirectory
            .appendingPathComponent("MyConverterWorking", isDirectory: true)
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
