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
            let requestedVideoCodecs = outputSettings.videoCodecCandidates.isEmpty
                ? defaultAutoVideoCodecCandidates(for: outputSettings.containerFormat, introspection: introspection)
                : outputSettings.videoCodecCandidates
            let availableVideoCodecs = requestedVideoCodecs.filter { introspection.videoEncoders.contains($0) }
            let videoCodecs = codecCandidates(
                availableCodecs: availableVideoCodecs,
                allowAutomatic: outputSettings.containerFormat.allowsFFmpegAutomaticVideoCodec
            )

            let audioCodecs: [String?]
            if !outputSettings.containerFormat.supportsAudioTrack {
                audioCodecs = [nil]
            } else {
                let requestedAudioCodecs = outputSettings.audioCodecCandidates.isEmpty
                    ? defaultAutoAudioCodecCandidates(for: outputSettings.containerFormat, introspection: introspection)
                    : outputSettings.audioCodecCandidates
                let availableAudioCodecs = requestedAudioCodecs.filter { introspection.audioEncoders.contains($0) }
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

            try await performFFmpegAttempts(
                codecPairs: codecPairs(videoCodecs: videoCodecs, audioCodecs: audioCodecs),
                outputURL: outputURL,
                operation: { videoCodec, audioCodec in
                    try await runFFmpeg(
                        runtime: runtime,
                        inputURL: stagedInputURL,
                        outputURL: outputURL,
                        outputSettings: outputSettings,
                        videoCodec: videoCodec,
                        audioCodec: audioCodec,
                        availableMuxers: introspection.muxers,
                        inputDurationSeconds: inputDurationSeconds,
                        onProgress: onProgress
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
            let requestedAudioCodecs = outputSettings.audioCodecCandidates.isEmpty
                ? defaultAutoAudioCodecCandidates(for: outputSettings.containerFormat, introspection: introspection)
                : outputSettings.audioCodecCandidates
            let availableAudioCodecs = requestedAudioCodecs.filter { introspection.audioEncoders.contains($0) }
            let audioCodecs = codecCandidates(
                availableCodecs: availableAudioCodecs,
                allowAutomatic: outputSettings.containerFormat.allowsFFmpegAutomaticAudioCodec
            )

            guard !audioCodecs.isEmpty else {
                throw ConversionError.ffmpegFailed(-1, "No supported audio encoder found for selected format.")
            }

            try await performFFmpegAttempts(
                codecPairs: audioCodecPairs(audioCodecs),
                outputURL: outputURL,
                operation: { _, audioCodec in
                    try await runAudioFFmpeg(
                        runtime: runtime,
                        inputURL: stagedInputURL,
                        outputURL: outputURL,
                        outputSettings: outputSettings,
                        audioCodec: audioCodec,
                        availableMuxers: introspection.muxers,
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
        introspection: FFmpegIntrospection
    ) -> [String] {
        guard !format.usesGIFPalettePipeline else { return [] }
        let preferredOrder: [VideoEncoderOption] = [
            .h264GPU, .h264CPU, .h265GPU, .h265CPU, .vp9CPU, .av1CPU, .vp8CPU, .mpeg4CPU, .mpeg2CPU, .proresCPU
        ]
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
        introspection: FFmpegIntrospection
    ) -> [String] {
        let preferredOrder: [AudioEncoderOption] = [
            .aac, .opus, .vorbis, .mp3, .flac, .alac, .ac3, .pcm
        ]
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
        introspection: FFmpegIntrospection
    ) -> [String] {
        let preferredOrder: [AudioEncoderOption] = [
            .aac, .opus, .vorbis, .mp3, .flac, .alac, .pcm, .ac3
        ]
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
