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
        let videoProResProfile: String?
        let videoBitRateBps: Double?
        let audioCodec: String?
        let audioBitRateBps: Double?
        let audioSampleRateHz: Int?
        let audioChannelCount: Int?
        let audioBitsPerChannel: Int?
        let hasAudioTrack: Bool?
        let audioTrackCount: Int?
        let audioCodecs: [String]?
        let videoIsHDR: Bool?
        let videoIsTenBit: Bool?
        let videoHasAlpha: Bool?
        let audioIsFloatPCM: Bool?
        let attachedPictureBytes: Int64?
        let imageHasAlpha: Bool?
        let imageBitsPerComponent: Int?

        init(
            sizeBytes: Int64? = nil,
            pixelWidth: Int? = nil,
            pixelHeight: Int? = nil,
            durationSeconds: Double? = nil,
            nominalFrameRate: Double? = nil,
            fileExtension: String = "",
            imageFrameCount: Int? = nil,
            videoCodec: String? = nil,
            videoProResProfile: String? = nil,
            videoBitRateBps: Double? = nil,
            audioCodec: String? = nil,
            audioBitRateBps: Double? = nil,
            audioSampleRateHz: Int? = nil,
            audioChannelCount: Int? = nil,
            audioBitsPerChannel: Int? = nil,
            hasAudioTrack: Bool? = nil,
            audioTrackCount: Int? = nil,
            audioCodecs: [String]? = nil,
            videoIsHDR: Bool? = nil,
            videoIsTenBit: Bool? = nil,
            videoHasAlpha: Bool? = nil,
            audioIsFloatPCM: Bool? = nil,
            attachedPictureBytes: Int64? = nil,
            imageHasAlpha: Bool? = nil,
            imageBitsPerComponent: Int? = nil
        ) {
            self.sizeBytes = sizeBytes
            self.pixelWidth = pixelWidth
            self.pixelHeight = pixelHeight
            self.durationSeconds = durationSeconds
            self.nominalFrameRate = nominalFrameRate
            self.fileExtension = fileExtension.lowercased()
            self.imageFrameCount = imageFrameCount
            self.videoCodec = videoCodec?.lowercased()
            self.videoProResProfile = videoProResProfile?.lowercased()
            self.videoBitRateBps = videoBitRateBps
            self.audioCodec = audioCodec?.lowercased()
            self.audioBitRateBps = audioBitRateBps
            self.audioSampleRateHz = audioSampleRateHz
            self.audioChannelCount = audioChannelCount
            self.audioBitsPerChannel = audioBitsPerChannel
            self.hasAudioTrack = hasAudioTrack
            self.audioTrackCount = audioTrackCount
            self.audioCodecs = audioCodecs?.map { $0.lowercased() }
            self.videoIsHDR = videoIsHDR
            self.videoIsTenBit = videoIsTenBit
            self.videoHasAlpha = videoHasAlpha
            self.audioIsFloatPCM = audioIsFloatPCM
            self.attachedPictureBytes = attachedPictureBytes
            self.imageHasAlpha = imageHasAlpha
            self.imageBitsPerComponent = imageBitsPerComponent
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
            videoProResProfile: metadata.videoProResProfile,
            videoBitRateBps: metadata.videoBitRateBps,
            audioCodec: metadata.audioCodec,
            audioBitRateBps: metadata.audioBitRateBps,
            audioSampleRateHz: metadata.audioSampleRateHz,
            audioChannelCount: metadata.audioChannelCount,
            audioBitsPerChannel: metadata.audioBitsPerChannel,
            hasAudioTrack: metadata.hasAudioTrack,
            audioTrackCount: metadata.audioTrackCount,
            audioCodecs: metadata.audioCodecs,
            videoIsHDR: metadata.videoIsHDR,
            videoIsTenBit: metadata.videoIsTenBit,
            videoHasAlpha: metadata.videoHasAlpha,
            audioIsFloatPCM: metadata.audioIsFloatPCM,
            attachedPictureBytes: metadata.attachedPictureBytes,
            imageHasAlpha: metadata.imageHasAlpha,
            imageBitsPerComponent: metadata.imageBitsPerComponent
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
        let sourceFPS = (source.nominalFrameRate.flatMap { ($0.isFinite && $0 > 0) ? $0 : nil }) ?? 30.0

        let resolvedEncoder = isGIF
            ? .gif
            : resolveEffectiveVideoEncoder(
                requested: parameters.videoEncoder,
                muxer: muxer,
                source: source,
                sourceWidth: srcW,
                sourceHeight: srcH
            )

        // Match FFmpegArgumentBuilder+Video effective output resolution caps:
        // - GIF defaults to max 1920x1920 when resolution is Original
        // - MPEG-2 Main Profile @ High Level caps Original sources > 1920x1080 to 1920x1080
        let effectiveMaxDims: (width: Int, height: Int)?
        if let maxW = parameters.targetMaxWidth, let maxH = parameters.targetMaxHeight, maxW > 0, maxH > 0 {
            effectiveMaxDims = (maxW, maxH)
        } else if isGIF {
            effectiveMaxDims = (1920, 1920)
        } else if resolvedEncoder == .mpeg2CPU && (max(srcW, srcH) > 1920 || min(srcW, srcH) > 1080) {
            effectiveMaxDims = (1920, 1080)
        } else {
            effectiveMaxDims = nil
        }

        let outDims: (width: Int, height: Int)
        if let maxDims = effectiveMaxDims {
            if isGIF {
                let geom = ImageConversionCoreSupport.resolveResizeGeometry(
                    rawWidth: srcW,
                    rawHeight: srcH,
                    orientation: 1,
                    maxDimensions: maxDims
                )
                outDims = (geom.orientedTargetWidth, geom.orientedTargetHeight)
            } else {
                outDims = FFmpegVideoEncodingSupport.computeEvenPortraitAwareDimensions(
                    sourceWidth: srcW,
                    sourceHeight: srcH,
                    maxDimensions: maxDims
                )
            }
        } else {
            outDims = (srcW, srcH)
        }

        // Match FFmpegArgumentBuilder+Video effective FPS rules
        let targetFPS: Double
        if isGIF {
            if let explicitFPS = parameters.targetFrameRate, explicitFPS > 0 {
                targetFPS = Double(min(max(1, explicitFPS), 50))
            } else {
                targetFPS = min(sourceFPS, 20.0)
            }
        } else if let explicitFPS = parameters.targetFrameRate, explicitFPS > 0 {
            targetFPS = Double(explicitFPS)
        } else if resolvedEncoder == .mpeg4CPU || resolvedEncoder == .mpeg2CPU {
            let standardRates = [24.0, 25.0, 30.0, 50.0, 60.0]
            targetFPS = standardRates.min(by: { abs($0 - sourceFPS) < abs($1 - sourceFPS) }) ?? 30.0
        } else {
            targetFPS = sourceFPS
        }

        let sourceAudioTrackCount: Int = {
            if source.hasAudioTrack == false { return 0 }
            if let explicitCount = source.audioTrackCount, explicitCount >= 0 {
                return explicitCount
            }
            if let codecs = source.audioCodecs, !codecs.isEmpty {
                return codecs.count
            }
            return source.audioCodec != nil ? 1 : 0
        }()

        let estimatedSourceAudioTotalKbps: Double = {
            guard sourceAudioTrackCount > 0 else { return 0.0 }
            let perTrack: Double
            if let bps = source.audioBitRateBps, bps.isFinite, bps > 0 {
                perTrack = bps / 1000.0
            } else {
                perTrack = 192.0
            }
            return perTrack * Double(sourceAudioTrackCount)
        }()

        let sourceVideoKbps: Double? = {
            if let bps = source.videoBitRateBps, bps.isFinite, bps > 0 {
                return bps / 1000.0
            }
            if let sourceBytes = source.sizeBytes, sourceBytes > 0 {
                let sourceMuxer = canonicalMuxer(forExtension: source.fileExtension)
                let sourceOverhead = containerOverheadMultiplier(forMuxer: sourceMuxer)
                let totalSourceKbps = (Double(sourceBytes) * 8.0) / (duration * 1000.0 * sourceOverhead)
                return max(100.0, totalSourceKbps - estimatedSourceAudioTotalKbps)
            }
            return nil
        }()

        if isGIF {
            return estimateVideoGIFBytes(
                duration: duration,
                outputWidth: outDims.width,
                outputHeight: outDims.height,
                gifFPS: targetFPS,
                playbackSpeed: parameters.gifPlaybackSpeed,
                sourceWidth: srcW,
                sourceHeight: srcH,
                sourceFPS: sourceFPS,
                sourceCodec: source.videoCodec,
                sourceProResProfile: source.videoProResProfile,
                sourceVideoKbps: sourceVideoKbps
            )
        }

        // Match VideoConversionEngine+FFmpegConversion.swift stream-copy eligibility:
        // Auto encoder + no explicit resolution/FPS/bitrate selection + Best or High quality preset.
        let hasExplicitVideoTransform = (parameters.targetMaxWidth != nil && parameters.targetMaxHeight != nil)
            || parameters.targetFrameRate != nil
        let allowsAutoQualityStreamCopy = parameters.qualityPreset == .best || parameters.qualityPreset == .high
        let canStreamCopyVideo = parameters.videoEncoder == .auto
            && !hasExplicitVideoTransform
            && parameters.explicitVideoBitRateKbps == nil
            && allowsAutoQualityStreamCopy
            && FFmpegVideoEncodingSupport.canStreamCopyVideo(
                sourceCodec: source.videoCodec,
                toMuxer: muxer
            )

        // When both video and all audio tracks are stream-copied (or source has no audio),
        // scale sourceBytes directly by container overhead ratio so same-container remuxes
        // (e.g., MP4 -> MP4 Auto) match the source file size without double-counting overhead.
        if canStreamCopyVideo,
           let sourceBytes = source.sizeBytes, sourceBytes > 0,
           canStreamCopyVideoAudio(source: source, muxer: muxer, parameters: parameters) {
            let sourceMuxer = canonicalMuxer(forExtension: source.fileExtension)
            let overheadRatio = containerOverheadMultiplier(forMuxer: muxer)
                / containerOverheadMultiplier(forMuxer: sourceMuxer)
            return max(1_024, Int64((Double(sourceBytes) * overheadRatio).rounded()))
        }

        let videoKbps: Double
        if canStreamCopyVideo, let sourceVideoKbps {
            videoKbps = sourceVideoKbps
        } else if let explicitKbps = parameters.explicitVideoBitRateKbps,
                  explicitKbps > 0,
                  encoderSupportsExplicitVideoBitRate(resolvedEncoder) {
            videoKbps = estimateExplicitVideoBitRateKbps(
                requestedKbps: Double(explicitKbps),
                encoder: resolvedEncoder,
                outputWidth: outDims.width,
                outputHeight: outDims.height,
                outputFPS: targetFPS
            )
        } else if resolvedEncoder == .proResGPU || resolvedEncoder == .proResCPU {
            videoKbps = estimateProResBitRateKbps(
                encoder: resolvedEncoder,
                quality: parameters.qualityPreset,
                outputWidth: outDims.width,
                outputHeight: outDims.height,
                outputFPS: targetFPS,
                preservesAlpha: source.videoHasAlpha == true
            )
        } else {
            let preservesHDR = (source.videoIsHDR == true) && videoEncoderSupportsHDR(resolvedEncoder)
            let preservesTenBit = preservesHDR || ((source.videoIsTenBit == true) && videoEncoderSupportsHDR(resolvedEncoder))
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
                sourceProResProfile: source.videoProResProfile,
                sourceVideoKbps: sourceVideoKbps,
                preservesHDR: preservesHDR,
                preservesTenBit: preservesTenBit
            )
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

    private static func estimateVideoGIFBytes(
        duration: Double,
        outputWidth: Int,
        outputHeight: Int,
        gifFPS: Double,
        playbackSpeed: Double,
        sourceWidth: Int,
        sourceHeight: Int,
        sourceFPS: Double,
        sourceCodec: String?,
        sourceProResProfile: String?,
        sourceVideoKbps: Double?
    ) -> Int64 {
        let speed = (playbackSpeed.isFinite && playbackSpeed > 0) ? playbackSpeed : 1.0
        let effectiveDuration = duration / speed
        let frameCount = max(1.0, effectiveDuration * gifFPS)
        let pixels = Double(max(1, outputWidth * outputHeight))

        // Infer scene visual complexity relative to a standard 1080p30 H.264 stream (~7.5 Mbps)
        let complexityFactor: Double
        if let sourceVideoKbps, sourceVideoKbps.isFinite, sourceVideoKbps > 0 {
            let srcPixels = Double(max(1, sourceWidth * sourceHeight))
            let expectedRefKbps = 7_500.0
                * sourceVideoCodecEfficiencyFactor(sourceCodec, proResProfile: sourceProResProfile)
                * pow(srcPixels / Double(1920 * 1080), 0.88)
                * pow(max(1.0, sourceFPS) / 30.0, 0.72)
            let ratio = sourceVideoKbps / max(200.0, expectedRefKbps)
            complexityFactor = min(max(pow(ratio, 0.35), 0.55), 1.85)
        } else {
            complexityFactor = 1.0
        }

        // Higher GIF FPS increases inter-frame similarity for diff_mode=rectangle compression
        let interFrameFactor = min(max(pow(15.0 / max(1.0, gifFPS), 0.22), 0.72), 1.32)
        // Empirical palette-dithered GIF compression ~0.16 bytes/pixel/frame at 15fps baseline
        let bytesPerFrame = pixels * 0.16 * complexityFactor * interFrameFactor
        let estimated = Int64((frameCount * bytesPerFrame).rounded()) + 1_024
        return max(1_024, estimated)
    }

    private static func estimateProResBitRateKbps(
        encoder: VideoEncoderKind,
        quality: VideoQualityPreset,
        outputWidth: Int,
        outputHeight: Int,
        outputFPS: Double,
        preservesAlpha: Bool
    ) -> Double {
        // Apple ProRes official target data rates at 1920x1080 @ 29.97/30 fps
        let base1080p30Kbps: Double
        if preservesAlpha {
            // ProRes 4444 (12-bit + alpha)
            base1080p30Kbps = 330_000
        } else {
            switch quality {
            case .best: base1080p30Kbps = 220_000      // ProRes 422 HQ
            case .high, .balanced: base1080p30Kbps = 147_000 // ProRes 422 Standard
            case .compact: base1080p30Kbps = 102_000   // ProRes 422 LT
            }
        }
        let pixelRatio = Double(max(1, outputWidth * outputHeight)) / Double(1920 * 1080)
        let fpsRatio = max(0.25, outputFPS / 30.0)
        // All-intra codec scales nearly linearly with pixels and frame rate
        let encoderFactor: Double = encoder == .proResCPU ? 1.03 : 1.00
        return base1080p30Kbps * max(0.15, pow(pixelRatio, 0.96)) * pow(fpsRatio, 0.95) * encoderFactor
    }

    private static func encoderSupportsExplicitVideoBitRate(_ encoder: VideoEncoderKind) -> Bool {
        switch encoder {
        case .auto, .proResGPU, .proResCPU, .gif:
            return false
        default:
            return true
        }
    }

    /// Models explicit `-b:v` target bitrates including per-encoder ABR overhead and physical
    /// bits-per-pixel saturation ceilings on very small resolutions (e.g. 320x240 @ 50 Mbps).
    private static func estimateExplicitVideoBitRateKbps(
        requestedKbps: Double,
        encoder: VideoEncoderKind,
        outputWidth: Int,
        outputHeight: Int,
        outputFPS: Double
    ) -> Double {
        let pixels = Double(max(1, outputWidth * outputHeight))
        let fps = (outputFPS.isFinite && outputFPS > 0) ? outputFPS : 30.0
        let maxBPPF: Double
        let abrOverhead: Double
        switch encoder {
        case .av1CPU:
            maxBPPF = 1.6
            abrOverhead = 1.05
        case .hevcCPU, .hevcGPU, .vp9CPU:
            maxBPPF = 1.8
            abrOverhead = 1.00
        case .h264CPU, .h264GPU, .auto:
            maxBPPF = 2.2
            abrOverhead = 1.00
        case .vp8CPU:
            maxBPPF = 2.2
            abrOverhead = 1.00
        case .mpeg4CPU, .mpeg2CPU:
            maxBPPF = 2.8
            abrOverhead = 1.04
        case .proResGPU, .proResCPU, .gif:
            return requestedKbps
        }
        let physicalSaturationKbps = max(500.0, (pixels * fps * maxBPPF) / 1000.0)
        return min(requestedKbps * abrOverhead, physicalSaturationKbps)
    }

    private static func videoEncoderSupportsHDR(_ encoder: VideoEncoderKind) -> Bool {
        switch encoder {
        case .hevcGPU, .hevcCPU, .av1CPU, .vp9CPU, .proResGPU, .proResCPU:
            return true
        default:
            return false
        }
    }

    /// Mirrors `VideoConversionEngine.defaultAutoVideoCodecCandidates` priority order.
    private static func resolveEffectiveVideoEncoder(
        requested: VideoEncoderKind,
        muxer: String,
        source: SourceItem,
        sourceWidth: Int,
        sourceHeight: Int
    ) -> VideoEncoderKind {
        guard requested == .auto else { return requested }

        let preferAlpha = source.videoHasAlpha == true
        let sourceCodec = source.videoCodec?.lowercased()
        let sourceIsHighEfficiency = sourceCodec == "hevc"
            || sourceCodec == "h265"
            || sourceCodec == "av1"
            || sourceCodec == "vp9"
        let sourceExceeds1080p = max(sourceWidth, sourceHeight) > 1920
        let preferHighBitDepth = (source.videoIsHDR == true)
            || (source.videoIsTenBit == true)
            || sourceIsHighEfficiency
            || sourceExceeds1080p

        switch muxer {
        case "webm":
            return .vp9CPU
        case "ogg":
            return .vp8CPU
        case "mpeg":
            return .h264GPU
        case "mov", "matroska":
            if preferAlpha {
                return .proResGPU
            }
            return preferHighBitDepth ? .hevcGPU : .h264GPU
        case "mp4", "mpegts":
            return (preferAlpha || preferHighBitDepth) ? .hevcGPU : .h264GPU
        case "ipod", "flv", "3gp", "avi":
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
            return 0.52
        case .hevcCPU:
            return 0.62
        case .vp9CPU:
            return 0.67
        case .hevcGPU:
            return 0.72
        case .h264CPU:
            return 0.88
        case .h264GPU, .auto:
            return 1.00
        case .vp8CPU:
            return 1.15
        case .mpeg4CPU:
            return 1.34
        case .mpeg2CPU:
            return 1.78
        case .proResGPU, .proResCPU:
            return 12.0
        case .gif:
            return 0.85
        }
    }

    private static func sourceVideoCodecEfficiencyFactor(
        _ codec: String?,
        proResProfile: String? = nil
    ) -> Double {
        switch codec?.lowercased() {
        case "av1":
            return 0.56
        case "hevc", "h265":
            return 0.72
        case "vp9":
            return 0.69
        case "h264", "avc1":
            return 1.00
        case "vp8":
            return 1.15
        case "mpeg4", "h263":
            return 1.34
        case "mpeg2video":
            return 1.78
        case "mjpeg":
            return 3.40
        case "prores":
            switch proResProfile?.lowercased() {
            case "proxy": return 4.0
            case "lt": return 8.5
            case "standard": return 12.0
            case "hq": return 18.0
            case "4444": return 27.0
            case "4444xq": return 40.0
            default: return 12.0
            }
        default:
            return 1.00
        }
    }

    /// Per-encoder quality scaling relative to `.high` (1.00) based on actual FFmpeg CRF/q:v/QP tables.
    private static func videoEncoderQualityCurveMultiplier(
        encoder: VideoEncoderKind,
        quality: VideoQualityPreset
    ) -> Double {
        switch encoder {
        case .av1CPU:
            // libsvtav1 (0..63 scale, tune=0): CRF 18 is near-lossless (~2.35x CRF 22), while CRF 28/35 compress heavily
            switch quality {
            case .best: return 2.35
            case .high: return 1.00
            case .balanced: return 0.52
            case .compact: return 0.26
            }
        case .vp9CPU:
            // libvpx-vp9 CRF 18 / 22 / 28 / 35
            switch quality {
            case .best: return 1.65
            case .high: return 1.00
            case .balanced: return 0.56
            case .compact: return 0.28
            }
        case .hevcCPU:
            // libx265 CRF 19 / 22 / 25 / 30
            switch quality {
            case .best: return 1.44
            case .high: return 1.00
            case .balanced: return 0.65
            case .compact: return 0.34
            }
        case .h264CPU:
            // libx264 CRF 18 / 20 / 23 / 28
            switch quality {
            case .best: return 1.34
            case .high: return 1.00
            case .balanced: return 0.66
            case .compact: return 0.36
            }
        case .hevcGPU, .h264GPU, .auto:
            // VideoToolbox q:v 70 / 62 / 54 / 44 & iOS baseline curves
            switch quality {
            case .best: return 1.54
            case .high: return 1.00
            case .balanced: return 0.60
            case .compact: return 0.32
            }
        case .vp8CPU:
            // libvpx CRF 4/8/14/22 with explicit caps 12M/8M/4M/2M
            switch quality {
            case .best: return 1.48
            case .high: return 1.00
            case .balanced: return 0.58
            case .compact: return 0.30
            }
        case .mpeg4CPU, .mpeg2CPU:
            // q:v 2 / 3 / 5 / 8 (calibrated against FFmpeg mpeg4/mpeg2video measurements)
            switch quality {
            case .best: return 1.48
            case .high: return 1.00
            case .balanced: return 0.68
            case .compact: return 0.44
            }
        case .proResGPU, .proResCPU, .gif:
            return 1.0
        }
    }

    private static func canStreamCopyVideoAudio(
        source: SourceItem,
        muxer: String,
        parameters: VideoParameters
    ) -> Bool {
        if muxer == "gif" || source.hasAudioTrack == false {
            return true
        }
        let hasAudioTransform = parameters.audioSampleRateHz != nil
            || parameters.audioChannelCount != nil
            || parameters.audioBitRateKbps != nil
        let sourceAudioCodecs = source.audioCodecs ?? (source.audioCodec.map { [$0] } ?? [])
        return parameters.audioEncoder == .auto
            && !hasAudioTransform
            && !sourceAudioCodecs.isEmpty
            && FFmpegVideoEncodingSupport.canStreamCopyAllAudio(
                sourceCodecs: sourceAudioCodecs,
                toMuxer: muxer
            )
    }

    private static func hardwareBaseline1080p30Kbps(isHEVC: Bool, quality: VideoQualityPreset) -> Double {
        if isHEVC {
            switch quality {
            case .best: return 14_000
            case .high: return 9_000
            case .balanced: return 5_500
            case .compact: return 3_000
            }
        }
        switch quality {
        case .best: return 20_000
        case .high: return 13_000
        case .balanced: return 7_500
        case .compact: return 4_000
        }
    }

    /// Empirically calibrated 1080p30 `.high` intrinsic target bitrates for each encoder's actual CRF/q:v mode.
    private static func intrinsicHigh1080p30BitRateKbps(for encoder: VideoEncoderKind) -> Double {
        switch encoder {
        case .av1CPU: return 4_450      // libsvtav1 -crf 22 (Best -crf 18 ~= 10,450)
        case .hevcCPU: return 4_800     // libx265 -crf 22
        case .vp9CPU: return 5_200      // libvpx-vp9 -crf 22
        case .hevcGPU: return 5_800     // hevc_videotoolbox -q:v 62
        case .h264CPU: return 7_400     // libx264 -crf 20
        case .h264GPU, .auto: return 8_600 // h264_videotoolbox -q:v 62
        case .vp8CPU: return 9_200      // libvpx -crf 8 (capped by -b:v 8M)
        case .mpeg4CPU: return 15_400   // mpeg4 -q:v 3 (Best -q:v 2 ~= 22,800)
        case .mpeg2CPU: return 21_000   // mpeg2video -q:v 3
        case .proResGPU, .proResCPU: return 147_000
        case .gif: return 6_000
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
        sourceProResProfile: String?,
        sourceVideoKbps: Double?,
        preservesHDR: Bool,
        preservesTenBit: Bool
    ) -> Double {
        let normalizedOutFPS = (outputFPS.isFinite && outputFPS > 0) ? outputFPS : 30.0
        let outPixels = Double(max(1, outputWidth * outputHeight))
        let pixelRatio = outPixels / Double(1920 * 1080)

        // 1. Hardware VideoToolbox path: mirror FFmpegVideoEncodingSupport.qualityArguments exactly
        if targetEncoder == .h264GPU || targetEncoder == .hevcGPU {
            let isHEVC = targetEncoder == .hevcGPU
            let cappedKbps = FFmpegVideoEncodingSupport.recommendedIOSHardwareBitRateKbps(
                isHEVC: isHEVC,
                outputWidth: outputWidth,
                outputHeight: outputHeight,
                outputFPS: normalizedOutFPS,
                quality: quality,
                preservesHDR: preservesHDR,
                sourceWidth: sourceWidth,
                sourceHeight: sourceHeight,
                sourceFPS: sourceFPS,
                sourceBitRateBps: sourceVideoKbps.map { $0 * 1000.0 },
                sourceCodecTier: FFmpegVideoEncodingSupport.SourceVideoCodecTier.fromFFmpegCodecName(sourceCodec)
            )
            #if os(iOS)
            return Double(cappedKbps)
            #else
            if let sourceVideoKbps, sourceVideoKbps.isFinite, sourceVideoKbps > 0 {
                let hwResolutionFactor = min(max(pixelRatio, 0.30), 10.0)
                let hwFPSFactor = min(max(pow(normalizedOutFPS / 30.0, 0.75), 0.75), 2.8)
                let hwHDRFactor = preservesHDR ? 1.20 : 1.0
                let baselineKbps = hardwareBaseline1080p30Kbps(isHEVC: isHEVC, quality: quality)
                    * hwResolutionFactor * hwFPSFactor * hwHDRFactor
                if Double(cappedKbps) < baselineKbps * 0.50 {
                    // macOS VideoToolbox switches to `-b:v cappedKbps` for low-bitrate sources.
                    // VideoToolbox tracks `-b:v` slightly below target (~0.99x) so with ~1.2% MP4 muxing
                    // overhead, total file size matches `cappedKbps` within ~1%.
                    return min(max(Double(cappedKbps) * 0.99, 200.0), isHEVC ? 180_000.0 : 240_000.0)
                }
            }
            #endif
        }

        // 2. CRF / Fixed-QP / macOS VideoToolbox `-q:v` path:
        // Quality-based encoders do NOT cap to source bitrate — they encode decoded pixels at a fixed
        // quantizer (e.g. SVT-AV1 CRF 18 or MPEG-4 q:v 2), modulated only by scene complexity.
        let baseHighKbps = intrinsicHigh1080p30BitRateKbps(for: targetEncoder)
        let qualityMultiplier = videoEncoderQualityCurveMultiplier(encoder: targetEncoder, quality: quality)
        let resolutionFactor = min(max(pow(pixelRatio, 0.86), 0.10), 10.0)
        let fpsFactor = min(max(pow(normalizedOutFPS / 30.0, 0.72), 0.30), 2.8)
        let hdrBitDepthFactor: Double = preservesHDR ? 1.20 : (preservesTenBit ? 1.06 : 1.0)

        var targetKbps = baseHighKbps
            * qualityMultiplier
            * resolutionFactor
            * fpsFactor
            * hdrBitDepthFactor

        if let sourceVideoKbps, sourceVideoKbps.isFinite, sourceVideoKbps > 0 {
            let srcPixels = Double(max(1, sourceWidth * sourceHeight))
            let normalizedSrcFPS = (sourceFPS.isFinite && sourceFPS > 0) ? sourceFPS : normalizedOutFPS
            let sourceEfficiency = sourceVideoCodecEfficiencyFactor(sourceCodec, proResProfile: sourceProResProfile)
            let expectedSourceKbps = 7_500.0
                * sourceEfficiency
                * min(max(pow(srcPixels / Double(1920 * 1080), 0.86), 0.10), 10.0)
                * min(max(pow(normalizedSrcFPS / 30.0, 0.72), 0.30), 2.8)
            let complexityRatio = sourceVideoKbps / max(200.0, expectedSourceKbps)

            let complexityFactor: Double
            if targetEncoder == .mpeg4CPU || targetEncoder == .mpeg2CPU {
                // Fixed-quantizer MPEG-4/MPEG-2 (-q:v 2..8) is weakly sensitive to source compression
                complexityFactor = min(max(pow(complexityRatio, 0.18), 0.82), 1.35)
            } else {
                complexityFactor = min(max(pow(complexityRatio, 0.35), 0.68), 1.60)
            }
            targetKbps *= complexityFactor
        }

        // VP8 applies hard -b:v ceilings in FFmpegVideoEncodingSupport.qualityArguments (12M/8M/4M/2M)
        if targetEncoder == .vp8CPU {
            let vp8CapKbps: Double
            switch quality {
            case .best: vp8CapKbps = 12_000
            case .high: vp8CapKbps = 8_000
            case .balanced: vp8CapKbps = 4_000
            case .compact: vp8CapKbps = 2_000
            }
            targetKbps = min(targetKbps, vp8CapKbps)
        }

        let maxKbps: Double = (targetEncoder == .hevcGPU || targetEncoder == .hevcCPU || targetEncoder == .av1CPU)
            ? 180_000.0
            : 240_000.0
        return min(max(targetKbps, 200.0), maxKbps)
    }

    private static func estimateVideoAudioTrackKbps(
        source: SourceItem,
        muxer: String,
        parameters: VideoParameters
    ) -> Double {
        if muxer == "gif" {
            return 0.0
        }

        // Respect silent (video-only) sources when audio track presence was probed
        if source.hasAudioTrack == false {
            return 0.0
        }

        let trackCount = max(1, source.audioTrackCount ?? source.audioCodecs?.count ?? 1)
        let hasAudioTransform = parameters.audioSampleRateHz != nil
            || parameters.audioChannelCount != nil
            || parameters.audioBitRateKbps != nil

        let sourceAudioCodecs = source.audioCodecs ?? (source.audioCodec.map { [$0] } ?? [])
        let canStreamCopyAudio: Bool
        if parameters.audioEncoder == .auto && !hasAudioTransform && !sourceAudioCodecs.isEmpty {
            canStreamCopyAudio = FFmpegVideoEncodingSupport.canStreamCopyAllAudio(
                sourceCodecs: sourceAudioCodecs,
                toMuxer: muxer
            )
        } else {
            canStreamCopyAudio = false
        }

        if canStreamCopyAudio {
            let perTrackKbps: Double
            if let bps = source.audioBitRateBps, bps.isFinite, bps > 0 {
                perTrackKbps = bps / 1000.0
            } else {
                perTrackKbps = 192.0
            }
            return perTrackKbps * Double(trackCount)
        }

        let preferLossless = parameters.audioBitRateKbps == nil
            && FFmpegAudioEncodingSupport.isLosslessAudioCodec(source.audioCodec)
        let resolvedAudioEncoder = resolveEffectiveAudioEncoder(
            requested: parameters.audioEncoder,
            muxer: muxer,
            preferLossless: preferLossless,
            isVideoContainer: true
        )
        let perTrackKbps = estimateAudioBitRateKbps(
            encoder: resolvedAudioEncoder,
            explicitBitRateKbps: parameters.audioBitRateKbps,
            sampleRateHz: parameters.audioSampleRateHz ?? source.audioSampleRateHz,
            channelCount: parameters.audioChannelCount ?? source.audioChannelCount,
            sourceAudioCodec: source.audioCodec,
            sourceAudioBitRateKbps: source.audioBitRateBps.map { $0 / 1000.0 },
            sourceBitsPerChannel: source.audioBitsPerChannel,
            sourceIsFloatPCM: source.audioIsFloatPCM
        )
        return perTrackKbps * Double(trackCount)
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
        let preferLossless = parameters.explicitBitRateKbps == nil
            && FFmpegAudioEncodingSupport.isLosslessAudioCodec(source.audioCodec)
        let resolvedEncoder = resolveEffectiveAudioEncoder(
            requested: parameters.audioEncoder,
            muxer: muxer,
            preferLossless: preferLossless
        )

        guard let duration = source.durationSeconds, duration.isFinite, duration > 0 else {
            return fallbackAudioEstimateFromSourceSize(
                source: source,
                resolvedEncoder: resolvedEncoder,
                muxer: muxer,
                parameters: parameters
            )
        }

        let artworkBytes: Double = {
            guard let bytes = source.attachedPictureBytes, bytes > 0,
                  FFmpegAudioEncodingSupport.muxerSupportsAttachedPicture(muxer) else {
                return 0.0
            }
            return Double(bytes)
        }()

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
                let bytes = (bps / 8.0) * duration * containerOverheadMultiplier(forMuxer: muxer) + artworkBytes
                return max(1_024, Int64(bytes.rounded()))
            }
            if let sourceBytes = source.sizeBytes, sourceBytes > 0,
               source.videoCodec == nil,
               !isVideoContainerExtension(source.fileExtension) {
                let sourceMuxer = canonicalMuxer(forExtension: source.fileExtension)
                let adjustedBytes = Double(sourceBytes)
                    * (containerOverheadMultiplier(forMuxer: muxer) / containerOverheadMultiplier(forMuxer: sourceMuxer))
                return max(1_024, Int64(adjustedBytes.rounded()))
            }
        }

        let kbps = estimateAudioBitRateKbps(
            encoder: resolvedEncoder,
            explicitBitRateKbps: parameters.explicitBitRateKbps,
            sampleRateHz: parameters.sampleRateHz ?? source.audioSampleRateHz,
            channelCount: parameters.channelCount ?? source.audioChannelCount,
            sourceAudioCodec: source.audioCodec,
            sourceAudioBitRateKbps: source.audioBitRateBps.map { $0 / 1000.0 },
            sourceBitsPerChannel: source.audioBitsPerChannel,
            sourceIsFloatPCM: source.audioIsFloatPCM
        )
        let overhead = containerOverheadMultiplier(forMuxer: muxer)
        let bytes = ((kbps * 1000.0 / 8.0) * duration) * overhead + artworkBytes
        return max(1_024, Int64(bytes.rounded()))
    }

    /// Mirrors `VideoConversionEngine.defaultAutoAudioCodecCandidates` (including `preferLossless`).
    private static func resolveEffectiveAudioEncoder(
        requested: AudioEncoderKind,
        muxer: String,
        preferLossless: Bool = false,
        isVideoContainer: Bool = false
    ) -> AudioEncoderKind {
        guard requested == .auto else { return requested }
        if preferLossless {
            switch muxer {
            case "wav", "aiff", "avi":
                return .pcm
            case "ipod":
                return isVideoContainer ? .aac : .alac
            case "mp4", "mov", "caf", "matroska":
                return .alac
            case "flac", "ogg":
                return .flac
            case "opus", "webm":
                return .opus
            case "mp3", "mpeg":
                return .mp3
            case "ac3", "eac3":
                return .ac3
            case "adts", "flv", "3gp", "mpegts":
                return .aac
            default:
                return .aac
            }
        }
        switch muxer {
        case "wav", "aiff":
            return .pcm
        case "caf":
            return .alac
        case "flac":
            return .flac
        case "mp3", "mpeg":
            return .mp3
        case "opus", "webm", "ogg":
            return .opus
        case "ac3", "eac3":
            return .ac3
        case "ipod", "mp4", "mov", "adts", "flv", "3gp", "avi", "mpegts", "matroska":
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
        sourceBitsPerChannel: Int?,
        sourceIsFloatPCM: Bool?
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

        let rawSampleRate = sampleRateHz ?? 44_100
        let effectiveSampleRate: Double
        switch encoder {
        case .opus:
            let validOpus = [8000, 12000, 16000, 24000, 48000]
            effectiveSampleRate = Double(validOpus.contains(rawSampleRate) ? rawSampleRate : 48_000)
        case .ac3:
            let validAC3 = [32000, 44100, 48000]
            effectiveSampleRate = Double(validAC3.contains(rawSampleRate) ? rawSampleRate : 48_000)
        case .aac, .mp3:
            let validStandard = [8000, 11025, 12000, 16000, 22050, 24000, 32000, 44100, 48000]
            effectiveSampleRate = Double(validStandard.contains(rawSampleRate) ? rawSampleRate : 48_000)
        default:
            effectiveSampleRate = Double(rawSampleRate)
        }

        let sourceIsLossless = FFmpegAudioEncodingSupport.isLosslessAudioCodec(sourceAudioCodec)
        let normalizedSourceCodec = sourceAudioCodec?.lowercased() ?? ""

        if encoder == .pcm {
            // Mirrors FFmpegAudioEncodingSupport.prioritizedPCMCodecs
            let bitsPerSample: Double
            if sourceIsLossless {
                if sourceIsFloatPCM == true
                    || normalizedSourceCodec.hasPrefix("pcm_f32")
                    || normalizedSourceCodec.hasPrefix("pcm_f64")
                    || normalizedSourceCodec.hasPrefix("pcm_s32")
                    || (sourceBitsPerChannel ?? 0) >= 32 {
                    bitsPerSample = 32.0
                } else if normalizedSourceCodec.hasPrefix("pcm_s16")
                    || normalizedSourceCodec.hasPrefix("pcm_u8")
                    || (sourceBitsPerChannel.map { $0 > 0 && $0 <= 16 } ?? false) {
                    bitsPerSample = 16.0
                } else {
                    bitsPerSample = 24.0
                }
            } else {
                bitsPerSample = 24.0
            }
            return (effectiveSampleRate * channels * bitsPerSample) / 1000.0
        }

        if encoder == .flac || encoder == .alac {
            let bitsPerSample: Double = (sourceBitsPerChannel ?? 16) >= 24 ? 24.0 : 16.0
            let uncompressedKbps = (effectiveSampleRate * channels * bitsPerSample) / 1000.0
            let baseRatio: Double
            if !sourceIsLossless && sourceAudioCodec != nil {
                // Bandwidth-limited lossy sources compress slightly tighter in lossless codecs
                baseRatio = encoder == .flac ? 0.52 : 0.58
            } else if bitsPerSample >= 24.0 {
                // 24-bit noise floor has higher entropy than 16-bit
                baseRatio = encoder == .flac ? 0.68 : 0.73
            } else {
                baseRatio = encoder == .flac ? 0.58 : 0.64
            }

            // If source is already FLAC/ALAC with a known bitrate, blend its measured compression ratio
            if let sourceAudioBitRateKbps,
               sourceAudioBitRateKbps.isFinite,
               sourceAudioBitRateKbps > 0,
               (normalizedSourceCodec == "flac" || normalizedSourceCodec == "alac") {
                let measuredRatio = min(max(sourceAudioBitRateKbps / max(100.0, uncompressedKbps), 0.25), 0.95)
                let adjustedMeasured = (normalizedSourceCodec == "flac" && encoder == .alac)
                    ? measuredRatio * 1.09
                    : ((normalizedSourceCodec == "alac" && encoder == .flac) ? measuredRatio * 0.92 : measuredRatio)
                let blendedRatio = min(max(baseRatio * 0.45 + adjustedMeasured * 0.55, 0.25), 0.95)
                return uncompressedKbps * blendedRatio
            }

            return uncompressedKbps * baseRatio
        }

        if let explicitBitRateKbps, explicitBitRateKbps > 0 {
            var kbps = Double(explicitBitRateKbps)
            // MPEG-2/2.5 Layer III caps maximum bitrate at low sample rates (<=24kHz: 160k, <=12kHz: 64k)
            if encoder == .mp3 {
                if effectiveSampleRate <= 12_000 {
                    kbps = min(kbps, 64.0)
                } else if effectiveSampleRate <= 24_000 {
                    kbps = min(kbps, 160.0)
                }
            } else if encoder == .ac3 {
                kbps = Double(
                    FFmpegAudioEncodingSupport.clampedAudioBitRateKbps(
                        explicitBitRateKbps,
                        forAudioCodec: "ac3",
                        channelCount: Int(channels),
                        sampleRate: Int(effectiveSampleRate)
                    )
                )
            } else if encoder == .opus {
                let clamped = FFmpegAudioEncodingSupport.clampedAudioBitRateKbps(
                    explicitBitRateKbps,
                    forAudioCodec: "libopus",
                    channelCount: Int(channels),
                    sampleRate: Int(effectiveSampleRate)
                )
                // libopus VBR mode slightly exceeds low explicit targets (~1.03x)
                kbps = Double(clamped) * 1.03
            } else if encoder == .vorbis {
                kbps = Double(
                    FFmpegAudioEncodingSupport.clampedAudioBitRateKbps(
                        explicitBitRateKbps,
                        forAudioCodec: "libvorbis",
                        channelCount: Int(channels),
                        sampleRate: Int(effectiveSampleRate)
                    )
                )
            }
            return kbps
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
            defaultKbps = channels <= 1 ? 135 : 224
        case .ac3:
            defaultKbps = channels >= 3 ? 640 : 384
        case .pcm, .flac, .alac:
            defaultKbps = 256
        }

        // Lower sample rates reduce high-frequency spectral content for VBR encoders (AAC/MP3/Vorbis)
        let sampleRateVBRFactor: Double
        if encoder == .aac || encoder == .mp3 || encoder == .vorbis {
            if effectiveSampleRate < 44_100 {
                sampleRateVBRFactor = min(max(pow(effectiveSampleRate / 44_100.0, 0.38), 0.50), 1.0)
            } else {
                sampleRateVBRFactor = 1.0
            }
        } else {
            sampleRateVBRFactor = 1.0
        }
        let adjustedDefaultKbps = defaultKbps * sampleRateVBRFactor

        // Cap low-bitrate lossy sources just like FFmpegAudioEncodingSupport.defaultQualityArguments
        if let sourceAudioBitRateKbps,
           sourceAudioBitRateKbps.isFinite,
           sourceAudioBitRateKbps > 0,
           !sourceIsLossless {
            let lowThreshold = channels <= 1 ? 96.0 : (channels >= 3 ? 256.0 : 128.0)
            if sourceAudioBitRateKbps <= lowThreshold {
                let floorKbps = channels <= 1 ? 64.0 : (channels >= 3 ? 192.0 : 96.0)
                return min(adjustedDefaultKbps, max(floorKbps, sourceAudioBitRateKbps * 1.25))
            }
        }

        return adjustedDefaultKbps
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

        let ext = parameters.outputFileExtension.lowercased()
        let needsEvenDims = ["heic", "heif", "avif"].contains(ext)

        let outDims: (width: Int, height: Int)
        if let maxW = parameters.targetMaxWidth, let maxH = parameters.targetMaxHeight, maxW > 0, maxH > 0 {
            if needsEvenDims {
                outDims = FFmpegVideoEncodingSupport.computeEvenPortraitAwareDimensions(
                    sourceWidth: srcW,
                    sourceHeight: srcH,
                    maxDimensions: (maxW, maxH)
                )
            } else {
                let geom = ImageConversionCoreSupport.resolveResizeGeometry(
                    rawWidth: srcW,
                    rawHeight: srcH,
                    orientation: 1,
                    maxDimensions: (maxW, maxH)
                )
                outDims = (geom.orientedTargetWidth, geom.orientedTargetHeight)
            }
        } else if needsEvenDims {
            outDims = (max(2, (srcW / 2) * 2), max(2, (srcH / 2) * 2))
        } else {
            outDims = (srcW, srcH)
        }

        let srcPixels = Double(max(1, srcW * srcH))
        let outPixels = Double(max(1, outDims.width * outDims.height))
        let pixelRatio = outPixels / srcPixels

        let sourceHasAlpha = source.imageHasAlpha == true
        let sourceIsHighBitDepth = (source.imageBitsPerComponent ?? 8) > 8
        let sourceFrameCount = max(1, source.imageFrameCount ?? 1)

        let shouldPreserveAnimation = parameters.preserveAnimation
            && imageFormatSupportsAnimation(ext)
            && sourceFrameCount > 1

        // Same-format lossless re-encode (PNG->PNG, TIFF->TIFF): anchor tightly to scaled source size
        // so Balanced PNG stays near the source while Fastest/Smallest scale cleanly with compression level.
        if let sourceBytes = source.sizeBytes, sourceBytes > 0,
           isEquivalentImageFormat(source.fileExtension, ext),
           !imageFormatSupportsCompressionQuality(ext),
           !["bmp", "tga"].contains(ext),
           sourceFrameCount == 1 {
            let scaledSource = Double(sourceBytes) * pow(pixelRatio, 0.95)
            if ext == "png" {
                let levelScale = pngCompressionMultiplier(forLevel: parameters.pngCompressionLevel)
                return max(1_024, Int64((scaledSource * levelScale).rounded()))
            }
            if ext == "tif" || ext == "tiff" {
                return max(1_024, Int64(scaledSource.rounded()))
            }
        }

        let targetBaseBPP = imageFormatBaseBPP(
            extension: ext,
            qualityPercent: parameters.qualityPercent,
            pngCompressionLevel: parameters.pngCompressionLevel,
            hasAlpha: sourceHasAlpha,
            isHighBitDepth: sourceIsHighBitDepth
        )

        let targetFrameMultiplier: Double = shouldPreserveAnimation
            ? animationFrameMultiplier(forExtension: ext, frameCount: sourceFrameCount)
            : 1.0

        // Uncompressed formats (BMP/TGA) depend strictly on pixel count & channel depth, not image entropy
        let entropySensitivity = imageEntropySensitivity(forExtension: ext)
        let complexityFactor: Double
        if entropySensitivity > 0, let sourceBytes = source.sizeBytes, sourceBytes > 0 {
            let sourceExt = source.fileExtension
            let sourceExpectedBPP = imageFormatBaselineSourceBPP(
                extension: sourceExt,
                hasAlpha: sourceHasAlpha,
                isHighBitDepth: sourceIsHighBitDepth
            )
            let sourceFrameMultiplier = sourceFrameCount > 1
                ? animationFrameMultiplier(forExtension: sourceExt, frameCount: sourceFrameCount)
                : 1.0
            let actualSourceBPP = Double(sourceBytes) / max(1.0, srcPixels * sourceFrameMultiplier)
            let rawComplexity = actualSourceBPP / max(0.05, sourceExpectedBPP)
            complexityFactor = min(max(rawComplexity, 0.25), 2.80)
        } else {
            complexityFactor = 1.0
        }

        let headerBytes = imageFormatHeaderBytes(forExtension: ext)
        var estimated = outPixels * targetBaseBPP * pow(complexityFactor, entropySensitivity) * targetFrameMultiplier + headerBytes

        // Cap same-format lossy re-encodes at lower quality so they don't overshoot scaled source size
        if let sourceBytes = source.sizeBytes, sourceBytes > 0,
           imageFormatSupportsCompressionQuality(ext),
           parameters.qualityPercent < 95,
           isEquivalentImageFormat(source.fileExtension, ext),
           !shouldPreserveAnimation {
            let sourceScaled = Double(sourceBytes) * pixelRatio
            estimated = min(estimated, sourceScaled * 1.08)
        }

        return max(1_024, Int64(estimated.rounded()))
    }

    private static func imageFormatSupportsCompressionQuality(_ ext: String) -> Bool {
        switch ext.lowercased() {
        case "jpg", "jpeg", "heic", "heif", "webp", "avif", "jxl", "jp2", "j2k", "pdf":
            return true
        default:
            return false
        }
    }

    private static func imageFormatSupportsAnimation(_ ext: String) -> Bool {
        switch ext.lowercased() {
        case "gif", "webp", "apng":
            return true
        default:
            return false
        }
    }

    private static func imageFormatSupportsAlpha(_ ext: String) -> Bool {
        switch ext.lowercased() {
        case "jpg", "jpeg", "bmp", "pdf":
            return false
        default:
            return true
        }
    }

    private static func animationFrameMultiplier(forExtension ext: String, frameCount: Int) -> Double {
        guard frameCount > 1 else { return 1.0 }
        let perAdditionalFrame: Double
        switch ext.lowercased() {
        case "gif":
            // Palette + diff_mode=rectangle inter-frame transparency
            perAdditionalFrame = 0.34
        case "webp":
            // libwebp_anim inter-frame prediction
            perAdditionalFrame = 0.40
        case "apng":
            // Lossless frame deltas
            perAdditionalFrame = 0.60
        default:
            perAdditionalFrame = 0.45
        }
        return 1.0 + Double(frameCount - 1) * perAdditionalFrame
    }

    private static func imageEntropySensitivity(forExtension ext: String) -> Double {
        switch ext.lowercased() {
        case "bmp", "tga":
            return 0.0
        case "png", "apng", "tif", "tiff":
            return 0.78
        case "gif":
            return 0.65
        default:
            return 0.85
        }
    }

    private static func imageFormatHeaderBytes(forExtension ext: String) -> Double {
        switch ext.lowercased() {
        case "bmp": return 54.0
        case "ico": return 1_024.0
        case "pdf": return 4_096.0
        default: return 512.0
        }
    }

    private static func pngCompressionMultiplier(forLevel level: Int) -> Double {
        let clamped = max(0, min(9, level))
        // Calibrated against FFmpeg/ImageIO PNG filter+deflate levels: 1(-pred none)~=1.26x, 6(-pred sub)=1.00x, 9(-pred mixed)~=0.92x
        let table: [Double] = [1.32, 1.26, 1.18, 1.12, 1.07, 1.03, 1.00, 0.97, 0.94, 0.92]
        return table[clamped]
    }

    private static func imageFormatBaseBPP(
        extension ext: String,
        qualityPercent: Int,
        pngCompressionLevel: Int,
        hasAlpha: Bool,
        isHighBitDepth: Bool
    ) -> Double {
        let quality = Double(max(1, min(100, qualityPercent)))
        let normalizedQ = quality / 100.0
        // Smooth empirical JPEG curve (with 4:4:4 chroma bump at >=90% matching FFmpeg/ImageIO):
        // 60%->0.10, 75%->0.16, 90%->0.30, 100%->0.58
        let chromaBump = quality >= 90 ? (1.0 + (quality - 90.0) * 0.008) : 1.0
        let jpegBPP = (0.04 + 0.50 * pow(normalizedQ, 3.5)) * chromaBump

        let keepsAlpha = hasAlpha && imageFormatSupportsAlpha(ext)
        let lossyAlphaFactor = keepsAlpha ? 1.15 : 1.0
        let losslessAlphaFactor = keepsAlpha ? 1.28 : 1.0

        switch ext.lowercased() {
        case "jpg", "jpeg":
            return jpegBPP
        case "heic", "heif":
            let bitDepthFactor = (isHighBitDepth || quality >= 90) ? 1.12 : 1.0
            return jpegBPP * 0.54 * lossyAlphaFactor * bitDepthFactor
        case "webp":
            // Engine caps Best(100%) to lossy -quality 96; empirically steeper curve than JPEG (60/75% very small, 96% approaches JPEG)
            let effectiveQ = quality >= 100 ? 0.96 : normalizedQ
            let webpBPP = (0.025 + 0.45 * pow(effectiveQ, 4.3)) * lossyAlphaFactor
            return webpBPP
        case "avif":
            let bitDepthFactor = (isHighBitDepth || quality >= 90) ? 1.10 : 1.0
            return jpegBPP * 0.44 * lossyAlphaFactor * bitDepthFactor
        case "jxl":
            let bitDepthFactor = isHighBitDepth ? 1.14 : 1.0
            return jpegBPP * 0.48 * lossyAlphaFactor * bitDepthFactor
        case "jp2", "j2k":
            let bitDepthFactor = isHighBitDepth ? 1.18 : 1.0
            return jpegBPP * 0.78 * lossyAlphaFactor * bitDepthFactor
        case "png":
            let bitDepthFactor = isHighBitDepth ? 1.82 : 1.0
            return 1.45 * pngCompressionMultiplier(forLevel: pngCompressionLevel) * losslessAlphaFactor * bitDepthFactor
        case "apng":
            let bitDepthFactor = isHighBitDepth ? 1.82 : 1.0
            return 1.45 * losslessAlphaFactor * bitDepthFactor
        case "gif":
            return 0.35
        case "tif", "tiff":
            let bitDepthFactor = isHighBitDepth ? 1.85 : 1.0
            return 2.85 * losslessAlphaFactor * bitDepthFactor
        case "bmp":
            // Opaque 24-bit RGB BMP (flattened to white if source had alpha)
            return 3.00
        case "tga":
            return keepsAlpha ? 4.00 : 3.00
        case "ico":
            return 1.20 * losslessAlphaFactor
        case "pdf":
            return jpegBPP * 1.10
        default:
            return jpegBPP
        }
    }

    private static func imageFormatBaselineSourceBPP(
        extension ext: String,
        hasAlpha: Bool,
        isHighBitDepth: Bool
    ) -> Double {
        let keepsAlpha = hasAlpha && imageFormatSupportsAlpha(ext)
        let lossyAlphaFactor = keepsAlpha ? 1.15 : 1.0
        let losslessAlphaFactor = keepsAlpha ? 1.28 : 1.0

        switch ext.lowercased() {
        case "jpg", "jpeg":
            return 0.25
        case "heic", "heif":
            return 0.14 * lossyAlphaFactor
        case "webp":
            return 0.17 * lossyAlphaFactor
        case "avif":
            return 0.11 * lossyAlphaFactor
        case "jxl":
            return 0.13 * lossyAlphaFactor
        case "jp2", "j2k":
            return 0.22 * lossyAlphaFactor
        case "png", "apng":
            return 1.45 * losslessAlphaFactor * (isHighBitDepth ? 1.82 : 1.0)
        case "gif":
            return 0.35
        case "tif", "tiff":
            return 2.40 * losslessAlphaFactor * (isHighBitDepth ? 1.85 : 1.0)
        case "bmp":
            return 3.00
        case "tga":
            return keepsAlpha ? 4.00 : 3.00
        case "dng", "cr2", "cr3", "nef", "arw", "raf", "orf", "rw2", "raw":
            return 1.85
        default:
            return 0.30
        }
    }

    private static func isEquivalentImageFormat(_ lhs: String, _ rhs: String) -> Bool {
        let a = lhs.lowercased()
        let b = rhs.lowercased()
        if a == b { return true }
        if ["jpg", "jpeg"].contains(a) && ["jpg", "jpeg"].contains(b) { return true }
        if ["heic", "heif"].contains(a) && ["heic", "heif"].contains(b) { return true }
        if ["tif", "tiff"].contains(a) && ["tif", "tiff"].contains(b) { return true }
        if ["jp2", "j2k"].contains(a) && ["jp2", "j2k"].contains(b) { return true }
        return false
    }

    // MARK: - Muxer & Overhead Helpers

    private static func canonicalMuxer(forExtension ext: String) -> String {
        switch ext.lowercased() {
        case "mp4", "m4p": return "mp4"
        case "m4v", "m4a", "m4b", "m4r": return "ipod"
        case "mov": return "mov"
        case "mkv", "mka", "mk3d": return "matroska"
        case "webm": return "webm"
        case "ts", "m2ts", "mts", "m2t": return "mpegts"
        case "mpg", "mpeg", "vob": return "mpeg"
        case "flv", "f4v": return "flv"
        case "avi": return "avi"
        case "3gp", "3g2": return "3gp"
        case "ogg", "ogv", "oga": return "ogg"
        case "opus": return "opus"
        case "mp3": return "mp3"
        case "aac", "adts": return "adts"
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
        case "mpeg": return 1.035
        case "avi": return 1.025
        case "flv": return 1.018
        case "ogg": return 1.015
        case "mp4", "mov", "ipod", "3gp": return 1.012
        case "matroska", "webm": return 1.006
        case "caf", "opus": return 1.005
        case "flac", "mp3", "adts": return 1.003
        case "wav", "aiff": return 1.0002
        case "ac3", "eac3": return 1.0015
        default: return 1.010
        }
    }

    private static func inferredSourceVideoCodec(forExtension ext: String) -> String? {
        switch ext.lowercased() {
        case "webm": return "vp9"
        case "ogv": return "vp8"
        case "mpg", "mpeg", "vob": return "mpeg2video"
        case "avi", "3gp", "3g2": return "mpeg4"
        case "mp4", "mov", "m4v", "mkv", "flv", "ts", "m2ts", "mts": return "h264"
        default: return nil
        }
    }

    private static func isVideoContainerExtension(_ ext: String) -> Bool {
        switch ext.lowercased() {
        case "mp4", "mov", "m4v", "mkv", "webm", "avi", "flv", "3gp", "3g2", "ts", "m2ts", "mts", "mpg", "mpeg", "ogv", "wmv", "asf", "vob", "mxf":
            return true
        default:
            return false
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

        let srcW = source.pixelWidth ?? 1920
        let srcH = source.pixelHeight ?? 1080
        let srcPixels = Double(max(1, srcW * srcH))
        let pixelScale: Double
        if let maxW = parameters.targetMaxWidth, let maxH = parameters.targetMaxHeight, maxW > 0, maxH > 0 {
            let outDims = FFmpegVideoEncodingSupport.computeEvenPortraitAwareDimensions(
                sourceWidth: srcW,
                sourceHeight: srcH,
                maxDimensions: (maxW, maxH)
            )
            pixelScale = min(1.0, Double(max(1, outDims.width * outDims.height)) / srcPixels)
        } else {
            pixelScale = 1.0
        }

        let srcFPS = source.nominalFrameRate ?? 30.0
        let fpsScale: Double
        if let explicitFPS = parameters.targetFrameRate, explicitFPS > 0 {
            let targetFPS = isGIF ? Double(min(explicitFPS, 50)) : Double(explicitFPS)
            fpsScale = targetFPS <= srcFPS
                ? pow(targetFPS / max(1.0, srcFPS), 0.72)
                : min(1.35, pow(targetFPS / max(1.0, srcFPS), 0.25))
        } else {
            fpsScale = 1.0
        }

        if isGIF {
            let speed = max(0.25, parameters.gifPlaybackSpeed)
            let scaled = Double(sourceBytes) * 0.85 * pow(pixelScale, 0.85) * fpsScale / speed
            return max(1_024, Int64(scaled.rounded()))
        }

        let inferredCodec = source.videoCodec ?? inferredSourceVideoCodec(forExtension: source.fileExtension)
        let hasExplicitVideoTransform = (parameters.targetMaxWidth != nil && parameters.targetMaxHeight != nil)
            || parameters.targetFrameRate != nil
        let allowsAutoQualityStreamCopy = parameters.qualityPreset == .best || parameters.qualityPreset == .high
        if parameters.videoEncoder == .auto,
           !hasExplicitVideoTransform,
           parameters.explicitVideoBitRateKbps == nil,
           allowsAutoQualityStreamCopy,
           FFmpegVideoEncodingSupport.canStreamCopyVideo(sourceCodec: inferredCodec, toMuxer: muxer) {
            let sourceMuxer = canonicalMuxer(forExtension: source.fileExtension)
            let overheadRatio = containerOverheadMultiplier(forMuxer: muxer)
                / containerOverheadMultiplier(forMuxer: sourceMuxer)
            return max(1_024, Int64((Double(sourceBytes) * overheadRatio).rounded()))
        }

        let resolvedEncoder = resolveEffectiveVideoEncoder(
            requested: parameters.videoEncoder,
            muxer: muxer,
            source: source,
            sourceWidth: srcW,
            sourceHeight: srcH
        )

        // If explicit bitrate is set, estimate duration from typical source bitrate (8 Mbps * source efficiency)
        if let explicitKbps = parameters.explicitVideoBitRateKbps,
           explicitKbps > 0,
           encoderSupportsExplicitVideoBitRate(resolvedEncoder) {
            let assumedSourceKbps = max(
                500.0,
                8_000.0 * sourceVideoCodecEfficiencyFactor(inferredCodec, proResProfile: source.videoProResProfile)
            )
            let estimatedDuration = max(1.0, (Double(sourceBytes) * 8.0) / (assumedSourceKbps * 1000.0))
            let audioKbps = estimateVideoAudioTrackKbps(source: source, muxer: muxer, parameters: parameters)
            let overhead = containerOverheadMultiplier(forMuxer: muxer)
            let totalBytes = ((Double(explicitKbps) + audioKbps) * 1000.0 / 8.0) * estimatedDuration * overhead
            return max(1_024, Int64(totalBytes.rounded()))
        }

        let sourceEfficiency = sourceVideoCodecEfficiencyFactor(inferredCodec, proResProfile: source.videoProResProfile)
        let targetEfficiency = videoEncoderBitRateFactor(resolvedEncoder)
        let relativeCodecRatio = targetEfficiency / max(0.2, sourceEfficiency)

        let qualityFactor: Double
        if resolvedEncoder == .proResGPU || resolvedEncoder == .proResCPU {
            switch parameters.qualityPreset {
            case .best: qualityFactor = source.videoHasAlpha == true ? 1.50 : 1.00
            case .high, .balanced: qualityFactor = source.videoHasAlpha == true ? 1.50 : 0.67
            case .compact: qualityFactor = source.videoHasAlpha == true ? 1.50 : 0.46
            }
        } else {
            switch parameters.qualityPreset {
            case .best: qualityFactor = 1.08
            case .high: qualityFactor = 0.88
            case .balanced: qualityFactor = 0.64
            case .compact: qualityFactor = 0.40
            }
        }

        let sourceMuxer = canonicalMuxer(forExtension: source.fileExtension)
        let overheadRatio = containerOverheadMultiplier(forMuxer: muxer)
            / containerOverheadMultiplier(forMuxer: sourceMuxer)
        let estimated = Double(sourceBytes)
            * qualityFactor
            * relativeCodecRatio
            * pow(pixelScale, 0.85)
            * fpsScale
            * overheadRatio
        return max(1_024, Int64(estimated.rounded()))
    }

    private static func fallbackAudioEstimateFromSourceSize(
        source: SourceItem,
        resolvedEncoder: AudioEncoderKind,
        muxer: String,
        parameters: AudioParameters
    ) -> Int64? {
        guard let sourceBytes = source.sizeBytes, sourceBytes > 0 else { return nil }
        let targetKbps = estimateAudioBitRateKbps(
            encoder: resolvedEncoder,
            explicitBitRateKbps: parameters.explicitBitRateKbps,
            sampleRateHz: parameters.sampleRateHz ?? source.audioSampleRateHz,
            channelCount: parameters.channelCount ?? source.audioChannelCount,
            sourceAudioCodec: source.audioCodec,
            sourceAudioBitRateKbps: nil,
            sourceBitsPerChannel: source.audioBitsPerChannel,
            sourceIsFloatPCM: source.audioIsFloatPCM
        )
        let sourceExt = source.fileExtension
        let assumedSourceKbps: Double
        if isVideoContainerExtension(sourceExt) {
            // Extracting audio from a video container whose duration couldn't be probed:
            // assume typical ~6 Mbps total stream so audio is a realistic fraction of the container size.
            assumedSourceKbps = 6_000.0
        } else if ["wav", "aiff", "aif", "caf"].contains(sourceExt) {
            assumedSourceKbps = 1_411.2
        } else if ["flac", "alac"].contains(sourceExt) {
            assumedSourceKbps = 850.0
        } else if ["opus", "ogg", "oga"].contains(sourceExt) {
            assumedSourceKbps = 160.0
        } else {
            assumedSourceKbps = 192.0
        }
        let overhead = containerOverheadMultiplier(forMuxer: muxer)
        let ratio = min(max((targetKbps / assumedSourceKbps) * overhead, 0.02), 12.0)
        return max(1_024, Int64((Double(sourceBytes) * ratio).rounded()))
    }

    private static func fallbackImageEstimateFromSourceSize(
        source: SourceItem,
        parameters: ImageParameters
    ) -> Int64? {
        guard let sourceBytes = source.sizeBytes, sourceBytes > 0 else { return nil }
        let ext = parameters.outputFileExtension.lowercased()
        let sourceHasAlpha = source.imageHasAlpha == true
        let sourceIsHighBitDepth = (source.imageBitsPerComponent ?? 8) > 8

        let targetBPP = imageFormatBaseBPP(
            extension: ext,
            qualityPercent: parameters.qualityPercent,
            pngCompressionLevel: parameters.pngCompressionLevel,
            hasAlpha: sourceHasAlpha,
            isHighBitDepth: sourceIsHighBitDepth
        )
        let sourceBPP = imageFormatBaselineSourceBPP(
            extension: source.fileExtension,
            hasAlpha: sourceHasAlpha,
            isHighBitDepth: sourceIsHighBitDepth
        )
        let ratio = min(max(targetBPP / max(0.05, sourceBPP), 0.05), 25.0)
        return max(1_024, Int64((Double(sourceBytes) * ratio).rounded()))
    }
}
