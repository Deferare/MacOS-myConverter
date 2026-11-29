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
        .remux: Profile(
            codecCandidates: [],
            supportsSampleRate: false,
            supportedSampleRates: allSampleRates,
            supportsAudioBitRate: false,
            isVideoCompatible: { _ in false },
            isAudioCompatible: { _ in true }
        ),
        .aac: Profile(
            codecCandidates: ["aac_at", "aac"],
            supportsSampleRate: true,
            supportedSampleRates: allSampleRates,
            supportsAudioBitRate: true,
            isVideoCompatible: { format in
                let muxers = Set(format.ffmpegRequiredMuxers)
                return muxers.isEmpty ||
                    !muxers.isDisjoint(with: ["mp4", "mov", "matroska", "ipod", "flv", "3gp", "avi", "mpegts", "mpeg"])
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
            codecCandidates: ["pcm_s24le", "pcm_s16le", "pcm_s32le"],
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
