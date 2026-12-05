import Foundation

extension ContentViewModel {
    struct PreparedSingleVideoSelection {
        let sourceID: String
        let sourceURL: URL
        let preparedSourceContext: VideoConversionEngine.PreparedSourceContext
    }

    struct SelectionPreparationState {
        var preparedSingleVideoSelection: PreparedSingleVideoSelection?
    }

    struct PersistedSettingsState {
        var videoSettingsBySourceID: [String: VideoConversionSettings] = [:]
        var imageSettingsBySourceID: [String: ImageConversionSettings] = [:]
        var audioSettingsBySourceID: [String: AudioConversionSettings] = [:]
        var pendingStoredSettingsSourceIDByKind: [MediaKind: String] = [:]
        var isApplyingVideoSettings = false
        var isApplyingImageSettings = false
        var isApplyingAudioSettings = false
        let videoStorageKey = "ContentViewModel.VideoSettingsBySource"
        let imageStorageKey = "ContentViewModel.ImageSettingsBySource"
        let audioStorageKey = "ContentViewModel.AudioSettingsBySource"
    }

    struct CapabilityWarmState {
        var warmedKinds: Set<MediaKind> = []
        var inFlightKinds: Set<MediaKind> = []
        var ffmpegRuntimeIdentity: String?

        mutating func invalidateIfNeeded(for resolvedFFmpegRuntimeIdentity: String?) {
            guard ffmpegRuntimeIdentity != resolvedFFmpegRuntimeIdentity else { return }
            ffmpegRuntimeIdentity = resolvedFFmpegRuntimeIdentity
            warmedKinds.removeAll()
            inFlightKinds.removeAll()
        }

        mutating func markNeedsWarm(for kinds: [MediaKind]) {
            warmedKinds.subtract(kinds)
        }

        func pendingKinds(in requestedKinds: [MediaKind]) -> [MediaKind] {
            requestedKinds.filter { !warmedKinds.contains($0) }
        }

        mutating func mergeInFlightKinds(_ kinds: [MediaKind]) -> [MediaKind] {
            inFlightKinds.formUnion(kinds)
            inFlightKinds.subtract(warmedKinds)
            var merged = kinds.filter { !warmedKinds.contains($0) }
            for kind in MediaKind.allCases where inFlightKinds.contains(kind) && !merged.contains(kind) {
                merged.append(kind)
            }
            return merged
        }

        mutating func markWarmed(_ kinds: [MediaKind], ffmpegRuntimeIdentity: String?) {
            self.ffmpegRuntimeIdentity = ffmpegRuntimeIdentity
            warmedKinds.formUnion(kinds)
            inFlightKinds.subtract(kinds)
        }
    }

    struct TaskState {
        struct PreflightTaskEntry {
            let token: UUID
            let task: Task<Void, Never>
        }

        var sourceAnalysisTask: Task<Void, Never>?
        var conversionTask: Task<Void, Never>?
        var imageSourceAnalysisTask: Task<Void, Never>?
        var imageConversionTask: Task<Void, Never>?
        var audioSourceAnalysisTask: Task<Void, Never>?
        var audioConversionTask: Task<Void, Never>?
        var pendingVideoSelectionAnalysisTask: Task<Void, Never>?
        var pendingImageSelectionAnalysisTask: Task<Void, Never>?
        var pendingAudioSelectionAnalysisTask: Task<Void, Never>?
        var pendingVideoSettingsSaveTask: Task<Void, Never>?
        var pendingImageSettingsSaveTask: Task<Void, Never>?
        var pendingAudioSettingsSaveTask: Task<Void, Never>?
        var capabilityBootstrapTask: Task<Void, Never>?
        var preflightTasksByKind: [MediaKind: PreflightTaskEntry] = [:]
        #if os(iOS)
        var activeBackgroundSessionsByKind: [MediaKind: IOSContinuedConversionTaskManager.Session] = [:]
        #endif

        nonisolated mutating func cancelAll() {
            sourceAnalysisTask?.cancel()
            conversionTask?.cancel()
            imageSourceAnalysisTask?.cancel()
            imageConversionTask?.cancel()
            audioSourceAnalysisTask?.cancel()
            audioConversionTask?.cancel()
            pendingVideoSelectionAnalysisTask?.cancel()
            pendingImageSelectionAnalysisTask?.cancel()
            pendingAudioSelectionAnalysisTask?.cancel()
            pendingVideoSettingsSaveTask?.cancel()
            pendingImageSettingsSaveTask?.cancel()
            pendingAudioSettingsSaveTask?.cancel()
            capabilityBootstrapTask?.cancel()
            for entry in preflightTasksByKind.values {
                entry.task.cancel()
            }
            preflightTasksByKind.removeAll()
        }
    }
}

// MARK: - MediaStateTypes

extension ContentViewModel {
    struct MediaRuntimeState<Format: Equatable>: Equatable {
        var sourceURL: URL?
        var queuedSourceURLs: [URL] = []
        var convertedURL: URL?
        var convertedURLs: [URL] = []
        var convertedOutputURLsBySourceID: [String: URL] = [:]
        var convertedOutputSizesBySourceID: [String: Int64] = [:]
        var processedSourceIDs: Set<String> = []
        var conversionErrorMessage: String?
        var sourceCompatibilityErrorMessage: String?
        var sourceCompatibilityWarningMessage: String?
        var isAnalyzingSource = false
        var isCheckingPreflight = false
        var isPreparingConversion = false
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
            isPreparingConversion = false
            isConverting = true
            isCheckingPreflight = false
            if !preserveCompletedOutputs {
                convertedURL = nil
                convertedURLs = []
                convertedOutputURLsBySourceID = [:]
                convertedOutputSizesBySourceID = [:]
            }
            processedSourceIDs = []
            conversionErrorMessage = nil
            conversionProgress = 0
            itemProgressByBatchIndex = [:]
        }

        mutating func appendConvertedOutput(
            _ outputURL: URL,
            sourceID: String,
            outputSizeBytes: Int64? = nil
        ) {
            convertedURL = outputURL
            convertedURLs.append(outputURL)
            convertedOutputURLsBySourceID[sourceID] = outputURL
            if let outputSizeBytes {
                convertedOutputSizesBySourceID[sourceID] = outputSizeBytes
            } else {
                convertedOutputSizesBySourceID.removeValue(forKey: sourceID)
            }
        }

        mutating func resetConversionOutputs() {
            convertedURL = nil
            convertedURLs = []
            convertedOutputURLsBySourceID = [:]
            convertedOutputSizesBySourceID = [:]
            processedSourceIDs = []
            conversionErrorMessage = nil
        }

        mutating func finishConversion() {
            isPreparingConversion = false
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
        var selectedVideoEncoder: VideoEncoderOption = .auto
        var selectedResolution: ResolutionOption = .original
        var selectedFrameRate: FrameRateOption = .original
        var selectedGIFPlaybackSpeed: GIFPlaybackSpeedOption = .x1_5
        var selectedVideoQuality: VideoQualityPreset = .best
        var selectedVideoBitRate: VideoBitRateOption = .auto
        var customVideoBitRate = "5000"
        var selectedAudioEncoder: AudioEncoderOption = .auto
        var selectedAudioMode: AudioModeOption = .auto
        var selectedSampleRate: SampleRateOption = .original
        var selectedAudioBitRate: AudioBitRateOption = .auto
        var selectedOutputDirectoryURL: URL?
    }

    struct ImageOptionsState: Equatable {
        var selectedOutputFormat = ImageFormatOption.fromImageIOTypeIdentifier("public.png")
        var selectedResolution: ResolutionOption = .original
        var selectedQuality: ImageQualityOption = .best
        var selectedPNGCompressionLevel: PNGCompressionLevelOption = .balanced
        var preserveAnimation = true
        var selectedOutputDirectoryURL: URL?
    }

    struct AudioOptionsState: Equatable {
        var selectedOutputFormat: AudioFormatOption = ContentViewModelSupport.defaultAudioFormat()
        var selectedOutputEncoder: AudioEncoderOption = .auto
        var selectedOutputMode: AudioModeOption = .auto
        var selectedOutputSampleRate: SampleRateOption = .original
        var selectedOutputBitRate: AudioBitRateOption = .auto
        var selectedOutputDirectoryURL: URL?
    }
}

// MARK: - MediaStateDescriptorDefinitions

extension ContentViewModel {
    struct MediaStateDescriptor {
        let sourceURL: ReferenceWritableKeyPath<ContentViewModel, URL?>
        let queuedSourceURLs: ReferenceWritableKeyPath<ContentViewModel, [URL]>
        let convertedURL: ReferenceWritableKeyPath<ContentViewModel, URL?>
        let convertedURLs: ReferenceWritableKeyPath<ContentViewModel, [URL]>
        let convertedOutputURLsBySourceID: ReferenceWritableKeyPath<ContentViewModel, [String: URL]>
        let convertedOutputSizesBySourceID: ReferenceWritableKeyPath<ContentViewModel, [String: Int64]>
        let processedSourceIDs: ReferenceWritableKeyPath<ContentViewModel, Set<String>>
        let conversionErrorMessage: ReferenceWritableKeyPath<ContentViewModel, String?>
        let compatibilityErrorMessage: ReferenceWritableKeyPath<ContentViewModel, String?>
        let compatibilityWarningMessage: ReferenceWritableKeyPath<ContentViewModel, String?>
        let isAnalyzing: ReferenceWritableKeyPath<ContentViewModel, Bool>
        let isCheckingPreflight: ReferenceWritableKeyPath<ContentViewModel, Bool>
        let isPreparingConversion: ReferenceWritableKeyPath<ContentViewModel, Bool>
        let isConverting: ReferenceWritableKeyPath<ContentViewModel, Bool>
        let progress: ReferenceWritableKeyPath<ContentViewModel, Double>
        let currentBatchIndex: ReferenceWritableKeyPath<ContentViewModel, Int>
        let totalBatchCount: ReferenceWritableKeyPath<ContentViewModel, Int>
        let analysisTask: ReferenceWritableKeyPath<ContentViewModel, Task<Void, Never>?>
        let conversionTask: ReferenceWritableKeyPath<ContentViewModel, Task<Void, Never>?>
        let pendingSelectionAnalysisTask: ReferenceWritableKeyPath<ContentViewModel, Task<Void, Never>?>
    }

    static func resetImageCompatibilityMetadata(_ viewModel: ContentViewModel) {
        viewModel.updateState(\.imageRuntimeState) { state in
            state.sourceFrameCount = 0
            state.sourceHasAlpha = false
            state.anySourceIsAnimated = false
        }
    }

    static let videoStateDescriptor = MediaStateDescriptor(
        sourceURL: \.videoRuntimeState.media.sourceURL,
        queuedSourceURLs: \.videoRuntimeState.media.queuedSourceURLs,
        convertedURL: \.videoRuntimeState.media.convertedURL,
        convertedURLs: \.videoRuntimeState.media.convertedURLs,
        convertedOutputURLsBySourceID: \.videoRuntimeState.media.convertedOutputURLsBySourceID,
        convertedOutputSizesBySourceID: \.videoRuntimeState.media.convertedOutputSizesBySourceID,
        processedSourceIDs: \.videoRuntimeState.media.processedSourceIDs,
        conversionErrorMessage: \.videoRuntimeState.media.conversionErrorMessage,
        compatibilityErrorMessage: \.videoRuntimeState.media.sourceCompatibilityErrorMessage,
        compatibilityWarningMessage: \.videoRuntimeState.media.sourceCompatibilityWarningMessage,
        isAnalyzing: \.videoRuntimeState.media.isAnalyzingSource,
        isCheckingPreflight: \.videoRuntimeState.media.isCheckingPreflight,
        isPreparingConversion: \.videoRuntimeState.media.isPreparingConversion,
        isConverting: \.videoRuntimeState.media.isConverting,
        progress: \.videoRuntimeState.media.conversionProgress,
        currentBatchIndex: \.videoRuntimeState.media.currentBatchIndex,
        totalBatchCount: \.videoRuntimeState.media.totalBatchCount,
        analysisTask: \.taskState.sourceAnalysisTask,
        conversionTask: \.taskState.conversionTask,
        pendingSelectionAnalysisTask: \.taskState.pendingVideoSelectionAnalysisTask
    )

    static let imageStateDescriptor = MediaStateDescriptor(
        sourceURL: \.imageRuntimeState.media.sourceURL,
        queuedSourceURLs: \.imageRuntimeState.media.queuedSourceURLs,
        convertedURL: \.imageRuntimeState.media.convertedURL,
        convertedURLs: \.imageRuntimeState.media.convertedURLs,
        convertedOutputURLsBySourceID: \.imageRuntimeState.media.convertedOutputURLsBySourceID,
        convertedOutputSizesBySourceID: \.imageRuntimeState.media.convertedOutputSizesBySourceID,
        processedSourceIDs: \.imageRuntimeState.media.processedSourceIDs,
        conversionErrorMessage: \.imageRuntimeState.media.conversionErrorMessage,
        compatibilityErrorMessage: \.imageRuntimeState.media.sourceCompatibilityErrorMessage,
        compatibilityWarningMessage: \.imageRuntimeState.media.sourceCompatibilityWarningMessage,
        isAnalyzing: \.imageRuntimeState.media.isAnalyzingSource,
        isCheckingPreflight: \.imageRuntimeState.media.isCheckingPreflight,
        isPreparingConversion: \.imageRuntimeState.media.isPreparingConversion,
        isConverting: \.imageRuntimeState.media.isConverting,
        progress: \.imageRuntimeState.media.conversionProgress,
        currentBatchIndex: \.imageRuntimeState.media.currentBatchIndex,
        totalBatchCount: \.imageRuntimeState.media.totalBatchCount,
        analysisTask: \.taskState.imageSourceAnalysisTask,
        conversionTask: \.taskState.imageConversionTask,
        pendingSelectionAnalysisTask: \.taskState.pendingImageSelectionAnalysisTask
    )

    static let audioStateDescriptor = MediaStateDescriptor(
        sourceURL: \.audioRuntimeState.media.sourceURL,
        queuedSourceURLs: \.audioRuntimeState.media.queuedSourceURLs,
        convertedURL: \.audioRuntimeState.media.convertedURL,
        convertedURLs: \.audioRuntimeState.media.convertedURLs,
        convertedOutputURLsBySourceID: \.audioRuntimeState.media.convertedOutputURLsBySourceID,
        convertedOutputSizesBySourceID: \.audioRuntimeState.media.convertedOutputSizesBySourceID,
        processedSourceIDs: \.audioRuntimeState.media.processedSourceIDs,
        conversionErrorMessage: \.audioRuntimeState.media.conversionErrorMessage,
        compatibilityErrorMessage: \.audioRuntimeState.media.sourceCompatibilityErrorMessage,
        compatibilityWarningMessage: \.audioRuntimeState.media.sourceCompatibilityWarningMessage,
        isAnalyzing: \.audioRuntimeState.media.isAnalyzingSource,
        isCheckingPreflight: \.audioRuntimeState.media.isCheckingPreflight,
        isPreparingConversion: \.audioRuntimeState.media.isPreparingConversion,
        isConverting: \.audioRuntimeState.media.isConverting,
        progress: \.audioRuntimeState.media.conversionProgress,
        currentBatchIndex: \.audioRuntimeState.media.currentBatchIndex,
        totalBatchCount: \.audioRuntimeState.media.totalBatchCount,
        analysisTask: \.taskState.audioSourceAnalysisTask,
        conversionTask: \.taskState.audioConversionTask,
        pendingSelectionAnalysisTask: \.taskState.pendingAudioSelectionAnalysisTask
    )
}
