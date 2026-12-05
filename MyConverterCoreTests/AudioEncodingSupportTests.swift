import Foundation
import Testing
@testable import MyConverterCore

@Suite("AudioEncodingSupport")
struct AudioEncodingSupportTests {
    @Test
    func coreAudioAACAutoSettingsUseTrueVBRAndSafeSampleRateNegotiation() {
        let args = FFmpegAudioEncodingSupport.buildAudioConversionArguments(
            baseArguments: ["-y", "-i", "/tmp/in.flac"],
            outputURL: URL(filePath: "/tmp/out.m4a", directoryHint: .notDirectory),
            audioCodec: "aac_at",
            sampleRate: nil,
            channels: nil,
            audioBitRateKbps: nil,
            resolvedMuxer: "ipod"
        )

        #expect(args.contains("-map_metadata"))
        #expect(value(after: "-c:a", in: args) == "aac_at")
        #expect(value(after: "-q:a", in: args) == "1")
        #expect(value(after: "-b:a", in: args) == nil)
        #expect(value(after: "-ar", in: args) == nil)
        #expect(
            value(after: "-af", in: args) ==
                "aresample=filter_type=kaiser:filter_size=64:phase_shift=10:cutoff=0.97,aformat=sample_rates=8000|11025|12000|16000|22050|24000|32000|44100|48000"
        )
        #expect(value(after: "-movflags", in: args) == "+faststart")
        #expect(args.contains("0:v:0?"))
        #expect(args.contains("-0:V?"))
        #expect(value(after: "-c:v", in: args) == "copy")
        #expect(value(after: "-disposition:v", in: args) == "attached_pic")
    }

    @Test
    func explicitBitRateAndSampleRateOverrideAutoVBRWithKaiserResampler() {
        let args = FFmpegAudioEncodingSupport.buildAudioConversionArguments(
            baseArguments: ["-y", "-i", "/tmp/in.wav"],
            outputURL: URL(filePath: "/tmp/out.mp3", directoryHint: .notDirectory),
            audioCodec: "libmp3lame",
            sampleRate: 44_100,
            channels: 2,
            audioBitRateKbps: 256,
            resolvedMuxer: "mp3"
        )

        #expect(value(after: "-c:a", in: args) == "libmp3lame")
        #expect(
            value(after: "-af", in: args) ==
                "aresample=44100:filter_type=kaiser:filter_size=64:phase_shift=10:cutoff=0.97"
        )
        #expect(value(after: "-ar", in: args) == "44100")
        #expect(value(after: "-ac", in: args) == "2")
        #expect(value(after: "-b:a", in: args) == "256k")
        #expect(value(after: "-q:a", in: args) == nil)
        #expect(value(after: "-id3v2_version", in: args) == "3")
    }

    @Test
    func lameAutoBitRateUsesV0VBRAndAttachedPicture() {
        let args = FFmpegAudioEncodingSupport.buildAudioConversionArguments(
            baseArguments: ["-y", "-i", "/tmp/in.flac"],
            outputURL: URL(filePath: "/tmp/out.mp3", directoryHint: .notDirectory),
            audioCodec: "libmp3lame",
            sampleRate: nil,
            channels: nil,
            audioBitRateKbps: nil,
            resolvedMuxer: "mp3"
        )

        #expect(value(after: "-q:a", in: args) == "0")
        #expect(
            value(after: "-af", in: args) ==
                "aresample=filter_type=kaiser:filter_size=64:phase_shift=10:cutoff=0.97,aformat=sample_rates=8000|11025|12000|16000|22050|24000|32000|44100|48000"
        )
        #expect(value(after: "-id3v2_version", in: args) == "3")
        #expect(args.contains("0:v:0?"))
    }

    @Test
    func mp3AndAC3ClampUnsupportedChannelsSampleRatesAndLowBitRateSources() {
        #expect(FFmpegAudioEncodingSupport.normalizedSampleRate(96_000, forAudioCodec: "libmp3lame") == 48_000)
        let surroundToMP3 = FFmpegAudioEncodingSupport.buildAudioConversionArguments(
            baseArguments: ["-y", "-i", "/tmp/in.mkv"],
            outputURL: URL(filePath: "/tmp/out.mp3", directoryHint: .notDirectory),
            audioCodec: "libmp3lame",
            sampleRate: nil,
            channels: nil,
            audioBitRateKbps: nil,
            resolvedMuxer: "mp3",
            sourceChannelCount: 6
        )
        #expect(value(after: "-ac", in: surroundToMP3) == "2")

        let eightChToAC3 = FFmpegAudioEncodingSupport.buildAudioConversionArguments(
            baseArguments: ["-y", "-i", "/tmp/in.mkv"],
            outputURL: URL(filePath: "/tmp/out.ac3", directoryHint: .notDirectory),
            audioCodec: "ac3",
            sampleRate: nil,
            channels: nil,
            audioBitRateKbps: nil,
            resolvedMuxer: "ac3",
            sourceChannelCount: 8
        )
        #expect(value(after: "-ac", in: eightChToAC3) == "6")

        let voiceMemoToMP3 = FFmpegAudioEncodingSupport.buildAudioConversionArguments(
            baseArguments: ["-y", "-i", "/tmp/voice.m4a"],
            outputURL: URL(filePath: "/tmp/voice.mp3", directoryHint: .notDirectory),
            audioCodec: "libmp3lame",
            sampleRate: nil,
            channels: nil,
            audioBitRateKbps: nil,
            resolvedMuxer: "mp3",
            sourceChannelCount: 1,
            sourceAudioBitRateKbps: 64,
            sourceAudioCodec: "aac"
        )
        #expect(value(after: "-b:a", in: voiceMemoToMP3) == "80k")
        #expect(value(after: "-q:a", in: voiceMemoToMP3) == nil)
    }

    @Test(arguments: ["wav", "adts", "caf", "ogg", "opus"])
    func audioOnlyMuxersDisableAttachedPictureWhilePreservingMetadata(muxer: String) {
        let args = FFmpegAudioEncodingSupport.buildAudioConversionArguments(
            baseArguments: ["-y", "-i", "/tmp/in.mp3"],
            outputURL: URL(filePath: "/tmp/out.\(muxer)", directoryHint: .notDirectory),
            audioCodec: "pcm_s24le",
            sampleRate: nil,
            channels: nil,
            audioBitRateKbps: nil,
            resolvedMuxer: muxer
        )
        #expect(args.contains("-vn"), "Expected -vn for muxer \(muxer)")
        #expect(!args.contains("0:v:0?"), "Unexpected video map for muxer \(muxer)")
        #expect(value(after: "-map_metadata", in: args) == "0")
    }

    @Test
    func attachedPictureFallbackDisablesVideoMapping() {
        let retryFallbackArgs = FFmpegAudioEncodingSupport.buildAudioConversionArguments(
            baseArguments: ["-y", "-i", "/tmp/in.mka"],
            outputURL: URL(filePath: "/tmp/out.m4a", directoryHint: .notDirectory),
            audioCodec: "aac_at",
            sampleRate: nil,
            channels: nil,
            audioBitRateKbps: nil,
            resolvedMuxer: "ipod",
            includeAttachedPicture: false
        )
        #expect(retryFallbackArgs.contains("-vn"))
        #expect(!retryFallbackArgs.contains("0:v:0?"))
        #expect(value(after: "-movflags", in: retryFallbackArgs) == "+faststart")
    }

    @Test
    func aiffEnablesID3v2AndAttachedPicture() {
        let args = FFmpegAudioEncodingSupport.buildAudioConversionArguments(
            baseArguments: ["-y", "-i", "/tmp/in.flac"],
            outputURL: URL(filePath: "/tmp/out.aiff", directoryHint: .notDirectory),
            audioCodec: "pcm_s24be",
            sampleRate: nil,
            channels: nil,
            audioBitRateKbps: nil,
            resolvedMuxer: "aiff"
        )

        #expect(value(after: "-write_id3v2", in: args) == "1")
        #expect(args.contains("0:v:0?"))
        #expect(value(after: "-disposition:v", in: args) == "attached_pic")
    }

    @Test
    func normalizedSampleRateClampsUnsupportedRatesPerCodec() {
        #expect(FFmpegAudioEncodingSupport.normalizedSampleRate(44_100, forAudioCodec: "libopus") == 48_000)
        #expect(FFmpegAudioEncodingSupport.normalizedSampleRate(24_000, forAudioCodec: "libopus") == 24_000)
        #expect(FFmpegAudioEncodingSupport.normalizedSampleRate(16_000, forAudioCodec: "ac3") == 48_000)
        #expect(FFmpegAudioEncodingSupport.normalizedSampleRate(44_100, forAudioCodec: "ac3") == 44_100)
        #expect(FFmpegAudioEncodingSupport.normalizedSampleRate(96_000, forAudioCodec: "aac_at") == 48_000)
        #expect(FFmpegAudioEncodingSupport.normalizedSampleRate(44_100, forAudioCodec: "aac_at") == 44_100)
        #expect(FFmpegAudioEncodingSupport.defaultQualityArguments(forAudioCodec: "libvorbis") == ["-q:a", "8"])
        #expect(
            FFmpegAudioEncodingSupport.defaultQualityArguments(forAudioCodec: "libopus", channelCount: 1) ==
                ["-vbr", "on", "-compression_level", "10", "-b:a", "160k"]
        )
        #expect(
            FFmpegAudioEncodingSupport.defaultQualityArguments(forAudioCodec: "libopus") ==
                ["-vbr", "on", "-compression_level", "10", "-b:a", "256k"]
        )
        #expect(
            FFmpegAudioEncodingSupport.defaultQualityArguments(forAudioCodec: "libopus", channelCount: 6) ==
                ["-vbr", "on", "-compression_level", "10", "-b:a", "448k"]
        )
        #expect(
            FFmpegAudioEncodingSupport.defaultQualityArguments(forAudioCodec: "libopus", channelCount: 8) ==
                ["-vbr", "on", "-compression_level", "10", "-b:a", "512k"]
        )
        #expect(FFmpegAudioEncodingSupport.defaultQualityArguments(forAudioCodec: "aac", channelCount: 1) == ["-b:a", "192k"])
        #expect(FFmpegAudioEncodingSupport.defaultQualityArguments(forAudioCodec: "aac") == ["-b:a", "320k"])
        #expect(FFmpegAudioEncodingSupport.defaultQualityArguments(forAudioCodec: "aac", channelCount: 6) == ["-b:a", "512k"])
        #expect(FFmpegAudioEncodingSupport.defaultQualityArguments(forAudioCodec: "ac3") == ["-b:a", "384k"])
        #expect(FFmpegAudioEncodingSupport.defaultQualityArguments(forAudioCodec: "ac3", channelCount: 6) == ["-b:a", "640k"])
    }

    @Test
    func sixteenBitPCMEnablesTriangularDithering() {
        let noResampleArgs = FFmpegAudioEncodingSupport.buildAudioConversionArguments(
            baseArguments: ["-y", "-i", "/tmp/in.flac"],
            outputURL: URL(filePath: "/tmp/out.wav", directoryHint: .notDirectory),
            audioCodec: "pcm_s16le",
            sampleRate: nil,
            channels: nil,
            audioBitRateKbps: nil,
            resolvedMuxer: "wav"
        )
        #expect(value(after: "-af", in: noResampleArgs) == "aresample=dither_method=triangular")

        let resampledArgs = FFmpegAudioEncodingSupport.buildAudioConversionArguments(
            baseArguments: ["-y", "-i", "/tmp/in.flac"],
            outputURL: URL(filePath: "/tmp/out.wav", directoryHint: .notDirectory),
            audioCodec: "pcm_s16le",
            sampleRate: 44_100,
            channels: nil,
            audioBitRateKbps: nil,
            resolvedMuxer: "wav"
        )
        #expect(
            value(after: "-af", in: resampledArgs) ==
                "aresample=44100:filter_type=kaiser:filter_size=64:phase_shift=10:cutoff=0.97:dither_method=triangular"
        )

        let alreadySixteenBitArgs = FFmpegAudioEncodingSupport.buildAudioConversionArguments(
            baseArguments: ["-y", "-i", "/tmp/in16.wav"],
            outputURL: URL(filePath: "/tmp/out.aiff", directoryHint: .notDirectory),
            audioCodec: "pcm_s16be",
            sampleRate: nil,
            channels: nil,
            audioBitRateKbps: nil,
            resolvedMuxer: "aiff",
            sourceSampleFormat: "s16"
        )
        #expect(value(after: "-af", in: alreadySixteenBitArgs) == nil)
    }

    @Test
    func audioStreamCopyCompatibilityAndCleanCopyArguments() {
        #expect(FFmpegAudioEncodingSupport.canStreamCopyAudio(sourceCodec: "aac", toMuxer: "ipod"))
        #expect(FFmpegAudioEncodingSupport.canStreamCopyAudio(sourceCodec: "flac", toMuxer: "flac"))
        #expect(FFmpegAudioEncodingSupport.canStreamCopyAudio(sourceCodec: "opus", toMuxer: "opus"))
        #expect(FFmpegAudioEncodingSupport.canStreamCopyAudio(sourceCodec: "pcm_s24le", toMuxer: "wav"))
        #expect(!FFmpegAudioEncodingSupport.canStreamCopyAudio(sourceCodec: "pcm_s24be", toMuxer: "wav"))
        #expect(!FFmpegAudioEncodingSupport.canStreamCopyAudio(sourceCodec: "flac", toMuxer: "mp3"))

        let copyArgs = FFmpegAudioEncodingSupport.buildAudioConversionArguments(
            baseArguments: ["-y", "-i", "/tmp/in.mp4"],
            outputURL: URL(filePath: "/tmp/out.m4a", directoryHint: .notDirectory),
            audioCodec: "copy",
            sampleRate: 48_000,
            channels: 2,
            audioBitRateKbps: 256,
            resolvedMuxer: "ipod"
        )
        #expect(value(after: "-c:a", in: copyArgs) == "copy")
        #expect(value(after: "-af", in: copyArgs) == nil)
        #expect(value(after: "-ar", in: copyArgs) == nil)
        #expect(value(after: "-ac", in: copyArgs) == nil)
        #expect(value(after: "-b:a", in: copyArgs) == nil)
        #expect(value(after: "-q:a", in: copyArgs) == nil)
        #expect(value(after: "-movflags", in: copyArgs) == "+faststart")
    }

    @Test
    func prioritizedPCMCodecsMatchLosslessSourceBitDepthWithoutUpscaling16Bit() {
        let wavCandidates = ["pcm_s24le", "pcm_s16le", "pcm_s32le"]
        #expect(
            FFmpegAudioEncodingSupport.prioritizedPCMCodecs(
                from: wavCandidates,
                sourceAudioCodec: "flac",
                sourceSampleFormat: "s16"
            ) == ["pcm_s16le", "pcm_s24le", "pcm_s32le"]
        )
        #expect(
            FFmpegAudioEncodingSupport.prioritizedPCMCodecs(
                from: wavCandidates,
                sourceAudioCodec: "flac",
                sourceSampleFormat: "s24"
            ) == ["pcm_s24le", "pcm_s16le", "pcm_s32le"]
        )
        #expect(
            FFmpegAudioEncodingSupport.prioritizedPCMCodecs(
                from: wavCandidates,
                sourceAudioCodec: "flac",
                sourceSampleFormat: "s32"
            ) == ["pcm_s32le", "pcm_s24le", "pcm_s16le"]
        )
        // Lossy sources decode as fltp; keep default 24-bit preference rather than inflating to 32-bit.
        #expect(
            FFmpegAudioEncodingSupport.prioritizedPCMCodecs(
                from: wavCandidates,
                sourceAudioCodec: "aac",
                sourceSampleFormat: "fltp"
            ) == wavCandidates
        )
        #expect(
            FFmpegAudioEncodingSupport.prioritizedPCMCodecs(
                from: ["pcm_s24le", "pcm_s16le", "pcm_s32le", "pcm_f32le"],
                sourceAudioCodec: "pcm_f32le",
                sourceSampleFormat: "flt"
            ) == ["pcm_f32le", "pcm_s24le", "pcm_s16le", "pcm_s32le"]
        )
        #expect(FFmpegAudioEncodingSupport.isLosslessAudioCodec("flac"))
        #expect(FFmpegAudioEncodingSupport.isLosslessAudioCodec("truehd"))
        #expect(FFmpegAudioEncodingSupport.isLosslessAudioCodec("pcm_s24le"))
        #expect(!FFmpegAudioEncodingSupport.isLosslessAudioCodec("aac"))
    }

    @Test
    func audioBitRateAndCodecConstraintsClampAC3OpusVorbisNativeAACAndEAC3() {
        #expect(FFmpegAudioEncodingSupport.clampedAudioBitRateKbps(100, forAudioCodec: "ac3") == 112)
        #expect(FFmpegAudioEncodingSupport.clampedAudioBitRateKbps(700, forAudioCodec: "ac3") == 640)
        #expect(FFmpegAudioEncodingSupport.clampedAudioBitRateKbps(24, forAudioCodec: "ac3") == 32)
        #expect(FFmpegAudioEncodingSupport.clampedAudioBitRateKbps(320, forAudioCodec: "libopus", channelCount: 1) == 256)
        #expect(FFmpegAudioEncodingSupport.clampedAudioBitRateKbps(320, forAudioCodec: "libopus", channelCount: 2) == 320)
        #expect(FFmpegAudioEncodingSupport.clampedAudioBitRateKbps(320, forAudioCodec: "libvorbis", channelCount: 1, sampleRate: 16_000) == 96)
        #expect(FFmpegAudioEncodingSupport.clampedAudioBitRateKbps(320, forAudioCodec: "libvorbis", channelCount: 1, sampleRate: 32_000) == 160)
        #expect(FFmpegAudioEncodingSupport.clampedAudioBitRateKbps(320, forAudioCodec: "libvorbis", channelCount: 1, sampleRate: 48_000) == 224)

        #expect(FFmpegAudioEncodingSupport.normalizedSampleRate(192_000, forAudioCodec: "aac") == 96_000)
        #expect(FFmpegAudioEncodingSupport.normalizedSampleRate(96_000, forAudioCodec: "aac") == 96_000)

        let eightChToEAC3 = FFmpegAudioEncodingSupport.buildAudioConversionArguments(
            baseArguments: ["-y", "-i", "/tmp/in.mkv"],
            outputURL: URL(filePath: "/tmp/out.eac3", directoryHint: .notDirectory),
            audioCodec: "eac3",
            sampleRate: nil,
            channels: nil,
            audioBitRateKbps: nil,
            resolvedMuxer: "eac3",
            sourceChannelCount: 8
        )
        #expect(value(after: "-ac", in: eightChToEAC3) == "6")

        #expect(!FFmpegAudioEncodingSupport.canStreamCopyAudio(sourceCodec: "aac", toMuxer: "caf"))
        #expect(!FFmpegAudioEncodingSupport.canStreamCopyAudio(sourceCodec: "opus", toMuxer: "caf"))
        #expect(FFmpegAudioEncodingSupport.canStreamCopyAudio(sourceCodec: "alac", toMuxer: "caf"))
        #expect(!FFmpegAudioEncodingSupport.canStreamCopyAudio(sourceCodec: "pcm_s8", toMuxer: "wav"))
        #expect(!FFmpegAudioEncodingSupport.canStreamCopyAudio(sourceCodec: "pcm_s16le_planar", toMuxer: "wav"))
        #expect(FFmpegAudioEncodingSupport.canStreamCopyAudio(sourceCodec: "pcm_u8", toMuxer: "wav"))
        #expect(FFmpegAudioEncodingSupport.canStreamCopyAudio(sourceCodec: "pcm_s16be", toMuxer: "aiff"))
    }

    @Test
    func ffmpegExecutionBudgetComputesPerWorkerThreadsOnlyWhenParallel() {
        #expect(FFmpegExecutionBudget.recommendedThreadsPerWorker(activeWorkers: 1, processorCount: 10, isMacOS: true) == nil)
        #expect(FFmpegExecutionBudget.recommendedThreadsPerWorker(activeWorkers: 2, processorCount: 10, isMacOS: true) == 5)
        #expect(FFmpegExecutionBudget.recommendedThreadsPerWorker(activeWorkers: 4, processorCount: 10, isMacOS: true) == 3)
        #expect(FFmpegExecutionBudget.recommendedThreadsPerWorker(activeWorkers: 6, processorCount: 4, isMacOS: true) == 1)
        // On iOS/iPadOS, in-process FFmpeg-iOS is globally serialized so it must never be throttled to 1 core.
        #expect(FFmpegExecutionBudget.recommendedThreadsPerWorker(activeWorkers: 8, processorCount: 10, isMacOS: false) == nil)
        #expect(FFmpegExecutionBudget.recommendedThreadsPerWorker(activeWorkers: 6, processorCount: 6, isMacOS: false) == nil)
        #expect(FFmpegExecutionBudget.svtAV1Params(base: "tune=0", threadCount: nil) == "tune=0")
        #expect(FFmpegExecutionBudget.svtAV1Params(base: "tune=0", threadCount: 3) == "tune=0:lp=3")

        let parallelAudioArgs = FFmpegAudioEncodingSupport.buildAudioConversionArguments(
            baseArguments: ["-y", "-threads", "2", "-i", "/tmp/in.flac"],
            outputURL: URL(filePath: "/tmp/out.mp3", directoryHint: .notDirectory),
            audioCodec: "libmp3lame",
            sampleRate: nil,
            channels: nil,
            audioBitRateKbps: nil,
            resolvedMuxer: "mp3",
            outputThreadArguments: ["-threads", "2"]
        )
        let inputIndex = parallelAudioArgs.firstIndex(of: "-i") ?? -1
        let outputThreadsIndices = parallelAudioArgs.indices.filter { parallelAudioArgs[$0] == "-threads" }
        #expect(outputThreadsIndices.count == 2)
        #expect(outputThreadsIndices.last ?? -1 > inputIndex)
    }

    @Test
    func lowSampleRateSourceClampsCoreAudioAACAndVorbisBitRates() {
        // Explicit 256k requested on an 8 kHz stereo source with Original sample rate must clamp to 48k for aac_at.
        let explicitLowRateArgs = FFmpegAudioEncodingSupport.buildAudioConversionArguments(
            baseArguments: ["-y", "-i", "/tmp/voice8k.wav"],
            outputURL: URL(filePath: "/tmp/out.m4a", directoryHint: .notDirectory),
            audioCodec: "aac_at",
            sampleRate: nil,
            channels: nil,
            audioBitRateKbps: 256,
            resolvedMuxer: "ipod",
            sourceChannelCount: 2,
            sourceSampleRate: 8_000
        )
        #expect(value(after: "-b:a", in: explicitLowRateArgs) == "48k")

        // Auto bitrate on a low-bitrate 8 kHz stereo lossy source must also clamp to 48k (not 96k floor).
        let autoLowRateArgs = FFmpegAudioEncodingSupport.buildAudioConversionArguments(
            baseArguments: ["-y", "-i", "/tmp/voice8k.mp3"],
            outputURL: URL(filePath: "/tmp/out.m4a", directoryHint: .notDirectory),
            audioCodec: "aac_at",
            sampleRate: nil,
            channels: nil,
            audioBitRateKbps: nil,
            resolvedMuxer: "ipod",
            sourceChannelCount: 2,
            sourceSampleRate: 8_000,
            sourceAudioBitRateKbps: 48,
            sourceAudioCodec: "mp3"
        )
        #expect(value(after: "-b:a", in: autoLowRateArgs) == "48k")
    }

    private func value(after flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else {
            return nil
        }
        return arguments[index + 1]
    }
}
