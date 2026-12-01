import Foundation

enum VideoQualityPreset: String, CaseIterable, Identifiable, Sendable {
    case best = "Best"
    case high = "High"
    case balanced = "Balanced"
    case compact = "Small File"

    nonisolated var id: String { rawValue }
}

struct FFmpegSourceStreamMetadata: Equatable, Sendable {
    let videoCodec: String?
    let audioCodec: String?
    let audioCodecs: [String]
    let audioSampleFormat: String?
    let audioChannelCount: Int?
    let audioBitRateKbps: Double?
    let pixelFormat: String?
    let colorRange: String?
    let colorSpace: String?
    let colorPrimaries: String?
    let colorTransfer: String?
    let width: Int?
    let height: Int?
    let frameRate: Double?
    let videoBitRateKbps: Double?
    let rotationDegrees: Int?

    nonisolated init(
        videoCodec: String? = nil,
        audioCodec: String? = nil,
        audioCodecs: [String]? = nil,
        audioSampleFormat: String? = nil,
        audioChannelCount: Int? = nil,
        audioBitRateKbps: Double? = nil,
        pixelFormat: String? = nil,
        colorRange: String? = nil,
        colorSpace: String? = nil,
        colorPrimaries: String? = nil,
        colorTransfer: String? = nil,
        width: Int? = nil,
        height: Int? = nil,
        frameRate: Double? = nil,
        videoBitRateKbps: Double? = nil,
        rotationDegrees: Int? = nil
    ) {
        self.videoCodec = videoCodec
        self.audioCodec = audioCodec ?? audioCodecs?.first
        self.audioCodecs = audioCodecs ?? (audioCodec.map { [$0] } ?? [])
        self.audioSampleFormat = audioSampleFormat
        self.audioChannelCount = audioChannelCount
        self.audioBitRateKbps = audioBitRateKbps
        self.pixelFormat = pixelFormat
        self.colorRange = colorRange
        self.colorSpace = colorSpace
        self.colorPrimaries = colorPrimaries
        self.colorTransfer = colorTransfer
        self.width = width
        self.height = height
        self.frameRate = frameRate
        self.videoBitRateKbps = videoBitRateKbps
        self.rotationDegrees = rotationDegrees
    }

    nonisolated var isQuarterTurnRotated: Bool {
        guard let rotationDegrees else { return false }
        let normalized = ((rotationDegrees % 360) + 360) % 360
        return normalized == 90 || normalized == 270
    }

    nonisolated var orientedDimensions: (width: Int, height: Int)? {
        guard let width, let height, width > 0, height > 0 else { return nil }
        return isQuarterTurnRotated ? (height, width) : (width, height)
    }

    nonisolated var isHDR: Bool {
        guard let trc = colorTransfer?.lowercased() else { return false }
        return trc == "smpte2084" || trc == "arib-std-b67" || trc == "smpte428"
    }

    nonisolated var isTenBit: Bool {
        guard let pix = pixelFormat?.lowercased() else { return false }
        return pix.contains("10le") || pix.contains("10be") || pix.contains("p010")
            || pix.contains("12le") || pix.contains("12be") || pix.contains("p012")
            || pix.contains("16le") || pix.contains("16be")
    }

    nonisolated var hasAlpha: Bool {
        guard let pix = pixelFormat?.lowercased() else { return false }
        return pix.contains("yuva") || pix.contains("rgba") || pix.contains("bgra")
            || pix.contains("argb") || pix.contains("abgr") || pix.contains("gbrap")
            || pix.contains("ayuv") || pix.hasPrefix("ya8") || pix.hasPrefix("ya16")
    }

    nonisolated var hasEvenDimensions: Bool {
        guard let width, let height, width > 0, height > 0 else { return false }
        return width.isMultiple(of: 2) && height.isMultiple(of: 2)
    }
}

enum FFmpegVideoEncodingSupport {
    nonisolated static let hdrCapableEncoders: Set<String> = [
        "hevc_videotoolbox",
        "libx265",
        "libsvtav1",
        "libaom-av1",
        "librav1e",
        "libvpx-vp9",
        "vp9",
        "prores",
        "prores_aw",
        "prores_ks",
        "prores_videotoolbox"
    ]

    nonisolated static func parseSourceStreamMetadata(
        from probeOutput: String
    ) -> FFmpegSourceStreamMetadata {
        var videoCodec: String?
        var audioCodec: String?
        var audioCodecs: [String] = []
        var audioSampleFormat: String?
        var audioChannelCount: Int?
        var audioBitRateKbps: Double?
        var pixelFormat: String?
        var colorRange: String?
        var colorSpace: String?
        var colorPrimaries: String?
        var colorTransfer: String?
        var width: Int?
        var height: Int?
        var frameRate: Double?
        var videoBitRateKbps: Double?
        var containerBitRateKbps: Double?
        var rotationDegrees: Int?
        var inPrimaryVideoStream = false

        let lines = probeOutput.split(whereSeparator: \.isNewline)
        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if containerBitRateKbps == nil, line.hasPrefix("Duration:"),
               let bitrateRange = line.range(of: "bitrate:") {
                let detail = String(line[bitrateRange.upperBound...]).trimmingCharacters(in: .whitespaces)
                if let kbps = parseBitRateKbpsToken(in: detail) {
                    containerBitRateKbps = kbps
                }
            }
            if !line.contains("Stream #") {
                if inPrimaryVideoStream && rotationDegrees == nil,
                   let parsedRotation = parseRotationDegrees(in: line) {
                    rotationDegrees = parsedRotation
                }
                continue
            }
            if line.localizedCaseInsensitiveContains("(attached pic)") {
                inPrimaryVideoStream = false
                continue
            }

            if videoCodec == nil, let videoRange = line.range(of: "Video: ") {
                inPrimaryVideoStream = true
                let detail = String(line[videoRange.upperBound...])
                let segments = splitTopLevelCommaSegments(detail)
                if let firstSegment = segments.first {
                    videoCodec = firstTokenLowercased(firstSegment)
                }
                if segments.count >= 2 {
                    let pixSegment = segments[1].trimmingCharacters(in: .whitespaces)
                    pixelFormat = firstTokenBeforeParenLowercased(pixSegment)
                    if let openParen = pixSegment.firstIndex(of: "("),
                       let closeParen = pixSegment[openParen...].firstIndex(of: ")") {
                        let colorSpec = pixSegment[pixSegment.index(after: openParen)..<closeParen]
                        let colorParts = colorSpec
                            .split(separator: ",")
                            .map { $0.trimmingCharacters(in: .whitespaces) }
                        for part in colorParts {
                            let lowerPart = part.lowercased()
                            if lowerPart == "tv" || lowerPart == "pc" {
                                colorRange = lowerPart
                            } else if part.contains("/") {
                                let slashTokens = part.split(separator: "/").map {
                                    $0.trimmingCharacters(in: .whitespaces).lowercased()
                                }
                                if slashTokens.count >= 1, slashTokens[0] != "unknown" {
                                    colorSpace = slashTokens[0]
                                }
                                if slashTokens.count >= 2, slashTokens[1] != "unknown" {
                                    colorPrimaries = slashTokens[1]
                                }
                                if slashTokens.count >= 3, slashTokens[2] != "unknown" {
                                    colorTransfer = slashTokens[2]
                                }
                            } else if ["bt709", "bt2020nc", "bt2020c", "smpte170m", "bt470bg"].contains(lowerPart) {
                                colorSpace = lowerPart
                                if lowerPart == "bt709" {
                                    colorPrimaries = "bt709"
                                    colorTransfer = "bt709"
                                }
                            }
                        }
                    }
                }
                for segment in segments.dropFirst(2) {
                    if width == nil, let dims = parseDimensionsToken(in: segment) {
                        width = dims.width
                        height = dims.height
                    }
                    if frameRate == nil, let fps = parseFrameRateToken(in: segment) {
                        frameRate = fps
                    }
                    if videoBitRateKbps == nil, let kbps = parseBitRateKbpsToken(in: segment) {
                        videoBitRateKbps = kbps
                    }
                }
            } else if let audioRange = line.range(of: "Audio: ") {
                inPrimaryVideoStream = false
                let detail = String(line[audioRange.upperBound...])
                let segments = splitTopLevelCommaSegments(detail)
                let parsedTrackCodec = segments.first.flatMap(firstTokenLowercased)
                if let parsedTrackCodec {
                    audioCodecs.append(parsedTrackCodec)
                }
                if audioCodec == nil {
                    audioCodec = parsedTrackCodec
                    if segments.count >= 3 {
                        audioChannelCount = parseAudioChannelCount(from: segments[2])
                    }
                    if segments.count >= 4 {
                        let sampleSegment = segments[3].trimmingCharacters(in: .whitespaces).lowercased()
                        if sampleSegment.contains("24 bit") {
                            audioSampleFormat = "s24"
                        } else if let parsedSample = firstTokenBeforeParenLowercased(sampleSegment) {
                            audioSampleFormat = parsedSample
                        }
                    }
                    for segment in segments.dropFirst(2) {
                        if audioBitRateKbps == nil, let kbps = parseBitRateKbpsToken(in: segment) {
                            audioBitRateKbps = kbps
                        }
                    }
                }
            }
        }

        // MKV/WebM streams often omit per-stream video bitrate; fall back to container bitrate minus audio.
        if videoBitRateKbps == nil, videoCodec != nil, let containerBitRateKbps {
            let estimatedAudioKbps = audioBitRateKbps ?? (audioCodec != nil ? 192.0 : 0.0)
            videoBitRateKbps = max(100.0, containerBitRateKbps - estimatedAudioKbps)
        }

        return FFmpegSourceStreamMetadata(
            videoCodec: videoCodec,
            audioCodec: audioCodec,
            audioCodecs: audioCodecs,
            audioSampleFormat: audioSampleFormat,
            audioChannelCount: audioChannelCount,
            audioBitRateKbps: audioBitRateKbps,
            pixelFormat: pixelFormat,
            colorRange: colorRange,
            colorSpace: colorSpace,
            colorPrimaries: colorPrimaries,
            colorTransfer: colorTransfer,
            width: width,
            height: height,
            frameRate: frameRate,
            videoBitRateKbps: videoBitRateKbps,
            rotationDegrees: rotationDegrees
        )
    }

    nonisolated static func canStreamCopyVideo(
        sourceCodec: String?,
        toMuxer resolvedMuxer: String?
    ) -> Bool {
        guard let codec = sourceCodec?.lowercased(), !codec.isEmpty,
              let muxer = resolvedMuxer?.lowercased(), !muxer.isEmpty else {
            return false
        }

        switch muxer {
        case "mp4":
            // Exclude VP9 from MP4 stream copy so WebM->MP4 transcodes to Apple-playable H.264/HEVC.
            return ["h264", "hevc", "av1", "mpeg4", "mpeg2video"].contains(codec)
        case "mov":
            return ["h264", "hevc", "prores", "mpeg4", "mjpeg", "mpeg2video"].contains(codec)
        case "ipod":
            return ["h264", "mpeg4"].contains(codec)
        case "matroska":
            return true
        case "webm":
            return ["vp8", "vp9", "av1"].contains(codec)
        case "mpegts":
            return ["h264", "hevc", "mpeg2video"].contains(codec)
        case "flv":
            return codec == "h264"
        case "avi":
            return ["h264", "mpeg4", "mjpeg", "mpeg2video"].contains(codec)
        case "3gp":
            return ["h264", "mpeg4", "h263"].contains(codec)
        case "ogg":
            return ["vp8", "theora"].contains(codec)
        default:
            return false
        }
    }

    nonisolated static func canStreamCopyAudio(
        sourceCodec: String?,
        toMuxer resolvedMuxer: String?
    ) -> Bool {
        guard let codec = sourceCodec?.lowercased(), !codec.isEmpty,
              let muxer = resolvedMuxer?.lowercased(), !muxer.isEmpty else {
            return false
        }

        switch muxer {
        case "mp4":
            // Keep MP4 stream copy restricted to Apple QuickTime/iOS-compatible audio codecs.
            return ["aac", "alac", "mp3", "ac3", "eac3"].contains(codec)
        case "mov":
            return FFmpegAudioEncodingSupport.canStreamCopyAudio(sourceCodec: codec, toMuxer: "mov")
        case "ipod":
            return ["aac", "alac"].contains(codec)
        case "matroska":
            return true
        case "webm":
            return ["opus", "vorbis"].contains(codec)
        case "mpegts":
            return ["aac", "mp3", "ac3", "eac3"].contains(codec)
        case "flv":
            return ["aac", "mp3"].contains(codec)
        case "avi":
            return ["mp3", "ac3"].contains(codec)
                || FFmpegAudioEncodingSupport.canStreamCopyAudio(sourceCodec: codec, toMuxer: "wav")
        case "3gp":
            return ["aac", "amr_nb", "amr_wb"].contains(codec)
        case "ogg":
            return ["opus", "vorbis", "flac"].contains(codec)
        default:
            return false
        }
    }

    nonisolated static func canStreamCopyAllAudio(
        sourceCodecs: [String],
        toMuxer resolvedMuxer: String?
    ) -> Bool {
        guard !sourceCodecs.isEmpty else { return false }
        return sourceCodecs.allSatisfy { canStreamCopyAudio(sourceCodec: $0, toMuxer: resolvedMuxer) }
    }

    nonisolated static func shouldApplyHEVCTagForStreamCopy(
        sourceVideoCodec: String?,
        resolvedMuxer: String?
    ) -> Bool {
        guard sourceVideoCodec?.lowercased() == "hevc",
              let muxer = resolvedMuxer?.lowercased() else {
            return false
        }
        return muxer == "mp4" || muxer == "mov"
    }

    nonisolated enum SourceVideoCodecTier: Sendable {
        case h264OrLegacy
        case hevcOrVP9
        case av1

        nonisolated static func fromFFmpegCodecName(_ name: String?) -> SourceVideoCodecTier? {
            guard let codec = name?.lowercased(), !codec.isEmpty else { return nil }
            switch codec {
            case "av1":
                return .av1
            case "hevc", "h265", "vp9":
                return .hevcOrVP9
            default:
                return .h264OrLegacy
            }
        }
    }

    nonisolated private static func baselineHardwareBitRateKbps(
        isHEVC: Bool,
        outputWidth: Int,
        outputHeight: Int,
        outputFPS: Double,
        quality: VideoQualityPreset,
        preservesHDR: Bool = false
    ) -> Double {
        let base1080p30Kbps: Double
        if isHEVC {
            switch quality {
            case .best: base1080p30Kbps = 14_000
            case .high: base1080p30Kbps = 9_000
            case .balanced: base1080p30Kbps = 5_500
            case .compact: base1080p30Kbps = 3_000
            }
        } else {
            switch quality {
            case .best: base1080p30Kbps = 20_000
            case .high: base1080p30Kbps = 13_000
            case .balanced: base1080p30Kbps = 7_500
            case .compact: base1080p30Kbps = 4_000
            }
        }

        let outPixels = Double(max(1, outputWidth * outputHeight))
        let pixelRatio = outPixels / Double(1920 * 1080)
        let resolutionFactor = min(max(pixelRatio, 0.30), 10.0)
        let normalizedOutFPS = (outputFPS.isFinite && outputFPS > 0) ? outputFPS : 30.0
        let fpsFactor = min(max(pow(normalizedOutFPS / 30.0, 0.75), 0.75), 2.8)
        let hdrFactor = preservesHDR ? 1.20 : 1.0

        return base1080p30Kbps * resolutionFactor * fpsFactor * hdrFactor
    }

    nonisolated static func recommendedIOSHardwareBitRateKbps(
        isHEVC: Bool,
        outputWidth: Int,
        outputHeight: Int,
        outputFPS: Double,
        quality: VideoQualityPreset,
        preservesHDR: Bool = false,
        sourceWidth: Int? = nil,
        sourceHeight: Int? = nil,
        sourceFPS: Double? = nil,
        sourceBitRateBps: Double? = nil,
        sourceCodecTier: SourceVideoCodecTier? = nil
    ) -> Int {
        let outPixels = Double(max(1, outputWidth * outputHeight))
        let normalizedOutFPS = (outputFPS.isFinite && outputFPS > 0) ? outputFPS : 30.0
        var targetKbps = baselineHardwareBitRateKbps(
            isHEVC: isHEVC,
            outputWidth: outputWidth,
            outputHeight: outputHeight,
            outputFPS: normalizedOutFPS,
            quality: quality,
            preservesHDR: preservesHDR
        )

        // Adapt to source bitrate when available so 4K->2K downscales fit 2K cleanly,
        // high-bitrate masters retain headroom, and already-compressed sources never bloat.
        if let sourceBitRateBps, sourceBitRateBps.isFinite, sourceBitRateBps > 0 {
            let sourceKbps = sourceBitRateBps / 1000.0
            let srcPixels: Double
            if let sourceWidth, let sourceHeight, sourceWidth > 0, sourceHeight > 0 {
                srcPixels = Double(sourceWidth * sourceHeight)
            } else {
                srcPixels = outPixels
            }
            let pixelScale = min(1.0, outPixels / max(1.0, srcPixels))
            let normalizedSrcFPS = (sourceFPS.flatMap { ($0.isFinite && $0 > 0) ? $0 : nil }) ?? normalizedOutFPS
            let fpsScale = min(1.0, normalizedOutFPS / max(1.0, normalizedSrcFPS))

            let codecScale: Double
            switch sourceCodecTier {
            case .av1:
                codecScale = isHEVC ? 1.30 : 1.75
            case .hevcOrVP9:
                codecScale = isHEVC ? 1.0 : 1.35
            case .h264OrLegacy:
                codecScale = isHEVC ? 0.80 : 1.0
            case nil:
                codecScale = 1.0
            }

            let scaledSourceKbps = sourceKbps * pow(pixelScale, 0.85) * pow(fpsScale, 0.75) * codecScale
            let hdrSourceHeadroom = preservesHDR ? 1.10 : 1.0
            switch quality {
            case .best:
                let sourceCeiling = scaledSourceKbps * 1.15 * hdrSourceHeadroom
                targetKbps = min(sourceCeiling, targetKbps * 1.50)
            case .high:
                let sourceCeiling = scaledSourceKbps * 0.95 * hdrSourceHeadroom
                targetKbps = min(sourceCeiling, targetKbps * 1.25)
            case .balanced:
                let sourceCeiling = scaledSourceKbps * 0.75 * hdrSourceHeadroom
                targetKbps = min(sourceCeiling, targetKbps)
            case .compact:
                let sourceCeiling = scaledSourceKbps * 0.50 * hdrSourceHeadroom
                targetKbps = min(sourceCeiling, targetKbps)
            }
        }

        let maxKbps: Double = isHEVC ? 180_000 : 240_000
        return Int(min(max(targetKbps, 800), maxKbps).rounded())
    }

    nonisolated static func qualityArguments(
        forVideoCodec videoCodec: String?,
        preset: VideoQualityPreset,
        preserveTenBitHDR: Bool = false,
        targetResolution: (width: Int, height: Int)? = nil,
        targetFrameRate: Int? = nil,
        sourceMetadata: FFmpegSourceStreamMetadata? = nil
    ) -> [String] {
        guard let codec = videoCodec?.lowercased(), codec != "copy" else {
            return []
        }

        if codec == "prores_videotoolbox" {
            let profile: String
            if sourceMetadata?.hasAlpha == true {
                profile = "4444"
            } else {
                switch preset {
                case .best: profile = "hq"
                case .high, .balanced: profile = "standard"
                case .compact: profile = "lt"
                }
            }
            #if os(iOS)
            return ["-profile:v", profile]
            #else
            return ["-allow_sw", "1", "-profile:v", profile]
            #endif
        }

        if codec == "prores_ks" || codec == "prores_aw" || codec == "prores" {
            let profileIndex: String
            if sourceMetadata?.hasAlpha == true {
                profileIndex = "4"
            } else {
                switch preset {
                case .best: profileIndex = "3"
                case .high, .balanced: profileIndex = "2"
                case .compact: profileIndex = "1"
                }
            }
            return ["-profile:v", profileIndex]
        }

        if codec.hasSuffix("_videotoolbox") {
            let isHEVC = codec == "hevc_videotoolbox"
            let outDims: (width: Int, height: Int)
            if let oriented = sourceMetadata?.orientedDimensions {
                if let targetResolution, targetResolution.width > 0, targetResolution.height > 0 {
                    outDims = computeEvenPortraitAwareDimensions(
                        sourceWidth: oriented.width,
                        sourceHeight: oriented.height,
                        maxDimensions: targetResolution
                    )
                } else {
                    outDims = oriented
                }
            } else if let targetResolution, targetResolution.width > 0, targetResolution.height > 0 {
                outDims = targetResolution
            } else {
                outDims = (1920, 1080)
            }
            let effectiveFPS = Double(targetFrameRate ?? 0) > 0
                ? Double(targetFrameRate!)
                : (sourceMetadata?.frameRate ?? 30.0)

            #if os(iOS)
            // iOS/iPadOS VideoToolbox does not support macOS-only `-allow_sw` or `-q:v` constant quality mode;
            // compute hardware-supported average bitrate (`-b:v`) scaled to output resolution, FPS, and HDR.
            let kbps = recommendedIOSHardwareBitRateKbps(
                isHEVC: isHEVC,
                outputWidth: outDims.width,
                outputHeight: outDims.height,
                outputFPS: effectiveFPS,
                quality: preset,
                preservesHDR: preserveTenBitHDR,
                sourceWidth: sourceMetadata?.width,
                sourceHeight: sourceMetadata?.height,
                sourceFPS: sourceMetadata?.frameRate,
                sourceBitRateBps: sourceMetadata?.videoBitRateKbps.map { $0 * 1000.0 },
                sourceCodecTier: SourceVideoCodecTier.fromFFmpegCodecName(sourceMetadata?.videoCodec)
            )
            var flags = ["-b:v", "\(kbps)k"]
            #else
            var flags: [String]
            if let sourceBitRateKbps = sourceMetadata?.videoBitRateKbps,
               sourceBitRateKbps.isFinite,
               sourceBitRateKbps > 0 {
                let baselineKbps = baselineHardwareBitRateKbps(
                    isHEVC: isHEVC,
                    outputWidth: outDims.width,
                    outputHeight: outDims.height,
                    outputFPS: effectiveFPS,
                    quality: preset,
                    preservesHDR: preserveTenBitHDR
                )
                let cappedKbps = recommendedIOSHardwareBitRateKbps(
                    isHEVC: isHEVC,
                    outputWidth: outDims.width,
                    outputHeight: outDims.height,
                    outputFPS: effectiveFPS,
                    quality: preset,
                    preservesHDR: preserveTenBitHDR,
                    sourceWidth: sourceMetadata?.width,
                    sourceHeight: sourceMetadata?.height,
                    sourceFPS: sourceMetadata?.frameRate,
                    sourceBitRateBps: sourceBitRateKbps * 1000.0,
                    sourceCodecTier: SourceVideoCodecTier.fromFFmpegCodecName(sourceMetadata?.videoCodec)
                )
                if Double(cappedKbps) < baselineKbps * 0.50 {
                    flags = ["-allow_sw", "1", "-b:v", "\(cappedKbps)k"]
                } else {
                    let qValue: Int
                    switch preset {
                    case .best: qValue = 70
                    case .high: qValue = 62
                    case .balanced: qValue = 54
                    case .compact: qValue = 44
                    }
                    flags = ["-allow_sw", "1", "-q:v", "\(qValue)"]
                }
            } else {
                let qValue: Int
                switch preset {
                case .best: qValue = 70
                case .high: qValue = 62
                case .balanced: qValue = 54
                case .compact: qValue = 44
                }
                flags = ["-allow_sw", "1", "-q:v", "\(qValue)"]
            }
            #endif
            if codec == "h264_videotoolbox" {
                flags.append(contentsOf: ["-profile:v", "high"])
            } else if codec == "hevc_videotoolbox" {
                flags.append(contentsOf: ["-profile:v", preserveTenBitHDR ? "main10" : "main"])
            }
            return flags
        }

        switch codec {
        case "libsvtav1":
            switch preset {
            case .best: return ["-crf", "18", "-preset", "5", "-svtav1-params", "tune=0"]
            case .high: return ["-crf", "22", "-preset", "6", "-svtav1-params", "tune=0"]
            case .balanced: return ["-crf", "28", "-preset", "6", "-svtav1-params", "tune=0"]
            case .compact: return ["-crf", "35", "-preset", "7", "-svtav1-params", "tune=0"]
            }
        case "libaom-av1":
            switch preset {
            case .best: return ["-b:v", "0", "-crf", "18", "-cpu-used", "4"]
            case .high: return ["-b:v", "0", "-crf", "22", "-cpu-used", "5"]
            case .balanced: return ["-b:v", "0", "-crf", "28", "-cpu-used", "6"]
            case .compact: return ["-b:v", "0", "-crf", "35", "-cpu-used", "6"]
            }
        case "librav1e":
            switch preset {
            case .best: return ["-qp", "50", "-speed", "5"]
            case .high: return ["-qp", "72", "-speed", "6"]
            case .balanced: return ["-qp", "100", "-speed", "6"]
            case .compact: return ["-qp", "135", "-speed", "7"]
            }
        case "libvpx-vp9", "vp9":
            switch preset {
            case .best: return ["-b:v", "0", "-crf", "18", "-row-mt", "1", "-cpu-used", "1"]
            case .high: return ["-b:v", "0", "-crf", "22", "-row-mt", "1", "-cpu-used", "2"]
            case .balanced: return ["-b:v", "0", "-crf", "28", "-row-mt", "1", "-cpu-used", "3"]
            case .compact: return ["-b:v", "0", "-crf", "35", "-row-mt", "1", "-cpu-used", "4"]
            }
        case "libvpx", "vp8":
            switch preset {
            case .best: return ["-crf", "4", "-b:v", "12M"]
            case .high: return ["-crf", "8", "-b:v", "8M"]
            case .balanced: return ["-crf", "14", "-b:v", "4M"]
            case .compact: return ["-crf", "22", "-b:v", "2M"]
            }
        case "libx264":
            switch preset {
            case .best: return ["-crf", "18"]
            case .high: return ["-crf", "20"]
            case .balanced: return ["-crf", "23"]
            case .compact: return ["-crf", "28"]
            }
        case "libx265":
            switch preset {
            case .best: return ["-crf", "19"]
            case .high: return ["-crf", "22"]
            case .balanced: return ["-crf", "25"]
            case .compact: return ["-crf", "30"]
            }
        case "mpeg4", "mpeg2video":
            switch preset {
            case .best: return ["-q:v", "2"]
            case .high: return ["-q:v", "3"]
            case .balanced: return ["-q:v", "5"]
            case .compact: return ["-q:v", "8"]
            }
        default:
            return []
        }
    }

    nonisolated static func explicitBitRateEncoderFlags(
        forVideoCodec videoCodec: String?,
        preserveTenBitHDR: Bool
    ) -> [String] {
        guard let codec = videoCodec?.lowercased() else { return [] }
        if codec == "libvpx-vp9" || codec == "vp9" {
            return ["-row-mt", "1", "-cpu-used", "2"]
        }
        guard codec.hasSuffix("_videotoolbox") else { return [] }
        #if os(iOS)
        var flags: [String] = []
        #else
        var flags = ["-allow_sw", "1"]
        #endif
        if codec == "h264_videotoolbox" {
            flags.append(contentsOf: ["-profile:v", "high"])
        } else if codec == "hevc_videotoolbox" {
            flags.append(contentsOf: ["-profile:v", preserveTenBitHDR ? "main10" : "main"])
        }
        return flags
    }

    nonisolated static func encoderSupportsHDRPreservation(_ videoCodec: String?) -> Bool {
        guard let codec = videoCodec?.lowercased() else { return false }
        return hdrCapableEncoders.contains(codec)
    }

    nonisolated static func tenBitHDRPixelFormat(forVideoCodec videoCodec: String?) -> String? {
        guard let codec = videoCodec?.lowercased() else { return nil }
        switch codec {
        case "hevc_videotoolbox":
            return "p010le"
        case "libx265", "libsvtav1", "libaom-av1", "librav1e", "libvpx-vp9", "vp9":
            return "yuv420p10le"
        default:
            // ProRes encoders negotiate 10-bit 4:2:2 / 4:4:4 natively.
            return nil
        }
    }

    nonisolated static func makeVideoToolboxToneMapFilter(
        sourceMetadata: FFmpegSourceStreamMetadata?,
        targetResolution: (width: Int, height: Int)?
    ) -> String {
        var scaleOptions: [String] = []
        if let targetResolution, targetResolution.width > 0, targetResolution.height > 0 {
            if let oriented = sourceMetadata?.orientedDimensions {
                let evenTarget = computeEvenPortraitAwareDimensions(
                    sourceWidth: oriented.width,
                    sourceHeight: oriented.height,
                    maxDimensions: targetResolution
                )
                if evenTarget.width != oriented.width || evenTarget.height != oriented.height {
                    scaleOptions.append("w=\(evenTarget.width)")
                    scaleOptions.append("h=\(evenTarget.height)")
                }
            } else {
                let evenW = max(2, (targetResolution.width / 2) * 2)
                let evenH = max(2, (targetResolution.height / 2) * 2)
                scaleOptions.append("w=\(evenW)")
                scaleOptions.append("h=\(evenH)")
            }
        } else if let oriented = sourceMetadata?.orientedDimensions,
                  !oriented.width.isMultiple(of: 2) || !oriented.height.isMultiple(of: 2) {
            scaleOptions.append("w=\(max(2, (oriented.width / 2) * 2))")
            scaleOptions.append("h=\(max(2, (oriented.height / 2) * 2))")
        }

        scaleOptions.append(contentsOf: [
            "color_matrix=bt709",
            "color_primaries=bt709",
            "color_transfer=bt709"
        ])
        let scalePart = "scale_vt=\(scaleOptions.joined(separator: ":"))"
        return "format=p010le,hwupload,\(scalePart),hwdownload,format=p010le,format=yuv420p"
    }

    nonisolated static func makeSoftwareToneMapFilter(
        sourceMetadata: FFmpegSourceStreamMetadata?,
        targetResolution: (width: Int, height: Int)?
    ) -> String {
        var parts: [String] = []
        if let targetResolution, targetResolution.width > 0, targetResolution.height > 0 {
            if let oriented = sourceMetadata?.orientedDimensions {
                let evenTarget = computeEvenPortraitAwareDimensions(
                    sourceWidth: oriented.width,
                    sourceHeight: oriented.height,
                    maxDimensions: targetResolution
                )
                if evenTarget.width != oriented.width || evenTarget.height != oriented.height {
                    parts.append("scale=w=\(evenTarget.width):h=\(evenTarget.height):flags=lanczos")
                }
            } else {
                let longEdge = max(targetResolution.width, targetResolution.height)
                let shortEdge = min(targetResolution.width, targetResolution.height)
                let widthExpr = "if(gte(iw,ih),min(iw,\(longEdge)),min(iw,\(shortEdge)))"
                let heightExpr = "if(gte(iw,ih),min(ih,\(shortEdge)),min(ih,\(longEdge)))"
                parts.append("scale=w='\(widthExpr)':h='\(heightExpr)':force_original_aspect_ratio=decrease:force_divisible_by=2:flags=lanczos")
            }
        } else if let oriented = sourceMetadata?.orientedDimensions,
                  !oriented.width.isMultiple(of: 2) || !oriented.height.isMultiple(of: 2) {
            parts.append("scale=w=\(max(2, (oriented.width / 2) * 2)):h=\(max(2, (oriented.height / 2) * 2)):flags=lanczos")
        }

        parts.append(makeSoftwareHDRToSDRToneMapChain(sourceMetadata: sourceMetadata))
        return parts.joined(separator: ",")
    }

    nonisolated static func makeSoftwareHDRToSDRToneMapChain(
        sourceMetadata: FFmpegSourceStreamMetadata?
    ) -> String {
        let inputTransfer = sourceMetadata?.colorTransfer?.lowercased() ?? "smpte2084"
        let inputPrimaries = sourceMetadata?.colorPrimaries?.lowercased() ?? "bt2020"
        let inputMatrix = sourceMetadata?.colorSpace?.lowercased() ?? "bt2020nc"
        return [
            "setparams=color_primaries=\(inputPrimaries):color_trc=\(inputTransfer):colorspace=\(inputMatrix)",
            "zscale=t=linear:npl=100",
            "format=gbrpf32le",
            "zscale=p=bt709",
            "tonemap=tonemap=hable:desat=0",
            "zscale=t=bt709:m=bt709:r=tv",
            "format=yuv420p"
        ].joined(separator: ",")
    }

    nonisolated static func computeEvenPortraitAwareDimensions(
        sourceWidth: Int,
        sourceHeight: Int,
        maxDimensions: (width: Int, height: Int)
    ) -> (width: Int, height: Int) {
        let longEdge = Double(max(maxDimensions.width, maxDimensions.height))
        let shortEdge = Double(min(maxDimensions.width, maxDimensions.height))
        let boundW = sourceWidth >= sourceHeight ? longEdge : shortEdge
        let boundH = sourceWidth >= sourceHeight ? shortEdge : longEdge
        let scale = min(1.0, min(boundW / Double(max(1, sourceWidth)), boundH / Double(max(1, sourceHeight))))
        let rawW = max(2, Int((Double(sourceWidth) * scale).rounded()))
        let rawH = max(2, Int((Double(sourceHeight) * scale).rounded()))
        let evenW = max(2, (rawW / 2) * 2)
        let evenH = max(2, (rawH / 2) * 2)
        return (evenW, evenH)
    }

    nonisolated private static func splitTopLevelCommaSegments(_ text: String) -> [String] {
        var result: [String] = []
        var current = ""
        var parenDepth = 0
        var bracketDepth = 0

        for ch in text {
            switch ch {
            case "(":
                parenDepth += 1
                current.append(ch)
            case ")":
                parenDepth = max(0, parenDepth - 1)
                current.append(ch)
            case "[":
                bracketDepth += 1
                current.append(ch)
            case "]":
                bracketDepth = max(0, bracketDepth - 1)
                current.append(ch)
            case "," where parenDepth == 0 && bracketDepth == 0:
                result.append(current.trimmingCharacters(in: .whitespaces))
                current.removeAll(keepingCapacity: true)
            default:
                current.append(ch)
            }
        }

        let trailing = current.trimmingCharacters(in: .whitespaces)
        if !trailing.isEmpty {
            result.append(trailing)
        }
        return result
    }

    nonisolated private static func firstTokenLowercased(_ segment: String) -> String? {
        let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let token = trimmed.split(whereSeparator: { $0.isWhitespace || $0 == "(" }).first,
              !token.isEmpty else {
            return nil
        }
        return token.lowercased()
    }

    nonisolated private static func firstTokenBeforeParenLowercased(_ segment: String) -> String? {
        let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let token = trimmed.split(whereSeparator: { $0.isWhitespace || $0 == "(" }).first,
              !token.isEmpty else {
            return nil
        }
        return token.lowercased()
    }

    nonisolated private static func parseDimensionsToken(in segment: String) -> (width: Int, height: Int)? {
        for rawToken in segment.split(whereSeparator: \.isWhitespace) {
            let parts = rawToken.split(separator: "x", omittingEmptySubsequences: false)
            guard parts.count == 2,
                  let w = Int(parts[0]),
                  let h = Int(parts[1]),
                  w > 0,
                  h > 0 else {
                continue
            }
            return (w, h)
        }
        return nil
    }

    nonisolated private static func parseFrameRateToken(in segment: String) -> Double? {
        let tokens = segment.split(whereSeparator: \.isWhitespace)
        guard tokens.count >= 2,
              tokens[1].lowercased().hasPrefix("fps"),
              let fps = Double(tokens[0]),
              fps.isFinite,
              fps > 0 else {
            return nil
        }
        return fps
    }

    nonisolated private static func parseBitRateKbpsToken(in segment: String) -> Double? {
        let tokens = segment.split(whereSeparator: \.isWhitespace)
        guard tokens.count >= 2,
              tokens[1].lowercased() == "kb/s",
              let kbps = Double(tokens[0]),
              kbps.isFinite,
              kbps > 0 else {
            return nil
        }
        return kbps
    }

    nonisolated private static func parseRotationDegrees(in line: String) -> Int? {
        let lower = line.lowercased()
        if let range = lower.range(of: "displaymatrix: rotation of ") {
            let tail = lower[range.upperBound...].trimmingCharacters(in: .whitespaces)
            if let token = tail.split(whereSeparator: \.isWhitespace).first,
               let degrees = Double(token),
               degrees.isFinite {
                return Int(degrees.rounded())
            }
        }
        if lower.hasPrefix("rotate") {
            let parts = lower.split(separator: ":", maxSplits: 1)
            if parts.count == 2,
               parts[0].trimmingCharacters(in: .whitespaces) == "rotate",
               let degrees = Double(parts[1].trimmingCharacters(in: .whitespaces)),
               degrees.isFinite {
                return Int(degrees.rounded())
            }
        }
        return nil
    }

    nonisolated private static func parseAudioChannelCount(from segment: String) -> Int? {
        let normalized = segment.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return nil }
        if normalized.hasPrefix("mono") { return 1 }
        if normalized.hasPrefix("stereo") || normalized.hasPrefix("downmix") { return 2 }
        if normalized.hasPrefix("2.1") || normalized.hasPrefix("3.0") { return 3 }
        if normalized.hasPrefix("quad") || normalized.hasPrefix("4.0") || normalized.hasPrefix("3.1") { return 4 }
        if normalized.hasPrefix("5.0") || normalized.hasPrefix("4.1") { return 5 }
        if normalized.hasPrefix("5.1") || normalized.hasPrefix("6.0") || normalized.hasPrefix("hexagonal") { return 6 }
        if normalized.hasPrefix("6.1") || normalized.hasPrefix("7.0") { return 7 }
        if normalized.hasPrefix("7.1") || normalized.hasPrefix("octagonal") { return 8 }
        if let first = normalized.split(whereSeparator: \.isWhitespace).first,
           let count = Int(first), count > 0 {
            return count
        }
        return nil
    }
}
