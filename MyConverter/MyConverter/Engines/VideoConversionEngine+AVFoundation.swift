import AVFoundation
import Foundation

extension VideoConversionEngine {
    nonisolated static func supportedOutputFormatsWithAVFoundation(for asset: AVURLAsset) async -> [VideoFormatOption] {
        await withTaskGroup(
            of: (Int, VideoFormatOption)?.self,
            returning: [VideoFormatOption].self
        ) { group in
            for (index, format) in VideoFormatOption.avFoundationDefaultFormats.enumerated() {
                guard let fileType = format.avFileType else { continue }
                group.addTask {
                    let isSupported = await hasCompatibleExportPreset(
                        for: asset,
                        preferredPresets: preferredExportPresets,
                        outputFileType: fileType
                    )
                    guard isSupported else { return nil }
                    return (index, format)
                }
            }

            var supported: [(Int, VideoFormatOption)] = []
            for await result in group {
                guard let result else { continue }
                supported.append(result)
            }

            return supported
                .sorted { $0.0 < $1.0 }
                .map(\.1)
        }
    }

    nonisolated static func ensureAssetReadable(_ asset: AVURLAsset) async throws {
        let (_, tracks) = try await loadPlayableAssetSummary(asset)
        let hasMediaTrack = tracks.contains { $0.mediaType == .video || $0.mediaType == .audio }
        if !hasMediaTrack {
            throw ConversionError.noTracksFound
        }
    }

    nonisolated static func loadPlayableAssetSummary(
        _ asset: AVURLAsset
    ) async throws -> (durationSeconds: Double?, tracks: [AVAssetTrack]) {
        let (hasProtectedContent, isPlayable, duration, tracks) = try await asset.load(
            .hasProtectedContent,
            .isPlayable,
            .duration,
            .tracks
        )
        if hasProtectedContent {
            throw ConversionError.drmProtected
        }
        guard isPlayable else {
            throw ConversionError.unreadableAsset
        }
        let seconds = CMTimeGetSeconds(duration)
        let validDuration = (seconds.isFinite && seconds > 0) ? seconds : nil
        return (validDuration, tracks)
    }

}

// MARK: - AssetTrackProbe

extension VideoConversionEngine {
    @concurrent static func assetTrackProbe(for inputURL: URL) async -> AssetTrackProbe {
        let cacheKey = assetTrackProbeCacheKey(for: inputURL)
        return await InFlightOperationSupport.loadCachedAsyncValue(
            using: sourceCapabilityCache,
            cachedValue: { $0.assetTrackProbe[cacheKey] },
            existingInFlight: { $0.assetTrackProbeInFlight[cacheKey] },
            storeInFlight: { $0.assetTrackProbeInFlight[cacheKey] = $1 },
            build: {
                await loadAssetTrackProbe(for: inputURL)
            },
            shouldCache: { $0.isReadable },
            storeCachedValue: { state, value in
                storeBoundedCacheValue(value, forKey: cacheKey, in: &state.assetTrackProbe)
            }
        )
    }

    nonisolated private static func assetTrackProbeCacheKey(for inputURL: URL) -> String {
        SecurityScopedResourceAccess.withAccess(to: inputURL) {
            OutputPathUtilities.fileFingerprint(for: inputURL)
        }
    }

    nonisolated private static func loadAssetTrackProbe(for inputURL: URL) async -> AssetTrackProbe {
        await SecurityScopedResourceAccess.withAccess(to: inputURL) {
            let asset = AVURLAsset(url: inputURL)

            do {
                let (durationSeconds, tracks) = try await loadPlayableAssetSummary(asset)
                let hasVideoTrack = tracks.contains { $0.mediaType == .video }
                let hasAudioTrack = tracks.contains { $0.mediaType == .audio }
                return AssetTrackProbe(
                    isReadable: true,
                    hasVideoTrack: hasVideoTrack,
                    hasAudioTrack: hasAudioTrack,
                    durationSeconds: durationSeconds
                )
            } catch ConversionError.drmProtected {
                return AssetTrackProbe(
                    isReadable: false,
                    hasVideoTrack: false,
                    hasAudioTrack: false,
                    durationSeconds: nil,
                    isDRMProtected: true
                )
            } catch {
                return AssetTrackProbe(
                    isReadable: false,
                    hasVideoTrack: false,
                    hasAudioTrack: false,
                    durationSeconds: nil
                )
            }
        }
    }
}

// MARK: - ExportSessionRunner

extension VideoConversionEngine {
    nonisolated static func export(
        _ session: AVAssetExportSession,
        to outputURL: URL,
        as outputFileType: AVFileType,
        preset: String,
        onProgress: @escaping ProgressHandler
    ) async throws {
        await onProgress(0)
        let token = PerformanceSignpost.begin("VideoEncode", message: preset)

        let states = session.states(updateInterval: 0.05)
        let progressTask = Task {
            for await state in states {
                if Task.isCancelled {
                    break
                }

                switch state {
                case .pending, .waiting:
                    break
                case .exporting(let progress):
                    let rawFraction = progress.fractionCompleted
                    let fractionCompleted = rawFraction.isFinite ? min(max(rawFraction, 0), 1) : 0
                    await onProgress(fractionCompleted)
                @unknown default:
                    break
                }
            }
        }
        defer {
            progressTask.cancel()
        }

        do {
            try await session.export(to: outputURL, as: outputFileType)
            progressTask.cancel()
            await progressTask.value
            PerformanceSignpost.end("VideoEncode", token: token, message: preset)
            await onProgress(1)
        } catch {
            progressTask.cancel()
            await progressTask.value
            try? OutputPathUtilities.removeFileIfExists(at: outputURL)
            if error is CancellationError || Task.isCancelled {
                PerformanceSignpost.end("VideoEncode", token: token, message: "cancelled")
            } else {
                PerformanceSignpost.end("VideoEncode", token: token, message: "failed")
            }
            try rethrowIfExportCancelled(error)
            throw ConversionError.exportFailed(underlying: error, preset: preset)
        }
    }
}

// MARK: - ExportPresetCache

extension VideoConversionEngine {
    @concurrent static func compatibleExportPresets(
        for asset: AVURLAsset,
        preferredPresets: [String],
        outputFileType: AVFileType
    ) async -> [String] {
        let cacheKey = exportPresetCompatibilityCacheKey(
            for: asset.url,
            preferredPresets: preferredPresets,
            outputFileType: outputFileType
        )
        return await InFlightOperationSupport.loadCachedAsyncValue(
            using: exportPresetCompatibilityCache,
            cachedValue: { $0.compatibility[cacheKey] },
            existingInFlight: { $0.compatibilityInFlight[cacheKey] },
            storeInFlight: { $0.compatibilityInFlight[cacheKey] = $1 },
            build: {
                await withTaskGroup(
                    of: (Int, String)?.self,
                    returning: [String].self
                ) { group in
                    for (index, preset) in preferredPresets.enumerated() {
                        group.addTask {
                            guard !Task.isCancelled else { return nil }
                            let isCompatible = await AVAssetExportSession.compatibility(
                                ofExportPreset: preset,
                                with: asset,
                                outputFileType: outputFileType
                            )
                            guard !Task.isCancelled, isCompatible else { return nil }
                            return (index, preset)
                        }
                    }

                    var compatible: [(Int, String)] = []
                    for await result in group {
                        guard let result else { continue }
                        compatible.append(result)
                    }

                    return compatible
                        .sorted { $0.0 < $1.0 }
                        .map(\.1)
                }
            },
            storeCachedValue: { state, presets in
                storeBoundedCacheValue(presets, forKey: cacheKey, in: &state.compatibility)
                storeBoundedCacheValue(!presets.isEmpty, forKey: cacheKey, in: &state.availability)
            }
        )
    }

    @concurrent static func hasCompatibleExportPreset(
        for asset: AVURLAsset,
        preferredPresets: [String],
        outputFileType: AVFileType
    ) async -> Bool {
        let cacheKey = exportPresetCompatibilityCacheKey(
            for: asset.url,
            preferredPresets: preferredPresets,
            outputFileType: outputFileType
        )

        return await InFlightOperationSupport.loadCachedAsyncValue(
            using: exportPresetCompatibilityCache,
            cachedValue: { state in
                if let cachedAvailability = state.availability[cacheKey] {
                    return cachedAvailability
                }
                if let cachedPresets = state.compatibility[cacheKey] {
                    return !cachedPresets.isEmpty
                }
                return nil
            },
            existingInFlight: { $0.availabilityInFlight[cacheKey] },
            storeInFlight: { $0.availabilityInFlight[cacheKey] = $1 },
            build: {
                for preset in preferredPresets {
                    guard !Task.isCancelled else { return false }
                    let isCompatible = await AVAssetExportSession.compatibility(
                        ofExportPreset: preset,
                        with: asset,
                        outputFileType: outputFileType
                    )
                    if isCompatible {
                        return true
                    }
                }
                return false
            },
            storeCachedValue: { state, isCompatible in
                storeBoundedCacheValue(isCompatible, forKey: cacheKey, in: &state.availability)
            }
        )
    }

    nonisolated static func exportPresetCompatibilityCacheKey(
        for inputURL: URL,
        preferredPresets: [String] = VideoConversionEngine.preferredExportPresets,
        outputFileType: AVFileType
    ) -> String {
        let presetKey = preferredPresets.joined(separator: ",")
        let fingerprint = SecurityScopedResourceAccess.withAccess(to: inputURL) {
            OutputPathUtilities.fileFingerprint(for: inputURL)
        }
        return "\(fingerprint)|\(outputFileType.rawValue)|\(presetKey)"
    }
}

// MARK: - VideoExport

extension VideoConversionEngine {
    @concurrent static func convert(
        inputURL: URL,
        outputURL: URL,
        outputSettings: VideoOutputSettings,
        inputDurationSeconds: Double?,
        ffmpegContext: FFmpegExecutionContext? = nil,
        preparedSourceContext: PreparedSourceContext? = nil,
        onProgress: @escaping ProgressHandler
    ) async throws -> URL {
        try ensureDistinctInputAndOutput(inputURL: inputURL, outputURL: outputURL)
        if preparedSourceContext?.assetTrackProbe.isDRMProtected == true {
            throw ConversionError.drmProtected
        }
        try OutputPathUtilities.removeFileIfExists(at: outputURL)
        let effectiveDurationSeconds = inputDurationSeconds ?? preparedSourceContext?.assetTrackProbe.durationSeconds
        let outputFileType = outputSettings.containerFormat.avFileType

        if outputFileType == nil {
            return try await attemptFFmpegConversionOrThrowUnavailable(
                inputURL: inputURL,
                outputURL: outputURL,
                outputSettings: outputSettings,
                inputDurationSeconds: effectiveDurationSeconds,
                ffmpegContext: ffmpegContext,
                stagedInputLease: preparedSourceContext?.stagedInputLease,
                onProgress: onProgress
            )
        }

        #if os(iOS)
        var nativeTranscodeError: Error?
        do {
            if let nativeConverted = try await attemptIOSNativeAVAssetTranscode(
                inputURL: inputURL,
                outputURL: outputURL,
                outputSettings: outputSettings,
                inputDurationSeconds: effectiveDurationSeconds,
                preparedSourceContext: preparedSourceContext,
                onProgress: onProgress
            ) {
                return nativeConverted
            }
        } catch {
            try? OutputPathUtilities.removeFileIfExists(at: outputURL)
            try rethrowIfExportCancelled(error)
            if OutputPathUtilities.isNonRetryableStorageOrPermissionError(error)
                || !shouldFallbackToFFmpeg(after: error) {
                throw error
            }
            nativeTranscodeError = error
        }
        #endif

        if let converted = try await attemptFFmpegConversion(
            inputURL: inputURL,
            outputURL: outputURL,
            outputSettings: outputSettings,
            inputDurationSeconds: effectiveDurationSeconds,
            ffmpegContext: ffmpegContext,
            stagedInputLease: preparedSourceContext?.stagedInputLease,
            onProgress: onProgress
        ) {
            return converted
        }

        #if os(iOS)
        if let nativeTranscodeError {
            throw nativeTranscodeError
        }
        #endif

        // FFmpeg was either unavailable or did not support this container format; fall back to AVFoundation.
        let ffmpegMissing = ffmpegContext == nil && !isFFmpegAvailable()
        let asset = AVURLAsset(url: inputURL)
        if let preparedSourceContext {
            if preparedSourceContext.assetTrackProbe.isDRMProtected {
                throw ConversionError.drmProtected
            }
            guard preparedSourceContext.assetTrackProbe.isReadable else {
                throw ffmpegMissing
                    ? ConversionError.ffmpegUnavailable
                    : ConversionError.unsupportedOutputType(outputSettings.containerFormat)
            }
        } else {
            do {
                try await ensureAssetReadable(asset)
            } catch {
                if isUnsupportedMediaFormatError(error) {
                    throw ffmpegMissing
                        ? ConversionError.ffmpegUnavailable
                        : ConversionError.unsupportedOutputType(outputSettings.containerFormat)
                }
                throw error
            }
        }

        guard let outputFileType else {
            throw ConversionError.unsupportedOutputType(outputSettings.containerFormat)
        }

        let candidatePresets: [String]
        if let preparedCandidatePresets = preparedSourceContext?.candidatePresets {
            candidatePresets = preparedCandidatePresets
        } else {
            candidatePresets = await compatibleExportPresets(
                for: asset,
                preferredPresets: preferredExportPresets,
                outputFileType: outputFileType
            )
        }

        guard !candidatePresets.isEmpty else {
            throw ffmpegMissing
                ? ConversionError.ffmpegUnavailable
                : ConversionError.unsupportedOutputType(outputSettings.containerFormat)
        }

        var lastError: Error?
        for preset in candidatePresets {
            try Task.checkCancellation()
            try OutputPathUtilities.removeFileIfExists(at: outputURL)

            guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
                lastError = ConversionError.cannotCreateExportSession(preset)
                continue
            }

            guard session.supportedFileTypes.contains(outputFileType) else {
                lastError = ConversionError.unsupportedOutputType(outputSettings.containerFormat)
                continue
            }

            session.shouldOptimizeForNetworkUse = true

            do {
                try await export(
                    session,
                    to: outputURL,
                    as: outputFileType,
                    preset: preset,
                    onProgress: onProgress
                )
                let outputPath = outputURL.path(percentEncoded: false)
                if FileManager.default.fileExists(atPath: outputPath),
                   let attributes = try? FileManager.default.attributesOfItem(atPath: outputPath),
                   let fileSize = (attributes[.size] as? NSNumber)?.int64Value,
                   fileSize > 0 {
                    return outputURL
                }
                try? OutputPathUtilities.removeFileIfExists(at: outputURL)
                lastError = ConversionError.exportFailed(
                    underlying: nil,
                    preset: preset
                )
            } catch {
                try? OutputPathUtilities.removeFileIfExists(at: outputURL)
                try rethrowIfExportCancelled(error)
                lastError = error
                if isUnsupportedMediaFormatError(error) {
                    break
                }
            }
        }

        if let lastError, isUnsupportedMediaFormatError(lastError), ffmpegMissing {
            throw ConversionError.ffmpegUnavailable
        }

        throw lastError ?? ConversionError.unsupportedSource
    }
}
