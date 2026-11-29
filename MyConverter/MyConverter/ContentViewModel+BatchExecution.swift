import Foundation

extension ContentViewModel.MediaKind {
    func resetCancelledConversionState(in viewModel: ContentViewModel) {
        switch self {
        case .video:
            viewModel.updateState(\.videoRuntimeState) { $0.media.resetCancelledConversion() }
        case .image:
            viewModel.updateState(\.imageRuntimeState) { $0.media.resetCancelledConversion() }
        case .audio:
            viewModel.updateState(\.audioRuntimeState) { $0.media.resetCancelledConversion() }
        }
    }

    func performManagedConversionExecution(
        in viewModel: ContentViewModel,
        treatExportCancellationAsCancelled: Bool = false,
        onError: (Error) -> Void,
        operation: () async throws -> Void
    ) async {
        do {
            defer {
                finishConversionState(in: viewModel)
            }
            try Task.checkCancellation()
            try await operation()
        } catch is CancellationError {
            resetCancelledConversionState(in: viewModel)
        } catch ConversionError.exportCancelled where treatExportCancellationAsCancelled {
            resetCancelledConversionState(in: viewModel)
        } catch {
            onError(error)
        }
    }

    func recommendedBatchConcurrency(in viewModel: ContentViewModel) -> Int {
        let cores = max(1, ProcessInfo.processInfo.activeProcessorCount)
        switch self {
        case .image:
            #if os(macOS)
            return min(max(2, cores / 2), 6)
            #else
            let usesAnimatedFFmpeg = viewModel.imageSourceIsAnimated
                && viewModel.imageOptionsState.preserveAnimation
                && viewModel.imageOptionsState.selectedOutputFormat.supportsAnimation
            return usesAnimatedFFmpeg ? 1 : 2
            #endif
        case .audio:
            #if os(macOS)
            return min(max(2, cores / 2), 4)
            #else
            // In-process iOS FFmpeg serializes execution through a global lock.
            return 1
            #endif
        case .video:
            #if os(macOS)
            return viewModel.videoOptionsState.selectedVideoEncoder.isStreamCopy ? 2 : 1
            #else
            return 1
            #endif
        }
    }

    func executeBatchConversion(
        in viewModel: ContentViewModel,
        preparedSources: [PreparedSourceConversion],
        batchEnvironment: ContentViewModel.BatchExecutionEnvironment,
        skippedSummaryPrefix: String,
        treatExportCancellationAsCancelled: Bool = false,
        validate: @escaping (PreparedSourceConversion, ContentViewModel.BatchExecutionEnvironment) async -> String?,
        runConversion: @escaping (
            PreparedSourceConversion,
            ContentViewModel.BatchExecutionEnvironment,
            Int,
            Int
        ) async throws -> URL,
        onSavedOutput: @escaping (URL, URL) -> Void,
        onSourceProcessed: @escaping (URL) -> Void,
        onError: (Error) -> Void
    ) async {
        let concurrency = recommendedBatchConcurrency(in: viewModel)
        let threadsPerWorker = FFmpegExecutionBudget.recommendedThreadsPerWorker(activeWorkers: concurrency)
        setTotalBatchCount(preparedSources.count, in: viewModel)
        setCurrentBatchIndex(0, in: viewModel)

        await performManagedConversionExecution(
            in: viewModel,
            treatExportCancellationAsCancelled: treatExportCancellationAsCancelled,
            onError: onError
        ) {
            let skippedEntries = try await FFmpegExecutionBudget.$preferredThreadCount.withValue(threadsPerWorker) {
                try await viewModel.runBatchConversionLoop(
                    preparedSources: preparedSources,
                    batchEnvironment: batchEnvironment,
                    maxConcurrency: concurrency,
                    validate: validate,
                    runConversion: runConversion,
                    onSavedOutput: onSavedOutput,
                    onSourceProcessed: onSourceProcessed,
                    onItemProgressCompleted: { index, totalCount in
                        self.updateBatchProgress(
                            in: viewModel,
                            itemProgress: 1,
                            index: index,
                            totalCount: totalCount
                        )
                    },
                    onBatchIndexChanged: { index in
                        self.setCurrentBatchIndex(index, in: viewModel)
                    }
                )
            }

            self.setProgress(1, in: viewModel)
            if let summary = BatchConversionSupport.skippedFilesSummary(
                prefix: skippedSummaryPrefix,
                entries: skippedEntries
            ) {
                self.setConversionErrorMessage(summary, in: viewModel)
            }
        }
    }
}
