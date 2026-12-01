import Foundation
import os
#if os(iOS)
import UIKit
#endif

extension ContentViewModel {
    private var defaultSuggestedOutputDirectory: URL {
        #if os(iOS)
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        #else
        FileManager.default.homeDirectoryForCurrentUser
        #endif
    }

    func abbreviatedOutputDirectoryPath(_ url: URL) -> String {
        (url.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath
    }
}

extension ContentViewModel.MediaKind {
    func selectedOutputDestinationHandle(in viewModel: ContentViewModel) -> OutputDestinationHandle? {
        if let handle = viewModel.securityScopeManager.outputDestinationHandle(for: self) {
            return handle
        }
        return selectedOutputDirectoryURL(in: viewModel).map { OutputDestinationHandle(url: $0) }
    }

    func setSelectedOutputDestinationHandle(
        _ handle: OutputDestinationHandle?,
        in viewModel: ContentViewModel
    ) {
        let previousURL = selectedOutputDirectoryURL(in: viewModel)?.standardizedFileURL
        let nextURL = handle?.url.standardizedFileURL
        viewModel.securityScopeManager.setOutputDestinationHandle(handle, for: self)
        synchronizeOutputDirectorySecurityScope(for: handle?.accessURL, in: viewModel)
        viewModel[keyPath: outputDirectoryURLKeyPath] = handle?.url
        if !isConversionBusy(in: viewModel), previousURL != nextURL {
            resetConversionOutputs(in: viewModel)
        }
    }

    func selectedOutputDirectoryURL(in viewModel: ContentViewModel) -> URL? {
        viewModel[keyPath: outputDirectoryURLKeyPath]
    }

    func setSelectedOutputDirectoryURL(_ url: URL?, in viewModel: ContentViewModel) {
        let previousURL = selectedOutputDirectoryURL(in: viewModel)?.standardizedFileURL
        let nextURL = url?.standardizedFileURL
        viewModel.securityScopeManager.clearOutputDestinationHandleIfPathChanged(for: self, newURL: url)
        let accessURL = viewModel.securityScopeManager.outputDestinationHandle(for: self)?.accessURL ?? url
        synchronizeOutputDirectorySecurityScope(for: accessURL, in: viewModel)
        viewModel[keyPath: outputDirectoryURLKeyPath] = nextURL
        if !isConversionBusy(in: viewModel), previousURL != nextURL {
            resetConversionOutputs(in: viewModel)
        }
    }

    func hasSelectedOutputDirectory(in viewModel: ContentViewModel) -> Bool {
        selectedOutputDirectoryURL(in: viewModel) != nil
    }

    @discardableResult
    func chooseOutputDirectory(in viewModel: ContentViewModel) async -> Bool {
        guard !isConversionBusy(in: viewModel) else { return false }
        let snapshot = mediaStateSnapshot(in: viewModel)
        let suggestedDirectory = selectedOutputDirectoryURL(in: viewModel)
            ?? snapshot.selectedSourceURLs.first?.deletingLastPathComponent()
            ?? viewModel.defaultSuggestedOutputDirectory

        guard let handle = await viewModel.services.outputDestinationCoordinator.chooseOutputDestination(
            suggestedDirectory: suggestedDirectory,
            outputLabel: outputLabel,
            fileCount: max(snapshot.selectedFileCount, 1)
        ) else {
            return false
        }

        setSelectedOutputDestinationHandle(handle, in: viewModel)
        return true
    }
}

// MARK: - BatchConversionEntrypoints

extension ContentViewModel {
    func performVideoConversion() async {
        await MediaKind.video.performConversion(
            in: self,
            fileExtension: selectedOutputFormatFileExtension(
                using: Self.videoOutputFormatDescriptor
            ),
            buildOutputSettings: { try self.buildVideoOutputSettings() },
            prepareBatchEnvironment: { preparedSources, outputSettings in
                await ContentViewModel.prepareVideoBatchExecutionEnvironment(
                    preparedSources: preparedSources,
                    outputSettings: outputSettings,
                    runtimeProvider: self.services.ffmpegRuntimeProvider
                )
            },
            prepareSingleSourceEnvironment: { preparedSource, outputSettings in
                await self.prepareSingleVideoBatchExecutionEnvironment(
                    preparedSource: preparedSource,
                    outputSettings: outputSettings
                )
            },
            runConversion: { preparedSource, environment, outputSettings, index, totalCount in
                let preparedContext = environment.preparedVideoSources[preparedSource.sourceID]
                return try await VideoConversionEngine.convert(
                    inputURL: preparedSource.sourceURL,
                    outputURL: preparedSource.workingOutputURL,
                    outputSettings: outputSettings,
                    inputDurationSeconds: preparedContext?.assetTrackProbe.durationSeconds,
                    ffmpegContext: environment.videoFFmpegContext,
                    preparedSourceContext: preparedContext,
                    onProgress: MediaKind.video.batchProgressHandler(
                        in: self,
                        index: index,
                        totalCount: totalCount
                    )
                )
            }
        )
    }

    func performImageConversion() async {
        await MediaKind.image.performConversion(
            in: self,
            fileExtension: selectedOutputFormatFileExtension(
                using: Self.imageOutputFormatDescriptor
            ),
            buildOutputSettings: { self.buildImageOutputSettings() },
            prepareBatchEnvironment: { preparedSources, _ in
                await ContentViewModel.prepareImageBatchExecutionEnvironment(
                    preparedSources: preparedSources,
                    runtimeProvider: self.services.ffmpegRuntimeProvider
                )
            },
            runConversion: { preparedSource, environment, outputSettings, index, totalCount in
                let fileOutputSettings: ImageOutputSettings
                if let capabilities = environment.preparedImageCapabilities[preparedSource.sourceID] {
                    fileOutputSettings = ImageOutputSettings(
                        containerFormat: outputSettings.containerFormat,
                        resolution: outputSettings.resolution,
                        compressionQuality: outputSettings.compressionQuality,
                        pngCompressionLevel: outputSettings.pngCompressionLevel,
                        preserveAnimation: outputSettings.preserveAnimation,
                        sourceIsAnimated: capabilities.frameCount > 1,
                        sourceHasAlpha: capabilities.hasAlpha
                    )
                } else {
                    fileOutputSettings = outputSettings
                }
                return try await ImageConversionEngine.convert(
                    inputURL: preparedSource.sourceURL,
                    outputURL: preparedSource.workingOutputURL,
                    outputSettings: fileOutputSettings,
                    ffmpegContext: environment.imageFFmpegContext,
                    onProgress: MediaKind.image.batchProgressHandler(
                        in: self,
                        index: index,
                        totalCount: totalCount
                    )
                )
            }
        )
    }

    func performAudioConversion() async {
        await MediaKind.audio.performConversion(
            in: self,
            fileExtension: selectedOutputFormatFileExtension(
                using: Self.audioOutputFormatDescriptor
            ),
            buildOutputSettings: { self.buildAudioOutputSettings() },
            prepareBatchEnvironment: { preparedSources, _ in
                await ContentViewModel.prepareAudioBatchExecutionEnvironment(
                    preparedSources: preparedSources,
                    runtimeProvider: self.services.ffmpegRuntimeProvider
                )
            },
            runConversion: { preparedSource, environment, outputSettings, index, totalCount in
                try await VideoConversionEngine.convertAudio(
                    inputURL: preparedSource.sourceURL,
                    outputURL: preparedSource.workingOutputURL,
                    outputSettings: outputSettings,
                    inputDurationSeconds: nil,
                    ffmpegContext: environment.videoFFmpegContext,
                    runtimeProvider: self.services.ffmpegRuntimeProvider,
                    onProgress: MediaKind.audio.batchProgressHandler(
                        in: self,
                        index: index,
                        totalCount: totalCount
                    )
                )
            }
        )
    }
}

// MARK: - BatchConversionOrchestration


extension ContentViewModel.MediaKind {
    func performMediaBatchConversion<OutputSettings: Sendable>(
        in viewModel: ContentViewModel,
        canConvert: Bool,
        missingSourceLog: String,
        fileExtension: String,
        outputLabel: String,
        preferredOutputDestination: OutputDestinationHandle?,
        preferredOutputDirectory: URL?,
        skippedSummaryPrefix: String,
        treatExportCancellationAsCancelled: Bool = false,
        startState: (OutputDestinationHandle, Bool) -> Void,
        buildOutputSettings: () throws -> OutputSettings,
        prepareBatchEnvironment: @escaping @Sendable (
            [PreparedSourceConversion],
            OutputSettings
        ) async -> ContentViewModel.BatchExecutionEnvironment,
        prepareSingleSourceEnvironment: (
            @MainActor (
                PreparedSourceConversion,
                OutputSettings
            ) async -> ContentViewModel.BatchExecutionEnvironment
        )? = nil,
        validate: @escaping @MainActor @Sendable (
            PreparedSourceConversion,
            ContentViewModel.BatchExecutionEnvironment
        ) async -> String?,
        runConversion: @escaping @MainActor @Sendable (
            PreparedSourceConversion,
            ContentViewModel.BatchExecutionEnvironment,
            OutputSettings,
            Int,
            Int
        ) async throws -> URL,
        onSavedOutput: @escaping (URL, URL, Int64?) -> Void,
        onSourceProcessed: @escaping (URL) -> Void,
        onError: (Error) -> Void,
        onSingleSourceCompletion: (() -> Void)? = nil
    ) async {
        let wasAlreadyPreparing = isPreparingConversion(in: viewModel)
        if !wasAlreadyPreparing {
            setPreparingConversion(true, in: viewModel)
        }
        defer {
            if !wasAlreadyPreparing {
                setPreparingConversion(false, in: viewModel)
            }
            #if os(iOS)
            if self == .video {
                viewModel.videoBatchExceeds4KOnOriginal = false
            }
            #endif
        }

        let primarySourceURL = sourceURL(in: viewModel)
        guard
            canConvert,
            let sourceSelection = BatchSourceSelectionPlanner.resolve(
                primarySourceURL: primarySourceURL,
                queuedSourceURLs: queuedSourceURLs(in: viewModel),
                completedSourceIDs: Set(convertedOutputURLsBySourceID(in: viewModel).keys),
                sourceIdentifier: ContentViewModelSupport.sourceIdentifier(for:)
            ),
            let primarySourceURL
        else {
            if primarySourceURL == nil {
                ContentViewModel.logger.error("\(missingSourceLog, privacy: .public)")
            }
            return
        }

        let outputSettings: OutputSettings
        do {
            outputSettings = try buildOutputSettings()
        } catch {
            onError(error)
            return
        }

        guard let resolvedOutputDirectory = await resolveBatchOutputDirectory(
            in: viewModel,
            primarySourceURL: primarySourceURL,
            preferredOutputDestination: preferredOutputDestination,
            preferredOutputDirectory: preferredOutputDirectory,
            outputLabel: outputLabel,
            fileCount: sourceSelection.sourceURLs.count
        ) else {
            return
        }

        let estimatedMultiplier: Double
        if self == .video {
            let usesProRes = viewModel.videoOptionsState.selectedVideoEncoder == .proresGPU
                || viewModel.videoOptionsState.selectedVideoEncoder == .proresCPU
            estimatedMultiplier = usesProRes ? 3.0 : 1.5
        } else {
            estimatedMultiplier = 1.2
        }
        let diskCheck = CloudAndStoragePreflight.checkDiskSpaceSufficiency(
            sourceURLs: sourceSelection.sourceURLs,
            outputDirectory: resolvedOutputDirectory.outputDirectoryAccessURL,
            estimatedOutputMultiplier: estimatedMultiplier
        )
        if !diskCheck.isSufficient {
            let requiredText = FileRowMetadataFormatter.formatByteCount(diskCheck.requiredBytes)
            let availableText = diskCheck.availableBytes.map(FileRowMetadataFormatter.formatByteCount) ?? "0 B"
            viewModel.enqueueMessageAlert(
                title: String(localized: "Not Enough Storage Space"),
                message: String(
                    localized: "Available storage (\(availableText)) may not be enough for this conversion (estimated \(requiredText) needed). Free up space and try again."
                )
            )
            return
        }

        let batchContext = await prepareBatchConversionContext(
            sourceURLs: sourceSelection.sourceURLs,
            fileExtension: fileExtension,
            outputDirectory: resolvedOutputDirectory
        )
        guard let batchContext else {
            return
        }

        defer { batchContext.stopAccessingBatchDirectory() }

        do {
            try Task.checkCancellation()
        } catch {
            return
        }

        startState(resolvedOutputDirectory.destinationHandle, sourceSelection.shouldResumePartialBatch)
        let shouldRequestNotificationsImmediately = self == .video || batchContext.preparedSources.count > 1
        let notificationAuthTask = Task {
            if !shouldRequestNotificationsImmediately {
                try? await Task.sleep(for: .seconds(2))
            }
            guard !Task.isCancelled else { return }
            await ConversionNotificationManager.shared.requestAuthorizationIfNeeded()
        }
        defer {
            notificationAuthTask.cancel()
        }

        let initialCompletedCount = convertedOutputURLsBySourceID(in: viewModel).count
        let initialProcessedCount = processedSourceIDs(in: viewModel).count

        #if os(macOS)
        let activityToken = ProcessInfo.processInfo.beginActivity(
            options: [
                .userInitiated,
                .idleSystemSleepDisabled,
                .automaticTerminationDisabled,
                .suddenTerminationDisabled
            ],
            reason: "Converting media files"
        )
        defer {
            ProcessInfo.processInfo.endActivity(activityToken)
        }
        #elseif os(iOS)
        viewModel.acquireIdleTimerDisable()
        defer {
            viewModel.releaseIdleTimerDisable()
        }
        let kind = self
        let fileCount = batchContext.preparedSources.count
        let backgroundSession = IOSContinuedConversionTaskManager.shared.beginSession(
            title: String(localized: "Converting \(outputLabel)"),
            subtitle: fileCount == 1
                ? String(localized: "1 file")
                : String(localized: "\(fileCount) files")
        ) { [weak viewModel] in
            if let viewModel {
                viewModel.enqueueAlert(.iosBackgroundExpiration())
                kind.cancelConversion(in: viewModel)
            }
        }
        viewModel.taskState.activeBackgroundSessionsByKind[self] = backgroundSession
        var backgroundSessionSucceeded = false
        defer {
            viewModel.taskState.activeBackgroundSessionsByKind.removeValue(forKey: self)
            backgroundSession.end(success: backgroundSessionSucceeded)
        }
        #endif

        var didEncounterError = false
        let handleError: (Error) -> Void = { error in
            let isTreatedAsCancelled: Bool
            if treatExportCancellationAsCancelled, case ConversionError.exportCancelled = error {
                isTreatedAsCancelled = true
            } else {
                isTreatedAsCancelled = false
            }
            if !isTreatedAsCancelled {
                didEncounterError = true
            }
            onError(error)
        }

        if batchContext.preparedSources.count == 1,
           let preparedSource = batchContext.preparedSources.first,
           let prepareSingleSourceEnvironment {
            defer { onSingleSourceCompletion?() }
            await executeSingleSourceConversion(
                in: viewModel,
                preparedSource: preparedSource,
                outputSettings: outputSettings,
                prepareSingleSourceEnvironment: prepareSingleSourceEnvironment,
                skippedSummaryPrefix: skippedSummaryPrefix,
                treatExportCancellationAsCancelled: treatExportCancellationAsCancelled,
                validate: validate,
                runConversion: runConversion,
                onSavedOutput: onSavedOutput,
                onSourceProcessed: onSourceProcessed,
                onError: handleError
            )
        } else {
            let batchEnvironment = await detachedTaskValue(priority: .userInitiated) {
                await prepareBatchEnvironment(
                    batchContext.preparedSources,
                    outputSettings
                )
            }
            await executeBatchConversion(
                in: viewModel,
                preparedSources: batchContext.preparedSources,
                batchEnvironment: batchEnvironment,
                skippedSummaryPrefix: skippedSummaryPrefix,
                treatExportCancellationAsCancelled: treatExportCancellationAsCancelled,
                validate: validate,
                runConversion: { preparedSource, environment, index, totalCount in
                    try await runConversion(preparedSource, environment, outputSettings, index, totalCount)
                },
                onSavedOutput: onSavedOutput,
                onSourceProcessed: onSourceProcessed,
                onError: handleError
            )
        }

        guard !Task.isCancelled else { return }
        let newlyConvertedCount = max(
            0,
            convertedOutputURLsBySourceID(in: viewModel).count - initialCompletedCount
        )
        let newlyProcessedCount = max(
            0,
            processedSourceIDs(in: viewModel).count - initialProcessedCount
        )
        let skippedCount = max(0, newlyProcessedCount - newlyConvertedCount)
        let errorMessage = conversionErrorMessage(in: viewModel)
        #if os(iOS)
        backgroundSessionSucceeded = !didEncounterError && (newlyConvertedCount > 0 || errorMessage == nil)
        #endif
        let notificationErrorMessage = errorMessage
            ?? (didEncounterError
                ? String(localized: "Conversion could not complete with the current settings.")
                : nil)
        await ConversionNotificationManager.shared.postCompletionNotificationIfInBackground(
            convertedCount: newlyConvertedCount,
            skippedCount: skippedCount,
            errorMessage: notificationErrorMessage
        )
    }
}

// MARK: - BatchConversionWorkflow

extension ContentViewModel.MediaKind {
    func performConversion<OutputSettings: Sendable>(
        in viewModel: ContentViewModel,
        fileExtension: String,
        buildOutputSettings: () throws -> OutputSettings,
        prepareBatchEnvironment: @escaping @Sendable (
            [PreparedSourceConversion],
            OutputSettings
        ) async -> ContentViewModel.BatchExecutionEnvironment,
        prepareSingleSourceEnvironment: (
            @MainActor @Sendable (
                PreparedSourceConversion,
                OutputSettings
            ) async -> ContentViewModel.BatchExecutionEnvironment
        )? = nil,
        runConversion: @escaping @MainActor @Sendable (
            PreparedSourceConversion,
            ContentViewModel.BatchExecutionEnvironment,
            OutputSettings,
            Int,
            Int
        ) async throws -> URL
    ) async {
        let validationMessage = validationMessage(in: viewModel)
        let canConvert = canStartConversion(
            in: viewModel,
            validationMessage: validationMessage,
            allowPreparing: true
        )

        await performMediaBatchConversion(
            in: viewModel,
            canConvert: canConvert,
            missingSourceLog: missingSourceLog,
            fileExtension: fileExtension,
            outputLabel: outputLabel,
            preferredOutputDestination: selectedOutputDestinationHandle(in: viewModel),
            preferredOutputDirectory: selectedOutputDirectoryURL(in: viewModel),
            skippedSummaryPrefix: skippedSummaryPrefix,
            treatExportCancellationAsCancelled: treatExportCancellationAsCancelled,
            startState: { destinationHandle, preserveCompletedOutputs in
                self.setSelectedOutputDestinationHandle(destinationHandle, in: viewModel)
                self.prepareConversionStartState(
                    in: viewModel,
                    preserveCompletedOutputs: preserveCompletedOutputs
                )
            },
            buildOutputSettings: buildOutputSettings,
            prepareBatchEnvironment: prepareBatchEnvironment,
            prepareSingleSourceEnvironment: prepareSingleSourceEnvironment,
            validate: { preparedSource, environment in
                await self.validatePreparedSourceOutputSettings(
                    in: viewModel,
                    source: preparedSource,
                    environment: environment
                )
            },
            runConversion: runConversion,
            onSavedOutput: { sourceURL, savedURL, outputSizeBytes in
                self.appendConvertedOutput(
                    savedURL,
                    outputSizeBytes: outputSizeBytes,
                    from: sourceURL,
                    in: viewModel
                )
            },
            onSourceProcessed: { sourceURL in
                self.markProcessedSource(sourceURL, in: viewModel)
            },
            onError: { error in
                self.applyConversionError(
                    error,
                    in: viewModel,
                    logPrefix: self.errorLogPrefix,
                    treatExportCancellationAsCancelled: self.treatExportCancellationAsCancelled,
                    includeDebugInfo: self.includeDebugInfo
                )
            },
            onSingleSourceCompletion: {
                self.clearPreparedSingleVideoSelection(in: viewModel)
            }
        )
    }
}

// MARK: - SingleSourceBatchConversion

extension ContentViewModel.MediaKind {
    func executeSingleSourceConversion<OutputSettings: Sendable>(
        in viewModel: ContentViewModel,
        preparedSource: PreparedSourceConversion,
        outputSettings: OutputSettings,
        prepareSingleSourceEnvironment: @escaping @MainActor (
            PreparedSourceConversion,
            OutputSettings
        ) async -> ContentViewModel.BatchExecutionEnvironment,
        skippedSummaryPrefix: String,
        treatExportCancellationAsCancelled: Bool = false,
        validate: @escaping @MainActor @Sendable (
            PreparedSourceConversion,
            ContentViewModel.BatchExecutionEnvironment
        ) async -> String?,
        runConversion: @escaping @MainActor @Sendable (
            PreparedSourceConversion,
            ContentViewModel.BatchExecutionEnvironment,
            OutputSettings,
            Int,
            Int
        ) async throws -> URL,
        onSavedOutput: @escaping (URL, URL, Int64?) -> Void,
        onSourceProcessed: @escaping (URL) -> Void,
        onError: (Error) -> Void
    ) async {
        setTotalBatchCount(1, in: viewModel)
        setCurrentBatchIndex(1, in: viewModel)

        await performManagedConversionExecution(
            in: viewModel,
            treatExportCancellationAsCancelled: treatExportCancellationAsCancelled,
            onError: onError
        ) {
            let batchEnvironment = await prepareSingleSourceEnvironment(
                preparedSource,
                outputSettings
            )
            try Task.checkCancellation()

            let result = try await viewModel.processPreparedSourceConversion(
                preparedSource,
                batchEnvironment: batchEnvironment,
                validate: validate,
                runConversion: {
                    try await runConversion(
                        preparedSource,
                        batchEnvironment,
                        outputSettings,
                        0,
                        1
                    )
                }
            )

            self.setProgress(1, in: viewModel)
            switch result {
            case let .skipped(entry):
                onSourceProcessed(preparedSource.sourceURL)
                if let summary = BatchConversionSupport.skippedFilesSummary(
                    prefix: skippedSummaryPrefix,
                    entries: [entry]
                ) {
                    self.setConversionErrorMessage(summary, in: viewModel)
                    viewModel.enqueueMessageAlert(
                        title: String(localized: "Some Files Skipped"),
                        message: summary
                    )
                }
            case let .saved(savedURL, outputSizeBytes):
                onSavedOutput(preparedSource.sourceURL, savedURL, outputSizeBytes)
                onSourceProcessed(preparedSource.sourceURL)
            }
        }
    }
}
