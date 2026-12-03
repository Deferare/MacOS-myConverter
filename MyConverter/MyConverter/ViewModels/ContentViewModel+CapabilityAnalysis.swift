import Foundation

extension ContentViewModel.MediaKind {
    func analyzeSelectionCompatibility(in viewModel: ContentViewModel, urls: [URL]) {
        switch self {
        case .video:
            let primarySourceID = ContentViewModelSupport.uniqueStandardizedURLs(urls)
                .first
                .map(viewModel.sourceIdentifier(for:))

            Self.video.analyzeSourceCompatibility(
                in: viewModel,
                urls: urls,
                formatDescriptor: ContentViewModel.videoOutputFormatDescriptor,
                resolvePreparedCapability: { [weak viewModel] selection in
                    guard let viewModel,
                          selection.count == 1,
                          let sourceURL = selection.first,
                          let prepared = await viewModel.prepareSelectedSingleVideoSelectionIfNeeded(
                            for: sourceURL
                          ) else {
                        return nil
                    }

                    return (sourceURL, prepared.preparedSourceContext.sourceCapabilities)
                },
                fetchCapabilities: { [runtimeProvider = viewModel.services.ffmpegRuntimeProvider] in
                    await VideoConversionEngine.sourceCapabilities(
                        for: $0,
                        stagedInputLease: nil,
                        runtimeProvider: runtimeProvider
                    )
                },
                availableFormats: { $0.availableOutputFormats },
                warningMessage: { $0.warningMessage },
                errorMessage: { $0.errorMessage },
                formatNormalizedID: { $0.normalizedID },
                deduplicatedAndSorted: { VideoFormatOption.deduplicatedAndSorted($0) },
                noCommonFormatsMessage: String(localized: "No common output container is available for the selected files."),
                onFormatsResolved: { [weak viewModel] resolvedFormats in
                    guard let viewModel else { return }
                    let pendingStoredID = viewModel.settingsState.pendingStoredSettingsSourceIDByKind[.video]
                    viewModel.settingsState.pendingStoredSettingsSourceIDByKind[.video] = nil

                    if let primarySourceID,
                       pendingStoredID == primarySourceID,
                       viewModel.settingsState.videoSettingsBySourceID[primarySourceID] != nil {
                        viewModel.applyAvailableOutputFormats(
                            resolvedFormats,
                            using: ContentViewModel.videoOutputFormatDescriptor
                        ) {
                            Self.video.applyStoredSourceSettings(sourceID: primarySourceID, to: viewModel)
                        }
                    } else {
                        viewModel.applyResolvedOutputFormats(
                            resolvedFormats,
                            formatDescriptor: ContentViewModel.videoOutputFormatDescriptor,
                            postSelectionUpdate: {
                                Self.video.refreshCodecOptions(in: viewModel)
                            },
                            persistSettings: {
                                Self.video.persistCurrentSourceSettingsIfNeeded(in: viewModel)
                            }
                        )
                    }
                }
            )

        case .image:
            let primarySourceID = ContentViewModelSupport.uniqueStandardizedURLs(urls)
                .first
                .map(viewModel.sourceIdentifier(for:))
            var primaryFrameCount = 0
            var primaryHasAlpha = false
            var anySourceIsAnimated = false

            Self.image.analyzeSourceCompatibility(
                in: viewModel,
                urls: urls,
                formatDescriptor: ContentViewModel.imageOutputFormatDescriptor,
                fetchCapabilities: { [runtimeProvider = viewModel.services.ffmpegRuntimeProvider] in
                    await ImageConversionEngine.sourceCapabilities(
                        for: $0,
                        runtimeProvider: runtimeProvider
                    )
                },
                availableFormats: { $0.availableOutputFormats },
                warningMessage: { $0.warningMessage },
                errorMessage: { $0.errorMessage },
                formatNormalizedID: { $0.normalizedID },
                deduplicatedAndSorted: { ImageFormatOption.deduplicatedAndSorted($0) },
                noCommonFormatsMessage: String(localized: "No common output format is available for the selected files."),
                onCapability: { [weak viewModel] source, capabilities in
                    if capabilities.frameCount > 1 {
                        anySourceIsAnimated = true
                    }
                    guard let viewModel,
                          viewModel.sourceIdentifier(for: source) == primarySourceID else {
                        return
                    }
                    primaryFrameCount = capabilities.frameCount
                    primaryHasAlpha = capabilities.hasAlpha
                },
                onFormatsResolved: { [weak viewModel] resolvedFormats in
                    guard let viewModel else { return }
                    viewModel.updateState(\.imageRuntimeState) { state in
                        state.sourceFrameCount = primaryFrameCount
                        state.sourceHasAlpha = primaryHasAlpha
                        state.anySourceIsAnimated = anySourceIsAnimated
                    }

                    let pendingStoredID = viewModel.settingsState.pendingStoredSettingsSourceIDByKind[.image]
                    viewModel.settingsState.pendingStoredSettingsSourceIDByKind[.image] = nil

                    if let primarySourceID,
                       pendingStoredID == primarySourceID,
                       viewModel.settingsState.imageSettingsBySourceID[primarySourceID] != nil {
                        viewModel.applyAvailableOutputFormats(
                            resolvedFormats,
                            using: ContentViewModel.imageOutputFormatDescriptor
                        ) {
                            Self.image.applyStoredSourceSettings(sourceID: primarySourceID, to: viewModel)
                        }
                    } else {
                        viewModel.applyResolvedOutputFormats(
                            resolvedFormats,
                            formatDescriptor: ContentViewModel.imageOutputFormatDescriptor,
                            persistSettings: {
                                Self.image.persistCurrentSourceSettingsIfNeeded(in: viewModel)
                            }
                        )
                    }
                }
            )

        case .audio:
            let primarySourceID = ContentViewModelSupport.uniqueStandardizedURLs(urls)
                .first
                .map(viewModel.sourceIdentifier(for:))

            Self.audio.analyzeSourceCompatibility(
                in: viewModel,
                urls: urls,
                formatDescriptor: ContentViewModel.audioOutputFormatDescriptor,
                fetchCapabilities: { [runtimeProvider = viewModel.services.ffmpegRuntimeProvider] in
                    await VideoConversionEngine.sourceCapabilitiesForAudio(
                        for: $0,
                        runtimeProvider: runtimeProvider
                    )
                },
                availableFormats: { $0.availableOutputFormats },
                warningMessage: { $0.warningMessage },
                errorMessage: { $0.errorMessage },
                formatNormalizedID: { $0.normalizedID },
                deduplicatedAndSorted: { AudioFormatOption.deduplicatedAndSorted($0) },
                noCommonFormatsMessage: String(localized: "No common audio output format is available for the selected files."),
                onFormatsResolved: { [weak viewModel] resolvedFormats in
                    guard let viewModel else { return }
                    let pendingStoredID = viewModel.settingsState.pendingStoredSettingsSourceIDByKind[.audio]
                    viewModel.settingsState.pendingStoredSettingsSourceIDByKind[.audio] = nil

                    if let primarySourceID,
                       pendingStoredID == primarySourceID,
                       viewModel.settingsState.audioSettingsBySourceID[primarySourceID] != nil {
                        viewModel.applyAvailableOutputFormats(
                            resolvedFormats,
                            using: ContentViewModel.audioOutputFormatDescriptor
                        ) {
                            Self.audio.applyStoredSourceSettings(sourceID: primarySourceID, to: viewModel)
                        }
                    } else {
                        viewModel.applyResolvedOutputFormats(
                            resolvedFormats,
                            formatDescriptor: ContentViewModel.audioOutputFormatDescriptor,
                            postSelectionUpdate: {
                                Self.audio.refreshCodecOptions(in: viewModel)
                            },
                            persistSettings: {
                                Self.audio.persistCurrentSourceSettingsIfNeeded(in: viewModel)
                            }
                        )
                    }
                }
            )
        }
    }
}

// MARK: - CapabilityAnalysisOrchestration

extension ContentViewModel.MediaKind {
    func resetSourceAnalysisState<Format>(
        in viewModel: ContentViewModel,
        formatDescriptor: ContentViewModel.OutputFormatDescriptor<Format>
    ) {
        setAnalyzing(false, in: viewModel)
        viewModel[keyPath: formatDescriptor.availableFormats] = []
        resetCompatibilityState(in: viewModel)
    }

    func applySourceAnalysisResolution<Format>(
        in viewModel: ContentViewModel,
        formatDescriptor: ContentViewModel.OutputFormatDescriptor<Format>,
        resolvedFormats: [Format],
        warningMessage: String?,
        errorMessage: String?
    ) {
        setAnalyzing(false, in: viewModel)
        viewModel[keyPath: formatDescriptor.availableFormats] = resolvedFormats
        setCompatibilityMessages(
            warningMessage: warningMessage,
            errorMessage: errorMessage,
            in: viewModel
        )
    }

    func analyzeSourceCompatibility<Capability: Sendable, Format: Sendable>(
        in viewModel: ContentViewModel,
        urls: [URL],
        formatDescriptor: ContentViewModel.OutputFormatDescriptor<Format>,
        resolvePreparedCapability: (@MainActor ([URL]) async -> (URL, Capability)?)? = nil,
        fetchCapabilities: @escaping @Sendable (URL) async -> Capability,
        availableFormats: @escaping @Sendable (Capability) -> [Format],
        warningMessage: @escaping @Sendable (Capability) -> String?,
        errorMessage: @escaping @Sendable (Capability) -> String?,
        formatNormalizedID: @escaping @Sendable (Format) -> String,
        deduplicatedAndSorted: @escaping @Sendable ([Format]) -> [Format],
        noCommonFormatsMessage: String,
        onCapability: ((URL, Capability) -> Void)? = nil,
        onFormatsResolved: @escaping ([Format]) -> Void
    ) {
        let selection = ContentViewModelSupport.uniqueStandardizedURLs(urls)
        let expectedSourceIDs = selection.map(viewModel.sourceIdentifier(for:))
        let expectedSourceIDSet = Set(expectedSourceIDs)
        let expectedPrimarySourceID = expectedSourceIDs.first
        let matchesExpectedSelection: @MainActor (ContentViewModel) -> Bool = { viewModel in
            let currentIDs = self.selectedSourceIDs(in: viewModel)
            return currentIDs.count == expectedSourceIDs.count
                && currentIDs.first == expectedPrimarySourceID
                && Set(currentIDs) == expectedSourceIDSet
        }
        guard !selection.isEmpty else {
            resetSourceAnalysisState(in: viewModel, formatDescriptor: formatDescriptor)
            return
        }

        cancelAnalysisTask(in: viewModel)
        setAnalyzing(true, in: viewModel)
        let analysisTask = Task { [weak viewModel] in
            var didCompleteResolution = false
            defer {
                if let viewModel, !didCompleteResolution, !Task.isCancelled {
                    if matchesExpectedSelection(viewModel) {
                        self.setAnalyzing(false, in: viewModel)
                    }
                    self.setAnalysisTask(nil, in: viewModel)
                } else if let viewModel, didCompleteResolution {
                    self.setAnalysisTask(nil, in: viewModel)
                }
            }

            guard let viewModel else { return }
            if let resolvePreparedCapability,
               let (sourceURL, capability) = await resolvePreparedCapability(selection) {
                guard !Task.isCancelled else { return }
                guard matchesExpectedSelection(viewModel) else { return }

                onCapability?(sourceURL, capability)
                let resolvedFormats = deduplicatedAndSorted(availableFormats(capability))
                let joinedWarnings = ContentViewModelSupport.joinedCapabilityMessages([
                    warningMessage(capability)
                ].compactMap(\.self))

                let joinedErrors: String?
                if let capabilityError = errorMessage(capability) {
                    joinedErrors = capabilityError
                } else if selection.count > 1 && resolvedFormats.isEmpty {
                    joinedErrors = noCommonFormatsMessage
                } else {
                    joinedErrors = nil
                }

                self.applySourceAnalysisResolution(
                    in: viewModel,
                    formatDescriptor: formatDescriptor,
                    resolvedFormats: resolvedFormats,
                    warningMessage: joinedWarnings,
                    errorMessage: joinedErrors
                )

                didCompleteResolution = true
                onFormatsResolved(resolvedFormats)
                return
            }

            guard !Task.isCancelled, matchesExpectedSelection(viewModel) else { return }

            let aggregated = await detachedTaskValue(priority: .userInitiated) {
                await ContentViewModel.aggregateSourceCapabilities(
                    for: selection,
                    fetchCapabilities: fetchCapabilities,
                    availableFormats: availableFormats,
                    warningMessage: warningMessage,
                    errorMessage: errorMessage,
                    intersect: { lhs, rhs in
                        ContentViewModelSupport.intersectFormats(
                            lhs,
                            rhs,
                            normalizedID: formatNormalizedID
                        )
                    }
                )
            }

            guard let aggregated else {
                return
            }
            guard !Task.isCancelled else { return }
            guard matchesExpectedSelection(viewModel) else { return }

            for result in aggregated.orderedResults {
                onCapability?(result.source, result.capability)
            }

            let resolvedFormats = deduplicatedAndSorted(aggregated.commonFormats)
            let joinedWarnings = ContentViewModelSupport.joinedCapabilityMessages(aggregated.warnings)
            let joinedErrors: String?
            if let resolvedErrors = ContentViewModelSupport.joinedCapabilityMessages(aggregated.errors) {
                joinedErrors = resolvedErrors
            } else if selection.count > 1 && resolvedFormats.isEmpty {
                joinedErrors = noCommonFormatsMessage
            } else {
                joinedErrors = nil
            }

            self.applySourceAnalysisResolution(
                in: viewModel,
                formatDescriptor: formatDescriptor,
                resolvedFormats: resolvedFormats,
                warningMessage: joinedWarnings,
                errorMessage: joinedErrors
            )

            didCompleteResolution = true
            onFormatsResolved(resolvedFormats)
        }
        setAnalysisTask(analysisTask, in: viewModel)
    }
}

// MARK: - CapabilityAnalysisSupport

struct IndexedCapabilityResult<Capability: Sendable>: Sendable {
    let index: Int
    let source: URL
    let capability: Capability
}

struct AggregatedSourceCapabilities<Capability: Sendable, Format: Sendable>: Sendable {
    var orderedResults: [IndexedCapabilityResult<Capability>] = []
    var commonFormats: [Format] = []
    var warnings: [String] = []
    var errors: [String] = []

    nonisolated init(
        orderedResults: [IndexedCapabilityResult<Capability>] = [],
        commonFormats: [Format] = [],
        warnings: [String] = [],
        errors: [String] = []
    ) {
        self.orderedResults = orderedResults
        self.commonFormats = commonFormats
        self.warnings = warnings
        self.errors = errors
    }
}

extension ContentViewModel {
    func applyResolvedOutputFormats<Format>(
        _ resolvedFormats: [Format],
        formatDescriptor: OutputFormatDescriptor<Format>,
        postSelectionUpdate: () -> Void = {},
        persistSettings: () -> Void
    ) {
        applyAvailableOutputFormats(resolvedFormats, using: formatDescriptor) {
            postSelectionUpdate()
        }
        persistSettings()
    }

    @concurrent static func aggregateSourceCapabilities<Capability: Sendable, Format: Sendable>(
        for selection: [URL],
        fetchCapabilities: @escaping @Sendable (URL) async -> Capability,
        availableFormats: @escaping @Sendable (Capability) -> [Format],
        warningMessage: @escaping @Sendable (Capability) -> String?,
        errorMessage: @escaping @Sendable (Capability) -> String?,
        intersect: @escaping @Sendable ([Format], [Format]) -> [Format]
    ) async -> AggregatedSourceCapabilities<Capability, Format>? {
        var isInitialized = false
        var aggregated = AggregatedSourceCapabilities<Capability, Format>()
        #if os(macOS)
        let maxConcurrentAnalyses = min(max(4, ProcessInfo.processInfo.activeProcessorCount), 16)
        #else
        let maxConcurrentAnalyses = min(max(4, ProcessInfo.processInfo.activeProcessorCount), 8)
        #endif
        let indexedResults = await withTaskGroup(
            of: IndexedCapabilityResult<Capability>?.self,
            returning: [IndexedCapabilityResult<Capability>].self
        ) { group in
            var nextIndex = 0

            func enqueueNext() {
                guard !Task.isCancelled, nextIndex < selection.count else { return }
                let index = nextIndex
                let source = selection[index]
                nextIndex += 1
                group.addTask {
                    guard !Task.isCancelled else { return nil }
                    let capability = await SecurityScopedResourceAccess.withAccess(to: source) {
                        await fetchCapabilities(source)
                    }
                    guard !Task.isCancelled else { return nil }
                    return IndexedCapabilityResult(
                        index: index,
                        source: source,
                        capability: capability
                    )
                }
            }

            for _ in 0..<min(maxConcurrentAnalyses, selection.count) {
                enqueueNext()
            }

            var results: [IndexedCapabilityResult<Capability>] = []
            results.reserveCapacity(selection.count)
            for await result in group {
                if let result {
                    results.append(result)
                }
                enqueueNext()
            }

            return results.sorted { $0.index < $1.index }
        }

        guard !Task.isCancelled else { return nil }

        for result in indexedResults {
            aggregated.orderedResults.append(result)
            let source = result.source
            let capabilities = result.capability

            let formats = availableFormats(capabilities)
            if isInitialized {
                aggregated.commonFormats = intersect(aggregated.commonFormats, formats)
            } else {
                aggregated.commonFormats = formats
                isInitialized = true
            }

            if let warning = warningMessage(capabilities) {
                aggregated.warnings.append(
                    ContentViewModelSupport.labeledCapabilityMessage(
                        warning,
                        for: source,
                        totalCount: selection.count
                    )
                )
            }
            if let error = errorMessage(capabilities) {
                aggregated.errors.append(
                    ContentViewModelSupport.labeledCapabilityMessage(
                        error,
                        for: source,
                        totalCount: selection.count
                    )
                )
            }
        }

        return aggregated
    }
}
