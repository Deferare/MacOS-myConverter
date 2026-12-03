import Foundation
import Testing
@testable import MyConverterCore

struct OutputSizeEstimatorTests {
    // MARK: - Video Tests

    @Test func videoEncodersDifferentiateRealisticallyOnSameSource() {
        let source = OutputSizeEstimator.SourceItem(
            sizeBytes: 91_500_000, // ~12 Mbps 60s H.264 source (triggers native -q:v / CRF quality modes)
            pixelWidth: 1920,
            pixelHeight: 1080,
            durationSeconds: 60.0,
            nominalFrameRate: 30.0,
            fileExtension: "mp4",
            videoCodec: "h264",
            videoBitRateBps: 12_000_000,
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
        let vp9 = estimate(.vp9CPU, ext: "webm")
        let hevcGPU = estimate(.hevcGPU)
        let h264CPU = estimate(.h264CPU)
        let h264GPU = estimate(.h264GPU)
        let vp8 = estimate(.vp8CPU, ext: "webm")
        let mpeg4 = estimate(.mpeg4CPU)
        let mpeg2 = estimate(.mpeg2CPU, ext: "ts")
        let proRes = estimate(.proResGPU, ext: "mov")

        #expect(av1 < hevcCPU)
        #expect(hevcCPU < vp9)
        #expect(vp9 < hevcGPU)
        #expect(hevcGPU < h264CPU)
        #expect(h264CPU < h264GPU)
        #expect(h264GPU < mpeg4)
        #expect(vp8 < mpeg4)
        #expect(mpeg4 < mpeg2)
        #expect(mpeg2 < proRes)
    }

    @Test func videoAutoStreamCopyAppliesOnlyToBestAndHighQuality() {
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

        func estimateAuto(_ quality: VideoQualityPreset) -> Int64 {
            OutputSizeEstimator.estimateVideo(
                sources: [source],
                parameters: .init(
                    outputFileExtension: "mp4",
                    videoEncoder: .auto,
                    qualityPreset: quality,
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

        let best = estimateAuto(.best)
        let high = estimateAuto(.high)
        let balanced = estimateAuto(.balanced)
        let compact = estimateAuto(.compact)

        // Best & High stream-copy compatible H.264 -> identical size near source
        #expect(best == high)
        // Balanced & Compact transcode and shrink progressively
        #expect(balanced < high)
        #expect(compact < balanced)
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
        let mkvAuto = estimateAuto(ext: "mkv")
        let webmAuto = estimateAuto(ext: "webm")
        let tsAuto = estimateAuto(ext: "ts")

        // WebM transcodes H.264 -> VP9 + Opus (smaller than H.264 stream copy)
        #expect(webmAuto < mp4Auto)
        // MKV has slightly lower muxing overhead than MP4 for the same stream copy
        #expect(mkvAuto < mp4Auto)
        // MPEG-TS adds ~7% packetization overhead over MP4
        #expect(tsAuto > mp4Auto)
    }

    @Test func videoSilentAndMultiAudioTrackAreReflected() {
        let silentSource = OutputSizeEstimator.SourceItem(
            sizeBytes: 15_000_000,
            pixelWidth: 1920,
            pixelHeight: 1080,
            durationSeconds: 60.0,
            nominalFrameRate: 30.0,
            fileExtension: "mp4",
            videoCodec: "h264",
            videoBitRateBps: 2_000_000,
            hasAudioTrack: false,
            audioTrackCount: 0
        )
        let singleAudioSource = OutputSizeEstimator.SourceItem(
            sizeBytes: 16_500_000,
            pixelWidth: 1920,
            pixelHeight: 1080,
            durationSeconds: 60.0,
            nominalFrameRate: 30.0,
            fileExtension: "mp4",
            videoCodec: "h264",
            videoBitRateBps: 2_000_000,
            audioCodec: "aac",
            audioBitRateBps: 256_000,
            hasAudioTrack: true,
            audioTrackCount: 1,
            audioCodecs: ["aac"]
        )
        let dualAudioSource = OutputSizeEstimator.SourceItem(
            sizeBytes: 18_500_000,
            pixelWidth: 1920,
            pixelHeight: 1080,
            durationSeconds: 60.0,
            nominalFrameRate: 30.0,
            fileExtension: "mp4",
            videoCodec: "h264",
            videoBitRateBps: 2_000_000,
            audioCodec: "aac",
            audioBitRateBps: 256_000,
            hasAudioTrack: true,
            audioTrackCount: 2,
            audioCodecs: ["aac", "aac"]
        )

        let params = OutputSizeEstimator.VideoParameters(
            outputFileExtension: "mp4",
            videoEncoder: .h264GPU,
            qualityPreset: .balanced,
            explicitVideoBitRateKbps: 2_000,
            targetMaxWidth: nil,
            targetMaxHeight: nil,
            targetFrameRate: nil,
            gifPlaybackSpeed: 1.0,
            audioEncoder: .aac,
            audioBitRateKbps: 256,
            audioSampleRateHz: nil,
            audioChannelCount: 2
        )

        let silentBytes = OutputSizeEstimator.estimateVideo(sources: [silentSource], parameters: params)!.estimatedBytes
        let singleBytes = OutputSizeEstimator.estimateVideo(sources: [singleAudioSource], parameters: params)!.estimatedBytes
        let dualBytes = OutputSizeEstimator.estimateVideo(sources: [dualAudioSource], parameters: params)!.estimatedBytes

        #expect(silentBytes < singleBytes)
        #expect(singleBytes < dualBytes)
        // Difference between silent and single 256kbps 60s track ~= 1.92 MB
        let delta = singleBytes - silentBytes
        #expect(delta > 1_700_000 && delta < 2_200_000)
    }

    @Test func videoHDRAndAlphaProRes4444IncreaseEstimatedSize() {
        let sdrSource = OutputSizeEstimator.SourceItem(
            sizeBytes: 90_000_000,
            pixelWidth: 3840,
            pixelHeight: 2160,
            durationSeconds: 30.0,
            nominalFrameRate: 30.0,
            fileExtension: "mov",
            videoCodec: "hevc",
            videoBitRateBps: 24_000_000,
            audioCodec: "aac",
            audioBitRateBps: 192_000,
            videoIsHDR: false,
            videoIsTenBit: false,
            videoHasAlpha: false
        )
        let hdrSource = OutputSizeEstimator.SourceItem(
            sizeBytes: 90_000_000,
            pixelWidth: 3840,
            pixelHeight: 2160,
            durationSeconds: 30.0,
            nominalFrameRate: 30.0,
            fileExtension: "mov",
            videoCodec: "hevc",
            videoBitRateBps: 24_000_000,
            audioCodec: "aac",
            audioBitRateBps: 192_000,
            videoIsHDR: true,
            videoIsTenBit: true,
            videoHasAlpha: false
        )
        let alphaSource = OutputSizeEstimator.SourceItem(
            sizeBytes: 150_000_000,
            pixelWidth: 1920,
            pixelHeight: 1080,
            durationSeconds: 10.0,
            nominalFrameRate: 30.0,
            fileExtension: "mov",
            videoCodec: "prores",
            videoBitRateBps: 120_000_000,
            hasAudioTrack: false,
            videoHasAlpha: true
        )
        let opaqueProResSource = OutputSizeEstimator.SourceItem(
            sizeBytes: 150_000_000,
            pixelWidth: 1920,
            pixelHeight: 1080,
            durationSeconds: 10.0,
            nominalFrameRate: 30.0,
            fileExtension: "mov",
            videoCodec: "prores",
            videoBitRateBps: 120_000_000,
            hasAudioTrack: false,
            videoHasAlpha: false
        )

        let hevcParams = OutputSizeEstimator.VideoParameters(
            outputFileExtension: "mp4",
            videoEncoder: .hevcGPU,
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
        let sdrHEVC = OutputSizeEstimator.estimateVideo(sources: [sdrSource], parameters: hevcParams)!.estimatedBytes
        let hdrHEVC = OutputSizeEstimator.estimateVideo(sources: [hdrSource], parameters: hevcParams)!.estimatedBytes
        #expect(hdrHEVC > sdrHEVC)

        let proResParams = OutputSizeEstimator.VideoParameters(
            outputFileExtension: "mov",
            videoEncoder: .proResGPU,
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
        let proRes422 = OutputSizeEstimator.estimateVideo(sources: [opaqueProResSource], parameters: proResParams)!.estimatedBytes
        let proRes4444 = OutputSizeEstimator.estimateVideo(sources: [alphaSource], parameters: proResParams)!.estimatedBytes
        #expect(proRes4444 > proRes422)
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

    @Test func gifPlaybackSpeedAndFPSCapAreReflected() {
        let source = OutputSizeEstimator.SourceItem(
            sizeBytes: 20_000_000,
            pixelWidth: 1280,
            pixelHeight: 720,
            durationSeconds: 10.0,
            nominalFrameRate: 60.0,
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
        let fps50 = OutputSizeEstimator.estimateVideo(
            sources: [source],
            parameters: .init(
                outputFileExtension: "gif",
                videoEncoder: .gif,
                qualityPreset: .balanced,
                explicitVideoBitRateKbps: nil,
                targetMaxWidth: 640,
                targetMaxHeight: 480,
                targetFrameRate: 50,
                gifPlaybackSpeed: 1.0,
                audioEncoder: .auto,
                audioBitRateKbps: nil,
                audioSampleRateHz: nil,
                audioChannelCount: nil
            )
        )!
        let fps120Capped = OutputSizeEstimator.estimateVideo(
            sources: [source],
            parameters: .init(
                outputFileExtension: "gif",
                videoEncoder: .gif,
                qualityPreset: .balanced,
                explicitVideoBitRateKbps: nil,
                targetMaxWidth: 640,
                targetMaxHeight: 480,
                targetFrameRate: 120,
                gifPlaybackSpeed: 1.0,
                audioEncoder: .auto,
                audioBitRateKbps: nil,
                audioSampleRateHz: nil,
                audioChannelCount: nil
            )
        )!

        #expect(fast.estimatedBytes < normal.estimatedBytes)
        // GIF caps explicit FPS at 50, so 120fps produces the same estimate as 50fps
        #expect(fps120Capped.estimatedBytes == fps50.estimatedBytes)
    }

    @Test func videoFallbackReflectsResolutionAndEncoderWhenDurationMissing() {
        let mkvSource = OutputSizeEstimator.SourceItem(
            sizeBytes: 100_000_000,
            pixelWidth: 3840,
            pixelHeight: 2160,
            durationSeconds: nil,
            nominalFrameRate: 60.0,
            fileExtension: "mkv"
        )

        let full4K = OutputSizeEstimator.estimateVideo(
            sources: [mkvSource],
            parameters: .init(
                outputFileExtension: "mp4",
                videoEncoder: .h264GPU,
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

        let downscaled1080p = OutputSizeEstimator.estimateVideo(
            sources: [mkvSource],
            parameters: .init(
                outputFileExtension: "mp4",
                videoEncoder: .h264GPU,
                qualityPreset: .high,
                explicitVideoBitRateKbps: nil,
                targetMaxWidth: 1920,
                targetMaxHeight: 1080,
                targetFrameRate: 30,
                gifPlaybackSpeed: 1.0,
                audioEncoder: .auto,
                audioBitRateKbps: nil,
                audioSampleRateHz: nil,
                audioChannelCount: nil
            )
        )!.estimatedBytes

        #expect(downscaled1080p < full4K)
    }

    // MARK: - Audio Tests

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

    @Test func audioAutoLosslessSelectsALACForM4AAndReflectsCoverArtAndSampleRate() {
        let flacSource = OutputSizeEstimator.SourceItem(
            sizeBytes: 25_000_000,
            durationSeconds: 180.0,
            fileExtension: "flac",
            audioCodec: "flac",
            audioSampleRateHz: 44_100,
            audioChannelCount: 2,
            audioBitsPerChannel: 16,
            attachedPictureBytes: 2_000_000
        )

        // M4A Auto on lossless source chooses ALAC (+ preserves 2MB cover art)
        let m4aAuto = OutputSizeEstimator.estimateAudio(
            sources: [flacSource],
            parameters: .init(
                outputFileExtension: "m4a",
                audioEncoder: .auto,
                explicitBitRateKbps: nil,
                sampleRateHz: nil,
                channelCount: nil
            )
        )!.estimatedBytes

        // Explicit AAC on M4A is much smaller than ALAC
        let m4aAAC = OutputSizeEstimator.estimateAudio(
            sources: [flacSource],
            parameters: .init(
                outputFileExtension: "m4a",
                audioEncoder: .aac,
                explicitBitRateKbps: nil,
                sampleRateHz: 44_100,
                channelCount: 2
            )
        )!.estimatedBytes

        // Lower sample rate (16kHz) reduces VBR AAC size
        let m4aAAC16k = OutputSizeEstimator.estimateAudio(
            sources: [flacSource],
            parameters: .init(
                outputFileExtension: "m4a",
                audioEncoder: .aac,
                explicitBitRateKbps: nil,
                sampleRateHz: 16_000,
                channelCount: 2
            )
        )!.estimatedBytes

        // AAC ADTS does not preserve attached cover art, whereas M4A does
        let adtsAAC = OutputSizeEstimator.estimateAudio(
            sources: [flacSource],
            parameters: .init(
                outputFileExtension: "aac",
                audioEncoder: .aac,
                explicitBitRateKbps: nil,
                sampleRateHz: 44_100,
                channelCount: 2
            )
        )!.estimatedBytes

        #expect(m4aAuto > m4aAAC * 2)
        #expect(m4aAAC16k < m4aAAC)
        #expect(m4aAAC - adtsAAC > 1_500_000)
    }

    @Test func audioPCMReflects16Bit24BitAnd32BitFloatSources() {
        let pcm16 = OutputSizeEstimator.SourceItem(
            durationSeconds: 60.0,
            fileExtension: "wav",
            audioCodec: "pcm_s16le",
            audioSampleRateHz: 48_000,
            audioChannelCount: 2,
            audioBitsPerChannel: 16
        )
        let pcm24 = OutputSizeEstimator.SourceItem(
            durationSeconds: 60.0,
            fileExtension: "wav",
            audioCodec: "pcm_s24le",
            audioSampleRateHz: 48_000,
            audioChannelCount: 2,
            audioBitsPerChannel: 24
        )
        let pcm32f = OutputSizeEstimator.SourceItem(
            durationSeconds: 60.0,
            fileExtension: "wav",
            audioCodec: "pcm_f32le",
            audioSampleRateHz: 48_000,
            audioChannelCount: 2,
            audioBitsPerChannel: 32,
            audioIsFloatPCM: true
        )

        let wavParams = OutputSizeEstimator.AudioParameters(
            outputFileExtension: "wav",
            audioEncoder: .pcm,
            explicitBitRateKbps: nil,
            sampleRateHz: 48_000,
            channelCount: 2
        )

        let b16 = OutputSizeEstimator.estimateAudio(sources: [pcm16], parameters: wavParams)!.estimatedBytes
        let b24 = OutputSizeEstimator.estimateAudio(sources: [pcm24], parameters: wavParams)!.estimatedBytes
        let b32 = OutputSizeEstimator.estimateAudio(sources: [pcm32f], parameters: wavParams)!.estimatedBytes

        #expect(b16 < b24)
        #expect(b24 < b32)
    }

    @Test func audioExtractionFromVideoFallbackDoesNotBloat() {
        let mkvVideoSource = OutputSizeEstimator.SourceItem(
            sizeBytes: 200_000_000, // 200 MB video container, duration unavailable
            durationSeconds: nil,
            fileExtension: "mkv"
        )
        let mp3 = OutputSizeEstimator.estimateAudio(
            sources: [mkvVideoSource],
            parameters: .init(
                outputFileExtension: "mp3",
                audioEncoder: .mp3,
                explicitBitRateKbps: 192,
                sampleRateHz: nil,
                channelCount: 2
            )
        )!.estimatedBytes

        // Extracting 192kbps MP3 from a 200MB video should be ~5-15MB, never ~200MB
        #expect(mp3 < 20_000_000)
        #expect(mp3 > 2_000_000)
    }

    // MARK: - Image Tests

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

    @Test func imageAnimationOnlyAppliesToAnimationCapableFormats() {
        let animatedGIF = OutputSizeEstimator.SourceItem(
            sizeBytes: 3_000_000,
            pixelWidth: 640,
            pixelHeight: 480,
            fileExtension: "gif",
            imageFrameCount: 40
        )

        let jpgPreserveOn = OutputSizeEstimator.estimateImage(
            sources: [animatedGIF],
            parameters: .init(
                outputFileExtension: "jpg",
                targetMaxWidth: nil,
                targetMaxHeight: nil,
                qualityPercent: 90,
                pngCompressionLevel: 6,
                preserveAnimation: true
            )
        )!.estimatedBytes
        let jpgPreserveOff = OutputSizeEstimator.estimateImage(
            sources: [animatedGIF],
            parameters: .init(
                outputFileExtension: "jpg",
                targetMaxWidth: nil,
                targetMaxHeight: nil,
                qualityPercent: 90,
                pngCompressionLevel: 6,
                preserveAnimation: false
            )
        )!.estimatedBytes

        let webpAnimated = OutputSizeEstimator.estimateImage(
            sources: [animatedGIF],
            parameters: .init(
                outputFileExtension: "webp",
                targetMaxWidth: nil,
                targetMaxHeight: nil,
                qualityPercent: 90,
                pngCompressionLevel: 6,
                preserveAnimation: true
            )
        )!.estimatedBytes
        let webpStatic = OutputSizeEstimator.estimateImage(
            sources: [animatedGIF],
            parameters: .init(
                outputFileExtension: "webp",
                targetMaxWidth: nil,
                targetMaxHeight: nil,
                qualityPercent: 90,
                pngCompressionLevel: 6,
                preserveAnimation: false
            )
        )!.estimatedBytes

        // JPEG does not support animation -> preserveAnimation flag must not multiply frame count
        #expect(jpgPreserveOn == jpgPreserveOff)
        // WebP supports animation -> preserving 40 frames is much larger than static 1st frame
        #expect(webpAnimated > webpStatic * 5)
    }

    @Test func imageAlphaBitDepthAndUncompressedBMPAreModeledAccurately() {
        let rgb8 = OutputSizeEstimator.SourceItem(
            sizeBytes: 4_000_000,
            pixelWidth: 2000,
            pixelHeight: 1500,
            fileExtension: "png",
            imageHasAlpha: false,
            imageBitsPerComponent: 8
        )
        let rgba16 = OutputSizeEstimator.SourceItem(
            sizeBytes: 9_000_000,
            pixelWidth: 2000,
            pixelHeight: 1500,
            fileExtension: "png",
            imageHasAlpha: true,
            imageBitsPerComponent: 16
        )

        let pngParams = OutputSizeEstimator.ImageParameters(
            outputFileExtension: "png",
            targetMaxWidth: nil,
            targetMaxHeight: nil,
            qualityPercent: 90,
            pngCompressionLevel: 6,
            preserveAnimation: false
        )
        let bmpParams = OutputSizeEstimator.ImageParameters(
            outputFileExtension: "bmp",
            targetMaxWidth: nil,
            targetMaxHeight: nil,
            qualityPercent: 60,
            pngCompressionLevel: 6,
            preserveAnimation: false
        )

        let png8 = OutputSizeEstimator.estimateImage(sources: [rgb8], parameters: pngParams)!.estimatedBytes
        let png16Alpha = OutputSizeEstimator.estimateImage(sources: [rgba16], parameters: pngParams)!.estimatedBytes
        #expect(png16Alpha > png8)

        // BMP is uncompressed opaque 24-bit RGB: 2000*1500*3 = 9,000,000 bytes regardless of source entropy or quality
        let bmpFrom8 = OutputSizeEstimator.estimateImage(sources: [rgb8], parameters: bmpParams)!.estimatedBytes
        let bmpFrom16 = OutputSizeEstimator.estimateImage(sources: [rgba16], parameters: bmpParams)!.estimatedBytes
        #expect(bmpFrom8 == bmpFrom16)
        #expect(bmpFrom8 > 8_900_000 && bmpFrom8 < 9_100_000)
    }

    @Test func imageLosslessFormatsIgnoreQualityPercentInFallbackToo() {
        let unknownDims = OutputSizeEstimator.SourceItem(
            sizeBytes: 2_000_000,
            fileExtension: "jpg"
        )
        let pngQ100 = OutputSizeEstimator.estimateImage(
            sources: [unknownDims],
            parameters: .init(
                outputFileExtension: "png",
                targetMaxWidth: nil,
                targetMaxHeight: nil,
                qualityPercent: 100,
                pngCompressionLevel: 6,
                preserveAnimation: false
            )
        )!.estimatedBytes
        let pngQ60 = OutputSizeEstimator.estimateImage(
            sources: [unknownDims],
            parameters: .init(
                outputFileExtension: "png",
                targetMaxWidth: nil,
                targetMaxHeight: nil,
                qualityPercent: 60,
                pngCompressionLevel: 6,
                preserveAnimation: false
            )
        )!.estimatedBytes

        #expect(pngQ100 == pngQ60)
    }

    @Test func sameFormatPNGReencodeAnchorsToSourceAndScalesWithCompressionLevel() {
        let source = OutputSizeEstimator.SourceItem(
            sizeBytes: 5_000_000,
            pixelWidth: 2000,
            pixelHeight: 1500,
            fileExtension: "png"
        )
        let fastest = OutputSizeEstimator.estimateImage(
            sources: [source],
            parameters: .init(
                outputFileExtension: "png",
                targetMaxWidth: nil,
                targetMaxHeight: nil,
                qualityPercent: 100,
                pngCompressionLevel: 1,
                preserveAnimation: false
            )
        )!.estimatedBytes
        let balanced = OutputSizeEstimator.estimateImage(
            sources: [source],
            parameters: .init(
                outputFileExtension: "png",
                targetMaxWidth: nil,
                targetMaxHeight: nil,
                qualityPercent: 100,
                pngCompressionLevel: 6,
                preserveAnimation: false
            )
        )!.estimatedBytes
        let smallest = OutputSizeEstimator.estimateImage(
            sources: [source],
            parameters: .init(
                outputFileExtension: "png",
                targetMaxWidth: nil,
                targetMaxHeight: nil,
                qualityPercent: 100,
                pngCompressionLevel: 9,
                preserveAnimation: false
            )
        )!.estimatedBytes

        #expect(balanced == 5_000_000)
        #expect(fastest > balanced)
        #expect(smallest < balanced)
    }

    @Test func videoExplicitResolutionDisablesAutoStreamCopyEvenWithoutDownscale() {
        let source720p = OutputSizeEstimator.SourceItem(
            sizeBytes: 30_000_000,
            pixelWidth: 1280,
            pixelHeight: 720,
            durationSeconds: 60.0,
            nominalFrameRate: 30.0,
            fileExtension: "mp4",
            videoCodec: "h264",
            videoBitRateBps: 3_800_000,
            audioCodec: "aac",
            audioBitRateBps: 192_000
        )

        let autoOriginal = OutputSizeEstimator.estimateVideo(
            sources: [source720p],
            parameters: .init(
                outputFileExtension: "mp4",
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

        let autoExplicit1080p = OutputSizeEstimator.estimateVideo(
            sources: [source720p],
            parameters: .init(
                outputFileExtension: "mp4",
                videoEncoder: .auto,
                qualityPreset: .high,
                explicitVideoBitRateKbps: nil,
                targetMaxWidth: 1920,
                targetMaxHeight: 1080,
                targetFrameRate: nil,
                gifPlaybackSpeed: 1.0,
                audioEncoder: .auto,
                audioBitRateKbps: nil,
                audioSampleRateHz: nil,
                audioChannelCount: nil
            )
        )!.estimatedBytes

        #expect(autoExplicit1080p != autoOriginal)
    }

    @Test func proResProfileDifferentiatesSourceEfficiencyWhenTranscoding() {
        let proxySource = OutputSizeEstimator.SourceItem(
            sizeBytes: 45_000_000,
            pixelWidth: 1920,
            pixelHeight: 1080,
            durationSeconds: 10.0,
            nominalFrameRate: 30.0,
            fileExtension: "mov",
            videoCodec: "prores",
            videoProResProfile: "proxy",
            videoBitRateBps: 36_000_000,
            hasAudioTrack: false
        )
        let xqSource = OutputSizeEstimator.SourceItem(
            sizeBytes: 450_000_000,
            pixelWidth: 1920,
            pixelHeight: 1080,
            durationSeconds: 10.0,
            nominalFrameRate: 30.0,
            fileExtension: "mov",
            videoCodec: "prores",
            videoProResProfile: "4444xq",
            videoBitRateBps: 360_000_000,
            hasAudioTrack: false
        )

        let h264Params = OutputSizeEstimator.VideoParameters(
            outputFileExtension: "mp4",
            videoEncoder: .h264GPU,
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

        let fromProxy = OutputSizeEstimator.estimateVideo(sources: [proxySource], parameters: h264Params)!.estimatedBytes
        let fromXQ = OutputSizeEstimator.estimateVideo(sources: [xqSource], parameters: h264Params)!.estimatedBytes

        #expect(fromProxy > 8_000_000 && fromProxy < 20_000_000)
        #expect(fromXQ > 8_000_000 && fromXQ < 20_000_000)
    }

    @Test func lightweightContainerHeaderProbeParsesFLACAndOpusHeaders() throws {
        let tempDir = URL.temporaryDirectory
            .appending(path: "HeaderProbeTest-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let flacURL = tempDir.appending(path: "sample.flac")
        var flac = Data([0x66, 0x4C, 0x61, 0x43, 0x80, 0x00, 0x00, 0x22])
        flac.append(Data(repeating: 0, count: 10))
        let packed: UInt64 = (UInt64(48_000) << 44) | (UInt64(1) << 41) | (UInt64(23) << 36) | UInt64(4_800_000)
        for shift in stride(from: 56, through: 0, by: -8) {
            flac.append(UInt8((packed >> shift) & 0xFF))
        }
        flac.append(Data(repeating: 0, count: 16))
        try flac.write(to: flacURL)

        let flacProbed = LightweightContainerHeaderProbe.probe(url: flacURL, fileSizeBytes: Int64(flac.count))
        #expect(flacProbed?.audioCodec == "flac")
        #expect(flacProbed?.audioSampleRateHz == 48_000)
        #expect(flacProbed?.audioChannelCount == 2)
        #expect(flacProbed?.audioBitsPerChannel == 24)
        #expect(abs((flacProbed?.durationSeconds ?? 0) - 100.0) < 0.01)

        let opusURL = tempDir.appending(path: "sample.opus")
        var ogg = Data("OggS".utf8)
        ogg.append(Data([0, 2]))
        let granule: UInt64 = 48_000 * 60 + 312
        for i in 0..<8 { ogg.append(UInt8((granule >> (i * 8)) & 0xFF)) }
        ogg.append(Data(repeating: 0, count: 12))
        ogg.append(contentsOf: [1, 19])
        ogg.append(Data("OpusHead".utf8))
        ogg.append(Data([1, 2, 0x38, 0x01]))
        ogg.append(Data(repeating: 0, count: 7))
        try ogg.write(to: opusURL)

        let opusProbed = LightweightContainerHeaderProbe.probe(url: opusURL, fileSizeBytes: Int64(ogg.count))
        #expect(opusProbed?.audioCodec == "opus")
        #expect(opusProbed?.audioChannelCount == 2)
        #expect(abs((opusProbed?.durationSeconds ?? 0) - 60.0) < 0.01)
    }

    @Test func lowBitrate720pBestQualityMatchesMeasuredMacOSOutputs() {
        // Calibrated against exact macOS FFmpeg outputs: 19s 720x1280 H.264 + HE-AAC (5,616,692 bytes)
        let source = OutputSizeEstimator.SourceItem(
            sizeBytes: 5_616_692,
            pixelWidth: 720,
            pixelHeight: 1280,
            durationSeconds: 19.0,
            nominalFrameRate: 30.0,
            fileExtension: "mp4",
            videoCodec: "h264",
            videoBitRateBps: 2_200_000,
            audioCodec: "aac",
            audioBitRateBps: 128_000,
            hasAudioTrack: true,
            audioTrackCount: 1,
            audioCodecs: ["aac"]
        )

        func estimate(_ encoder: OutputSizeEstimator.VideoEncoderKind) -> Int64 {
            OutputSizeEstimator.estimateVideo(
                sources: [source],
                parameters: .init(
                    outputFileExtension: "mp4",
                    videoEncoder: encoder,
                    qualityPreset: .best,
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

        let autoBytes = estimate(.auto)
        let hevcGPUBytes = estimate(.hevcGPU)
        let h264GPUBytes = estimate(.h264GPU)
        let av1Bytes = estimate(.av1CPU)
        let mpeg4Bytes = estimate(.mpeg4CPU)

        // Auto stream copy matches source (5,616,692 bytes)
        #expect(autoBytes == 5_616_692)
        // H.265 GPU (~5.28 MB actual) < H.264 GPU (~6.50 MB actual) < AV1 CRF 18 (~10.77 MB actual) < MPEG-4 q:v 2 (~24.73 MB actual)
        #expect(hevcGPUBytes >= 4_900_000 && hevcGPUBytes <= 5_700_000)
        #expect(h264GPUBytes >= 6_000_000 && h264GPUBytes <= 7_000_000)
        #expect(av1Bytes >= 9_800_000 && av1Bytes <= 11_600_000)
        #expect(mpeg4Bytes >= 22_000_000 && mpeg4Bytes <= 27_000_000)
        #expect(hevcGPUBytes < h264GPUBytes)
        #expect(h264GPUBytes < av1Bytes)
        #expect(av1Bytes < mpeg4Bytes)
    }

    @Test func videoExplicitBitRateCapsPhysicalSaturationOnTinyResolutions() {
        let tinySource = OutputSizeEstimator.SourceItem(
            sizeBytes: 2_000_000,
            pixelWidth: 320,
            pixelHeight: 240,
            durationSeconds: 10.0,
            nominalFrameRate: 30.0,
            fileExtension: "mp4",
            videoCodec: "h264",
            hasAudioTrack: false
        )
        let capped50Mbps = OutputSizeEstimator.estimateVideo(
            sources: [tinySource],
            parameters: .init(
                outputFileExtension: "mp4",
                videoEncoder: .h264GPU,
                qualityPreset: .balanced,
                explicitVideoBitRateKbps: 50_000,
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

        // 320x240@30fps physically saturates around ~5 Mbps (~6.4 MB for 10s), never 62.5 MB
        #expect(capped50Mbps < 10_000_000)
        #expect(capped50Mbps > 4_000_000)
    }

    @Test func audioMP3LowSampleRateCapsExplicitBitRatePerMPEGSpec() {
        let speech = OutputSizeEstimator.SourceItem(
            durationSeconds: 60.0,
            fileExtension: "wav",
            audioCodec: "pcm_s16le",
            audioSampleRateHz: 16_000,
            audioChannelCount: 1,
            audioBitsPerChannel: 16
        )
        let mp3_320_at16k = OutputSizeEstimator.estimateAudio(
            sources: [speech],
            parameters: .init(
                outputFileExtension: "mp3",
                audioEncoder: .mp3,
                explicitBitRateKbps: 320,
                sampleRateHz: 16_000,
                channelCount: 1
            )
        )!.estimatedBytes
        let mp3_160_at16k = OutputSizeEstimator.estimateAudio(
            sources: [speech],
            parameters: .init(
                outputFileExtension: "mp3",
                audioEncoder: .mp3,
                explicitBitRateKbps: 160,
                sampleRateHz: 16_000,
                channelCount: 1
            )
        )!.estimatedBytes

        // MPEG-2 Layer III caps <=24kHz MP3 at 160 kbps
        #expect(mp3_320_at16k == mp3_160_at16k)
    }

    @Test func audioExtractionFromVideoWithDurationButMissingAudioBitRateDoesNotScaleVideoSize() {
        let mkvVideoSource = OutputSizeEstimator.SourceItem(
            sizeBytes: 200_000_000, // 200 MB 4K video container with known duration but unprobed audio bitrate
            pixelWidth: 3840,
            pixelHeight: 2160,
            durationSeconds: 120.0,
            fileExtension: "mkv",
            videoCodec: "hevc",
            audioCodec: "opus",
            audioBitRateBps: nil,
            audioSampleRateHz: 48_000,
            audioChannelCount: 2
        )

        let extractedOpus = OutputSizeEstimator.estimateAudio(
            sources: [mkvVideoSource],
            parameters: .init(
                outputFileExtension: "opus",
                audioEncoder: .auto,
                explicitBitRateKbps: nil,
                sampleRateHz: nil,
                channelCount: nil
            )
        )!.estimatedBytes

        // Extracting Opus audio from a 200 MB 120s MKV should estimate ~2-6 MB, never ~200 MB
        #expect(extractedOpus < 10_000_000)
        #expect(extractedOpus > 1_000_000)
    }

    @Test func audioAndVideoAutoEncodersReflectUpdatedContainerDefaults() {
        let mp3Source = OutputSizeEstimator.SourceItem(
            sizeBytes: 3_000_000,
            durationSeconds: 120.0,
            fileExtension: "mp3",
            audioCodec: "mp3",
            audioBitRateBps: 192_000,
            audioSampleRateHz: 44_100,
            audioChannelCount: 2
        )

        let oggAuto = OutputSizeEstimator.estimateAudio(
            sources: [mp3Source],
            parameters: .init(
                outputFileExtension: "ogg",
                audioEncoder: .auto,
                explicitBitRateKbps: nil,
                sampleRateHz: nil,
                channelCount: nil
            )
        )!.estimatedBytes
        let oggOpus = OutputSizeEstimator.estimateAudio(
            sources: [mp3Source],
            parameters: .init(
                outputFileExtension: "ogg",
                audioEncoder: .opus,
                explicitBitRateKbps: nil,
                sampleRateHz: nil,
                channelCount: nil
            )
        )!.estimatedBytes
        #expect(oggAuto == oggOpus)

        let cafAuto = OutputSizeEstimator.estimateAudio(
            sources: [mp3Source],
            parameters: .init(
                outputFileExtension: "caf",
                audioEncoder: .auto,
                explicitBitRateKbps: nil,
                sampleRateHz: nil,
                channelCount: nil
            )
        )!.estimatedBytes
        let cafALAC = OutputSizeEstimator.estimateAudio(
            sources: [mp3Source],
            parameters: .init(
                outputFileExtension: "caf",
                audioEncoder: .alac,
                explicitBitRateKbps: nil,
                sampleRateHz: nil,
                channelCount: nil
            )
        )!.estimatedBytes
        #expect(cafAuto == cafALAC)

        let videoSource = OutputSizeEstimator.SourceItem(
            sizeBytes: 60_000_000,
            pixelWidth: 1920,
            pixelHeight: 1080,
            durationSeconds: 60.0,
            nominalFrameRate: 30.0,
            fileExtension: "mkv",
            videoCodec: "vp9",
            videoBitRateBps: 7_800_000,
            audioCodec: "opus",
            audioBitRateBps: 192_000
        )
        let mpegAuto = OutputSizeEstimator.estimateVideo(
            sources: [videoSource],
            parameters: .init(
                outputFileExtension: "mpg",
                videoEncoder: .auto,
                qualityPreset: .balanced,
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
        let mpegH264 = OutputSizeEstimator.estimateVideo(
            sources: [videoSource],
            parameters: .init(
                outputFileExtension: "mpg",
                videoEncoder: .h264GPU,
                qualityPreset: .balanced,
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
        #expect(mpegAuto == mpegH264)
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

    @Test func lightweightContainerHeaderProbeParsesID3TaggedFLACAndMatchesOGGSerial() throws {
        let tempDir = URL.temporaryDirectory
            .appending(path: "HeaderProbeEdgeTest-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // 1) ID3v2-tagged FLAC (10-byte ID3 header + 16-byte tag body + fLaC STREAMINFO)
        let id3FlacURL = tempDir.appending(path: "tagged.flac")
        var id3Flac = Data([0x49, 0x44, 0x33, 0x03, 0x00, 0x00, 0x00, 0x00, 0x00, 0x10])
        id3Flac.append(Data(repeating: 0x20, count: 16))
        id3Flac.append(contentsOf: [0x66, 0x4C, 0x61, 0x43, 0x80, 0x00, 0x00, 0x22])
        id3Flac.append(Data(repeating: 0, count: 10))
        let packed: UInt64 = (UInt64(44_100) << 44) | (UInt64(1) << 41) | (UInt64(15) << 36) | UInt64(4_410_000)
        for shift in stride(from: 56, through: 0, by: -8) {
            id3Flac.append(UInt8((packed >> shift) & 0xFF))
        }
        id3Flac.append(Data(repeating: 0, count: 16))
        try id3Flac.write(to: id3FlacURL)

        let id3Probed = LightweightContainerHeaderProbe.probe(url: id3FlacURL, fileSizeBytes: Int64(id3Flac.count))
        #expect(id3Probed?.audioCodec == "flac")
        #expect(id3Probed?.audioSampleRateHz == 44_100)
        #expect(id3Probed?.audioChannelCount == 2)
        #expect(id3Probed?.audioBitsPerChannel == 16)
        #expect(abs((id3Probed?.durationSeconds ?? 0) - 100.0) < 0.01)

        // 2) Multi-stream OGG where trailing page belongs to a different logical bitstream serial
        let multiOggURL = tempDir.appending(path: "multistream.opus")
        var ogg = Data("OggS".utf8)
        ogg.append(Data([0, 2]))
        let audioGranule: UInt64 = 48_000 * 30 + 312
        for i in 0..<8 { ogg.append(UInt8((audioGranule >> (i * 8)) & 0xFF)) }
        ogg.append(contentsOf: [0x11, 0x22, 0x33, 0x44]) // serial A (audio)
        ogg.append(Data(repeating: 0, count: 8))
        ogg.append(contentsOf: [1, 19])
        ogg.append(Data("OpusHead".utf8))
        ogg.append(Data([1, 2, 0x38, 0x01]))
        ogg.append(Data(repeating: 0, count: 7))

        // Trailing page with a different serial B and bogus huge granule
        ogg.append(Data("OggS".utf8))
        ogg.append(Data([0, 4]))
        let foreignGranule: UInt64 = 48_000 * 9999
        for i in 0..<8 { ogg.append(UInt8((foreignGranule >> (i * 8)) & 0xFF)) }
        ogg.append(contentsOf: [0x99, 0x88, 0x77, 0x66]) // serial B (other stream)
        ogg.append(Data(repeating: 0, count: 8))
        ogg.append(contentsOf: [0])
        try ogg.write(to: multiOggURL)

        let multiOggProbed = LightweightContainerHeaderProbe.probe(url: multiOggURL, fileSizeBytes: Int64(ogg.count))
        #expect(multiOggProbed?.audioCodec == "opus")
        #expect(abs((multiOggProbed?.durationSeconds ?? 0) - 30.0) < 0.01)
    }

    @Test func audioAACLowSampleRateCapsExplicitBitRateToMatchEncoder() {
        let speech = OutputSizeEstimator.SourceItem(
            durationSeconds: 60.0,
            fileExtension: "wav",
            audioCodec: "pcm_s16le",
            audioSampleRateHz: 16_000,
            audioChannelCount: 1,
            audioBitsPerChannel: 16
        )
        let aac320At16k = OutputSizeEstimator.estimateAudio(
            sources: [speech],
            parameters: .init(
                outputFileExtension: "m4a",
                audioEncoder: .aac,
                explicitBitRateKbps: 320,
                sampleRateHz: 16_000,
                channelCount: 1
            )
        )!.estimatedBytes
        let aac48At16k = OutputSizeEstimator.estimateAudio(
            sources: [speech],
            parameters: .init(
                outputFileExtension: "m4a",
                audioEncoder: .aac,
                explicitBitRateKbps: 48,
                sampleRateHz: 16_000,
                channelCount: 1
            )
        )!.estimatedBytes

        #expect(aac320At16k == aac48At16k)
    }
}
