import AppIntents
import Foundation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Lossless Remux Container Choice

nonisolated enum RemuxContainerChoice: String, AppEnum, Sendable {
    case mp4
    case mov
    case mkv

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Container Format"

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .mp4: "MP4",
        .mov: "MOV",
        .mkv: "MKV"
    ]

    var videoFormatChoice: VideoOutputFormatChoice {
        switch self {
        case .mp4: .mp4
        case .mov: .mov
        case .mkv: .mkv
        }
    }
}

// MARK: - 1. Convert Current Open Queue & Export Files Directly for Cross-App Chaining

struct ConvertCurrentQueueAndExportIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Convert Current Queue & Export"
    static let description = IntentDescription(
        "Converts the media files currently loaded in the open MyConverter window using its current settings and returns the converted files directly so Siri or Shortcuts can send, share, or save them in another app.",
        categoryName: "In-App Control",
        searchKeywords: ["convert", "export", "share", "send", "current", "queue", "files", "myconverter"],
        resultValueName: "Converted Media Files"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Media Type",
        description: "Optional media type tab to convert and export (Video, Image, or Audio). Leave empty to use the active tab."
    )
    var mediaKind: MediaKindChoice?

    static var parameterSummary: some ParameterSummary {
        Summary("Convert and export \(\.$mediaKind) queue from MyConverter")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog {
        let plan = try await MainActor.run { () throws -> QueueExportPlan? in
            guard let session = ActiveConverterSessionRegistry.shared.activeSession else {
                return nil
            }
            let viewModel = session.viewModel
            let kind = mediaKind?.mediaKind
                ?? ActiveConverterSessionRegistry.shared.resolveTargetKind(
                    in: viewModel,
                    activeTab: session.entry.selectedTab
                )
            let urls = kind.mediaStateSnapshot(in: viewModel).selectedSourceURLs
            guard !urls.isEmpty else {
                return QueueExportPlan(kind: kind, files: [], mode: .empty)
            }

            let intentFiles = urls.map { url in
                let ext = url.pathExtension
                let type = UTType(filenameExtension: ext) ?? .item
                return IntentFile(fileURL: url, filename: url.lastPathComponent, type: type)
            }

            switch kind {
            case .video:
                let settings = try viewModel.buildVideoOutputSettings()
                let ext = settings.containerFormat.fileExtension
                let type = FormatOptionUtilities.cachedUTType(forFilenameExtension: ext) ?? .movie
                return QueueExportPlan(
                    kind: .video,
                    files: intentFiles,
                    mode: .video(settings, ext, type)
                )
            case .image:
                let settings = viewModel.buildImageOutputSettings()
                let ext = settings.containerFormat.fileExtension
                let type = FormatOptionUtilities.cachedUTType(forFilenameExtension: ext) ?? .image
                return QueueExportPlan(
                    kind: .image,
                    files: intentFiles,
                    mode: .image(settings, ext, type)
                )
            case .audio:
                let settings = viewModel.buildAudioOutputSettings()
                let ext = settings.containerFormat.fileExtension
                let type = FormatOptionUtilities.cachedUTType(forFilenameExtension: ext) ?? .audio
                return QueueExportPlan(
                    kind: .audio,
                    files: intentFiles,
                    mode: .audio(settings, ext, type)
                )
            }
        }

        guard let plan else {
            return .result(
                value: [],
                dialog: IntentDialog("MyConverter is not currently open.")
            )
        }

        guard !plan.files.isEmpty else {
            return .result(
                value: [],
                dialog: IntentDialog("There are no files loaded in MyConverter to convert.")
            )
        }

        #if os(macOS)
        let isMacOS = true
        #else
        let isMacOS = false
        #endif

        let convertedFiles: [IntentFile]
        switch plan.mode {
        case .empty:
            convertedFiles = []

        case let .video(settings, ext, contentType):
            let workload: HardwareCapabilitySupport.VideoBatchWorkload = settings.containerFormat.usesGIFPalettePipeline
                ? .gifPalette
                : .hardwareEncoded
            let maxConcurrency = HardwareCapabilitySupport.recommendedVideoBatchConcurrency(
                isMacOS: isMacOS,
                workload: workload
            )
            let ffmpegContext = VideoConversionEngine.makeFFmpegExecutionContext()
            convertedFiles = try await performBatchConversion(
                files: plan.files,
                progressTitle: String(localized: "Converting Video Queue"),
                prefersGPU: true,
                maxConcurrency: maxConcurrency,
                fallbackInputExtension: "mov",
                outputFileExtension: ext,
                outputContentType: contentType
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

        case let .image(baseSettings, ext, contentType):
            let usesAnimatedFFmpeg = !ImageConversionEngine.canEncodeWithImageIO(baseSettings.containerFormat)
            let maxConcurrency = HardwareCapabilitySupport.recommendedImageBatchConcurrency(
                isMacOS: isMacOS,
                usesAnimatedFFmpeg: usesAnimatedFFmpeg
            )
            let ffmpegContext = ImageConversionEngine.makeFFmpegExecutionContext()
            convertedFiles = try await performBatchConversion(
                files: plan.files,
                progressTitle: String(localized: "Converting Image Queue"),
                prefersGPU: true,
                maxConcurrency: maxConcurrency,
                fallbackInputExtension: "png",
                outputFileExtension: ext,
                outputContentType: contentType
            ) { inputURL, outputURL, onProgress in
                let capabilities = await ImageConversionEngine.sourceCapabilities(for: inputURL)
                let settings = ImageOutputSettings(
                    containerFormat: baseSettings.containerFormat,
                    resolution: baseSettings.resolution,
                    compressionQuality: baseSettings.compressionQuality,
                    pngCompressionLevel: baseSettings.pngCompressionLevel,
                    preserveAnimation: baseSettings.preserveAnimation,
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

        case let .audio(settings, ext, contentType):
            #if os(macOS)
            let supportsParallelNativeAudio = false
            #else
            let supportsParallelNativeAudio = VideoConversionEngine.supportsIOSNativeParallelAudioConversion(
                format: settings.containerFormat,
                encoder: .auto
            )
            #endif
            let maxConcurrency = HardwareCapabilitySupport.recommendedAudioBatchConcurrency(
                isMacOS: isMacOS,
                supportsParallelNativeAudio: supportsParallelNativeAudio
            )
            let ffmpegContext = VideoConversionEngine.makeFFmpegExecutionContext()
            convertedFiles = try await performBatchConversion(
                files: plan.files,
                progressTitle: String(localized: "Converting Audio Queue"),
                prefersGPU: false,
                maxConcurrency: maxConcurrency,
                fallbackInputExtension: "m4a",
                outputFileExtension: ext,
                outputContentType: contentType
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
        }

        let summary = String(localized: "Converted and exported \(convertedFiles.count) file(s) from MyConverter.")
        return .result(value: convertedFiles, dialog: IntentDialog("\(summary)"))
    }

    private struct QueueExportPlan {
        enum Mode {
            case empty
            case video(VideoOutputSettings, String, UTType)
            case image(ImageOutputSettings, String, UTType)
            case audio(AudioOutputSettings, String, UTType)
        }
        let kind: ContentViewModel.MediaKind
        let files: [IntentFile]
        let mode: Mode
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension ConvertCurrentQueueAndExportIntent: CancellableIntent {}

@available(iOS 27.0, macOS 27.0, *)
extension ConvertCurrentQueueAndExportIntent: LongRunningIntent {}

// MARK: - 2. Dedicated Lossless Container Remux (Zero Re-Encoding When Compatible)

struct RemuxVideoContainerIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Remux Video Container"
    static let description = IntentDescription(
        "Fast, lossless container-only conversion (e.g. MKV or MOV to MP4) that preserves original video and audio quality without re-encoding whenever the codecs are compatible.",
        categoryName: "Video",
        searchKeywords: ["remux", "lossless", "stream copy", "container", "repackage", "mkv", "mov", "mp4", "fast"],
        resultValueName: "Remuxed Video Files"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Video Files",
        description: "One or more video files to repackage into another container format.",
        supportedContentTypes: [.movie, .video, .audiovisualContent, .data, .item]
    )
    var inputFiles: [IntentFile]

    @Parameter(
        title: "Target Container",
        description: "Destination video container format (MP4, MOV, or MKV).",
        default: .mp4
    )
    var targetContainer: RemuxContainerChoice

    static var parameterSummary: some ParameterSummary {
        Summary("Remux \(\.$inputFiles) to \(\.$targetContainer) losslessly")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog {
        guard !inputFiles.isEmpty else {
            return .result(value: [], dialog: IntentDialog("No video files were provided to remux."))
        }

        let formatChoice = targetContainer.videoFormatChoice
        let formatOption = formatChoice.videoFormatOption
        let settings = VideoOutputSettings(
            containerFormat: formatOption,
            videoCodecCandidates: [],
            prefersStreamCopy: true,
            useHEVCTag: false,
            resolution: nil,
            frameRate: nil,
            gifPlaybackSpeed: nil,
            videoQuality: .best,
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
            workload: .hardwareEncoded
        )
        let ffmpegContext = VideoConversionEngine.makeFFmpegExecutionContext()

        let convertedFiles = try await performBatchConversion(
            files: inputFiles,
            progressTitle: String(localized: "Remuxing Video"),
            prefersGPU: true,
            maxConcurrency: maxConcurrency,
            fallbackInputExtension: "mkv",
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

        let summary = String(localized: "Remuxed \(convertedFiles.count) video(s) to \(targetContainer.rawValue.uppercased()).")
        return .result(value: convertedFiles, dialog: IntentDialog("\(summary)"))
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension RemuxVideoContainerIntent: CancellableIntent {}

@available(iOS 27.0, macOS 27.0, *)
extension RemuxVideoContainerIntent: LongRunningIntent {}

// MARK: - 3. Compare Two Media Files (Before vs. After Savings & Codec Diff)

struct CompareMediaFilesIntent: AppIntent {
    static let title: LocalizedStringResource = "Compare Media Files"
    static let description = IntentDescription(
        "Compares two media files (such as an original file and a converted file) and reports file size difference, percentage savings, resolution, codec, HDR, and alpha differences.",
        categoryName: "Media Info",
        searchKeywords: ["compare", "diff", "before", "after", "savings", "size", "quality", "codec"],
        resultValueName: "Comparison Summary"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "First File (Original)",
        description: "The first or original media file to compare.",
        supportedContentTypes: [.movie, .video, .audiovisualContent, .image, .audio, .data, .item]
    )
    var firstFile: IntentFile

    @Parameter(
        title: "Second File (Converted)",
        description: "The second or converted media file to compare against the first.",
        supportedContentTypes: [.movie, .video, .audiovisualContent, .image, .audio, .data, .item]
    )
    var secondFile: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("Compare \(\.$firstFile) with \(\.$secondFile)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog & ShowsSnippetView {
        let firstMat = try Self.materialize(firstFile)
        let secondMat = try Self.materialize(secondFile)
        defer {
            if firstMat.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: firstMat.url) }
            if secondMat.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: secondMat.url) }
        }

        async let firstMetaTask = FileRowMetadataLoader.loadSourceMetadata(for: firstMat.url)
        async let secondMetaTask = FileRowMetadataLoader.loadSourceMetadata(for: secondMat.url)
        let firstMeta = await firstMetaTask
        let secondMeta = await secondMetaTask

        var parts: [String] = []
        var badges: [String] = []

        if let b1 = firstMeta.sizeBytes, let b2 = secondMeta.sizeBytes, b1 > 0, b2 > 0 {
            let s1 = ByteCountFormatter.string(fromByteCount: b1, countStyle: .file)
            let s2 = ByteCountFormatter.string(fromByteCount: b2, countStyle: .file)
            let ratio = Double(b2 - b1) / Double(b1)
            let pct = Int((abs(ratio) * 100).rounded())
            if ratio < -0.01 {
                parts.append("Size: \(s1) → \(s2) (-\(pct)%)")
                badges.append("-\(pct)%")
            } else if ratio > 0.01 {
                parts.append("Size: \(s1) → \(s2) (+\(pct)%)")
                badges.append("+\(pct)%")
            } else {
                parts.append("Size: \(s1) → \(s2) (same)")
            }
        }

        if let d1 = firstMeta.dimensionsText, let d2 = secondMeta.dimensionsText {
            parts.append(d1 == d2 ? "Resolution: \(d1) (unchanged)" : "Resolution: \(d1) → \(d2)")
            badges.append(d2)
        }

        let c1 = (firstMeta.videoCodec ?? firstMeta.audioCodec)?.uppercased()
        let c2 = (secondMeta.videoCodec ?? secondMeta.audioCodec)?.uppercased()
        if let c1, let c2 {
            parts.append(c1 == c2 ? "Codec: \(c1)" : "Codec: \(c1) → \(c2)")
            badges.append(c2)
        }

        if firstMeta.videoIsHDR == true || secondMeta.videoIsHDR == true {
            let hdrStatus = (firstMeta.videoIsHDR == true && secondMeta.videoIsHDR == true)
                ? "HDR preserved"
                : (firstMeta.videoIsHDR == true ? "HDR → SDR" : "SDR → HDR")
            parts.append(hdrStatus)
            badges.append(hdrStatus)
        }

        let summary = parts.isEmpty
            ? String(localized: "Compared \(firstFile.filename) and \(secondFile.filename), but detailed metadata was unavailable.")
            : parts.joined(separator: " · ")

        return .result(
            value: summary,
            dialog: IntentDialog(full: "\(summary)", supporting: "Comparison ready"),
            view: SiriConversionSnippetView(
                title: "\(firstFile.filename) vs \(secondFile.filename)",
                subtitle: summary,
                systemImage: "arrow.left.arrow.right",
                tint: .blue,
                badges: badges
            )
        )
    }

    private nonisolated static func materialize(_ file: IntentFile) throws -> (url: URL, ownsTemp: Bool) {
        if let url = file.fileURL { return (url, false) }
        let ext = URL(filePath: file.filename).pathExtension.isEmpty
            ? (file.type?.preferredFilenameExtension ?? "bin")
            : URL(filePath: file.filename).pathExtension
        let tempURL = OutputPathUtilities.workingDirectoryURL()
            .appending(path: "compare_\(UUID().uuidString).\(ext)", directoryHint: .notDirectory)
        try FileManager.default.createDirectory(
            at: tempURL.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: nil
        )
        try file.data.write(to: tempURL, options: .atomic)
        return (tempURL, true)
    }
}

// MARK: - 4. Format & Codec Compatibility Pre-Check (Stream Copy / Alpha / HDR)

struct CheckFormatCompatibilityIntent: AppIntent {
    static let title: LocalizedStringResource = "Check Format Compatibility"
    static let description = IntentDescription(
        "Checks whether a media file can be converted or losslessly stream-copied to a target format (such as MP4, MOV, MKV, WebM, GIF, PNG, WebP, HEIC, AVIF, MP3, FLAC) and whether alpha transparency or HDR will be preserved.",
        categoryName: "Media Info",
        searchKeywords: ["compatible", "compatibility", "stream copy", "lossless", "alpha", "hdr", "transparent", "format"],
        resultValueName: "Compatibility Report"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Media File",
        description: "The media file to check compatibility for.",
        supportedContentTypes: [.movie, .video, .audiovisualContent, .image, .audio, .data, .item]
    )
    var inputFile: IntentFile

    @Parameter(
        title: "Target Format",
        description: "Desired output format extension (e.g. mp4, mov, mkv, webm, gif, png, jpg, webp, heic, avif, mp3, m4a, flac, wav, opus)."
    )
    var targetFormat: String

    static var parameterSummary: some ParameterSummary {
        Summary("Check if \(\.$inputFile) is compatible with \(\.$targetFormat)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog & ShowsSnippetView {
        let materialized: (url: URL, ownsTemp: Bool)
        if let url = inputFile.fileURL {
            materialized = (url, false)
        } else {
            let ext = URL(filePath: inputFile.filename).pathExtension.isEmpty
                ? (inputFile.type?.preferredFilenameExtension ?? "bin")
                : URL(filePath: inputFile.filename).pathExtension
            let tempURL = OutputPathUtilities.workingDirectoryURL()
                .appending(path: "compat_\(UUID().uuidString).\(ext)", directoryHint: .notDirectory)
            try FileManager.default.createDirectory(
                at: tempURL.deletingLastPathComponent(),
                withIntermediateDirectories: true,
                attributes: nil
            )
            try inputFile.data.write(to: tempURL, options: .atomic)
            materialized = (tempURL, true)
        }
        defer {
            if materialized.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: materialized.url) }
        }

        let metadata = await FileRowMetadataLoader.loadSourceMetadata(for: materialized.url)
        let normalizedTarget = targetFormat
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let upperTarget = normalizedTarget.uppercased()

        var notes: [String] = []
        var badges: [String] = [upperTarget]
        var tint: Color = .green

        let isImage = metadata.imageFrameCount != nil && metadata.videoCodec == nil
        if isImage {
            let lossyNoAlpha: Set<String> = ["jpg", "jpeg"]
            let supportsAlpha: Set<String> = ["png", "webp", "heic", "heif", "avif", "gif", "tiff", "tif", "apng"]
            let supportsAnim: Set<String> = ["gif", "webp", "apng", "png"]

            if metadata.imageHasAlpha == true {
                if lossyNoAlpha.contains(normalizedTarget) {
                    notes.append("\(upperTarget) does not support transparency; alpha will be flattened. Use PNG or WebP to preserve transparency.")
                    badges.append("No Alpha")
                    tint = .orange
                } else if supportsAlpha.contains(normalizedTarget) {
                    notes.append("Alpha transparency will be preserved in \(upperTarget).")
                    badges.append("Alpha OK")
                }
            }
            if let frames = metadata.imageFrameCount, frames > 1 {
                if supportsAnim.contains(normalizedTarget) {
                    notes.append("All \(frames) animation frames can be preserved.")
                    badges.append("Animated")
                } else {
                    notes.append("\(upperTarget) is static; only the first frame of this \(frames)-frame image will be kept.")
                    tint = .orange
                }
            }
            if notes.isEmpty {
                notes.append("\(inputFile.filename) can be cleanly converted to \(upperTarget).")
            }
        } else if let videoCodec = metadata.videoCodec {
            let muxer: String = switch normalizedTarget {
            case "mkv": "matroska"
            case "ts", "m2ts": "mpegts"
            default: normalizedTarget
            }
            let canCopy = FFmpegVideoEncodingSupport.canStreamCopyVideo(
                sourceCodec: videoCodec,
                toMuxer: muxer
            )
            if normalizedTarget == "gif" {
                notes.append("Converting \(videoCodec.uppercased()) to GIF requires re-encoding with a color palette; audio is removed.")
                badges.append("Re-encode")
            } else if canCopy {
                notes.append("\(videoCodec.uppercased()) is directly compatible with \(upperTarget) — fast lossless stream copy is supported.")
                badges.append("Stream Copy")
            } else {
                notes.append("\(videoCodec.uppercased()) cannot be stream-copied into \(upperTarget); MyConverter will re-encode automatically.")
                badges.append("Re-encode")
                tint = .blue
            }
            if metadata.videoIsHDR == true && normalizedTarget == "gif" {
                notes.append("HDR will be tone-mapped to SDR for GIF.")
                tint = .orange
            }
            if metadata.videoHasAlpha == true && normalizedTarget != "mov" && normalizedTarget != "webm" && normalizedTarget != "mkv" {
                notes.append("\(upperTarget) generally drops video alpha channels; use MOV (ProRes 4444 / HEVC with Alpha) or WebM to keep transparency.")
                tint = .orange
            }
        } else {
            notes.append("\(inputFile.filename) can be converted to \(upperTarget) in MyConverter.")
        }

        let report = notes.joined(separator: " ")
        return .result(
            value: report,
            dialog: IntentDialog(full: "\(report)", supporting: "\(upperTarget) compatibility"),
            view: SiriConversionSnippetView(
                title: "\(inputFile.filename) → \(upperTarget)",
                subtitle: report,
                systemImage: tint == .orange ? "exclamationmark.triangle.fill" : "checkmark.seal.fill",
                tint: tint,
                badges: badges
            )
        )
    }
}

// MARK: - 5. Transfer Queued Videos Directly to Audio Tab for Extraction

struct MoveQueuedVideosToAudioTabIntent: AppIntent {
    static let title: LocalizedStringResource = "Send Queued Videos to Audio Tab"
    static let description = IntentDescription(
        "Copies the video files currently queued in MyConverter's Video tab into the Audio tab so you can extract their audio tracks, optionally selecting an audio format and starting extraction immediately.",
        categoryName: "In-App Control",
        searchKeywords: ["extract", "audio", "video", "tab", "sound", "mp3", "m4a", "flac", "wav"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Audio Format",
        description: "Optional target audio format (M4A, MP3, WAV, FLAC, or Opus). Leave empty to keep current audio format."
    )
    var outputFormat: AudioOutputFormatChoice?

    @Parameter(
        title: "Start Immediately",
        description: "Set to true to start extracting audio immediately after moving the files.",
        default: false
    )
    var startImmediately: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Send queued videos to Audio tab in MyConverter") {
            \.$outputFormat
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
        let queuedVideos = ContentViewModel.MediaKind.video.mediaStateSnapshot(in: viewModel).selectedSourceURLs
        guard !queuedVideos.isEmpty else {
            let message = String(localized: "There are no videos loaded in the Video tab.")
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

        if ContentViewModel.MediaKind.audio.isConversionBusy(in: viewModel) {
            let message = String(localized: "Cannot update the Audio queue while an audio conversion is running.")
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

        ContentViewModel.MediaKind.audio.applyImportedSources(queuedVideos, in: viewModel)
        if let outputFormat {
            viewModel.audioOptionsState.selectedOutputFormat = outputFormat.audioFormatOption
        }
        session.entry.selectTab(.audio)

        let formatName = viewModel.audioOptionsState.selectedOutputFormat.displayName
        if startImmediately {
            let screenState = ContentViewModel.MediaKind.audio.converterRenderState(in: viewModel).screenState
            if screenState.canConvert {
                session.entry.startConversion(.audio)
                let message = String(localized: "Moved \(queuedVideos.count) video(s) to Audio and started extracting \(formatName).")
                return .result(
                    dialog: IntentDialog(full: "\(message)", supporting: "Extracting \(formatName)…"),
                    snippetIntent: ConversionControlSnippetIntent(
                        headline: ContentViewModel.MediaKind.audio.converterTitle,
                        detail: message,
                        mediaKind: .audio,
                        badges: [formatName, "\(queuedVideos.count) files"]
                    )
                )
            }
        }

        let message = String(localized: "Loaded \(queuedVideos.count) video(s) into the Audio tab for \(formatName) extraction.")
        return .result(
            dialog: IntentDialog(full: "\(message)", supporting: "Ready in Audio tab"),
            snippetIntent: ConversionControlSnippetIntent(
                headline: ContentViewModel.MediaKind.audio.converterTitle,
                detail: message,
                mediaKind: .audio,
                badges: [formatName, "\(queuedVideos.count) files"]
            )
        )
    }
}

// MARK: - 6. Prioritize a Specific Queued File (Move to Top of Queue)

struct PrioritizeQueuedFileIntent: AppIntent {
    static let title: LocalizedStringResource = "Move File to Top of Queue"
    static let description = IntentDescription(
        "Moves a specific queued media file to the top of its conversion queue in MyConverter so it is processed first.",
        categoryName: "In-App Control",
        searchKeywords: ["prioritize", "top", "first", "reorder", "move", "queue", "file"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Queued File",
        description: "The queued media file to move to the front of the queue."
    )
    var file: QueuedMediaFileEntity

    static var parameterSummary: some ParameterSummary {
        Summary("Move \(\.$file) to top of MyConverter queue")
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
        let kind = file.displayMediaKind.mediaKind
        if kind.isConversionBusy(in: viewModel) {
            let message = String(localized: "Cannot reorder the queue while a conversion is running.")
            return .result(
                dialog: IntentDialog("\(message)"),
                snippetIntent: ConversionControlSnippetIntent(
                    headline: kind.converterTitle,
                    detail: message,
                    mediaKind: file.displayMediaKind,
                    tone: .warning
                )
            )
        }

        let urls = kind.mediaStateSnapshot(in: viewModel).selectedSourceURLs
        guard let firstURL = urls.first, urls.contains(file.sourceURL) else {
            let message = String(localized: "\(file.displayFileName) is no longer in the queue.")
            return .result(
                dialog: IntentDialog("\(message)"),
                snippetIntent: ConversionControlSnippetIntent(
                    headline: kind.converterTitle,
                    detail: message,
                    mediaKind: file.displayMediaKind,
                    tone: .warning
                )
            )
        }

        if firstURL != file.sourceURL {
            kind.moveSelectedSource(from: file.sourceURL, to: firstURL, in: viewModel)
        }

        let message = String(localized: "Moved \(file.displayFileName) to the top of the queue.")
        return .result(
            dialog: IntentDialog(full: "\(message)", supporting: "Queue reordered"),
            snippetIntent: ConversionControlSnippetIntent(
                headline: kind.converterTitle,
                detail: message,
                mediaKind: file.displayMediaKind,
                badges: ["Priority #1"]
            )
        )
    }
}

// MARK: - 7. Reset Output Folder Back to Default

struct ResetOutputFolderIntent: AppIntent {
    static let title: LocalizedStringResource = "Reset Output Folder to Default"
    static let description = IntentDescription(
        "Clears the custom destination output folder in MyConverter so converted files save to the default location alongside their originals.",
        categoryName: "In-App Control",
        searchKeywords: ["reset", "default", "folder", "output", "destination", "clear"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Media Type",
        description: "Optional media type (Video, Image, or Audio). Leave empty to reset the active tab."
    )
    var mediaKind: MediaKindChoice?

    static var parameterSummary: some ParameterSummary {
        Summary("Reset \(\.$mediaKind) output folder to default in MyConverter")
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
        let targetKind = mediaKind?.mediaKind
            ?? ActiveConverterSessionRegistry.shared.resolveTargetKind(
                in: viewModel,
                activeTab: session.entry.selectedTab
            )
        let targetChoice = MediaKindChoice(kind: targetKind)

        if targetKind.isConversionBusy(in: viewModel) {
            let message = String(localized: "Cannot change the output folder while a conversion is running.")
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

        viewModel.securityScopeManager.synchronizeOutputDirectoryScope(for: nil, kind: targetKind)
        switch targetKind {
        case .video:
            viewModel.videoOptionsState.selectedOutputDirectoryURL = nil
        case .image:
            viewModel.imageOptionsState.selectedOutputDirectoryURL = nil
        case .audio:
            viewModel.audioOptionsState.selectedOutputDirectoryURL = nil
        }

        let message = String(localized: "Reset \(targetKind.converterTitle) output folder back to default.")
        return .result(
            dialog: IntentDialog(full: "\(message)", supporting: "Default output folder"),
            snippetIntent: ConversionControlSnippetIntent(
                headline: targetKind.converterTitle,
                detail: message,
                mediaKind: targetChoice,
                badges: ["Default Folder"]
            )
        )
    }
}
