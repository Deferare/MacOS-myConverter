import Foundation
import XCTest
@testable import MyConverterCore

final class AudioEncodingSupportTests: XCTestCase {
    func testCoreAudioAACAutoSettingsUseTrueVBRAndSafeSampleRateNegotiation() {
        let args = FFmpegAudioEncodingSupport.buildAudioConversionArguments(
            baseArguments: ["-y", "-i", "/tmp/in.flac"],
            outputURL: URL(fileURLWithPath: "/tmp/out.m4a"),
            audioCodec: "aac_at",
            sampleRate: nil,
            channels: nil,
            audioBitRateKbps: nil,
            resolvedMuxer: "ipod"
        )

        XCTAssertTrue(args.contains("-map_metadata"))
        XCTAssertEqual(value(after: "-c:a", in: args), "aac_at")
        XCTAssertEqual(value(after: "-q:a", in: args), "1")
        XCTAssertNil(value(after: "-b:a", in: args))
        XCTAssertNil(value(after: "-ar", in: args))
        XCTAssertEqual(
            value(after: "-af", in: args),
            "aresample=filter_type=kaiser:filter_size=64:phase_shift=10:cutoff=0.97,aformat=sample_rates=8000|11025|12000|16000|22050|24000|32000|44100|48000"
        )
        XCTAssertEqual(value(after: "-movflags", in: args), "+faststart")
        XCTAssertTrue(args.contains("0:v:0?"))
        XCTAssertTrue(args.contains("-0:V?"))
        XCTAssertEqual(value(after: "-c:v", in: args), "copy")
        XCTAssertEqual(value(after: "-disposition:v", in: args), "attached_pic")
    }

    func testExplicitBitRateAndSampleRateOverrideAutoVBRWithKaiserResampler() {
        let args = FFmpegAudioEncodingSupport.buildAudioConversionArguments(
            baseArguments: ["-y", "-i", "/tmp/in.wav"],
            outputURL: URL(fileURLWithPath: "/tmp/out.mp3"),
            audioCodec: "libmp3lame",
            sampleRate: 44_100,
            channels: 2,
            audioBitRateKbps: 256,
            resolvedMuxer: "mp3"
        )

        XCTAssertEqual(value(after: "-c:a", in: args), "libmp3lame")
        XCTAssertEqual(
            value(after: "-af", in: args),
            "aresample=44100:filter_type=kaiser:filter_size=64:phase_shift=10:cutoff=0.97"
        )
        XCTAssertEqual(value(after: "-ar", in: args), "44100")
        XCTAssertEqual(value(after: "-ac", in: args), "2")
        XCTAssertEqual(value(after: "-b:a", in: args), "256k")
        XCTAssertNil(value(after: "-q:a", in: args))
        XCTAssertEqual(value(after: "-id3v2_version", in: args), "3")
    }

    func testLameAutoBitRateUsesV2VBRAndAttachedPicture() {
        let args = FFmpegAudioEncodingSupport.buildAudioConversionArguments(
            baseArguments: ["-y", "-i", "/tmp/in.flac"],
            outputURL: URL(fileURLWithPath: "/tmp/out.mp3"),
            audioCodec: "libmp3lame",
            sampleRate: nil,
            channels: nil,
            audioBitRateKbps: nil,
            resolvedMuxer: "mp3"
        )

        XCTAssertEqual(value(after: "-q:a", in: args), "0")
        XCTAssertNil(value(after: "-af", in: args))
        XCTAssertEqual(value(after: "-id3v2_version", in: args), "3")
        XCTAssertTrue(args.contains("0:v:0?"))
    }

    func testAudioOnlyMuxersAndFallbackDisableAttachedPictureWhilePreservingMetadata() {
        for muxer in ["wav", "adts", "caf", "ogg", "opus"] {
            let args = FFmpegAudioEncodingSupport.buildAudioConversionArguments(
                baseArguments: ["-y", "-i", "/tmp/in.mp3"],
                outputURL: URL(fileURLWithPath: "/tmp/out.\(muxer)"),
                audioCodec: "pcm_s24le",
                sampleRate: nil,
                channels: nil,
                audioBitRateKbps: nil,
                resolvedMuxer: muxer
            )
            XCTAssertTrue(args.contains("-vn"), "Expected -vn for muxer \(muxer)")
            XCTAssertFalse(args.contains("0:v:0?"), "Unexpected video map for muxer \(muxer)")
            XCTAssertEqual(value(after: "-map_metadata", in: args), "0")
        }

        let retryFallbackArgs = FFmpegAudioEncodingSupport.buildAudioConversionArguments(
            baseArguments: ["-y", "-i", "/tmp/in.mka"],
            outputURL: URL(fileURLWithPath: "/tmp/out.m4a"),
            audioCodec: "aac_at",
            sampleRate: nil,
            channels: nil,
            audioBitRateKbps: nil,
            resolvedMuxer: "ipod",
            includeAttachedPicture: false
        )
        XCTAssertTrue(retryFallbackArgs.contains("-vn"))
        XCTAssertFalse(retryFallbackArgs.contains("0:v:0?"))
        XCTAssertEqual(value(after: "-movflags", in: retryFallbackArgs), "+faststart")
    }

    func testAIFFEnablesID3v2AndAttachedPicture() {
        let args = FFmpegAudioEncodingSupport.buildAudioConversionArguments(
            baseArguments: ["-y", "-i", "/tmp/in.flac"],
            outputURL: URL(fileURLWithPath: "/tmp/out.aiff"),
            audioCodec: "pcm_s24be",
            sampleRate: nil,
            channels: nil,
            audioBitRateKbps: nil,
            resolvedMuxer: "aiff"
        )

        XCTAssertEqual(value(after: "-write_id3v2", in: args), "1")
        XCTAssertTrue(args.contains("0:v:0?"))
        XCTAssertEqual(value(after: "-disposition:v", in: args), "attached_pic")
    }

    func testNormalizedSampleRateClampsUnsupportedRatesPerCodec() {
        XCTAssertEqual(FFmpegAudioEncodingSupport.normalizedSampleRate(44_100, forAudioCodec: "libopus"), 48_000)
        XCTAssertEqual(FFmpegAudioEncodingSupport.normalizedSampleRate(24_000, forAudioCodec: "libopus"), 24_000)
        XCTAssertEqual(FFmpegAudioEncodingSupport.normalizedSampleRate(16_000, forAudioCodec: "ac3"), 48_000)
        XCTAssertEqual(FFmpegAudioEncodingSupport.normalizedSampleRate(44_100, forAudioCodec: "ac3"), 44_100)
        XCTAssertEqual(FFmpegAudioEncodingSupport.normalizedSampleRate(96_000, forAudioCodec: "aac_at"), 48_000)
        XCTAssertEqual(FFmpegAudioEncodingSupport.normalizedSampleRate(44_100, forAudioCodec: "aac_at"), 44_100)
        XCTAssertEqual(FFmpegAudioEncodingSupport.defaultQualityArguments(forAudioCodec: "libvorbis"), ["-q:a", "7"])
        XCTAssertEqual(
            FFmpegAudioEncodingSupport.defaultQualityArguments(forAudioCodec: "libopus"),
            ["-vbr", "on", "-compression_level", "10", "-b:a", "192k"]
        )
        XCTAssertEqual(
            FFmpegAudioEncodingSupport.defaultQualityArguments(forAudioCodec: "libopus", channelCount: 6),
            ["-vbr", "on", "-compression_level", "10", "-b:a", "384k"]
        )
        XCTAssertEqual(FFmpegAudioEncodingSupport.defaultQualityArguments(forAudioCodec: "aac"), ["-b:a", "256k"])
        XCTAssertEqual(FFmpegAudioEncodingSupport.defaultQualityArguments(forAudioCodec: "aac", channelCount: 6), ["-b:a", "512k"])
        XCTAssertEqual(FFmpegAudioEncodingSupport.defaultQualityArguments(forAudioCodec: "ac3"), ["-b:a", "384k"])
        XCTAssertEqual(FFmpegAudioEncodingSupport.defaultQualityArguments(forAudioCodec: "ac3", channelCount: 6), ["-b:a", "640k"])
    }

    func testSixteenBitPCMEnablesTriangularDithering() {
        let noResampleArgs = FFmpegAudioEncodingSupport.buildAudioConversionArguments(
            baseArguments: ["-y", "-i", "/tmp/in.flac"],
            outputURL: URL(fileURLWithPath: "/tmp/out.wav"),
            audioCodec: "pcm_s16le",
            sampleRate: nil,
            channels: nil,
            audioBitRateKbps: nil,
            resolvedMuxer: "wav"
        )
        XCTAssertEqual(value(after: "-af", in: noResampleArgs), "aresample=dither_method=triangular")

        let resampledArgs = FFmpegAudioEncodingSupport.buildAudioConversionArguments(
            baseArguments: ["-y", "-i", "/tmp/in.flac"],
            outputURL: URL(fileURLWithPath: "/tmp/out.wav"),
            audioCodec: "pcm_s16le",
            sampleRate: 44_100,
            channels: nil,
            audioBitRateKbps: nil,
            resolvedMuxer: "wav"
        )
        XCTAssertEqual(
            value(after: "-af", in: resampledArgs),
            "aresample=44100:filter_type=kaiser:filter_size=64:phase_shift=10:cutoff=0.97:dither_method=triangular"
        )

        let alreadySixteenBitArgs = FFmpegAudioEncodingSupport.buildAudioConversionArguments(
            baseArguments: ["-y", "-i", "/tmp/in16.wav"],
            outputURL: URL(fileURLWithPath: "/tmp/out.aiff"),
            audioCodec: "pcm_s16be",
            sampleRate: nil,
            channels: nil,
            audioBitRateKbps: nil,
            resolvedMuxer: "aiff",
            sourceSampleFormat: "s16"
        )
        XCTAssertNil(value(after: "-af", in: alreadySixteenBitArgs))
    }

    func testAudioStreamCopyCompatibilityAndCleanCopyArguments() {
        XCTAssertTrue(FFmpegAudioEncodingSupport.canStreamCopyAudio(sourceCodec: "aac", toMuxer: "ipod"))
        XCTAssertTrue(FFmpegAudioEncodingSupport.canStreamCopyAudio(sourceCodec: "flac", toMuxer: "flac"))
        XCTAssertTrue(FFmpegAudioEncodingSupport.canStreamCopyAudio(sourceCodec: "opus", toMuxer: "opus"))
        XCTAssertTrue(FFmpegAudioEncodingSupport.canStreamCopyAudio(sourceCodec: "pcm_s24le", toMuxer: "wav"))
        XCTAssertFalse(FFmpegAudioEncodingSupport.canStreamCopyAudio(sourceCodec: "pcm_s24be", toMuxer: "wav"))
        XCTAssertFalse(FFmpegAudioEncodingSupport.canStreamCopyAudio(sourceCodec: "flac", toMuxer: "mp3"))

        let copyArgs = FFmpegAudioEncodingSupport.buildAudioConversionArguments(
            baseArguments: ["-y", "-i", "/tmp/in.mp4"],
            outputURL: URL(fileURLWithPath: "/tmp/out.m4a"),
            audioCodec: "copy",
            sampleRate: 48_000,
            channels: 2,
            audioBitRateKbps: 256,
            resolvedMuxer: "ipod"
        )
        XCTAssertEqual(value(after: "-c:a", in: copyArgs), "copy")
        XCTAssertNil(value(after: "-af", in: copyArgs))
        XCTAssertNil(value(after: "-ar", in: copyArgs))
        XCTAssertNil(value(after: "-ac", in: copyArgs))
        XCTAssertNil(value(after: "-b:a", in: copyArgs))
        XCTAssertNil(value(after: "-q:a", in: copyArgs))
        XCTAssertEqual(value(after: "-movflags", in: copyArgs), "+faststart")
    }

    func testPrioritizedPCMCodecsMatchLosslessSourceBitDepthWithoutUpscaling16Bit() {
        let wavCandidates = ["pcm_s24le", "pcm_s16le", "pcm_s32le"]
        XCTAssertEqual(
            FFmpegAudioEncodingSupport.prioritizedPCMCodecs(
                from: wavCandidates,
                sourceAudioCodec: "flac",
                sourceSampleFormat: "s16"
            ),
            ["pcm_s16le", "pcm_s24le", "pcm_s32le"]
        )
        XCTAssertEqual(
            FFmpegAudioEncodingSupport.prioritizedPCMCodecs(
                from: wavCandidates,
                sourceAudioCodec: "flac",
                sourceSampleFormat: "s24"
            ),
            ["pcm_s24le", "pcm_s16le", "pcm_s32le"]
        )
        XCTAssertEqual(
            FFmpegAudioEncodingSupport.prioritizedPCMCodecs(
                from: wavCandidates,
                sourceAudioCodec: "flac",
                sourceSampleFormat: "s32"
            ),
            ["pcm_s32le", "pcm_s24le", "pcm_s16le"]
        )
        // Lossy sources decode as fltp; keep default 24-bit preference rather than inflating to 32-bit.
        XCTAssertEqual(
            FFmpegAudioEncodingSupport.prioritizedPCMCodecs(
                from: wavCandidates,
                sourceAudioCodec: "aac",
                sourceSampleFormat: "fltp"
            ),
            wavCandidates
        )
        XCTAssertEqual(
            FFmpegAudioEncodingSupport.prioritizedPCMCodecs(
                from: ["pcm_s24le", "pcm_s16le", "pcm_s32le", "pcm_f32le"],
                sourceAudioCodec: "pcm_f32le",
                sourceSampleFormat: "flt"
            ),
            ["pcm_f32le", "pcm_s24le", "pcm_s16le", "pcm_s32le"]
        )
        XCTAssertTrue(FFmpegAudioEncodingSupport.isLosslessAudioCodec("flac"))
        XCTAssertTrue(FFmpegAudioEncodingSupport.isLosslessAudioCodec("truehd"))
        XCTAssertTrue(FFmpegAudioEncodingSupport.isLosslessAudioCodec("pcm_s24le"))
        XCTAssertFalse(FFmpegAudioEncodingSupport.isLosslessAudioCodec("aac"))
    }

    func testFFmpegExecutionBudgetComputesPerWorkerThreadsOnlyWhenParallel() {
        XCTAssertNil(FFmpegExecutionBudget.recommendedThreadsPerWorker(activeWorkers: 1, processorCount: 10))
        XCTAssertEqual(FFmpegExecutionBudget.recommendedThreadsPerWorker(activeWorkers: 4, processorCount: 10), 2)
        XCTAssertEqual(FFmpegExecutionBudget.recommendedThreadsPerWorker(activeWorkers: 6, processorCount: 4), 1)
    }

    private func value(after flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else {
            return nil
        }
        return arguments[index + 1]
    }
}
