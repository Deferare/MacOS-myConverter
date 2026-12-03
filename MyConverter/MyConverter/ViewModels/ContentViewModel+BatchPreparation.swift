import AVFoundation
import Foundation

extension ContentViewModel {
    nonisolated private static var maxConcurrentPreparationTasks: Int {
        #if os(macOS)
        min(max(4, ProcessInfo.processInfo.activeProcessorCount), 16)
        #else
        min(max(4, ProcessInfo.processInfo.activeProcessorCount), 8)
        #endif
    }

    @concurrent static func collectPreparedSourceValues<Value: Sendable>(
        from preparedSources: [PreparedSourceConversion],
        buildValue: @escaping @Sendable (PreparedSourceConversion) async -> Value
    ) async -> [String: Value] {
        guard !preparedSources.isEmpty else { return [:] }

        return await withTaskGroup(
            of: (String, Value)?.self,
            returning: [String: Value].self
        ) { group in
            var iterator = preparedSources.makeIterator()
            var prepared: [String: Value] = [:]
            prepared.reserveCapacity(preparedSources.count)

            func enqueueNext() {
                guard !Task.isCancelled, let preparedSource = iterator.next() else { return }
                group.addTask {
                    guard !Task.isCancelled else { return nil }
                    return await SecurityScopedResourceAccess.withAccess(to: preparedSource.sourceURL) {
                        guard !Task.isCancelled else { return nil }
                        let value = await buildValue(preparedSource)
                        return (preparedSource.sourceID, value)
                    }
                }
            }

            for _ in 0..<min(maxConcurrentPreparationTasks, preparedSources.count) {
                enqueueNext()
            }

            for await result in group {
                if let (sourceID, value) = result {
                    prepared[sourceID] = value
                }
                enqueueNext()
            }
            return prepared
        }
    }

    @concurrent static func prepareBatchExecutionEnvironment<Value: Sendable>(
        preparedSources: [PreparedSourceConversion],
        runtimeProvider: any FFmpegRuntimeProviding = DefaultFFmpegRuntimeProvider(),
        makeFFmpegContext: @escaping @Sendable (any FFmpegRuntimeProviding) -> FFmpegExecutionContext?,
        buildValue: @escaping @Sendable (PreparedSourceConversion) async -> Value,
        makeEnvironment: @escaping @Sendable (FFmpegExecutionContext?, [String: Value]) -> BatchExecutionEnvironment
    ) async -> BatchExecutionEnvironment {
        let ffmpegContext = makeFFmpegContext(runtimeProvider)
        let preparedValues = await collectPreparedSourceValues(
            from: preparedSources,
            buildValue: buildValue
        )
        return makeEnvironment(ffmpegContext, preparedValues)
    }
}

// MARK: - MediaBatchPreparation

extension ContentViewModel {
    nonisolated static func prepareAudioBatchExecutionEnvironment(
        preparedSources: [PreparedSourceConversion],
        runtimeProvider: any FFmpegRuntimeProviding = DefaultFFmpegRuntimeProvider()
    ) async -> BatchExecutionEnvironment {
        await prepareBatchExecutionEnvironment(
            preparedSources: preparedSources,
            runtimeProvider: runtimeProvider,
            makeFFmpegContext: { provider in
                VideoConversionEngine.makeFFmpegExecutionContext(using: provider)
            },
            buildValue: { preparedSource in
                await VideoConversionEngine.sourceCapabilitiesForAudio(
                    for: preparedSource.sourceURL,
                    runtimeProvider: runtimeProvider
                )
            },
            makeEnvironment: { ffmpegContext, preparedAudioCapabilities in
                makeBatchExecutionEnvironment(
                    videoFFmpegContext: ffmpegContext,
                    preparedAudioCapabilities: preparedAudioCapabilities
                )
            }
        )
    }

    nonisolated static func prepareImageBatchExecutionEnvironment(
        preparedSources: [PreparedSourceConversion],
        runtimeProvider: any FFmpegRuntimeProviding = DefaultFFmpegRuntimeProvider()
    ) async -> BatchExecutionEnvironment {
        await prepareBatchExecutionEnvironment(
            preparedSources: preparedSources,
            runtimeProvider: runtimeProvider,
            makeFFmpegContext: { provider in
                ImageConversionEngine.makeFFmpegExecutionContext(using: provider)
            },
            buildValue: { preparedSource in
                await ImageConversionEngine.sourceCapabilities(
                    for: preparedSource.sourceURL,
                    runtimeProvider: runtimeProvider
                )
            },
            makeEnvironment: { ffmpegContext, preparedImageCapabilities in
                makeBatchExecutionEnvironment(
                    imageFFmpegContext: ffmpegContext,
                    preparedImageCapabilities: preparedImageCapabilities
                )
            }
        )
    }
}

// MARK: - VideoBatchPreparation

extension ContentViewModel {
    @concurrent static func prepareVideoSourceContext(
        for sourceURL: URL,
        outputFileType: AVFileType?,
        stagedInputLease: FFmpegStagingSupport.StagedInputLease? = nil,
        assetTrackProbe: VideoConversionEngine.AssetTrackProbe? = nil,
        runtimeProvider: any FFmpegRuntimeProviding = DefaultFFmpegRuntimeProvider()
    ) async -> VideoConversionEngine.PreparedSourceContext {
        let resolvedAssetTrackProbe: VideoConversionEngine.AssetTrackProbe
        if let assetTrackProbe {
            resolvedAssetTrackProbe = assetTrackProbe
        } else {
            resolvedAssetTrackProbe = await VideoConversionEngine.assetTrackProbe(
                for: sourceURL
            )
        }
        let sourceCapabilities = await VideoConversionEngine.sourceCapabilities(
            for: sourceURL,
            stagedInputLease: stagedInputLease,
            runtimeProvider: runtimeProvider
        )

        let candidatePresets: [String]?
        if let outputFileType,
           resolvedAssetTrackProbe.isReadable,
           resolvedAssetTrackProbe.hasVideoTrack {
            let asset = AVURLAsset(url: sourceURL)
            candidatePresets = await VideoConversionEngine.compatibleExportPresets(
                for: asset,
                preferredPresets: VideoConversionEngine.preferredExportPresets,
                outputFileType: outputFileType
            )
        } else {
            candidatePresets = nil
        }

        return VideoConversionEngine.PreparedSourceContext(
            sourceCapabilities: sourceCapabilities,
            assetTrackProbe: resolvedAssetTrackProbe,
            candidatePresets: candidatePresets,
            stagedInputLease: stagedInputLease
        )
    }

    @concurrent static func prepareVideoBatchExecutionEnvironment(
        preparedSources: [PreparedSourceConversion],
        outputSettings: VideoOutputSettings,
        runtimeProvider: any FFmpegRuntimeProviding = DefaultFFmpegRuntimeProvider()
    ) async -> BatchExecutionEnvironment {
        let ffmpegContext = VideoConversionEngine.makeFFmpegExecutionContext(using: runtimeProvider)
        // Skip AVAssetExportSession preset pre-probing (4 probes/file) when FFmpeg is available;
        // macOS encodes via FFmpeg and iOS uses AVAssetReader/AVAssetWriter + FFmpeg, while the
        // rare AVAssetExportSession fallback computes compatible presets lazily if ever reached.
        let outputFileType = (ffmpegContext == nil) ? outputSettings.containerFormat.avFileType : nil
        let preparedVideoSources = await collectPreparedSourceValues(
            from: preparedSources,
            buildValue: { preparedSource in
                await prepareVideoSourceContext(
                    for: preparedSource.sourceURL,
                    outputFileType: outputFileType,
                    runtimeProvider: runtimeProvider
                )
            }
        )
        return makeBatchExecutionEnvironment(
            videoFFmpegContext: ffmpegContext,
            preparedVideoSources: preparedVideoSources
        )
    }

    func prepareSingleVideoBatchExecutionEnvironment(
        preparedSource: PreparedSourceConversion,
        outputSettings _: VideoOutputSettings
    ) async -> BatchExecutionEnvironment {
        let preparedContext: VideoConversionEngine.PreparedSourceContext
        if let preparedSelection = await prepareSelectedSingleVideoSelectionIfNeeded(
            for: preparedSource.sourceURL
        ) {
            preparedContext = preparedSelection.preparedSourceContext
        } else {
            let runtimeProvider = services.ffmpegRuntimeProvider
            preparedContext = await SecurityScopedResourceAccess.withAccess(to: preparedSource.sourceURL) {
                await Self.prepareVideoSourceContext(
                    for: preparedSource.sourceURL,
                    outputFileType: nil,
                    runtimeProvider: runtimeProvider
                )
            }
        }

        let runtimeProvider = services.ffmpegRuntimeProvider
        let ffmpegContext = await detachedTaskValue(priority: .userInitiated) {
            VideoConversionEngine.makeFFmpegExecutionContext(
                using: runtimeProvider
            )
        }

        return Self.makeBatchExecutionEnvironment(
            videoFFmpegContext: ffmpegContext,
            preparedVideoSources: [preparedSource.sourceID: preparedContext]
        )
    }
}

// MARK: - SingleVideoPreparation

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
                stagedInputLease = try? await FFmpegStagingSupport.acquireLeaseAsync(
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
                assetTrackProbe: assetTrackProbe,
                runtimeProvider: runtimeProvider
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

// MARK: - BatchDestinationResolution

extension ContentViewModel {
    nonisolated struct ResolvedBatchOutputDirectory: Sendable {
        let destinationHandle: OutputDestinationHandle

        var outputDirectoryURL: URL { destinationHandle.url }
        var outputDirectoryAccessURL: URL { destinationHandle.accessURL }
    }
}

extension ContentViewModel.MediaKind {
    func resolveBatchOutputDirectory(
        in viewModel: ContentViewModel,
        primarySourceURL: URL,
        preferredOutputDestination: OutputDestinationHandle?,
        preferredOutputDirectory: URL?,
        outputLabel: String,
        fileCount: Int
    ) async -> ContentViewModel.ResolvedBatchOutputDirectory? {
        if let preferredOutputDirectory {
            let standardizedDirectory = preferredOutputDirectory.standardizedFileURL
            let handle: OutputDestinationHandle
            if let preferredOutputDestination,
               preferredOutputDestination.url.standardizedFileURL == standardizedDirectory {
                handle = preferredOutputDestination
            } else {
                handle = OutputDestinationHandle(url: standardizedDirectory)
            }
            return ContentViewModel.ResolvedBatchOutputDirectory(destinationHandle: handle)
        }

        guard let selectedDestination = await viewModel.services.outputDestinationCoordinator.chooseOutputDestination(
            suggestedDirectory: primarySourceURL.deletingLastPathComponent(),
            outputLabel: outputLabel,
            fileCount: fileCount
        ) else {
            return nil
        }

        return ContentViewModel.ResolvedBatchOutputDirectory(destinationHandle: selectedDestination)
    }

    func prepareBatchConversionContext(
        sourceURLs: [URL],
        fileExtension: String,
        outputDirectory: ContentViewModel.ResolvedBatchOutputDirectory
    ) async -> PreparedBatchConversionContext? {
        await detachedTaskValue(priority: .userInitiated) {
            BatchConversionSupport.prepareContext(
                sourceURLs: sourceURLs,
                fileExtension: fileExtension,
                outputDirectoryURL: outputDirectory.outputDirectoryURL,
                outputDirectoryAccessURL: outputDirectory.outputDirectoryAccessURL
            )
        }
    }
}
