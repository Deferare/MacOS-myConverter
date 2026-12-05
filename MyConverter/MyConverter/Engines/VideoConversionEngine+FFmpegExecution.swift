import Foundation
import Synchronization

extension VideoConversionEngine {
    private struct SourceMetadataCacheState: Sendable {
        var cache = BoundedKeyedCache<FFmpegSourceStreamMetadata>(maxEntries: 256)
        var inFlight: [String: InFlightContinuation<FFmpegSourceStreamMetadata?>] = [:]
    }

    nonisolated private static let sourceMetadataCache = Mutex(SourceMetadataCacheState())

    nonisolated static func probeSourceStreamMetadata(
        runtime: any FFmpegRuntime,
        inputURL: URL
    ) async -> FFmpegSourceStreamMetadata? {
        guard !Task.isCancelled else { return nil }
        let fingerprint = SecurityScopedResourceAccess.withAccess(to: inputURL) {
            OutputPathUtilities.fileFingerprint(for: inputURL)
        }
        let cacheKey = "\(runtime.cacheIdentity)\u{1F}\(fingerprint)"
        return await InFlightOperationSupport.loadCachedAsyncValue(
            using: sourceMetadataCache,
            cachedValue: { state in
                state.cache[cacheKey].map(Optional.some)
            },
            existingInFlight: { $0.inFlight[cacheKey] },
            storeInFlight: { $0.inFlight[cacheKey] = $1 },
            build: {
                guard let result = try? await runtime.runCommand(
                    arguments: ["-hide_banner", "-loglevel", "info", "-i", inputURL.path(percentEncoded: false)],
                    outputLineHandler: nil
                ) else {
                    return nil
                }
                let parsed = FFmpegVideoEncodingSupport.parseSourceStreamMetadata(from: result.output)
                if parsed.videoCodec == nil && parsed.audioCodec == nil {
                    return nil
                }
                return parsed
            },
            shouldCache: { $0 != nil },
            storeCachedValue: { state, value in
                if let value {
                    state.cache[cacheKey] = value
                }
            }
        )
    }

    nonisolated static func runFFmpeg(
        runtime: any FFmpegRuntime,
        inputURL: URL,
        outputURL: URL,
        outputSettings: VideoOutputSettings,
        videoCodec: String?,
        audioCodec: String?,
        availableMuxers: Set<String>? = nil,
        sourceMetadata: FFmpegSourceStreamMetadata? = nil,
        secondaryAudioInputURL: URL? = nil,
        inputDurationSeconds: Double?,
        onProgress: @escaping ProgressHandler
    ) async throws {
        if outputSettings.containerFormat.usesGIFPalettePipeline {
            if FFmpegVideoEncodingSupport.canUseSinglePassGIFPalette(
                durationSeconds: inputDurationSeconds,
                playbackSpeed: outputSettings.gifPlaybackSpeed,
                targetFrameRate: outputSettings.frameRate,
                targetResolution: outputSettings.resolution,
                sourceMetadata: sourceMetadata
            ) {
                if try await attemptSinglePassGIF(
                    runtime: runtime,
                    inputURL: inputURL,
                    outputURL: outputURL,
                    outputSettings: outputSettings,
                    sourceMetadata: sourceMetadata,
                    inputDurationSeconds: inputDurationSeconds,
                    onProgress: onProgress
                ) {
                    return
                }
                try? OutputPathUtilities.removeFileIfExists(at: outputURL)
            }
            try await runTwoPassGIF(
                runtime: runtime,
                inputURL: inputURL,
                outputURL: outputURL,
                outputSettings: outputSettings,
                videoCodec: videoCodec,
                audioCodec: audioCodec,
                sourceMetadata: sourceMetadata,
                inputDurationSeconds: inputDurationSeconds,
                onProgress: onProgress
            )
            return
        }

        let resolvedMuxer = FFmpegArgumentBuilder.resolveMuxer(
            preferred: outputSettings.containerFormat.preferredFFmpegMuxer,
            required: outputSettings.containerFormat.ffmpegRequiredMuxers,
            availableMuxers: availableMuxers
        )?.lowercased()

        #if os(iOS)
        let primaryToneMapMode: FFmpegArgumentBuilder.HDRToSDRToneMapMode = .none
        let requiresToneMapFallbackCheck = false
        #else
        let primaryToneMapMode: FFmpegArgumentBuilder.HDRToSDRToneMapMode = .videoToolbox
        let requiresToneMapFallbackCheck = videoCodec?.lowercased() != "copy"
            && sourceMetadata?.isHDR == true
            && !FFmpegVideoEncodingSupport.encoderSupportsHDRPreservation(videoCodec)
        #endif

        func runAttempt(
            toneMapMode: FFmpegArgumentBuilder.HDRToSDRToneMapMode,
            subtitleMode: FFmpegArgumentBuilder.SubtitleHandlingMode,
            hardwareDecodeMode: FFmpegVideoEncodingSupport.VideoToolboxHardwareDecodeMode?
        ) async throws -> (result: FFmpegCommandResult, usedHardwareDecode: Bool) {
            let attemptArgs = FFmpegArgumentBuilder.makeVideoArguments(
                inputURL: inputURL,
                outputURL: outputURL,
                settings: outputSettings,
                videoCodec: videoCodec,
                audioCodec: audioCodec,
                availableMuxers: availableMuxers,
                sourceMetadata: sourceMetadata,
                toneMapMode: toneMapMode,
                subtitleMode: subtitleMode,
                secondaryAudioInputURL: secondaryAudioInputURL,
                hardwareDecodeMode: hardwareDecodeMode
            )
            let usedHW = attemptArgs.contains("-hwaccel")
            let result = try await runFFmpegCommandWithProgress(
                runtime: runtime,
                arguments: attemptArgs,
                inputDurationSeconds: inputDurationSeconds,
                playbackSpeedMultiplier: nil,
                onProgress: onProgress
            )
            return (result, usedHW)
        }

        var activeToneMapMode = primaryToneMapMode
        var activeSubtitleMode: FFmpegArgumentBuilder.SubtitleHandlingMode = .copy
        var activeHardwareDecodeMode: FFmpegVideoEncodingSupport.VideoToolboxHardwareDecodeMode? = nil
        var attempt = try await runAttempt(
            toneMapMode: activeToneMapMode,
            subtitleMode: activeSubtitleMode,
            hardwareDecodeMode: activeHardwareDecodeMode
        )
        var result = attempt.result

        // MKV rejects copying MP4/MOV `mov_text` subtitles; handle subtitle fallback first so HW decode stays active.
        if result.terminationStatus != 0
            && resolvedMuxer == "matroska"
            && !FFmpegAttemptErrorClassifier.shouldAbortCodecFallbackRetries(errorDescription: result.output) {
            let loweredOutput = result.output.lowercased()
            if loweredOutput.contains("subtitle") || loweredOutput.contains("mov_text") {
                for fallbackSubtitleMode in [FFmpegArgumentBuilder.SubtitleHandlingMode.transcodeSRT, .strip] {
                    try? OutputPathUtilities.removeFileIfExists(at: outputURL)
                    activeSubtitleMode = fallbackSubtitleMode
                    attempt = try await runAttempt(
                        toneMapMode: activeToneMapMode,
                        subtitleMode: activeSubtitleMode,
                        hardwareDecodeMode: activeHardwareDecodeMode
                    )
                    result = attempt.result
                    if result.terminationStatus == 0
                        || FFmpegAttemptErrorClassifier.shouldAbortCodecFallbackRetries(errorDescription: result.output) {
                        break
                    }
                }
            }
        }

        let failedInVideoToolboxToneMap: Bool = {
            guard result.terminationStatus != 0,
                  requiresToneMapFallbackCheck,
                  activeToneMapMode == .videoToolbox else {
                return false
            }
            let lowered = result.output.lowercased()
            return lowered.contains("scale_vt")
                || lowered.contains("hwdownload")
                || lowered.contains("hwupload")
        }()

        // If hardware VideoToolbox decoding fails on an unsupported profile/pixel format (e.g. 4:2:2/4:4:4/12-bit/AV1 on M1-M2),
        // retry cleanly with software decoding before falling back on tone mapping or codecs.
        // Skip this retry when `scale_vt` itself failed so `softwareZScale` keeps hardware decoding active.
        if result.terminationStatus != 0
            && attempt.usedHardwareDecode
            && !failedInVideoToolboxToneMap
            && !FFmpegAttemptErrorClassifier.shouldAbortCodecFallbackRetries(errorDescription: result.output) {
            try? OutputPathUtilities.removeFileIfExists(at: outputURL)
            activeHardwareDecodeMode = .disabled
            attempt = try await runAttempt(
                toneMapMode: activeToneMapMode,
                subtitleMode: activeSubtitleMode,
                hardwareDecodeMode: activeHardwareDecodeMode
            )
            result = attempt.result
        }

        if result.terminationStatus != 0
            && requiresToneMapFallbackCheck
            && !FFmpegAttemptErrorClassifier.shouldAbortCodecFallbackRetries(errorDescription: result.output) {
            // Try software zscale + Hable tone mapping before falling back to untonemapped output.
            for fallbackMode in [FFmpegArgumentBuilder.HDRToSDRToneMapMode.softwareZScale, .none] {
                try? OutputPathUtilities.removeFileIfExists(at: outputURL)
                activeToneMapMode = fallbackMode
                attempt = try await runAttempt(
                    toneMapMode: activeToneMapMode,
                    subtitleMode: activeSubtitleMode,
                    hardwareDecodeMode: activeHardwareDecodeMode
                )
                result = attempt.result
                if result.terminationStatus == 0
                    || FFmpegAttemptErrorClassifier.shouldAbortCodecFallbackRetries(errorDescription: result.output) {
                    break
                }
            }
        }

        let videoCodecLabel = videoCodec ?? "auto"
        let audioCodecLabel = audioCodec ?? "auto"
        guard result.terminationStatus == 0 else {
            throw ConversionError.ffmpegFailed(
                result.terminationStatus,
                "[v:\(videoCodecLabel) a:\(audioCodecLabel)] \(result.output)"
            )
        }
        try verifyNonEmptyFFmpegOutput(at: outputURL, contextLabel: "v:\(videoCodecLabel) a:\(audioCodecLabel)")

        await onProgress(1)
    }

    nonisolated private static func verifyNonEmptyFFmpegOutput(
        at outputURL: URL,
        contextLabel: String
    ) throws {
        let path = outputURL.path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: path),
              let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let fileSize = (attributes[.size] as? NSNumber)?.int64Value,
              fileSize > 0 else {
            try? OutputPathUtilities.removeFileIfExists(at: outputURL)
            throw ConversionError.ffmpegFailed(
                -1,
                "[\(contextLabel)] FFmpeg produced an empty output file."
            )
        }
    }

    nonisolated private static func attemptSinglePassGIF(
        runtime: any FFmpegRuntime,
        inputURL: URL,
        outputURL: URL,
        outputSettings: VideoOutputSettings,
        sourceMetadata: FFmpegSourceStreamMetadata? = nil,
        inputDurationSeconds: Double?,
        onProgress: @escaping ProgressHandler
    ) async throws -> Bool {
        let playbackSpeed = outputSettings.gifPlaybackSpeed
        #if os(iOS)
        var useHDRToneMap = false
        #else
        var useHDRToneMap = sourceMetadata?.isHDR == true
        #endif
        var useHardwareDecode = sourceMetadata?.hasAlpha != true
            && FFmpegVideoEncodingSupport.supportsVideoToolboxHardwareDecode(
                sourceVideoCodec: sourceMetadata?.videoCodec
            )

        func runAttempt(toneMap: Bool, hwDecode: Bool) async throws -> FFmpegCommandResult {
            let args = FFmpegArgumentBuilder.makeGIFArguments(
                inputURL: inputURL,
                outputURL: outputURL,
                settings: outputSettings,
                sourceMetadata: sourceMetadata,
                toneMapHDRToSDR: toneMap,
                useHardwareDecode: hwDecode
            )
            return try await runFFmpegCommandWithProgress(
                runtime: runtime,
                arguments: args,
                inputDurationSeconds: inputDurationSeconds,
                playbackSpeedMultiplier: playbackSpeed,
                onProgress: onProgress
            )
        }

        var result = try await runAttempt(toneMap: useHDRToneMap, hwDecode: useHardwareDecode)
        if result.terminationStatus != 0
            && useHardwareDecode
            && !FFmpegAttemptErrorClassifier.shouldAbortCodecFallbackRetries(errorDescription: result.output) {
            try? OutputPathUtilities.removeFileIfExists(at: outputURL)
            useHardwareDecode = false
            result = try await runAttempt(toneMap: useHDRToneMap, hwDecode: false)
        }
        if result.terminationStatus != 0
            && useHDRToneMap
            && !FFmpegAttemptErrorClassifier.shouldAbortCodecFallbackRetries(errorDescription: result.output) {
            try? OutputPathUtilities.removeFileIfExists(at: outputURL)
            useHDRToneMap = false
            result = try await runAttempt(toneMap: false, hwDecode: useHardwareDecode)
        }

        guard result.terminationStatus == 0 else {
            if FFmpegAttemptErrorClassifier.shouldAbortCodecFallbackRetries(errorDescription: result.output) {
                throw ConversionError.ffmpegFailed(
                    result.terminationStatus,
                    "[gif-1pass] \(result.output)"
                )
            }
            return false
        }
        try verifyNonEmptyFFmpegOutput(at: outputURL, contextLabel: "gif-1pass")
        await onProgress(1)
        return true
    }

    nonisolated private static func runTwoPassGIF(
        runtime: any FFmpegRuntime,
        inputURL: URL,
        outputURL: URL,
        outputSettings: VideoOutputSettings,
        videoCodec: String?,
        audioCodec: String?,
        sourceMetadata: FFmpegSourceStreamMetadata? = nil,
        inputDurationSeconds: Double?,
        onProgress: @escaping ProgressHandler
    ) async throws {
        let paletteURL = OutputPathUtilities.temporaryOutputURL(
            for: inputURL,
            fileExtension: "png"
        )
        defer {
            try? OutputPathUtilities.removeFileIfExists(at: paletteURL)
        }

        let playbackSpeed = outputSettings.gifPlaybackSpeed
        let videoCodecLabel = videoCodec ?? "auto"
        let audioCodecLabel = audioCodec ?? "auto"

        #if os(iOS)
        var useHDRToneMap = false
        #else
        var useHDRToneMap = sourceMetadata?.isHDR == true
        #endif
        var useHardwareDecode = sourceMetadata?.hasAlpha != true
            && FFmpegVideoEncodingSupport.supportsVideoToolboxHardwareDecode(
                sourceVideoCodec: sourceMetadata?.videoCodec
            )

        let paletteArgs = FFmpegArgumentBuilder.makeGIFPaletteGenerationArguments(
            inputURL: inputURL,
            paletteURL: paletteURL,
            settings: outputSettings,
            sourceMetadata: sourceMetadata,
            toneMapHDRToSDR: useHDRToneMap,
            useHardwareDecode: useHardwareDecode
        )
        var paletteResult = try await runFFmpegCommandWithProgress(
            runtime: runtime,
            arguments: paletteArgs,
            inputDurationSeconds: inputDurationSeconds,
            playbackSpeedMultiplier: playbackSpeed
        ) { progress in
            await onProgress(progress * 0.5)
        }

        if paletteResult.terminationStatus != 0
            && useHardwareDecode
            && !FFmpegAttemptErrorClassifier.shouldAbortCodecFallbackRetries(errorDescription: paletteResult.output) {
            try? OutputPathUtilities.removeFileIfExists(at: paletteURL)
            useHardwareDecode = false
            let swDecodePaletteArgs = FFmpegArgumentBuilder.makeGIFPaletteGenerationArguments(
                inputURL: inputURL,
                paletteURL: paletteURL,
                settings: outputSettings,
                sourceMetadata: sourceMetadata,
                toneMapHDRToSDR: useHDRToneMap,
                useHardwareDecode: false
            )
            paletteResult = try await runFFmpegCommandWithProgress(
                runtime: runtime,
                arguments: swDecodePaletteArgs,
                inputDurationSeconds: inputDurationSeconds,
                playbackSpeedMultiplier: playbackSpeed
            ) { progress in
                await onProgress(progress * 0.5)
            }
        }

        if paletteResult.terminationStatus != 0
            && useHDRToneMap
            && !FFmpegAttemptErrorClassifier.shouldAbortCodecFallbackRetries(errorDescription: paletteResult.output) {
            try? OutputPathUtilities.removeFileIfExists(at: paletteURL)
            useHDRToneMap = false
            let fallbackPaletteArgs = FFmpegArgumentBuilder.makeGIFPaletteGenerationArguments(
                inputURL: inputURL,
                paletteURL: paletteURL,
                settings: outputSettings,
                sourceMetadata: sourceMetadata,
                toneMapHDRToSDR: false,
                useHardwareDecode: useHardwareDecode
            )
            paletteResult = try await runFFmpegCommandWithProgress(
                runtime: runtime,
                arguments: fallbackPaletteArgs,
                inputDurationSeconds: inputDurationSeconds,
                playbackSpeedMultiplier: playbackSpeed
            ) { progress in
                await onProgress(progress * 0.5)
            }
        }

        guard paletteResult.terminationStatus == 0 else {
            throw ConversionError.ffmpegFailed(
                paletteResult.terminationStatus,
                "[v:\(videoCodecLabel) a:\(audioCodecLabel) gif-pass1] \(paletteResult.output)"
            )
        }

        let encodeArgs = FFmpegArgumentBuilder.makeGIFPaletteUseArguments(
            inputURL: inputURL,
            paletteURL: paletteURL,
            outputURL: outputURL,
            settings: outputSettings,
            sourceMetadata: sourceMetadata,
            toneMapHDRToSDR: useHDRToneMap,
            useHardwareDecode: useHardwareDecode
        )
        var encodeResult = try await runFFmpegCommandWithProgress(
            runtime: runtime,
            arguments: encodeArgs,
            inputDurationSeconds: inputDurationSeconds,
            playbackSpeedMultiplier: playbackSpeed
        ) { progress in
            await onProgress(0.5 + (progress * 0.5))
        }

        if encodeResult.terminationStatus != 0
            && useHardwareDecode
            && !FFmpegAttemptErrorClassifier.shouldAbortCodecFallbackRetries(errorDescription: encodeResult.output) {
            try? OutputPathUtilities.removeFileIfExists(at: outputURL)
            let swDecodeEncodeArgs = FFmpegArgumentBuilder.makeGIFPaletteUseArguments(
                inputURL: inputURL,
                paletteURL: paletteURL,
                outputURL: outputURL,
                settings: outputSettings,
                sourceMetadata: sourceMetadata,
                toneMapHDRToSDR: useHDRToneMap,
                useHardwareDecode: false
            )
            encodeResult = try await runFFmpegCommandWithProgress(
                runtime: runtime,
                arguments: swDecodeEncodeArgs,
                inputDurationSeconds: inputDurationSeconds,
                playbackSpeedMultiplier: playbackSpeed
            ) { progress in
                await onProgress(0.5 + (progress * 0.5))
            }
        }

        guard encodeResult.terminationStatus == 0 else {
            throw ConversionError.ffmpegFailed(
                encodeResult.terminationStatus,
                "[v:\(videoCodecLabel) a:\(audioCodecLabel) gif-pass2] \(encodeResult.output)"
            )
        }
        try verifyNonEmptyFFmpegOutput(at: outputURL, contextLabel: "v:\(videoCodecLabel) a:\(audioCodecLabel) gif-pass2")

        await onProgress(1)
    }

    nonisolated static func runAudioFFmpeg(
        runtime: any FFmpegRuntime,
        inputURL: URL,
        outputURL: URL,
        outputSettings: AudioOutputSettings,
        audioCodec: String?,
        availableMuxers: Set<String>? = nil,
        sourceChannelCount: Int? = nil,
        sourceSampleFormat: String? = nil,
        sourceSampleRate: Int? = nil,
        sourceAudioBitRateKbps: Double? = nil,
        sourceAudioCodec: String? = nil,
        inputDurationSeconds: Double?,
        onProgress: @escaping ProgressHandler
    ) async throws {
        let attemptsAttachedPicture = FFmpegArgumentBuilder.canMapAttachedPicture(
            for: outputSettings,
            availableMuxers: availableMuxers
        )
        let primaryArgs = FFmpegArgumentBuilder.makeAudioArguments(
            inputURL: inputURL,
            outputURL: outputURL,
            settings: outputSettings,
            audioCodec: audioCodec,
            availableMuxers: availableMuxers,
            includeAttachedPicture: attemptsAttachedPicture,
            sourceChannelCount: sourceChannelCount,
            sourceSampleFormat: sourceSampleFormat,
            sourceSampleRate: sourceSampleRate,
            sourceAudioBitRateKbps: sourceAudioBitRateKbps,
            sourceAudioCodec: sourceAudioCodec
        )

        var result = try await runFFmpegCommandWithProgress(
            runtime: runtime,
            arguments: primaryArgs,
            inputDurationSeconds: inputDurationSeconds,
            onProgress: onProgress
        )

        if result.terminationStatus != 0
            && attemptsAttachedPicture
            && !FFmpegAttemptErrorClassifier.shouldAbortCodecFallbackRetries(errorDescription: result.output) {
            // Retry without attached picture copy if source artwork uses an incompatible image codec.
            try? OutputPathUtilities.removeFileIfExists(at: outputURL)
            let fallbackArgs = FFmpegArgumentBuilder.makeAudioArguments(
                inputURL: inputURL,
                outputURL: outputURL,
                settings: outputSettings,
                audioCodec: audioCodec,
                availableMuxers: availableMuxers,
                includeAttachedPicture: false,
                sourceChannelCount: sourceChannelCount,
                sourceSampleFormat: sourceSampleFormat,
                sourceSampleRate: sourceSampleRate,
                sourceAudioBitRateKbps: sourceAudioBitRateKbps,
                sourceAudioCodec: sourceAudioCodec
            )
            result = try await runFFmpegCommandWithProgress(
                runtime: runtime,
                arguments: fallbackArgs,
                inputDurationSeconds: inputDurationSeconds,
                onProgress: onProgress
            )
        }

        let audioCodecLabel = audioCodec ?? "auto"
        guard result.terminationStatus == 0 else {
            throw ConversionError.ffmpegFailed(
                result.terminationStatus,
                "[a:\(audioCodecLabel)] \(result.output)"
            )
        }
        try verifyNonEmptyFFmpegOutput(at: outputURL, contextLabel: "a:\(audioCodecLabel)")

        await onProgress(1)
    }
}
