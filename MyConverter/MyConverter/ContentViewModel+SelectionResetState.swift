import Foundation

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
