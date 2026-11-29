import AppIntents
import AVFoundation
#if os(iOS)
import BackgroundTasks
#endif
import Foundation
import Synchronization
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

// MARK: - Advanced Option Choices

nonisolated enum MediaResolutionChoice: String, AppEnum, Sendable {
    case original
    case uhd4K
    case qhd1440p
    case fhd1080p
    case hd720p
    case sd480p

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Resolution"

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .original: "Original",
        .uhd4K: "4K (3840x2160)",
        .qhd1440p: "1440p (2560x1440)",
        .fhd1080p: "1080p (1920x1080)",
        .hd720p: "720p (1280x720)",
        .sd480p: "480p (640x480)"
    ]

    var dimensions: (width: Int, height: Int)? {
        switch self {
        case .original: nil
        case .uhd4K: (3840, 2160)
        case .qhd1440p: (2560, 1440)
        case .fhd1080p: (1920, 1080)
        case .hd720p: (1280, 720)
        case .sd480p: (640, 480)
        }
    }
}

nonisolated enum VideoQualityChoice: String, AppEnum, Sendable {
    case best
    case high
    case balanced
    case compact

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Video Quality"

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .best: "Best",
        .high: "High",
        .balanced: "Balanced",
        .compact: "Small File"
    ]

    var preset: VideoQualityPreset {
        switch self {
        case .best: .best
        case .high: .high
        case .balanced: .balanced
        case .compact: .compact
        }
    }
}

nonisolated enum VideoFrameRateChoice: String, AppEnum, Sendable {
    case original
    case fps60
    case fps30
    case fps24
    case fps15
    case fps10

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Frame Rate"

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .original: "Original",
        .fps60: "60 FPS",
        .fps30: "30 FPS",
        .fps24: "24 FPS",
        .fps15: "15 FPS",
        .fps10: "10 FPS"
    ]

    var fps: Int? {
        switch self {
        case .original: nil
        case .fps60: 60
        case .fps30: 30
        case .fps24: 24
        case .fps15: 15
        case .fps10: 10
        }
    }
}

nonisolated enum GIFSpeedChoice: String, AppEnum, Sendable {
    case x0_5
    case x1_0
    case x1_25
    case x1_5
    case x2_0
    case x3_0

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "GIF Speed"

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .x0_5: "0.5x",
        .x1_0: "1.0x",
        .x1_25: "1.25x",
        .x1_5: "1.5x",
        .x2_0: "2.0x",
        .x3_0: "3.0x"
    ]

    var multiplier: Double {
        switch self {
        case .x0_5: 0.5
        case .x1_0: 1.0
        case .x1_25: 1.25
        case .x1_5: 1.5
        case .x2_0: 2.0
        case .x3_0: 3.0
        }
    }
}

nonisolated enum ImageQualityChoice: String, AppEnum, Sendable {
    case best
    case high
    case medium
    case low

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Image Quality"

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .best: "Best (100%)",
        .high: "High (90%)",
        .medium: "Medium (75%)",
        .low: "Low (60%)"
    ]

    var compressionQuality: Double {
        switch self {
        case .best: 1.0
        case .high: 0.90
        case .medium: 0.75
        case .low: 0.60
        }
    }
}

nonisolated enum AudioBitRateChoice: String, AppEnum, Sendable {
    case auto
    case kbps320
    case kbps256
    case kbps192
    case kbps128
    case kbps96
    case kbps64

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Audio Bit Rate"

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .auto: "Auto",
        .kbps320: "320 Kbps",
        .kbps256: "256 Kbps",
        .kbps192: "192 Kbps",
        .kbps128: "128 Kbps",
        .kbps96: "96 Kbps",
        .kbps64: "64 Kbps"
    ]

    var kbps: Int? {
        switch self {
        case .auto: nil
        case .kbps320: 320
        case .kbps256: 256
        case .kbps192: 192
        case .kbps128: 128
        case .kbps96: 96
        case .kbps64: 64
        }
    }
}

nonisolated enum AudioChannelChoice: String, AppEnum, Sendable {
    case auto
    case stereo
    case mono

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Audio Channels"

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .auto: "Auto",
        .stereo: "Stereo",
        .mono: "Mono"
    ]

    var channelCount: Int? {
        switch self {
        case .auto: nil
        case .stereo: 2
        case .mono: 1
        }
    }
}

// MARK: - Intent File & Runtime Support

private nonisolated final class IntentCancellationBridge: Sendable {
    private let cancelAction = Mutex<(@Sendable () -> Void)?>(nil)

    func setCancelAction(_ action: @escaping @Sendable () -> Void) {
        cancelAction.withLock { $0 = action }
    }

    func cancel() {
        let action = cancelAction.withLock { current -> (@Sendable () -> Void)? in
            let existing = current
            current = nil
            return existing
        }
        action?()
    }
}

private nonisolated final class IntentProgressTracker: Sendable {
    private let progress: Progress
    private let totalFiles: Int
    private let lastReportedUnits = Mutex<Int64>(-1)

    init(progress: Progress, totalFiles: Int, title: String) {
        self.progress = progress
        self.totalFiles = max(1, totalFiles)
        progress.totalUnitCount = Int64(self.totalFiles) * 1000
        progress.completedUnitCount = 0
        progress.localizedDescription = title
        progress.localizedAdditionalDescription = ""
    }

    func update(fileIndex: Int, filename: String, fileProgress: Double) {
        let clamped = min(max(fileProgress, 0.0), 1.0)
        let units = Int64(fileIndex) * 1000 + Int64((clamped * 1000.0).rounded())
        let shouldUpdate = lastReportedUnits.withLock { last -> Bool in
            guard units != last else { return false }
            last = units
            return true
        }
        guard shouldUpdate else { return }

        let percent = Int((clamped * 100.0).rounded())
        progress.completedUnitCount = units
        if totalFiles > 1 {
            progress.localizedAdditionalDescription = "\(fileIndex + 1)/\(totalFiles) · \(filename) (\(percent)%)"
        } else {
            progress.localizedAdditionalDescription = "\(filename) (\(percent)%)"
        }
    }

    func finish() {
        progress.completedUnitCount = progress.totalUnitCount
    }
}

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

    @available(iOS 27.0, macOS 27.0, *)
    static func longRunningOptions(prefersGPU: Bool) -> LongRunningTaskOptions {
        guard prefersGPU else { return [] }
        #if os(iOS)
        return BGTaskScheduler.supportedResources.contains(.gpu) ? [.requiresGPU] : []
        #else
        return [.requiresGPU]
        #endif
    }

    static func runCancellableOperation<T: Sendable>(
        bridge: IntentCancellationBridge,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        let task = Task {
            try await operation()
        }
        bridge.setCancelAction {
            task.cancel()
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            bridge.cancel()
        }
    }
}

// MARK: - App Intents

struct ConvertVideoIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Convert Video"
    static let description = IntentDescription("Converts one or more video files to another format using MyConverter.")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Video Files", supportedContentTypes: [.movie, .video, .audiovisualContent])
    var inputFiles: [IntentFile]

    @Parameter(title: "Format", default: .mp4)
    var outputFormat: VideoOutputFormatChoice

    @Parameter(title: "Resolution", default: .original)
    var resolution: MediaResolutionChoice

    @Parameter(title: "Quality", default: .best)
    var quality: VideoQualityChoice

    @Parameter(title: "Frame Rate", default: .original)
    var frameRate: VideoFrameRateChoice

    @Parameter(title: "GIF Speed", default: .x1_5)
    var gifPlaybackSpeed: GIFSpeedChoice

    static var parameterSummary: some ParameterSummary {
        Switch(\.$outputFormat) {
            Case(.gif) {
                Summary("Convert \(\.$inputFiles) to \(\.$outputFormat)") {
                    \.$resolution
                    \.$frameRate
                    \.$gifPlaybackSpeed
                }
            }
            DefaultCase {
                Summary("Convert \(\.$inputFiles) to \(\.$outputFormat)") {
                    \.$resolution
                    \.$quality
                    \.$frameRate
                }
            }
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> {
        guard !inputFiles.isEmpty else {
            return .result(value: [])
        }

        let files = inputFiles
        let formatChoice = outputFormat
        let formatOption = formatChoice.videoFormatOption
        let dimensions = resolution.dimensions
        let fps = frameRate.fps
        let qualityPreset = quality.preset
        let gifSpeed = formatOption.usesGIFPalettePipeline ? gifPlaybackSpeed.multiplier : nil
        let prefersStreamCopy = !formatOption.usesGIFPalettePipeline
            && dimensions == nil
            && fps == nil
            && quality == .best

        let tracker = IntentProgressTracker(
            progress: progress,
            totalFiles: files.count,
            title: String(localized: "Converting Video")
        )
        let bridge = IntentCancellationBridge()

        let operation: @Sendable () async throws -> [IntentFile] = {
            var results: [IntentFile] = []
            results.reserveCapacity(files.count)

            let settings = VideoOutputSettings(
                containerFormat: formatOption,
                videoCodecCandidates: [],
                prefersStreamCopy: prefersStreamCopy,
                useHEVCTag: formatOption.supportsHEVCTag,
                resolution: dimensions,
                frameRate: fps,
                gifPlaybackSpeed: gifSpeed,
                videoQuality: qualityPreset,
                videoBitRateKbps: nil,
                audioCodecCandidates: [],
                audioChannels: nil,
                sampleRate: nil,
                audioBitRateKbps: nil
            )

            for (index, inputFile) in files.enumerated() {
                try Task.checkCancellation()
                tracker.update(fileIndex: index, filename: inputFile.filename, fileProgress: 0.0)

                let materialized = try MediaIntentFileSupport.materializeInputURL(
                    from: inputFile,
                    fallbackExtension: "mov"
                )
                defer {
                    if materialized.ownsTemporaryFile {
                        try? OutputPathUtilities.removeFileIfExists(at: materialized.url)
                    }
                }

                let outputURL = OutputPathUtilities.temporaryOutputURL(
                    for: materialized.url,
                    fileExtension: formatOption.fileExtension
                )

                let convertedURL = try await SecurityScopedResourceAccess.withAccess(to: materialized.url) {
                    try await VideoConversionEngine.convert(
                        inputURL: materialized.url,
                        outputURL: outputURL,
                        outputSettings: settings,
                        inputDurationSeconds: nil,
                        onProgress: { fileProgress in
                            tracker.update(
                                fileIndex: index,
                                filename: inputFile.filename,
                                fileProgress: fileProgress
                            )
                        }
                    )
                }

                tracker.update(fileIndex: index, filename: inputFile.filename, fileProgress: 1.0)
                results.append(
                    MediaIntentFileSupport.makeResultIntentFile(
                        outputURL: convertedURL,
                        sourceFilename: inputFile.filename,
                        fileExtension: formatOption.fileExtension,
                        contentType: formatChoice.contentType
                    )
                )
            }

            tracker.finish()
            return results
        }

        let convertedFiles: [IntentFile]
        if #available(iOS 27.0, macOS 27.0, *) {
            let options = MediaIntentFileSupport.longRunningOptions(prefersGPU: true)
            convertedFiles = try await performBackgroundTask(options: options) {
                try await MediaIntentFileSupport.runCancellableOperation(bridge: bridge, operation: operation)
            } onCancel: { _ in
                bridge.cancel()
            }
        } else if #available(iOS 26.4, macOS 26.4, *) {
            convertedFiles = try await withIntentCancellationHandler {
                try await MediaIntentFileSupport.runCancellableOperation(bridge: bridge, operation: operation)
            } onCancel: { _ in
                bridge.cancel()
            }
        } else {
            convertedFiles = try await MediaIntentFileSupport.runCancellableOperation(
                bridge: bridge,
                operation: operation
            )
        }

        return .result(value: convertedFiles)
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension ConvertVideoIntent: CancellableIntent {}

@available(iOS 27.0, macOS 27.0, *)
extension ConvertVideoIntent: LongRunningIntent {}

struct ConvertImageIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Convert Image"
    static let description = IntentDescription("Converts one or more image files to another format using MyConverter.")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Image Files", supportedContentTypes: [.image])
    var inputFiles: [IntentFile]

    @Parameter(title: "Format", default: .png)
    var outputFormat: ImageOutputFormatChoice

    @Parameter(title: "Resolution", default: .original)
    var resolution: MediaResolutionChoice

    @Parameter(title: "Quality", default: .high)
    var quality: ImageQualityChoice

    @Parameter(title: "Preserve Animation", default: true)
    var preserveAnimation: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Convert \(\.$inputFiles) to \(\.$outputFormat)") {
            \.$resolution
            \.$quality
            \.$preserveAnimation
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> {
        guard !inputFiles.isEmpty else {
            return .result(value: [])
        }

        let files = inputFiles
        let formatChoice = outputFormat
        let formatOption = formatChoice.imageFormatOption
        let dimensions = resolution.dimensions
        let compressionQuality = formatOption.supportsCompressionQuality ? quality.compressionQuality : nil
        let keepAnimation = formatOption.supportsAnimation && preserveAnimation

        let tracker = IntentProgressTracker(
            progress: progress,
            totalFiles: files.count,
            title: String(localized: "Converting Image")
        )
        let bridge = IntentCancellationBridge()

        let operation: @Sendable () async throws -> [IntentFile] = {
            var results: [IntentFile] = []
            results.reserveCapacity(files.count)

            for (index, inputFile) in files.enumerated() {
                try Task.checkCancellation()
                tracker.update(fileIndex: index, filename: inputFile.filename, fileProgress: 0.0)

                let materialized = try MediaIntentFileSupport.materializeInputURL(
                    from: inputFile,
                    fallbackExtension: "png"
                )
                defer {
                    if materialized.ownsTemporaryFile {
                        try? OutputPathUtilities.removeFileIfExists(at: materialized.url)
                    }
                }

                let outputURL = OutputPathUtilities.temporaryOutputURL(
                    for: materialized.url,
                    fileExtension: formatOption.fileExtension
                )

                let convertedURL = try await SecurityScopedResourceAccess.withAccess(to: materialized.url) {
                    let capabilities = await ImageConversionEngine.sourceCapabilities(for: materialized.url)
                    let settings = ImageOutputSettings(
                        containerFormat: formatOption,
                        resolution: dimensions,
                        compressionQuality: compressionQuality,
                        pngCompressionLevel: nil,
                        preserveAnimation: keepAnimation,
                        sourceIsAnimated: capabilities.frameCount > 1,
                        sourceHasAlpha: capabilities.hasAlpha
                    )

                    return try await ImageConversionEngine.convert(
                        inputURL: materialized.url,
                        outputURL: outputURL,
                        outputSettings: settings,
                        onProgress: { fileProgress in
                            tracker.update(
                                fileIndex: index,
                                filename: inputFile.filename,
                                fileProgress: fileProgress
                            )
                        }
                    )
                }

                tracker.update(fileIndex: index, filename: inputFile.filename, fileProgress: 1.0)
                results.append(
                    MediaIntentFileSupport.makeResultIntentFile(
                        outputURL: convertedURL,
                        sourceFilename: inputFile.filename,
                        fileExtension: formatOption.fileExtension,
                        contentType: formatChoice.contentType
                    )
                )
            }

            tracker.finish()
            return results
        }

        let convertedFiles: [IntentFile]
        if #available(iOS 27.0, macOS 27.0, *) {
            let options = MediaIntentFileSupport.longRunningOptions(prefersGPU: true)
            convertedFiles = try await performBackgroundTask(options: options) {
                try await MediaIntentFileSupport.runCancellableOperation(bridge: bridge, operation: operation)
            } onCancel: { _ in
                bridge.cancel()
            }
        } else if #available(iOS 26.4, macOS 26.4, *) {
            convertedFiles = try await withIntentCancellationHandler {
                try await MediaIntentFileSupport.runCancellableOperation(bridge: bridge, operation: operation)
            } onCancel: { _ in
                bridge.cancel()
            }
        } else {
            convertedFiles = try await MediaIntentFileSupport.runCancellableOperation(
                bridge: bridge,
                operation: operation
            )
        }

        return .result(value: convertedFiles)
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension ConvertImageIntent: CancellableIntent {}

@available(iOS 27.0, macOS 27.0, *)
extension ConvertImageIntent: LongRunningIntent {}

struct ExtractAudioIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Extract Audio"
    static let description = IntentDescription("Converts or extracts audio from one or more media files using MyConverter.")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Media Files", supportedContentTypes: [.audio, .movie, .video, .audiovisualContent])
    var inputFiles: [IntentFile]

    @Parameter(title: "Format", default: .m4a)
    var outputFormat: AudioOutputFormatChoice

    @Parameter(title: "Bit Rate", default: .auto)
    var audioBitRate: AudioBitRateChoice

    @Parameter(title: "Channels", default: .auto)
    var audioChannels: AudioChannelChoice

    static var parameterSummary: some ParameterSummary {
        Summary("Extract audio from \(\.$inputFiles) as \(\.$outputFormat)") {
            \.$audioBitRate
            \.$audioChannels
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> {
        guard !inputFiles.isEmpty else {
            return .result(value: [])
        }

        let files = inputFiles
        let formatChoice = outputFormat
        let formatOption = formatChoice.audioFormatOption
        let bitRateKbps = audioBitRate.kbps
        let channelCount = audioChannels.channelCount
        let prefersStreamCopy = bitRateKbps == nil && channelCount == nil

        let tracker = IntentProgressTracker(
            progress: progress,
            totalFiles: files.count,
            title: String(localized: "Extracting Audio")
        )
        let bridge = IntentCancellationBridge()

        let operation: @Sendable () async throws -> [IntentFile] = {
            var results: [IntentFile] = []
            results.reserveCapacity(files.count)

            let settings = AudioOutputSettings(
                containerFormat: formatOption,
                audioCodecCandidates: [],
                prefersStreamCopy: prefersStreamCopy,
                audioChannels: channelCount,
                sampleRate: nil,
                audioBitRateKbps: bitRateKbps
            )

            for (index, inputFile) in files.enumerated() {
                try Task.checkCancellation()
                tracker.update(fileIndex: index, filename: inputFile.filename, fileProgress: 0.0)

                let materialized = try MediaIntentFileSupport.materializeInputURL(
                    from: inputFile,
                    fallbackExtension: "m4a"
                )
                defer {
                    if materialized.ownsTemporaryFile {
                        try? OutputPathUtilities.removeFileIfExists(at: materialized.url)
                    }
                }

                let outputURL = OutputPathUtilities.temporaryOutputURL(
                    for: materialized.url,
                    fileExtension: formatOption.fileExtension
                )

                let convertedURL = try await SecurityScopedResourceAccess.withAccess(to: materialized.url) {
                    try await VideoConversionEngine.convertAudio(
                        inputURL: materialized.url,
                        outputURL: outputURL,
                        outputSettings: settings,
                        inputDurationSeconds: nil,
                        onProgress: { fileProgress in
                            tracker.update(
                                fileIndex: index,
                                filename: inputFile.filename,
                                fileProgress: fileProgress
                            )
                        }
                    )
                }

                tracker.update(fileIndex: index, filename: inputFile.filename, fileProgress: 1.0)
                results.append(
                    MediaIntentFileSupport.makeResultIntentFile(
                        outputURL: convertedURL,
                        sourceFilename: inputFile.filename,
                        fileExtension: formatOption.fileExtension,
                        contentType: formatChoice.contentType
                    )
                )
            }

            tracker.finish()
            return results
        }

        let convertedFiles: [IntentFile]
        if #available(iOS 27.0, macOS 27.0, *) {
            let options = MediaIntentFileSupport.longRunningOptions(prefersGPU: false)
            convertedFiles = try await performBackgroundTask(options: options) {
                try await MediaIntentFileSupport.runCancellableOperation(bridge: bridge, operation: operation)
            } onCancel: { _ in
                bridge.cancel()
            }
        } else if #available(iOS 26.4, macOS 26.4, *) {
            convertedFiles = try await withIntentCancellationHandler {
                try await MediaIntentFileSupport.runCancellableOperation(bridge: bridge, operation: operation)
            } onCancel: { _ in
                bridge.cancel()
            }
        } else {
            convertedFiles = try await MediaIntentFileSupport.runCancellableOperation(
                bridge: bridge,
                operation: operation
            )
        }

        return .result(value: convertedFiles)
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension ExtractAudioIntent: CancellableIntent {}

@available(iOS 27.0, macOS 27.0, *)
extension ExtractAudioIntent: LongRunningIntent {}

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
