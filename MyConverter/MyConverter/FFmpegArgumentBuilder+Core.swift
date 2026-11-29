import Foundation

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
        sourceSampleFormat: String? = nil
    ) {
        FFmpegAudioEncodingSupport.appendSharedAudioEncodingArguments(
            &args,
            audioCodec: audioCodec,
            sampleRate: sampleRate,
            channels: channels,
            audioBitRateKbps: audioBitRateKbps,
            sourceChannelCount: sourceChannelCount,
            sourceSampleFormat: sourceSampleFormat
        )
    }

    nonisolated static func makeBaseArguments(inputURL: URL) -> [String] {
        // Do not pass `-nostdin`: ProcessCommandRunner already binds stdin to /dev/null on macOS,
        // iOS embedded cancellation writes "q\n" to stdin, and `-nostdin` causes FFmpeg 7.1's
        // scheduler (`sch_wait`) to sleep indefinitely instead of polling `received_sigterm`.
        var args = [
            "-y",
            "-progress", "pipe:1",
            "-nostats"
        ]
        args.append(contentsOf: FFmpegExecutionBudget.threadArguments)
        args.append(contentsOf: ["-i", inputURL.path])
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
        args.append(outputURL.path)
    }
}
