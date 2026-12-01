enum AudioEncoderOption: String, CaseIterable, Identifiable, Sendable {
    case auto = "Auto"
    case aac = "AAC"
    case alac = "ALAC"
    case opus = "Opus"
    case vorbis = "Vorbis"
    case mp3 = "MP3"
    case ac3 = "AC-3"
    case flac = "FLAC"
    case pcm = "PCM"

    nonisolated var id: String { rawValue }

    nonisolated var codecCandidates: [String] {
        profile.codecCandidates
    }

    nonisolated func codecCandidates(for format: AudioFormatOption) -> [String] {
        if self == .pcm,
           format.preferredFFmpegMuxer == "aiff" || format.ffmpegRequiredMuxers.contains("aiff") {
            return ["pcm_s24be", "pcm_s16be", "pcm_s32be", "pcm_f32be"]
        }
        if self == .ac3 {
            let preferredMuxer = format.preferredFFmpegMuxer?.lowercased()
            if preferredMuxer == "eac3" || format.ffmpegRequiredMuxers == ["eac3"] {
                return ["eac3"]
            }
            if preferredMuxer == "ac3" || format.ffmpegRequiredMuxers == ["ac3"] {
                return ["ac3"]
            }
        }
        return profile.codecCandidates
    }

    nonisolated var supportedSampleRates: [SampleRateOption] {
        profile.supportedSampleRates
    }

    nonisolated var supportsSampleRate: Bool {
        profile.supportsSampleRate
    }

    nonisolated var supportsAudioBitRate: Bool {
        profile.supportsAudioBitRate
    }

    nonisolated func isCompatible(with format: VideoFormatOption) -> Bool {
        if !format.supportsAudioTrack {
            return false
        }

        return profile.isVideoCompatible(format)
    }

    nonisolated func isCompatible(with format: AudioFormatOption) -> Bool {
        profile.isAudioCompatible(format)
    }
}

// MARK: - Profiles

enum AudioEncoderOptionProfileCatalog {
    struct Profile: Sendable {
        let codecCandidates: [String]
        let supportsSampleRate: Bool
        let supportedSampleRates: [SampleRateOption]
        let supportsAudioBitRate: Bool
        let isVideoCompatible: @Sendable (VideoFormatOption) -> Bool
        let isAudioCompatible: @Sendable (AudioFormatOption) -> Bool
    }

    nonisolated private static let allSampleRates = Array(SampleRateOption.allCases)
    nonisolated private static let opusSampleRates: [SampleRateOption] = [.original, .hz48000, .hz16000]
    nonisolated private static let ac3SampleRates: [SampleRateOption] = [.original, .hz48000, .hz44100, .hz32000]

    nonisolated static let profiles: [AudioEncoderOption: Profile] = [
        .auto: Profile(
            codecCandidates: [],
            supportsSampleRate: false,
            supportedSampleRates: allSampleRates,
            supportsAudioBitRate: false,
            isVideoCompatible: { format in
                format.allowsFFmpegAutomaticAudioCodec || format.avFileType != nil
            },
            isAudioCompatible: { $0.allowsFFmpegAutomaticAudioCodec }
        ),
        .aac: Profile(
            codecCandidates: ["aac_at", "aac"],
            supportsSampleRate: true,
            supportedSampleRates: allSampleRates,
            supportsAudioBitRate: true,
            isVideoCompatible: { format in
                let muxers = Set(format.ffmpegRequiredMuxers)
                return muxers.isEmpty ||
                    !muxers.isDisjoint(with: ["mp4", "mov", "matroska", "ipod", "flv", "3gp", "avi", "mpegts"])
            },
            isAudioCompatible: { format in
                let muxers = Set(format.ffmpegRequiredMuxers)
                return muxers.isEmpty ||
                    muxers.contains("adts") ||
                    muxers.contains("ipod") ||
                    muxers.contains("mp4") ||
                    muxers.contains("mov") ||
                    muxers.contains("matroska")
            }
        ),
        .alac: Profile(
            codecCandidates: ["alac", "alac_at"],
            supportsSampleRate: true,
            supportedSampleRates: allSampleRates,
            supportsAudioBitRate: false,
            isVideoCompatible: { format in
                let muxers = Set(format.ffmpegRequiredMuxers)
                return muxers.isEmpty ||
                    muxers.contains("mov") ||
                    muxers.contains("mp4") ||
                    muxers.contains("matroska")
            },
            isAudioCompatible: { format in
                let muxers = Set(format.ffmpegRequiredMuxers)
                return muxers.isEmpty ||
                    muxers.contains("ipod") ||
                    muxers.contains("mp4") ||
                    muxers.contains("mov") ||
                    muxers.contains("caf") ||
                    muxers.contains("matroska")
            }
        ),
        .opus: Profile(
            codecCandidates: ["libopus"],
            supportsSampleRate: true,
            supportedSampleRates: opusSampleRates,
            supportsAudioBitRate: true,
            isVideoCompatible: { format in
                let muxers = Set(format.ffmpegRequiredMuxers)
                return muxers.isEmpty ||
                    muxers.contains("webm") ||
                    muxers.contains("matroska") ||
                    muxers.contains("ogg")
            },
            isAudioCompatible: { format in
                let muxers = Set(format.ffmpegRequiredMuxers)
                return muxers.isEmpty ||
                    muxers.contains("ogg") ||
                    muxers.contains("opus") ||
                    muxers.contains("matroska") ||
                    muxers.contains("webm")
            }
        ),
        .vorbis: Profile(
            codecCandidates: ["libvorbis"],
            supportsSampleRate: true,
            supportedSampleRates: allSampleRates,
            supportsAudioBitRate: true,
            isVideoCompatible: { format in
                let muxers = Set(format.ffmpegRequiredMuxers)
                return muxers.isEmpty ||
                    muxers.contains("webm") ||
                    muxers.contains("matroska") ||
                    muxers.contains("ogg")
            },
            isAudioCompatible: { format in
                let muxers = Set(format.ffmpegRequiredMuxers)
                if muxers.contains("opus") {
                    return false
                }
                return muxers.isEmpty ||
                    muxers.contains("ogg") ||
                    muxers.contains("matroska") ||
                    muxers.contains("webm")
            }
        ),
        .mp3: Profile(
            codecCandidates: ["libmp3lame", "mp3"],
            supportsSampleRate: true,
            supportedSampleRates: allSampleRates,
            supportsAudioBitRate: true,
            isVideoCompatible: { format in
                let muxers = Set(format.ffmpegRequiredMuxers)
                if muxers.contains("ipod") {
                    return false
                }
                return muxers.isEmpty ||
                    !muxers.isDisjoint(with: ["mp4", "mov", "matroska", "flv", "avi", "mpegts", "mpeg"])
            },
            isAudioCompatible: { format in
                let muxers = Set(format.ffmpegRequiredMuxers)
                return muxers.isEmpty ||
                    muxers.contains("mp3") ||
                    muxers.contains("matroska")
            }
        ),
        .ac3: Profile(
            codecCandidates: ["ac3", "eac3"],
            supportsSampleRate: true,
            supportedSampleRates: ac3SampleRates,
            supportsAudioBitRate: true,
            isVideoCompatible: { format in
                let muxers = Set(format.ffmpegRequiredMuxers)
                return muxers.isEmpty ||
                    !muxers.isDisjoint(with: ["mp4", "mov", "matroska", "avi", "mpegts", "mpeg"])
            },
            isAudioCompatible: { format in
                let muxers = Set(format.ffmpegRequiredMuxers)
                return muxers.isEmpty ||
                    muxers.contains("ac3") ||
                    muxers.contains("eac3") ||
                    muxers.contains("matroska") ||
                    muxers.contains("mpegts")
            }
        ),
        .flac: Profile(
            codecCandidates: ["flac"],
            supportsSampleRate: true,
            supportedSampleRates: allSampleRates,
            supportsAudioBitRate: false,
            isVideoCompatible: { format in
                let muxers = Set(format.ffmpegRequiredMuxers)
                return muxers.isEmpty ||
                    muxers.contains("matroska") ||
                    muxers.contains("ogg")
            },
            isAudioCompatible: { format in
                let muxers = Set(format.ffmpegRequiredMuxers)
                if muxers.contains("opus") {
                    return false
                }
                return muxers.isEmpty ||
                    muxers.contains("flac") ||
                    muxers.contains("ogg") ||
                    muxers.contains("matroska")
            }
        ),
        .pcm: Profile(
            codecCandidates: ["pcm_s24le", "pcm_s16le", "pcm_s32le", "pcm_f32le"],
            supportsSampleRate: true,
            supportedSampleRates: allSampleRates,
            supportsAudioBitRate: false,
            isVideoCompatible: { format in
                let muxers = Set(format.ffmpegRequiredMuxers)
                return muxers.isEmpty ||
                    muxers.contains("mov") ||
                    muxers.contains("matroska") ||
                    muxers.contains("avi")
            },
            isAudioCompatible: { format in
                let muxers = Set(format.ffmpegRequiredMuxers)
                return muxers.isEmpty ||
                    muxers.contains("wav") ||
                    muxers.contains("aiff") ||
                    muxers.contains("caf") ||
                    muxers.contains("mov") ||
                    muxers.contains("matroska")
            }
        )
    ]
}

extension AudioEncoderOption {
    nonisolated var profile: AudioEncoderOptionProfileCatalog.Profile {
        AudioEncoderOptionProfileCatalog.profiles[self] ?? AudioEncoderOptionProfileCatalog.profiles[.auto]!
    }
}
