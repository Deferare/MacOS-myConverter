import Foundation

extension FFmpegArgumentBuilder {
    nonisolated static func canMapAttachedPicture(
        for settings: AudioOutputSettings,
        availableMuxers: Set<String>? = nil
    ) -> Bool {
        let resolvedMuxer = resolveMuxer(
            preferred: settings.containerFormat.preferredFFmpegMuxer,
            required: settings.containerFormat.ffmpegRequiredMuxers,
            availableMuxers: availableMuxers
        )
        return FFmpegAudioEncodingSupport.muxerSupportsAttachedPicture(resolvedMuxer)
    }

    nonisolated static func makeAudioArguments(
        inputURL: URL,
        outputURL: URL,
        settings: AudioOutputSettings,
        audioCodec: String?,
        availableMuxers: Set<String>? = nil,
        includeAttachedPicture: Bool = true,
        sourceChannelCount: Int? = nil,
        sourceSampleFormat: String? = nil
    ) -> [String] {
        let resolvedMuxer = resolveMuxer(
            preferred: settings.containerFormat.preferredFFmpegMuxer,
            required: settings.containerFormat.ffmpegRequiredMuxers,
            availableMuxers: availableMuxers
        )
        return FFmpegAudioEncodingSupport.buildAudioConversionArguments(
            baseArguments: makeBaseArguments(inputURL: inputURL),
            outputURL: outputURL,
            audioCodec: audioCodec,
            sampleRate: settings.sampleRate,
            channels: settings.audioChannels,
            audioBitRateKbps: settings.audioBitRateKbps,
            resolvedMuxer: resolvedMuxer,
            includeAttachedPicture: includeAttachedPicture,
            sourceChannelCount: sourceChannelCount,
            sourceSampleFormat: sourceSampleFormat
        )
    }
}
