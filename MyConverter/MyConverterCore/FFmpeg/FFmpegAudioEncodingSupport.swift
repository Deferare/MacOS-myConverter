import Foundation

enum FFmpegAudioEncodingSupport {
    nonisolated private static let kaiserResamplerBaseOptions =
        "filter_type=kaiser:filter_size=64:phase_shift=10:cutoff=0.97"

    nonisolated private static let attachedPictureCompatibleMuxers: Set<String> = [
        "ipod",
        "mp4",
        "mov",
        "mp3",
        "flac",
        "aiff",
        "matroska"
    ]

    nonisolated private static let fastStartCompatibleAudioMuxers: Set<String> = [
        "ipod",
        "mp4",
        "mov"
    ]

    nonisolated static func normalizedSampleRate(
        _ sampleRate: Int?,
        forAudioCodec audioCodec: String?
    ) -> Int? {
        guard let sampleRate, sampleRate > 0 else { return nil }
        guard let codec = audioCodec?.lowercased() else { return sampleRate }

        if codec == "libopus" || codec == "opus" {
            let validOpusRates = [8000, 12000, 16000, 24000, 48000]
            return validOpusRates.contains(sampleRate) ? sampleRate : 48000
        }

        if codec == "ac3" || codec == "eac3" {
            let validAC3Rates = [32000, 44100, 48000]
            return validAC3Rates.contains(sampleRate) ? sampleRate : 48000
        }

        if codec == "aac_at" || codec == "libmp3lame" || codec == "mp3" {
            let validStandardRates = [8000, 11025, 12000, 16000, 22050, 24000, 32000, 44100, 48000]
            return validStandardRates.contains(sampleRate) ? sampleRate : 48000
        }

        return sampleRate
    }

    nonisolated static func supportedSampleRatesConstraint(
        forAudioCodec audioCodec: String?
    ) -> String? {
        guard let codec = audioCodec?.lowercased() else { return nil }
        switch codec {
        case "aac_at", "libmp3lame", "mp3":
            // CoreAudio AAC LC and MP3 support up to 48 kHz; keep <=48 kHz untouched while clamping Hi-Res (88.2/96/192 kHz).
            return "8000|11025|12000|16000|22050|24000|32000|44100|48000"
        case "libopus", "opus":
            return "8000|12000|16000|24000|48000"
        case "ac3", "eac3":
            return "32000|44100|48000"
        default:
            return nil
        }
    }

    nonisolated static func clampedChannelCount(
        _ requestedChannels: Int?,
        forAudioCodec audioCodec: String?,
        sourceChannelCount: Int? = nil
    ) -> Int? {
        guard let codec = audioCodec?.lowercased() else {
            return (requestedChannels ?? 0) > 0 ? requestedChannels : nil
        }
        let maxChannels: Int?
        switch codec {
        case "libmp3lame", "mp3":
            maxChannels = 2
        case "ac3":
            maxChannels = 6
        default:
            maxChannels = nil
        }

        if let requestedChannels, requestedChannels > 0 {
            if let maxChannels {
                return min(requestedChannels, maxChannels)
            }
            return requestedChannels
        }

        if let maxChannels, let sourceChannelCount, sourceChannelCount > maxChannels {
            return maxChannels
        }

        return nil
    }

    nonisolated private static let sixteenBitPCMCodecs: Set<String> = [
        "pcm_s16le",
        "pcm_s16be"
    ]

    nonisolated private static func isAlreadySixteenBitOrLower(_ sampleFormat: String?) -> Bool {
        guard let normalized = sampleFormat?.lowercased(), !normalized.isEmpty else {
            return false
        }
        return normalized == "s16" || normalized == "s16p" || normalized == "u8" || normalized == "u8p"
    }

    nonisolated static func makeAudioFilterExpression(
        effectiveSampleRate: Int?,
        audioCodec: String?,
        sourceSampleFormat: String? = nil
    ) -> String? {
        let targetsSixteenBitPCM = audioCodec.map { sixteenBitPCMCodecs.contains($0.lowercased()) } ?? false
        let usesSixteenBitDither = targetsSixteenBitPCM && !isAlreadySixteenBitOrLower(sourceSampleFormat)
        let ditherSuffix = usesSixteenBitDither ? ":dither_method=triangular" : ""

        if let effectiveSampleRate, effectiveSampleRate > 0 {
            return "aresample=\(effectiveSampleRate):\(kaiserResamplerBaseOptions)\(ditherSuffix)"
        }

        if let supportedRates = supportedSampleRatesConstraint(forAudioCodec: audioCodec) {
            return "aresample=\(kaiserResamplerBaseOptions)\(ditherSuffix),aformat=sample_rates=\(supportedRates)"
        }

        if usesSixteenBitDither {
            return "aresample=dither_method=triangular"
        }

        return nil
    }

    nonisolated static func defaultQualityArguments(
        forAudioCodec audioCodec: String?,
        channelCount: Int? = nil,
        sourceAudioBitRateKbps: Double? = nil,
        sourceAudioCodec: String? = nil
    ) -> [String] {
        guard let codec = audioCodec?.lowercased() else { return [] }
        let effectiveChannels = channelCount ?? 2
        let cappedLossyBitRateKbps: Int?
        if let sourceAudioBitRateKbps,
           sourceAudioBitRateKbps.isFinite,
           sourceAudioBitRateKbps > 0,
           !isLosslessAudioCodec(sourceAudioCodec) {
            let lowThreshold = effectiveChannels <= 1 ? 128.0 : 192.0
            if sourceAudioBitRateKbps <= lowThreshold {
                let floorKbps = effectiveChannels <= 1 ? 64.0 : 96.0
                cappedLossyBitRateKbps = Int(max(floorKbps, (sourceAudioBitRateKbps * 1.25).rounded()))
            } else {
                cappedLossyBitRateKbps = nil
            }
        } else {
            cappedLossyBitRateKbps = nil
        }

        switch codec {
        case "aac_at":
            if let cappedLossyBitRateKbps {
                return ["-b:a", "\(min(cappedLossyBitRateKbps, 256))k"]
            }
            // Activates Apple AudioToolbox True VBR at perceptually transparent quality (~256+ kbps stereo; scales automatically with channels).
            return ["-q:a", "1"]
        case "aac":
            let defaultKbps: Int
            if effectiveChannels <= 1 {
                defaultKbps = 192
            } else if effectiveChannels <= 2 {
                defaultKbps = 320
            } else {
                defaultKbps = 512
            }
            let bitrate = cappedLossyBitRateKbps.map { min($0, defaultKbps) } ?? defaultKbps
            return ["-b:a", "\(bitrate)k"]
        case "libmp3lame":
            if let cappedLossyBitRateKbps {
                return ["-b:a", "\(min(cappedLossyBitRateKbps, 256))k"]
            }
            // Activates LAME V0 VBR (~245 kbps stereo), the highest VBR quality tier in LAME.
            return ["-q:a", "0"]
        case "libopus", "opus":
            let defaultKbps: Int
            if effectiveChannels <= 1 {
                defaultKbps = 160
            } else if effectiveChannels <= 2 {
                defaultKbps = 256
            } else if effectiveChannels <= 6 {
                defaultKbps = 448
            } else {
                defaultKbps = 512
            }
            let bitrate = cappedLossyBitRateKbps.map { min($0, defaultKbps) } ?? defaultKbps
            return ["-vbr", "on", "-compression_level", "10", "-b:a", "\(bitrate)k"]
        case "libvorbis":
            if let cappedLossyBitRateKbps {
                return ["-b:a", "\(min(cappedLossyBitRateKbps, 256))k"]
            }
            // Vorbis quality 8 (~256 kbps VBR stereo; scales automatically with channels).
            return ["-q:a", "8"]
        case "ac3", "eac3":
            let defaultKbps = effectiveChannels >= 3 ? 640 : 384
            let bitrate = cappedLossyBitRateKbps.map { min($0, defaultKbps) } ?? defaultKbps
            return ["-b:a", "\(bitrate)k"]
        default:
            return []
        }
    }

    nonisolated static func muxerSupportsAttachedPicture(_ muxer: String?) -> Bool {
        guard let normalized = muxer?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !normalized.isEmpty else {
            return false
        }
        return attachedPictureCompatibleMuxers.contains(normalized)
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
            return ["aac", "alac", "mp3", "ac3", "eac3"].contains(codec)
        case "ipod":
            return ["aac", "alac"].contains(codec)
        case "mov":
            return ["aac", "alac", "mp3", "ac3", "eac3"].contains(codec) || codec.hasPrefix("pcm_")
        case "matroska":
            return true
        case "webm":
            return ["opus", "vorbis"].contains(codec)
        case "ogg":
            return ["opus", "vorbis", "flac"].contains(codec)
        case "opus":
            return codec == "opus"
        case "mp3":
            return codec == "mp3"
        case "flac":
            return codec == "flac"
        case "adts":
            return codec == "aac"
        case "wav":
            return codec.hasPrefix("pcm_") && !codec.hasSuffix("be")
        case "aiff":
            return codec.hasPrefix("pcm_") && !codec.hasSuffix("le")
        case "caf":
            return ["aac", "alac", "opus"].contains(codec) || codec.hasPrefix("pcm_")
        case "ac3":
            return codec == "ac3"
        case "eac3":
            return codec == "eac3"
        default:
            return false
        }
    }

    nonisolated private static let losslessAudioCodecs: Set<String> = [
        "flac",
        "alac",
        "truehd",
        "mlp",
        "wavpack",
        "ape",
        "tta"
    ]

    nonisolated static func isLosslessAudioCodec(_ codec: String?) -> Bool {
        guard let normalized = codec?.lowercased(), !normalized.isEmpty else {
            return false
        }
        return losslessAudioCodecs.contains(normalized) || normalized.hasPrefix("pcm_")
    }

    nonisolated static func prioritizedPCMCodecs(
        from candidates: [String],
        sourceAudioCodec: String?,
        sourceSampleFormat: String?
    ) -> [String] {
        guard !candidates.isEmpty,
              candidates.allSatisfy({ $0.lowercased().hasPrefix("pcm_") }) else {
            return candidates
        }
        guard isLosslessAudioCodec(sourceAudioCodec) else {
            return candidates
        }
        let codec = sourceAudioCodec?.lowercased() ?? ""

        let sampleFormat = sourceSampleFormat?.lowercased() ?? ""
        let targetBitPrefix: String?
        if codec.hasPrefix("pcm_f32") || codec.hasPrefix("pcm_f64")
            || ((sampleFormat == "flt" || sampleFormat == "fltp" || sampleFormat == "dbl" || sampleFormat == "dblp") && codec.hasPrefix("pcm_")) {
            targetBitPrefix = "pcm_f32"
        } else if sampleFormat == "s16" || sampleFormat == "s16p" || sampleFormat == "u8" || sampleFormat == "u8p"
            || codec.hasPrefix("pcm_s16") || codec.hasPrefix("pcm_u8") {
            targetBitPrefix = "pcm_s16"
        } else if sampleFormat == "s24" || sampleFormat == "s24p" || codec.hasPrefix("pcm_s24") {
            targetBitPrefix = "pcm_s24"
        } else if sampleFormat == "s32" || sampleFormat == "s32p"
            || sampleFormat == "flt" || sampleFormat == "fltp"
            || sampleFormat == "dbl" || sampleFormat == "dblp"
            || codec.hasPrefix("pcm_s32") {
            targetBitPrefix = "pcm_s32"
        } else {
            targetBitPrefix = nil
        }

        guard let targetBitPrefix,
              let preferredIndex = candidates.firstIndex(where: { $0.lowercased().hasPrefix(targetBitPrefix) }),
              preferredIndex > 0 else {
            return candidates
        }

        var reordered = candidates
        let preferred = reordered.remove(at: preferredIndex)
        reordered.insert(preferred, at: 0)
        return reordered
    }

    nonisolated static func appendSharedAudioEncodingArguments(
        _ args: inout [String],
        audioCodec: String?,
        sampleRate: Int?,
        channels: Int?,
        audioBitRateKbps: Int?,
        sourceChannelCount: Int? = nil,
        sourceSampleFormat: String? = nil,
        sourceAudioBitRateKbps: Double? = nil,
        sourceAudioCodec: String? = nil
    ) {
        if audioCodec?.lowercased() == "copy" {
            args.append(contentsOf: ["-c:a", "copy"])
            return
        }

        if let audioCodec {
            args.append(contentsOf: ["-c:a", audioCodec])
        }

        let effectiveSampleRate = normalizedSampleRate(sampleRate, forAudioCodec: audioCodec)
        if let filterExpression = makeAudioFilterExpression(
            effectiveSampleRate: effectiveSampleRate,
            audioCodec: audioCodec,
            sourceSampleFormat: sourceSampleFormat
        ) {
            args.append(contentsOf: ["-af", filterExpression])
        }

        if let effectiveSampleRate {
            args.append(contentsOf: ["-ar", "\(effectiveSampleRate)"])
        }

        let resolvedChannels = clampedChannelCount(
            channels,
            forAudioCodec: audioCodec,
            sourceChannelCount: sourceChannelCount
        )
        if let resolvedChannels {
            args.append(contentsOf: ["-ac", "\(resolvedChannels)"])
        }

        if let audioBitRateKbps, audioBitRateKbps > 0 {
            args.append(contentsOf: ["-b:a", "\(audioBitRateKbps)k"])
        } else {
            let effectiveChannelCount = resolvedChannels ?? sourceChannelCount
            args.append(
                contentsOf: defaultQualityArguments(
                    forAudioCodec: audioCodec,
                    channelCount: effectiveChannelCount,
                    sourceAudioBitRateKbps: sourceAudioBitRateKbps,
                    sourceAudioCodec: sourceAudioCodec
                )
            )
        }
    }

    nonisolated static func buildAudioConversionArguments(
        baseArguments: [String],
        outputURL: URL,
        audioCodec: String?,
        sampleRate: Int?,
        channels: Int?,
        audioBitRateKbps: Int?,
        resolvedMuxer: String?,
        includeAttachedPicture: Bool = true,
        sourceChannelCount: Int? = nil,
        sourceSampleFormat: String? = nil,
        sourceAudioBitRateKbps: Double? = nil,
        sourceAudioCodec: String? = nil
    ) -> [String] {
        var args = baseArguments
        let shouldMapAttachedPicture =
            includeAttachedPicture && muxerSupportsAttachedPicture(resolvedMuxer)

        if shouldMapAttachedPicture {
            // Map primary audio plus attached cover art only (0:v minus non-attached-pic 0:V),
            // so extracting audio from a video file never copies the main video track.
            args.append(contentsOf: [
                "-sn",
                "-map", "0:a:0",
                "-map", "0:v:0?",
                "-map", "-0:V?"
            ])
        } else {
            args.append(contentsOf: ["-vn", "-sn", "-map", "0:a:0"])
        }

        args.append(contentsOf: ["-map_metadata", "0"])

        appendSharedAudioEncodingArguments(
            &args,
            audioCodec: audioCodec,
            sampleRate: sampleRate,
            channels: channels,
            audioBitRateKbps: audioBitRateKbps,
            sourceChannelCount: sourceChannelCount,
            sourceSampleFormat: sourceSampleFormat,
            sourceAudioBitRateKbps: sourceAudioBitRateKbps,
            sourceAudioCodec: sourceAudioCodec
        )

        if shouldMapAttachedPicture {
            args.append(contentsOf: [
                "-c:v", "copy",
                "-disposition:v", "attached_pic"
            ])
        }

        if let normalizedMuxer = resolvedMuxer?.lowercased() {
            if normalizedMuxer == "mp3" {
                args.append(contentsOf: ["-id3v2_version", "3"])
            } else if normalizedMuxer == "aiff" {
                args.append(contentsOf: ["-write_id3v2", "1"])
            } else if fastStartCompatibleAudioMuxers.contains(normalizedMuxer) {
                args.append(contentsOf: ["-movflags", "+faststart"])
            }
        }

        if let resolvedMuxer {
            args.append(contentsOf: ["-f", resolvedMuxer])
        }
        args.append(outputURL.path(percentEncoded: false))

        return args
    }
}
