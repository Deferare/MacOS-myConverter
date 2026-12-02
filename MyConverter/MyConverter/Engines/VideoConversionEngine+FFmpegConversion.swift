import Foundation

extension VideoConversionEngine {
    nonisolated static func convertWithFFmpegIfAvailable(
        inputURL: URL,
        outputURL: URL,
        outputSettings: VideoOutputSettings,
        inputDurationSeconds: Double?,
        ffmpegContext: FFmpegExecutionContext? = nil,
        runtimeProvider: any FFmpegRuntimeProviding = DefaultFFmpegRuntimeProvider(),
        stagedInputLease: FFmpegStagingSupport.StagedInputLease? = nil,
        onProgress: @escaping ProgressHandler
    ) async throws -> Bool {
        guard let ffmpegContext = ffmpegContext ?? makeFFmpegExecutionContext(using: runtimeProvider) else {
            return false
        }

        guard isFFmpegFormatSupported(
            outputSettings.containerFormat,
            introspection: ffmpegContext.introspection
        ) else {
            return false
        }

        try await convertWithFFmpeg(
            introspection: ffmpegContext.introspection,
            runtime: ffmpegContext.runtime,
            inputURL: inputURL,
            outputURL: outputURL,
            outputSettings: outputSettings,
            inputDurationSeconds: inputDurationSeconds,
            stagedInputLease: stagedInputLease,
            onProgress: onProgress
        )
        return true
    }

    nonisolated static func convertWithFFmpeg(
        introspection: FFmpegIntrospection,
        runtime: any FFmpegRuntime,
        inputURL: URL,
        outputURL: URL,
        outputSettings: VideoOutputSettings,
        inputDurationSeconds: Double?,
        stagedInputLease: FFmpegStagingSupport.StagedInputLease? = nil,
        onProgress: @escaping ProgressHandler
    ) async throws {
        try ensureDistinctInputAndOutput(inputURL: inputURL, outputURL: outputURL)
        try OutputPathUtilities.removeFileIfExists(at: outputURL)
        try await withStagedFFmpegInput(for: inputURL, stagedInputLease: stagedInputLease) { stagedInputURL in
            let sourceMetadata = await probeSourceStreamMetadata(
                runtime: runtime,
                inputURL: stagedInputURL
            )

            let resolvedMuxer = FFmpegArgumentBuilder.resolveMuxer(
                preferred: outputSettings.containerFormat.preferredFFmpegMuxer,
                required: outputSettings.containerFormat.ffmpegRequiredMuxers,
                availableMuxers: introspection.muxers
            )

            let prefersAlphaVideo = sourceMetadata?.hasAlpha == true
            let sourceVideoCodecLower = sourceMetadata?.videoCodec?.lowercased()
            let sourceIsHighEfficiency = sourceVideoCodecLower == "hevc"
                || sourceVideoCodecLower == "h265"
                || sourceVideoCodecLower == "av1"
                || sourceVideoCodecLower == "vp9"
            let sourceExceeds1080p = max(sourceMetadata?.width ?? 0, sourceMetadata?.height ?? 0) > 1920
            let prefersModernHEVC = sourceMetadata?.isHDR == true
                || sourceMetadata?.isTenBit == true
                || sourceIsHighEfficiency
                || sourceExceeds1080p
            let autoFallbackVideoCodecs = defaultAutoVideoCodecCandidates(
                for: outputSettings.containerFormat,
                introspection: introspection,
                preferHighBitDepth: prefersModernHEVC,
                preferAlpha: prefersAlphaVideo
            )
            let requestedVideoCodecs = outputSettings.videoCodecCandidates.isEmpty
                ? autoFallbackVideoCodecs
                : outputSettings.videoCodecCandidates
            let availableVideoCodecs = requestedVideoCodecs.filter { introspection.videoEncoders.contains($0) }
            let videoCodecs = codecCandidates(
                availableCodecs: availableVideoCodecs,
                allowAutomatic: outputSettings.containerFormat.allowsFFmpegAutomaticVideoCodec
            )

            let prefersLosslessAudio = outputSettings.audioBitRateKbps == nil
                && FFmpegAudioEncodingSupport.isLosslessAudioCodec(sourceMetadata?.audioCodec)
            let audioCodecs: [String?]
            if !outputSettings.containerFormat.supportsAudioTrack {
                audioCodecs = [nil]
            } else {
                let requestedAudioCodecs = outputSettings.audioCodecCandidates.isEmpty
                    ? defaultAutoAudioCodecCandidates(
                        for: outputSettings.containerFormat,
                        introspection: introspection,
                        preferLossless: prefersLosslessAudio
                    )
                    : outputSettings.audioCodecCandidates
                var availableAudioCodecs = requestedAudioCodecs.filter { introspection.audioEncoders.contains($0) }
                if !availableAudioCodecs.isEmpty,
                   availableAudioCodecs.allSatisfy({ $0.lowercased().hasPrefix("pcm_") }) {
                    availableAudioCodecs = FFmpegAudioEncodingSupport.prioritizedPCMCodecs(
                        from: availableAudioCodecs,
                        sourceAudioCodec: sourceMetadata?.audioCodec,
                        sourceSampleFormat: sourceMetadata?.audioSampleFormat
                    )
                }
                audioCodecs = codecCandidates(
                    availableCodecs: availableAudioCodecs,
                    allowAutomatic: outputSettings.containerFormat.allowsFFmpegAutomaticAudioCodec
                )
            }

            guard !videoCodecs.isEmpty else {
                throw ConversionError.ffmpegFailed(-1, "No supported video encoder found for selected format.")
            }
            guard !audioCodecs.isEmpty else {
                throw ConversionError.ffmpegFailed(-1, "No supported audio encoder found for selected format.")
            }

            let allowsAutoVideoStreamCopy = outputSettings.allowsAutoVideoStreamCopy
            let allowsAudioCopy = outputSettings.containerFormat.supportsAudioTrack
                && outputSettings.audioCodecCandidates.isEmpty
                && outputSettings.audioChannels == nil
                && outputSettings.sampleRate == nil
                && outputSettings.audioBitRateKbps == nil
                && FFmpegVideoEncodingSupport.canStreamCopyAllAudio(
                    sourceCodecs: sourceMetadata?.audioCodecs ?? [],
                    toMuxer: resolvedMuxer
                )
            let effectiveAudioCodecs: [String?] = allowsAudioCopy
                ? ["copy"] + audioCodecs
                : audioCodecs

            var candidatePairs: [(video: String?, audio: String?)] = []
            if allowsAutoVideoStreamCopy,
               FFmpegVideoEncodingSupport.canStreamCopyVideo(
                   sourceCodec: sourceMetadata?.videoCodec,
                   toMuxer: resolvedMuxer
               ) {
                for audioCodec in effectiveAudioCodecs {
                    candidatePairs.append((video: "copy", audio: audioCodec))
                }
            }
            candidatePairs.append(contentsOf: codecPairs(videoCodecs: videoCodecs, audioCodecs: effectiveAudioCodecs))

            #if os(iOS)
            // Bundled iOS FFmpeg-iOS lacks `libzimg`/`zscale` and `libdav1d`.
            // 1) For HDR -> GIF or HDR -> SDR-only encoders, tone-map HDR to SDR BT.709 via native AVFoundation first.
            // 2) For AV1 re-encodes, decode AV1 via native iOS hardware AVFoundation first.
            // Both intermediates are video-only; audio/subtitles/metadata map directly from stagedInputURL.
            var effectiveInputURL = stagedInputURL
            var effectiveSourceMetadata = sourceMetadata
            var intermediateURL: URL?
            var intermediateProgressWeight = 0.0
            let firstVideoCodec = candidatePairs.first?.video
            let needsVideoDecode = firstVideoCodec != "copy"
            let needsHDRSDRIntermediate = sourceMetadata?.isHDR == true
                && (outputSettings.containerFormat.usesGIFPalettePipeline
                    || (needsVideoDecode && !FFmpegVideoEncodingSupport.encoderSupportsHDRPreservation(firstVideoCodec)))
            let needsAV1Intermediate = needsVideoDecode
                && sourceMetadata?.videoCodec?.lowercased() == "av1"

            func mergeVideoIntermediateMetadata(
                _ videoMeta: FFmpegSourceStreamMetadata?,
                original: FFmpegSourceStreamMetadata?
            ) -> FFmpegSourceStreamMetadata? {
                guard let videoMeta else { return original }
                guard let original else { return videoMeta }
                return FFmpegSourceStreamMetadata(
                    videoCodec: videoMeta.videoCodec,
                    audioCodec: original.audioCodec,
                    audioCodecs: original.audioCodecs,
                    audioSampleFormat: original.audioSampleFormat,
                    audioChannelCount: original.audioChannelCount,
                    audioBitRateKbps: original.audioBitRateKbps,
                    pixelFormat: videoMeta.pixelFormat,
                    colorRange: videoMeta.colorRange,
                    colorSpace: videoMeta.colorSpace,
                    colorPrimaries: videoMeta.colorPrimaries,
                    colorTransfer: videoMeta.colorTransfer,
                    width: videoMeta.width ?? original.width,
                    height: videoMeta.height ?? original.height,
                    frameRate: videoMeta.frameRate ?? original.frameRate,
                    videoBitRateKbps: original.videoBitRateKbps,
                    rotationDegrees: videoMeta.rotationDegrees
                )
            }

            if needsHDRSDRIntermediate {
                let canStreamCopyHDRIntermediate = !outputSettings.containerFormat.usesGIFPalettePipeline
                    && firstVideoCodec?.lowercased() == "h264_videotoolbox"
                    && FFmpegVideoEncodingSupport.canStreamCopyVideo(
                        sourceCodec: "h264",
                        toMuxer: resolvedMuxer
                    )
                let stageWeight = canStreamCopyHDRIntermediate ? 0.85 : 0.4
                if let transcodedURL = try await transcodeIOSHDRSourceToIntermediateSDR(
                    inputURL: stagedInputURL,
                    outputSettings: outputSettings,
                    matchesFinalOutputSettings: canStreamCopyHDRIntermediate,
                    inputDurationSeconds: inputDurationSeconds,
                    onProgress: { progress in
                        await onProgress(progress * stageWeight)
                    }
                ) {
                    intermediateURL = transcodedURL
                    intermediateProgressWeight = stageWeight
                    effectiveInputURL = transcodedURL
                    let probed = await probeSourceStreamMetadata(
                        runtime: runtime,
                        inputURL: transcodedURL
                    )
                    effectiveSourceMetadata = mergeVideoIntermediateMetadata(probed, original: sourceMetadata)
                    if canStreamCopyHDRIntermediate {
                        let copyPairs = effectiveAudioCodecs.map { (video: Optional("copy"), audio: $0) }
                        candidatePairs.insert(contentsOf: copyPairs, at: 0)
                    }
                }
            } else if needsAV1Intermediate {
                let canStreamCopyAV1Intermediate = !outputSettings.containerFormat.usesGIFPalettePipeline
                    && firstVideoCodec?.lowercased() == "hevc_videotoolbox"
                    && FFmpegVideoEncodingSupport.canStreamCopyVideo(
                        sourceCodec: "hevc",
                        toMuxer: resolvedMuxer
                    )
                let stageWeight = canStreamCopyAV1Intermediate ? 0.85 : 0.5
                if let transcodedURL = try await transcodeIOSAV1SourceToIntermediateHEVC(
                    inputURL: stagedInputURL,
                    outputSettings: outputSettings,
                    matchesFinalOutputSettings: canStreamCopyAV1Intermediate,
                    inputDurationSeconds: inputDurationSeconds,
                    onProgress: { progress in
                        await onProgress(progress * stageWeight)
                    }
                ) {
                    intermediateURL = transcodedURL
                    intermediateProgressWeight = stageWeight
                    effectiveInputURL = transcodedURL
                    let probed = await probeSourceStreamMetadata(
                        runtime: runtime,
                        inputURL: transcodedURL
                    )
                    effectiveSourceMetadata = mergeVideoIntermediateMetadata(probed, original: sourceMetadata)
                    if canStreamCopyAV1Intermediate {
                        let copyPairs = effectiveAudioCodecs.map { (video: Optional("copy"), audio: $0) }
                        candidatePairs.insert(contentsOf: copyPairs, at: 0)
                    }
                }
            }
            defer {
                if let intermediateURL {
                    try? OutputPathUtilities.removeFileIfExists(at: intermediateURL)
                }
            }
            // Bundled FFmpeg-iOS has no software AV1 decoder (libdav1d) and no AV1 VideoToolbox hwaccel.
            // If native AVFoundation could not decode the AV1 source on this device, fail fast with a clear message.
            if needsAV1Intermediate && intermediateURL == nil {
                throw ConversionError.ffmpegFailed(
                    -1,
                    "Your platform doesn't support hardware accelerated AV1 decoding."
                )
            }
            let secondaryAudioInputURL: URL? = (intermediateURL != nil && !outputSettings.containerFormat.usesGIFPalettePipeline)
                ? stagedInputURL
                : nil
            let intermediateWeight = intermediateProgressWeight
            #else
            let effectiveInputURL = stagedInputURL
            let effectiveSourceMetadata = sourceMetadata
            let secondaryAudioInputURL: URL? = nil
            let intermediateWeight = 0.0
            #endif

            try await performFFmpegAttempts(
                codecPairs: candidatePairs,
                outputURL: outputURL,
                operation: { videoCodec, audioCodec in
                    let effectiveSettings: VideoOutputSettings
                    if videoCodec == "copy" {
                        effectiveSettings = outputSettings
                    } else if outputSettings.prefersStreamCopy,
                              let firstTranscodeCodec = videoCodec,
                              firstTranscodeCodec == "hevc_videotoolbox" || firstTranscodeCodec == "libx265" {
                        effectiveSettings = VideoOutputSettings(
                            containerFormat: outputSettings.containerFormat,
                            videoCodecCandidates: outputSettings.videoCodecCandidates,
                            prefersStreamCopy: false,
                            useHEVCTag: true,
                            resolution: outputSettings.resolution,
                            frameRate: outputSettings.frameRate,
                            gifPlaybackSpeed: outputSettings.gifPlaybackSpeed,
                            videoQuality: outputSettings.videoQuality,
                            videoBitRateKbps: outputSettings.videoBitRateKbps,
                            audioCodecCandidates: outputSettings.audioCodecCandidates,
                            audioChannels: outputSettings.audioChannels,
                            sampleRate: outputSettings.sampleRate,
                            audioBitRateKbps: outputSettings.audioBitRateKbps
                        )
                    } else {
                        effectiveSettings = outputSettings
                    }

                    try await runFFmpeg(
                        runtime: runtime,
                        inputURL: effectiveInputURL,
                        outputURL: outputURL,
                        outputSettings: effectiveSettings,
                        videoCodec: videoCodec,
                        audioCodec: audioCodec,
                        availableMuxers: introspection.muxers,
                        sourceMetadata: effectiveSourceMetadata,
                        secondaryAudioInputURL: secondaryAudioInputURL,
                        inputDurationSeconds: inputDurationSeconds,
                        onProgress: { progress in
                            if intermediateWeight > 0 {
                                await onProgress(intermediateWeight + (progress * (1.0 - intermediateWeight)))
                            } else {
                                await onProgress(progress)
                            }
                        }
                    )
                },
                fallbackErrorMessage: "No supported video/audio encoder combination found."
            )
        }
    }

    nonisolated static func convertAudioWithFFmpeg(
        introspection: FFmpegIntrospection,
        runtime: any FFmpegRuntime,
        inputURL: URL,
        outputURL: URL,
        outputSettings: AudioOutputSettings,
        inputDurationSeconds: Double?,
        onProgress: @escaping ProgressHandler
    ) async throws {
        try ensureDistinctInputAndOutput(inputURL: inputURL, outputURL: outputURL)
        try OutputPathUtilities.removeFileIfExists(at: outputURL)
        try await withStagedFFmpegInput(for: inputURL) { stagedInputURL in
            let resolvedMuxer = FFmpegArgumentBuilder.resolveMuxer(
                preferred: outputSettings.containerFormat.preferredFFmpegMuxer,
                required: outputSettings.containerFormat.ffmpegRequiredMuxers,
                availableMuxers: introspection.muxers
            )

            let allowsAutoAudioStreamCopy = outputSettings.prefersStreamCopy
                || (outputSettings.audioCodecCandidates.isEmpty
                    && outputSettings.audioChannels == nil
                    && outputSettings.sampleRate == nil
                    && outputSettings.audioBitRateKbps == nil)
            let needsSourceMetadata = allowsAutoAudioStreamCopy
                || outputSettings.audioCodecCandidates.isEmpty
                || outputSettings.audioCodecCandidates.allSatisfy { $0.lowercased().hasPrefix("pcm_") }
                || (outputSettings.audioBitRateKbps == nil && outputSettings.audioChannels == nil)
            let sourceMetadata: FFmpegSourceStreamMetadata? = needsSourceMetadata
                ? await probeSourceStreamMetadata(runtime: runtime, inputURL: stagedInputURL)
                : nil

            let prefersLosslessAudio = outputSettings.audioBitRateKbps == nil
                && FFmpegAudioEncodingSupport.isLosslessAudioCodec(sourceMetadata?.audioCodec)
            let requestedAudioCodecs = outputSettings.audioCodecCandidates.isEmpty
                ? defaultAutoAudioCodecCandidates(
                    for: outputSettings.containerFormat,
                    introspection: introspection,
                    preferLossless: prefersLosslessAudio
                )
                : outputSettings.audioCodecCandidates
            var availableAudioCodecs = requestedAudioCodecs.filter { introspection.audioEncoders.contains($0) }

            if !availableAudioCodecs.isEmpty,
               availableAudioCodecs.allSatisfy({ $0.lowercased().hasPrefix("pcm_") }) {
                availableAudioCodecs = FFmpegAudioEncodingSupport.prioritizedPCMCodecs(
                    from: availableAudioCodecs,
                    sourceAudioCodec: sourceMetadata?.audioCodec,
                    sourceSampleFormat: sourceMetadata?.audioSampleFormat
                )
            }

            let audioCodecs = codecCandidates(
                availableCodecs: availableAudioCodecs,
                allowAutomatic: outputSettings.containerFormat.allowsFFmpegAutomaticAudioCodec
            )

            guard !audioCodecs.isEmpty else {
                throw ConversionError.ffmpegFailed(-1, "No supported audio encoder found for selected format.")
            }

            var candidatePairs: [(video: String?, audio: String?)] = []
            if allowsAutoAudioStreamCopy,
               FFmpegAudioEncodingSupport.canStreamCopyAudio(
                   sourceCodec: sourceMetadata?.audioCodec,
                   toMuxer: resolvedMuxer
               ) {
                candidatePairs.append((video: nil, audio: "copy"))
            }
            candidatePairs.append(contentsOf: audioCodecPairs(audioCodecs))

            try await performFFmpegAttempts(
                codecPairs: candidatePairs,
                outputURL: outputURL,
                operation: { _, audioCodec in
                    try await runAudioFFmpeg(
                        runtime: runtime,
                        inputURL: stagedInputURL,
                        outputURL: outputURL,
                        outputSettings: outputSettings,
                        audioCodec: audioCodec,
                        availableMuxers: introspection.muxers,
                        sourceChannelCount: sourceMetadata?.audioChannelCount,
                        sourceSampleFormat: sourceMetadata?.audioSampleFormat,
                        sourceAudioBitRateKbps: sourceMetadata?.audioBitRateKbps,
                        sourceAudioCodec: sourceMetadata?.audioCodec,
                        inputDurationSeconds: inputDurationSeconds,
                        onProgress: onProgress
                    )
                },
                fallbackErrorMessage: "No supported audio encoder found for selected format."
            )
        }
    }

    nonisolated private static func defaultAutoVideoCodecCandidates(
        for format: VideoFormatOption,
        introspection: FFmpegIntrospection,
        preferHighBitDepth: Bool = false,
        preferAlpha: Bool = false
    ) -> [String] {
        guard !format.usesGIFPalettePipeline else { return [] }
        let preferredOrder: [VideoEncoderOption]
        if preferAlpha {
            preferredOrder = [.proresGPU, .proresCPU, .vp9CPU, .h265GPU, .h265CPU, .av1CPU, .h264GPU, .h264CPU, .vp8CPU, .mpeg4CPU, .mpeg2CPU]
        } else if preferHighBitDepth {
            preferredOrder = [.h265GPU, .h265CPU, .av1CPU, .vp9CPU, .proresGPU, .proresCPU, .h264GPU, .h264CPU, .vp8CPU, .mpeg4CPU, .mpeg2CPU]
        } else {
            preferredOrder = [.h264GPU, .h264CPU, .h265GPU, .h265CPU, .vp9CPU, .av1CPU, .vp8CPU, .mpeg4CPU, .mpeg2CPU, .proresGPU, .proresCPU]
        }
        var seen = Set<String>()
        var candidates: [String] = []
        for option in preferredOrder where option.isCompatible(with: format) {
            for codec in option.codecCandidates where introspection.videoEncoders.contains(codec) {
                if seen.insert(codec).inserted {
                    candidates.append(codec)
                }
            }
        }
        return candidates
    }

    nonisolated private static func defaultAutoAudioCodecCandidates(
        for format: VideoFormatOption,
        introspection: FFmpegIntrospection,
        preferLossless: Bool = false
    ) -> [String] {
        let preferredOrder: [AudioEncoderOption] = preferLossless
            ? [.alac, .flac, .pcm, .aac, .opus, .vorbis, .mp3, .ac3]
            : [.aac, .opus, .vorbis, .mp3, .flac, .alac, .ac3, .pcm]
        var seen = Set<String>()
        var candidates: [String] = []
        for option in preferredOrder where option.isCompatible(with: format) {
            for codec in option.codecCandidates where introspection.audioEncoders.contains(codec) {
                if seen.insert(codec).inserted {
                    candidates.append(codec)
                }
            }
        }
        return candidates
    }

    nonisolated private static func defaultAutoAudioCodecCandidates(
        for format: AudioFormatOption,
        introspection: FFmpegIntrospection,
        preferLossless: Bool = false
    ) -> [String] {
        let preferredOrder: [AudioEncoderOption] = preferLossless
            ? [.alac, .flac, .pcm, .aac, .opus, .vorbis, .mp3, .ac3]
            : [.aac, .opus, .vorbis, .mp3, .flac, .alac, .pcm, .ac3]
        var seen = Set<String>()
        var candidates: [String] = []
        for option in preferredOrder where option.isCompatible(with: format) {
            for codec in option.codecCandidates(for: format) where introspection.audioEncoders.contains(codec) {
                if seen.insert(codec).inserted {
                    candidates.append(codec)
                }
            }
        }
        return candidates
    }
}
