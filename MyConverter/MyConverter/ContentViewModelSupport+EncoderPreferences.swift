import Foundation

extension ContentViewModelSupport {
    private static func firstPreferredOption<Option: Equatable>(
        in options: [Option],
        preferredOrder: [Option]
    ) -> Option? {
        guard !options.isEmpty else { return nil }
        return preferredOrder.first(where: options.contains) ?? options.first
    }

    private static func preferredAudioOutputEncoderOrder(for format: AudioFormatOption) -> [AudioEncoderOption] {
        switch format.fileExtension.lowercased() {
        case "m4a":
            return [.auto, .aac, .alac, .mp3]
        case "aac":
            return [.auto, .aac, .mp3]
        case "mp3":
            return [.auto, .mp3, .aac]
        case "caf":
            return [.auto, .pcm, .alac, .mp3]
        case "wav", "aiff", "aif":
            return [.auto, .pcm, .aac, .mp3]
        case "flac":
            return [.auto, .flac, .alac, .aac, .mp3]
        case "opus":
            return [.auto, .opus, .aac, .mp3]
        case "ogg", "oga":
            return [.auto, .opus, .vorbis, .flac]
        default:
            return [.auto, .aac, .alac, .mp3]
        }
    }

    static func preferredVideoEncoder(from options: [VideoEncoderOption]) -> VideoEncoderOption? {
        firstPreferredOption(in: options, preferredOrder: [.auto, .h264GPU, .h264CPU])
    }

    static func preferredAudioEncoder(from options: [AudioEncoderOption]) -> AudioEncoderOption? {
        firstPreferredOption(in: options, preferredOrder: [.auto, .aac])
    }

    static func preferredAudioOutputEncoder(
        for format: AudioFormatOption,
        from options: [AudioEncoderOption]
    ) -> AudioEncoderOption? {
        firstPreferredOption(
            in: options,
            preferredOrder: preferredAudioOutputEncoderOrder(for: format)
        )
    }
}
