import AppIntents
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 1. Out-of-App & Universal Natural-Language Smart Conversion

struct SmartConvertMediaIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Smart Convert Media"
    static let description = IntentDescription(
        "Converts any video, image, or audio file using natural-language instructions such as 'change format to MP4 only without touching anything else', 'make a GIF', 'compress for Discord', or 'extract mono MP3 audio'.",
        categoryName: "Media Conversion",
        searchKeywords: ["video", "image", "audio", "convert", "mp4", "gif", "webp", "mp3", "smart", "compress", "remux"],
        resultValueName: "Converted Media Files"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Media Files",
        description: "One or more video, image, or audio files (including MOV, MP4, MKV, WebM, PNG, HEIC, MP3, FLAC) to convert.",
        supportedContentTypes: [.movie, .video, .audiovisualContent, .image, .audio, .data, .item]
    )
    var inputFiles: [IntentFile]

    @Parameter(
        title: "Request",
        description: "Natural-language instructions describing the desired format, quality, resolution, or constraints.",
        requestValueDialog: IntentDialog("How would you like to convert these files?")
    )
    var request: String

    static var parameterSummary: some ParameterSummary {
        Summary("Convert \(\.$inputFiles) with \(\.$request)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog {
        guard !inputFiles.isEmpty else {
            return .result(
                value: [],
                dialog: IntentDialog("No files were provided to convert.")
            )
        }

        let detectedKind = Self.detectPrimaryMediaKind(for: inputFiles)
        let outcome: (files: [IntentFile], summary: String)
        switch detectedKind {
        case .image:
            outcome = try await performSmartImageConversion()
        case .audio:
            outcome = try await performSmartAudioConversion()
        case .video:
            outcome = try await performSmartVideoOrAudioExtractionConversion()
        }
        return .result(
            value: outcome.files,
            dialog: IntentDialog("\(outcome.summary)")
        )
    }

    private func performSmartVideoOrAudioExtractionConversion() async throws
        -> (files: [IntentFile], summary: String)
    {
        let availableVideoExtensions = VideoOutputFormatChoice.allCases.map(\.rawValue)
        let suggestion = try await SmartPresetAssistant.suggestVideo(
            prompt: request,
            availableExtensions: availableVideoExtensions,
            availableVideoEncoders: VideoEncoderOption.allCases.map(\.rawValue),
            availableAudioEncoders: AudioEncoderOption.allCases.map(\.rawValue)
        )

        if suggestion.wantsAudioOnly {
            return try await performSmartAudioConversion()
        }

        let formatChoice = Self.resolveVideoFormatChoice(from: suggestion.formatExtension)
        let formatOption = formatChoice.videoFormatOption
        let dimensions = Self.resolveResolutionDimensions(from: suggestion.resolution)
        let fps = suggestion.frameRate.map { Self.clampFPS($0) }
        let qualityPreset = Self.resolveVideoQualityPreset(from: suggestion.quality)
        let videoEncoder = Self.resolveVideoEncoder(
            from: suggestion.encoderPreference,
            for: formatOption,
            prefersStreamCopy: suggestion.prefersStreamCopy
        )
        let audioEncoder = Self.resolveAudioEncoder(
            from: suggestion.audioEncoderPreference,
            for: formatOption,
            prefersStreamCopy: suggestion.prefersStreamCopy
        )
        let audioChannels = Self.resolveAudioChannels(from: suggestion.audioMode)
        let gifSpeed = formatOption.usesGIFPalettePipeline
            ? Self.resolveGIFSpeed(from: suggestion.gifPlaybackSpeed)
            : nil

        let prefersStreamCopy = !formatOption.usesGIFPalettePipeline
            && (suggestion.prefersStreamCopy
                || (dimensions == nil
                    && fps == nil
                    && videoEncoder == .auto
                    && audioEncoder == .auto
                    && audioChannels == nil
                    && suggestion.videoBitRateKbps == nil
                    && (qualityPreset == .best || qualityPreset == .high)))

        let settings = VideoOutputSettings(
            containerFormat: formatOption,
            videoCodecCandidates: videoEncoder.codecCandidates,
            prefersStreamCopy: prefersStreamCopy,
            useHEVCTag: videoEncoder.usesHEVCCodec,
            resolution: dimensions,
            frameRate: fps,
            gifPlaybackSpeed: gifSpeed,
            videoQuality: qualityPreset,
            videoBitRateKbps: suggestion.videoBitRateKbps.map { max(500, min($0, 50_000)) },
            audioCodecCandidates: formatOption.supportsAudioTrack ? audioEncoder.codecCandidates : [],
            audioChannels: formatOption.supportsAudioTrack ? audioChannels : nil,
            sampleRate: nil,
            audioBitRateKbps: formatOption.supportsAudioTrack
                ? suggestion.audioBitRateKbps.map { max(64, min($0, 320)) }
                : nil
        )

        #if os(macOS)
        let isMacOS = true
        #else
        let isMacOS = false
        #endif
        let workload: HardwareCapabilitySupport.VideoBatchWorkload
        if formatOption.usesGIFPalettePipeline {
            workload = .gifPalette
        } else if VideoEncoderOption.h264GPU.isCompatible(with: formatOption)
            || VideoEncoderOption.h265GPU.isCompatible(with: formatOption)
            || VideoEncoderOption.proresGPU.isCompatible(with: formatOption) {
            workload = .hardwareEncoded
        } else {
            workload = .multiThreadedCPU
        }
        let maxConcurrency = HardwareCapabilitySupport.recommendedVideoBatchConcurrency(
            isMacOS: isMacOS,
            workload: workload
        )
        let ffmpegContext = VideoConversionEngine.makeFFmpegExecutionContext()

        let convertedFiles = try await performBatchConversion(
            files: inputFiles,
            progressTitle: String(localized: "Smart Converting Video"),
            prefersGPU: true,
            maxConcurrency: maxConcurrency,
            fallbackInputExtension: "mov",
            outputFileExtension: formatOption.fileExtension,
            outputContentType: formatChoice.contentType
        ) { inputURL, outputURL, onProgress in
            try await VideoConversionEngine.convert(
                inputURL: inputURL,
                outputURL: outputURL,
                outputSettings: settings,
                inputDurationSeconds: nil,
                ffmpegContext: ffmpegContext,
                onProgress: onProgress
            )
        }

        return (convertedFiles, suggestion.summary)
    }

    private func performSmartImageConversion() async throws
        -> (files: [IntentFile], summary: String)
    {
        let availableImageExtensions = ImageOutputFormatChoice.allCases.map(\.rawValue) + ["jpg"]
        let suggestion = try await SmartPresetAssistant.suggestImage(
            prompt: request,
            availableExtensions: availableImageExtensions,
            sourceIsAnimated: false
        )

        let formatChoice = Self.resolveImageFormatChoice(from: suggestion.formatExtension)
        let formatOption = formatChoice.imageFormatOption
        let dimensions = Self.resolveResolutionDimensions(from: suggestion.resolution)
        let qualityOption = Self.resolveImageQualityOption(from: suggestion.quality)
        let compressionQuality = formatOption.supportsCompressionQuality ? qualityOption.compressionQuality : nil
        let pngLevel = formatOption.supportsPNGCompressionLevel
            ? Self.resolvePNGCompressionLevel(from: suggestion.pngCompressionLevel)
            : nil
        let keepAnimation = formatOption.supportsAnimation && (suggestion.preserveAnimation ?? true)

        #if os(macOS)
        let isMacOS = true
        #else
        let isMacOS = false
        #endif
        let usesAnimatedFFmpeg = !ImageConversionEngine.canEncodeWithImageIO(formatOption)
        let maxConcurrency = HardwareCapabilitySupport.recommendedImageBatchConcurrency(
            isMacOS: isMacOS,
            usesAnimatedFFmpeg: usesAnimatedFFmpeg
        )
        let ffmpegContext = ImageConversionEngine.makeFFmpegExecutionContext()

        let convertedFiles = try await performBatchConversion(
            files: inputFiles,
            progressTitle: String(localized: "Smart Converting Image"),
            prefersGPU: true,
            maxConcurrency: maxConcurrency,
            fallbackInputExtension: "png",
            outputFileExtension: formatOption.fileExtension,
            outputContentType: formatChoice.contentType
        ) { inputURL, outputURL, onProgress in
            let capabilities = await ImageConversionEngine.sourceCapabilities(for: inputURL)
            let settings = ImageOutputSettings(
                containerFormat: formatOption,
                resolution: dimensions,
                compressionQuality: compressionQuality,
                pngCompressionLevel: pngLevel,
                preserveAnimation: keepAnimation,
                sourceIsAnimated: capabilities.frameCount > 1,
                sourceHasAlpha: capabilities.hasAlpha
            )

            return try await ImageConversionEngine.convert(
                inputURL: inputURL,
                outputURL: outputURL,
                outputSettings: settings,
                ffmpegContext: ffmpegContext,
                onProgress: onProgress
            )
        }

        return (convertedFiles, suggestion.summary)
    }

    private func performSmartAudioConversion() async throws
        -> (files: [IntentFile], summary: String)
    {
        let availableAudioExtensions = AudioOutputFormatChoice.allCases.map(\.rawValue)
        let suggestion = try await SmartPresetAssistant.suggestAudio(
            prompt: request,
            availableExtensions: availableAudioExtensions,
            availableAudioEncoders: AudioEncoderOption.allCases.map(\.rawValue)
        )

        let formatChoice = Self.resolveAudioFormatChoice(from: suggestion.formatExtension)
        let formatOption = formatChoice.audioFormatOption
        let isLosslessFormat = formatChoice == .wav || formatChoice == .flac
        let bitRateKbps = isLosslessFormat ? nil : suggestion.audioBitRateKbps.map { max(64, min($0, 320)) }
        let channels = Self.resolveAudioChannels(from: suggestion.audioMode)
        let sampleRate = Self.resolveSampleRate(from: suggestion.sampleRateHz)

        let settings = AudioOutputSettings(
            containerFormat: formatOption,
            audioCodecCandidates: [],
            prefersStreamCopy: bitRateKbps == nil && channels == nil && sampleRate == nil,
            audioChannels: channels,
            sampleRate: sampleRate,
            audioBitRateKbps: bitRateKbps
        )

        #if os(macOS)
        let isMacOS = true
        let supportsParallelNativeAudio = false
        #else
        let isMacOS = false
        let supportsParallelNativeAudio = VideoConversionEngine.supportsIOSNativeParallelAudioConversion(
            format: formatOption,
            encoder: .auto
        )
        #endif
        let maxConcurrency = HardwareCapabilitySupport.recommendedAudioBatchConcurrency(
            isMacOS: isMacOS,
            supportsParallelNativeAudio: supportsParallelNativeAudio
        )
        let ffmpegContext = VideoConversionEngine.makeFFmpegExecutionContext()

        let convertedFiles = try await performBatchConversion(
            files: inputFiles,
            progressTitle: String(localized: "Smart Converting Audio"),
            prefersGPU: false,
            maxConcurrency: maxConcurrency,
            fallbackInputExtension: "m4a",
            outputFileExtension: formatOption.fileExtension,
            outputContentType: formatChoice.contentType
        ) { inputURL, outputURL, onProgress in
            try await VideoConversionEngine.convertAudio(
                inputURL: inputURL,
                outputURL: outputURL,
                outputSettings: settings,
                inputDurationSeconds: nil,
                ffmpegContext: ffmpegContext,
                onProgress: onProgress
            )
        }

        return (convertedFiles, suggestion.summary)
    }

    // MARK: - Media Kind & Option Resolution Helpers

    private enum DetectedKind {
        case video
        case image
        case audio
    }

    private nonisolated static func detectPrimaryMediaKind(for files: [IntentFile]) -> DetectedKind {
        guard let first = files.first else { return .video }

        if let type = first.type {
            if type.conforms(to: .image) && !type.conforms(to: .gif) {
                return .image
            }
            if type.conforms(to: .movie) || type.conforms(to: .video) || type.conforms(to: .audiovisualContent) {
                return .video
            }
            if type.conforms(to: .audio) {
                return .audio
            }
            if type.conforms(to: .image) {
                return .image
            }
        }

        let ext = URL(filePath: first.filename).pathExtension.lowercased()
        let imageExts: Set<String> = ["png", "jpg", "jpeg", "webp", "heic", "heif", "avif", "tiff", "tif", "bmp"]
        let audioExts: Set<String> = ["mp3", "m4a", "wav", "flac", "aac", "ogg", "opus", "aiff", "caf"]
        if imageExts.contains(ext) { return .image }
        if audioExts.contains(ext) { return .audio }
        return .video
    }

    private nonisolated static func resolveVideoFormatChoice(from ext: String?) -> VideoOutputFormatChoice {
        guard let ext else { return .mp4 }
        let normalized = ext.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return VideoOutputFormatChoice(rawValue: normalized) ?? .mp4
    }

    private nonisolated static func resolveImageFormatChoice(from ext: String?) -> ImageOutputFormatChoice {
        guard let ext else { return .png }
        let normalized = ext.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalized == "jpg" || normalized == "jpeg" { return .jpeg }
        if normalized == "heif" { return .heic }
        return ImageOutputFormatChoice(rawValue: normalized) ?? .png
    }

    private nonisolated static func resolveAudioFormatChoice(from ext: String?) -> AudioOutputFormatChoice {
        guard let ext else { return .m4a }
        let normalized = ext.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalized == "aac" { return .m4a }
        return AudioOutputFormatChoice(rawValue: normalized) ?? .m4a
    }

    private nonisolated static func resolveResolutionDimensions(from raw: String?) -> (width: Int, height: Int)? {
        guard let raw else { return nil }
        let lower = raw.lowercased()
        if lower.contains("4k") || lower.contains("2160") { return (3840, 2160) }
        if lower.contains("1440") || lower.contains("2k") { return (2560, 1440) }
        if lower.contains("1080") { return (1920, 1080) }
        if lower.contains("720") { return (1280, 720) }
        if lower.contains("480") { return (640, 480) }
        if lower.contains("360") { return (480, 360) }
        if lower.contains("240") { return (320, 240) }
        return nil
    }

    private nonisolated static func resolveVideoQualityPreset(from raw: String?) -> VideoQualityPreset {
        guard let raw else { return .best }
        let lower = raw.lowercased()
        if lower.contains("small") || lower.contains("compact") || lower.contains("low") { return .compact }
        if lower.contains("balanc") || lower.contains("medium") { return .balanced }
        if lower.contains("high") { return .high }
        return .best
    }

    private nonisolated static func resolveImageQualityOption(from raw: String?) -> ImageQualityOption {
        guard let raw else { return .best }
        let lower = raw.lowercased()
        if lower.contains("low") { return .low }
        if lower.contains("medium") || lower.contains("balanc") { return .medium }
        if lower.contains("high") { return .high }
        return .best
    }

    private nonisolated static func resolvePNGCompressionLevel(from raw: String?) -> Int? {
        guard let raw else { return nil }
        let lower = raw.lowercased()
        if lower.contains("fast") { return 1 }
        if lower.contains("small") { return 9 }
        if lower.contains("balanc") { return 6 }
        return nil
    }

    private nonisolated static func resolveVideoEncoder(
        from raw: String?,
        for format: VideoFormatOption,
        prefersStreamCopy: Bool
    ) -> VideoEncoderOption {
        guard !prefersStreamCopy, let raw else { return .auto }
        let lower = raw.lowercased()
        let candidate: VideoEncoderOption
        if lower.contains("265") || lower.contains("hevc") {
            candidate = .h265GPU
        } else if lower.contains("264") || lower.contains("avc") {
            candidate = .h264GPU
        } else if lower.contains("prores") {
            candidate = .proresGPU
        } else if lower.contains("av1") {
            candidate = .av1CPU
        } else if lower.contains("vp9") {
            candidate = .vp9CPU
        } else {
            candidate = .auto
        }
        return candidate.isCompatible(with: format) ? candidate : .auto
    }

    private nonisolated static func resolveAudioEncoder(
        from raw: String?,
        for format: VideoFormatOption,
        prefersStreamCopy: Bool
    ) -> AudioEncoderOption {
        guard !prefersStreamCopy, let raw else { return .auto }
        let lower = raw.lowercased()
        if let match = AudioEncoderOption.allCases.first(where: { $0.rawValue.lowercased() == lower }),
           match.isCompatible(with: format) {
            return match
        }
        return .auto
    }

    private nonisolated static func resolveAudioChannels(from raw: String?) -> Int? {
        guard let raw else { return nil }
        let lower = raw.lowercased()
        if lower.contains("mono") { return 1 }
        if lower.contains("stereo") { return 2 }
        return nil
    }

    private nonisolated static func resolveSampleRate(from hz: Int?) -> Int? {
        guard let hz else { return nil }
        let valid = [16_000, 32_000, 44_100, 48_000]
        return valid.min(by: { abs($0 - hz) < abs($1 - hz) })
    }

    private nonisolated static func resolveGIFSpeed(from speed: Double?) -> Double {
        guard let speed, speed.isFinite else { return 1.5 }
        return max(0.5, min(speed, 3.0))
    }

    private nonisolated static func clampFPS(_ fps: Int) -> Int {
        max(1, min(fps, 120))
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension SmartConvertMediaIntent: CancellableIntent {}

@available(iOS 27.0, macOS 27.0, *)
extension SmartConvertMediaIntent: LongRunningIntent {}

// MARK: - 2. In-App Active Queue Control via Siri

struct ControlCurrentConversionIntent: AppIntent {
    static let title: LocalizedStringResource = "Configure & Convert Current Files"
    static let description = IntentDescription(
        "Applies a natural-language conversion instruction to the video, image, or audio files currently loaded in the open MyConverter window and starts converting them unless the user only asked to adjust settings.",
        categoryName: "In-App Control",
        searchKeywords: ["configure", "settings", "convert", "current", "video", "image", "audio", "mp4", "gif"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Request",
        description: "What to change or convert, e.g. 'change format to MP4 only without touching anything else' or 'make it a GIF'.",
        requestValueDialog: IntentDialog("How would you like to configure or convert the loaded files?")
    )
    var request: String

    static var parameterSummary: some ParameterSummary {
        Summary("Apply \(\.$request) to current files in MyConverter")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        guard let session = ActiveConverterSessionRegistry.shared.activeSession else {
            let message = String(localized: "MyConverter doesn't have an open window right now. Open the app or pass files directly to Smart Convert Media.")
            return .result(
                dialog: IntentDialog(full: "\(message)", supporting: "MyConverter isn't open."),
                view: SiriConversionSnippetView(
                    title: String(localized: "MyConverter"),
                    subtitle: message,
                    systemImage: "sparkles"
                )
            )
        }

        let viewModel = session.viewModel
        let targetKind = ActiveConverterSessionRegistry.shared.resolveTargetKind(
            in: viewModel,
            activeTab: session.entry.selectedTab
        )

        if targetKind.isConversionBusy(in: viewModel) {
            let message = String(localized: "A conversion is already running. Cancel it or wait for it to finish first.")
            let snapshot = targetKind.mediaStateSnapshot(in: viewModel)
            return .result(
                dialog: IntentDialog(full: "\(message)", supporting: "Conversion in progress."),
                view: SiriConversionSnippetView(
                    title: targetKind.converterTitle,
                    subtitle: message,
                    systemImage: targetKind.sidebarSystemImage,
                    tint: targetKind.liquidGlassTint,
                    progress: snapshot.displayedProgress
                )
            )
        }

        let desiredTab = ConverterTab(kind: targetKind)
        if session.entry.selectedTab != desiredTab {
            session.entry.selectTab(desiredTab)
        }

        let result = try await viewModel.applySmartPreset(prompt: request, for: targetKind)

        if targetKind == .video && result.wantsAudioOnly {
            let queuedVideos = ContentViewModel.MediaKind.video.mediaStateSnapshot(in: viewModel).selectedSourceURLs
            if !queuedVideos.isEmpty && !ContentViewModel.MediaKind.audio.isConversionBusy(in: viewModel) {
                ContentViewModel.MediaKind.audio.applyImportedSources(queuedVideos, in: viewModel)
                session.entry.selectTab(.audio)
                let audioResult = try await viewModel.applySmartPreset(prompt: request, for: .audio)
                let badges = audioResult.appliedBadges
                if audioResult.shouldStartConversion {
                    session.entry.startConversion(.audio)
                    let full = String(localized: "\(audioResult.summary) Started extracting audio from \(queuedVideos.count) file(s).")
                    return .result(
                        dialog: IntentDialog(full: "\(full)", supporting: "Extracting audio…"),
                        view: SiriConversionSnippetView(
                            title: String(localized: "Extracting Audio"),
                            subtitle: audioResult.summary,
                            systemImage: "waveform",
                            tint: ContentViewModel.MediaKind.audio.liquidGlassTint,
                            badges: badges
                        )
                    )
                }
                return .result(
                    dialog: IntentDialog(full: "\(audioResult.summary)", supporting: "Audio settings updated."),
                    view: SiriConversionSnippetView(
                        title: String(localized: "Audio Settings Updated"),
                        subtitle: audioResult.summary,
                        systemImage: "waveform",
                        tint: ContentViewModel.MediaKind.audio.liquidGlassTint,
                        badges: badges
                    )
                )
            }
        }

        var badges = result.appliedBadges
        if result.prefersStreamCopy && !badges.contains("Stream Copy") {
            badges.append("Stream Copy")
        }

        let fileCount = targetKind.mediaStateSnapshot(in: viewModel).selectedFileCount
        if result.shouldStartConversion && fileCount > 0 {
            let screenState = targetKind.converterRenderState(in: viewModel).screenState
            if screenState.canConvert {
                session.entry.startConversion(targetKind)
                let full = String(localized: "\(result.summary) Started converting \(fileCount) file(s).")
                return .result(
                    dialog: IntentDialog(full: "\(full)", supporting: "Converting \(fileCount) file(s)…"),
                    view: SiriConversionSnippetView(
                        title: targetKind.converterTitle,
                        subtitle: result.summary,
                        systemImage: targetKind.sidebarSystemImage,
                        tint: targetKind.liquidGlassTint,
                        badges: badges
                    )
                )
            }
        }

        return .result(
            dialog: IntentDialog(full: "\(result.summary)", supporting: "Settings updated."),
            view: SiriConversionSnippetView(
                title: targetKind.converterTitle,
                subtitle: result.summary,
                systemImage: targetKind.sidebarSystemImage,
                tint: targetKind.liquidGlassTint,
                badges: badges
            )
        )
    }
}

// MARK: - 3. Dedicated Instant Start & Lifecycle Control

struct StartCurrentConversionIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Conversion"
    static let description = IntentDescription(
        "Immediately starts converting the video, image, or audio files currently loaded in the open MyConverter app using the current settings.",
        categoryName: "In-App Control",
        searchKeywords: ["start", "convert", "run", "export", "video", "image", "audio"]
    )
    static let openAppWhenRun: Bool = false

    static var parameterSummary: some ParameterSummary {
        Summary("Start converting in MyConverter")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        guard let session = ActiveConverterSessionRegistry.shared.activeSession else {
            let message = String(localized: "MyConverter is not currently open.")
            return .result(
                dialog: IntentDialog("\(message)"),
                view: SiriConversionSnippetView(
                    title: String(localized: "MyConverter"),
                    subtitle: message,
                    systemImage: "play.fill"
                )
            )
        }

        let viewModel = session.viewModel
        let targetKind = ActiveConverterSessionRegistry.shared.resolveTargetKind(
            in: viewModel,
            activeTab: session.entry.selectedTab
        )
        let snapshot = targetKind.mediaStateSnapshot(in: viewModel)

        if snapshot.isConverting {
            let message = String(localized: "Conversion is already in progress.")
            return .result(
                dialog: IntentDialog("\(message)"),
                view: SiriConversionSnippetView(
                    title: targetKind.converterTitle,
                    subtitle: message,
                    systemImage: targetKind.sidebarSystemImage,
                    tint: targetKind.liquidGlassTint,
                    progress: snapshot.displayedProgress
                )
            )
        }
        guard snapshot.selectedFileCount > 0 else {
            let message = String(localized: "There are no files loaded in MyConverter yet.")
            return .result(
                dialog: IntentDialog("\(message)"),
                view: SiriConversionSnippetView(
                    title: targetKind.converterTitle,
                    subtitle: message,
                    systemImage: targetKind.sidebarSystemImage,
                    tint: targetKind.liquidGlassTint
                )
            )
        }

        session.entry.startConversion(targetKind)
        let formatLabel = targetKind.selectedOutputFormatBadge(in: viewModel)
        let message = String(localized: "Started converting \(snapshot.selectedFileCount) file(s).")
        return .result(
            dialog: IntentDialog(full: "\(message)", supporting: "Converting \(snapshot.selectedFileCount) file(s)…"),
            view: SiriConversionSnippetView(
                title: targetKind.converterTitle,
                subtitle: message,
                systemImage: targetKind.sidebarSystemImage,
                tint: targetKind.liquidGlassTint,
                badges: formatLabel.map { [$0] } ?? []
            )
        )
    }
}

nonisolated enum ConversionLifecycleAction: String, AppEnum, Sendable {
    case start
    case cancel
    case status

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Conversion Action"

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .start: "Start Conversion",
        .cancel: "Cancel Conversion",
        .status: "Check Status"
    ]
}

struct ControlActiveConversionLifecycleIntent: AppIntent {
    static let title: LocalizedStringResource = "Control Active Conversion"
    static let description = IntentDescription(
        "Starts, cancels, or checks the live progress percentage of the active conversion inside MyConverter.",
        categoryName: "In-App Control",
        searchKeywords: ["status", "progress", "cancel", "stop", "start", "conversion"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Action",
        description: "Whether to start the conversion, cancel an active conversion, or check conversion progress.",
        default: .status
    )
    var action: ConversionLifecycleAction

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$action) in MyConverter")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        guard let session = ActiveConverterSessionRegistry.shared.activeSession else {
            let message = String(localized: "MyConverter is not currently open.")
            return .result(
                dialog: IntentDialog("\(message)"),
                view: SiriConversionSnippetView(
                    title: String(localized: "MyConverter"),
                    subtitle: message,
                    systemImage: "gauge.with.dots.needle.33percent"
                )
            )
        }

        let viewModel = session.viewModel
        let targetKind = ActiveConverterSessionRegistry.shared.resolveTargetKind(
            in: viewModel,
            activeTab: session.entry.selectedTab
        )
        let snapshot = targetKind.mediaStateSnapshot(in: viewModel)

        switch action {
        case .start:
            if snapshot.isConverting {
                let message = String(localized: "Conversion is already in progress.")
                return .result(
                    dialog: IntentDialog("\(message)"),
                    view: SiriConversionSnippetView(
                        title: targetKind.converterTitle,
                        subtitle: message,
                        systemImage: targetKind.sidebarSystemImage,
                        tint: targetKind.liquidGlassTint,
                        progress: snapshot.displayedProgress
                    )
                )
            }
            guard snapshot.selectedFileCount > 0 else {
                let message = String(localized: "There are no files loaded in MyConverter yet.")
                return .result(
                    dialog: IntentDialog("\(message)"),
                    view: SiriConversionSnippetView(
                        title: targetKind.converterTitle,
                        subtitle: message,
                        systemImage: targetKind.sidebarSystemImage,
                        tint: targetKind.liquidGlassTint
                    )
                )
            }
            session.entry.startConversion(targetKind)
            let message = String(localized: "Started converting \(snapshot.selectedFileCount) file(s).")
            return .result(
                dialog: IntentDialog(full: "\(message)", supporting: "Converting…"),
                view: SiriConversionSnippetView(
                    title: targetKind.converterTitle,
                    subtitle: message,
                    systemImage: targetKind.sidebarSystemImage,
                    tint: targetKind.liquidGlassTint
                )
            )

        case .cancel:
            for kind in ContentViewModel.MediaKind.allCases where kind.isConverting(in: viewModel) {
                session.entry.cancelConversion(kind)
                let message = String(localized: "Cancelled the active conversion.")
                return .result(
                    dialog: IntentDialog("\(message)"),
                    view: SiriConversionSnippetView(
                        title: kind.converterTitle,
                        subtitle: message,
                        systemImage: "xmark.circle.fill",
                        tint: .orange
                    )
                )
            }
            let idleMessage = String(localized: "There is no active conversion to cancel.")
            return .result(
                dialog: IntentDialog("\(idleMessage)"),
                view: SiriConversionSnippetView(
                    title: String(localized: "MyConverter"),
                    subtitle: idleMessage,
                    systemImage: "checkmark.circle"
                )
            )

        case .status:
            for kind in ContentViewModel.MediaKind.allCases where kind.isConverting(in: viewModel) {
                let kindSnapshot = kind.mediaStateSnapshot(in: viewModel)
                let percent = Int((min(max(kindSnapshot.displayedProgress, 0), 1) * 100).rounded())
                let detail = kindSnapshot.totalBatchCount > 1
                    ? String(localized: "Converting file \(max(kindSnapshot.currentBatchIndex, 1)) of \(kindSnapshot.totalBatchCount), \(percent)% complete.")
                    : String(localized: "Conversion is \(percent)% complete.")
                return .result(
                    dialog: IntentDialog(full: "\(detail)", supporting: "\(percent)% complete"),
                    view: SiriConversionSnippetView(
                        title: kind.converterTitle,
                        subtitle: detail,
                        systemImage: kind.sidebarSystemImage,
                        tint: kind.liquidGlassTint,
                        progress: kindSnapshot.displayedProgress
                    )
                )
            }
            if snapshot.selectedFileCount > 0 {
                let message = String(localized: "\(snapshot.selectedFileCount) file(s) are queued and ready to convert.")
                return .result(
                    dialog: IntentDialog("\(message)"),
                    view: SiriConversionSnippetView(
                        title: targetKind.converterTitle,
                        subtitle: message,
                        systemImage: targetKind.sidebarSystemImage,
                        tint: targetKind.liquidGlassTint
                    )
                )
            }
            let idle = String(localized: "MyConverter is idle with no files queued.")
            return .result(
                dialog: IntentDialog("\(idle)"),
                view: SiriConversionSnippetView(
                    title: String(localized: "MyConverter"),
                    subtitle: idle,
                    systemImage: "sparkles"
                )
            )
        }
    }
}

private extension ContentViewModel.MediaKind {
    @MainActor
    func selectedOutputFormatBadge(in viewModel: ContentViewModel) -> String? {
        switch self {
        case .video:
            return viewModel.videoOptionsState.selectedOutputFormat.displayName
        case .image:
            return viewModel.imageOptionsState.selectedOutputFormat.displayName
        case .audio:
            return viewModel.audioOptionsState.selectedOutputFormat.displayName
        }
    }
}

