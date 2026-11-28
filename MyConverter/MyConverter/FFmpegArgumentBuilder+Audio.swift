import Foundation

extension FFmpegArgumentBuilder {
    nonisolated static func makeAudioArguments(
        inputURL: URL,
        outputURL: URL,
        settings: AudioOutputSettings,
        audioCodec: String?,
        availableMuxers: Set<String>? = nil
    ) -> [String] {
        var args = makeBaseArguments(inputURL: inputURL)
        args.append(contentsOf: ["-vn", "-sn", "-map", "0:a:0"])

        appendSharedAudioEncodingArguments(
            &args,
            audioCodec: audioCodec,
            sampleRate: settings.sampleRate,
            channels: settings.audioChannels,
            audioBitRateKbps: settings.audioBitRateKbps
        )

        let resolvedMuxer = resolveMuxer(
            preferred: settings.containerFormat.preferredFFmpegMuxer,
            required: settings.containerFormat.ffmpegRequiredMuxers,
            availableMuxers: availableMuxers
        )
        appendMuxerAndOutputArguments(
            &args,
            preferredMuxer: resolvedMuxer,
            outputURL: outputURL
        )

        return args
    }
}
