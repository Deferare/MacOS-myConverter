import AVFoundation
import Foundation
import os

extension ContentViewModel.MediaKind {
    func launchConversionTask(
        in viewModel: ContentViewModel,
        operation: @escaping @MainActor () async -> Void
    ) {
        guard conversionTask(in: viewModel) == nil else { return }
        guard !isConversionBusy(in: viewModel) else { return }

        setPreparingConversion(true, in: viewModel)
        setConversionTask(Task { @MainActor [weak viewModel] in
            defer {
                if let viewModel {
                    self.setPreparingConversion(false, in: viewModel)
                    self.clearConversionTask(in: viewModel)
                }
            }
            await operation()
        }, in: viewModel)
    }

    func cancelConversionTask(in viewModel: ContentViewModel) {
        guard let task = conversionTask(in: viewModel) else { return }
        task.cancel()
    }

    func clearConversionTask(in viewModel: ContentViewModel) {
        setConversionTask(nil, in: viewModel)
    }

    func startConversion(in viewModel: ContentViewModel) {
        cancelPreflightCheck(in: viewModel)
        launchConversionTask(in: viewModel) { [weak viewModel] in
            if let viewModel {
                await self.performConversion(in: viewModel)
            }
        }
    }

    #if os(iOS)
    func startIOSConversionWithPreflight(in viewModel: ContentViewModel) {
        guard !isConversionBusy(in: viewModel), !isCheckingPreflight(in: viewModel) else { return }
        let selectedFormat = viewModel.videoOptionsState.selectedOutputFormat
        let selectedEncoder = viewModel.videoOptionsState.selectedVideoEncoder
        guard self == .video,
              !selectedFormat.usesGIFPalettePipeline,
              viewModel.videoOptionsState.selectedResolution == .original,
              let outputSettings = try? viewModel.buildVideoOutputSettings() else {
            viewModel.videoBatchExceeds4KOnOriginal = false
            startConversion(in: viewModel)
            return
        }

        let urls = mediaStateSnapshot(in: viewModel).selectedSourceURLs
        let expectedSourceIDs = urls.map(viewModel.sourceIdentifier(for:))
        runPreflightCheck(in: viewModel) {
            let (hasOversizedVideo, requires4KDownscale) = await detachedTaskValue(priority: .userInitiated) {
                await VideoConversionEngine.inspectIOSOversizedVideoPreflight(
                    urls: urls,
                    outputSettings: outputSettings
                )
            }
            guard !Task.isCancelled else { return }
            let currentSourceIDs = self.mediaStateSnapshot(in: viewModel).selectedSourceURLs
                .map(viewModel.sourceIdentifier(for:))
            guard currentSourceIDs == expectedSourceIDs,
                  !currentSourceIDs.isEmpty,
                  viewModel.videoOptionsState.selectedResolution == .original,
                  viewModel.videoOptionsState.selectedOutputFormat == selectedFormat,
                  viewModel.videoOptionsState.selectedVideoEncoder == selectedEncoder else {
                return
            }
            if requires4KDownscale {
                viewModel.videoBatchExceeds4KOnOriginal = false
                viewModel.enqueueAlert(.ios4KDownscalePrompt())
            } else {
                viewModel.videoBatchExceeds4KOnOriginal = hasOversizedVideo
                self.startConversion(in: viewModel)
            }
        }
    }
    #endif

    func cancelConversion(in viewModel: ContentViewModel) {
        cancelPreflightCheck(in: viewModel)
        cancelConversionTask(in: viewModel)
    }

    func runPreflightCheck(
        in viewModel: ContentViewModel,
        operation: @escaping @MainActor () async -> Void
    ) {
        guard !isConversionBusy(in: viewModel), !isCheckingPreflight(in: viewModel) else { return }
        cancelPreflightCheck(in: viewModel)
        setCheckingPreflight(true, in: viewModel)
        let token = UUID()
        let task = Task { @MainActor [weak viewModel] in
            defer {
                if let viewModel, viewModel.taskState.preflightTasksByKind[self]?.token == token {
                    viewModel.taskState.preflightTasksByKind[self] = nil
                    self.setCheckingPreflight(false, in: viewModel)
                }
            }
            await operation()
        }
        viewModel.taskState.preflightTasksByKind[self] = ContentViewModel.TaskState.PreflightTaskEntry(
            token: token,
            task: task
        )
    }

    func cancelPreflightCheck(in viewModel: ContentViewModel) {
        viewModel.taskState.preflightTasksByKind[self]?.task.cancel()
        viewModel.taskState.preflightTasksByKind[self] = nil
        setCheckingPreflight(false, in: viewModel)
    }
}

// MARK: - ConversionProgress

extension ContentViewModel {
    func setProgress(_ rawProgress: Double, at keyPath: ReferenceWritableKeyPath<ContentViewModel, Double>) {
        let clamped = clampedProgress(rawProgress)
        let current = self[keyPath: keyPath]
        guard current != clamped else { return }
        self[keyPath: keyPath] = clamped
        PerformanceSignpost.event("ProgressPublish")
    }

}

extension ContentViewModel.MediaKind {
    nonisolated
    func batchProgressHandler(
        in viewModel: ContentViewModel,
        index: Int,
        totalCount: Int
    ) -> @Sendable (Double) async -> Void {
        { [weak viewModel] progress in
            guard let viewModel else { return }
            await self.updateBatchProgress(
                in: viewModel,
                itemProgress: progress,
                index: index,
                totalCount: totalCount
            )
        }
    }

    func setProgress(_ rawProgress: Double, in viewModel: ContentViewModel) {
        viewModel.setProgress(rawProgress, at: mediaStateDescriptor.progress)
    }

    func updateBatchProgress(
        in viewModel: ContentViewModel,
        itemProgress: Double,
        index: Int,
        totalCount: Int
    ) {
        guard isConverting(in: viewModel) else { return }
        let clampedItem = viewModel.clampedProgress(itemProgress)

        func aggregate<Format>(in state: inout ContentViewModel.MediaRuntimeState<Format>) -> Double {
            let previous = state.itemProgressByBatchIndex[index] ?? 0
            state.itemProgressByBatchIndex[index] = max(previous, clampedItem)
            let sum = state.itemProgressByBatchIndex.values.reduce(0, +)
            return max(state.conversionProgress, sum / Double(max(totalCount, 1)))
        }

        let aggregatedProgress: Double
        switch self {
        case .video:
            aggregatedProgress = aggregate(in: &viewModel.videoRuntimeState.media)
        case .image:
            aggregatedProgress = aggregate(in: &viewModel.imageRuntimeState.media)
        case .audio:
            aggregatedProgress = aggregate(in: &viewModel.audioRuntimeState.media)
        }

        setProgress(aggregatedProgress, in: viewModel)

        #if os(iOS)
        let percent = Int((min(max(aggregatedProgress, 0), 1) * 100).rounded())
        let displayIndex = min(max(currentBatchIndex(in: viewModel), 1), totalCount)
        let subtitle = totalCount > 1
            ? String(localized: "File \(displayIndex)/\(totalCount) · \(percent)%")
            : "\(percent)%"
        if let session = viewModel.taskState.activeBackgroundSessionsByKind[self] {
            session.updateProgress(aggregatedProgress, subtitle: subtitle)
        } else {
            IOSContinuedConversionTaskManager.shared.updateActiveProgress(
                aggregatedProgress,
                subtitle: subtitle
            )
        }
        #endif
    }
}

// MARK: - BatchErrorHandling

extension ContentViewModel.MediaKind {
    func applyConversionError(
        _ error: Error,
        in viewModel: ContentViewModel,
        logPrefix: String,
        treatExportCancellationAsCancelled: Bool = false,
        includeDebugInfo: Bool = false
    ) {
        if treatExportCancellationAsCancelled, case ConversionError.exportCancelled = error {
            setConversionErrorMessage(nil, in: viewModel)
            return
        }

        #if os(iOS)
        if self == .video,
           viewModel.videoBatchExceeds4KOnOriginal,
           viewModel.videoOptionsState.selectedResolution == .original,
           Self.shouldOfferIOS4KDownscalePrompt(for: error) {
            let nsError = error as NSError
            let debugSummary = (error as? ConversionError)?.debugInfo ?? nsError.localizedDescription
            ContentViewModel.logger.error(
                "iOS >4K conversion failed [\(nsError.domain, privacy: .public):\(nsError.code)]: \(debugSummary, privacy: .public)"
            )
            viewModel.videoBatchExceeds4KOnOriginal = false
            setConversionErrorMessage(nil, in: viewModel)
            viewModel.enqueueAlert(.ios4KDownscalePrompt())
            return
        }
        #endif

        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        setConversionErrorMessage(message, in: viewModel)
        viewModel.enqueueMessageAlert(
            title: String(localized: "Conversion Failed"),
            message: message
        )

        if includeDebugInfo, let conversionError = error as? ConversionError {
            ContentViewModel.logger.error("\(logPrefix, privacy: .public): \(conversionError.debugInfo, privacy: .public)")
        } else {
            ContentViewModel.logger.error("\(logPrefix, privacy: .public): \(message, privacy: .public)")
        }
    }

    #if os(iOS)
    private static func shouldOfferIOS4KDownscalePrompt(for error: Error) -> Bool {
        if error is CancellationError { return false }
        if error is CloudAndStoragePreflight.CloudDownloadError { return false }
        if error is OutputPathUtilities.SaveOutputError { return false }
        if OutputPathUtilities.isNonRetryableStorageOrPermissionError(error) { return false }
        if let conversionError = error as? ConversionError {
            switch conversionError {
            case let .exportFailed(underlying, _):
                if let underlying {
                    if OutputPathUtilities.isNonRetryableStorageOrPermissionError(underlying) {
                        return false
                    }
                    let nsError = underlying as NSError
                    if nsError.domain == AVFoundationErrorDomain {
                        let nonResolutionCodes: Set<Int> = [
                            AVError.Code.contentIsProtected.rawValue,
                            AVError.Code.contentIsNotAuthorized.rawValue,
                            AVError.Code.applicationIsNotAuthorized.rawValue,
                            AVError.Code.fileFormatNotRecognized.rawValue,
                            AVError.Code.fileFailedToParse.rawValue,
                            AVError.Code.formatUnsupported.rawValue,
                            AVError.Code.decoderNotFound.rawValue
                        ]
                        if nonResolutionCodes.contains(nsError.code) {
                            return false
                        }
                    }
                }
                return true
            case let .ffmpegFailed(_, detail):
                if FFmpegAttemptErrorClassifier.shouldAbortCodecFallbackRetries(errorDescription: detail) {
                    return false
                }
                let lower = detail.lowercased()
                if lower.contains("no space left")
                    || lower.contains("out of space")
                    || lower.contains("enospc")
                    || lower.contains("operation not permitted")
                    || lower.contains("permission denied")
                    || lower.contains("input/output error")
                    || lower.contains("device not configured")
                    || lower.contains("no such device")
                    || lower.contains("hardware accelerated av1 decoding")
                    || lower.contains("unknown encoder")
                    || lower.contains("encoder not found")
                    || lower.contains("moov atom not found")
                    || lower.contains("invalid data found")
                    || lower.contains("could not find codec parameters") {
                    return false
                }
                return true
            case .unsupportedSource, .drmProtected, .unreadableAsset,
                 .noTracksFound, .noVideoTrackFound, .invalidCustomVideoBitRate,
                 .noCompatiblePreset, .cannotCreateExportSession, .unsupportedOutputType,
                 .exportCancelled, .ffmpegUnavailable, .outputSaveFailed:
                return false
            }
        }
        return false
    }
    #endif
}

// MARK: - BatchExecutionEnvironment

extension ContentViewModel {
    struct BatchExecutionEnvironment: Sendable {
        let videoFFmpegContext: FFmpegExecutionContext?
        let imageFFmpegContext: FFmpegExecutionContext?
        let preparedVideoSources: [String: VideoConversionEngine.PreparedSourceContext]
        let preparedAudioCapabilities: [String: AudioSourceCapabilities]
        let preparedImageCapabilities: [String: ImageSourceCapabilities]
    }

    nonisolated static func makeBatchExecutionEnvironment(
        videoFFmpegContext: FFmpegExecutionContext? = nil,
        imageFFmpegContext: FFmpegExecutionContext? = nil,
        preparedVideoSources: [String: VideoConversionEngine.PreparedSourceContext] = [:],
        preparedAudioCapabilities: [String: AudioSourceCapabilities] = [:],
        preparedImageCapabilities: [String: ImageSourceCapabilities] = [:]
    ) -> BatchExecutionEnvironment {
        BatchExecutionEnvironment(
            videoFFmpegContext: videoFFmpegContext,
            imageFFmpegContext: imageFFmpegContext,
            preparedVideoSources: preparedVideoSources,
            preparedAudioCapabilities: preparedAudioCapabilities,
            preparedImageCapabilities: preparedImageCapabilities
        )
    }
}
