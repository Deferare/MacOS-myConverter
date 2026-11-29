import AppIntents
import AVFoundation
import Foundation
import UniformTypeIdentifiers

// MARK: - Format Choices

nonisolated enum VideoOutputFormatChoice: String, AppEnum, Sendable {
    case mp4
    case mov
    case mkv
    case webm
    case gif

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Video Format"

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .mp4: "MP4",
        .mov: "MOV",
        .mkv: "MKV",
        .webm: "WebM",
        .gif: "GIF"
    ]

    var videoFormatOption: VideoFormatOption {
        let identifier: String = switch self {
        case .mp4: AVFileType.mp4.rawValue.lowercased()
        case .mov: AVFileType.mov.rawValue.lowercased()
        case .mkv: "ffmpeg.mkv"
        case .webm: "ffmpeg.webm"
        case .gif: "ffmpeg.gif"
        }
        return VideoFormatCatalog.byIdentifier[identifier]?.asOption
            ?? VideoFormatCatalog.byIdentifier[AVFileType.mp4.rawValue.lowercased()]!.asOption
    }

    var contentType: UTType {
        switch self {
        case .mp4: .mpeg4Movie
        case .mov: .quickTimeMovie
        case .gif: .gif
        case .mkv, .webm:
            FormatOptionUtilities.cachedUTType(forFilenameExtension: rawValue) ?? .movie
        }
    }
}

nonisolated enum ImageOutputFormatChoice: String, AppEnum, Sendable {
    case png
    case jpeg
    case webp
    case heic
    case avif
    case gif

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Image Format"

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .png: "PNG",
        .jpeg: "JPEG",
        .webp: "WebP",
        .heic: "HEIC",
        .avif: "AVIF",
        .gif: "GIF"
    ]

    var imageFormatOption: ImageFormatOption {
        let identifier: String = switch self {
        case .png: "public.png"
        case .jpeg: "public.jpeg"
        case .webp: "org.webmproject.webp"
        case .heic: "public.heic"
        case .avif: "public.avif"
        case .gif: "com.compuserve.gif"
        }
        let profile = ImageFormatCatalog.byIdentifier[identifier]
            ?? ImageFormatCatalog.byIdentifier["public.png"]!
        return ImageFormatOption(
            id: profile.id,
            displayName: profile.displayName,
            fileExtension: profile.fileExtension,
            imageIOUTTypeIdentifier: profile.imageIOUTTypeIdentifier,
            supportsCompressionQuality: profile.supportsCompressionQuality,
            supportsAnimation: profile.supportsAnimation,
            supportsPNGCompressionLevel: profile.supportsPNGCompressionLevel,
            ffmpegEncoderCandidates: profile.ffmpegEncoderCandidates,
            ffmpegRequiredMuxers: profile.ffmpegRequiredMuxers,
            preferredFFmpegMuxer: profile.preferredFFmpegMuxer,
            allowsFFmpegAutomaticCodec: profile.allowsFFmpegAutomaticCodec
        )
    }

    var contentType: UTType {
        switch self {
        case .png: .png
        case .jpeg: .jpeg
        case .webp: .webP
        case .heic: .heic
        case .gif: .gif
        case .avif:
            FormatOptionUtilities.cachedUTType(forFilenameExtension: "avif") ?? .image
        }
    }
}

nonisolated enum AudioOutputFormatChoice: String, AppEnum, Sendable {
    case m4a
    case mp3
    case wav
    case flac
    case opus

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Audio Format"

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .m4a: "M4A",
        .mp3: "MP3",
        .wav: "WAV",
        .flac: "FLAC",
        .opus: "Opus"
    ]

    var audioFormatOption: AudioFormatOption {
        let identifier = "ffmpeg.\(rawValue)"
        return AudioFormatCatalog.byIdentifier[identifier]?.asOption
            ?? AudioFormatCatalog.byIdentifier["ffmpeg.m4a"]!.asOption
    }

    var contentType: UTType {
        switch self {
        case .m4a: .mpeg4Audio
        case .mp3: .mp3
        case .wav: .wav
        case .flac, .opus:
            FormatOptionUtilities.cachedUTType(forFilenameExtension: rawValue) ?? .audio
        }
    }
}

// MARK: - Intent File Support

private nonisolated enum MediaIntentFileSupport {
    static func materializeInputURL(
        from intentFile: IntentFile,
        fallbackExtension: String
    ) throws -> (url: URL, ownsTemporaryFile: Bool) {
        if let fileURL = intentFile.fileURL {
            return (fileURL, false)
        }

        let baseName = OutputPathUtilities.normalizedGeneratedBaseName(
            (intentFile.filename as NSString).deletingPathExtension,
            fallback: "input"
        )
        let ext = {
            let candidate = (intentFile.filename as NSString).pathExtension
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !candidate.isEmpty {
                return candidate
            }
            return intentFile.type?.preferredFilenameExtension ?? fallbackExtension
        }()
        let filename = OutputPathUtilities.generatedFilenameComponent(
            baseName: baseName,
            fileExtension: ext,
            suffix: "_intent_\(UUID().uuidString)"
        )
        let tempURL = OutputPathUtilities.workingDirectoryURL()
            .appending(path: filename, directoryHint: .notDirectory)
        try intentFile.data.write(to: tempURL, options: .atomic)
        return (tempURL, true)
    }

    static func makeResultIntentFile(
        outputURL: URL,
        sourceFilename: String,
        fileExtension: String,
        contentType: UTType
    ) -> IntentFile {
        let stem = OutputPathUtilities.normalizedGeneratedBaseName(
            (sourceFilename as NSString).deletingPathExtension,
            fallback: "converted"
        )
        let filename = OutputPathUtilities.generatedFilenameComponent(
            baseName: stem,
            fileExtension: fileExtension
        )
        return IntentFile(
            fileURL: outputURL,
            filename: filename,
            type: contentType
        )
    }
}

// MARK: - App Intents

struct ConvertVideoIntent: AppIntent {
    static let title: LocalizedStringResource = "Convert Video"
    static let description = IntentDescription("Converts a video file to another format using MyConverter.")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Video File", supportedContentTypes: [.movie, .video, .audiovisualContent])
    var inputFile: IntentFile

    @Parameter(title: "Format", default: .mp4)
    var outputFormat: VideoOutputFormatChoice

    static var parameterSummary: some ParameterSummary {
        Summary("Convert \(\.$inputFile) to \(\.$outputFormat)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        let materialized = try MediaIntentFileSupport.materializeInputURL(
            from: inputFile,
            fallbackExtension: "mov"
        )
        defer {
            if materialized.ownsTemporaryFile {
                try? OutputPathUtilities.removeFileIfExists(at: materialized.url)
            }
        }

        let formatOption = outputFormat.videoFormatOption
        let outputURL = OutputPathUtilities.temporaryOutputURL(
            for: materialized.url,
            fileExtension: formatOption.fileExtension
        )
        let settings = VideoOutputSettings(
            containerFormat: formatOption,
            videoCodecCandidates: [],
            prefersStreamCopy: true,
            useHEVCTag: formatOption.supportsHEVCTag,
            resolution: nil,
            frameRate: nil,
            gifPlaybackSpeed: formatOption.usesGIFPalettePipeline ? 1.5 : nil,
            videoQuality: .best,
            videoBitRateKbps: nil,
            audioCodecCandidates: [],
            audioChannels: nil,
            sampleRate: nil,
            audioBitRateKbps: nil
        )

        let convertedURL = try await SecurityScopedResourceAccess.withAccess(to: materialized.url) {
            try await VideoConversionEngine.convert(
                inputURL: materialized.url,
                outputURL: outputURL,
                outputSettings: settings,
                inputDurationSeconds: nil,
                onProgress: { _ in }
            )
        }

        let resultFile = MediaIntentFileSupport.makeResultIntentFile(
            outputURL: convertedURL,
            sourceFilename: inputFile.filename,
            fileExtension: formatOption.fileExtension,
            contentType: outputFormat.contentType
        )
        return .result(value: resultFile)
    }
}

struct ConvertImageIntent: AppIntent {
    static let title: LocalizedStringResource = "Convert Image"
    static let description = IntentDescription("Converts an image file to another format using MyConverter.")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Image File", supportedContentTypes: [.image])
    var inputFile: IntentFile

    @Parameter(title: "Format", default: .png)
    var outputFormat: ImageOutputFormatChoice

    static var parameterSummary: some ParameterSummary {
        Summary("Convert \(\.$inputFile) to \(\.$outputFormat)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        let materialized = try MediaIntentFileSupport.materializeInputURL(
            from: inputFile,
            fallbackExtension: "png"
        )
        defer {
            if materialized.ownsTemporaryFile {
                try? OutputPathUtilities.removeFileIfExists(at: materialized.url)
            }
        }

        let formatOption = outputFormat.imageFormatOption
        let outputURL = OutputPathUtilities.temporaryOutputURL(
            for: materialized.url,
            fileExtension: formatOption.fileExtension
        )
        let settings = ImageOutputSettings(
            containerFormat: formatOption,
            resolution: nil,
            compressionQuality: formatOption.supportsCompressionQuality ? 0.92 : nil,
            pngCompressionLevel: nil,
            preserveAnimation: formatOption.supportsAnimation,
            sourceIsAnimated: false,
            sourceHasAlpha: false
        )

        let convertedURL = try await SecurityScopedResourceAccess.withAccess(to: materialized.url) {
            try await ImageConversionEngine.convert(
                inputURL: materialized.url,
                outputURL: outputURL,
                outputSettings: settings,
                onProgress: { _ in }
            )
        }

        let resultFile = MediaIntentFileSupport.makeResultIntentFile(
            outputURL: convertedURL,
            sourceFilename: inputFile.filename,
            fileExtension: formatOption.fileExtension,
            contentType: outputFormat.contentType
        )
        return .result(value: resultFile)
    }
}

struct ExtractAudioIntent: AppIntent {
    static let title: LocalizedStringResource = "Extract Audio"
    static let description = IntentDescription("Converts or extracts audio from a media file using MyConverter.")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Media File", supportedContentTypes: [.audio, .movie, .video, .audiovisualContent])
    var inputFile: IntentFile

    @Parameter(title: "Format", default: .m4a)
    var outputFormat: AudioOutputFormatChoice

    static var parameterSummary: some ParameterSummary {
        Summary("Extract audio from \(\.$inputFile) as \(\.$outputFormat)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        let materialized = try MediaIntentFileSupport.materializeInputURL(
            from: inputFile,
            fallbackExtension: "m4a"
        )
        defer {
            if materialized.ownsTemporaryFile {
                try? OutputPathUtilities.removeFileIfExists(at: materialized.url)
            }
        }

        let formatOption = outputFormat.audioFormatOption
        let outputURL = OutputPathUtilities.temporaryOutputURL(
            for: materialized.url,
            fileExtension: formatOption.fileExtension
        )
        let settings = AudioOutputSettings(
            containerFormat: formatOption,
            audioCodecCandidates: [],
            prefersStreamCopy: true,
            audioChannels: nil,
            sampleRate: nil,
            audioBitRateKbps: nil
        )

        let convertedURL = try await SecurityScopedResourceAccess.withAccess(to: materialized.url) {
            try await VideoConversionEngine.convertAudio(
                inputURL: materialized.url,
                outputURL: outputURL,
                outputSettings: settings,
                inputDurationSeconds: nil,
                onProgress: { _ in }
            )
        }

        let resultFile = MediaIntentFileSupport.makeResultIntentFile(
            outputURL: convertedURL,
            sourceFilename: inputFile.filename,
            fileExtension: formatOption.fileExtension,
            contentType: outputFormat.contentType
        )
        return .result(value: resultFile)
    }
}

// MARK: - App Shortcuts Provider

nonisolated struct MyConverterShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ConvertVideoIntent(),
            phrases: [
                "Convert a video with \(.applicationName)",
                "Convert video in \(.applicationName)"
            ],
            shortTitle: "Convert Video",
            systemImageName: "film"
        )
        AppShortcut(
            intent: ConvertImageIntent(),
            phrases: [
                "Convert an image with \(.applicationName)",
                "Convert image in \(.applicationName)"
            ],
            shortTitle: "Convert Image",
            systemImageName: "photo"
        )
        AppShortcut(
            intent: ExtractAudioIntent(),
            phrases: [
                "Extract audio with \(.applicationName)",
                "Convert audio in \(.applicationName)"
            ],
            shortTitle: "Extract Audio",
            systemImageName: "waveform"
        )
    }
}
