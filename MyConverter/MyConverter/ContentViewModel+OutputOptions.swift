import Foundation

extension ContentViewModel {
    func resolvedVideoBitRateKbps() throws -> Int? {
        let selection = videoEncodingSelectionState
        guard selection.shouldShowVideoBitRateOption else { return nil }

        switch selection.selectedVideoBitRate {
        case .auto:
            return nil
        case .custom:
            guard let custom = selection.normalizedCustomVideoBitRateKbps else {
                throw ConversionError.invalidCustomVideoBitRate(selection.customVideoBitRate)
            }
            return custom
        default:
            return selection.selectedVideoBitRate.kbps
        }
    }

    func buildVideoOutputSettings() throws -> VideoOutputSettings {
        let selection = videoEncodingSelectionState
        let audioSettings = resolvedAudioEncodingSettings(selection.audioSettings)

        return VideoOutputSettings(
            containerFormat: selection.selectedOutputFormat,
            videoCodecCandidates: selection.selectedVideoEncoder.codecCandidates,
            useHEVCTag: selection.selectedVideoEncoder.usesHEVCCodec,
            resolution: optionalValue(
                when: selection.shouldShowVideoTransformOptions,
                selection.selectedResolution.dimensions
            ),
            frameRate: optionalValue(
                when: selection.shouldShowVideoTransformOptions,
                selection.selectedFrameRate.fps
            ),
            gifPlaybackSpeed: optionalValue(
                when: selection.shouldShowGIFPlaybackSpeedOption,
                selection.selectedGIFPlaybackSpeed.multiplier
            ),
            videoQuality: selection.selectedVideoQuality,
            videoBitRateKbps: try resolvedVideoBitRateKbps(),
            audioCodecCandidates: audioSettings.codecCandidates,
            audioChannels: audioSettings.channels,
            sampleRate: audioSettings.sampleRate,
            audioBitRateKbps: audioSettings.bitRateKbps
        )
    }

    func buildImageOutputSettings(sourceIsAnimated: Bool? = nil) -> ImageOutputSettings {
        return ImageOutputSettings(
            containerFormat: imageOptionsState.selectedOutputFormat,
            resolution: imageOptionsState.selectedResolution.dimensions,
            compressionQuality: optionalValue(
                when: imageOptionsState.selectedOutputFormat.supportsCompressionQuality,
                imageOptionsState.selectedQuality.compressionQuality
            ),
            pngCompressionLevel: optionalValue(
                when: imageOptionsState.selectedOutputFormat.supportsPNGCompressionLevel,
                imageOptionsState.selectedPNGCompressionLevel.level
            ),
            preserveAnimation: imageOptionsState.preserveAnimation,
            sourceIsAnimated: sourceIsAnimated ?? imageSourceIsAnimated,
            sourceHasAlpha: imageRuntimeState.sourceHasAlpha
        )
    }

    func buildAudioOutputSettings() -> AudioOutputSettings {
        let format = audioOptionsState.selectedOutputFormat
        let selection = audioOutputEncodingSelectionState
        let audioSettings = resolvedAudioEncodingSettings(selection)
        let formatCodecCandidates = selection.selectedEncoder.codecCandidates(for: format)

        return AudioOutputSettings(
            containerFormat: format,
            audioCodecCandidates: formatCodecCandidates,
            audioChannels: audioSettings.channels,
            sampleRate: audioSettings.sampleRate,
            audioBitRateKbps: audioSettings.bitRateKbps
        )
    }
}

// MARK: - AudioOutputOptions

extension ContentViewModel {
    var audioOutputFormatOptions: [AudioFormatOption] {
        availableOutputFormatOptions(using: Self.audioOutputFormatDescriptor)
    }

    var audioOutputEncoderOptions: [AudioEncoderOption] {
        audioOutputEncodingSelectionState.encoderOptions
    }

    var shouldShowAudioOutputSampleRateOption: Bool {
        audioOptionsState.selectedOutputEncoder.supportsSampleRate
    }

    var shouldShowAudioOutputBitRateOption: Bool {
        audioOptionsState.selectedOutputEncoder.supportsAudioBitRate
    }
}

// MARK: - ImageOutputOptions

extension ContentViewModel {
    var imageSourceIsAnimated: Bool {
        imageRuntimeState.anySourceIsAnimated || imageRuntimeState.sourceFrameCount > 1
    }

    var imageOutputFormatOptions: [ImageFormatOption] {
        availableOutputFormatOptions(using: Self.imageOutputFormatDescriptor)
    }

    var shouldShowImageQualityOption: Bool {
        imageOptionsState.selectedOutputFormat.supportsCompressionQuality
    }

    var shouldShowPNGCompressionOption: Bool {
        imageOptionsState.selectedOutputFormat.supportsPNGCompressionLevel
    }

    var shouldShowPreserveAnimationOption: Bool {
        imageSourceIsAnimated && imageOptionsState.selectedOutputFormat.supportsAnimation
    }
}

// MARK: - OutputFormatDescriptors

extension ContentViewModel {
    struct OutputFormatDescriptor<Format> {
        let sourceURL: ReferenceWritableKeyPath<ContentViewModel, URL?>
        let availableFormats: ReferenceWritableKeyPath<ContentViewModel, [Format]>
        let selectedFormat: ReferenceWritableKeyPath<ContentViewModel, Format>
        let applyingSettingsFlag: ReferenceWritableKeyPath<ContentViewModel, Bool>
        let placeholderFormats: () -> [Format]
        let formatNormalizedID: (Format) -> String
        let formatDisplayName: (Format) -> String
        let formatFileExtension: (Format) -> String
        let preferredSelection: ([Format]) -> Format?
    }

    static let videoOutputFormatDescriptor = OutputFormatDescriptor(
        sourceURL: \.videoRuntimeState.media.sourceURL,
        availableFormats: \.videoRuntimeState.media.availableOutputFormats,
        selectedFormat: \.videoOptionsState.selectedOutputFormat,
        applyingSettingsFlag: \.settingsState.isApplyingVideoSettings,
        placeholderFormats: { ContentViewModelSupport.placeholderVideoFormats() },
        formatNormalizedID: { $0.normalizedID },
        formatDisplayName: { $0.displayName },
        formatFileExtension: { $0.fileExtension },
        preferredSelection: VideoFormatOption.defaultSelection(from:)
    )

    static let imageOutputFormatDescriptor = OutputFormatDescriptor(
        sourceURL: \.imageRuntimeState.media.sourceURL,
        availableFormats: \.imageRuntimeState.media.availableOutputFormats,
        selectedFormat: \.imageOptionsState.selectedOutputFormat,
        applyingSettingsFlag: \.settingsState.isApplyingImageSettings,
        placeholderFormats: { ContentViewModelSupport.placeholderImageFormats() },
        formatNormalizedID: { $0.normalizedID },
        formatDisplayName: { $0.displayName },
        formatFileExtension: { $0.fileExtension },
        preferredSelection: { $0.first }
    )

    static let audioOutputFormatDescriptor = OutputFormatDescriptor(
        sourceURL: \.audioRuntimeState.media.sourceURL,
        availableFormats: \.audioRuntimeState.media.availableOutputFormats,
        selectedFormat: \.audioOptionsState.selectedOutputFormat,
        applyingSettingsFlag: \.settingsState.isApplyingAudioSettings,
        placeholderFormats: { ContentViewModelSupport.placeholderAudioFormats() },
        formatNormalizedID: { $0.normalizedID },
        formatDisplayName: { $0.displayName },
        formatFileExtension: { $0.fileExtension },
        preferredSelection: AudioFormatOption.defaultSelection(from:)
    )
}

// MARK: - OutputFormatSelectionSupport

extension ContentViewModel {
    func withSettingsApplicationFlag(
        _ keyPath: ReferenceWritableKeyPath<ContentViewModel, Bool>,
        operation: () -> Void
    ) {
        let previousValue = self[keyPath: keyPath]
        self[keyPath: keyPath] = true
        defer { self[keyPath: keyPath] = previousValue }
        operation()
    }

    func outputFormatValue<Format, Value>(
        using descriptor: OutputFormatDescriptor<Format>,
        _ keyPath: KeyPath<OutputFormatDescriptor<Format>, ReferenceWritableKeyPath<ContentViewModel, Value>>
    ) -> Value {
        self[keyPath: descriptor[keyPath: keyPath]]
    }

    func selectedOutputFormat<Format>(
        using descriptor: OutputFormatDescriptor<Format>
    ) -> Format {
        outputFormatValue(using: descriptor, \.selectedFormat)
    }

    func availableOutputFormatOptions<Format>(
        using descriptor: OutputFormatDescriptor<Format>
    ) -> [Format] {
        let sourceURL = outputFormatValue(using: descriptor, \.sourceURL)
        let availableFormats = outputFormatValue(using: descriptor, \.availableFormats)
        if sourceURL == nil && availableFormats.isEmpty {
            return descriptor.placeholderFormats()
        }
        return availableFormats
    }

    func isSelectedOutputFormatAvailable<Format>(
        using descriptor: OutputFormatDescriptor<Format>
    ) -> Bool {
        let selectedFormat = selectedOutputFormat(using: descriptor)
        return outputFormatValue(using: descriptor, \.availableFormats).contains {
            descriptor.formatNormalizedID($0) == descriptor.formatNormalizedID(selectedFormat)
        }
    }

    func selectedOutputFormatNormalizedID<Format>(
        using descriptor: OutputFormatDescriptor<Format>
    ) -> String {
        descriptor.formatNormalizedID(selectedOutputFormat(using: descriptor))
    }

    func selectedOutputFormatDisplayName<Format>(
        using descriptor: OutputFormatDescriptor<Format>
    ) -> String {
        descriptor.formatDisplayName(selectedOutputFormat(using: descriptor))
    }

    func selectedOutputFormatFileExtension<Format>(
        using descriptor: OutputFormatDescriptor<Format>
    ) -> String {
        descriptor.formatFileExtension(selectedOutputFormat(using: descriptor))
    }

    func selectedOutputFormatLabel<Format>(
        using descriptor: OutputFormatDescriptor<Format>
    ) -> String {
        "\(selectedOutputFormatDisplayName(using: descriptor)) (.\(selectedOutputFormatFileExtension(using: descriptor)))"
    }

    func ensureSelectedOutputFormatIsAvailable<Format>(
        using descriptor: OutputFormatDescriptor<Format>
    ) {
        let options = availableOutputFormatOptions(using: descriptor)
        guard !options.isEmpty else { return }
        let current = selectedOutputFormat(using: descriptor)
        guard !options.contains(where: {
            descriptor.formatNormalizedID($0) == descriptor.formatNormalizedID(current)
        }),
        let preferred = descriptor.preferredSelection(options) else {
            return
        }
        self[keyPath: descriptor.selectedFormat] = preferred
    }

    func applyAvailableOutputFormats<Format>(
        _ formats: [Format],
        using descriptor: OutputFormatDescriptor<Format>,
        postApply: () -> Void = {}
    ) {
        let resolvedSelection: Format?
        if formats.isEmpty {
            resolvedSelection = nil
        } else {
            let current = selectedOutputFormat(using: descriptor)
            if let matching = formats.first(where: {
                descriptor.formatNormalizedID($0) == descriptor.formatNormalizedID(current)
            }) {
                resolvedSelection = matching
            } else {
                resolvedSelection = descriptor.preferredSelection(formats)
            }
        }

        withSettingsApplicationFlag(descriptor.applyingSettingsFlag) {
            self[keyPath: descriptor.availableFormats] = formats
            if let selected = resolvedSelection {
                self[keyPath: descriptor.selectedFormat] = selected
            }

            postApply()
        }
    }

    func applyStoredOutputFormatSettings<Format>(
        using descriptor: OutputFormatDescriptor<Format>,
        applyingFlagKeyPath: ReferenceWritableKeyPath<ContentViewModel, Bool>,
        storedFormatID: String,
        normalizeStoredID: (String) -> String?,
        applyAdditionalSettings: () -> Void,
        postApply: () -> Void
    ) {
        withSettingsApplicationFlag(applyingFlagKeyPath) {
            if let normalizedStoredID = normalizeStoredID(storedFormatID),
               let matchingFormat = availableOutputFormatOptions(using: descriptor).first(
                    where: { descriptor.formatNormalizedID($0) == normalizedStoredID }
               ) {
                self[keyPath: descriptor.selectedFormat] = matchingFormat
            }
            applyAdditionalSettings()
            postApply()
        }
    }
}
