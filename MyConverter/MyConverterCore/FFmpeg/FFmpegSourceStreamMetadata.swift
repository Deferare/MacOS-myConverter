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
    let audioSampleRateHz: Int?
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
    let durationSeconds: Double?

    nonisolated init(
        videoCodec: String? = nil,
        audioCodec: String? = nil,
        audioCodecs: [String]? = nil,
        audioSampleFormat: String? = nil,
        audioSampleRateHz: Int? = nil,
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
        rotationDegrees: Int? = nil,
        durationSeconds: Double? = nil
    ) {
        self.videoCodec = videoCodec
        self.audioCodec = audioCodec ?? audioCodecs?.first
        self.audioCodecs = audioCodecs ?? (audioCodec.map { [$0] } ?? [])
        self.audioSampleFormat = audioSampleFormat
        self.audioSampleRateHz = audioSampleRateHz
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
        self.durationSeconds = durationSeconds
    }

    nonisolated var hasNonZeroRotation: Bool {
        guard let rotationDegrees else { return false }
        return ((rotationDegrees % 360) + 360) % 360 != 0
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
            || pix.contains("p210") || pix.contains("p410")
            || pix.contains("12le") || pix.contains("12be") || pix.contains("p012")
            || pix.contains("16le") || pix.contains("16be")
            || pix.contains("64le") || pix.contains("64be")
    }

    nonisolated var isChroma420: Bool {
        guard let pix = pixelFormat?.lowercased(), !pix.isEmpty else { return true }
        return pix.hasPrefix("yuv420")
            || pix.hasPrefix("yuvj420")
            || pix.hasPrefix("nv12")
            || pix.hasPrefix("nv21")
            || pix.hasPrefix("p010")
            || pix.hasPrefix("p012")
            || pix.hasPrefix("p016")
            || pix == "videotoolbox_vld"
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

// MARK: - Probe Parsing

extension FFmpegVideoEncodingSupport {
    nonisolated static func parseSourceStreamMetadata(
        from probeOutput: String
    ) -> FFmpegSourceStreamMetadata {
        var videoCodec: String?
        var audioCodec: String?
        var audioCodecs: [String] = []
        var audioSampleFormat: String?
        var audioSampleRateHz: Int?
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
        var durationSeconds: Double?
        var inPrimaryVideoStream = false

        let lines = probeOutput.split(whereSeparator: \.isNewline)
        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Duration:") {
                if durationSeconds == nil {
                    durationSeconds = parseDurationSeconds(in: line)
                }
                if containerBitRateKbps == nil,
                   let bitrateRange = line.range(of: "bitrate:") {
                    let detail = String(line[bitrateRange.upperBound...]).trimmingCharacters(in: .whitespaces)
                    if let kbps = parseBitRateKbpsToken(in: detail) {
                        containerBitRateKbps = kbps
                    }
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
                    pixelFormat = firstTokenLowercased(pixSegment)
                    if let openParen = pixSegment.firstIndex(of: "("),
                       let closeParen = pixSegment[openParen...].lastIndex(of: ")") {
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
                    if segments.count >= 2 {
                        audioSampleRateHz = parseSampleRateHzToken(in: segments[1])
                    }
                    if segments.count >= 3 {
                        audioChannelCount = parseAudioChannelCount(from: segments[2])
                    }
                    if segments.count >= 4 {
                        let sampleSegment = segments[3].trimmingCharacters(in: .whitespaces).lowercased()
                        if sampleSegment.contains("24 bit") {
                            audioSampleFormat = "s24"
                        } else if let parsedSample = firstTokenLowercased(sampleSegment) {
                            audioSampleFormat = parsedSample
                        }
                    }
                    for segment in segments.dropFirst(1) {
                        if audioSampleRateHz == nil, let hz = parseSampleRateHzToken(in: segment) {
                            audioSampleRateHz = hz
                        }
                        if audioBitRateKbps == nil, let kbps = parseBitRateKbpsToken(in: segment) {
                            audioBitRateKbps = kbps
                        }
                    }
                }
            } else {
                inPrimaryVideoStream = false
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
            audioSampleRateHz: audioSampleRateHz,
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
            rotationDegrees: rotationDegrees,
            durationSeconds: durationSeconds
        )
    }

    nonisolated private static func parseDurationSeconds(in line: String) -> Double? {
        guard let markerRange = line.range(of: "Duration:") else { return nil }
        let remaining = line[markerRange.upperBound...]
        let rawTimestamp = (remaining.firstIndex(of: ",").map { remaining[..<$0] } ?? remaining)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacing(",", with: ".")
        guard !rawTimestamp.isEmpty, !rawTimestamp.hasPrefix("-") else { return nil }
        let parts = rawTimestamp.split(separator: ":")
        guard parts.count == 3,
              let hours = Double(parts[0]),
              let minutes = Double(parts[1]),
              let seconds = Double(parts[2]),
              hours.isFinite, minutes.isFinite, seconds.isFinite,
              hours >= 0, minutes >= 0, seconds >= 0 else {
            return nil
        }
        let total = (hours * 3600) + (minutes * 60) + seconds
        return (total.isFinite && total > 0) ? total : nil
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

    nonisolated private static func parseSampleRateHzToken(in segment: String) -> Int? {
        let tokens = segment.split(whereSeparator: \.isWhitespace)
        guard tokens.count >= 2,
              tokens[1].lowercased() == "hz",
              let hz = Int(tokens[0]),
              hz > 0 else {
            return nil
        }
        return hz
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
                let normalized = degrees.truncatingRemainder(dividingBy: 360.0)
                return Int(normalized.rounded())
            }
        }
        if lower.hasPrefix("rotate") {
            let parts = lower.split(separator: ":", maxSplits: 1)
            if parts.count == 2,
               parts[0].trimmingCharacters(in: .whitespaces) == "rotate",
               let degrees = Double(parts[1].trimmingCharacters(in: .whitespaces)),
               degrees.isFinite {
                let normalized = degrees.truncatingRemainder(dividingBy: 360.0)
                return Int(normalized.rounded())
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
