import Foundation

extension ContentViewModel {
    var videoAudioEncoderSelectionOptions: [AudioEncoderOption] {
        videoAudioEncoderOptions(
            for: videoOptionsState.selectedOutputFormat,
            availableEncoders: videoRuntimeState.availableAudioEncoders
        )
    }

    var audioOutputEncoderSelectionOptions: [AudioEncoderOption] {
        audioOutputEncoderOptions(
            for: audioOptionsState.selectedOutputFormat,
            availableEncoders: audioRuntimeState.availableOutputEncoders
        )
    }

    func refreshVideoCodecOptions() {
        let format = videoOptionsState.selectedOutputFormat
        let resolvedVideoEncoders = VideoConversionEngine.availableVideoEncoders(
            for: format,
            runtimeProvider: services.ffmpegRuntimeProvider
        )
        let resolvedAudioEncoders = VideoConversionEngine.availableAudioEncoders(
            for: format,
            runtimeProvider: services.ffmpegRuntimeProvider
        )
        let resolvedVideoEncoderOptions = resolvedOptions(
            resolvedVideoEncoders,
            autoOption: VideoEncoderOption.auto,
            includesAutoOption: format.avFileType != nil
        )
        let resolvedAudioEncoderOptions = videoAudioEncoderOptions(
            for: format,
            availableEncoders: resolvedAudioEncoders
        )

        videoRuntimeState.availableVideoEncoders = resolvedVideoEncoders
        videoRuntimeState.availableAudioEncoders = resolvedAudioEncoders

        updateState(\.videoOptionsState) { state in
            applyPreferredOptionIfNeeded(
                in: &state,
                selection: \.selectedVideoEncoder,
                options: resolvedVideoEncoderOptions,
                preferredOption: ContentViewModelSupport.preferredVideoEncoder(from:)
            )

            if format.supportsAudioTrack {
                applyPreferredOptionIfNeeded(
                    in: &state,
                    selection: \.selectedAudioEncoder,
                    options: resolvedAudioEncoderOptions,
                    preferredOption: ContentViewModelSupport.preferredAudioEncoder(from:)
                )
            }
            normalizeVideoAudioDependencies(
                in: &state,
                format: format,
                encoderOptions: resolvedAudioEncoderOptions
            )
            resetVideoBitRateIfNeeded(in: &state)
        }
    }

    func applyPlaceholderVideoCodecOptions() {
        let format = videoOptionsState.selectedOutputFormat
        let placeholderEncoders = ContentViewModelSupport.placeholderVideoEncoders(for: format)
        videoRuntimeState.availableVideoEncoders = placeholderEncoders
        applyVideoAudioDependencies(
            availableEncoders: ContentViewModelSupport.placeholderVideoAudioEncoders(for: format)
        )
        updateState(\.videoOptionsState) { state in
            if !placeholderEncoders.contains(state.selectedVideoEncoder) {
                state.selectedVideoEncoder = placeholderEncoders.first ?? .auto
            }
            resetVideoBitRateIfNeeded(in: &state)
        }
    }

    func refreshAudioCodecOptions() {
        applyAudioOutputDependencies(
            availableEncoders: VideoConversionEngine.availableAudioEncoders(
                for: audioOptionsState.selectedOutputFormat,
                runtimeProvider: services.ffmpegRuntimeProvider
            )
        )
    }

    func applyPlaceholderAudioCodecOptions() {
        applyAudioOutputDependencies(
            availableEncoders: ContentViewModelSupport.placeholderAudioOutputEncoders(
                for: audioOptionsState.selectedOutputFormat
            )
        )
    }

    func normalizeVideoOptionDependencies() {
        let format = videoOptionsState.selectedOutputFormat
        let encoderOptions = videoAudioEncoderOptions(
            for: format,
            availableEncoders: videoRuntimeState.availableAudioEncoders
        )
        updateState(\.videoOptionsState) { state in
            normalizeVideoAudioDependencies(
                in: &state,
                format: format,
                encoderOptions: encoderOptions
            )
            resetVideoBitRateIfNeeded(in: &state)
        }
    }

    func normalizeAudioOptionDependencies() {
        let format = audioOptionsState.selectedOutputFormat
        let encoderOptions = audioOutputEncoderOptions(
            for: format,
            availableEncoders: audioRuntimeState.availableOutputEncoders
        )
        updateState(\.audioOptionsState) { state in
            normalizeAudioOutputDependencies(
                in: &state,
                format: format,
                encoderOptions: encoderOptions
            )
        }
    }
}

// MARK: - CodecBehavior

extension ContentViewModel.MediaKind {
    private struct CodecBehavior {
        let refreshCodecOptions: (ContentViewModel) -> Void
        let applyPlaceholderCodecOptions: (ContentViewModel) -> Void
        let normalizeOptionDependencies: (ContentViewModel) -> Void
    }

    private static let codecBehaviorByKind: [Self: CodecBehavior] = [
        .video: CodecBehavior(
            refreshCodecOptions: { $0.refreshVideoCodecOptions() },
            applyPlaceholderCodecOptions: { $0.applyPlaceholderVideoCodecOptions() },
            normalizeOptionDependencies: { $0.normalizeVideoOptionDependencies() }
        ),
        .image: CodecBehavior(
            refreshCodecOptions: { _ in },
            applyPlaceholderCodecOptions: { _ in },
            normalizeOptionDependencies: { _ in }
        ),
        .audio: CodecBehavior(
            refreshCodecOptions: { $0.refreshAudioCodecOptions() },
            applyPlaceholderCodecOptions: { $0.applyPlaceholderAudioCodecOptions() },
            normalizeOptionDependencies: { $0.normalizeAudioOptionDependencies() }
        )
    ]

    private var codecBehavior: CodecBehavior {
        Self.codecBehaviorByKind[self] ?? Self.codecBehaviorByKind[.video]!
    }

    func refreshCodecOptions(in viewModel: ContentViewModel) {
        codecBehavior.refreshCodecOptions(viewModel)
    }

    func applyPlaceholderCodecOptions(to viewModel: ContentViewModel) {
        codecBehavior.applyPlaceholderCodecOptions(viewModel)
    }

    func normalizeOptionDependencies(in viewModel: ContentViewModel) {
        codecBehavior.normalizeOptionDependencies(viewModel)
    }
}

// MARK: - CodecDependencySupport

extension ContentViewModel {
    func applyPreferredOptionIfNeeded<State, Option: Equatable>(
        in state: inout State,
        selection: WritableKeyPath<State, Option>,
        options: [Option],
        preferredOption: ([Option]) -> Option?
    ) {
        if let preferredSelection = preferredOptionIfNeeded(
            current: state[keyPath: selection],
            options: options,
            preferredOption: preferredOption
        ) {
            state[keyPath: selection] = preferredSelection
        }
    }

    func preferredOptionIfNeeded<Option: Equatable>(
        current selection: Option,
        options: [Option],
        preferredOption: ([Option]) -> Option?
    ) -> Option? {
        guard !options.contains(selection) else { return selection }
        return preferredOption(options)
    }

    func resolvedAudioEncoderOptions(
        _ availableEncoders: [AudioEncoderOption],
        includesAutoOption: Bool
    ) -> [AudioEncoderOption] {
        resolvedOptions(
            availableEncoders,
            autoOption: .auto,
            includesAutoOption: includesAutoOption
        )
    }

    func videoAudioEncoderOptions(
        for format: VideoFormatOption,
        availableEncoders: [AudioEncoderOption]
    ) -> [AudioEncoderOption] {
        guard format.supportsAudioTrack else { return [] }
        return resolvedAudioEncoderOptions(
            availableEncoders,
            includesAutoOption: format.avFileType != nil
        )
    }

    func audioOutputEncoderOptions(
        for format: AudioFormatOption,
        availableEncoders: [AudioEncoderOption]
    ) -> [AudioEncoderOption] {
        resolvedAudioEncoderOptions(
            availableEncoders,
            includesAutoOption: audioRuntimeState.media.sourceURL == nil
                && format.allowsFFmpegAutomaticAudioCodec
        )
    }

    func normalizeVideoAudioDependencies(
        in state: inout VideoOptionsState,
        format: VideoFormatOption,
        encoderOptions: [AudioEncoderOption]
    ) {
        guard format.supportsAudioTrack else {
            state.selectedAudioEncoder = .auto
            state.selectedAudioMode = .auto
            state.selectedAudioBitRate = .auto
            return
        }

        applyPreferredOptionIfNeeded(
            in: &state,
            selection: \.selectedAudioEncoder,
            options: encoderOptions,
            preferredOption: ContentViewModelSupport.preferredAudioEncoder(from:)
        )
        if !state.selectedAudioEncoder.supportsAudioBitRate {
            state.selectedAudioBitRate = .auto
        }
        if !state.selectedAudioEncoder.supportedSampleRates.contains(state.selectedSampleRate) {
            state.selectedSampleRate = state.selectedAudioEncoder.supportedSampleRates.contains(.original)
                ? .original
                : .hz48000
        }
    }

    func normalizeAudioOutputDependencies(
        in state: inout AudioOptionsState,
        format: AudioFormatOption,
        encoderOptions: [AudioEncoderOption]
    ) {
        applyPreferredOptionIfNeeded(
            in: &state,
            selection: \.selectedOutputEncoder,
            options: encoderOptions,
            preferredOption: { options in
                ContentViewModelSupport.preferredAudioOutputEncoder(for: format, from: options)
            }
        )
        if !state.selectedOutputEncoder.supportsAudioBitRate {
            state.selectedOutputBitRate = .auto
        }
        if !state.selectedOutputEncoder.supportedSampleRates.contains(state.selectedOutputSampleRate) {
            state.selectedOutputSampleRate = state.selectedOutputEncoder.supportedSampleRates.contains(.original)
                ? .original
                : .hz48000
        }
    }

    func applyVideoAudioDependencies(
        availableEncoders: [AudioEncoderOption]
    ) {
        let format = videoOptionsState.selectedOutputFormat
        let encoderOptions = videoAudioEncoderOptions(
            for: format,
            availableEncoders: availableEncoders
        )

        videoRuntimeState.availableAudioEncoders = availableEncoders
        updateState(\.videoOptionsState) { state in
            normalizeVideoAudioDependencies(
                in: &state,
                format: format,
                encoderOptions: encoderOptions
            )
        }
    }

    func applyAudioOutputDependencies(
        availableEncoders: [AudioEncoderOption]
    ) {
        let format = audioOptionsState.selectedOutputFormat
        let encoderOptions = audioOutputEncoderOptions(
            for: format,
            availableEncoders: availableEncoders
        )

        audioRuntimeState.availableOutputEncoders = availableEncoders
        updateState(\.audioOptionsState) { state in
            normalizeAudioOutputDependencies(
                in: &state,
                format: format,
                encoderOptions: encoderOptions
            )
        }
    }

    func resetVideoBitRateIfNeeded(in state: inout VideoOptionsState) {
        guard !state.selectedVideoEncoder.supportsVideoBitRate else { return }
        state.selectedVideoBitRate = .auto
    }
}

// MARK: - EncodingSelectionState

extension ContentViewModel {
    struct AudioEncodingSelectionState: Equatable {
        let isEnabled: Bool
        let selectedEncoder: AudioEncoderOption
        let selectedMode: AudioModeOption
        let selectedSampleRate: SampleRateOption
        let selectedBitRate: AudioBitRateOption
        let encoderOptions: [AudioEncoderOption]
        let sampleRateOptions: [SampleRateOption]
        let shouldShowSampleRateOption: Bool
        let shouldShowBitRateOption: Bool
    }

    struct VideoEncodingSelectionState: Equatable {
        let selectedOutputFormat: VideoFormatOption
        let selectedVideoEncoder: VideoEncoderOption
        let selectedResolution: ResolutionOption
        let selectedFrameRate: FrameRateOption
        let selectedGIFPlaybackSpeed: GIFPlaybackSpeedOption
        let selectedVideoQuality: VideoQualityPreset
        let selectedVideoBitRate: VideoBitRateOption
        let customVideoBitRate: String
        let audioSettings: AudioEncodingSelectionState
        let outputFormatOptions: [VideoFormatOption]
        let videoEncoderOptions: [VideoEncoderOption]
        let shouldShowVideoEncoderOption: Bool
        let shouldShowVideoTransformOptions: Bool
        let shouldShowGIFPlaybackSpeedOption: Bool
        let shouldShowVideoQualityOption: Bool
        let shouldShowVideoBitRateOption: Bool

        var shouldShowAudioSettings: Bool {
            audioSettings.isEnabled
        }

        var normalizedCustomVideoBitRateKbps: Int? {
            let trimmed = customVideoBitRate.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }

            let sanitized = trimmed.replacingOccurrences(of: ",", with: "")
            guard let value = Int(sanitized), value > 1 else { return nil }
            return value
        }

        var requiresFFmpeg: Bool {
            if selectedOutputFormat.avFileType == nil {
                return true
            }
            if selectedOutputFormat.usesGIFPalettePipeline {
                return true
            }
            if selectedVideoEncoder != .auto {
                return true
            }
            if selectedVideoQuality != .best {
                return true
            }
            if selectedResolution != .original || selectedFrameRate != .original {
                return true
            }
            if shouldShowVideoBitRateOption && selectedVideoBitRate != .auto {
                return true
            }
            if !audioSettings.isEnabled {
                return false
            }
            if audioSettings.selectedEncoder != .auto {
                return true
            }
            if audioSettings.selectedMode != .auto {
                return true
            }
            if audioSettings.shouldShowSampleRateOption && audioSettings.selectedSampleRate != .original {
                return true
            }
            if audioSettings.shouldShowBitRateOption && audioSettings.selectedBitRate != .auto {
                return true
            }
            return false
        }
    }

    struct ResolvedAudioEncodingSettings {
        let codecCandidates: [String]
        let channels: Int?
        let sampleRate: Int?
        let bitRateKbps: Int?
    }

    func resolvedOptions<Option>(
        _ options: [Option],
        fallback: () -> [Option]
    ) -> [Option] {
        if !options.isEmpty {
            return options
        }
        return fallback()
    }

    func resolvedOptions<Option>(
        _ options: [Option],
        autoOption: Option,
        includesAutoOption: Bool
    ) -> [Option] {
        resolvedOptions(options) {
            includesAutoOption ? [autoOption] : []
        }
    }

    func optionalValue<Value>(
        when condition: Bool,
        _ value: @autoclosure () -> Value?
    ) -> Value? {
        condition ? value() : nil
    }

    func conditionalValues<Value>(
        when condition: Bool,
        _ values: @autoclosure () -> [Value]
    ) -> [Value] {
        condition ? values() : []
    }

    var videoAudioEncodingSelectionState: AudioEncodingSelectionState {
        let options = videoOptionsState
        let isEnabled = options.selectedOutputFormat.supportsAudioTrack
        return AudioEncodingSelectionState(
            isEnabled: isEnabled,
            selectedEncoder: options.selectedAudioEncoder,
            selectedMode: options.selectedAudioMode,
            selectedSampleRate: options.selectedSampleRate,
            selectedBitRate: options.selectedAudioBitRate,
            encoderOptions: conditionalValues(when: isEnabled, videoAudioEncoderSelectionOptions),
            sampleRateOptions: options.selectedAudioEncoder.supportedSampleRates,
            shouldShowSampleRateOption: isEnabled && options.selectedAudioEncoder.supportsSampleRate,
            shouldShowBitRateOption: isEnabled && options.selectedAudioEncoder.supportsAudioBitRate
        )
    }

    var audioOutputEncodingSelectionState: AudioEncodingSelectionState {
        AudioEncodingSelectionState(
            isEnabled: true,
            selectedEncoder: audioOptionsState.selectedOutputEncoder,
            selectedMode: audioOptionsState.selectedOutputMode,
            selectedSampleRate: audioOptionsState.selectedOutputSampleRate,
            selectedBitRate: audioOptionsState.selectedOutputBitRate,
            encoderOptions: audioOutputEncoderSelectionOptions,
            sampleRateOptions: audioOptionsState.selectedOutputEncoder.supportedSampleRates,
            shouldShowSampleRateOption: audioOptionsState.selectedOutputEncoder.supportsSampleRate,
            shouldShowBitRateOption: audioOptionsState.selectedOutputEncoder.supportsAudioBitRate
        )
    }

    var videoEncodingSelectionState: VideoEncodingSelectionState {
        let options = videoOptionsState
        let audioSettings = videoAudioEncodingSelectionState
        let outputFormatOptions = availableOutputFormatOptions(
            using: Self.videoOutputFormatDescriptor
        )
        let videoEncoderOptions = resolvedOptions(
            videoRuntimeState.availableVideoEncoders,
            autoOption: VideoEncoderOption.auto,
            includesAutoOption: options.selectedOutputFormat.avFileType != nil
        )

        let shouldShowBitRate = options.selectedVideoEncoder.supportsVideoBitRate
        let shouldShowQuality = !options.selectedOutputFormat.usesGIFPalettePipeline
            && (!shouldShowBitRate || options.selectedVideoBitRate == .auto)

        return VideoEncodingSelectionState(
            selectedOutputFormat: options.selectedOutputFormat,
            selectedVideoEncoder: options.selectedVideoEncoder,
            selectedResolution: options.selectedResolution,
            selectedFrameRate: options.selectedFrameRate,
            selectedGIFPlaybackSpeed: options.selectedGIFPlaybackSpeed,
            selectedVideoQuality: options.selectedVideoQuality,
            selectedVideoBitRate: options.selectedVideoBitRate,
            customVideoBitRate: options.customVideoBitRate,
            audioSettings: audioSettings,
            outputFormatOptions: outputFormatOptions,
            videoEncoderOptions: videoEncoderOptions,
            shouldShowVideoEncoderOption: options.selectedOutputFormat.supportsVideoEncoderSelection
                && videoEncoderOptions.count > 1,
            shouldShowVideoTransformOptions: true,
            shouldShowGIFPlaybackSpeedOption: options.selectedOutputFormat.usesGIFPalettePipeline,
            shouldShowVideoQualityOption: shouldShowQuality,
            shouldShowVideoBitRateOption: shouldShowBitRate
        )
    }

    func resolvedAudioEncodingSettings(
        _ selection: AudioEncodingSelectionState
    ) -> ResolvedAudioEncodingSettings {
        ResolvedAudioEncodingSettings(
            codecCandidates: conditionalValues(when: selection.isEnabled, selection.selectedEncoder.codecCandidates),
            channels: optionalValue(when: selection.isEnabled, selection.selectedMode.channelCount),
            sampleRate: optionalValue(when: selection.shouldShowSampleRateOption, selection.selectedSampleRate.hertz),
            bitRateKbps: optionalValue(when: selection.shouldShowBitRateOption, selection.selectedBitRate.kbps)
        )
    }
}
