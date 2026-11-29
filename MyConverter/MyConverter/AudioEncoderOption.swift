enum AudioEncoderOption: String, CaseIterable, Identifiable, Sendable {
    case auto = "Auto"
    case remux = "Remux(Lossless)"
    case aac = "AAC"
    case alac = "ALAC"
    case opus = "Opus"
    case vorbis = "Vorbis"
    case mp3 = "MP3"
    case ac3 = "AC-3"
    case flac = "FLAC"
    case pcm = "PCM"

    nonisolated var id: String { rawValue }

    nonisolated var isStreamCopy: Bool {
        self == .remux
    }

    nonisolated var codecCandidates: [String] {
        profile.codecCandidates
    }

    nonisolated func codecCandidates(for format: AudioFormatOption) -> [String] {
        if self == .pcm,
           format.preferredFFmpegMuxer == "aiff" || format.ffmpegRequiredMuxers.contains("aiff") {
            return ["pcm_s24be", "pcm_s16be", "pcm_s32be"]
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
