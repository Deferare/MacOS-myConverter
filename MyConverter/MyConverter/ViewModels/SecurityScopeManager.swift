import Foundation

@MainActor
final class SecurityScopeManager {
    private struct RetainedSecurityScopedURL {
        let url: URL
        let shouldStopAccessing: Bool
        var retainCount: Int
    }

    private var retainedByPath: [String: RetainedSecurityScopedURL] = [:]
    private var pathsByKind: [ContentViewModel.MediaKind: Set<String>] = [:]
    private var parentDirectoryPathsByKind: [ContentViewModel.MediaKind: Set<String>] = [:]
    private var outputDirectoryPathByKind: [ContentViewModel.MediaKind: String] = [:]
    private var outputDestinationHandleByKind: [ContentViewModel.MediaKind: OutputDestinationHandle] = [:]

    nonisolated private static let currentLaunchSessionDirectoryName = "session-\(UUID().uuidString)"

    nonisolated static var managedPhotoLibraryImportsBaseURL: URL {
        URL.temporaryDirectory
            .appending(path: "PhotoLibraryImports", directoryHint: .isDirectory)
            .standardizedFileURL
    }

    nonisolated static var managedPhotoLibraryImportRootURL: URL {
        managedPhotoLibraryImportsBaseURL
            .appending(path: currentLaunchSessionDirectoryName, directoryHint: .isDirectory)
            .standardizedFileURL
    }

    nonisolated static func cleanupManagedTemporaryImportIfNeeded(for url: URL) {
        let standardizedURL = url.standardizedFileURL
        let rootPath = managedPhotoLibraryImportRootURL.path(percentEncoded: false)
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        guard standardizedURL.path(percentEncoded: false).hasPrefix(prefix) else { return }

        let fileManager = FileManager.default
        try? fileManager.removeItem(at: standardizedURL)

        var currentDirectory = standardizedURL.deletingLastPathComponent().standardizedFileURL
        while currentDirectory.path(percentEncoded: false) != rootPath,
              currentDirectory.path(percentEncoded: false).hasPrefix(prefix) {
            let contents = (try? fileManager.contentsOfDirectory(
                at: currentDirectory,
                includingPropertiesForKeys: nil,
                options: []
            )) ?? []
            guard contents.isEmpty else { break }
            try? fileManager.removeItem(at: currentDirectory)
            currentDirectory = currentDirectory.deletingLastPathComponent().standardizedFileURL
        }
    }

    nonisolated static func cleanupOrphanedTemporaryImports() {
        let baseURL = managedPhotoLibraryImportsBaseURL
        let fileManager = FileManager.default
        guard let entries = try? fileManager.contentsOfDirectory(
            at: baseURL,
            includingPropertiesForKeys: nil,
            options: []
        ) else {
            return
        }

        for entry in entries where entry.lastPathComponent != currentLaunchSessionDirectoryName {
            try? fileManager.removeItem(at: entry)
        }
    }

    func outputDestinationHandle(for kind: ContentViewModel.MediaKind) -> OutputDestinationHandle? {
        outputDestinationHandleByKind[kind]
    }

    func setOutputDestinationHandle(
        _ handle: OutputDestinationHandle?,
        for kind: ContentViewModel.MediaKind
    ) {
        outputDestinationHandleByKind[kind] = handle
    }

    func retainParentDirectoryScopes(
        _ directoryURLs: [URL],
        for kind: ContentViewModel.MediaKind
    ) {
        guard !directoryURLs.isEmpty else { return }
        var trackedPaths = parentDirectoryPathsByKind[kind] ?? []
        for directoryURL in directoryURLs {
            let path = directoryURL.standardizedFileURL.path(percentEncoded: false)
            if trackedPaths.insert(path).inserted {
                retain(directoryURL)
            }
        }
        parentDirectoryPathsByKind[kind] = trackedPaths
    }

    func synchronizeSourceScope(
        for urls: [URL],
        kind: ContentViewModel.MediaKind
    ) {
        let standardizedURLs = ContentViewModelSupport.uniqueStandardizedURLs(urls)
        let newPaths = Set(standardizedURLs.map { $0.standardizedFileURL.path(percentEncoded: false) })
        let previousPaths = pathsByKind[kind] ?? []

        let addedPaths = newPaths.subtracting(previousPaths)
        let removedPaths = previousPaths.subtracting(newPaths)

        for url in standardizedURLs where addedPaths.contains(url.standardizedFileURL.path(percentEncoded: false)) {
            retain(url)
        }

        for path in removedPaths {
            release(forPath: path)
        }

        pathsByKind[kind] = newPaths
        pruneUnusedParentDirectoryScopes(for: kind, activeSourcePaths: newPaths)
    }

    private func pruneUnusedParentDirectoryScopes(
        for kind: ContentViewModel.MediaKind,
        activeSourcePaths: Set<String>
    ) {
        guard var trackedDirectories = parentDirectoryPathsByKind[kind], !trackedDirectories.isEmpty else {
            return
        }

        var unusedDirectories: [String] = []
        for directoryPath in trackedDirectories {
            let prefix = directoryPath.hasSuffix("/") ? directoryPath : directoryPath + "/"
            let hasActiveChild = activeSourcePaths.contains { $0.hasPrefix(prefix) }
            if !hasActiveChild {
                unusedDirectories.append(directoryPath)
            }
        }

        for directoryPath in unusedDirectories {
            trackedDirectories.remove(directoryPath)
            release(forPath: directoryPath)
        }
        parentDirectoryPathsByKind[kind] = trackedDirectories
    }

    func synchronizeOutputDirectoryScope(
        for url: URL?,
        kind: ContentViewModel.MediaKind
    ) {
        let previousPath = outputDirectoryPathByKind[kind]
        let newPath = url?.standardizedFileURL.path(percentEncoded: false)

        guard previousPath != newPath else { return }

        if let url {
            retain(url)
        }

        if let previousPath {
            release(forPath: previousPath)
        }

        outputDirectoryPathByKind[kind] = newPath
    }

    func releaseAll() {
        var urlsToCleanup: [URL] = []
        urlsToCleanup.reserveCapacity(retainedByPath.count)
        for entry in retainedByPath.values {
            if entry.shouldStopAccessing {
                entry.url.stopAccessingSecurityScopedResource()
            }
            urlsToCleanup.append(entry.url)
        }
        retainedByPath.removeAll()
        pathsByKind.removeAll()
        parentDirectoryPathsByKind.removeAll()
        outputDirectoryPathByKind.removeAll()
        outputDestinationHandleByKind.removeAll()
        if !urlsToCleanup.isEmpty {
            Task.detached(priority: .utility) {
                for url in urlsToCleanup {
                    Self.cleanupManagedTemporaryImportIfNeeded(for: url)
                }
            }
        }
    }

    private func retain(_ url: URL) {
        let path = url.standardizedFileURL.path(percentEncoded: false)
        if var existing = retainedByPath[path] {
            existing.retainCount += 1
            if !existing.shouldStopAccessing, url.startAccessingSecurityScopedResource() {
                existing = RetainedSecurityScopedURL(
                    url: url,
                    shouldStopAccessing: true,
                    retainCount: existing.retainCount
                )
            }
            retainedByPath[path] = existing
            return
        }

        let shouldStopAccessing = url.startAccessingSecurityScopedResource()
        retainedByPath[path] = RetainedSecurityScopedURL(
            url: url,
            shouldStopAccessing: shouldStopAccessing,
            retainCount: 1
        )
    }

    private func release(forPath path: String) {
        guard var existing = retainedByPath[path] else { return }

        existing.retainCount -= 1
        guard existing.retainCount <= 0 else {
            retainedByPath[path] = existing
            return
        }

        if existing.shouldStopAccessing {
            existing.url.stopAccessingSecurityScopedResource()
        }
        let urlToCleanup = existing.url
        Task.detached(priority: .utility) {
            Self.cleanupManagedTemporaryImportIfNeeded(for: urlToCleanup)
        }
        retainedByPath.removeValue(forKey: path)
    }
}
