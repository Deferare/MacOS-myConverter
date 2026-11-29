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
        let isStreamCopy = selection.selectedVideoEncoder.isStreamCopy

        return VideoOutputSettings(
            containerFormat: selection.selectedOutputFormat,
            videoCodecCandidates: selection.selectedVideoEncoder.codecCandidates,
            prefersStreamCopy: isStreamCopy,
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
            videoBitRateKbps: isStreamCopy ? nil : try resolvedVideoBitRateKbps(),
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
        let isStreamCopy = selection.selectedEncoder.isStreamCopy
        let formatCodecCandidates = selection.selectedEncoder.codecCandidates(for: format)

        return AudioOutputSettings(
            containerFormat: format,
            audioCodecCandidates: formatCodecCandidates,
            prefersStreamCopy: isStreamCopy,
            audioChannels: isStreamCopy ? nil : audioSettings.channels,
            sampleRate: isStreamCopy ? nil : audioSettings.sampleRate,
            audioBitRateKbps: isStreamCopy ? nil : audioSettings.bitRateKbps
        )
    }
}
