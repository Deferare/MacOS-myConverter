import Foundation

extension ContentViewModel {
    struct SmartPresetAppliedResult: Equatable, Sendable {
        let summary: String
        let appliedBadges: [String]
        let prefersStreamCopy: Bool
        let wantsAudioOnly: Bool
        let shouldStartConversion: Bool
    }

    func applySmartPreset(
        prompt: String,
        for kind: MediaKind
    ) async throws -> SmartPresetAppliedResult {
        switch kind {
        case .video:
            let formatOptions = availableOutputFormatOptions(using: Self.videoOutputFormatDescriptor)
            let availableExtensions = Array(Set(formatOptions.map { $0.fileExtension.lowercased() })).sorted()
            let availableVideoEncoders = VideoEncoderOption.allCases.map(\.rawValue)
            let availableAudioEncoders = AudioEncoderOption.allCases.map(\.rawValue)
            let fileCount = MediaKind.video.mediaStateSnapshot(in: self).selectedFileCount
            let currentContext = "\(fileCount) video file(s) queued; format=\(videoOptionsState.selectedOutputFormat.displayName), encoder=\(videoOptionsState.selectedVideoEncoder.rawValue), resolution=\(videoOptionsState.selectedResolution.rawValue), fps=\(videoOptionsState.selectedFrameRate.rawValue), quality=\(videoOptionsState.selectedVideoQuality.rawValue)."

            let suggestion = try await SmartPresetAssistant.suggestVideo(
                prompt: prompt,
                availableExtensions: availableExtensions,
                availableVideoEncoders: availableVideoEncoders,
                availableAudioEncoders: availableAudioEncoders,
                currentSettingsContext: currentContext
            )
            return applyVideoSmartSuggestion(suggestion, formatOptions: formatOptions)

        case .image:
            let formatOptions = imageOutputFormatOptions
            let availableExtensions = Array(Set(formatOptions.map { $0.fileExtension.lowercased() })).sorted()
            let fileCount = MediaKind.image.mediaStateSnapshot(in: self).selectedFileCount
            let currentContext = "\(fileCount) image file(s) queued; format=\(imageOptionsState.selectedOutputFormat.displayName), resolution=\(imageOptionsState.selectedResolution.rawValue), quality=\(imageOptionsState.selectedQuality.rawValue)."

            let suggestion = try await SmartPresetAssistant.suggestImage(
                prompt: prompt,
                availableExtensions: availableExtensions,
                sourceIsAnimated: imageSourceIsAnimated,
                currentSettingsContext: currentContext
            )
            return applyImageSmartSuggestion(suggestion, formatOptions: formatOptions)

        case .audio:
            let formatOptions = audioOutputFormatOptions
            let availableExtensions = Array(Set(formatOptions.map { $0.fileExtension.lowercased() })).sorted()
            let availableAudioEncoders = AudioEncoderOption.allCases.map(\.rawValue)
            let fileCount = MediaKind.audio.mediaStateSnapshot(in: self).selectedFileCount
            let currentContext = "\(fileCount) audio file(s) queued; format=\(audioOptionsState.selectedOutputFormat.displayName), encoder=\(audioOptionsState.selectedOutputEncoder.rawValue), mode=\(audioOptionsState.selectedOutputMode.rawValue), bitrate=\(audioOptionsState.selectedOutputBitRate.rawValue)."

            let suggestion = try await SmartPresetAssistant.suggestAudio(
                prompt: prompt,
                availableExtensions: availableExtensions,
                availableAudioEncoders: availableAudioEncoders,
                currentSettingsContext: currentContext
            )
            return applyAudioSmartSuggestion(suggestion, formatOptions: formatOptions)
        }
    }

    // MARK: - Video Application (Partial-Update Safe)

    private func applyVideoSmartSuggestion(
        _ suggestion: SmartPresetAssistant.VideoSuggestion,
        formatOptions: [VideoFormatOption]
    ) -> SmartPresetAppliedResult {
        var badges: [String] = []

        // 1. Format first so available encoders refresh cleanly.
        if let ext = normalizeExtensionToken(suggestion.formatExtension),
           let matchedFormat = formatOptions.first(where: { $0.fileExtension.lowercased() == ext }) {
            videoOptionsState.selectedOutputFormat = matchedFormat
            badges.append(matchedFormat.displayName)
        }

        let currentSelection = videoEncodingSelectionState

        // 2. If user asked for format-only / lossless stream copy, keep encoders Auto and don't touch transforms.
        if suggestion.prefersStreamCopy && !videoOptionsState.selectedOutputFormat.usesGIFPalettePipeline {
            if currentSelection.videoEncoderOptions.contains(.auto) {
                videoOptionsState.selectedVideoEncoder = .auto
            }
            if videoOptionsState.selectedOutputFormat.supportsAudioTrack,
               videoAudioEncoderSelectionOptions.contains(.auto) {
                videoOptionsState.selectedAudioEncoder = .auto
            }
            videoOptionsState.selectedVideoBitRate = .auto
            if videoOptionsState.selectedOutputFormat.supportsAudioTrack {
                videoOptionsState.selectedAudioBitRate = .auto
            }
        } else {
            // Video encoder (only if explicitly specified).
            if let encoderName = suggestion.encoderPreference,
               let matchedEncoder = matchVideoEncoder(encoderName, in: currentSelection.videoEncoderOptions) {
                videoOptionsState.selectedVideoEncoder = matchedEncoder
                if matchedEncoder != .auto {
                    badges.append(matchedEncoder.rawValue)
                }
            }
        }

        // 3. Resolution (only if explicitly specified; nil == Unchanged).
        if let resolutionRaw = suggestion.resolution,
           let matchedResolution = matchResolution(resolutionRaw) {
            videoOptionsState.selectedResolution = matchedResolution
            if matchedResolution != .original {
                badges.append(matchedResolution.rawValue)
            }
        }

        // 4. Frame rate (only if explicitly specified).
        if let fps = suggestion.frameRate {
            let matchedFPS = nearestFrameRateOption(for: fps)
            videoOptionsState.selectedFrameRate = matchedFPS
            if matchedFPS != .original {
                badges.append(matchedFPS.rawValue)
            }
        }

        // 5. GIF speed or Quality / Bitrate.
        let updatedSelection = videoEncodingSelectionState
        if updatedSelection.shouldShowGIFPlaybackSpeedOption {
            if let speed = suggestion.gifPlaybackSpeed {
                let matchedSpeed = nearestGIFSpeedOption(for: speed)
                videoOptionsState.selectedGIFPlaybackSpeed = matchedSpeed
                badges.append("GIF \(matchedSpeed.rawValue)")
            }
        } else {
            if let qualityRaw = suggestion.quality,
               let matchedQuality = matchVideoQuality(qualityRaw) {
                videoOptionsState.selectedVideoQuality = matchedQuality
                badges.append(matchedQuality.rawValue)
            }

            if updatedSelection.shouldShowVideoBitRateOption,
               let kbps = suggestion.videoBitRateKbps {
                let matchedBitRate = nearestVideoBitRateOption(for: kbps)
                videoOptionsState.selectedVideoBitRate = matchedBitRate
                if matchedBitRate == .custom {
                    videoOptionsState.customVideoBitRate = String(max(500, min(kbps, 50_000)))
                    badges.append("\(videoOptionsState.customVideoBitRate) Kbps")
                } else if matchedBitRate != .auto {
                    badges.append(matchedBitRate.rawValue)
                }
            }
        }

        // 6. Audio track options (only if explicitly specified & supported by container).
        if videoOptionsState.selectedOutputFormat.supportsAudioTrack {
            let audioEncoderOptions = videoAudioEncoderSelectionOptions
            if let audioEncoderName = suggestion.audioEncoderPreference,
               let matchedAudioEncoder = matchAudioEncoder(audioEncoderName, in: audioEncoderOptions) {
                videoOptionsState.selectedAudioEncoder = matchedAudioEncoder
            }
            if let modeRaw = suggestion.audioMode,
               let matchedMode = matchAudioMode(modeRaw) {
                videoOptionsState.selectedAudioMode = matchedMode
                if matchedMode != .auto {
                    badges.append(matchedMode.rawValue)
                }
            }
            if videoOptionsState.selectedAudioEncoder.supportsAudioBitRate,
               let audioKbps = suggestion.audioBitRateKbps {
                let matchedAudioBitRate = nearestAudioBitRateOption(for: audioKbps)
                videoOptionsState.selectedAudioBitRate = matchedAudioBitRate
            }
        }

        return SmartPresetAppliedResult(
            summary: suggestion.summary,
            appliedBadges: deduplicatedBadges(badges),
            prefersStreamCopy: suggestion.prefersStreamCopy,
            wantsAudioOnly: suggestion.wantsAudioOnly,
            shouldStartConversion: suggestion.shouldStartConversion
        )
    }

    // MARK: - Image Application (Partial-Update Safe)

    private func applyImageSmartSuggestion(
        _ suggestion: SmartPresetAssistant.ImageSuggestion,
        formatOptions: [ImageFormatOption]
    ) -> SmartPresetAppliedResult {
        var badges: [String] = []

        if let ext = normalizeExtensionToken(suggestion.formatExtension),
           let matchedFormat = matchImageFormat(ext, in: formatOptions) {
            imageOptionsState.selectedOutputFormat = matchedFormat
            badges.append(matchedFormat.displayName)
        }

        if let resolutionRaw = suggestion.resolution,
           let matchedResolution = matchResolution(resolutionRaw) {
            imageOptionsState.selectedResolution = matchedResolution
            if matchedResolution != .original {
                badges.append(matchedResolution.rawValue)
            }
        }

        if imageOptionsState.selectedOutputFormat.supportsCompressionQuality,
           let qualityRaw = suggestion.quality,
           let matchedQuality = matchImageQuality(qualityRaw) {
            imageOptionsState.selectedQuality = matchedQuality
            badges.append(matchedQuality.rawValue)
        }

        if imageOptionsState.selectedOutputFormat.supportsPNGCompressionLevel,
           let pngRaw = suggestion.pngCompressionLevel,
           let matchedPNG = matchPNGCompressionLevel(pngRaw) {
            imageOptionsState.selectedPNGCompressionLevel = matchedPNG
            badges.append(matchedPNG.rawValue)
        }

        if let preserveAnimation = suggestion.preserveAnimation,
           imageOptionsState.selectedOutputFormat.supportsAnimation {
            imageOptionsState.preserveAnimation = preserveAnimation
        }

        return SmartPresetAppliedResult(
            summary: suggestion.summary,
            appliedBadges: deduplicatedBadges(badges),
            prefersStreamCopy: false,
            wantsAudioOnly: false,
            shouldStartConversion: suggestion.shouldStartConversion
        )
    }

    // MARK: - Audio Application (Partial-Update Safe)

    private func applyAudioSmartSuggestion(
        _ suggestion: SmartPresetAssistant.AudioSuggestion,
        formatOptions: [AudioFormatOption]
    ) -> SmartPresetAppliedResult {
        var badges: [String] = []

        if let ext = normalizeExtensionToken(suggestion.formatExtension),
           let matchedFormat = formatOptions.first(where: { $0.fileExtension.lowercased() == ext }) {
            audioOptionsState.selectedOutputFormat = matchedFormat
            badges.append(matchedFormat.displayName)
        }

        let encoderOptions = audioOutputEncoderSelectionOptions
        if let encoderName = suggestion.encoderPreference,
           let matchedEncoder = matchAudioEncoder(encoderName, in: encoderOptions) {
            audioOptionsState.selectedOutputEncoder = matchedEncoder
            if matchedEncoder != .auto {
                badges.append(matchedEncoder.rawValue)
            }
        }

        if let modeRaw = suggestion.audioMode,
           let matchedMode = matchAudioMode(modeRaw) {
            audioOptionsState.selectedOutputMode = matchedMode
            if matchedMode != .auto {
                badges.append(matchedMode.rawValue)
            }
        }

        if audioOptionsState.selectedOutputEncoder.supportsSampleRate,
           let hz = suggestion.sampleRateHz {
            let supported = audioOptionsState.selectedOutputEncoder.supportedSampleRates
            let matchedRate = nearestSampleRateOption(for: hz, in: supported)
            audioOptionsState.selectedOutputSampleRate = matchedRate
            if matchedRate != .original {
                badges.append(matchedRate.rawValue)
            }
        }

        if audioOptionsState.selectedOutputEncoder.supportsAudioBitRate,
           let kbps = suggestion.audioBitRateKbps {
            let matchedBitRate = nearestAudioBitRateOption(for: kbps)
            audioOptionsState.selectedOutputBitRate = matchedBitRate
            if matchedBitRate != .auto {
                badges.append(matchedBitRate.rawValue)
            }
        }

        return SmartPresetAppliedResult(
            summary: suggestion.summary,
            appliedBadges: deduplicatedBadges(badges),
            prefersStreamCopy: false,
            wantsAudioOnly: false,
            shouldStartConversion: suggestion.shouldStartConversion
        )
    }

    // MARK: - Matching Helpers

    private func normalizeExtensionToken(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return cleaned.isEmpty ? nil : cleaned
    }

    private func matchImageFormat(_ ext: String, in options: [ImageFormatOption]) -> ImageFormatOption? {
        let aliases: [String: [String]] = [
            "jpg": ["jpg", "jpeg"],
            "jpeg": ["jpeg", "jpg"],
            "tif": ["tif", "tiff"],
            "tiff": ["tiff", "tif"],
            "heif": ["heic", "heif"],
            "heic": ["heic", "heif"]
        ]
        let candidates = aliases[ext] ?? [ext]
        for candidate in candidates {
            if let match = options.first(where: { $0.fileExtension.lowercased() == candidate }) {
                return match
            }
        }
        return nil
    }

    private func matchVideoEncoder(_ raw: String, in options: [VideoEncoderOption]) -> VideoEncoderOption? {
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let exact = options.first(where: { $0.rawValue.lowercased() == normalized }) {
            return exact
        }
        if normalized.contains("265") || normalized.contains("hevc") {
            return options.first(where: { $0 == .h265GPU }) ?? options.first(where: { $0 == .h265CPU })
        }
        if normalized.contains("264") || normalized.contains("avc") {
            return options.first(where: { $0 == .h264GPU }) ?? options.first(where: { $0 == .h264CPU })
        }
        if normalized.contains("prores") {
            return options.first(where: { $0 == .proresGPU }) ?? options.first(where: { $0 == .proresCPU })
        }
        if normalized.contains("av1") {
            return options.first(where: { $0 == .av1CPU })
        }
        if normalized.contains("vp9") {
            return options.first(where: { $0 == .vp9CPU })
        }
        return nil
    }

    private func matchAudioEncoder(_ raw: String, in options: [AudioEncoderOption]) -> AudioEncoderOption? {
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return options.first(where: { $0.rawValue.lowercased() == normalized })
    }

    private func matchResolution(_ raw: String) -> ResolutionOption? {
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let exact = ResolutionOption.allCases.first(where: { $0.rawValue.lowercased() == normalized }) {
            return exact
        }
        if normalized.contains("4k") || normalized.contains("2160") { return .r3840x2160 }
        if normalized.contains("1440") || normalized.contains("2k") { return .r2560x1440 }
        if normalized.contains("1080") { return .r1920x1080 }
        if normalized.contains("720") { return .r1280x720 }
        if normalized.contains("480") { return .r640x480 }
        if normalized.contains("360") { return .r480x360 }
        if normalized.contains("240") { return .r320x240 }
        if normalized.contains("original") { return .original }
        return nil
    }

    private func matchVideoQuality(_ raw: String) -> VideoQualityPreset? {
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let exact = VideoQualityPreset.allCases.first(where: { $0.rawValue.lowercased() == normalized }) {
            return exact
        }
        if normalized.contains("small") || normalized.contains("low") || normalized.contains("compact") {
            return .compact
        }
        if normalized.contains("medium") || normalized.contains("balanc") {
            return .balanced
        }
        if normalized.contains("high") { return .high }
        if normalized.contains("best") { return .best }
        return nil
    }

    private func matchImageQuality(_ raw: String) -> ImageQualityOption? {
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalized.contains("low") { return .low }
        if normalized.contains("medium") || normalized.contains("balanc") { return .medium }
        if normalized.contains("high") { return .high }
        if normalized.contains("best") { return .best }
        return nil
    }

    private func matchPNGCompressionLevel(_ raw: String) -> PNGCompressionLevelOption? {
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalized.contains("fast") { return .fastest }
        if normalized.contains("small") { return .smallest }
        if normalized.contains("balanc") { return .balanced }
        return nil
    }

    private func matchAudioMode(_ raw: String) -> AudioModeOption? {
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return AudioModeOption.allCases.first(where: { $0.rawValue.lowercased() == normalized })
    }

    private func nearestFrameRateOption(for fps: Int) -> FrameRateOption {
        let candidates = FrameRateOption.allCases.compactMap { option -> (FrameRateOption, Int)? in
            guard let value = option.fps else { return nil }
            return (option, value)
        }
        return candidates.min(by: { abs($0.1 - fps) < abs($1.1 - fps) })?.0 ?? .original
    }

    private func nearestGIFSpeedOption(for speed: Double) -> GIFPlaybackSpeedOption {
        GIFPlaybackSpeedOption.allCases.min(by: { abs($0.multiplier - speed) < abs($1.multiplier - speed) }) ?? .x1_5
    }

    private func nearestVideoBitRateOption(for kbps: Int) -> VideoBitRateOption {
        let presetCandidates = VideoBitRateOption.allCases.compactMap { option -> (VideoBitRateOption, Int)? in
            guard let value = option.kbps else { return nil }
            return (option, value)
        }
        if let exactOrClose = presetCandidates.min(by: { abs($0.1 - kbps) < abs($1.1 - kbps) }),
           Double(abs(exactOrClose.1 - kbps)) / Double(max(kbps, 1)) <= 0.15 {
            return exactOrClose.0
        }
        return .custom
    }

    private func nearestAudioBitRateOption(for kbps: Int) -> AudioBitRateOption {
        let candidates = AudioBitRateOption.allCases.compactMap { option -> (AudioBitRateOption, Int)? in
            guard let value = option.kbps else { return nil }
            return (option, value)
        }
        return candidates.min(by: { abs($0.1 - kbps) < abs($1.1 - kbps) })?.0 ?? .auto
    }

    private func nearestSampleRateOption(for hz: Int, in supported: [SampleRateOption]) -> SampleRateOption {
        let candidates = supported.compactMap { option -> (SampleRateOption, Int)? in
            guard let value = option.hertz else { return nil }
            return (option, value)
        }
        return candidates.min(by: { abs($0.1 - hz) < abs($1.1 - hz) })?.0 ?? .original
    }

    private func deduplicatedBadges(_ badges: [String]) -> [String] {
        var seen: Set<String> = []
        return badges.filter { seen.insert($0).inserted }
    }
}
