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

    func recommendedBatchConcurrency(
        in viewModel: ContentViewModel,
        preparedSources: [PreparedSourceConversion] = [],
        batchEnvironment: ContentViewModel.BatchExecutionEnvironment? = nil
    ) -> Int {
        let cores = max(1, ProcessInfo.processInfo.activeProcessorCount)
        #if os(macOS)
        let isMacOS = true
        #else
        let isMacOS = false
        #endif

        switch self {
        case .image:
            let selectedFormat = viewModel.imageOptionsState.selectedOutputFormat
            let canPreserveAnimation = viewModel.imageOptionsState.preserveAnimation
                && selectedFormat.supportsAnimation
            let allItemsUseAnimatedFFmpeg: Bool
            if !canPreserveAnimation {
                allItemsUseAnimatedFFmpeg = false
            } else if !preparedSources.isEmpty,
                      let capabilitiesByID = batchEnvironment?.preparedImageCapabilities,
                      !capabilitiesByID.isEmpty {
                // Only serialize the batch when every item requires animated FFmpeg; mixed batches
                // keep parallel ImageIO/vImage workers across all cores while EmbeddedFFmpegBridge
                // safely serializes individual animated items with full multi-core threading.
                allItemsUseAnimatedFFmpeg = preparedSources.allSatisfy {
                    (capabilitiesByID[$0.sourceID]?.frameCount ?? 1) > 1
                }
            } else {
                allItemsUseAnimatedFFmpeg = viewModel.imageSourceIsAnimated
            }
            let usesSerializedFFmpeg = allItemsUseAnimatedFFmpeg
                || (!isMacOS && !ImageConversionEngine.canEncodeWithImageIO(selectedFormat))
            return HardwareCapabilitySupport.recommendedImageBatchConcurrency(
                isMacOS: isMacOS,
                processorCount: cores,
                usesAnimatedFFmpeg: usesSerializedFFmpeg
            )
        case .audio:
            #if os(iOS)
            let supportsParallelNativeAudio = VideoConversionEngine.supportsIOSNativeParallelAudioConversion(
                format: viewModel.audioOptionsState.selectedOutputFormat,
                encoder: viewModel.audioOptionsState.selectedOutputEncoder
            )
            #else
            let supportsParallelNativeAudio = false
            #endif
            return HardwareCapabilitySupport.recommendedAudioBatchConcurrency(
                isMacOS: isMacOS,
                processorCount: cores,
                supportsParallelNativeAudio: supportsParallelNativeAudio
            )
        case .video:
            let format = viewModel.videoOptionsState.selectedOutputFormat
            let encoder = viewModel.videoOptionsState.selectedVideoEncoder
            let workload: HardwareCapabilitySupport.VideoBatchWorkload
            if format.usesGIFPalettePipeline {
                workload = .gifPalette
            } else {
                switch encoder {
                case .h265GPU, .h264GPU, .proresGPU:
                    workload = .hardwareEncoded
                case .mpeg4CPU, .mpeg2CPU:
                    workload = .lowThreadCPU
                case .auto:
                    let usesHardwareAuto = VideoEncoderOption.h264GPU.isCompatible(with: format)
                        || VideoEncoderOption.h265GPU.isCompatible(with: format)
                        || VideoEncoderOption.proresGPU.isCompatible(with: format)
                    workload = usesHardwareAuto ? .hardwareEncoded : .multiThreadedCPU
                default:
                    workload = .multiThreadedCPU
                }
            }
            return HardwareCapabilitySupport.recommendedVideoBatchConcurrency(
                isMacOS: isMacOS,
                workload: workload,
                processorCount: cores
            )
        }
    }

    func executeBatchConversion(
        in viewModel: ContentViewModel,
        preparedSources: [PreparedSourceConversion],
        batchEnvironment: ContentViewModel.BatchExecutionEnvironment,
        skippedSummaryPrefix: String,
        treatExportCancellationAsCancelled: Bool = false,
        validate: @escaping @MainActor @Sendable (PreparedSourceConversion, ContentViewModel.BatchExecutionEnvironment) async -> String?,
        runConversion: @escaping @MainActor @Sendable (
            PreparedSourceConversion,
            ContentViewModel.BatchExecutionEnvironment,
            Int,
            Int
        ) async throws -> URL,
        onSavedOutput: @escaping (URL, URL, Int64?) -> Void,
        onSourceProcessed: @escaping (URL) -> Void,
        onError: (Error) -> Void
    ) async {
        let concurrency = recommendedBatchConcurrency(
            in: viewModel,
            preparedSources: preparedSources,
            batchEnvironment: batchEnvironment
        )
        let effectiveConcurrency = max(1, min(concurrency, preparedSources.count))
        let threadsPerWorker = FFmpegExecutionBudget.recommendedThreadsPerWorker(activeWorkers: effectiveConcurrency)
        setTotalBatchCount(preparedSources.count, in: viewModel)
        setCurrentBatchIndex(0, in: viewModel)

        await performManagedConversionExecution(
            in: viewModel,
            treatExportCancellationAsCancelled: treatExportCancellationAsCancelled,
            onError: onError
        ) {
            let skippedEntries = try await FFmpegExecutionBudget.$activeBatchWorkerCount.withValue(effectiveConcurrency) {
                try await FFmpegExecutionBudget.$preferredThreadCount.withValue(threadsPerWorker) {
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
            }

            self.setProgress(1, in: viewModel)
            if skippedEntries.count < preparedSources.count {
                SiriIntentDonationHelper.donateCompletedConversion(for: self, in: viewModel)
            }
            if let summary = BatchConversionSupport.skippedFilesSummary(
                prefix: skippedSummaryPrefix,
                entries: skippedEntries
            ) {
                self.setConversionErrorMessage(summary, in: viewModel)
                viewModel.enqueueMessageAlert(
                    title: String(localized: "Some Files Skipped"),
                    message: summary
                )
            }
        }
    }
}

// MARK: - BatchLoop

extension ContentViewModel {
    enum PreparedSourceExecutionResult: Sendable {
        case saved(URL, outputSizeBytes: Int64?)
        case skipped(String)
    }

    func withSourceSecurityScope<T>(
        for sourceURL: URL,
        operation: () async throws -> T
    ) async rethrows -> T {
        try await SecurityScopedResourceAccess.withAccess(to: sourceURL, operation: operation)
    }

    func processPreparedSourceConversion(
        _ preparedSource: PreparedSourceConversion,
        batchEnvironment: BatchExecutionEnvironment,
        validate: @escaping @MainActor @Sendable (PreparedSourceConversion, BatchExecutionEnvironment) async -> String?,
        runConversion: @escaping @MainActor @Sendable () async throws -> URL
    ) async throws -> PreparedSourceExecutionResult {
        try await withSourceSecurityScope(for: preparedSource.sourceURL) {
            try await CloudAndStoragePreflight.ensureUbiquitousFileDownloaded(
                at: preparedSource.sourceURL
            )

            let sourceURL = preparedSource.sourceURL
            let sourceIsReadableNonEmpty = await detachedTaskValue(priority: .userInitiated) {
                let sourcePath = sourceURL.path(percentEncoded: false)
                guard FileManager.default.fileExists(atPath: sourcePath) else {
                    return false
                }
                if let sizeBytes = FileRowMetadataLoader.fileSizeBytes(for: sourceURL),
                   sizeBytes <= 0 {
                    return false
                }
                return true
            }
            guard sourceIsReadableNonEmpty else {
                throw ConversionError.unreadableAsset
            }

            if let validationMessage = await validate(preparedSource, batchEnvironment) {
                return .skipped(
                    "\(preparedSource.sourceURL.lastPathComponent): \(validationMessage)"
                )
            }

            let workingOutputURL = preparedSource.workingOutputURL
            let directoryAccessURL = preparedSource.destinationDirectoryAccessURL
            var didCommitWorkingOutput = false
            defer {
                if !didCommitWorkingOutput {
                    Task.detached(priority: .utility) {
                        SecurityScopedResourceAccess.withAccess(to: directoryAccessURL) {
                            BatchConversionSupport.cleanupWorkingOutputIfNeeded(workingOutputURL)
                        }
                    }
                }
            }

            let output = try await runConversion()
            try Task.checkCancellation()

            let (savedURL, savedSizeBytes) = try await throwingDetachedTaskValue(priority: .userInitiated) {
                let savedURL = try BatchConversionSupport.savePreparedConvertedOutput(
                    from: output,
                    preparedSource: preparedSource
                )
                let sizeBytes = SecurityScopedResourceAccess.withAccess(to: directoryAccessURL) {
                    FileRowMetadataLoader.fileSizeBytes(for: savedURL)
                }
                return (savedURL, sizeBytes)
            }
            didCommitWorkingOutput = true
            return .saved(savedURL, outputSizeBytes: savedSizeBytes)
        }
    }

    func runBatchConversionLoop(
        preparedSources: [PreparedSourceConversion],
        batchEnvironment: BatchExecutionEnvironment,
        maxConcurrency: Int = 1,
        validate: @escaping @MainActor @Sendable (PreparedSourceConversion, BatchExecutionEnvironment) async -> String?,
        runConversion: @escaping @MainActor @Sendable (PreparedSourceConversion, BatchExecutionEnvironment, Int, Int) async throws -> URL,
        onSavedOutput: @escaping (URL, URL, Int64?) -> Void,
        onSourceProcessed: @escaping (URL) -> Void,
        onItemProgressCompleted: @escaping (Int, Int) -> Void = { _, _ in },
        onBatchIndexChanged: @escaping (Int) -> Void
    ) async throws -> [String] {
        let totalCount = max(preparedSources.count, 1)
        let effectiveConcurrency = max(1, min(maxConcurrency, preparedSources.count))

        if effectiveConcurrency == 1 {
            var skippedEntries: [String] = []
            for (index, preparedSource) in preparedSources.enumerated() {
                try Task.checkCancellation()
                onBatchIndexChanged(index + 1)

                let result = try await executeSingleBatchElement(
                    index: index,
                    totalCount: totalCount,
                    allowSkipOnFailure: preparedSources.count > 1,
                    preparedSource: preparedSource,
                    batchEnvironment: batchEnvironment,
                    validate: validate,
                    runConversion: runConversion
                )

                onItemProgressCompleted(index, totalCount)
                switch result {
                case let .skipped(skippedEntry):
                    skippedEntries.append(skippedEntry)
                case let .saved(savedURL, outputSizeBytes):
                    onSavedOutput(preparedSource.sourceURL, savedURL, outputSizeBytes)
                }
                onSourceProcessed(preparedSource.sourceURL)
            }
            return skippedEntries
        }

        onBatchIndexChanged(1)
        var skippedByIndex: [(index: Int, entry: String)] = []
        var completedCount = 0

        let allowSkipOnFailure = preparedSources.count > 1

        try await withThrowingTaskGroup(
            of: (index: Int, sourceURL: URL, result: PreparedSourceExecutionResult).self
        ) { group in
            var nextIndex = 0

            while nextIndex < effectiveConcurrency {
                let itemIndex = nextIndex
                let itemSource = preparedSources[itemIndex]
                nextIndex += 1

                group.addTask {
                    try Task.checkCancellation()
                    let result = try await self.executeSingleBatchElement(
                        index: itemIndex,
                        totalCount: totalCount,
                        allowSkipOnFailure: allowSkipOnFailure,
                        preparedSource: itemSource,
                        batchEnvironment: batchEnvironment,
                        validate: validate,
                        runConversion: runConversion
                    )
                    return (itemIndex, itemSource.sourceURL, result)
                }
            }

            do {
                while let completed = try await group.next() {
                    completedCount += 1
                    onItemProgressCompleted(completed.index, totalCount)
                    switch completed.result {
                    case let .skipped(skippedEntry):
                        skippedByIndex.append((completed.index, skippedEntry))
                    case let .saved(savedURL, outputSizeBytes):
                        onSavedOutput(completed.sourceURL, savedURL, outputSizeBytes)
                    }
                    onSourceProcessed(completed.sourceURL)
                    onBatchIndexChanged(min(completedCount + 1, totalCount))

                    if nextIndex < preparedSources.count {
                        let itemIndex = nextIndex
                        let itemSource = preparedSources[itemIndex]
                        nextIndex += 1

                        group.addTask {
                            try Task.checkCancellation()
                            let result = try await self.executeSingleBatchElement(
                                index: itemIndex,
                                totalCount: totalCount,
                                allowSkipOnFailure: allowSkipOnFailure,
                                preparedSource: itemSource,
                                batchEnvironment: batchEnvironment,
                                validate: validate,
                                runConversion: runConversion
                            )
                            return (itemIndex, itemSource.sourceURL, result)
                        }
                    }
                }
            } catch {
                group.cancelAll()
                throw error
            }
        }

        return skippedByIndex
            .sorted { $0.index < $1.index }
            .map(\.entry)
    }

    private func executeSingleBatchElement(
        index: Int,
        totalCount: Int,
        allowSkipOnFailure: Bool,
        preparedSource: PreparedSourceConversion,
        batchEnvironment: BatchExecutionEnvironment,
        validate: @escaping @MainActor @Sendable (PreparedSourceConversion, BatchExecutionEnvironment) async -> String?,
        runConversion: @escaping @MainActor @Sendable (PreparedSourceConversion, BatchExecutionEnvironment, Int, Int) async throws -> URL
    ) async throws -> PreparedSourceExecutionResult {
        do {
            return try await processPreparedSourceConversion(
                preparedSource,
                batchEnvironment: batchEnvironment,
                validate: validate,
                runConversion: {
                    try await runConversion(
                        preparedSource,
                        batchEnvironment,
                        index,
                        totalCount
                    )
                }
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch ConversionError.exportCancelled {
            throw ConversionError.exportCancelled
        } catch {
            if Self.isFatalBatchEnvironmentError(error) || !allowSkipOnFailure {
                throw error
            }
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return .skipped("\(preparedSource.sourceURL.lastPathComponent): \(message)")
        }
    }

    private static func isFatalBatchEnvironmentError(_ error: Error) -> Bool {
        if OutputPathUtilities.isNonRetryableStorageOrPermissionError(error) {
            return true
        }
        if case let OutputPathUtilities.SaveOutputError.outputSaveFailed(_, reason) = error {
            return isFatalOutputSaveReason(reason)
        }
        if let conversionError = error as? ConversionError {
            switch conversionError {
            case .ffmpegUnavailable:
                return true
            case let .exportFailed(underlying, _):
                if let underlying {
                    return OutputPathUtilities.isNonRetryableStorageOrPermissionError(underlying)
                }
                return false
            case let .outputSaveFailed(_, reason):
                return isFatalOutputSaveReason(reason)
            case let .ffmpegFailed(_, detail):
                return FFmpegAttemptErrorClassifier.isFatalEnvironmentError(errorDescription: detail)
            default:
                return false
            }
        }
        if let imageError = error as? ImageConversionError {
            switch imageError {
            case .ffmpegUnavailableForAnimatedOutput:
                return true
            case let .ffmpegFailed(_, detail):
                return FFmpegAttemptErrorClassifier.isFatalEnvironmentError(errorDescription: detail)
            default:
                return false
            }
        }
        return false
    }

    private static func isFatalOutputSaveReason(_ reason: String) -> Bool {
        if FFmpegAttemptErrorClassifier.isFatalEnvironmentError(errorDescription: reason) {
            return true
        }
        let lower = reason.lowercased()
        return lower.contains("no space left")
            || lower.contains("out of space")
            || lower.contains("enospc")
            || lower.contains("read-only")
            || lower.contains("erofs")
            || lower.contains("not configured")
            || lower.contains("no such device")
            || lower.contains("input/output error")
            || lower.contains("volume")
            || lower.contains("permission denied")
            || lower.contains("operation not permitted")
    }
}
