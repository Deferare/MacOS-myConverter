import Foundation

extension ContentViewModel.MediaKind {
    private struct SourceAnalysisBehavior {
        let analyzeSelectionCompatibility: (ContentViewModel, [URL]) -> Void
    }

    private static let sourceAnalysisBehaviorByKind: [Self: SourceAnalysisBehavior] = [
        .video: SourceAnalysisBehavior { viewModel, urls in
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
                fetchCapabilities: { await VideoConversionEngine.sourceCapabilities(for: $0) },
                availableFormats: { $0.availableOutputFormats },
                warningMessage: { $0.warningMessage },
                errorMessage: { $0.errorMessage },
                formatNormalizedID: { $0.normalizedID },
                deduplicatedAndSorted: { VideoFormatOption.deduplicatedAndSorted($0) },
                noCommonFormatsMessage: "No common output container is available for the selected files.",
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
        },
        .image: SourceAnalysisBehavior { viewModel, urls in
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
                fetchCapabilities: { await ImageConversionEngine.sourceCapabilities(for: $0) },
                availableFormats: { $0.availableOutputFormats },
                warningMessage: { $0.warningMessage },
                errorMessage: { $0.errorMessage },
                formatNormalizedID: { $0.normalizedID },
                deduplicatedAndSorted: { ImageFormatOption.deduplicatedAndSorted($0) },
                noCommonFormatsMessage: "No common output format is available for the selected files.",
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
        },
        .audio: SourceAnalysisBehavior { viewModel, urls in
            let primarySourceID = ContentViewModelSupport.uniqueStandardizedURLs(urls)
                .first
                .map(viewModel.sourceIdentifier(for:))

            Self.audio.analyzeSourceCompatibility(
                in: viewModel,
                urls: urls,
                formatDescriptor: ContentViewModel.audioOutputFormatDescriptor,
                fetchCapabilities: { await VideoConversionEngine.sourceCapabilitiesForAudio(for: $0) },
                availableFormats: { $0.availableOutputFormats },
                warningMessage: { $0.warningMessage },
                errorMessage: { $0.errorMessage },
                formatNormalizedID: { $0.normalizedID },
                deduplicatedAndSorted: { AudioFormatOption.deduplicatedAndSorted($0) },
                noCommonFormatsMessage: "No common audio output format is available for the selected files.",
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
    ]

    private var sourceAnalysisBehavior: SourceAnalysisBehavior {
        Self.sourceAnalysisBehaviorByKind[self] ?? Self.sourceAnalysisBehaviorByKind[.video]!
    }

    func analyzeSelectionCompatibility(in viewModel: ContentViewModel, urls: [URL]) {
        sourceAnalysisBehavior.analyzeSelectionCompatibility(viewModel, urls)
    }
}
