import Foundation

extension ContentViewModel {
    @concurrent static func buildPreparedSingleVideoSelection(
        for sourceURL: URL,
        runtimeProvider: any FFmpegRuntimeProviding = DefaultFFmpegRuntimeProvider()
    ) async -> PreparedSingleVideoSelection? {
        let token = PerformanceSignpost.begin("SingleVideoPrepare", message: sourceURL.lastPathComponent)
        return await SecurityScopedResourceAccess.withAccess(to: sourceURL) {
            let assetTrackProbe = await VideoConversionEngine.assetTrackProbe(for: sourceURL)

            guard !Task.isCancelled else {
                PerformanceSignpost.end("SingleVideoPrepare", token: token, message: "cancelled")
                return nil
            }

            var stagedInputLease: FFmpegStagingSupport.StagedInputLease?
            if !assetTrackProbe.isReadable, VideoConversionEngine.ffmpegRuntime(using: runtimeProvider) != nil {
                stagedInputLease = try? FFmpegStagingSupport.acquireLease(
                    for: sourceURL,
                    makeError: { code, message in
                        ConversionError.ffmpegFailed(code, message)
                    }
                )
            }

            let preparedSourceContext = await Self.prepareVideoSourceContext(
                for: sourceURL,
                outputFileType: nil,
                stagedInputLease: stagedInputLease,
                assetTrackProbe: assetTrackProbe
            )

            guard !Task.isCancelled else {
                if let stagedInputLease {
                    FFmpegStagingSupport.releaseLease(stagedInputLease)
                }
                PerformanceSignpost.end("SingleVideoPrepare", token: token, message: "cancelled")
                return nil
            }

            PerformanceSignpost.end("SingleVideoPrepare", token: token, message: sourceURL.lastPathComponent)
            return PreparedSingleVideoSelection(
                sourceID: ContentViewModelSupport.sourceIdentifier(for: sourceURL),
                sourceURL: sourceURL,
                preparedSourceContext: preparedSourceContext
            )
        }
    }

    func preparedSingleVideoSelection(for sourceURL: URL) -> PreparedSingleVideoSelection? {
        let sourceID = sourceIdentifier(for: sourceURL)
        guard let prepared = selectionPreparationState.preparedSingleVideoSelection,
              prepared.sourceID == sourceID else {
            return nil
        }

        return prepared
    }

    func storePreparedSingleVideoSelection(_ prepared: PreparedSingleVideoSelection) {
        clearPreparedSingleVideoSelection()
        selectionPreparationState.preparedSingleVideoSelection = prepared
    }

    func clearPreparedSingleVideoSelection() {
        guard let prepared = selectionPreparationState.preparedSingleVideoSelection else { return }
        if let stagedInputLease = prepared.preparedSourceContext.stagedInputLease {
            FFmpegStagingSupport.releaseLease(stagedInputLease)
        }
        selectionPreparationState.preparedSingleVideoSelection = nil
    }

    func canRetainPreparedSingleVideoSelection(_ prepared: PreparedSingleVideoSelection) -> Bool {
        let selectedSourceIDs = MediaKind.video.mediaStateSnapshot(in: self)
            .selectedSourceURLs
            .map(sourceIdentifier(for:))
        return selectedSourceIDs.count == 1 && selectedSourceIDs.first == prepared.sourceID
    }

    func prepareSelectedSingleVideoSelectionIfNeeded(
        for sourceURL: URL
    ) async -> PreparedSingleVideoSelection? {
        if let prepared = preparedSingleVideoSelection(for: sourceURL) {
            PerformanceSignpost.event("SingleVideoPrepareReuse", message: sourceURL.lastPathComponent)
            return prepared
        }

        let runtimeProvider = services.ffmpegRuntimeProvider
        let prepared = await detachedTaskValue(priority: .userInitiated) {
            await Self.buildPreparedSingleVideoSelection(
                for: sourceURL,
                runtimeProvider: runtimeProvider
            )
        }

        guard let prepared else { return nil }
        guard !Task.isCancelled, canRetainPreparedSingleVideoSelection(prepared) else {
            if let stagedInputLease = prepared.preparedSourceContext.stagedInputLease {
                FFmpegStagingSupport.releaseLease(stagedInputLease)
            }
            return nil
        }

        storePreparedSingleVideoSelection(prepared)
        return prepared
    }
}

extension ContentViewModel.MediaKind {
    func clearPreparedSingleVideoSelection(in viewModel: ContentViewModel) {
        guard self == .video else { return }
        viewModel.clearPreparedSingleVideoSelection()
    }
}
