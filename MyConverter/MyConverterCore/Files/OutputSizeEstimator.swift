import Foundation

nonisolated enum OutputSizeEstimator {
    struct SourceItem: Equatable, Sendable {
        let sizeBytes: Int64?
        let pixelWidth: Int?
        let pixelHeight: Int?
        let durationSeconds: Double?
        let nominalFrameRate: Double?
        let fileExtension: String
        let imageFrameCount: Int?
        let videoCodec: String?
        let videoBitRateBps: Double?
        let audioCodec: String?
        let audioBitRateBps: Double?
        let audioSampleRateHz: Int?
        let audioChannelCount: Int?
        let audioBitsPerChannel: Int?

        init(
            sizeBytes: Int64? = nil,
            pixelWidth: Int? = nil,
            pixelHeight: Int? = nil,
            durationSeconds: Double? = nil,
            nominalFrameRate: Double? = nil,
            fileExtension: String = "",
            imageFrameCount: Int? = nil,
            videoCodec: String? = nil,
            videoBitRateBps: Double? = nil,
            audioCodec: String? = nil,
            audioBitRateBps: Double? = nil,
            audioSampleRateHz: Int? = nil,
            audioChannelCount: Int? = nil,
            audioBitsPerChannel: Int? = nil
        ) {
            self.sizeBytes = sizeBytes
            self.pixelWidth = pixelWidth
            self.pixelHeight = pixelHeight
            self.durationSeconds = durationSeconds
            self.nominalFrameRate = nominalFrameRate
            self.fileExtension = fileExtension.lowercased()
            self.imageFrameCount = imageFrameCount
            self.videoCodec = videoCodec?.lowercased()
            self.videoBitRateBps = videoBitRateBps
            self.audioCodec = audioCodec?.lowercased()
            self.audioBitRateBps = audioBitRateBps
            self.audioSampleRateHz = audioSampleRateHz
            self.audioChannelCount = audioChannelCount
            self.audioBitsPerChannel = audioBitsPerChannel
        }
    }

    struct EstimateResult: Equatable, Sendable {
        let estimatedBytes: Int64
        let totalSourceBytes: Int64
        let estimatedItemCount: Int

        var formattedSizeText: String {
            "~\(FileRowMetadataFormatter.formatByteCount(estimatedBytes))"
        }
    }

    enum VideoEncoderKind: Equatable, Sendable {
        case auto
        case h264GPU
        case h264CPU
        case hevcGPU
        case hevcCPU
        case av1CPU
        case vp9CPU
        case vp8CPU
        case mpeg4CPU
        case mpeg2CPU
        case proResGPU
        case proResCPU
        case gif
    }

    enum AudioEncoderKind: Equatable, Sendable {
        case auto
        case aac
        case alac
        case opus
        case vorbis
        case mp3
        case ac3
        case flac
        case pcm
    }

    struct VideoParameters: Equatable, Sendable {
        let outputFileExtension: String
        let videoEncoder: VideoEncoderKind
        let qualityPreset: VideoQualityPreset
        let explicitVideoBitRateKbps: Int?
        let targetMaxWidth: Int?
        let targetMaxHeight: Int?
        let targetFrameRate: Int?
        let gifPlaybackSpeed: Double
        let audioEncoder: AudioEncoderKind
        let audioBitRateKbps: Int?
        let audioSampleRateHz: Int?
        let audioChannelCount: Int?
    }

    struct AudioParameters: Equatable, Sendable {
        let outputFileExtension: String
        let audioEncoder: AudioEncoderKind
        let explicitBitRateKbps: Int?
        let sampleRateHz: Int?
        let channelCount: Int?
    }

    struct ImageParameters: Equatable, Sendable {
        let outputFileExtension: String
        let targetMaxWidth: Int?
        let targetMaxHeight: Int?
        let qualityPercent: Int
        let pngCompressionLevel: Int
        let preserveAnimation: Bool
    }

    enum RowEstimateConfig: Equatable, Sendable {
        case video(VideoParameters)
        case audio(AudioParameters)
        case image(ImageParameters)
    }

    static func estimateSingleFileBytes(
        url: URL,
        metadata: FileRowMetadataLoader.SourceMetadata,
        config: RowEstimateConfig
    ) -> Int64? {
        let source = SourceItem(
            sizeBytes: metadata.sizeBytes,
            pixelWidth: metadata.pixelWidth,
            pixelHeight: metadata.pixelHeight,
            durationSeconds: metadata.durationSeconds,
            nominalFrameRate: metadata.nominalFrameRate,
            fileExtension: url.pathExtension,
            imageFrameCount: metadata.imageFrameCount,
            videoCodec: metadata.videoCodec,
            videoBitRateBps: metadata.videoBitRateBps,
            audioCodec: metadata.audioCodec,
            audioBitRateBps: metadata.audioBitRateBps,
            audioSampleRateHz: metadata.audioSampleRateHz,
            audioChannelCount: metadata.audioChannelCount,
            audioBitsPerChannel: metadata.audioBitsPerChannel
        )
        switch config {
        case let .video(parameters):
            return estimateSingleVideo(source: source, parameters: parameters)
        case let .audio(parameters):
            return estimateSingleAudio(source: source, parameters: parameters)
        case let .image(parameters):
            return estimateSingleImage(source: source, parameters: parameters)
        }
    }

    // MARK: - Video

    static func estimateVideo(
        sources: [SourceItem],
        parameters: VideoParameters
    ) -> EstimateResult? {
        guard !sources.isEmpty else { return nil }

        var totalEstimated: Int64 = 0
        var totalSource: Int64 = 0
        var count = 0

        for source in sources {
            guard let bytes = estimateSingleVideo(source: source, parameters: parameters), bytes > 0 else {
                continue
            }
            totalEstimated += bytes
            if let sourceBytes = source.sizeBytes, sourceBytes > 0 {
                totalSource += sourceBytes
            }
            count += 1
        }

        guard count > 0, totalEstimated > 0 else { return nil }
        return EstimateResult(
            estimatedBytes: totalEstimated,
            totalSourceBytes: totalSource,
            estimatedItemCount: count
        )
    }

    private static func estimateSingleVideo(
        source: SourceItem,
        parameters: VideoParameters
    ) -> Int64? {
        let muxer = canonicalMuxer(forExtension: parameters.outputFileExtension)
        let isGIF = parameters.videoEncoder == .gif || muxer == "gif"

        guard let duration = source.durationSeconds, duration.isFinite, duration > 0 else {
            return fallbackVideoEstimateFromSourceSize(
                source: source,
                parameters: parameters,
                muxer: muxer,
                isGIF: isGIF
            )
        }

        let srcW = source.pixelWidth ?? 1920
        let srcH = source.pixelHeight ?? 1080
        let outDims: (width: Int, height: Int)
        if let maxW = parameters.targetMaxWidth, let maxH = parameters.targetMaxHeight, maxW > 0, maxH > 0 {
            outDims = FFmpegVideoEncodingSupport.computeEvenPortraitAwareDimensions(
                sourceWidth: srcW,
                sourceHeight: srcH,
                maxDimensions: (maxW, maxH)
            )
        } else {
            outDims = (srcW, srcH)
        }

        let sourceFPS = source.nominalFrameRate ?? 30.0
        let targetFPS: Double
        if let explicitFPS = parameters.targetFrameRate, explicitFPS > 0 {
            targetFPS = Double(explicitFPS)
        } else {
            targetFPS = sourceFPS
        }

        if isGIF {
            let speed = (parameters.gifPlaybackSpeed.isFinite && parameters.gifPlaybackSpeed > 0)
                ? parameters.gifPlaybackSpeed
                : 1.0
            let effectiveDuration = duration / speed
            let gifFPS = parameters.targetFrameRate.map { Double(max(1, $0)) } ?? min(sourceFPS, 15.0)
            let frameCount = max(1.0, effectiveDuration * gifFPS)
            let pixels = Double(max(1, outDims.width * outDims.height))
            // Empirical palette-dithered GIF compression ~0.16 bytes/pixel/frame after inter-frame transparency
            let bytesPerFrame = pixels * 0.16
            let estimated = Int64((frameCount * bytesPerFrame).rounded())
            return max(1_024, estimated)
        }

        let sourceAudioKbps: Double = {
            if let bps = source.audioBitRateBps, bps.isFinite, bps > 0 {
                return bps / 1000.0
            }
            return source.audioCodec != nil ? 192.0 : 0.0
        }()

        let sourceVideoKbps: Double? = {
            if let bps = source.videoBitRateBps, bps.isFinite, bps > 0 {
                return bps / 1000.0
            }
            if let sourceBytes = source.sizeBytes, sourceBytes > 0 {
                let totalSourceKbps = (Double(sourceBytes) * 8.0) / (duration * 1000.0)
                return max(100.0, totalSourceKbps - sourceAudioKbps)
            }
            return nil
        }()

        let hasVideoTransform = (outDims.width != srcW || outDims.height != srcH)
            || (parameters.targetFrameRate != nil && abs(targetFPS - sourceFPS) > 0.5)
        let canStreamCopyVideo = parameters.videoEncoder == .auto
            && !hasVideoTransform
            && FFmpegVideoEncodingSupport.canStreamCopyVideo(
                sourceCodec: source.videoCodec,
                toMuxer: muxer
            )

        let videoKbps: Double
        if canStreamCopyVideo, let sourceVideoKbps {
            videoKbps = sourceVideoKbps
        } else {
            let resolvedEncoder = resolveEffectiveVideoEncoder(
                requested: parameters.videoEncoder,
                muxer: muxer,
                sourceCodec: source.videoCodec
            )

            if let explicitKbps = parameters.explicitVideoBitRateKbps, explicitKbps > 0 {
                videoKbps = Double(explicitKbps)
            } else if resolvedEncoder == .proResGPU || resolvedEncoder == .proResCPU {
                let base1080p30Kbps: Double
                switch parameters.qualityPreset {
                case .best: base1080p30Kbps = 220_000
                case .high, .balanced: base1080p30Kbps = 147_000
                case .compact: base1080p30Kbps = 102_000
                }
                let pixelRatio = Double(max(1, outDims.width * outDims.height)) / Double(1920 * 1080)
                let fpsRatio = max(0.5, targetFPS / 30.0)
                videoKbps = base1080p30Kbps * max(0.2, pixelRatio) * fpsRatio
            } else {
                videoKbps = estimateTranscodedVideoBitRateKbps(
                    targetEncoder: resolvedEncoder,
                    quality: parameters.qualityPreset,
                    outputWidth: outDims.width,
                    outputHeight: outDims.height,
                    outputFPS: targetFPS,
                    sourceWidth: srcW,
                    sourceHeight: srcH,
                    sourceFPS: sourceFPS,
                    sourceCodec: source.videoCodec,
                    sourceVideoKbps: sourceVideoKbps
                )
            }
        }

        let audioKbps = estimateVideoAudioTrackKbps(
            source: source,
            muxer: muxer,
            parameters: parameters
        )

        let overhead = containerOverheadMultiplier(forMuxer: muxer)
        let totalBytes = ((videoKbps + audioKbps) * 1000.0 / 8.0) * duration * overhead
        return max(1_024, Int64(totalBytes.rounded()))
    }

    private static func resolveEffectiveVideoEncoder(
        requested: VideoEncoderKind,
        muxer: String,
        sourceCodec: String?
    ) -> VideoEncoderKind {
        guard requested == .auto else { return requested }
        switch muxer {
        case "webm":
            return .vp9CPU
        case "ogg":
            return .vp8CPU
        case "3gp":
            return .mpeg4CPU
        case "mpeg":
            return .mpeg2CPU
        case "mp4", "mov", "matroska", "mpegts":
            if sourceCodec == "hevc" {
                return .hevcGPU
            }
            return .h264GPU
        default:
            return .h264GPU
        }
    }

    /// Relative bitrate multiplier compared to H.264 GPU (1.00 = reference).
    /// Lower values mean better compression efficiency (smaller files at equivalent perceptual quality).
    private static func videoEncoderBitRateFactor(_ encoder: VideoEncoderKind) -> Double {
        switch encoder {
        case .av1CPU:
            return 0.54
        case .hevcCPU:
            return 0.64
        case .vp9CPU:
            return 0.68
        case .hevcGPU:
            return 0.72
        case .h264CPU:
            return 0.90
        case .h264GPU, .auto:
            return 1.00
        case .vp8CPU:
            return 1.15
        case .mpeg4CPU:
            return 1.32
        case .mpeg2CPU:
            return 1.78
        case .proResGPU, .proResCPU:
            return 12.0
        case .gif:
            return 0.85
        }
    }

    private static func sourceVideoCodecEfficiencyFactor(_ codec: String?) -> Double {
        switch codec?.lowercased() {
        case "av1":
            return 0.58
        case "hevc", "h265":
            return 0.72
        case "vp9":
            return 0.70
        case "h264", "avc1":
            return 1.00
        case "vp8":
            return 1.15
        case "mpeg4":
            return 1.32
        case "mpeg2video":
            return 1.78
        case "prores":
            return 12.0
        default:
            return 1.00
        }
    }

    private static func estimateTranscodedVideoBitRateKbps(
        targetEncoder: VideoEncoderKind,
        quality: VideoQualityPreset,
        outputWidth: Int,
        outputHeight: Int,
        outputFPS: Double,
        sourceWidth: Int,
        sourceHeight: Int,
        sourceFPS: Double,
        sourceCodec: String?,
        sourceVideoKbps: Double?
    ) -> Double {
        // Reference H.264 GPU 1080p30 target bitrate per quality preset
        let baseH264_1080p30Kbps: Double
        switch quality {
        case .best: baseH264_1080p30Kbps = 18_000
        case .high: baseH264_1080p30Kbps = 12_000
        case .balanced: baseH264_1080p30Kbps = 7_500
        case .compact: baseH264_1080p30Kbps = 4_000
        }

        let targetEfficiency = videoEncoderBitRateFactor(targetEncoder)
        let outPixels = Double(max(1, outputWidth * outputHeight))
        let pixelRatio = outPixels / Double(1920 * 1080)
        let resolutionFactor = min(max(pow(pixelRatio, 0.88), 0.12), 10.0)
        let normalizedOutFPS = (outputFPS.isFinite && outputFPS > 0) ? outputFPS : 30.0
        let fpsFactor = min(max(pow(normalizedOutFPS / 30.0, 0.72), 0.35), 2.8)

        var targetKbps = baseH264_1080p30Kbps * targetEfficiency * resolutionFactor * fpsFactor

        if let sourceVideoKbps, sourceVideoKbps.isFinite, sourceVideoKbps > 0 {
            let srcPixels = Double(max(1, sourceWidth * sourceHeight))
            let pixelScale = min(1.0, outPixels / srcPixels)
            let normalizedSrcFPS = (sourceFPS.isFinite && sourceFPS > 0) ? sourceFPS : normalizedOutFPS
            let fpsScale = min(1.0, normalizedOutFPS / max(1.0, normalizedSrcFPS))

            let sourceEfficiency = sourceVideoCodecEfficiencyFactor(sourceCodec)
            // Scale source bitrate by relative codec efficiency so switching H.264 <-> H.265 <-> AV1
            // always reflects real compression ratio differences even on lower-bitrate sources.
            let relativeCodecRatio = targetEfficiency / max(0.2, sourceEfficiency)
            let scaledSourceKbps = sourceVideoKbps * pow(pixelScale, 0.85) * pow(fpsScale, 0.72) * relativeCodecRatio

            let qualityCeilingMultiplier: Double
            switch quality {
            case .best: qualityCeilingMultiplier = 1.15
            case .high: qualityCeilingMultiplier = 0.95
            case .balanced: qualityCeilingMultiplier = 0.75
            case .compact: qualityCeilingMultiplier = 0.50
            }

            let sourceCeiling = scaledSourceKbps * qualityCeilingMultiplier
            targetKbps = min(sourceCeiling, targetKbps * (quality == .best ? 1.40 : 1.15))
        }

        return min(max(targetKbps, 250.0), 240_000.0)
    }

    private static func estimateVideoAudioTrackKbps(
        source: SourceItem,
        muxer: String,
        parameters: VideoParameters
    ) -> Double {
        if muxer == "gif" {
            return 0.0
        }

        let hasAudioTransform = parameters.audioSampleRateHz != nil
            || parameters.audioChannelCount != nil
            || parameters.audioBitRateKbps != nil
        if parameters.audioEncoder == .auto,
           !hasAudioTransform,
           FFmpegAudioEncodingSupport.canStreamCopyAudio(
               sourceCodec: source.audioCodec,
               toMuxer: muxer
           ) {
            if let bps = source.audioBitRateBps, bps.isFinite, bps > 0 {
                return bps / 1000.0
            }
            return 192.0
        }

        let resolvedAudioEncoder = resolveEffectiveAudioEncoder(
            requested: parameters.audioEncoder,
            muxer: muxer
        )
        return estimateAudioBitRateKbps(
            encoder: resolvedAudioEncoder,
            explicitBitRateKbps: parameters.audioBitRateKbps,
            sampleRateHz: parameters.audioSampleRateHz ?? source.audioSampleRateHz,
            channelCount: parameters.audioChannelCount ?? source.audioChannelCount,
            sourceAudioCodec: source.audioCodec,
            sourceAudioBitRateKbps: source.audioBitRateBps.map { $0 / 1000.0 },
            sourceBitsPerChannel: source.audioBitsPerChannel
        )
    }

    // MARK: - Audio

    static func estimateAudio(
        sources: [SourceItem],
        parameters: AudioParameters
    ) -> EstimateResult? {
        guard !sources.isEmpty else { return nil }

        var totalEstimated: Int64 = 0
        var totalSource: Int64 = 0
        var count = 0

        for source in sources {
            guard let bytes = estimateSingleAudio(source: source, parameters: parameters), bytes > 0 else {
                continue
            }
            totalEstimated += bytes
            if let sourceBytes = source.sizeBytes, sourceBytes > 0 {
                totalSource += sourceBytes
            }
            count += 1
        }

        guard count > 0, totalEstimated > 0 else { return nil }
        return EstimateResult(
            estimatedBytes: totalEstimated,
            totalSourceBytes: totalSource,
            estimatedItemCount: count
        )
    }

    private static func estimateSingleAudio(
        source: SourceItem,
        parameters: AudioParameters
    ) -> Int64? {
        let muxer = canonicalMuxer(forExtension: parameters.outputFileExtension)
        let resolvedEncoder = resolveEffectiveAudioEncoder(
            requested: parameters.audioEncoder,
            muxer: muxer
        )

        guard let duration = source.durationSeconds, duration.isFinite, duration > 0 else {
            return fallbackAudioEstimateFromSourceSize(
                source: source,
                resolvedEncoder: resolvedEncoder,
                parameters: parameters
            )
        }

        let hasAudioTransform = parameters.sampleRateHz != nil
            || parameters.channelCount != nil
            || parameters.explicitBitRateKbps != nil
        if parameters.audioEncoder == .auto,
           !hasAudioTransform,
           FFmpegAudioEncodingSupport.canStreamCopyAudio(
               sourceCodec: source.audioCodec,
               toMuxer: muxer
           ) {
            if let bps = source.audioBitRateBps, bps.isFinite, bps > 0 {
                let bytes = (bps / 8.0) * duration * containerOverheadMultiplier(forMuxer: muxer)
                return max(1_024, Int64(bytes.rounded()))
            }
            if let sourceBytes = source.sizeBytes, sourceBytes > 0 {
                return sourceBytes
            }
        }

        let kbps = estimateAudioBitRateKbps(
            encoder: resolvedEncoder,
            explicitBitRateKbps: parameters.explicitBitRateKbps,
            sampleRateHz: parameters.sampleRateHz ?? source.audioSampleRateHz,
            channelCount: parameters.channelCount ?? source.audioChannelCount,
            sourceAudioCodec: source.audioCodec,
            sourceAudioBitRateKbps: source.audioBitRateBps.map { $0 / 1000.0 },
            sourceBitsPerChannel: source.audioBitsPerChannel
        )
        let overhead = containerOverheadMultiplier(forMuxer: muxer)
        let bytes = ((kbps * 1000.0 / 8.0) * duration) * overhead
        return max(1_024, Int64(bytes.rounded()))
    }

    private static func resolveEffectiveAudioEncoder(
        requested: AudioEncoderKind,
        muxer: String
    ) -> AudioEncoderKind {
        guard requested == .auto else { return requested }
        switch muxer {
        case "wav", "aiff", "caf":
            return .pcm
        case "flac":
            return .flac
        case "mp3", "avi":
            return .mp3
        case "opus", "webm":
            return .opus
        case "ogg":
            return .vorbis
        case "ac3", "eac3":
            return .ac3
        case "ipod", "mp4", "mov", "adts", "flv", "3gp", "mpegts", "matroska":
            return .aac
        default:
            return .aac
        }
    }

    private static func estimateAudioBitRateKbps(
        encoder: AudioEncoderKind,
        explicitBitRateKbps: Int?,
        sampleRateHz: Int?,
        channelCount: Int?,
        sourceAudioCodec: String?,
        sourceAudioBitRateKbps: Double?,
        sourceBitsPerChannel: Int?
    ) -> Double {
        let rawChannels = max(1, channelCount ?? 2)
        let channels: Double
        switch encoder {
        case .mp3:
            channels = Double(min(rawChannels, 2))
        case .ac3:
            channels = Double(min(rawChannels, 6))
        default:
            channels = Double(rawChannels)
        }

        let effectiveSampleRate: Double
        let rawSampleRate = sampleRateHz ?? 44_100
        switch encoder {
        case .opus:
            let validOpus = [8000, 12000, 16000, 24000, 48000]
            effectiveSampleRate = Double(validOpus.contains(rawSampleRate) ? rawSampleRate : 48_000)
        case .aac, .mp3, .ac3:
            effectiveSampleRate = Double(min(rawSampleRate, 48_000))
        default:
            effectiveSampleRate = Double(rawSampleRate)
        }

        if encoder == .pcm {
            // AudioEncoderOption prioritizes 24-bit PCM unless source is 16-bit lossless
            let bitsPerSample: Double
            if FFmpegAudioEncodingSupport.isLosslessAudioCodec(sourceAudioCodec),
               let srcBits = sourceBitsPerChannel, srcBits > 0, srcBits <= 16 {
                bitsPerSample = 16.0
            } else {
                bitsPerSample = 24.0
            }
            return (effectiveSampleRate * channels * bitsPerSample) / 1000.0
        }

        if encoder == .flac || encoder == .alac {
            let bitsPerSample: Double = (sourceBitsPerChannel ?? 16) >= 24 ? 24.0 : 16.0
            let compressionRatio: Double = encoder == .flac ? 0.58 : 0.64
            return ((effectiveSampleRate * channels * bitsPerSample) / 1000.0) * compressionRatio
        }

        if let explicitBitRateKbps, explicitBitRateKbps > 0 {
            return Double(explicitBitRateKbps)
        }

        // Match FFmpegAudioEncodingSupport.defaultQualityArguments real VBR/default bitrates
        let defaultKbps: Double
        switch encoder {
        case .aac, .auto:
            if channels <= 1 { defaultKbps = 160 }
            else if channels <= 2 { defaultKbps = 256 }
            else { defaultKbps = 448 }
        case .mp3:
            defaultKbps = channels <= 1 ? 145 : 245
        case .opus:
            if channels <= 1 { defaultKbps = 160 }
            else if channels <= 2 { defaultKbps = 256 }
            else if channels <= 6 { defaultKbps = 448 }
            else { defaultKbps = 512 }
        case .vorbis:
            defaultKbps = channels <= 1 ? 150 : 256
        case .ac3:
            defaultKbps = channels >= 3 ? 640 : 384
        case .pcm, .flac, .alac:
            defaultKbps = 256
        }

        // Cap low-bitrate lossy sources just like FFmpegAudioEncodingSupport.defaultQualityArguments
        if let sourceAudioBitRateKbps,
           sourceAudioBitRateKbps.isFinite,
           sourceAudioBitRateKbps > 0,
           !FFmpegAudioEncodingSupport.isLosslessAudioCodec(sourceAudioCodec) {
            let lowThreshold = channels <= 1 ? 96.0 : 128.0
            if sourceAudioBitRateKbps <= lowThreshold {
                let floorKbps = channels <= 1 ? 64.0 : 96.0
                return min(defaultKbps, max(floorKbps, sourceAudioBitRateKbps * 1.25))
            }
        }

        return defaultKbps
    }

    // MARK: - Image

    static func estimateImage(
        sources: [SourceItem],
        parameters: ImageParameters
    ) -> EstimateResult? {
        guard !sources.isEmpty else { return nil }

        var totalEstimated: Int64 = 0
        var totalSource: Int64 = 0
        var count = 0

        for source in sources {
            guard let bytes = estimateSingleImage(source: source, parameters: parameters), bytes > 0 else {
                continue
            }
            totalEstimated += bytes
            if let sourceBytes = source.sizeBytes, sourceBytes > 0 {
                totalSource += sourceBytes
            }
            count += 1
        }

        guard count > 0, totalEstimated > 0 else { return nil }
        return EstimateResult(
            estimatedBytes: totalEstimated,
            totalSourceBytes: totalSource,
            estimatedItemCount: count
        )
    }

    private static func estimateSingleImage(
        source: SourceItem,
        parameters: ImageParameters
    ) -> Int64? {
        guard let srcW = source.pixelWidth, let srcH = source.pixelHeight, srcW > 0, srcH > 0 else {
            return fallbackImageEstimateFromSourceSize(source: source, parameters: parameters)
        }

        let outDims: (width: Int, height: Int)
        if let maxW = parameters.targetMaxWidth, let maxH = parameters.targetMaxHeight, maxW > 0, maxH > 0 {
            outDims = FFmpegVideoEncodingSupport.computeEvenPortraitAwareDimensions(
                sourceWidth: srcW,
                sourceHeight: srcH,
                maxDimensions: (maxW, maxH)
            )
        } else {
            outDims = (srcW, srcH)
        }

        let srcPixels = Double(max(1, srcW * srcH))
        let outPixels = Double(max(1, outDims.width * outDims.height))
        let pixelRatio = outPixels / srcPixels

        let ext = parameters.outputFileExtension.lowercased()
        let quality = Double(max(1, min(100, parameters.qualityPercent)))

        // Smooth empirical JPEG bytes-per-pixel curve: 60%->0.10, 75%->0.16, 90%->0.28, 100%->0.55
        let normalizedQ = quality / 100.0
        let jpegBPP = 0.04 + 0.51 * pow(normalizedQ, 3.6)

        let targetBPP: Double
        switch ext {
        case "jpg", "jpeg":
            targetBPP = jpegBPP
        case "heic", "heif":
            targetBPP = jpegBPP * 0.54
        case "webp":
            targetBPP = jpegBPP * 0.66
        case "avif":
            targetBPP = jpegBPP * 0.44
        case "jxl":
            targetBPP = jpegBPP * 0.48
        case "jp2":
            targetBPP = jpegBPP * 0.78
        case "png", "apng":
            let levelFactor: Double
            if parameters.pngCompressionLevel <= 2 {
                levelFactor = 1.14
            } else if parameters.pngCompressionLevel >= 8 {
                levelFactor = 0.88
            } else {
                levelFactor = 1.00
            }
            targetBPP = 1.45 * levelFactor
        case "gif":
            targetBPP = 0.35
        case "tif", "tiff":
            targetBPP = 2.40
        case "bmp", "tga":
            targetBPP = 3.00
        case "ico":
            targetBPP = 1.20
        case "pdf":
            targetBPP = jpegBPP * 1.10
        default:
            targetBPP = jpegBPP
        }

        let frameMultiplier: Double
        if parameters.preserveAnimation, let frameCount = source.imageFrameCount, frameCount > 1 {
            frameMultiplier = 1.0 + Double(frameCount - 1) * 0.60
        } else {
            frameMultiplier = 1.0
        }

        let modelBytes = outPixels * targetBPP * frameMultiplier

        let estimated: Double
        if let sourceBytes = source.sizeBytes, sourceBytes > 0 {
            let sourceScaled = Double(sourceBytes) * pixelRatio
            let sourceExt = source.fileExtension
            let isSameFormat = sourceExt == ext ||
                (["jpg", "jpeg"].contains(sourceExt) && ["jpg", "jpeg"].contains(ext)) ||
                (["heic", "heif"].contains(sourceExt) && ["heic", "heif"].contains(ext))
            if isSameFormat && quality < 95 {
                estimated = min(sourceScaled * 1.05, (modelBytes * 0.65) + (sourceScaled * 0.35))
            } else {
                let complexityClamped = min(max(sourceScaled, modelBytes * 0.35), modelBytes * 2.2)
                estimated = (modelBytes * 0.72) + (complexityClamped * 0.28)
            }
        } else {
            estimated = modelBytes
        }

        return max(1_024, Int64(estimated.rounded()))
    }

    // MARK: - Muxer & Overhead Helpers

    private static func canonicalMuxer(forExtension ext: String) -> String {
        switch ext.lowercased() {
        case "mp4": return "mp4"
        case "m4v", "m4a": return "ipod"
        case "mov": return "mov"
        case "mkv", "mka": return "matroska"
        case "webm": return "webm"
        case "ts", "m2ts", "mts": return "mpegts"
        case "mpg", "mpeg": return "mpeg"
        case "flv": return "flv"
        case "avi": return "avi"
        case "3gp", "3g2": return "3gp"
        case "ogg", "ogv", "oga": return "ogg"
        case "opus": return "opus"
        case "mp3": return "mp3"
        case "aac": return "adts"
        case "flac": return "flac"
        case "wav": return "wav"
        case "aif", "aiff": return "aiff"
        case "caf": return "caf"
        case "ac3": return "ac3"
        case "eac3": return "eac3"
        case "gif": return "gif"
        default: return ext.lowercased()
        }
    }

    private static func containerOverheadMultiplier(forMuxer muxer: String) -> Double {
        switch muxer {
        case "mpegts": return 1.070
        case "avi": return 1.025
        case "flv": return 1.018
        case "ogg": return 1.015
        case "mp4", "mov", "ipod", "3gp": return 1.012
        case "matroska", "webm": return 1.006
        default: return 1.010
        }
    }

    // MARK: - Size-Only Fallbacks (MKV/WebM/OGG/Exotic Sources)

    private static func fallbackVideoEstimateFromSourceSize(
        source: SourceItem,
        parameters: VideoParameters,
        muxer: String,
        isGIF: Bool
    ) -> Int64? {
        guard let sourceBytes = source.sizeBytes, sourceBytes > 0 else { return nil }
        if isGIF {
            let speed = max(0.25, parameters.gifPlaybackSpeed)
            return max(1_024, Int64((Double(sourceBytes) * 0.85 / speed).rounded()))
        }

        let resolvedEncoder = resolveEffectiveVideoEncoder(
            requested: parameters.videoEncoder,
            muxer: muxer,
            sourceCodec: source.videoCodec
        )
        let qualityFactor: Double
        switch parameters.qualityPreset {
        case .best: qualityFactor = 1.08
        case .high: qualityFactor = 0.88
        case .balanced: qualityFactor = 0.68
        case .compact: qualityFactor = 0.45
        }
        let codecFactor = videoEncoderBitRateFactor(resolvedEncoder)
        let overhead = containerOverheadMultiplier(forMuxer: muxer)
        return max(1_024, Int64((Double(sourceBytes) * qualityFactor * codecFactor * overhead).rounded()))
    }

    private static func fallbackAudioEstimateFromSourceSize(
        source: SourceItem,
        resolvedEncoder: AudioEncoderKind,
        parameters: AudioParameters
    ) -> Int64? {
        guard let sourceBytes = source.sizeBytes, sourceBytes > 0 else { return nil }
        let targetKbps = estimateAudioBitRateKbps(
            encoder: resolvedEncoder,
            explicitBitRateKbps: parameters.explicitBitRateKbps,
            sampleRateHz: parameters.sampleRateHz,
            channelCount: parameters.channelCount,
            sourceAudioCodec: source.audioCodec,
            sourceAudioBitRateKbps: nil,
            sourceBitsPerChannel: source.audioBitsPerChannel
        )
        let sourceExt = source.fileExtension
        let assumedSourceKbps: Double
        if ["wav", "aiff", "aif", "caf"].contains(sourceExt) {
            assumedSourceKbps = 1_411.2
        } else if ["flac", "alac"].contains(sourceExt) {
            assumedSourceKbps = 850.0
        } else {
            assumedSourceKbps = 192.0
        }
        let ratio = min(max(targetKbps / assumedSourceKbps, 0.08), 10.0)
        return max(1_024, Int64((Double(sourceBytes) * ratio).rounded()))
    }

    private static func fallbackImageEstimateFromSourceSize(
        source: SourceItem,
        parameters: ImageParameters
    ) -> Int64? {
        guard let sourceBytes = source.sizeBytes, sourceBytes > 0 else { return nil }
        let qualityFactor = Double(max(30, min(100, parameters.qualityPercent))) / 90.0
        let formatFactor: Double
        switch parameters.outputFileExtension.lowercased() {
        case "avif": formatFactor = 0.44
        case "jxl": formatFactor = 0.48
        case "heic", "heif": formatFactor = 0.54
        case "webp": formatFactor = 0.66
        case "png", "apng": formatFactor = 1.60
        case "tif", "tiff": formatFactor = 2.40
        case "bmp", "tga": formatFactor = 3.00
        default: formatFactor = 0.90
        }
        return max(1_024, Int64((Double(sourceBytes) * qualityFactor * formatFactor).rounded()))
    }
}
