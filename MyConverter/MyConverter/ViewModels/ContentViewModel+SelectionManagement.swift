import Foundation

extension ConverterTab {
    var mediaKind: ContentViewModel.MediaKind? {
        ContentViewModel.MediaKind(rawValue: rawValue)
    }
}

extension ContentViewModel {
    private static let selectionAnalysisDebounceDelay: Duration = .milliseconds(200)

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
    func scheduleSelectedSourceAnalysis(
        _ urls: [URL],
        applyPlaceholders: Bool = true,
        in viewModel: ContentViewModel
    ) {
        let selection = ContentViewModelSupport.uniqueStandardizedURLs(urls)
        guard !selection.isEmpty else {
            analyzeSelectedSources(selection, in: viewModel)
            return
        }

        setAnalyzing(true, in: viewModel)
        if applyPlaceholders {
            applyPlaceholderCapabilities(to: viewModel)
        }
        viewModel.scheduleDebouncedTask(
            pendingSelectionAnalysisTaskKeyPath,
            delay: ContentViewModel.selectionAnalysisDebounceDelay
        ) { viewModel in
            self.analyzeSelectedSources(selection, in: viewModel)
        }
    }

    func applySelectedSources(_ urls: [URL], in viewModel: ContentViewModel) {
        guard !isConversionBusy(in: viewModel) else { return }
        let uniqueURLs = ContentViewModelSupport.uniqueStandardizedURLs(urls)
        guard let primaryURL = uniqueURLs.first else { return }
        let primarySourceID = viewModel.sourceIdentifier(for: primaryURL)

        cancelPreflightCheck(in: viewModel)
        #if os(iOS)
        if self == .video {
            viewModel.videoBatchExceeds4KOnOriginal = false
        }
        #endif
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

    func refreshSelectionAfterSourceRemoval(
        _ urls: [URL],
        previousPrimarySourceID: String?,
        in viewModel: ContentViewModel
    ) {
        guard let primaryURL = urls.first else { return }

        let primarySourceID = viewModel.sourceIdentifier(for: primaryURL)
        if previousPrimarySourceID != primarySourceID {
            refreshSelectionAfterPrimarySourceChange(
                urls,
                previousPrimarySourceID: previousPrimarySourceID,
                in: viewModel
            )
            return
        }

        clearPreparedSingleVideoSelection(in: viewModel)
        cancelSelectionAnalysis(in: viewModel)
        resetSelectionCompatibilityState(in: viewModel)
        scheduleSelectedSourceAnalysis(urls, applyPlaceholders: false, in: viewModel)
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
        guard !isConversionBusy(in: viewModel) else { return }
        cancelPreflightCheck(in: viewModel)
        #if os(iOS)
        if self == .video {
            viewModel.videoBatchExceeds4KOnOriginal = false
        }
        #endif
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
        SecurityScopeManager.managedPhotoLibraryImportRootURL
    }

    nonisolated static func cleanupManagedTemporaryImportIfNeeded(for url: URL) {
        SecurityScopeManager.cleanupManagedTemporaryImportIfNeeded(for: url)
    }

    nonisolated static func cleanupOrphanedTemporaryImports() {
        SecurityScopeManager.cleanupOrphanedTemporaryImports()
    }
}

extension ContentViewModel.MediaKind {
    func synchronizeSourceSecurityScope(for urls: [URL], in viewModel: ContentViewModel) {
        viewModel.securityScopeManager.synchronizeSourceScope(for: urls, kind: self)
    }

    func synchronizeOutputDirectorySecurityScope(for url: URL?, in viewModel: ContentViewModel) {
        viewModel.securityScopeManager.synchronizeOutputDirectoryScope(for: url, kind: self)
    }
}
