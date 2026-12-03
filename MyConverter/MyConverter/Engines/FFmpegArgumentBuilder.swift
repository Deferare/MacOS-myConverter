import Foundation

enum FFmpegArgumentBuilder {}

// MARK: - Core

extension FFmpegArgumentBuilder {
    nonisolated static func normalizedSampleRate(
        _ sampleRate: Int?,
        forAudioCodec audioCodec: String?
    ) -> Int? {
        FFmpegAudioEncodingSupport.normalizedSampleRate(
            sampleRate,
            forAudioCodec: audioCodec
        )
    }

    nonisolated static func resolveMuxer(
        preferred: String?,
        required: [String],
        availableMuxers: Set<String>?
    ) -> String? {
        guard let availableMuxers else {
            return preferred
        }
        if let preferred, availableMuxers.contains(preferred) {
            return preferred
        }
        return required.first(where: { availableMuxers.contains($0) }) ?? preferred
    }

    nonisolated static func appendSharedAudioEncodingArguments(
        _ args: inout [String],
        audioCodec: String?,
        sampleRate: Int?,
        channels: Int?,
        audioBitRateKbps: Int?,
        sourceChannelCount: Int? = nil,
        sourceSampleFormat: String? = nil,
        sourceSampleRate: Int? = nil,
        sourceAudioBitRateKbps: Double? = nil,
        sourceAudioCodec: String? = nil
    ) {
        FFmpegAudioEncodingSupport.appendSharedAudioEncodingArguments(
            &args,
            audioCodec: audioCodec,
            sampleRate: sampleRate,
            channels: channels,
            audioBitRateKbps: audioBitRateKbps,
            sourceChannelCount: sourceChannelCount,
            sourceSampleFormat: sourceSampleFormat,
            sourceSampleRate: sourceSampleRate,
            sourceAudioBitRateKbps: sourceAudioBitRateKbps,
            sourceAudioCodec: sourceAudioCodec
        )
    }

    nonisolated static func makeBaseArguments(
        inputURL: URL,
        useHardwareDecode: Bool = false
    ) -> [String] {
        // Do not pass `-nostdin`: ProcessCommandRunner already binds stdin to /dev/null on macOS,
        // iOS embedded cancellation writes "q\n" to stdin, and `-nostdin` causes FFmpeg 7.1's
        // scheduler (`sch_wait`) to sleep indefinitely instead of polling `received_sigterm`.
        var args = [
            "-y",
            "-progress", "pipe:1",
            "-nostats"
        ]
        args.append(contentsOf: FFmpegExecutionBudget.threadArguments)
        if useHardwareDecode {
            args.append(contentsOf: ["-hwaccel", "videotoolbox"])
        }
        args.append(contentsOf: ["-i", inputURL.path(percentEncoded: false)])
        return args
    }

    nonisolated static func appendMuxerAndOutputArguments(
        _ args: inout [String],
        preferredMuxer: String?,
        outputURL: URL
    ) {
        if let preferredMuxer {
            args.append(contentsOf: ["-f", preferredMuxer])
        }
        args.append(outputURL.path(percentEncoded: false))
    }
}

// MARK: - Audio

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
        sourceSampleFormat: String? = nil,
        sourceSampleRate: Int? = nil,
        sourceAudioBitRateKbps: Double? = nil,
        sourceAudioCodec: String? = nil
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
            sourceSampleFormat: sourceSampleFormat,
            sourceSampleRate: sourceSampleRate,
            sourceAudioBitRateKbps: sourceAudioBitRateKbps,
            sourceAudioCodec: sourceAudioCodec
        )
    }
}
