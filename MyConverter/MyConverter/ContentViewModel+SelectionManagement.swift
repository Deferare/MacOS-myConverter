import Foundation

extension ConverterTab {
    var mediaKind: ContentViewModel.MediaKind? {
        ContentViewModel.MediaKind(rawValue: rawValue)
    }
}

extension ContentViewModel {
    private static let selectionAnalysisDebounceNanoseconds: UInt64 = 200_000_000

    func cancelTask(_ task: inout Task<Void, Never>?) {
        task?.cancel()
        task = nil
    }

    func applyStoredSettingsForSource<Settings>(
        sourceID: String,
        settingsBySourceID: [String: Settings],
        defaultSettings: @autoclosure () -> Settings,
        apply: (Settings) -> Void
    ) {
        let stored = settingsBySourceID[sourceID] ?? defaultSettings()
        apply(stored)
    }
}

extension ContentViewModel.MediaKind {
    func scheduleSelectedSourceAnalysis(_ urls: [URL], in viewModel: ContentViewModel) {
        let selection = ContentViewModelSupport.uniqueStandardizedURLs(urls)
        guard !selection.isEmpty else {
            analyzeSelectedSources(selection, in: viewModel)
            return
        }

        setAnalyzing(true, in: viewModel)
        applyPlaceholderCapabilities(to: viewModel)
        viewModel.scheduleDebouncedTask(
            pendingSelectionAnalysisTaskKeyPath,
            delayNanoseconds: ContentViewModel.selectionAnalysisDebounceNanoseconds
        ) { viewModel in
            self.analyzeSelectedSources(selection, in: viewModel)
        }
    }

    func applySelectedSources(_ urls: [URL], in viewModel: ContentViewModel) {
        guard !isConverting(in: viewModel) else { return }
        let uniqueURLs = ContentViewModelSupport.uniqueStandardizedURLs(urls)
        guard let primaryURL = uniqueURLs.first else { return }
        let primarySourceID = viewModel.sourceIdentifier(for: primaryURL)

        clearPreparedSingleVideoSelection(in: viewModel)
        cancelSelectionAnalysis(in: viewModel)
        assignSelection(uniqueURLs, in: viewModel)
        resetConversionOutputs(in: viewModel)
        resetSelectionCompatibilityState(in: viewModel)
        viewModel.settingsState.pendingStoredSettingsSourceIDByKind[self] = primarySourceID
        applyStoredSourceSettings(
            sourceID: primarySourceID,
            to: viewModel
        )
        scheduleSelectedSourceAnalysis(uniqueURLs, in: viewModel)
    }

    func refreshSelectionAfterPrimarySourceChange(
        _ urls: [URL],
        previousPrimarySourceID: String?,
        in viewModel: ContentViewModel
    ) {
        guard let primaryURL = urls.first else { return }

        let primarySourceID = viewModel.sourceIdentifier(for: primaryURL)
        guard previousPrimarySourceID != primarySourceID else {
            return
        }

        clearPreparedSingleVideoSelection(in: viewModel)
        cancelSelectionAnalysis(in: viewModel)
        resetSelectionCompatibilityState(in: viewModel)
        viewModel.settingsState.pendingStoredSettingsSourceIDByKind[self] = primarySourceID
        applyStoredSourceSettings(sourceID: primarySourceID, to: viewModel)
        scheduleSelectedSourceAnalysis(urls, in: viewModel)
    }

    func cancelPendingSelectionAnalysis(in viewModel: ContentViewModel) {
        viewModel.cancelTask(at: mediaStateDescriptor.pendingSelectionAnalysisTask)
    }

    func cancelSelectionAnalysis(in viewModel: ContentViewModel) {
        viewModel.cancelTask(at: mediaStateDescriptor.analysisTask)
        cancelPendingSelectionAnalysis(in: viewModel)
    }
}

// MARK: - SelectionResetState

extension ContentViewModel.MediaKind {
    func resetConversionOutputs(in viewModel: ContentViewModel) {
        switch self {
        case .video:
            viewModel.updateState(\.videoRuntimeState) { $0.media.resetConversionOutputs() }
        case .image:
            viewModel.updateState(\.imageRuntimeState) { $0.media.resetConversionOutputs() }
        case .audio:
            viewModel.updateState(\.audioRuntimeState) { $0.media.resetConversionOutputs() }
        }
    }

    func resetCompatibilityState(
        in viewModel: ContentViewModel,
        resetMetadata: Bool = true
    ) {
        if resetMetadata {
            resetCompatibilityMetadata(in: viewModel)
        }

        switch self {
        case .video:
            viewModel.updateState(\.videoRuntimeState) {
                $0.media.setCompatibilityMessages(warning: nil, error: nil)
            }
        case .image:
            viewModel.updateState(\.imageRuntimeState) {
                $0.media.setCompatibilityMessages(warning: nil, error: nil)
            }
        case .audio:
            viewModel.updateState(\.audioRuntimeState) {
                $0.media.setCompatibilityMessages(warning: nil, error: nil)
            }
        }
    }

    func resetSelectionCompatibilityState(in viewModel: ContentViewModel) {
        resetCompatibilityState(in: viewModel)
    }

    private func clearActivityState(
        in viewModel: ContentViewModel,
        resetBatchState: Bool
    ) {
        switch self {
        case .video:
            viewModel.updateState(\.videoRuntimeState) {
                $0.media.clearActivityState(resetBatchState: resetBatchState)
            }
        case .image:
            viewModel.updateState(\.imageRuntimeState) {
                $0.media.clearActivityState(resetBatchState: resetBatchState)
            }
        case .audio:
            viewModel.updateState(\.audioRuntimeState) {
                $0.media.clearActivityState(resetBatchState: resetBatchState)
            }
        }
    }

    func restoreIdleState(
        in viewModel: ContentViewModel,
        resetOutputs: Bool = false,
        resetBatchState: Bool = false,
        applyDefaultSettings: Bool = false
    ) {
        clearPreparedSingleVideoSelection(in: viewModel)
        cancelSelectionAnalysis(in: viewModel)

        if resetOutputs {
            resetConversionOutputs(in: viewModel)
        }

        resetCompatibilityState(in: viewModel)
        clearActivityState(in: viewModel, resetBatchState: resetBatchState)

        applyPlaceholderCapabilities(to: viewModel)

        if applyDefaultSettings {
            applyDefaultSourceSettings(to: viewModel)
        }

        markCapabilityBootstrapNeedsRefresh(in: viewModel)
        scheduleCapabilityBootstrap(in: viewModel)
    }

    func clearSelectedSource(in viewModel: ContentViewModel) {
        guard !isConverting(in: viewModel) else { return }
        viewModel.settingsState.pendingStoredSettingsSourceIDByKind[self] = nil
        clearPreparedSingleVideoSelection(in: viewModel)
        cancelSelectionAnalysis(in: viewModel)
        assignSelection([], in: viewModel)
        restoreIdleState(
            in: viewModel,
            resetOutputs: true,
            resetBatchState: true,
            applyDefaultSettings: true
        )
    }
}

// MARK: - SecurityScopedSelection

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
