import Foundation

extension ContentViewModel.MediaKind {
    func compatibilityHintMessage(in viewModel: ContentViewModel) -> String? {
        viewModel.nonEmptyMessage(compatibilityWarningMessage(in: viewModel))
    }

    func outputSettingsValidationMessage<Format>(
        in viewModel: ContentViewModel,
        formatDescriptor: ContentViewModel.OutputFormatDescriptor<Format>,
        unavailableMessage: String,
        additionalValidation: () -> String? = { nil }
    ) -> String? {
        if let compatibilityError = viewModel.nonEmptyMessage(compatibilityErrorMessage(in: viewModel)) {
            return compatibilityError
        }

        if hasSelectedSource(in: viewModel) &&
            !viewModel.isSelectedOutputFormatAvailable(using: formatDescriptor) {
            return unavailableMessage
        }

        return additionalValidation()
    }

    private struct ValidationBehavior {
        let validationMessage: (ContentViewModel) -> String?
        let hintMessage: (ContentViewModel) -> String?
        let validateSourceOutputSettings: (ContentViewModel, URL) async -> String?
        let validatePreparedSourceOutputSettings: (
            ContentViewModel,
            PreparedSourceConversion,
            ContentViewModel.BatchExecutionEnvironment
        ) async -> String?
    }

    private static let validationBehaviorByKind: [Self: ValidationBehavior] = [
        .video: ValidationBehavior(
            validationMessage: { $0.videoValidationMessage() },
            hintMessage: { _ in nil },
            validateSourceOutputSettings: { viewModel, sourceURL in
                await viewModel.validateVideoSourceOutputSettings(sourceURL)
            },
            validatePreparedSourceOutputSettings: { viewModel, source, environment in
                await viewModel.validatePreparedVideoSourceOutputSettings(
                    source: source,
                    environment: environment
                )
            }
        ),
        .image: ValidationBehavior(
            validationMessage: { $0.imageValidationMessage() },
            hintMessage: { $0.imageHintMessage() },
            validateSourceOutputSettings: { viewModel, sourceURL in
                await viewModel.validateImageSourceOutputSettings(sourceURL)
            },
            validatePreparedSourceOutputSettings: { viewModel, source, environment in
                await viewModel.validatePreparedImageSourceOutputSettings(
                    source: source,
                    environment: environment
                )
            }
        ),
        .audio: ValidationBehavior(
            validationMessage: { $0.audioValidationMessage() },
            hintMessage: { $0.audioHintMessage() },
            validateSourceOutputSettings: { viewModel, sourceURL in
                await viewModel.validateAudioSourceOutputSettings(sourceURL)
            },
            validatePreparedSourceOutputSettings: { viewModel, source, environment in
                await viewModel.validatePreparedAudioSourceOutputSettings(
                    source: source,
                    environment: environment
                )
            }
        )
    ]

    private var validationBehavior: ValidationBehavior {
        Self.validationBehaviorByKind[self] ?? Self.validationBehaviorByKind[.video]!
    }

    func validationMessage(in viewModel: ContentViewModel) -> String? {
        validationBehavior.validationMessage(viewModel)
    }

    func hintMessage(in viewModel: ContentViewModel) -> String? {
        validationBehavior.hintMessage(viewModel)
    }

    func validateSourceOutputSettings(
        in viewModel: ContentViewModel,
        sourceURL: URL
    ) async -> String? {
        await validationBehavior.validateSourceOutputSettings(viewModel, sourceURL)
    }

    func validatePreparedSourceOutputSettings(
        in viewModel: ContentViewModel,
        source: PreparedSourceConversion,
        environment: ContentViewModel.BatchExecutionEnvironment
    ) async -> String? {
        await validationBehavior.validatePreparedSourceOutputSettings(
            viewModel,
            source,
            environment
        )
    }
}

// MARK: - OutputValidationSupport

extension ContentViewModel {
    enum PreparedSourceOutputValidationResult {
        case handled(String?)
        case unavailable
    }

    func nonEmptyMessage(_ message: String?) -> String? {
        guard let message, !message.isEmpty else { return nil }
        return message
    }

    func firstNonEmptyMessage(_ messages: String?...) -> String? {
        for message in messages {
            if let message = nonEmptyMessage(message) {
                return message
            }
        }
        return nil
    }

    func validateOutputFormatAvailability<Capability, Format>(
        for sourceURL: URL,
        selectedFormatNormalizedID: String,
        unavailableMessage: String,
        fetchCapabilities: (URL) async -> Capability,
        availableFormats: (Capability) -> [Format],
        errorMessage: (Capability) -> String?,
        formatNormalizedID: (Format) -> String,
        additionalValidation: (Capability) -> String? = { _ in nil }
    ) async -> String? {
        let capabilities = await SecurityScopedResourceAccess.withAccess(to: sourceURL) {
            await fetchCapabilities(sourceURL)
        }
        return validateResolvedOutputFormatAvailability(
            capabilities: capabilities,
            selectedFormatNormalizedID: selectedFormatNormalizedID,
            unavailableMessage: unavailableMessage,
            availableFormats: availableFormats,
            errorMessage: errorMessage,
            formatNormalizedID: formatNormalizedID,
            additionalValidation: additionalValidation
        )
    }

    func validateResolvedOutputFormatAvailability<Capability, Format>(
        capabilities: Capability,
        selectedFormatNormalizedID: String,
        unavailableMessage: String,
        availableFormats: (Capability) -> [Format],
        errorMessage: (Capability) -> String?,
        formatNormalizedID: (Format) -> String,
        additionalValidation: (Capability) -> String? = { _ in nil }
    ) -> String? {
        if let error = errorMessage(capabilities) {
            return error
        }

        let isFormatAvailable = availableFormats(capabilities).contains {
            formatNormalizedID($0) == selectedFormatNormalizedID
        }
        if !isFormatAvailable {
            return unavailableMessage
        }

        if let extraValidationMessage = additionalValidation(capabilities) {
            return extraValidationMessage
        }

        return nil
    }

    func validateCachedOutputFormatAvailability<Capability, Format>(
        capabilities: Capability,
        selectedFormatNormalizedID: String,
        unavailableMessage: String,
        availableFormats: (Capability) -> [Format],
        errorMessage: (Capability) -> String?,
        formatNormalizedID: (Format) -> String,
        additionalValidation: (Capability) -> String? = { _ in nil }
    ) -> String? {
        validateResolvedOutputFormatAvailability(
            capabilities: capabilities,
            selectedFormatNormalizedID: selectedFormatNormalizedID,
            unavailableMessage: unavailableMessage,
            availableFormats: availableFormats,
            errorMessage: errorMessage,
            formatNormalizedID: formatNormalizedID,
            additionalValidation: additionalValidation
        )
    }
}

// MARK: - VideoOutputValidation

extension ContentViewModel {
    func videoFFmpegRequirementMessage() -> String? {
        guard videoEncodingSelectionState.requiresFFmpeg,
              !VideoConversionEngine.isFFmpegAvailable(using: services.ffmpegRuntimeProvider) else {
            return nil
        }

        return String(localized: "Selected output settings require ffmpeg. Install ffmpeg or reset advanced options to Auto/Original.")
    }

    func customVideoBitRateValidationMessage() -> String? {
        let selection = videoEncodingSelectionState
        guard selection.shouldShowVideoBitRateOption,
              selection.selectedVideoBitRate == .custom,
              selection.normalizedCustomVideoBitRateKbps == nil else {
            return nil
        }

        return String(localized: "Please enter an integer greater than 1 for Custom Bitrate (Kbps).")
    }

    func videoValidationMessage() -> String? {
        firstNonEmptyMessage(
            videoRuntimeState.media.sourceURL != nil ? videoFFmpegRequirementMessage() : nil,
            customVideoBitRateValidationMessage()
        ) ?? MediaKind.video.outputSettingsValidationMessage(
            in: self,
            formatDescriptor: Self.videoOutputFormatDescriptor,
            unavailableMessage: String(localized: "Selected container is not available for this source.")
        ) {
            let selection = videoEncodingSelectionState
            return firstNonEmptyMessage(
                unavailableOptionMessage(
                    selection.selectedVideoEncoder,
                    in: selection.videoEncoderOptions,
                    message: String(localized: "Selected video encoder is not available for this format.")
                ),
                selection.audioSettings.isEnabled
                    ? unavailableSelectedAudioEncoderMessage(selection.audioSettings)
                    : nil
            )
        }
    }

    func validateVideoSourceOutputSettings(_ sourceURL: URL) async -> String? {
        if let message = videoFFmpegRequirementMessage() {
            return message
        }

        return await validateOutputFormatAvailability(
            for: sourceURL,
            selectedFormatNormalizedID: selectedOutputFormatNormalizedID(
                using: Self.videoOutputFormatDescriptor
            ),
            unavailableMessage: String(localized: "Selected container is not available for this source."),
            fetchCapabilities: { [runtimeProvider = services.ffmpegRuntimeProvider] in
                await VideoConversionEngine.sourceCapabilities(
                    for: $0,
                    runtimeProvider: runtimeProvider
                )
            },
            availableFormats: { $0.availableOutputFormats },
            errorMessage: { $0.errorMessage },
            formatNormalizedID: Self.videoOutputFormatDescriptor.formatNormalizedID
        )
    }

    func validatePreparedVideoSourceOutputSettings(
        source: PreparedSourceConversion,
        environment: BatchExecutionEnvironment
    ) async -> String? {
        guard let cached = environment.preparedVideoSources[source.sourceID] else {
            return await validateVideoSourceOutputSettings(source.sourceURL)
        }

        if let message = videoFFmpegRequirementMessage() {
            return message
        }

        return validateCachedOutputFormatAvailability(
            capabilities: cached.sourceCapabilities,
            selectedFormatNormalizedID: selectedOutputFormatNormalizedID(
                using: Self.videoOutputFormatDescriptor
            ),
            unavailableMessage: String(localized: "Selected container is not available for this source."),
            availableFormats: { $0.availableOutputFormats },
            errorMessage: { $0.errorMessage },
            formatNormalizedID: { $0.normalizedID }
        )
    }
}

// MARK: - AudioOutputValidation

extension ContentViewModel {
    func unavailableOptionMessage<Option: Equatable>(
        _ selectedOption: Option,
        in availableOptions: [Option],
        message: String
    ) -> String? {
        guard !availableOptions.contains(selectedOption) else { return nil }
        return message
    }

    func unavailableSelectedAudioEncoderMessage(_ selection: AudioEncodingSelectionState) -> String? {
        unavailableOptionMessage(
            selection.selectedEncoder,
            in: selection.encoderOptions,
            message: String(localized: "Selected audio encoder is not available for this format.")
        )
    }

    func audioHintMessage() -> String? {
        MediaKind.audio.compatibilityHintMessage(in: self)
    }

    func audioValidationMessage() -> String? {
        MediaKind.audio.outputSettingsValidationMessage(
            in: self,
            formatDescriptor: Self.audioOutputFormatDescriptor,
            unavailableMessage: String(localized: "Selected output format is not available for this source.")
        ) {
            unavailableSelectedAudioEncoderMessage(audioOutputEncodingSelectionState)
        }
    }

    func validateAudioSourceOutputSettings(_ sourceURL: URL) async -> String? {
        await validateOutputFormatAvailability(
            for: sourceURL,
            selectedFormatNormalizedID: selectedOutputFormatNormalizedID(
                using: Self.audioOutputFormatDescriptor
            ),
            unavailableMessage: String(localized: "Selected output format is not available for this source."),
            fetchCapabilities: { [runtimeProvider = services.ffmpegRuntimeProvider] in
                await VideoConversionEngine.sourceCapabilitiesForAudio(
                    for: $0,
                    runtimeProvider: runtimeProvider
                )
            },
            availableFormats: { $0.availableOutputFormats },
            errorMessage: { $0.errorMessage },
            formatNormalizedID: Self.audioOutputFormatDescriptor.formatNormalizedID
        )
    }

    func validatePreparedAudioSourceOutputSettings(
        source: PreparedSourceConversion,
        environment: BatchExecutionEnvironment
    ) async -> String? {
        guard let cached = environment.preparedAudioCapabilities[source.sourceID] else {
            return await validateAudioSourceOutputSettings(source.sourceURL)
        }

        return validateCachedOutputFormatAvailability(
            capabilities: cached,
            selectedFormatNormalizedID: selectedOutputFormatNormalizedID(
                using: Self.audioOutputFormatDescriptor
            ),
            unavailableMessage: String(localized: "Selected output format is not available for this source."),
            availableFormats: { $0.availableOutputFormats },
            errorMessage: { $0.errorMessage },
            formatNormalizedID: { $0.normalizedID }
        )
    }
}

// MARK: - ImageOutputValidation

extension ContentViewModel {
    func imageAnimationExportValidationMessage(isAnimated: Bool) -> String? {
        guard isAnimated,
              imageOptionsState.preserveAnimation,
              imageOptionsState.selectedOutputFormat.supportsAnimation,
              !ImageConversionEngine.isFFmpegAvailable(using: services.ffmpegRuntimeProvider) else {
            return nil
        }

        return String(localized: "Animated output requires ffmpeg for the selected format.")
    }

    func imageHintMessage() -> String? {
        firstNonEmptyMessage(
            imageSourceIsAnimated && !imageOptionsState.selectedOutputFormat.supportsAnimation
                ? String(localized: "This format exports only the first frame for animated sources.")
                : nil,
            shouldShowPreserveAnimationOption && !ImageConversionEngine.isFFmpegAvailable(using: services.ffmpegRuntimeProvider)
                ? String(localized: "ffmpeg is required to preserve animation.")
                : nil
        )
    }

    func imageValidationMessage() -> String? {
        MediaKind.image.outputSettingsValidationMessage(
            in: self,
            formatDescriptor: Self.imageOutputFormatDescriptor,
            unavailableMessage: String(localized: "Selected output format is not available for this source.")
        ) {
            imageAnimationExportValidationMessage(isAnimated: imageSourceIsAnimated)
        }
    }

    func validateImageSourceOutputSettings(_ sourceURL: URL) async -> String? {
        await validateOutputFormatAvailability(
            for: sourceURL,
            selectedFormatNormalizedID: selectedOutputFormatNormalizedID(
                using: Self.imageOutputFormatDescriptor
            ),
            unavailableMessage: String(localized: "Selected output format is not available for this source."),
            fetchCapabilities: { [runtimeProvider = services.ffmpegRuntimeProvider] in
                await ImageConversionEngine.sourceCapabilities(
                    for: $0,
                    runtimeProvider: runtimeProvider
                )
            },
            availableFormats: { $0.availableOutputFormats },
            errorMessage: { $0.errorMessage },
            formatNormalizedID: Self.imageOutputFormatDescriptor.formatNormalizedID,
            additionalValidation: { capabilities in
                imageAnimationExportValidationMessage(isAnimated: capabilities.frameCount > 1)
            }
        )
    }

    func validatePreparedImageSourceOutputSettings(
        source: PreparedSourceConversion,
        environment: BatchExecutionEnvironment
    ) async -> String? {
        guard let cached = environment.preparedImageCapabilities[source.sourceID] else {
            return await validateImageSourceOutputSettings(source.sourceURL)
        }

        return validateCachedOutputFormatAvailability(
            capabilities: cached,
            selectedFormatNormalizedID: selectedOutputFormatNormalizedID(
                using: Self.imageOutputFormatDescriptor
            ),
            unavailableMessage: String(localized: "Selected output format is not available for this source."),
            availableFormats: { $0.availableOutputFormats },
            errorMessage: { $0.errorMessage },
            formatNormalizedID: { $0.normalizedID },
            additionalValidation: { capabilities in
                imageAnimationExportValidationMessage(isAnimated: capabilities.frameCount > 1)
            }
        )
    }
}
