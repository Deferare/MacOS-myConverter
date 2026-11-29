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
    let audioSampleFormat: String?
    let audioChannelCount: Int?
    let pixelFormat: String?
    let colorRange: String?
    let colorSpace: String?
    let colorPrimaries: String?
    let colorTransfer: String?
    let width: Int?
    let height: Int?
    let frameRate: Double?

    nonisolated init(
        videoCodec: String? = nil,
        audioCodec: String? = nil,
        audioSampleFormat: String? = nil,
        audioChannelCount: Int? = nil,
        pixelFormat: String? = nil,
        colorRange: String? = nil,
        colorSpace: String? = nil,
        colorPrimaries: String? = nil,
        colorTransfer: String? = nil,
        width: Int? = nil,
        height: Int? = nil,
        frameRate: Double? = nil
    ) {
        self.videoCodec = videoCodec
        self.audioCodec = audioCodec
        self.audioSampleFormat = audioSampleFormat
        self.audioChannelCount = audioChannelCount
        self.pixelFormat = pixelFormat
        self.colorRange = colorRange
        self.colorSpace = colorSpace
        self.colorPrimaries = colorPrimaries
        self.colorTransfer = colorTransfer
        self.width = width
        self.height = height
        self.frameRate = frameRate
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
        var audioSampleFormat: String?
        var audioChannelCount: Int?
        var pixelFormat: String?
        var colorRange: String?
        var colorSpace: String?
        var colorPrimaries: String?
        var colorTransfer: String?
        var width: Int?
        var height: Int?
        var frameRate: Double?

        let lines = probeOutput.split(whereSeparator: \.isNewline)
        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard line.contains("Stream #") else { continue }
            if line.localizedCaseInsensitiveContains("(attached pic)") {
                continue
            }

            if videoCodec == nil, let videoRange = line.range(of: "Video: ") {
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
                }
            } else if audioCodec == nil, let audioRange = line.range(of: "Audio: ") {
                let detail = String(line[audioRange.upperBound...])
                let segments = splitTopLevelCommaSegments(detail)
                if let firstSegment = segments.first {
                    audioCodec = firstTokenLowercased(firstSegment)
                }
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
            }
        }

        return FFmpegSourceStreamMetadata(
            videoCodec: videoCodec,
            audioCodec: audioCodec,
            audioSampleFormat: audioSampleFormat,
            audioChannelCount: audioChannelCount,
            pixelFormat: pixelFormat,
            colorRange: colorRange,
            colorSpace: colorSpace,
            colorPrimaries: colorPrimaries,
            colorTransfer: colorTransfer,
            width: width,
            height: height,
            frameRate: frameRate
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
            return ["h264", "hevc", "av1", "vp9", "mpeg4", "mpeg2video"].contains(codec)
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
            return ["aac", "alac", "mp3", "ac3", "eac3", "flac", "opus"].contains(codec)
        case "mov":
            return ["aac", "alac", "mp3", "ac3", "eac3"].contains(codec) || codec.hasPrefix("pcm_")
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
            return ["mp3", "ac3"].contains(codec) || codec.hasPrefix("pcm_")
        case "3gp":
            return ["aac", "amr_nb", "amr_wb"].contains(codec)
        case "ogg":
            return ["opus", "vorbis", "flac"].contains(codec)
        default:
            return false
        }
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

    nonisolated static func qualityArguments(
        forVideoCodec videoCodec: String?,
        preset: VideoQualityPreset,
        preserveTenBitHDR: Bool = false
    ) -> [String] {
        guard let codec = videoCodec?.lowercased(), codec != "copy" else {
            return []
        }

        if codec == "prores_videotoolbox" {
            let profile: String
            switch preset {
            case .best: profile = "hq"
            case .high, .balanced: profile = "standard"
            case .compact: profile = "lt"
            }
            #if os(iOS)
            return ["-profile:v", profile]
            #else
            return ["-allow_sw", "1", "-profile:v", profile]
            #endif
        }

        if codec == "prores_ks" || codec == "prores_aw" || codec == "prores" {
            let profileIndex: String
            switch preset {
            case .best: profileIndex = "3"
            case .high, .balanced: profileIndex = "2"
            case .compact: profileIndex = "1"
            }
            return ["-profile:v", profileIndex]
        }

        if codec.hasSuffix("_videotoolbox") {
            #if os(iOS)
            // iOS/iPadOS VideoToolbox does not support macOS-only `-allow_sw` or `-q:v` constant quality mode;
            // use hardware-supported average bitrate (`-b:v`) tiers instead.
            let targetBitRate: String
            if codec == "hevc_videotoolbox" {
                switch preset {
                case .best: targetBitRate = "12000k"
                case .high: targetBitRate = "8000k"
                case .balanced: targetBitRate = "5000k"
                case .compact: targetBitRate = "2500k"
                }
            } else {
                switch preset {
                case .best: targetBitRate = "16000k"
                case .high: targetBitRate = "10000k"
                case .balanced: targetBitRate = "6000k"
                case .compact: targetBitRate = "3000k"
                }
            }
            var flags = ["-b:v", targetBitRate]
            #else
            let qValue: Int
            switch preset {
            case .best: qValue = 88
            case .high: qValue = 78
            case .balanced: qValue = 66
            case .compact: qValue = 52
            }
            var flags = ["-allow_sw", "1", "-q:v", "\(qValue)"]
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
            case .best: return ["-crf", "18", "-preset", "5"]
            case .high: return ["-crf", "22", "-preset", "6"]
            case .balanced: return ["-crf", "28", "-preset", "6"]
            case .compact: return ["-crf", "35", "-preset", "7"]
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
            case .best: return ["-crf", "15"]
            case .high: return ["-crf", "18"]
            case .balanced: return ["-crf", "22"]
            case .compact: return ["-crf", "27"]
            }
        case "libx265":
            switch preset {
            case .best: return ["-crf", "17"]
            case .high: return ["-crf", "20"]
            case .balanced: return ["-crf", "24"]
            case .compact: return ["-crf", "29"]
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
            if let srcW = sourceMetadata?.width, let srcH = sourceMetadata?.height, srcW > 0, srcH > 0 {
                let evenTarget = computeEvenPortraitAwareDimensions(
                    sourceWidth: srcW,
                    sourceHeight: srcH,
                    maxDimensions: targetResolution
                )
                if evenTarget.width != srcW || evenTarget.height != srcH {
                    scaleOptions.append("w=\(evenTarget.width)")
                    scaleOptions.append("h=\(evenTarget.height)")
                }
            } else {
                let evenW = max(2, (targetResolution.width / 2) * 2)
                let evenH = max(2, (targetResolution.height / 2) * 2)
                scaleOptions.append("w=\(evenW)")
                scaleOptions.append("h=\(evenH)")
            }
        } else if let srcW = sourceMetadata?.width, let srcH = sourceMetadata?.height,
                  srcW > 0, srcH > 0, (!srcW.isMultiple(of: 2) || !srcH.isMultiple(of: 2)) {
            scaleOptions.append("w=\(max(2, (srcW / 2) * 2))")
            scaleOptions.append("h=\(max(2, (srcH / 2) * 2))")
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
            if let srcW = sourceMetadata?.width, let srcH = sourceMetadata?.height, srcW > 0, srcH > 0 {
                let evenTarget = computeEvenPortraitAwareDimensions(
                    sourceWidth: srcW,
                    sourceHeight: srcH,
                    maxDimensions: targetResolution
                )
                if evenTarget.width != srcW || evenTarget.height != srcH {
                    parts.append("scale=w=\(evenTarget.width):h=\(evenTarget.height):flags=lanczos")
                }
            } else {
                let longEdge = max(targetResolution.width, targetResolution.height)
                let shortEdge = min(targetResolution.width, targetResolution.height)
                let widthExpr = "if(gte(iw,ih),min(iw,\(longEdge)),min(iw,\(shortEdge)))"
                let heightExpr = "if(gte(iw,ih),min(ih,\(shortEdge)),min(ih,\(longEdge)))"
                parts.append("scale=w='\(widthExpr)':h='\(heightExpr)':force_original_aspect_ratio=decrease:force_divisible_by=2:flags=lanczos")
            }
        } else if let srcW = sourceMetadata?.width, let srcH = sourceMetadata?.height,
                  srcW > 0, srcH > 0, (!srcW.isMultiple(of: 2) || !srcH.isMultiple(of: 2)) {
            parts.append("scale=w=\(max(2, (srcW / 2) * 2)):h=\(max(2, (srcH / 2) * 2)):flags=lanczos")
        }

        parts.append("zscale=t=linear:npl=100")
        parts.append("format=gbrpf32le")
        parts.append("zscale=p=bt709")
        parts.append("tonemap=tonemap=hable:desat=0")
        parts.append("zscale=t=bt709:m=bt709:r=tv")
        parts.append("format=yuv420p")
        return parts.joined(separator: ",")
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
