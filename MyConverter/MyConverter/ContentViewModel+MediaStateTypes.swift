import Foundation

protocol MediaRuntimeStateContainer {
    associatedtype Format: Equatable
    var media: ContentViewModel.MediaRuntimeState<Format> { get set }
}

extension ContentViewModel {
    struct MediaRuntimeState<Format: Equatable>: Equatable {
        var sourceURL: URL?
        var queuedSourceURLs: [URL] = []
        var convertedURL: URL?
        var convertedURLs: [URL] = []
        var convertedOutputURLsBySourceID: [String: URL] = [:]
        var processedSourceIDs: Set<String> = []
        var conversionErrorMessage: String?
        var sourceCompatibilityErrorMessage: String?
        var sourceCompatibilityWarningMessage: String?
        var isAnalyzingSource = false
        var isConverting = false
        var conversionProgress: Double = 0
        var itemProgressByBatchIndex: [Int: Double] = [:]
        var currentBatchIndex = 0
        var totalBatchCount = 0
        var availableOutputFormats: [Format]

        init(availableOutputFormats: [Format]) {
            self.availableOutputFormats = availableOutputFormats
        }

        mutating func prepareForConversionStart(preserveCompletedOutputs: Bool) {
            isConverting = true
            if !preserveCompletedOutputs {
                convertedURL = nil
                convertedURLs = []
                convertedOutputURLsBySourceID = [:]
            }
            processedSourceIDs = []
            conversionErrorMessage = nil
            conversionProgress = 0
            itemProgressByBatchIndex = [:]
        }

        mutating func appendConvertedOutput(_ outputURL: URL, sourceID: String) {
            convertedURL = outputURL
            convertedURLs.append(outputURL)
            convertedOutputURLsBySourceID[sourceID] = outputURL
        }

        mutating func resetConversionOutputs() {
            convertedURL = nil
            convertedURLs = []
            convertedOutputURLsBySourceID = [:]
            processedSourceIDs = []
            conversionErrorMessage = nil
        }

        mutating func finishConversion() {
            isConverting = false
            itemProgressByBatchIndex = [:]
            currentBatchIndex = 0
            totalBatchCount = 0
        }

        mutating func resetCancelledConversion() {
            conversionProgress = 0
            itemProgressByBatchIndex = [:]
            conversionErrorMessage = nil
        }

        mutating func setCompatibilityMessages(warning: String?, error: String?) {
            sourceCompatibilityWarningMessage = warning
            sourceCompatibilityErrorMessage = error
        }

        mutating func clearActivityState(resetBatchState: Bool) {
            isAnalyzingSource = false
            if resetBatchState {
                currentBatchIndex = 0
                totalBatchCount = 0
            }
        }
    }

    struct VideoRuntimeState: Equatable {
        var media = MediaRuntimeState(
            availableOutputFormats: ContentViewModelSupport.placeholderVideoFormats()
        )
        var availableVideoEncoders: [VideoEncoderOption] = ContentViewModelSupport.placeholderVideoEncoders(
            for: ContentViewModelSupport.defaultVideoFormat()
        )
        var availableAudioEncoders: [AudioEncoderOption] = ContentViewModelSupport.placeholderVideoAudioEncoders(
            for: ContentViewModelSupport.defaultVideoFormat()
        )
    }

    struct ImageRuntimeState: Equatable {
        var media = MediaRuntimeState(
            availableOutputFormats: ContentViewModelSupport.placeholderImageFormats()
        )
        var sourceFrameCount = 0
        var sourceHasAlpha = false
        var anySourceIsAnimated = false
    }

    struct AudioRuntimeState: Equatable {
        var media = MediaRuntimeState(
            availableOutputFormats: ContentViewModelSupport.placeholderAudioFormats()
        )
        var availableOutputEncoders: [AudioEncoderOption] = ContentViewModelSupport.placeholderAudioOutputEncoders(
            for: ContentViewModelSupport.defaultAudioFormat()
        )
    }

    struct VideoOptionsState: Equatable {
        var selectedOutputFormat: VideoFormatOption = ContentViewModelSupport.defaultVideoFormat()
        var selectedVideoEncoder: VideoEncoderOption = .h264GPU
        var selectedResolution: ResolutionOption = .original
        var selectedFrameRate: FrameRateOption = .original
        var selectedGIFPlaybackSpeed: GIFPlaybackSpeedOption = .x1_5
        var selectedVideoQuality: VideoQualityPreset = .high
        var selectedVideoBitRate: VideoBitRateOption = .auto
        var customVideoBitRate = "5000"
        var selectedAudioEncoder: AudioEncoderOption = .aac
        var selectedAudioMode: AudioModeOption = .auto
        var selectedSampleRate: SampleRateOption = .original
        var selectedAudioBitRate: AudioBitRateOption = .auto
        var selectedOutputDirectoryURL: URL?
    }

    struct ImageOptionsState: Equatable {
        var selectedOutputFormat = ImageFormatOption.fromImageIOTypeIdentifier("public.png")
        var selectedResolution: ResolutionOption = .original
        var selectedQuality: ImageQualityOption = .high
        var selectedPNGCompressionLevel: PNGCompressionLevelOption = .balanced
        var preserveAnimation = true
        var selectedOutputDirectoryURL: URL?
    }

    struct AudioOptionsState: Equatable {
        var selectedOutputFormat: AudioFormatOption = ContentViewModelSupport.defaultAudioFormat()
        var selectedOutputEncoder: AudioEncoderOption = .aac
        var selectedOutputMode: AudioModeOption = .auto
        var selectedOutputSampleRate: SampleRateOption = .original
        var selectedOutputBitRate: AudioBitRateOption = .auto
        var selectedOutputDirectoryURL: URL?
    }
}

extension ContentViewModel.VideoRuntimeState: MediaRuntimeStateContainer {}
extension ContentViewModel.ImageRuntimeState: MediaRuntimeStateContainer {}
extension ContentViewModel.AudioRuntimeState: MediaRuntimeStateContainer {}
