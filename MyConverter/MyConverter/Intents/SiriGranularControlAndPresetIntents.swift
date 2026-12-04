import AppIntents
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Granular Typed AppEnums for Siri AI Parameter Filling

nonisolated enum VideoEncoderChoice: String, AppEnum, Sendable {
    case auto
    case h265GPU
    case h264GPU
    case proresGPU
    case av1CPU
    case vp9CPU

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Video Encoder"

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .auto: "Auto",
        .h265GPU: "H.265 (GPU / HEVC)",
        .h264GPU: "H.264 (GPU / AVC)",
        .proresGPU: "ProRes (GPU)",
        .av1CPU: "AV1 (CPU)",
        .vp9CPU: "VP9 (CPU)"
    ]

    var option: VideoEncoderOption {
        switch self {
        case .auto: .auto
        case .h265GPU: .h265GPU
        case .h264GPU: .h264GPU
        case .proresGPU: .proresGPU
        case .av1CPU: .av1CPU
        case .vp9CPU: .vp9CPU
        }
    }
}

nonisolated enum PNGCompressionChoice: String, AppEnum, Sendable {
    case fastest
    case balanced
    case smallest

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "PNG Compression"

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .fastest: "Fastest",
        .balanced: "Balanced",
        .smallest: "Smallest File"
    ]

    var option: PNGCompressionLevelOption {
        switch self {
        case .fastest: .fastest
        case .balanced: .balanced
        case .smallest: .smallest
        }
    }
}

nonisolated enum AudioSampleRateChoice: String, AppEnum, Sendable {
    case original
    case hz48000
    case hz44100
    case hz32000
    case hz16000

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Sample Rate"

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .original: "Original",
        .hz48000: "48 kHz",
        .hz44100: "44.1 kHz",
        .hz32000: "32 kHz",
        .hz16000: "16 kHz"
    ]

    var option: SampleRateOption {
        switch self {
        case .original: .original
        case .hz48000: .hz48000
        case .hz44100: .hz44100
        case .hz32000: .hz32000
        case .hz16000: .hz16000
        }
    }
}

nonisolated enum ConversionUseCasePreset: String, AppEnum, Sendable {
    case discordCompact
    case youtubeHighQuality
    case appleHEVC
    case smoothGIF
    case webImageWebP
    case transparentPNG
    case podcastVoice
    case losslessAudio

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Conversion Preset"

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .discordCompact: DisplayRepresentation(
            title: "Discord & Messaging (Compact Video)",
            subtitle: "MP4 · 720p · Small File",
            image: .init(systemName: "arrow.down.right.and.arrow.up.left")
        ),
        .youtubeHighQuality: DisplayRepresentation(
            title: "YouTube & Social (1080p High)",
            subtitle: "MP4 · 1080p · High Quality",
            image: .init(systemName: "play.rectangle.fill")
        ),
        .appleHEVC: DisplayRepresentation(
            title: "Apple Devices (HEVC GPU)",
            subtitle: "MP4 · H.265(GPU) · High Quality",
            image: .init(systemName: "apple.logo")
        ),
        .smoothGIF: DisplayRepresentation(
            title: "Animated GIF",
            subtitle: "GIF · 720p · 15 FPS · 1.5x",
            image: .init(systemName: "sparkles.tv")
        ),
        .webImageWebP: DisplayRepresentation(
            title: "Web Optimized Image",
            subtitle: "WebP · High Quality",
            image: .init(systemName: "globe")
        ),
        .transparentPNG: DisplayRepresentation(
            title: "Lossless Transparent PNG",
            subtitle: "PNG · Smallest Compression",
            image: .init(systemName: "checkerboard.rectangle")
        ),
        .podcastVoice: DisplayRepresentation(
            title: "Podcast & Voice Audio",
            subtitle: "MP3 · Mono · 128 Kbps",
            image: .init(systemName: "mic.fill")
        ),
        .losslessAudio: DisplayRepresentation(
            title: "Lossless Audio Archive",
            subtitle: "FLAC · Original Sample Rate",
            image: .init(systemName: "waveform")
        )
    ]

    var targetMediaKind: ContentViewModel.MediaKind {
        switch self {
        case .discordCompact, .youtubeHighQuality, .appleHEVC, .smoothGIF:
            return .video
        case .webImageWebP, .transparentPNG:
            return .image
        case .podcastVoice, .losslessAudio:
            return .audio
        }
    }
}

// MARK: - 1. Granular In-App Video Settings Control (Partial Update)

struct ConfigureVideoSettingsIntent: AppIntent {
    static let title: LocalizedStringResource = "Configure Video Settings"
    static let description = IntentDescription(
        "Updates one or more specific video conversion settings (format, encoder, resolution, frame rate, quality, bitrate, GIF speed, or audio track options) in the open MyConverter window. Any omitted parameter remains unchanged.",
        categoryName: "In-App Control",
        searchKeywords: ["video", "settings", "encoder", "hevc", "h265", "h264", "resolution", "fps", "bitrate", "quality", "format"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Format", description: "Optional target video container format (MP4, MOV, MKV, WebM, or GIF).")
    var outputFormat: VideoOutputFormatChoice?

    @Parameter(title: "Video Encoder", description: "Optional video encoder (Auto, H.265 GPU, H.264 GPU, ProRes GPU, AV1 CPU, or VP9 CPU).")
    var encoder: VideoEncoderChoice?

    @Parameter(title: "Resolution", description: "Optional output resolution preset (Original, 4K, 1440p, 1080p, 720p, or 480p).")
    var resolution: MediaResolutionChoice?

    @Parameter(title: "Frame Rate", description: "Optional output frame rate in FPS (Original, 60, 30, 24, 15, or 10 FPS).")
    var frameRate: VideoFrameRateChoice?

    @Parameter(title: "Quality", description: "Optional video quality preset (Best, High, Balanced, or Small File).")
    var quality: VideoQualityChoice?

    @Parameter(
        title: "Video Bit Rate (Kbps)",
        description: "Optional custom video bit rate in Kbps (between 500 and 50,000 Kbps).",
        inclusiveRange: (500, 50_000)
    )
    var videoBitRateKbps: Int?

    @Parameter(title: "GIF Speed", description: "Optional GIF playback speed multiplier (0.5x to 3.0x) when outputting GIF.")
    var gifPlaybackSpeed: GIFSpeedChoice?

    @Parameter(title: "Audio Channels", description: "Optional audio channel mode (Auto, Stereo, or Mono).")
    var audioChannels: AudioChannelChoice?

    @Parameter(title: "Audio Bit Rate", description: "Optional audio track bit rate (Auto, or 64 to 320 Kbps).")
    var audioBitRate: AudioBitRateChoice?

    @Parameter(
        title: "Start Immediately",
        description: "Set to true to start converting queued videos immediately after updating settings.",
        default: false
    )
    var startImmediately: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Configure video settings in MyConverter") {
            \.$outputFormat
            \.$encoder
            \.$resolution
            \.$frameRate
            \.$quality
            \.$videoBitRateKbps
            \.$gifPlaybackSpeed
            \.$audioChannels
            \.$audioBitRate
            \.$startImmediately
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent {
        guard let session = ActiveConverterSessionRegistry.shared.activeSession else {
            let message = String(localized: "MyConverter is not currently open.")
            return .result(
                dialog: IntentDialog("\(message)"),
                snippetIntent: ConversionControlSnippetIntent(
                    headline: String(localized: "MyConverter"),
                    detail: message,
                    mediaKind: .video,
                    tone: .warning
                )
            )
        }

        let viewModel = session.viewModel
        if ContentViewModel.MediaKind.video.isConversionBusy(in: viewModel) {
            let message = String(localized: "Cannot change video settings while a video conversion is running.")
            return .result(
                dialog: IntentDialog("\(message)"),
                snippetIntent: ConversionControlSnippetIntent(
                    headline: ContentViewModel.MediaKind.video.converterTitle,
                    detail: message,
                    mediaKind: .video,
                    tone: .warning
                )
            )
        }

        if session.entry.selectedTab != .video {
            session.entry.selectTab(.video)
        }

        var badges: [String] = []
        if let outputFormat {
            let formatOption = outputFormat.videoFormatOption
            viewModel.videoOptionsState.selectedOutputFormat = formatOption
            badges.append(formatOption.displayName)
        }
        if let encoder {
            let encoderOption = encoder.option
            let allowed = viewModel.videoEncodingSelectionState.videoEncoderOptions
            if allowed.contains(encoderOption) {
                viewModel.videoOptionsState.selectedVideoEncoder = encoderOption
                if encoderOption != .auto { badges.append(encoderOption.rawValue) }
            }
        }
        if let resolution {
            let mapped = Self.resolutionOption(from: resolution)
            viewModel.videoOptionsState.selectedResolution = mapped
            if mapped != .original { badges.append(mapped.rawValue) }
        }
        if let frameRate {
            let mapped = Self.frameRateOption(from: frameRate)
            viewModel.videoOptionsState.selectedFrameRate = mapped
            if mapped != .original { badges.append(mapped.rawValue) }
        }
        if let quality {
            viewModel.videoOptionsState.selectedVideoQuality = quality.preset
            badges.append(quality.preset.rawValue)
        }
        if let videoBitRateKbps {
            let clamped = max(500, min(videoBitRateKbps, 50_000))
            viewModel.videoOptionsState.selectedVideoBitRate = .custom
            viewModel.videoOptionsState.customVideoBitRate = String(clamped)
            badges.append("\(clamped) Kbps")
        }
        if let gifPlaybackSpeed, viewModel.videoOptionsState.selectedOutputFormat.usesGIFPalettePipeline {
            let mapped = Self.gifSpeedOption(from: gifPlaybackSpeed)
            viewModel.videoOptionsState.selectedGIFPlaybackSpeed = mapped
            badges.append("GIF \(mapped.rawValue)")
        }
        if viewModel.videoOptionsState.selectedOutputFormat.supportsAudioTrack {
            if let audioChannels {
                let mapped = Self.audioModeOption(from: audioChannels)
                viewModel.videoOptionsState.selectedAudioMode = mapped
                if mapped != .auto { badges.append(mapped.rawValue) }
            }
            if let audioBitRate {
                let mapped = Self.audioBitRateOption(from: audioBitRate)
                viewModel.videoOptionsState.selectedAudioBitRate = mapped
            }
        }

        viewModel.normalizeVideoOptionDependencies()

        let fileCount = ContentViewModel.MediaKind.video.mediaStateSnapshot(in: viewModel).selectedFileCount
        if startImmediately && fileCount > 0 {
            let screenState = ContentViewModel.MediaKind.video.converterRenderState(in: viewModel).screenState
            if screenState.canConvert {
                session.entry.startConversion(.video)
                let message = String(localized: "Updated video settings and started converting \(fileCount) file(s).")
                return .result(
                    dialog: IntentDialog(full: "\(message)", supporting: "Converting \(fileCount) video(s)…"),
                    snippetIntent: ConversionControlSnippetIntent(
                        headline: ContentViewModel.MediaKind.video.converterTitle,
                        detail: message,
                        mediaKind: .video,
                        badges: badges
                    )
                )
            }
        }

        let summary = badges.isEmpty
            ? String(localized: "Video settings are ready.")
            : String(localized: "Updated video settings: \(badges.joined(separator: " · ")).")
        return .result(
            dialog: IntentDialog(full: "\(summary)", supporting: "Video settings updated"),
            snippetIntent: ConversionControlSnippetIntent(
                headline: ContentViewModel.MediaKind.video.converterTitle,
                detail: summary,
                mediaKind: .video,
                badges: badges
            )
        )
    }

    private static func resolutionOption(from choice: MediaResolutionChoice) -> ResolutionOption {
        switch choice {
        case .original: .original
        case .uhd4K: .r3840x2160
        case .qhd1440p: .r2560x1440
        case .fhd1080p: .r1920x1080
        case .hd720p: .r1280x720
        case .sd480p: .r640x480
        }
    }

    private static func frameRateOption(from choice: VideoFrameRateChoice) -> FrameRateOption {
        switch choice {
        case .original: .original
        case .fps60: .fps60
        case .fps30: .fps30
        case .fps24: .fps24
        case .fps15: .fps15
        case .fps10: .fps10
        }
    }

    private static func gifSpeedOption(from choice: GIFSpeedChoice) -> GIFPlaybackSpeedOption {
        switch choice {
        case .x0_5: .x0_5
        case .x1_0: .x1_0
        case .x1_25: .x1_25
        case .x1_5: .x1_5
        case .x2_0: .x2_0
        case .x3_0: .x3_0
        }
    }

    private static func audioModeOption(from choice: AudioChannelChoice) -> AudioModeOption {
        switch choice {
        case .auto: .auto
        case .stereo: .stereo
        case .mono: .mono
        }
    }

    private static func audioBitRateOption(from choice: AudioBitRateChoice) -> AudioBitRateOption {
        switch choice {
        case .auto: .auto
        case .kbps320: .kbps320
        case .kbps256: .kbps256
        case .kbps192: .kbps192
        case .kbps128: .kbps128
        case .kbps96: .kbps96
        case .kbps64: .kbps64
        }
    }
}

// MARK: - 2. Granular In-App Image Settings Control (Partial Update)

struct ConfigureImageSettingsIntent: AppIntent {
    static let title: LocalizedStringResource = "Configure Image Settings"
    static let description = IntentDescription(
        "Updates one or more specific image conversion settings (format, resolution, compression quality, PNG compression level, or animation preservation) in the open MyConverter window. Any omitted parameter remains unchanged.",
        categoryName: "In-App Control",
        searchKeywords: ["image", "photo", "settings", "png", "jpeg", "webp", "heic", "avif", "resolution", "quality", "animation"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Format", description: "Optional target image format (PNG, JPEG, WebP, HEIC, AVIF, or GIF).")
    var outputFormat: ImageOutputFormatChoice?

    @Parameter(title: "Resolution", description: "Optional output resolution preset (Original, 4K, 1440p, 1080p, 720p, or 480p).")
    var resolution: MediaResolutionChoice?

    @Parameter(title: "Quality", description: "Optional lossy compression quality preset (Best, High, Medium, or Low).")
    var quality: ImageQualityChoice?

    @Parameter(title: "PNG Compression", description: "Optional PNG compression level (Fastest, Balanced, or Smallest File).")
    var pngCompression: PNGCompressionChoice?

    @Parameter(title: "Preserve Animation", description: "Optional flag controlling whether animated image frames are preserved.")
    var preserveAnimation: Bool?

    @Parameter(
        title: "Start Immediately",
        description: "Set to true to start converting queued images immediately after updating settings.",
        default: false
    )
    var startImmediately: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Configure image settings in MyConverter") {
            \.$outputFormat
            \.$resolution
            \.$quality
            \.$pngCompression
            \.$preserveAnimation
            \.$startImmediately
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent {
        guard let session = ActiveConverterSessionRegistry.shared.activeSession else {
            let message = String(localized: "MyConverter is not currently open.")
            return .result(
                dialog: IntentDialog("\(message)"),
                snippetIntent: ConversionControlSnippetIntent(
                    headline: String(localized: "MyConverter"),
                    detail: message,
                    mediaKind: .image,
                    tone: .warning
                )
            )
        }

        let viewModel = session.viewModel
        if ContentViewModel.MediaKind.image.isConversionBusy(in: viewModel) {
            let message = String(localized: "Cannot change image settings while an image conversion is running.")
            return .result(
                dialog: IntentDialog("\(message)"),
                snippetIntent: ConversionControlSnippetIntent(
                    headline: ContentViewModel.MediaKind.image.converterTitle,
                    detail: message,
                    mediaKind: .image,
                    tone: .warning
                )
            )
        }

        if session.entry.selectedTab != .image {
            session.entry.selectTab(.image)
        }

        var badges: [String] = []
        if let outputFormat {
            let option = outputFormat.imageFormatOption
            viewModel.imageOptionsState.selectedOutputFormat = option
            badges.append(option.displayName)
        }
        if let resolution {
            let mapped: ResolutionOption = switch resolution {
            case .original: .original
            case .uhd4K: .r3840x2160
            case .qhd1440p: .r2560x1440
            case .fhd1080p: .r1920x1080
            case .hd720p: .r1280x720
            case .sd480p: .r640x480
            }
            viewModel.imageOptionsState.selectedResolution = mapped
            if mapped != .original { badges.append(mapped.rawValue) }
        }
        if let quality, viewModel.imageOptionsState.selectedOutputFormat.supportsCompressionQuality {
            let mapped: ImageQualityOption = switch quality {
            case .best: .best
            case .high: .high
            case .medium: .medium
            case .low: .low
            }
            viewModel.imageOptionsState.selectedQuality = mapped
            badges.append(mapped.rawValue)
        }
        if let pngCompression, viewModel.imageOptionsState.selectedOutputFormat.supportsPNGCompressionLevel {
            viewModel.imageOptionsState.selectedPNGCompressionLevel = pngCompression.option
            badges.append(pngCompression.option.rawValue)
        }
        if let preserveAnimation, viewModel.imageOptionsState.selectedOutputFormat.supportsAnimation {
            viewModel.imageOptionsState.preserveAnimation = preserveAnimation
            badges.append(preserveAnimation ? "Animated" : "Static")
        }

        let fileCount = ContentViewModel.MediaKind.image.mediaStateSnapshot(in: viewModel).selectedFileCount
        if startImmediately && fileCount > 0 {
            let screenState = ContentViewModel.MediaKind.image.converterRenderState(in: viewModel).screenState
            if screenState.canConvert {
                session.entry.startConversion(.image)
                let message = String(localized: "Updated image settings and started converting \(fileCount) file(s).")
                return .result(
                    dialog: IntentDialog(full: "\(message)", supporting: "Converting \(fileCount) image(s)…"),
                    snippetIntent: ConversionControlSnippetIntent(
                        headline: ContentViewModel.MediaKind.image.converterTitle,
                        detail: message,
                        mediaKind: .image,
                        badges: badges
                    )
                )
            }
        }

        let summary = badges.isEmpty
            ? String(localized: "Image settings are ready.")
            : String(localized: "Updated image settings: \(badges.joined(separator: " · ")).")
        return .result(
            dialog: IntentDialog(full: "\(summary)", supporting: "Image settings updated"),
            snippetIntent: ConversionControlSnippetIntent(
                headline: ContentViewModel.MediaKind.image.converterTitle,
                detail: summary,
                mediaKind: .image,
                badges: badges
            )
        )
    }
}

// MARK: - 3. Granular In-App Audio Settings Control (Partial Update)

struct ConfigureAudioSettingsIntent: AppIntent {
    static let title: LocalizedStringResource = "Configure Audio Settings"
    static let description = IntentDescription(
        "Updates one or more specific audio conversion settings (format, channels, sample rate, or bit rate) in the open MyConverter window. Any omitted parameter remains unchanged.",
        categoryName: "In-App Control",
        searchKeywords: ["audio", "settings", "mp3", "m4a", "flac", "wav", "opus", "mono", "stereo", "bitrate", "sample rate"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Format", description: "Optional target audio format (M4A, MP3, WAV, FLAC, or Opus).")
    var outputFormat: AudioOutputFormatChoice?

    @Parameter(title: "Channels", description: "Optional audio channel mode (Auto, Stereo, or Mono).")
    var channels: AudioChannelChoice?

    @Parameter(title: "Sample Rate", description: "Optional audio sample rate (Original, 48 kHz, 44.1 kHz, 32 kHz, or 16 kHz).")
    var sampleRate: AudioSampleRateChoice?

    @Parameter(title: "Bit Rate", description: "Optional audio bit rate in Kbps (Auto, or 64 to 320 Kbps) for lossy formats.")
    var bitRate: AudioBitRateChoice?

    @Parameter(
        title: "Start Immediately",
        description: "Set to true to start converting queued audio files immediately after updating settings.",
        default: false
    )
    var startImmediately: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Configure audio settings in MyConverter") {
            \.$outputFormat
            \.$channels
            \.$sampleRate
            \.$bitRate
            \.$startImmediately
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent {
        guard let session = ActiveConverterSessionRegistry.shared.activeSession else {
            let message = String(localized: "MyConverter is not currently open.")
            return .result(
                dialog: IntentDialog("\(message)"),
                snippetIntent: ConversionControlSnippetIntent(
                    headline: String(localized: "MyConverter"),
                    detail: message,
                    mediaKind: .audio,
                    tone: .warning
                )
            )
        }

        let viewModel = session.viewModel
        if ContentViewModel.MediaKind.audio.isConversionBusy(in: viewModel) {
            let message = String(localized: "Cannot change audio settings while an audio conversion is running.")
            return .result(
                dialog: IntentDialog("\(message)"),
                snippetIntent: ConversionControlSnippetIntent(
                    headline: ContentViewModel.MediaKind.audio.converterTitle,
                    detail: message,
                    mediaKind: .audio,
                    tone: .warning
                )
            )
        }

        if session.entry.selectedTab != .audio {
            session.entry.selectTab(.audio)
        }

        var badges: [String] = []
        if let outputFormat {
            let option = outputFormat.audioFormatOption
            viewModel.audioOptionsState.selectedOutputFormat = option
            badges.append(option.displayName)
        }
        if let channels {
            let mapped: AudioModeOption = switch channels {
            case .auto: .auto
            case .stereo: .stereo
            case .mono: .mono
            }
            viewModel.audioOptionsState.selectedOutputMode = mapped
            if mapped != .auto { badges.append(mapped.rawValue) }
        }
        if let sampleRate, viewModel.audioOptionsState.selectedOutputEncoder.supportsSampleRate {
            let mapped = sampleRate.option
            viewModel.audioOptionsState.selectedOutputSampleRate = mapped
            if mapped != .original { badges.append(mapped.rawValue) }
        }
        if let bitRate, viewModel.audioOptionsState.selectedOutputEncoder.supportsAudioBitRate {
            let mapped: AudioBitRateOption = switch bitRate {
            case .auto: .auto
            case .kbps320: .kbps320
            case .kbps256: .kbps256
            case .kbps192: .kbps192
            case .kbps128: .kbps128
            case .kbps96: .kbps96
            case .kbps64: .kbps64
            }
            viewModel.audioOptionsState.selectedOutputBitRate = mapped
            if mapped != .auto { badges.append(mapped.rawValue) }
        }

        let fileCount = ContentViewModel.MediaKind.audio.mediaStateSnapshot(in: viewModel).selectedFileCount
        if startImmediately && fileCount > 0 {
            let screenState = ContentViewModel.MediaKind.audio.converterRenderState(in: viewModel).screenState
            if screenState.canConvert {
                session.entry.startConversion(.audio)
                let message = String(localized: "Updated audio settings and started converting \(fileCount) file(s).")
                return .result(
                    dialog: IntentDialog(full: "\(message)", supporting: "Converting \(fileCount) audio file(s)…"),
                    snippetIntent: ConversionControlSnippetIntent(
                        headline: ContentViewModel.MediaKind.audio.converterTitle,
                        detail: message,
                        mediaKind: .audio,
                        badges: badges
                    )
                )
            }
        }

        let summary = badges.isEmpty
            ? String(localized: "Audio settings are ready.")
            : String(localized: "Updated audio settings: \(badges.joined(separator: " · ")).")
        return .result(
            dialog: IntentDialog(full: "\(summary)", supporting: "Audio settings updated"),
            snippetIntent: ConversionControlSnippetIntent(
                headline: ContentViewModel.MediaKind.audio.converterTitle,
                detail: summary,
                mediaKind: .audio,
                badges: badges
            )
        )
    }
}

// MARK: - 4. One-Shot Real-World Use-Case Preset for Active Queue

struct ApplyConversionPresetToQueueIntent: AppIntent {
    static let title: LocalizedStringResource = "Apply Conversion Preset"
    static let description = IntentDescription(
        "Applies a curated one-tap conversion preset (such as Discord Compact, YouTube 1080p, Apple HEVC, Animated GIF, Web WebP, Transparent PNG, Podcast Voice, or Lossless Audio) to the open MyConverter window and optionally starts converting.",
        categoryName: "In-App Control",
        searchKeywords: ["preset", "discord", "youtube", "apple", "hevc", "gif", "web", "webp", "podcast", "lossless", "optimize"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Preset",
        description: "The real-world conversion preset to apply."
    )
    var preset: ConversionUseCasePreset

    @Parameter(
        title: "Start Immediately",
        description: "Set to true to start converting queued files immediately after applying the preset.",
        default: false
    )
    var startImmediately: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Apply \(\.$preset) preset in MyConverter") {
            \.$startImmediately
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent {
        guard let session = ActiveConverterSessionRegistry.shared.activeSession else {
            let message = String(localized: "MyConverter is not currently open.")
            return .result(
                dialog: IntentDialog("\(message)"),
                snippetIntent: ConversionControlSnippetIntent(
                    headline: String(localized: "MyConverter"),
                    detail: message,
                    tone: .warning
                )
            )
        }

        let viewModel = session.viewModel
        let targetKind = preset.targetMediaKind
        let targetChoice = MediaKindChoice(kind: targetKind)

        if targetKind.isConversionBusy(in: viewModel) {
            let message = String(localized: "Cannot apply a preset while a conversion is running.")
            return .result(
                dialog: IntentDialog("\(message)"),
                snippetIntent: ConversionControlSnippetIntent(
                    headline: targetKind.converterTitle,
                    detail: message,
                    mediaKind: targetChoice,
                    tone: .warning
                )
            )
        }

        let desiredTab = ConverterTab(kind: targetKind)
        if session.entry.selectedTab != desiredTab {
            session.entry.selectTab(desiredTab)
        }

        let badges: [String]
        let presetLabel: String

        switch preset {
        case .discordCompact:
            viewModel.videoOptionsState.selectedOutputFormat = VideoOutputFormatChoice.mp4.videoFormatOption
            viewModel.videoOptionsState.selectedResolution = .r1280x720
            viewModel.videoOptionsState.selectedVideoQuality = .compact
            viewModel.videoOptionsState.selectedVideoEncoder = .auto
            viewModel.normalizeVideoOptionDependencies()
            badges = ["MP4", "720p", "Small File"]
            presetLabel = String(localized: "Discord & Messaging")

        case .youtubeHighQuality:
            viewModel.videoOptionsState.selectedOutputFormat = VideoOutputFormatChoice.mp4.videoFormatOption
            viewModel.videoOptionsState.selectedResolution = .r1920x1080
            viewModel.videoOptionsState.selectedVideoQuality = .high
            viewModel.videoOptionsState.selectedVideoEncoder = .h264GPU
            viewModel.normalizeVideoOptionDependencies()
            badges = ["MP4", "1080p", "High"]
            presetLabel = String(localized: "YouTube & Social")

        case .appleHEVC:
            viewModel.videoOptionsState.selectedOutputFormat = VideoOutputFormatChoice.mp4.videoFormatOption
            viewModel.videoOptionsState.selectedResolution = .original
            viewModel.videoOptionsState.selectedVideoQuality = .high
            viewModel.videoOptionsState.selectedVideoEncoder = .h265GPU
            viewModel.normalizeVideoOptionDependencies()
            badges = ["MP4", "H.265(GPU)", "High"]
            presetLabel = String(localized: "Apple Devices (HEVC)")

        case .smoothGIF:
            viewModel.videoOptionsState.selectedOutputFormat = VideoOutputFormatChoice.gif.videoFormatOption
            viewModel.videoOptionsState.selectedResolution = .r1280x720
            viewModel.videoOptionsState.selectedFrameRate = .fps15
            viewModel.videoOptionsState.selectedGIFPlaybackSpeed = .x1_5
            viewModel.normalizeVideoOptionDependencies()
            badges = ["GIF", "720p", "15 FPS", "1.5x"]
            presetLabel = String(localized: "Animated GIF")

        case .webImageWebP:
            viewModel.imageOptionsState.selectedOutputFormat = ImageOutputFormatChoice.webp.imageFormatOption
            viewModel.imageOptionsState.selectedQuality = .high
            badges = ["WebP", "High"]
            presetLabel = String(localized: "Web Optimized Image")

        case .transparentPNG:
            viewModel.imageOptionsState.selectedOutputFormat = ImageOutputFormatChoice.png.imageFormatOption
            viewModel.imageOptionsState.selectedPNGCompressionLevel = .smallest
            badges = ["PNG", "Smallest"]
            presetLabel = String(localized: "Lossless Transparent PNG")

        case .podcastVoice:
            viewModel.audioOptionsState.selectedOutputFormat = AudioOutputFormatChoice.mp3.audioFormatOption
            viewModel.audioOptionsState.selectedOutputMode = .mono
            viewModel.audioOptionsState.selectedOutputBitRate = .kbps128
            badges = ["MP3", "Mono", "128 Kbps"]
            presetLabel = String(localized: "Podcast & Voice")

        case .losslessAudio:
            viewModel.audioOptionsState.selectedOutputFormat = AudioOutputFormatChoice.flac.audioFormatOption
            viewModel.audioOptionsState.selectedOutputSampleRate = .original
            viewModel.audioOptionsState.selectedOutputMode = .auto
            badges = ["FLAC", "Lossless"]
            presetLabel = String(localized: "Lossless Audio")
        }

        let fileCount = targetKind.mediaStateSnapshot(in: viewModel).selectedFileCount
        if startImmediately && fileCount > 0 {
            let screenState = targetKind.converterRenderState(in: viewModel).screenState
            if screenState.canConvert {
                session.entry.startConversion(targetKind)
                let message = String(localized: "Applied \(presetLabel) preset and started converting \(fileCount) file(s).")
                return .result(
                    dialog: IntentDialog(full: "\(message)", supporting: "Converting with \(presetLabel)…"),
                    snippetIntent: ConversionControlSnippetIntent(
                        headline: presetLabel,
                        detail: message,
                        mediaKind: targetChoice,
                        badges: badges
                    )
                )
            }
        }

        let message = String(localized: "Applied the \(presetLabel) preset (\(badges.joined(separator: " · "))).")
        return .result(
            dialog: IntentDialog(full: "\(message)", supporting: "\(presetLabel) ready"),
            snippetIntent: ConversionControlSnippetIntent(
                headline: presetLabel,
                detail: message,
                mediaKind: targetChoice,
                badges: badges
            )
        )
    }
}

// MARK: - 5. Dedicated Video-to-GIF Creator (Chaining-Friendly Out-of-App Tool)

struct CreateGIFFromVideoIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Create GIF from Video"
    static let description = IntentDescription(
        "Creates an animated GIF from one or more video files with customizable resolution, frame rate, and playback speed, returning the generated GIF file(s) for sharing or saving.",
        categoryName: "Video",
        searchKeywords: ["gif", "animated", "meme", "loop", "video", "clip", "움짤"],
        resultValueName: "Animated GIF Files"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Video Files",
        description: "One or more video files to turn into animated GIFs.",
        supportedContentTypes: [.movie, .video, .audiovisualContent, .data, .item]
    )
    var inputFiles: [IntentFile]

    @Parameter(
        title: "Resolution",
        description: "Output GIF resolution (720p recommended for crisp, shareable GIFs).",
        default: .hd720p
    )
    var resolution: MediaResolutionChoice

    @Parameter(
        title: "Frame Rate",
        description: "GIF frame rate in FPS (15 FPS balances smoothness and file size).",
        default: .fps15
    )
    var frameRate: VideoFrameRateChoice

    @Parameter(
        title: "Playback Speed",
        description: "Playback speed multiplier for the generated GIF (0.5x to 3.0x).",
        default: .x1_5
    )
    var playbackSpeed: GIFSpeedChoice

    static var parameterSummary: some ParameterSummary {
        Summary("Create GIF from \(\.$inputFiles)") {
            \.$resolution
            \.$frameRate
            \.$playbackSpeed
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog {
        guard !inputFiles.isEmpty else {
            return .result(
                value: [],
                dialog: IntentDialog("No video files were provided to create a GIF.")
            )
        }

        let formatOption = VideoOutputFormatChoice.gif.videoFormatOption
        let settings = VideoOutputSettings(
            containerFormat: formatOption,
            videoCodecCandidates: [],
            prefersStreamCopy: false,
            useHEVCTag: false,
            resolution: resolution.dimensions,
            frameRate: frameRate.fps ?? 15,
            gifPlaybackSpeed: playbackSpeed.multiplier,
            videoQuality: .balanced,
            videoBitRateKbps: nil,
            audioCodecCandidates: [],
            audioChannels: nil,
            sampleRate: nil,
            audioBitRateKbps: nil
        )

        #if os(macOS)
        let isMacOS = true
        #else
        let isMacOS = false
        #endif
        let maxConcurrency = HardwareCapabilitySupport.recommendedVideoBatchConcurrency(
            isMacOS: isMacOS,
            workload: .gifPalette
        )
        let ffmpegContext = VideoConversionEngine.makeFFmpegExecutionContext()

        let convertedFiles = try await performBatchConversion(
            files: inputFiles,
            progressTitle: String(localized: "Creating GIF"),
            prefersGPU: true,
            maxConcurrency: maxConcurrency,
            fallbackInputExtension: "mov",
            outputFileExtension: "gif",
            outputContentType: .gif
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

        let message = String(localized: "Created \(convertedFiles.count) animated GIF(s).")
        return .result(value: convertedFiles, dialog: IntentDialog("\(message)"))
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension CreateGIFFromVideoIntent: CancellableIntent {}

@available(iOS 27.0, macOS 27.0, *)
extension CreateGIFFromVideoIntent: LongRunningIntent {}

// MARK: - 6. Dedicated Batch Image Resizer & Optimizer (Chaining-Friendly Out-of-App Tool)

struct ResizeAndOptimizeImagesIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Resize & Optimize Images"
    static let description = IntentDescription(
        "Resizes and optimizes one or more images to a target resolution and quality (optionally converting to WebP, JPEG, HEIC, PNG, or AVIF), returning the optimized image files.",
        categoryName: "Image",
        searchKeywords: ["resize", "shrink", "optimize", "compress", "image", "photo", "webp", "jpeg", "heic", "png"],
        resultValueName: "Optimized Image Files"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Image Files",
        description: "One or more images or photos to resize and optimize.",
        supportedContentTypes: [.image, .data, .item]
    )
    var inputFiles: [IntentFile]

    @Parameter(
        title: "Resolution",
        description: "Maximum target resolution (e.g. 1080p or 720p).",
        default: .fhd1080p
    )
    var resolution: MediaResolutionChoice

    @Parameter(
        title: "Format",
        description: "Target image format (WebP, JPEG, HEIC, PNG, AVIF, or GIF).",
        default: .webp
    )
    var outputFormat: ImageOutputFormatChoice

    @Parameter(
        title: "Quality",
        description: "Compression quality preset for lossy image formats.",
        default: .high
    )
    var quality: ImageQualityChoice

    static var parameterSummary: some ParameterSummary {
        Summary("Resize \(\.$inputFiles) to \(\.$resolution) as \(\.$outputFormat)") {
            \.$quality
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog {
        guard !inputFiles.isEmpty else {
            return .result(
                value: [],
                dialog: IntentDialog("No images were provided to resize.")
            )
        }

        let formatOption = outputFormat.imageFormatOption
        let dimensions = resolution.dimensions
        let compressionQuality = formatOption.supportsCompressionQuality ? quality.compressionQuality : nil
        let keepAnimation = formatOption.supportsAnimation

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
            progressTitle: String(localized: "Optimizing Images"),
            prefersGPU: true,
            maxConcurrency: maxConcurrency,
            fallbackInputExtension: "png",
            outputFileExtension: formatOption.fileExtension,
            outputContentType: outputFormat.contentType
        ) { inputURL, outputURL, onProgress in
            let capabilities = await ImageConversionEngine.sourceCapabilities(for: inputURL)
            let settings = ImageOutputSettings(
                containerFormat: formatOption,
                resolution: dimensions,
                compressionQuality: compressionQuality,
                pngCompressionLevel: formatOption.supportsPNGCompressionLevel ? 9 : nil,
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

        let message = String(localized: "Resized and optimized \(convertedFiles.count) image(s) to \(outputFormat.rawValue.uppercased()).")
        return .result(value: convertedFiles, dialog: IntentDialog("\(message)"))
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension ResizeAndOptimizeImagesIntent: CancellableIntent {}

@available(iOS 27.0, macOS 27.0, *)
extension ResizeAndOptimizeImagesIntent: LongRunningIntent {}

// MARK: - 7. Holistic Multi-Tab Queue & Session Status Summary (Single-Call Overview for Siri AI)

struct GetConversionQueueSummaryIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Queue Summary"
    static let description = IntentDescription(
        "Returns a complete overview of all tabs (Video, Image, and Audio) in the open MyConverter window, including queued file counts, active conversion progress, target formats, completed outputs, and any warnings or errors.",
        categoryName: "In-App Control",
        searchKeywords: ["summary", "overview", "status", "queue", "loaded", "progress", "all", "tabs", "myconverter"],
        resultValueName: "Queue Overview"
    )
    static let openAppWhenRun: Bool = false

    static var parameterSummary: some ParameterSummary {
        Summary("Get MyConverter queue summary")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog & ShowsSnippetIntent {
        guard let session = ActiveConverterSessionRegistry.shared.activeSession else {
            let message = String(localized: "MyConverter is not currently open.")
            return .result(
                value: message,
                dialog: IntentDialog("\(message)"),
                snippetIntent: ConversionControlSnippetIntent(
                    headline: String(localized: "MyConverter"),
                    detail: message
                )
            )
        }

        let viewModel = session.viewModel
        let activeTab = session.entry.selectedTab
        let resolvedKind = ActiveConverterSessionRegistry.shared.resolveTargetKind(
            in: viewModel,
            activeTab: activeTab
        )
        let resolvedChoice = MediaKindChoice(kind: resolvedKind)

        var lines: [String] = []
        var badges: [String] = []
        var totalQueued = 0
        var totalConverted = 0
        var activeTone: SnippetStatusTone = .accent

        for kind in ContentViewModel.MediaKind.allCases {
            let snapshot = kind.mediaStateSnapshot(in: viewModel)
            let formatName: String
            switch kind {
            case .video: formatName = viewModel.videoOptionsState.selectedOutputFormat.displayName
            case .image: formatName = viewModel.imageOptionsState.selectedOutputFormat.displayName
            case .audio: formatName = viewModel.audioOptionsState.selectedOutputFormat.displayName
            }

            totalQueued += snapshot.selectedFileCount
            totalConverted += snapshot.convertedURLs.count

            var statusBits: [String] = []
            if snapshot.isConverting {
                let percent = Int((min(max(snapshot.displayedProgress, 0), 1) * 100).rounded())
                statusBits.append("converting \(percent)%")
            } else if snapshot.selectedFileCount > 0 {
                statusBits.append("\(snapshot.selectedFileCount) queued -> \(formatName)")
            }
            if !snapshot.convertedURLs.isEmpty {
                statusBits.append("\(snapshot.convertedURLs.count) converted")
            }
            if let err = kind.conversionErrorMessage(in: viewModel) ?? kind.compatibilityErrorMessage(in: viewModel), !err.isEmpty {
                statusBits.append("error")
                activeTone = .error
            } else if let warn = kind.compatibilityWarningMessage(in: viewModel), !warn.isEmpty {
                statusBits.append("warning")
                if activeTone == .accent { activeTone = .warning }
            }

            if !statusBits.isEmpty {
                lines.append("\(kind.converterTitle): \(statusBits.joined(separator: ", "))")
                badges.append("\(kind.rawValue.capitalized) \(snapshot.selectedFileCount)")
            }
        }

        let summary: String
        if lines.isEmpty {
            summary = String(localized: "MyConverter is open on \(resolvedKind.converterTitle) with no files queued.")
        } else {
            summary = lines.joined(separator: " · ")
        }

        let shortSupporting = totalQueued > 0
            ? String(localized: "\(totalQueued) queued, \(totalConverted) converted")
            : String(localized: "Queue empty")

        return .result(
            value: summary,
            dialog: IntentDialog(full: "\(summary)", supporting: "\(shortSupporting)"),
            snippetIntent: ConversionControlSnippetIntent(
                headline: String(localized: "MyConverter Overview"),
                detail: summary,
                mediaKind: resolvedChoice,
                badges: badges,
                tone: activeTone
            )
        )
    }
}
