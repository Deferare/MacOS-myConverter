import Foundation

extension ContentViewModel {
    nonisolated static var managedPhotoLibraryImportRootURL: URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("PhotoLibraryImports", isDirectory: true)
            .standardizedFileURL
    }

    nonisolated static func cleanupManagedTemporaryImportIfNeeded(for url: URL) {
        let standardizedURL = url.standardizedFileURL
        let rootPath = managedPhotoLibraryImportRootURL.path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        guard standardizedURL.path.hasPrefix(prefix) else { return }

        let parentDirectory = standardizedURL.deletingLastPathComponent().standardizedFileURL
        if parentDirectory.path != rootPath, parentDirectory.path.hasPrefix(prefix) {
            try? FileManager.default.removeItem(at: parentDirectory)
        } else {
            try? FileManager.default.removeItem(at: standardizedURL)
        }
    }

    nonisolated static func cleanupOrphanedTemporaryImports() {
        let rootURL = managedPhotoLibraryImportRootURL
        guard FileManager.default.fileExists(atPath: rootURL.path) else { return }
        try? FileManager.default.removeItem(at: rootURL)
    }

    private func retainSourceSecurityScope(for url: URL) {
        let path = url.standardizedFileURL.path
        if var existing = securityScopeState.retainedByPath[path] {
            existing.retainCount += 1
            if !existing.shouldStopAccessing, url.startAccessingSecurityScopedResource() {
                existing = RetainedSecurityScopedURL(
                    url: url,
                    shouldStopAccessing: true,
                    retainCount: existing.retainCount
                )
            }
            securityScopeState.retainedByPath[path] = existing
            return
        }

        let shouldStopAccessing = url.startAccessingSecurityScopedResource()
        securityScopeState.retainedByPath[path] = RetainedSecurityScopedURL(
            url: url,
            shouldStopAccessing: shouldStopAccessing,
            retainCount: 1
        )
    }

    private func releaseSourceSecurityScope(forPath path: String) {
        guard var existing = securityScopeState.retainedByPath[path] else { return }

        existing.retainCount -= 1
        guard existing.retainCount <= 0 else {
            securityScopeState.retainedByPath[path] = existing
            return
        }

        if existing.shouldStopAccessing {
            existing.url.stopAccessingSecurityScopedResource()
        }
        Self.cleanupManagedTemporaryImportIfNeeded(for: existing.url)
        securityScopeState.retainedByPath.removeValue(forKey: path)
    }
}

extension ContentViewModel.MediaKind {
    func synchronizeSourceSecurityScope(for urls: [URL], in viewModel: ContentViewModel) {
        let standardizedURLs = ContentViewModelSupport.uniqueStandardizedURLs(urls)
        let newPaths = Set(standardizedURLs.map { $0.standardizedFileURL.path })
        let previousPaths = viewModel.securityScopeState.pathsByKind[self] ?? []

        let addedPaths = newPaths.subtracting(previousPaths)
        let removedPaths = previousPaths.subtracting(newPaths)

        for url in standardizedURLs where addedPaths.contains(url.standardizedFileURL.path) {
            viewModel.retainSourceSecurityScope(for: url)
        }

        for path in removedPaths {
            viewModel.releaseSourceSecurityScope(forPath: path)
        }

        viewModel.securityScopeState.pathsByKind[self] = newPaths
    }

    func synchronizeOutputDirectorySecurityScope(for url: URL?, in viewModel: ContentViewModel) {
        let previousPath = viewModel.securityScopeState.outputDirectoryPathByKind[self]
        let newPath = url?.standardizedFileURL.path

        guard previousPath != newPath else { return }

        if let url {
            viewModel.retainSourceSecurityScope(for: url)
        }

        if let previousPath {
            viewModel.releaseSourceSecurityScope(forPath: previousPath)
        }

        viewModel.securityScopeState.outputDirectoryPathByKind[self] = newPath
    }
}
