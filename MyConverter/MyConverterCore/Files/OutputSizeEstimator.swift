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

        init(
            sizeBytes: Int64? = nil,
            pixelWidth: Int? = nil,
            pixelHeight: Int? = nil,
            durationSeconds: Double? = nil,
            nominalFrameRate: Double? = nil,
            fileExtension: String = "",
            imageFrameCount: Int? = nil
        ) {
            self.sizeBytes = sizeBytes
            self.pixelWidth = pixelWidth
            self.pixelHeight = pixelHeight
            self.durationSeconds = durationSeconds
            self.nominalFrameRate = nominalFrameRate
            self.fileExtension = fileExtension.lowercased()
            self.imageFrameCount = imageFrameCount
        }
    }

    struct EstimateResult: Equatable, Sendable {
        let estimatedBytes: Int64
        let totalSourceBytes: Int64
        let estimatedItemCount: Int

        var deltaPercent: Int? {
            guard totalSourceBytes > 0 else { return nil }
            let delta = (Double(estimatedBytes) - Double(totalSourceBytes)) / Double(totalSourceBytes)
            return Int((delta * 100.0).rounded())
        }

        var formattedSizeText: String {
            "~\(FileRowMetadataFormatter.formatByteCount(estimatedBytes))"
        }

        var formattedDeltaText: String? {
            guard let deltaPercent else { return nil }
            return deltaPercent > 0 ? "+\(deltaPercent)%" : "\(deltaPercent)%"
        }
    }

    struct VideoParameters: Equatable, Sendable {
        enum CodecEfficiency: Equatable, Sendable {
            case h264OrLegacy
            case hevcOrVP9
            case av1
            case proRes
            case gif
        }

        let outputFileExtension: String
        let codecEfficiency: CodecEfficiency
        let qualityPreset: VideoQualityPreset
        let explicitVideoBitRateKbps: Int?
        let targetMaxWidth: Int?
        let targetMaxHeight: Int?
        let targetFrameRate: Int?
        let gifPlaybackSpeed: Double
        let audioBitRateKbps: Int?
        let audioIsPCM: Bool
        let audioIsLosslessCompressed: Bool
        let audioSampleRateHz: Int?
        let audioChannelCount: Int?
    }

    struct AudioParameters: Equatable, Sendable {
        let outputFileExtension: String
        let isPCM: Bool
        let isLosslessCompressed: Bool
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
            imageFrameCount: metadata.imageFrameCount
        )
        switch config {
        case let .video(parameters):
            return estimateSingleVideo(source: source, parameters: parameters)
        case let .audio(parameters):
            return estimateAudio(sources: [source], parameters: parameters)?.estimatedBytes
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
        guard let duration = source.durationSeconds, duration.isFinite, duration > 0 else {
            return fallbackVideoEstimateFromSourceSize(source: source, parameters: parameters)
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

        if parameters.codecEfficiency == .gif {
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

        let videoKbps: Double
        if let explicitKbps = parameters.explicitVideoBitRateKbps, explicitKbps > 0 {
            videoKbps = Double(explicitKbps)
        } else if parameters.codecEfficiency == .proRes {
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
            let isHEVCLike = parameters.codecEfficiency == .hevcOrVP9 || parameters.codecEfficiency == .av1
            let sourceBitRateBps: Double?
            if let sourceBytes = source.sizeBytes, sourceBytes > 0 {
                let totalSourceBps = (Double(sourceBytes) * 8.0) / duration
                sourceBitRateBps = max(100_000.0, totalSourceBps - 192_000.0)
            } else {
                sourceBitRateBps = nil
            }
            var recommendedKbps = Double(
                FFmpegVideoEncodingSupport.recommendedIOSHardwareBitRateKbps(
                    isHEVC: isHEVCLike,
                    outputWidth: outDims.width,
                    outputHeight: outDims.height,
                    outputFPS: targetFPS,
                    quality: parameters.qualityPreset,
                    preservesHDR: false,
                    sourceWidth: source.pixelWidth,
                    sourceHeight: source.pixelHeight,
                    sourceFPS: source.nominalFrameRate,
                    sourceBitRateBps: sourceBitRateBps,
                    sourceCodecTier: nil
                )
            )
            if parameters.codecEfficiency == .av1 {
                recommendedKbps *= 0.85
            }
            videoKbps = recommendedKbps
        }

        let audioKbps = estimateAudioBitRateKbps(
            outputFileExtension: parameters.outputFileExtension,
            isPCM: parameters.audioIsPCM,
            isLosslessCompressed: parameters.audioIsLosslessCompressed,
            explicitBitRateKbps: parameters.audioBitRateKbps,
            sampleRateHz: parameters.audioSampleRateHz,
            channelCount: parameters.audioChannelCount
        )

        let totalBytes = ((videoKbps + audioKbps) * 1000.0 / 8.0) * duration * 1.02
        return max(1_024, Int64(totalBytes.rounded()))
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
            let bytes: Int64
            if let duration = source.durationSeconds, duration.isFinite, duration > 0 {
                let kbps = estimateAudioBitRateKbps(
                    outputFileExtension: parameters.outputFileExtension,
                    isPCM: parameters.isPCM,
                    isLosslessCompressed: parameters.isLosslessCompressed,
                    explicitBitRateKbps: parameters.explicitBitRateKbps,
                    sampleRateHz: parameters.sampleRateHz,
                    channelCount: parameters.channelCount
                )
                bytes = max(Int64(1_024), Int64(((kbps * 1000.0 / 8.0) * duration * 1.01).rounded()))
            } else if let fallbackBytes = fallbackAudioEstimateFromSourceSize(source: source, parameters: parameters) {
                bytes = fallbackBytes
            } else {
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

    private static func estimateAudioBitRateKbps(
        outputFileExtension: String,
        isPCM: Bool,
        isLosslessCompressed: Bool,
        explicitBitRateKbps: Int?,
        sampleRateHz: Int?,
        channelCount: Int?
    ) -> Double {
        let channels = Double(max(1, channelCount ?? 2))
        let sampleRate = Double(sampleRateHz ?? 44_100)

        if isPCM {
            // 16-bit PCM: sampleRate * channels * 16 bits / 1000
            return (sampleRate * channels * 16.0) / 1000.0
        }

        if isLosslessCompressed {
            // Typical FLAC/ALAC compression ratio ~60% of 16-bit PCM
            return ((sampleRate * channels * 16.0) / 1000.0) * 0.60
        }

        if let explicitBitRateKbps, explicitBitRateKbps > 0 {
            return Double(explicitBitRateKbps)
        }

        let ext = outputFileExtension.lowercased()
        let stereoDefaultKbps: Double
        switch ext {
        case "opus", "ogg", "oga":
            stereoDefaultKbps = 128.0
        case "m4a", "aac", "mp4", "mov":
            stereoDefaultKbps = 192.0
        case "mp3":
            stereoDefaultKbps = 192.0
        default:
            stereoDefaultKbps = 192.0
        }
        return channels == 1 ? stereoDefaultKbps * 0.60 : stereoDefaultKbps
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
        let quality = max(1, min(100, parameters.qualityPercent))

        // Baseline bytes-per-pixel for photographic content
        let jpegBPP: Double
        if quality >= 95 {
            jpegBPP = 0.55
        } else if quality >= 85 {
            jpegBPP = 0.28
        } else if quality >= 70 {
            jpegBPP = 0.16
        } else {
            jpegBPP = 0.10
        }

        let targetBPP: Double
        switch ext {
        case "jpg", "jpeg":
            targetBPP = jpegBPP
        case "heic", "heif":
            targetBPP = jpegBPP * 0.55
        case "webp":
            targetBPP = jpegBPP * 0.65
        case "avif", "jxl":
            targetBPP = jpegBPP * 0.45
        case "png", "apng":
            let levelFactor: Double
            if parameters.pngCompressionLevel <= 2 {
                levelFactor = 1.12
            } else if parameters.pngCompressionLevel >= 8 {
                levelFactor = 0.92
            } else {
                levelFactor = 1.0
            }
            targetBPP = 1.45 * levelFactor
        case "gif":
            targetBPP = 0.35
        case "tif", "tiff", "bmp":
            targetBPP = 3.0
        default:
            targetBPP = jpegBPP
        }

        let frameMultiplier: Double
        if parameters.preserveAnimation, let frameCount = source.imageFrameCount, frameCount > 1 {
            // Inter-frame compression saves ~40% per subsequent frame on average
            frameMultiplier = 1.0 + Double(frameCount - 1) * 0.60
        } else {
            frameMultiplier = 1.0
        }

        let modelBytes = outPixels * targetBPP * frameMultiplier

        // Blend with source byte density when source size is known to reflect actual image complexity
        let estimated: Double
        if let sourceBytes = source.sizeBytes, sourceBytes > 0 {
            let sourceScaled = Double(sourceBytes) * pixelRatio
            let sourceExt = source.fileExtension
            let isSameFormat = sourceExt == ext ||
                (["jpg", "jpeg"].contains(sourceExt) && ["jpg", "jpeg"].contains(ext)) ||
                (["heic", "heif"].contains(sourceExt) && ["heic", "heif"].contains(ext))
            if isSameFormat && quality < 95 {
                // Re-encoding same lossy format at lower quality shouldn't exceed scaled source
                estimated = min(sourceScaled * 1.05, (modelBytes * 0.65) + (sourceScaled * 0.35))
            } else {
                // Use 70% format model + 30% source complexity hint (clamped against extreme ratios)
                let complexityClamped = min(max(sourceScaled, modelBytes * 0.35), modelBytes * 2.2)
                estimated = (modelBytes * 0.70) + (complexityClamped * 0.30)
            }
        } else {
            estimated = modelBytes
        }

        return max(1_024, Int64(estimated.rounded()))
    }

    // MARK: - Size-Only Fallbacks (MKV/WebM/OGG/Exotic Sources)

    private static func fallbackVideoEstimateFromSourceSize(
        source: SourceItem,
        parameters: VideoParameters
    ) -> Int64? {
        guard let sourceBytes = source.sizeBytes, sourceBytes > 0 else { return nil }
        let qualityFactor: Double
        switch parameters.qualityPreset {
        case .best: qualityFactor = 1.05
        case .high: qualityFactor = 0.85
        case .balanced: qualityFactor = 0.65
        case .compact: qualityFactor = 0.42
        }
        let codecFactor: Double
        switch parameters.codecEfficiency {
        case .h264OrLegacy: codecFactor = 1.0
        case .hevcOrVP9: codecFactor = 0.78
        case .av1: codecFactor = 0.68
        case .proRes: codecFactor = 3.2
        case .gif: codecFactor = 0.85 / max(0.25, parameters.gifPlaybackSpeed)
        }
        return max(1_024, Int64((Double(sourceBytes) * qualityFactor * codecFactor).rounded()))
    }

    private static func fallbackAudioEstimateFromSourceSize(
        source: SourceItem,
        parameters: AudioParameters
    ) -> Int64? {
        guard let sourceBytes = source.sizeBytes, sourceBytes > 0 else { return nil }
        let targetKbps = estimateAudioBitRateKbps(
            outputFileExtension: parameters.outputFileExtension,
            isPCM: parameters.isPCM,
            isLosslessCompressed: parameters.isLosslessCompressed,
            explicitBitRateKbps: parameters.explicitBitRateKbps,
            sampleRateHz: parameters.sampleRateHz,
            channelCount: parameters.channelCount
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
        case "avif", "jxl": formatFactor = 0.50
        case "heic", "heif": formatFactor = 0.60
        case "webp": formatFactor = 0.70
        case "png", "apng": formatFactor = 1.60
        case "tif", "tiff", "bmp": formatFactor = 2.50
        default: formatFactor = 0.90
        }
        return max(1_024, Int64((Double(sourceBytes) * qualityFactor * formatFactor).rounded()))
    }
}
