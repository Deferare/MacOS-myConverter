import Foundation

extension FFmpegArgumentBuilder {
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

        return sampleRate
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
        audioBitRateKbps: Int?
    ) {
        if let audioCodec {
            args.append(contentsOf: ["-c:a", audioCodec])
        }

        if let effectiveSampleRate = normalizedSampleRate(sampleRate, forAudioCodec: audioCodec) {
            args.append(contentsOf: ["-ar", "\(effectiveSampleRate)"])
        }

        if let channels, channels > 0 {
            args.append(contentsOf: ["-ac", "\(channels)"])
        }

        if let audioBitRateKbps, audioBitRateKbps > 0 {
            args.append(contentsOf: ["-b:a", "\(audioBitRateKbps)k"])
        }
    }

    nonisolated static func makeBaseArguments(inputURL: URL) -> [String] {
        // Do not pass `-nostdin`: ProcessCommandRunner already binds stdin to /dev/null on macOS,
        // iOS embedded cancellation writes "q\n" to stdin, and `-nostdin` causes FFmpeg 7.1's
        // scheduler (`sch_wait`) to sleep indefinitely instead of polling `received_sigterm`.
        [
            "-y",
            "-progress", "pipe:1",
            "-nostats",
            "-i", inputURL.path
        ]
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
