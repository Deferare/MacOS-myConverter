import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

enum SmartPresetAssistant {
    enum Availability: Equatable, Sendable {
        case available
        case unavailableDeviceNotEligible
        case unavailableAppleIntelligenceDisabled
        case unavailableModelNotReady
        case unavailableOther
    }

    nonisolated static let unchangedToken = "Unchanged"

    #if canImport(FoundationModels)
    @MainActor
    private static var warmupSession: LanguageModelSession?
    #endif

    /// Opportunistically prewarms the on-device Apple Intelligence model so Siri and smart
    /// conversion requests have lower first-token latency.
    @MainActor
    static func prewarmIfAvailable() {
        #if canImport(FoundationModels)
        guard availability == .available else { return }
        if warmupSession == nil {
            warmupSession = LanguageModelSession(
                instructions: "You are a precision media conversion assistant for MyConverter."
            )
        }
        warmupSession?.prewarm()
        #endif
    }

    struct VideoSuggestion: Equatable, Sendable {
        let formatExtension: String?
        let encoderPreference: String?
        let resolution: String?
        let frameRate: Int?
        let quality: String?
        let videoBitRateKbps: Int?
        let gifPlaybackSpeed: Double?
        let audioEncoderPreference: String?
        let audioMode: String?
        let audioBitRateKbps: Int?
        let prefersStreamCopy: Bool
        let wantsAudioOnly: Bool
        let shouldStartConversion: Bool
        let summary: String
    }

    struct ImageSuggestion: Equatable, Sendable {
        let formatExtension: String?
        let resolution: String?
        let quality: String?
        let pngCompressionLevel: String?
        let preserveAnimation: Bool?
        let shouldStartConversion: Bool
        let summary: String
    }

    struct AudioSuggestion: Equatable, Sendable {
        let formatExtension: String?
        let encoderPreference: String?
        let audioMode: String?
        let sampleRateHz: Int?
        let audioBitRateKbps: Int?
        let shouldStartConversion: Bool
        let summary: String
    }

    enum AssistantError: LocalizedError {
        case emptyPrompt
        case generationFailed(String)

        var errorDescription: String? {
            switch self {
            case .emptyPrompt:
                return String(localized: "Describe how you want to convert your files.")
            case let .generationFailed(message):
                return message
            }
        }
    }

    nonisolated static var availability: Availability {
        #if canImport(FoundationModels)
        switch SystemLanguageModel.default.availability {
        case .available:
            return .available
        case let .unavailable(reason):
            switch reason {
            case .deviceNotEligible:
                return .unavailableDeviceNotEligible
            case .appleIntelligenceNotEnabled:
                return .unavailableAppleIntelligenceDisabled
            case .modelNotReady:
                return .unavailableModelNotReady
            @unknown default:
                return .unavailableOther
            }
        }
        #else
        return .unavailableDeviceNotEligible
        #endif
    }

    nonisolated static func suggestVideo(
        prompt: String,
        availableExtensions: [String],
        availableVideoEncoders: [String],
        availableAudioEncoders: [String],
        currentSettingsContext: String? = nil
    ) async throws -> VideoSuggestion {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw AssistantError.emptyPrompt }

        #if canImport(FoundationModels)
        if availability == .available {
            let formatList = availableExtensions.joined(separator: ", ")
            let videoEncoderList = availableVideoEncoders.joined(separator: ", ")
            let audioEncoderList = availableAudioEncoders.joined(separator: ", ")
            let contextLine = currentSettingsContext.map { "Current app state: \($0)\n" } ?? ""

            let instructions = """
            \(contextLine)
            You are a precision media conversion planner for a native Apple media converter app.
            Parse the user's spoken or written request into structured video conversion settings.
            CRITICAL RULES:
            - Respect partial-edit requests like "change format to MP4 only, don't touch anything else" or "포맷만 MP4로, 나머지는 건드리지 마":
              * Set any unmentioned field to "Unchanged" (or nil for optional numbers/strings).
              * Set prefersStreamCopy to true when the user only wants to change container/format without re-encoding or changing quality/resolution/FPS.
            - Set wantsAudioOnly to true whenever the user asks to extract audio only OR convert/extract to an audio-only format (mp3, m4a, wav, flac, opus, ogg, aac, aiff, m4r — e.g. "Extract mp3 from this video", "소리만 뽑아줘", "MP3로 변환해줘").
            - Set shouldStartConversion to true if the user asks to convert/export/make/extract now (e.g. "변환해줘", "만들어줘", "convert", "make a GIF"), and false if they only ask to configure/change settings (e.g. "설정만 바꿔줘", "just set options").
            - Choose formatExtension ONLY from: [\(formatList)], or nil if unchanged.
            - Choose encoderPreference ONLY from: [\(videoEncoderList)], or nil to leave unchanged/Auto. Prefer GPU encoders (H.265(GPU), H.264(GPU)) when speed/efficiency is requested.
            - Choose resolution ONLY from: Unchanged, Original, 3840x2160, 2560x1440, 1920x1080, 1280x720, 640x480, 480x360, 320x240, 192x144.
            - Choose frameRate as an integer FPS (1..120) ONLY if requested (e.g. 60, 30, 24, 15), otherwise nil.
            - Choose quality ONLY from: Unchanged, Best, High, Balanced, Small File.
            - Set videoBitRateKbps ONLY when a specific bitrate or strict file size cap is requested; otherwise nil.
            - Set gifPlaybackSpeed (0.5..3.0) ONLY when formatExtension is gif and speed is requested; otherwise nil.
            - Choose audioEncoderPreference ONLY from: [\(audioEncoderList)], or nil to leave unchanged.
            - Choose audioMode ONLY from: Unchanged, Auto, Stereo, Mono.
            - Set audioBitRateKbps (64..320) ONLY if requested; otherwise nil.
            - Write `summary` as one short, natural sentence in the SAME language as the user's request.
            """

            if let response = try? await LanguageModelSession(instructions: instructions).respond(
                to: trimmed,
                generating: GenerableVideoSuggestion.self,
                options: GenerationOptions(samplingMode: .greedy)
            ) {
                let c = response.content
                return VideoSuggestion(
                    formatExtension: normalizeOptionalToken(c.formatExtension),
                    encoderPreference: normalizeOptionalToken(c.encoderPreference),
                    resolution: normalizeUnchanged(c.resolution),
                    frameRate: c.frameRate,
                    quality: normalizeUnchanged(c.quality),
                    videoBitRateKbps: c.videoBitRateKbps,
                    gifPlaybackSpeed: c.gifPlaybackSpeed,
                    audioEncoderPreference: normalizeOptionalToken(c.audioEncoderPreference),
                    audioMode: normalizeUnchanged(c.audioMode),
                    audioBitRateKbps: c.audioBitRateKbps,
                    prefersStreamCopy: c.prefersStreamCopy,
                    wantsAudioOnly: c.wantsAudioOnly,
                    shouldStartConversion: c.shouldStartConversion,
                    summary: c.summary
                )
            }
        }
        #endif

        return fallbackVideoSuggestion(for: trimmed, availableExtensions: availableExtensions)
    }

    nonisolated static func suggestImage(
        prompt: String,
        availableExtensions: [String],
        sourceIsAnimated: Bool,
        currentSettingsContext: String? = nil
    ) async throws -> ImageSuggestion {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw AssistantError.emptyPrompt }

        #if canImport(FoundationModels)
        if availability == .available {
            let formatList = availableExtensions.joined(separator: ", ")
            let contextLine = currentSettingsContext.map { "Current app state: \($0)\n" } ?? ""
            let instructions = """
            \(contextLine)
            You are a precision media conversion planner for a native Apple media converter app.
            Parse the user's spoken or written request into structured image conversion settings.
            CRITICAL RULES:
            - Respect partial-edit requests ("포맷만 WebP로, 나머지는 그대로"): set unmentioned fields to "Unchanged" or nil.
            - Set shouldStartConversion to true if the user asks to convert/export/make now, and false if they only ask to change settings.
            - Choose formatExtension ONLY from: [\(formatList)], or nil if unchanged.
            - Choose resolution ONLY from: Unchanged, Original, 3840x2160, 2560x1440, 1920x1080, 1280x720, 640x480, 480x360, 320x240, 192x144.
            - Choose quality ONLY from: Unchanged, Best, High, Medium, Low.
            - Choose pngCompressionLevel ONLY from: Unchanged, Fastest, Balanced, Smallest.
            - Source image is animated: \(sourceIsAnimated ? "yes" : "no"). Set preserveAnimation only if explicitly requested or clearly needed.
            - Write `summary` as one short, natural sentence in the SAME language as the user's request.
            """

            if let response = try? await LanguageModelSession(instructions: instructions).respond(
                to: trimmed,
                generating: GenerableImageSuggestion.self,
                options: GenerationOptions(samplingMode: .greedy)
            ) {
                let c = response.content
                return ImageSuggestion(
                    formatExtension: normalizeOptionalToken(c.formatExtension),
                    resolution: normalizeUnchanged(c.resolution),
                    quality: normalizeUnchanged(c.quality),
                    pngCompressionLevel: normalizeUnchanged(c.pngCompressionLevel),
                    preserveAnimation: c.preserveAnimation,
                    shouldStartConversion: c.shouldStartConversion,
                    summary: c.summary
                )
            }
        }
        #endif

        return fallbackImageSuggestion(for: trimmed, availableExtensions: availableExtensions)
    }

    nonisolated static func suggestAudio(
        prompt: String,
        availableExtensions: [String],
        availableAudioEncoders: [String],
        currentSettingsContext: String? = nil
    ) async throws -> AudioSuggestion {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw AssistantError.emptyPrompt }

        #if canImport(FoundationModels)
        if availability == .available {
            let formatList = availableExtensions.joined(separator: ", ")
            let encoderList = availableAudioEncoders.joined(separator: ", ")
            let contextLine = currentSettingsContext.map { "Current app state: \($0)\n" } ?? ""
            let instructions = """
            \(contextLine)
            You are a precision media conversion planner for a native Apple media converter app.
            Parse the user's spoken or written request into structured audio conversion settings.
            CRITICAL RULES:
            - Respect partial-edit requests ("포맷만 MP3로, 나머지는 건드리지 마"): set unmentioned fields to "Unchanged" or nil.
            - Set shouldStartConversion to true if the user asks to convert/extract/export now, and false if they only ask to change settings.
            - Choose formatExtension ONLY from: [\(formatList)], or nil if unchanged.
            - Choose encoderPreference ONLY from: [\(encoderList)], or nil if unchanged.
            - Choose audioMode ONLY from: Unchanged, Auto, Stereo, Mono.
            - Choose sampleRateHz ONLY from: 48000, 44100, 32000, 16000, or nil if unchanged.
            - Choose audioBitRateKbps ONLY from: 320, 256, 192, 160, 128, 96, 80, 64, or nil if unchanged/lossless.
            - Write `summary` as one short, natural sentence in the SAME language as the user's request.
            """

            if let response = try? await LanguageModelSession(instructions: instructions).respond(
                to: trimmed,
                generating: GenerableAudioSuggestion.self,
                options: GenerationOptions(samplingMode: .greedy)
            ) {
                let c = response.content
                return AudioSuggestion(
                    formatExtension: normalizeOptionalToken(c.formatExtension),
                    encoderPreference: normalizeOptionalToken(c.encoderPreference),
                    audioMode: normalizeUnchanged(c.audioMode),
                    sampleRateHz: c.sampleRateHz,
                    audioBitRateKbps: c.audioBitRateKbps,
                    shouldStartConversion: c.shouldStartConversion,
                    summary: c.summary
                )
            }
        }
        #endif

        return fallbackAudioSuggestion(for: trimmed, availableExtensions: availableExtensions)
    }

    /// Uses on-device Apple Intelligence (when available) with live FoundationModels Tools
    /// to answer natural-language questions about queued files, codecs, size estimates,
    /// and compatibility warnings in the open MyConverter session.
    nonisolated static func askMediaAssistant(
        question: String,
        preferredKind: ContentViewModel.MediaKind? = nil
    ) async -> String {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return String(localized: "Ask a question about your queued files, formats, or conversion settings.")
        }

        #if canImport(FoundationModels)
        if availability == .available {
            let tools: [any Tool] = [
                InspectActiveQueueTool(),
                EstimateActiveQueueSizeTool(),
                ReadActiveIssuesTool(),
                CheckStreamCopyCompatibilityTool()
            ]
            let kindHint = preferredKind.map { "Preferred active tab: \($0.rawValue)." } ?? ""
            let instructions = """
            You are an expert on-device media conversion advisor inside MyConverter on macOS and iPadOS.
            Use the available tools to inspect the live queue, read real file codecs/HDR/alpha/duration metadata,
            estimate output file size, or check active compatibility warnings before answering.
            Respond in 1-3 crisp, helpful sentences in the SAME language as the user's question.
            Never fabricate file names, codecs, or sizes that were not returned by tools.
            \(kindHint)
            """
            let session = LanguageModelSession(tools: tools, instructions: instructions)
            if let response = try? await session.respond(
                to: trimmed,
                options: GenerationOptions(samplingMode: .greedy)
            ) {
                let text = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    return text
                }
            }
        }
        #endif

        return await deterministicSessionSummary(preferredKind: preferredKind)
    }

    /// Uses on-device Apple Intelligence (when available) to turn technical FFmpeg/AVFoundation
    /// compatibility warnings or errors into a friendly 1-2 sentence explanation and fix suggestion.
    nonisolated static func explainConversionIssue(
        rawIssue: String,
        mediaKindLabel: String,
        currentSettingsContext: String
    ) async -> String {
        let trimmed = rawIssue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return trimmed }

        #if canImport(FoundationModels)
        if availability == .available {
            let tools: [any Tool] = [InspectActiveQueueTool()]
            let instructions = """
            You are a helpful troubleshooting assistant for a native Apple media converter app.
            Explain the given media conversion error or compatibility warning in 1-2 concise, friendly sentences
            and suggest the single clearest setting change to fix it. You may call inspectActiveQueue if needed.
            Respond in the SAME language as the error message if clear, otherwise match the user's locale.
            Current app state: \(mediaKindLabel) — \(currentSettingsContext)
            """
            let session = LanguageModelSession(tools: tools, instructions: instructions)
            if let response = try? await session.respond(
                to: trimmed,
                options: GenerationOptions(samplingMode: .greedy)
            ) {
                let text = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    return text
                }
            }
        }
        #endif

        return trimmed
    }

    private nonisolated static func deterministicSessionSummary(
        preferredKind: ContentViewModel.MediaKind?
    ) async -> String {
        await MainActor.run {
            guard let session = ActiveConverterSessionRegistry.shared.activeSession else {
                return String(localized: "MyConverter is not currently open.")
            }
            let viewModel = session.viewModel
            let kind = preferredKind
                ?? ActiveConverterSessionRegistry.shared.resolveTargetKind(
                    in: viewModel,
                    activeTab: session.entry.selectedTab
                )
            let snapshot = kind.mediaStateSnapshot(in: viewModel)
            if let issue = kind.conversionErrorMessage(in: viewModel)
                ?? kind.compatibilityErrorMessage(in: viewModel)
                ?? kind.compatibilityWarningMessage(in: viewModel),
               !issue.isEmpty {
                return issue
            }
            if snapshot.selectedFileCount == 0 {
                return String(localized: "No files are currently loaded in \(kind.converterTitle).")
            }
            return String(localized: "\(snapshot.selectedFileCount) file(s) are queued in \(kind.converterTitle) and ready to convert.")
        }
    }

    // MARK: - Normalization & Deterministic Fallback

    private nonisolated static func normalizeUnchanged(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.caseInsensitiveCompare(unchangedToken) == .orderedSame {
            return nil
        }
        return trimmed
    }

    private nonisolated static func normalizeOptionalToken(_ value: String?) -> String? {
        guard let value else { return nil }
        return normalizeUnchanged(value)
    }

    private nonisolated static func inferShouldStartConversion(from lower: String) -> Bool {
        let settingsOnlyMarkers = [
            "설정만", "옵션만", "세팅만", "바꿔만", "맞춰만",
            "only set", "just set", "just configure", "settings only", "options only"
        ]
        if settingsOnlyMarkers.contains(where: { lower.contains($0) }) {
            return false
        }
        return true
    }

    private nonisolated static func inferPreserveEverythingElse(from lower: String) -> Bool {
        let markers = [
            "건드리지", "그대로", "포맷만", "형식만", "컨테이너만", "무손실",
            "don't touch", "do not touch", "format only", "only format", "keep everything", "remux", "stream copy"
        ]
        return markers.contains(where: { lower.contains($0) })
    }

    private nonisolated static func detectResolutionToken(in lower: String) -> String? {
        if lower.contains("4k") || lower.contains("2160") { return "3840x2160" }
        if lower.contains("1440") || lower.contains("2k") { return "2560x1440" }
        if lower.contains("1080") || lower.contains("fhd") { return "1920x1080" }
        if lower.contains("720") || lower.contains("hd") { return "1280x720" }
        if lower.contains("480") { return "640x480" }
        if lower.contains("360") { return "480x360" }
        if lower.contains("240") { return "320x240" }
        if lower.contains("원본 해상도") || lower.contains("original resolution") { return "Original" }
        return nil
    }

    private nonisolated static func detectFirstMatchingExtension(
        in lower: String,
        candidates: [String],
        aliases: [String: String] = [:]
    ) -> String? {
        for (alias, target) in aliases where lower.contains(alias) && candidates.contains(target) {
            return target
        }
        for ext in candidates where lower.contains(ext) {
            return ext
        }
        return nil
    }

    private nonisolated static func detectFrameRateToken(in lower: String) -> Int? {
        let patterns: [(String, Int)] = [
            ("120fps", 120), ("120 fps", 120), ("120프레임", 120),
            ("60fps", 60), ("60 fps", 60), ("60프레임", 60),
            ("30fps", 30), ("30 fps", 30), ("30프레임", 30),
            ("24fps", 24), ("24 fps", 24), ("24프레임", 24),
            ("15fps", 15), ("15 fps", 15), ("15프레임", 15),
            ("10fps", 10), ("10 fps", 10), ("10프레임", 10)
        ]
        for (token, fps) in patterns where lower.contains(token) {
            return fps
        }
        return nil
    }

    private nonisolated static func detectGIFSpeedToken(in lower: String) -> Double? {
        if lower.contains("3배") || lower.contains("3x") || lower.contains("3.0x") { return 3.0 }
        if lower.contains("2배") || lower.contains("2x") || lower.contains("2.0x") { return 2.0 }
        if lower.contains("1.5배") || lower.contains("1.5x") { return 1.5 }
        if lower.contains("0.5배") || lower.contains("0.5x") || lower.contains("느리게") || lower.contains("slow") { return 0.5 }
        if lower.contains("1배") || lower.contains("1x") || lower.contains("원래 속도") || lower.contains("normal speed") { return 1.0 }
        return nil
    }

    private nonisolated static func fallbackVideoSuggestion(
        for prompt: String,
        availableExtensions: [String]
    ) -> VideoSuggestion {
        let lower = prompt.lowercased()
        let audioTargetExtensions = ["mp3", "m4a", "m4r", "wav", "flac", "opus", "ogg", "aac", "aiff"]
        let mentionsAudioFormat = audioTargetExtensions.contains { ext in
            lower.range(of: "\\b\(ext)\\b", options: .regularExpression) != nil
        }
        let wantsAudioOnly = lower.contains("소리만") || lower.contains("오디오만")
            || lower.contains("음성만") || lower.contains("audio only")
            || mentionsAudioFormat
            || (lower.contains("extract") && (lower.contains("audio") || lower.contains("sound")))
        var format = detectFirstMatchingExtension(
            in: lower,
            candidates: availableExtensions,
            aliases: ["움짤": "gif", "지프": "gif"]
        )
        let preserveRest = inferPreserveEverythingElse(from: lower)
        var resolution = preserveRest ? nil : detectResolutionToken(in: lower)
        let frameRate = preserveRest ? nil : detectFrameRateToken(in: lower)
        var quality: String?
        if preserveRest {
            quality = nil
        } else if lower.contains("작게") || lower.contains("가볍") || lower.contains("디스코드")
            || lower.contains("카톡") || lower.contains("카카오톡") || lower.contains("discord")
            || lower.contains("용량") || lower.contains("compact") || lower.contains("small") {
            quality = "Small File"
            if format == nil && availableExtensions.contains("mp4") { format = "mp4" }
            if resolution == nil { resolution = "1280x720" }
        } else if lower.contains("유튜브") || lower.contains("youtube") || lower.contains("인스타") || lower.contains("instagram") {
            quality = "High"
            if format == nil && availableExtensions.contains("mp4") { format = "mp4" }
            if resolution == nil { resolution = "1920x1080" }
        } else if lower.contains("최고") || lower.contains("best") {
            quality = "Best"
        } else if lower.contains("고화질") || lower.contains("high") {
            quality = "High"
        } else if lower.contains("적당") || lower.contains("균형") || lower.contains("balanced") {
            quality = "Balanced"
        } else {
            quality = nil
        }

        let encoderPreference: String?
        if preserveRest {
            encoderPreference = nil
        } else if lower.contains("265") || lower.contains("hevc") {
            encoderPreference = "H.265(GPU)"
        } else if lower.contains("264") || lower.contains("호환") || lower.contains("compatible") {
            encoderPreference = "H.264(GPU)"
        } else if lower.contains("prores") || lower.contains("프로레스") {
            encoderPreference = "ProRes(GPU)"
        } else {
            encoderPreference = nil
        }

        let gifSpeed = format == "gif" ? detectGIFSpeedToken(in: lower) : nil
        let audioMode: String? = lower.contains("모노") || lower.contains("mono") ? "Mono"
            : (lower.contains("스테레오") || lower.contains("stereo") ? "Stereo" : nil)
        let shouldStart = inferShouldStartConversion(from: lower)
        let summaryFormat = (format ?? "mp4").uppercased()
        let summary = preserveRest
            ? String(localized: "Format set to \(summaryFormat) while preserving all other settings.")
            : String(localized: "Configured video conversion for \(summaryFormat).")

        return VideoSuggestion(
            formatExtension: format,
            encoderPreference: encoderPreference,
            resolution: resolution,
            frameRate: frameRate,
            quality: quality,
            videoBitRateKbps: nil,
            gifPlaybackSpeed: gifSpeed,
            audioEncoderPreference: nil,
            audioMode: audioMode,
            audioBitRateKbps: nil,
            prefersStreamCopy: preserveRest || (resolution == nil && frameRate == nil && quality == nil && encoderPreference == nil && format != "gif"),
            wantsAudioOnly: wantsAudioOnly,
            shouldStartConversion: shouldStart,
            summary: summary
        )
    }

    private nonisolated static func fallbackImageSuggestion(
        for prompt: String,
        availableExtensions: [String]
    ) -> ImageSuggestion {
        let lower = prompt.lowercased()
        var format = detectFirstMatchingExtension(
            in: lower,
            candidates: availableExtensions,
            aliases: ["jpeg": "jpg", "움짤": "gif", "투명": "png", "transparent": "png"]
        )
        let preserveRest = inferPreserveEverythingElse(from: lower)
        let resolution = preserveRest ? nil : detectResolutionToken(in: lower)
        let quality: String?
        if preserveRest {
            quality = nil
        } else if lower.contains("웹") || lower.contains("블로그") || lower.contains("web") {
            if format == nil && availableExtensions.contains("webp") { format = "webp" }
            quality = "High"
        } else if lower.contains("작게") || lower.contains("가볍") || lower.contains("카톡") || lower.contains("small") || lower.contains("compact") {
            quality = "Medium"
        } else if lower.contains("최고") || lower.contains("무손실") || lower.contains("best") || lower.contains("lossless") {
            quality = "Best"
        } else {
            quality = nil
        }
        let pngCompression: String? = if format == "png" {
            (lower.contains("최소") || lower.contains("작게") || lower.contains("small")) ? "Smallest"
                : ((lower.contains("빠르게") || lower.contains("fast")) ? "Fastest" : nil)
        } else {
            nil
        }
        let preserveAnimation: Bool? = if lower.contains("정지") || lower.contains("첫 프레임") || lower.contains("static") {
            false
        } else if lower.contains("애니메이션") || lower.contains("움직이는") || lower.contains("animation") {
            true
        } else {
            nil
        }
        let summaryFormat = (format ?? "png").uppercased()
        return ImageSuggestion(
            formatExtension: format,
            resolution: resolution,
            quality: quality,
            pngCompressionLevel: pngCompression,
            preserveAnimation: preserveAnimation,
            shouldStartConversion: inferShouldStartConversion(from: lower),
            summary: String(localized: "Configured image conversion for \(summaryFormat).")
        )
    }

    private nonisolated static func fallbackAudioSuggestion(
        for prompt: String,
        availableExtensions: [String]
    ) -> AudioSuggestion {
        let lower = prompt.lowercased()
        var format = detectFirstMatchingExtension(
            in: lower,
            candidates: availableExtensions,
            aliases: ["무손실": "flac", "원음": "flac", "lossless": "flac", "아이폰": "m4a"]
        )
        var audioMode: String? = lower.contains("모노") || lower.contains("mono") ? "Mono"
            : (lower.contains("스테레오") || lower.contains("stereo") ? "Stereo" : nil)
        var bitRate: Int?
        if lower.contains("320") || lower.contains("고음질") || lower.contains("high quality") { bitRate = 320 }
        else if lower.contains("256") { bitRate = 256 }
        else if lower.contains("192") { bitRate = 192 }
        else if lower.contains("128") { bitRate = 128 }
        else if lower.contains("96") { bitRate = 96 }
        else if lower.contains("64") { bitRate = 64 }
        else { bitRate = nil }

        if lower.contains("팟캐스트") || lower.contains("녹음") || lower.contains("음성") || lower.contains("podcast") || lower.contains("voice") {
            if format == nil && availableExtensions.contains("mp3") { format = "mp3" }
            if audioMode == nil { audioMode = "Mono" }
            if bitRate == nil { bitRate = 128 }
        }

        let sampleRateHz: Int?
        if lower.contains("48khz") || lower.contains("48000") { sampleRateHz = 48_000 }
        else if lower.contains("44.1") || lower.contains("44100") { sampleRateHz = 44_100 }
        else if lower.contains("32khz") || lower.contains("32000") { sampleRateHz = 32_000 }
        else if lower.contains("16khz") || lower.contains("16000") { sampleRateHz = 16_000 }
        else { sampleRateHz = nil }

        let summaryFormat = (format ?? "m4a").uppercased()
        return AudioSuggestion(
            formatExtension: format,
            encoderPreference: nil,
            audioMode: audioMode,
            sampleRateHz: sampleRateHz,
            audioBitRateKbps: bitRate,
            shouldStartConversion: inferShouldStartConversion(from: lower),
            summary: String(localized: "Configured audio conversion for \(summaryFormat).")
        )
    }
}

// MARK: - On-Device FoundationModels Tools (Live Session Introspection)

#if canImport(FoundationModels)
private struct InspectActiveQueueTool: Tool {
    let name = "inspectActiveQueue"
    let description = "Inspects the files, codecs, resolutions, HDR/alpha traits, and current target settings loaded in the open MyConverter window."

    @Generable
    struct Arguments {
        @Guide(description: "Optional media type to inspect: video, image, audio, or all.", .anyOf(["all", "video", "image", "audio"]))
        var mediaKind: String
    }

    func call(arguments: Arguments) async throws -> String {
        let requestedKind: ContentViewModel.MediaKind? = switch arguments.mediaKind.lowercased() {
        case "video": .video
        case "image": .image
        case "audio": .audio
        default: nil
        }

        let snapshotInfo: (urlsByKind: [(ContentViewModel.MediaKind, [URL], String)], isOpen: Bool) = await MainActor.run {
            guard let session = ActiveConverterSessionRegistry.shared.activeSession else {
                return ([], false)
            }
            let viewModel = session.viewModel
            let kinds = requestedKind.map { [$0] } ?? ContentViewModel.MediaKind.allCases
            var rows: [(ContentViewModel.MediaKind, [URL], String)] = []
            for kind in kinds {
                let urls = kind.mediaStateSnapshot(in: viewModel).selectedSourceURLs
                let settingsLine: String
                switch kind {
                case .video:
                    let opts = viewModel.videoOptionsState
                    settingsLine = "target=\(opts.selectedOutputFormat.displayName), encoder=\(opts.selectedVideoEncoder.rawValue), resolution=\(opts.selectedResolution.rawValue), fps=\(opts.selectedFrameRate.rawValue), quality=\(opts.selectedVideoQuality.rawValue)"
                case .image:
                    let opts = viewModel.imageOptionsState
                    settingsLine = "target=\(opts.selectedOutputFormat.displayName), resolution=\(opts.selectedResolution.rawValue), quality=\(opts.selectedQuality.rawValue)"
                case .audio:
                    let opts = viewModel.audioOptionsState
                    settingsLine = "target=\(opts.selectedOutputFormat.displayName), encoder=\(opts.selectedOutputEncoder.rawValue), mode=\(opts.selectedOutputMode.rawValue), bitrate=\(opts.selectedOutputBitRate.rawValue)"
                }
                rows.append((kind, urls, settingsLine))
            }
            return (rows, true)
        }

        guard snapshotInfo.isOpen else {
            return "MyConverter is not currently open."
        }

        var lines: [String] = []
        for (kind, urls, settingsLine) in snapshotInfo.urlsByKind {
            if urls.isEmpty {
                lines.append("\(kind.rawValue.uppercased()): 0 files (\(settingsLine))")
                continue
            }
            lines.append("\(kind.rawValue.uppercased()): \(urls.count) file(s) (\(settingsLine))")
            for url in urls.prefix(5) {
                let meta = await FileRowMetadataLoader.loadSourceMetadata(for: url)
                var parts = [url.lastPathComponent]
                if let dims = meta.dimensionsText { parts.append(dims) }
                if let fps = meta.nominalFrameRate, fps > 0 { parts.append("\(Int(fps.rounded()))fps") }
                if let vc = meta.videoCodec { parts.append(vc.uppercased()) }
                if meta.videoIsHDR == true { parts.append("HDR") }
                if meta.videoIsTenBit == true { parts.append("10-bit") }
                if meta.imageHasAlpha == true || meta.videoHasAlpha == true { parts.append("Alpha") }
                if let ac = meta.audioCodec { parts.append("audio:\(ac.uppercased())") }
                if let dur = meta.durationText { parts.append(dur) }
                if let bytes = meta.sizeBytes, bytes > 0 {
                    parts.append(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                }
                lines.append("  - " + parts.joined(separator: ", "))
            }
        }
        return lines.joined(separator: "\n")
    }
}

private struct EstimateActiveQueueSizeTool: Tool {
    let name = "estimateActiveQueueSize"
    let description = "Estimates the total source size and projected converted output size for the active queue in MyConverter."

    @Generable
    struct Arguments {
        @Guide(description: "Media type to estimate: active, video, image, or audio.", .anyOf(["active", "video", "image", "audio"]))
        var mediaKind: String
    }

    func call(arguments: Arguments) async throws -> String {
        let work: (urls: [URL], config: OutputSizeEstimator.RowEstimateConfig, kindLabel: String)? = await MainActor.run {
            guard let session = ActiveConverterSessionRegistry.shared.activeSession else {
                return nil
            }
            let viewModel = session.viewModel
            let kind: ContentViewModel.MediaKind = switch arguments.mediaKind.lowercased() {
            case "video": .video
            case "image": .image
            case "audio": .audio
            default:
                ActiveConverterSessionRegistry.shared.resolveTargetKind(
                    in: viewModel,
                    activeTab: session.entry.selectedTab
                )
            }
            let urls = kind.mediaStateSnapshot(in: viewModel).selectedSourceURLs
            let config = kind.rowEstimateConfig(in: viewModel)
            return (urls, config, kind.rawValue)
        }

        guard let work else { return "MyConverter is not currently open." }
        guard !work.urls.isEmpty else { return "No files are queued in \(work.kindLabel)." }

        var totalSource: Int64 = 0
        var totalEstimated: Int64 = 0
        for url in work.urls {
            let meta = await FileRowMetadataLoader.loadSourceMetadata(for: url)
            if let src = meta.sizeBytes, src > 0 { totalSource += src }
            if let est = OutputSizeEstimator.estimateSingleFileBytes(
                url: url,
                metadata: meta,
                config: work.config
            ), est > 0 {
                totalEstimated += est
            }
        }
        guard totalEstimated > 0 else {
            return "Unable to estimate output size for the \(work.urls.count) \(work.kindLabel) file(s)."
        }
        let estStr = FileRowMetadataFormatter.formatByteCount(totalEstimated)
        if totalSource > 0 {
            let srcStr = FileRowMetadataFormatter.formatByteCount(totalSource)
            let delta = Int(((Double(totalEstimated - totalSource) / Double(totalSource)) * 100).rounded())
            return "\(work.urls.count) \(work.kindLabel) file(s): source \(srcStr) -> estimated ~\(estStr) (\(delta)% change)."
        }
        return "\(work.urls.count) \(work.kindLabel) file(s): estimated output ~\(estStr)."
    }
}

private struct ReadActiveIssuesTool: Tool {
    let name = "readActiveIssues"
    let description = "Reads any active conversion errors or compatibility warnings in the open MyConverter window."

    @Generable
    struct Arguments {
        @Guide(description: "Media type to check: active, video, image, or audio.", .anyOf(["active", "video", "image", "audio"]))
        var mediaKind: String
    }

    func call(arguments: Arguments) async throws -> String {
        await MainActor.run {
            guard let session = ActiveConverterSessionRegistry.shared.activeSession else {
                return "MyConverter is not currently open."
            }
            let viewModel = session.viewModel
            let kind: ContentViewModel.MediaKind = switch arguments.mediaKind.lowercased() {
            case "video": .video
            case "image": .image
            case "audio": .audio
            default:
                ActiveConverterSessionRegistry.shared.resolveTargetKind(
                    in: viewModel,
                    activeTab: session.entry.selectedTab
                )
            }
            var messages: [String] = []
            if let err = kind.conversionErrorMessage(in: viewModel), !err.isEmpty {
                messages.append("Conversion Error: \(err)")
            }
            if let compatErr = kind.compatibilityErrorMessage(in: viewModel), !compatErr.isEmpty {
                messages.append("Compatibility Error: \(compatErr)")
            }
            if let warn = kind.compatibilityWarningMessage(in: viewModel), !warn.isEmpty {
                messages.append("Compatibility Warning: \(warn)")
            }
            return messages.isEmpty ? "No active errors or warnings for \(kind.rawValue)." : messages.joined(separator: "\n")
        }
    }
}

private struct CheckStreamCopyCompatibilityTool: Tool {
    let name = "checkStreamCopyCompatibility"
    let description = "Checks whether videos currently queued in MyConverter can be losslessly stream-copied (remuxed without re-encoding) into a requested container format like mp4, mov, mkv, or webm."

    @Generable
    struct Arguments {
        @Guide(description: "Target container extension such as mp4, mov, mkv, webm, or gif.")
        var targetContainer: String
    }

    func call(arguments: Arguments) async throws -> String {
        let target = arguments.targetContainer
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let muxer: String = switch target {
        case "mkv": "matroska"
        case "ts", "m2ts": "mpegts"
        default: target
        }

        let urls: [URL]? = await MainActor.run {
            guard let session = ActiveConverterSessionRegistry.shared.activeSession else { return nil }
            return ContentViewModel.MediaKind.video.mediaStateSnapshot(in: session.viewModel).selectedSourceURLs
        }
        guard let urls else { return "MyConverter is not currently open." }
        guard !urls.isEmpty else { return "No videos are queued in MyConverter." }

        var rows: [String] = []
        for url in urls.prefix(5) {
            let meta = await FileRowMetadataLoader.loadSourceMetadata(for: url)
            if let codec = meta.videoCodec {
                let copyOK = target != "gif" && FFmpegVideoEncodingSupport.canStreamCopyVideo(sourceCodec: codec, toMuxer: muxer)
                rows.append("\(url.lastPathComponent) (\(codec.uppercased())): \(copyOK ? "stream copy supported" : "requires re-encoding") for \(target.uppercased())")
            } else {
                rows.append("\(url.lastPathComponent): codec unknown")
            }
        }
        return rows.joined(separator: "\n")
    }
}

@Generable(description: "Structured video conversion plan parsed from a user's natural-language request.")
private struct GenerableVideoSuggestion {
    @Guide(description: "Lowercase output container extension (e.g. mp4, mov, mkv, webm, gif), or nil if unchanged.")
    var formatExtension: String?

    @Guide(description: "Preferred video encoder from the allowed list, or nil if unchanged/Auto.")
    var encoderPreference: String?

    @Guide(description: "Target resolution preset, or Unchanged if not mentioned.", .anyOf([
        "Unchanged", "Original", "3840x2160", "2560x1440", "1920x1080",
        "1280x720", "640x480", "480x360", "320x240", "192x144"
    ]))
    var resolution: String

    @Guide(description: "Target frame rate in FPS (1 to 120) if requested, otherwise nil.")
    var frameRate: Int?

    @Guide(description: "Video quality preset, or Unchanged if not mentioned.", .anyOf([
        "Unchanged", "Best", "High", "Balanced", "Small File"
    ]))
    var quality: String

    @Guide(description: "Target video bitrate in Kbps (500 to 50000) only when explicitly requested, otherwise nil.")
    var videoBitRateKbps: Int?

    @Guide(description: "GIF playback speed multiplier (0.5 to 3.0) only when output is gif and speed is mentioned, otherwise nil.")
    var gifPlaybackSpeed: Double?

    @Guide(description: "Preferred audio encoder from the allowed list, or nil if unchanged/Auto.")
    var audioEncoderPreference: String?

    @Guide(description: "Audio channel mode, or Unchanged if not mentioned.", .anyOf(["Unchanged", "Auto", "Stereo", "Mono"]))
    var audioMode: String

    @Guide(description: "Audio bitrate in Kbps (64 to 320) only if requested, otherwise nil.")
    var audioBitRateKbps: Int?

    @Guide(description: "True when only changing container/format without re-encoding or touching quality/resolution/FPS.")
    var prefersStreamCopy: Bool

    @Guide(description: "True when the user asks to extract audio or convert the video to an audio format like mp3, m4a, wav, flac, or opus.")
    var wantsAudioOnly: Bool

    @Guide(description: "True if the user wants to convert/export now; false if they only want to change settings.")
    var shouldStartConversion: Bool

    @Guide(description: "One concise sentence in the user's language summarizing what will happen.")
    var summary: String
}

@Generable(description: "Structured image conversion plan parsed from a user's natural-language request.")
private struct GenerableImageSuggestion {
    @Guide(description: "Lowercase output image extension (e.g. png, jpg, webp, heic, avif, gif), or nil if unchanged.")
    var formatExtension: String?

    @Guide(description: "Target resolution preset, or Unchanged if not mentioned.", .anyOf([
        "Unchanged", "Original", "3840x2160", "2560x1440", "1920x1080",
        "1280x720", "640x480", "480x360", "320x240", "192x144"
    ]))
    var resolution: String

    @Guide(description: "Image compression quality, or Unchanged if not mentioned.", .anyOf([
        "Unchanged", "Best", "High", "Medium", "Low"
    ]))
    var quality: String

    @Guide(description: "PNG compression level, or Unchanged if not mentioned.", .anyOf([
        "Unchanged", "Fastest", "Balanced", "Smallest"
    ]))
    var pngCompressionLevel: String

    @Guide(description: "Whether to preserve multi-frame animation, or nil if unchanged.")
    var preserveAnimation: Bool?

    @Guide(description: "True if the user wants to convert/export now; false if they only want to change settings.")
    var shouldStartConversion: Bool

    @Guide(description: "One concise sentence in the user's language summarizing what will happen.")
    var summary: String
}

@Generable(description: "Structured audio conversion plan parsed from a user's natural-language request.")
private struct GenerableAudioSuggestion {
    @Guide(description: "Lowercase output audio extension (e.g. m4a, mp3, flac, wav, opus, ogg), or nil if unchanged.")
    var formatExtension: String?

    @Guide(description: "Preferred audio encoder from the allowed list, or nil if unchanged/Auto.")
    var encoderPreference: String?

    @Guide(description: "Audio channel mode, or Unchanged if not mentioned.", .anyOf(["Unchanged", "Auto", "Stereo", "Mono"]))
    var audioMode: String

    @Guide(description: "Sample rate in Hz (16000, 32000, 44100, or 48000) if requested, otherwise nil.")
    var sampleRateHz: Int?

    @Guide(description: "Audio bitrate in Kbps (64 to 320) only if requested, otherwise nil.")
    var audioBitRateKbps: Int?

    @Guide(description: "True if the user wants to convert/extract now; false if they only want to change settings.")
    var shouldStartConversion: Bool

    @Guide(description: "One concise sentence in the user's language summarizing what will happen.")
    var summary: String
}
#endif
