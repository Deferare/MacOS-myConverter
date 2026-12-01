import Foundation
import Testing
@testable import MyConverterCore

struct OutputSizeEstimatorTests {
    @Test func videoExplicitBitRateMatchesDurationMath() {
        let source = OutputSizeEstimator.SourceItem(
            sizeBytes: 50_000_000,
            pixelWidth: 1920,
            pixelHeight: 1080,
            durationSeconds: 60.0,
            nominalFrameRate: 30.0,
            fileExtension: "mov"
        )
        let params = OutputSizeEstimator.VideoParameters(
            outputFileExtension: "mp4",
            codecEfficiency: .h264OrLegacy,
            qualityPreset: .balanced,
            explicitVideoBitRateKbps: 5_000,
            targetMaxWidth: nil,
            targetMaxHeight: nil,
            targetFrameRate: nil,
            gifPlaybackSpeed: 1.0,
            audioBitRateKbps: 192,
            audioIsPCM: false,
            audioIsLosslessCompressed: false,
            audioSampleRateHz: nil,
            audioChannelCount: 2
        )

        let result = OutputSizeEstimator.estimateVideo(sources: [source], parameters: params)
        #expect(result != nil)
        // (5000 + 192) kbps * 60s / 8 * 1.02 ~= 39,718,800 bytes
        #expect(result!.estimatedBytes > 38_000_000)
        #expect(result!.estimatedBytes < 42_000_000)
        #expect(result!.deltaPercent != nil && result!.deltaPercent! < 0)
    }

    @Test func videoQualityPresetsOrderSizeMonotonically() {
        let source = OutputSizeEstimator.SourceItem(
            sizeBytes: 120_000_000,
            pixelWidth: 1920,
            pixelHeight: 1080,
            durationSeconds: 60.0,
            nominalFrameRate: 30.0,
            fileExtension: "mp4"
        )

        func bytes(for preset: VideoQualityPreset) -> Int64 {
            let params = OutputSizeEstimator.VideoParameters(
                outputFileExtension: "mp4",
                codecEfficiency: .hevcOrVP9,
                qualityPreset: preset,
                explicitVideoBitRateKbps: nil,
                targetMaxWidth: nil,
                targetMaxHeight: nil,
                targetFrameRate: nil,
                gifPlaybackSpeed: 1.0,
                audioBitRateKbps: 192,
                audioIsPCM: false,
                audioIsLosslessCompressed: false,
                audioSampleRateHz: nil,
                audioChannelCount: 2
            )
            return OutputSizeEstimator.estimateVideo(sources: [source], parameters: params)!.estimatedBytes
        }

        #expect(bytes(for: .best) > bytes(for: .high))
        #expect(bytes(for: .high) > bytes(for: .balanced))
        #expect(bytes(for: .balanced) > bytes(for: .compact))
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
                codecEfficiency: .gif,
                qualityPreset: .balanced,
                explicitVideoBitRateKbps: nil,
                targetMaxWidth: 640,
                targetMaxHeight: 480,
                targetFrameRate: 15,
                gifPlaybackSpeed: 1.0,
                audioBitRateKbps: nil,
                audioIsPCM: false,
                audioIsLosslessCompressed: false,
                audioSampleRateHz: nil,
                audioChannelCount: nil
            )
        )!
        let fast = OutputSizeEstimator.estimateVideo(
            sources: [source],
            parameters: .init(
                outputFileExtension: "gif",
                codecEfficiency: .gif,
                qualityPreset: .balanced,
                explicitVideoBitRateKbps: nil,
                targetMaxWidth: 640,
                targetMaxHeight: 480,
                targetFrameRate: 15,
                gifPlaybackSpeed: 2.0,
                audioBitRateKbps: nil,
                audioIsPCM: false,
                audioIsLosslessCompressed: false,
                audioSampleRateHz: nil,
                audioChannelCount: nil
            )
        )!

        #expect(fast.estimatedBytes < normal.estimatedBytes)
    }

    @Test func audioPCMWavAndLossyMP3EstimatesAreAccurate() {
        let source = OutputSizeEstimator.SourceItem(
            sizeBytes: 4_000_000,
            durationSeconds: 60.0,
            fileExtension: "m4a"
        )

        let wav = OutputSizeEstimator.estimateAudio(
            sources: [source],
            parameters: .init(
                outputFileExtension: "wav",
                isPCM: true,
                isLosslessCompressed: false,
                explicitBitRateKbps: nil,
                sampleRateHz: 44_100,
                channelCount: 2
            )
        )!
        // 44100 * 2 * 2 * 60 = 10,584,000 bytes (+1% container)
        #expect(wav.estimatedBytes > 10_400_000)
        #expect(wav.estimatedBytes < 11_000_000)

        let mp3 = OutputSizeEstimator.estimateAudio(
            sources: [source],
            parameters: .init(
                outputFileExtension: "mp3",
                isPCM: false,
                isLosslessCompressed: false,
                explicitBitRateKbps: 128,
                sampleRateHz: nil,
                channelCount: 2
            )
        )!
        // 128 kbps * 60s / 8 = 960,000 bytes (+1%)
        #expect(mp3.estimatedBytes > 940_000)
        #expect(mp3.estimatedBytes < 1_000_000)
    }

    @Test func imageDownscaleAndModernFormatsReduceEstimatedSize() {
        let source = OutputSizeEstimator.SourceItem(
            sizeBytes: 8_000_000,
            pixelWidth: 4000,
            pixelHeight: 3000,
            fileExtension: "png"
        )

        let jpegBest = OutputSizeEstimator.estimateImage(
            sources: [source],
            parameters: .init(
                outputFileExtension: "jpg",
                targetMaxWidth: nil,
                targetMaxHeight: nil,
                qualityPercent: 100,
                pngCompressionLevel: 6,
                preserveAnimation: false
            )
        )!
        let avifMedium = OutputSizeEstimator.estimateImage(
            sources: [source],
            parameters: .init(
                outputFileExtension: "avif",
                targetMaxWidth: nil,
                targetMaxHeight: nil,
                qualityPercent: 75,
                pngCompressionLevel: 6,
                preserveAnimation: false
            )
        )!
        let downscaled = OutputSizeEstimator.estimateImage(
            sources: [source],
            parameters: .init(
                outputFileExtension: "jpg",
                targetMaxWidth: 1920,
                targetMaxHeight: 1080,
                qualityPercent: 90,
                pngCompressionLevel: 6,
                preserveAnimation: false
            )
        )!

        #expect(avifMedium.estimatedBytes < jpegBest.estimatedBytes)
        #expect(downscaled.estimatedBytes < jpegBest.estimatedBytes)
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
