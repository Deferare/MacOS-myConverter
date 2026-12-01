import Foundation
import Testing
@testable import MyConverterCore

struct OutputSizeEstimatorTests {
    @Test func videoEncodersDifferentiateRealisticallyOnSameSource() {
        let source = OutputSizeEstimator.SourceItem(
            sizeBytes: 37_500_000, // ~5 Mbps 60s H.264 source
            pixelWidth: 1920,
            pixelHeight: 1080,
            durationSeconds: 60.0,
            nominalFrameRate: 30.0,
            fileExtension: "mp4",
            videoCodec: "h264",
            videoBitRateBps: 4_800_000,
            audioCodec: "aac",
            audioBitRateBps: 192_000
        )

        func estimate(_ encoder: OutputSizeEstimator.VideoEncoderKind, ext: String = "mp4") -> Int64 {
            OutputSizeEstimator.estimateVideo(
                sources: [source],
                parameters: .init(
                    outputFileExtension: ext,
                    videoEncoder: encoder,
                    qualityPreset: .high,
                    explicitVideoBitRateKbps: nil,
                    targetMaxWidth: nil,
                    targetMaxHeight: nil,
                    targetFrameRate: nil,
                    gifPlaybackSpeed: 1.0,
                    audioEncoder: .auto,
                    audioBitRateKbps: nil,
                    audioSampleRateHz: nil,
                    audioChannelCount: nil
                )
            )!.estimatedBytes
        }

        let av1 = estimate(.av1CPU)
        let hevcCPU = estimate(.hevcCPU)
        let hevcGPU = estimate(.hevcGPU)
        let h264CPU = estimate(.h264CPU)
        let h264GPU = estimate(.h264GPU)
        let mpeg4 = estimate(.mpeg4CPU)
        let proRes = estimate(.proResGPU, ext: "mov")

        #expect(av1 < hevcCPU)
        #expect(hevcCPU < hevcGPU)
        #expect(hevcGPU < h264CPU)
        #expect(h264CPU < h264GPU)
        #expect(h264GPU < mpeg4)
        #expect(mpeg4 < proRes)
    }

    @Test func videoOutputFormatChangesAffectAutoAndContainerOverhead() {
        let source = OutputSizeEstimator.SourceItem(
            sizeBytes: 60_000_000,
            pixelWidth: 1920,
            pixelHeight: 1080,
            durationSeconds: 60.0,
            nominalFrameRate: 30.0,
            fileExtension: "mp4",
            videoCodec: "h264",
            videoBitRateBps: 7_800_000,
            audioCodec: "aac",
            audioBitRateBps: 192_000
        )

        func estimateAuto(ext: String) -> Int64 {
            OutputSizeEstimator.estimateVideo(
                sources: [source],
                parameters: .init(
                    outputFileExtension: ext,
                    videoEncoder: .auto,
                    qualityPreset: .high,
                    explicitVideoBitRateKbps: nil,
                    targetMaxWidth: nil,
                    targetMaxHeight: nil,
                    targetFrameRate: nil,
                    gifPlaybackSpeed: 1.0,
                    audioEncoder: .auto,
                    audioBitRateKbps: nil,
                    audioSampleRateHz: nil,
                    audioChannelCount: nil
                )
            )!.estimatedBytes
        }

        let mp4Auto = estimateAuto(ext: "mp4")
        let webmAuto = estimateAuto(ext: "webm")
        let tsAuto = estimateAuto(ext: "ts")

        // WebM transcodes H.264 -> VP9 + Opus (smaller than H.264 stream copy)
        #expect(webmAuto < mp4Auto)
        // MPEG-TS adds ~7% packetization overhead over MP4
        #expect(tsAuto > mp4Auto)
    }

    @Test func videoExplicitBitRateMatchesDurationMath() {
        let source = OutputSizeEstimator.SourceItem(
            sizeBytes: 50_000_000,
            pixelWidth: 1920,
            pixelHeight: 1080,
            durationSeconds: 60.0,
            nominalFrameRate: 30.0,
            fileExtension: "mov",
            videoCodec: "h264",
            audioCodec: "aac"
        )
        let result = OutputSizeEstimator.estimateVideo(
            sources: [source],
            parameters: .init(
                outputFileExtension: "mp4",
                videoEncoder: .h264GPU,
                qualityPreset: .balanced,
                explicitVideoBitRateKbps: 5_000,
                targetMaxWidth: nil,
                targetMaxHeight: nil,
                targetFrameRate: nil,
                gifPlaybackSpeed: 1.0,
                audioEncoder: .aac,
                audioBitRateKbps: 192,
                audioSampleRateHz: nil,
                audioChannelCount: 2
            )
        )!
        // (5000 + 192) kbps * 60s / 8 * 1.012 ~= 39,407,280 bytes
        #expect(result.estimatedBytes > 38_000_000)
        #expect(result.estimatedBytes < 41_000_000)
    }

    @Test func gifPlaybackSpeedReducesEstimatedSize() {
        let source = OutputSizeEstimator.SourceItem(
            sizeBytes: 20_000_000,
            pixelWidth: 1280,
            pixelHeight: 720,
            durationSeconds: 10.0,
            nominalFrameRate: 30.0,
            fileExtension: "mp4"
        )
        let normal = OutputSizeEstimator.estimateVideo(
            sources: [source],
            parameters: .init(
                outputFileExtension: "gif",
                videoEncoder: .gif,
                qualityPreset: .balanced,
                explicitVideoBitRateKbps: nil,
                targetMaxWidth: 640,
                targetMaxHeight: 480,
                targetFrameRate: 15,
                gifPlaybackSpeed: 1.0,
                audioEncoder: .auto,
                audioBitRateKbps: nil,
                audioSampleRateHz: nil,
                audioChannelCount: nil
            )
        )!
        let fast = OutputSizeEstimator.estimateVideo(
            sources: [source],
            parameters: .init(
                outputFileExtension: "gif",
                videoEncoder: .gif,
                qualityPreset: .balanced,
                explicitVideoBitRateKbps: nil,
                targetMaxWidth: 640,
                targetMaxHeight: 480,
                targetFrameRate: 15,
                gifPlaybackSpeed: 2.0,
                audioEncoder: .auto,
                audioBitRateKbps: nil,
                audioSampleRateHz: nil,
                audioChannelCount: nil
            )
        )!

        #expect(fast.estimatedBytes < normal.estimatedBytes)
    }

    @Test func audioFormatsAndOptionsDifferentiateAccurately() {
        let source = OutputSizeEstimator.SourceItem(
            sizeBytes: 10_584_000,
            durationSeconds: 60.0,
            fileExtension: "wav",
            audioCodec: "pcm_s16le",
            audioSampleRateHz: 44_100,
            audioChannelCount: 2,
            audioBitsPerChannel: 16
        )

        let wav = OutputSizeEstimator.estimateAudio(
            sources: [source],
            parameters: .init(
                outputFileExtension: "wav",
                audioEncoder: .pcm,
                explicitBitRateKbps: nil,
                sampleRateHz: 44_100,
                channelCount: 2
            )
        )!
        let flac = OutputSizeEstimator.estimateAudio(
            sources: [source],
            parameters: .init(
                outputFileExtension: "flac",
                audioEncoder: .flac,
                explicitBitRateKbps: nil,
                sampleRateHz: 44_100,
                channelCount: 2
            )
        )!
        let mp3Auto = OutputSizeEstimator.estimateAudio(
            sources: [source],
            parameters: .init(
                outputFileExtension: "mp3",
                audioEncoder: .mp3,
                explicitBitRateKbps: nil,
                sampleRateHz: nil,
                channelCount: 2
            )
        )!
        let mp3128 = OutputSizeEstimator.estimateAudio(
            sources: [source],
            parameters: .init(
                outputFileExtension: "mp3",
                audioEncoder: .mp3,
                explicitBitRateKbps: 128,
                sampleRateHz: nil,
                channelCount: 2
            )
        )!

        #expect(wav.estimatedBytes > flac.estimatedBytes)
        #expect(flac.estimatedBytes > mp3Auto.estimatedBytes)
        #expect(mp3Auto.estimatedBytes > mp3128.estimatedBytes)
    }

    @Test func imageFormatsQualityAndPNGCompressionDifferentiate() {
        let source = OutputSizeEstimator.SourceItem(
            sizeBytes: 8_000_000,
            pixelWidth: 4000,
            pixelHeight: 3000,
            fileExtension: "png"
        )

        let pngFast = OutputSizeEstimator.estimateImage(
            sources: [source],
            parameters: .init(
                outputFileExtension: "png",
                targetMaxWidth: nil,
                targetMaxHeight: nil,
                qualityPercent: 90,
                pngCompressionLevel: 1,
                preserveAnimation: false
            )
        )!
        let pngSmallest = OutputSizeEstimator.estimateImage(
            sources: [source],
            parameters: .init(
                outputFileExtension: "png",
                targetMaxWidth: nil,
                targetMaxHeight: nil,
                qualityPercent: 90,
                pngCompressionLevel: 9,
                preserveAnimation: false
            )
        )!
        let jpg90 = OutputSizeEstimator.estimateImage(
            sources: [source],
            parameters: .init(
                outputFileExtension: "jpg",
                targetMaxWidth: nil,
                targetMaxHeight: nil,
                qualityPercent: 90,
                pngCompressionLevel: 6,
                preserveAnimation: false
            )
        )!
        let heic90 = OutputSizeEstimator.estimateImage(
            sources: [source],
            parameters: .init(
                outputFileExtension: "heic",
                targetMaxWidth: nil,
                targetMaxHeight: nil,
                qualityPercent: 90,
                pngCompressionLevel: 6,
                preserveAnimation: false
            )
        )!
        let avif90 = OutputSizeEstimator.estimateImage(
            sources: [source],
            parameters: .init(
                outputFileExtension: "avif",
                targetMaxWidth: nil,
                targetMaxHeight: nil,
                qualityPercent: 90,
                pngCompressionLevel: 6,
                preserveAnimation: false
            )
        )!

        #expect(pngFast.estimatedBytes > pngSmallest.estimatedBytes)
        #expect(pngSmallest.estimatedBytes > jpg90.estimatedBytes)
        #expect(jpg90.estimatedBytes > heic90.estimatedBytes)
        #expect(heic90.estimatedBytes > avif90.estimatedBytes)
    }

    @Test func estimatedSizeComparisonOmitsPercentage() {
        let formatted = FileRowMetadataFormatter.formatEstimatedSizeComparison(
            sourceBytes: 48_200_000,
            estimatedOutputBytes: 24_500_000
        )
        #expect(formatted != nil)
        #expect(formatted!.contains("→ ~"))
        #expect(!formatted!.contains("%"))
    }
}
