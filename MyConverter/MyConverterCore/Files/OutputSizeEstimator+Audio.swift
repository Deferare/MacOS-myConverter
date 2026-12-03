import Foundation

nonisolated extension OutputSizeEstimator {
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

    static func estimateSingleAudio(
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
                return safeEstimatedBytes(bytes)
            }
            if let sourceBytes = source.sizeBytes, sourceBytes > 0,
               source.videoCodec == nil,
               !isVideoContainerExtension(source.fileExtension) {
                let sourceMuxer = canonicalMuxer(forExtension: source.fileExtension)
                let adjustedBytes = Double(sourceBytes)
                    * (containerOverheadMultiplier(forMuxer: muxer) / containerOverheadMultiplier(forMuxer: sourceMuxer))
                return safeEstimatedBytes(adjustedBytes)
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
        return safeEstimatedBytes(bytes)
    }

    /// Mirrors `VideoConversionEngine.defaultAutoAudioCodecCandidates` (including `preferLossless`).
    static func resolveEffectiveAudioEncoder(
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

    static func estimateAudioBitRateKbps(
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

        let rawSampleRate = (sampleRateHz.flatMap { $0 > 0 ? min(max($0, 1_000), 768_000) : nil }) ?? 44_100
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
            } else if encoder == .aac {
                kbps = Double(
                    FFmpegAudioEncodingSupport.clampedAudioBitRateKbps(
                        explicitBitRateKbps,
                        forAudioCodec: "aac_at",
                        channelCount: Int(channels),
                        sampleRate: Int(effectiveSampleRate)
                    )
                )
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
        return safeEstimatedBytes(Double(sourceBytes) * ratio)
    }
}
