import Foundation

nonisolated extension OutputSizeEstimator {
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
            totalEstimated = saturatingAdd(totalEstimated, bytes)
            if let sourceBytes = source.sizeBytes, sourceBytes > 0 {
                totalSource = saturatingAdd(totalSource, sourceBytes)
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

    static func estimateSingleVideo(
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

        let srcW = max(1, source.pixelWidth ?? 1920)
        let srcH = max(1, source.pixelHeight ?? 1080)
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
            return safeEstimatedBytes(Double(sourceBytes) * overheadRatio)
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
        return safeEstimatedBytes(totalBytes)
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
    ) -> Int64? {
        let speed = (playbackSpeed.isFinite && playbackSpeed > 0) ? playbackSpeed : 1.0
        let effectiveDuration = duration / speed
        let frameCount = max(1.0, effectiveDuration * gifFPS)
        let pixels = max(1.0, Double(max(1, outputWidth)) * Double(max(1, outputHeight)))

        // Infer scene visual complexity relative to a standard 1080p30 H.264 stream (~7.5 Mbps)
        let complexityFactor: Double
        if let sourceVideoKbps, sourceVideoKbps.isFinite, sourceVideoKbps > 0 {
            let srcPixels = max(1.0, Double(max(1, sourceWidth)) * Double(max(1, sourceHeight)))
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
        return safeEstimatedBytes(frameCount * bytesPerFrame + 1_024.0)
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

    private static func fallbackVideoEstimateFromSourceSize(
        source: SourceItem,
        parameters: VideoParameters,
        muxer: String,
        isGIF: Bool
    ) -> Int64? {
        guard let sourceBytes = source.sizeBytes, sourceBytes > 0 else { return nil }

        let srcW = max(1, source.pixelWidth ?? 1920)
        let srcH = max(1, source.pixelHeight ?? 1080)
        let srcPixels = max(1.0, Double(srcW) * Double(srcH))
        let pixelScale: Double
        if let maxW = parameters.targetMaxWidth, let maxH = parameters.targetMaxHeight, maxW > 0, maxH > 0 {
            let outDims = FFmpegVideoEncodingSupport.computeEvenPortraitAwareDimensions(
                sourceWidth: srcW,
                sourceHeight: srcH,
                maxDimensions: (maxW, maxH)
            )
            let outPixels = max(1.0, Double(max(1, outDims.width)) * Double(max(1, outDims.height)))
            pixelScale = min(1.0, outPixels / srcPixels)
        } else {
            pixelScale = 1.0
        }

        let srcFPS = (source.nominalFrameRate.flatMap { ($0.isFinite && $0 > 0) ? $0 : nil }) ?? 30.0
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
            let speed = (parameters.gifPlaybackSpeed.isFinite && parameters.gifPlaybackSpeed > 0)
                ? max(0.25, parameters.gifPlaybackSpeed)
                : 1.0
            let scaled = Double(sourceBytes) * 0.85 * pow(pixelScale, 0.85) * fpsScale / speed
            return safeEstimatedBytes(scaled)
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
            return safeEstimatedBytes(Double(sourceBytes) * overheadRatio)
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
            return safeEstimatedBytes(totalBytes)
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
        return safeEstimatedBytes(estimated)
    }
}
