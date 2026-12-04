#if os(macOS)
import AppKit
#endif
import AppIntents
import Foundation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 1. Inspect Media File Metadata (Resolution, Codec, HDR, Duration, Size)

struct InspectMediaFileIntent: AppIntent {
    static let title: LocalizedStringResource = "Inspect Media File"
    static let description = IntentDescription(
        "Inspects a video, image, or audio file and reports its resolution, frame rate, codec, HDR/10-bit/alpha traits, duration, and file size.",
        categoryName: "Media Info",
        searchKeywords: ["inspect", "info", "metadata", "resolution", "codec", "hdr", "fps", "bitrate", "size", "duration"],
        resultValueName: "Media Info Summary"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Media File",
        description: "A video, image, or audio file to inspect.",
        supportedContentTypes: [.movie, .video, .audiovisualContent, .image, .audio, .data, .item]
    )
    var inputFile: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("Inspect \(\.$inputFile) with MyConverter")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog & ShowsSnippetView {
        let materialized = try Self.materializeFile(inputFile)
        defer {
            if materialized.ownsTemporaryFile {
                try? OutputPathUtilities.removeFileIfExists(at: materialized.url)
            }
        }

        let metadata = await FileRowMetadataLoader.loadSourceMetadata(for: materialized.url)
        let summary = Self.buildSummary(filename: inputFile.filename, metadata: metadata)

        return .result(
            value: summary.spokenText,
            dialog: IntentDialog(full: "\(summary.spokenText)", supporting: "\(summary.shortLine)"),
            view: SiriConversionSnippetView(
                title: inputFile.filename,
                subtitle: summary.shortLine,
                systemImage: summary.systemImage,
                tint: summary.tint,
                badges: summary.badges
            )
        )
    }

    private struct InspectionSummary {
        let spokenText: String
        let shortLine: String
        let badges: [String]
        let systemImage: String
        let tint: Color
    }

    private nonisolated static func materializeFile(_ file: IntentFile) throws -> (url: URL, ownsTemporaryFile: Bool) {
        if let fileURL = file.fileURL {
            return (fileURL, false)
        }
        let ext = URL(filePath: file.filename).pathExtension.isEmpty
            ? (file.type?.preferredFilenameExtension ?? "bin")
            : URL(filePath: file.filename).pathExtension
        let tempURL = OutputPathUtilities.workingDirectoryURL()
            .appending(path: "inspect_\(UUID().uuidString).\(ext)", directoryHint: .notDirectory)
        try FileManager.default.createDirectory(
            at: tempURL.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: nil
        )
        try file.data.write(to: tempURL, options: .atomic)
        return (tempURL, true)
    }

    private nonisolated static func buildSummary(
        filename: String,
        metadata: FileRowMetadataLoader.SourceMetadata
    ) -> InspectionSummary {
        var details: [String] = []
        var badges: [String] = []

        if let dims = metadata.dimensionsText {
            details.append(dims)
            if let height = metadata.pixelHeight {
                if height >= 4320 { badges.append("8K") }
                else if height >= 2160 { badges.append("4K") }
                else if height >= 1440 { badges.append("1440p") }
                else if height >= 1080 { badges.append("1080p") }
                else if height >= 720 { badges.append("720p") }
            }
        }
        if let fps = metadata.nominalFrameRate, fps > 0 {
            let roundedFPS = (fps * 10).rounded() / 10
            let fpsText = roundedFPS.truncatingRemainder(dividingBy: 1) == 0
                ? "\(Int(roundedFPS)) fps"
                : "\(roundedFPS) fps"
            details.append(fpsText)
            badges.append(fpsText)
        }
        if let duration = metadata.durationText {
            details.append(duration)
        }
        if let videoCodec = metadata.videoCodec {
            let upper = videoCodec.uppercased()
            details.append(upper)
            badges.append(upper)
        }
        if metadata.videoIsHDR == true {
            details.append("HDR")
            badges.append("HDR")
        } else if metadata.videoIsTenBit == true {
            details.append("10-bit")
        }
        if let frameCount = metadata.imageFrameCount, frameCount > 1 {
            details.append("\(frameCount) frames")
            badges.append("Animated")
        }
        if metadata.imageHasAlpha == true || metadata.videoHasAlpha == true {
            details.append("Alpha")
        }
        if let audioCodec = metadata.audioCodec {
            let upper = audioCodec.uppercased()
            if metadata.videoCodec == nil {
                details.append(upper)
                badges.append(upper)
            } else {
                details.append("Audio: \(upper)")
            }
        }
        if let sampleRate = metadata.audioSampleRateHz, metadata.videoCodec == nil {
            let khz = Double(sampleRate) / 1000.0
            let khzText = khz.truncatingRemainder(dividingBy: 1) == 0
                ? "\(Int(khz)) kHz"
                : String(format: "%.1f kHz", khz)
            details.append(khzText)
            badges.append(khzText)
        }
        if let sizeBytes = metadata.sizeBytes, sizeBytes > 0 {
            let formattedSize = ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
            details.append(formattedSize)
            badges.append(formattedSize)
        }

        let isImage = metadata.imageFrameCount != nil && metadata.videoCodec == nil
        let isAudio = metadata.videoCodec == nil && metadata.imageFrameCount == nil && metadata.audioCodec != nil
        let systemImage = isImage ? "photo" : (isAudio ? "waveform" : "film")
        let tint: Color = isImage ? .purple : (isAudio ? .teal : .blue)

        let shortLine = details.isEmpty
            ? String(localized: "Unable to read detailed metadata.")
            : details.joined(separator: " · ")
        let spokenText = details.isEmpty
            ? String(localized: "Could not read detailed metadata for \(filename).")
            : "\(filename): \(shortLine)"

        return InspectionSummary(
            spokenText: spokenText,
            shortLine: shortLine,
            badges: badges,
            systemImage: systemImage,
            tint: tint
        )
    }
}

// MARK: - 2. Import Files Directly Into Open MyConverter Queue

struct ImportFilesToQueueIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Files to MyConverter"
    static let description = IntentDescription(
        "Opens MyConverter and adds one or more video, image, or audio files to the conversion queue so you can inspect or convert them.",
        categoryName: "In-App Control",
        searchKeywords: ["import", "add", "open", "queue", "load", "video", "image", "audio"]
    )
    static let openAppWhenRun: Bool = true

    @Parameter(
        title: "Media Files",
        description: "One or more video, image, or audio files to add to the MyConverter queue.",
        supportedContentTypes: [.movie, .video, .audiovisualContent, .image, .audio, .data, .item]
    )
    var inputFiles: [IntentFile]

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$inputFiles) to MyConverter")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard !inputFiles.isEmpty else {
            return .result(dialog: IntentDialog("No files were provided to add."))
        }

        var urls: [URL] = []
        let stagingDir = OutputPathUtilities.workingDirectoryURL()
            .appending(path: "SiriImports", directoryHint: .isDirectory)

        for file in inputFiles {
            if let fileURL = file.fileURL {
                urls.append(fileURL)
            } else {
                try? FileManager.default.createDirectory(
                    at: stagingDir,
                    withIntermediateDirectories: true,
                    attributes: nil
                )
                let fallbackExt = file.type?.preferredFilenameExtension ?? "bin"
                let baseName = URL(filePath: file.filename).deletingPathExtension().lastPathComponent
                let ext = URL(filePath: file.filename).pathExtension
                let finalName = OutputPathUtilities.generatedFilenameComponent(
                    baseName: baseName.isEmpty ? "imported" : baseName,
                    fileExtension: ext.isEmpty ? fallbackExt : ext,
                    suffix: "_\(UUID().uuidString.prefix(6))"
                )
                let destURL = stagingDir.appending(path: finalName, directoryHint: .notDirectory)
                if (try? file.data.write(to: destURL, options: .atomic)) != nil {
                    urls.append(destURL)
                }
            }
        }

        guard !urls.isEmpty else {
            return .result(dialog: IntentDialog("Could not prepare the selected files for import."))
        }

        ActiveConverterSessionRegistry.shared.requestImportURLs(urls)
        return .result(dialog: IntentDialog("Added \(urls.count) file(s) to MyConverter."))
    }
}

// MARK: - 3. Read Current Conversion Settings Summary

struct GetCurrentSettingsSummaryIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Current Conversion Settings"
    static let description = IntentDescription(
        "Reports the current output format, encoder, resolution, frame rate, quality, and audio settings configured in the open MyConverter window.",
        categoryName: "In-App Control",
        searchKeywords: ["settings", "current", "format", "options", "preset", "summary"],
        resultValueName: "Current Settings Summary"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Media Type",
        description: "Optional media type (Video, Image, or Audio). Leave empty to inspect the active tab."
    )
    var mediaKind: MediaKindChoice?

    static var parameterSummary: some ParameterSummary {
        Summary("Get current \(\.$mediaKind) settings in MyConverter")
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
        let targetKind = mediaKind?.mediaKind
            ?? ActiveConverterSessionRegistry.shared.resolveTargetKind(
                in: viewModel,
                activeTab: session.entry.selectedTab
            )

        let badges: [String]
        let summary: String
        switch targetKind {
        case .video:
            let opts = viewModel.videoOptionsState
            var parts = [
                opts.selectedOutputFormat.displayName,
                opts.selectedVideoEncoder.rawValue,
                opts.selectedResolution.rawValue,
                opts.selectedFrameRate.rawValue,
                opts.selectedVideoQuality.rawValue
            ]
            if opts.selectedOutputFormat.supportsAudioTrack && opts.selectedAudioMode != .auto {
                parts.append(opts.selectedAudioMode.rawValue)
            }
            badges = [opts.selectedOutputFormat.displayName, opts.selectedResolution.rawValue, opts.selectedVideoQuality.rawValue]
            summary = "Video: \(parts.joined(separator: " · "))"

        case .image:
            let opts = viewModel.imageOptionsState
            let parts = [
                opts.selectedOutputFormat.displayName,
                opts.selectedResolution.rawValue,
                opts.selectedQuality.rawValue
            ]
            badges = parts
            summary = "Image: \(parts.joined(separator: " · "))"

        case .audio:
            let opts = viewModel.audioOptionsState
            let parts = [
                opts.selectedOutputFormat.displayName,
                opts.selectedOutputEncoder.rawValue,
                opts.selectedOutputMode.rawValue,
                opts.selectedOutputBitRate.rawValue
            ]
            badges = [opts.selectedOutputFormat.displayName, opts.selectedOutputMode.rawValue, opts.selectedOutputBitRate.rawValue]
            summary = "Audio: \(parts.joined(separator: " · "))"
        }

        return .result(
            value: summary,
            dialog: IntentDialog(full: "\(summary)", supporting: "Current settings"),
            snippetIntent: ConversionControlSnippetIntent(
                headline: targetKind.converterTitle,
                detail: summary,
                mediaKind: MediaKindChoice(kind: targetKind),
                badges: badges
            )
        )
    }
}

// MARK: - 4. Reset Conversion Settings to Clean Defaults

struct ResetCurrentSettingsIntent: AppIntent {
    static let title: LocalizedStringResource = "Reset Conversion Settings"
    static let description = IntentDescription(
        "Resets the conversion format, encoder, resolution, frame rate, and quality options in MyConverter back to clean defaults while keeping the chosen output folder.",
        categoryName: "In-App Control",
        searchKeywords: ["reset", "default", "restore", "settings", "options"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Media Type",
        description: "Optional media type (Video, Image, or Audio) to reset. Leave empty to reset the active tab."
    )
    var mediaKind: MediaKindChoice?

    static var parameterSummary: some ParameterSummary {
        Summary("Reset \(\.$mediaKind) settings in MyConverter")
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
                    systemImage: "arrow.counterclockwise"
                )
            )
        }

        let viewModel = session.viewModel
        let targetKind = mediaKind?.mediaKind
            ?? ActiveConverterSessionRegistry.shared.resolveTargetKind(
                in: viewModel,
                activeTab: session.entry.selectedTab
            )

        if targetKind.isConversionBusy(in: viewModel) {
            let message = String(localized: "Cannot reset settings while a conversion is running.")
            return .result(
                dialog: IntentDialog("\(message)"),
                view: SiriConversionSnippetView(
                    title: targetKind.converterTitle,
                    subtitle: message,
                    systemImage: "exclamationmark.triangle.fill",
                    tint: .orange
                )
            )
        }

        switch targetKind {
        case .video:
            let savedDirectory = viewModel.videoOptionsState.selectedOutputDirectoryURL
            var defaults = ContentViewModel.VideoOptionsState()
            defaults.selectedOutputDirectoryURL = savedDirectory
            viewModel.videoOptionsState = defaults
        case .image:
            let savedDirectory = viewModel.imageOptionsState.selectedOutputDirectoryURL
            var defaults = ContentViewModel.ImageOptionsState()
            defaults.selectedOutputDirectoryURL = savedDirectory
            viewModel.imageOptionsState = defaults
        case .audio:
            let savedDirectory = viewModel.audioOptionsState.selectedOutputDirectoryURL
            var defaults = ContentViewModel.AudioOptionsState()
            defaults.selectedOutputDirectoryURL = savedDirectory
            viewModel.audioOptionsState = defaults
        }

        let message = String(localized: "Reset \(targetKind.converterTitle) settings to defaults.")
        return .result(
            dialog: IntentDialog(full: "\(message)", supporting: "Settings reset."),
            view: SiriConversionSnippetView(
                title: targetKind.converterTitle,
                subtitle: message,
                systemImage: "arrow.counterclockwise",
                tint: targetKind.liquidGlassTint
            )
        )
    }
}

// MARK: - 5. Estimate Converted Output Size for Active Queue

struct EstimateCurrentOutputSizeIntent: AppIntent {
    static let title: LocalizedStringResource = "Estimate Output File Size"
    static let description = IntentDescription(
        "Estimates the total output file size and size change for the files currently loaded in MyConverter using the current conversion settings.",
        categoryName: "Media Info",
        searchKeywords: ["estimate", "size", "compression", "savings", "output", "mb", "gb"],
        resultValueName: "Estimated Output Size"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Media Type",
        description: "Optional media type (Video, Image, or Audio). Leave empty to estimate the active tab."
    )
    var mediaKind: MediaKindChoice?

    static var parameterSummary: some ParameterSummary {
        Summary("Estimate output size for \(\.$mediaKind) in MyConverter")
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
        let targetKind = mediaKind?.mediaKind
            ?? ActiveConverterSessionRegistry.shared.resolveTargetKind(
                in: viewModel,
                activeTab: session.entry.selectedTab
            )
        let targetChoice = MediaKindChoice(kind: targetKind)
        let urls = targetKind.mediaStateSnapshot(in: viewModel).selectedSourceURLs
        guard !urls.isEmpty else {
            let message = String(localized: "There are no files loaded in MyConverter to estimate.")
            return .result(
                value: message,
                dialog: IntentDialog("\(message)"),
                snippetIntent: ConversionControlSnippetIntent(
                    headline: targetKind.converterTitle,
                    detail: message,
                    mediaKind: targetChoice
                )
            )
        }

        let estimateConfig = targetKind.rowEstimateConfig(in: viewModel)
        var totalSourceBytes: Int64 = 0
        var totalEstimatedBytes: Int64 = 0

        for url in urls {
            let metadata = await FileRowMetadataLoader.loadSourceMetadata(for: url)
            if let sourceBytes = metadata.sizeBytes, sourceBytes > 0 {
                totalSourceBytes += sourceBytes
            }
            if let estimated = OutputSizeEstimator.estimateSingleFileBytes(
                url: url,
                metadata: metadata,
                config: estimateConfig
            ), estimated > 0 {
                totalEstimatedBytes += estimated
            }
        }

        guard totalEstimatedBytes > 0 else {
            let message = String(localized: "Unable to estimate the output size for the current settings.")
            return .result(
                value: message,
                dialog: IntentDialog("\(message)"),
                snippetIntent: ConversionControlSnippetIntent(
                    headline: targetKind.converterTitle,
                    detail: message,
                    mediaKind: targetChoice
                )
            )
        }

        let estimatedText = FileRowMetadataFormatter.formatByteCount(totalEstimatedBytes)
        var badges = ["~\(estimatedText)"]
        let summary: String
        if totalSourceBytes > 0 {
            let sourceText = FileRowMetadataFormatter.formatByteCount(totalSourceBytes)
            let deltaRatio = Double(totalEstimatedBytes - totalSourceBytes) / Double(totalSourceBytes)
            let percent = Int((abs(deltaRatio) * 100).rounded())
            if deltaRatio < -0.02 {
                badges.append("-\(percent)%")
                summary = String(localized: "\(sourceText) → ~\(estimatedText) (about \(percent)% smaller) for \(urls.count) file(s).")
            } else if deltaRatio > 0.02 {
                badges.append("+\(percent)%")
                summary = String(localized: "\(sourceText) → ~\(estimatedText) (about \(percent)% larger) for \(urls.count) file(s).")
            } else {
                summary = String(localized: "\(sourceText) → ~\(estimatedText) (similar size) for \(urls.count) file(s).")
            }
        } else {
            summary = String(localized: "Estimated output size is ~\(estimatedText) for \(urls.count) file(s).")
        }

        return .result(
            value: summary,
            dialog: IntentDialog(full: "\(summary)", supporting: "Estimated ~\(estimatedText)"),
            snippetIntent: ConversionControlSnippetIntent(
                headline: targetKind.converterTitle,
                detail: summary,
                mediaKind: targetChoice,
                badges: badges
            )
        )
    }
}

// MARK: - 6. Remove Specific Queued Files by Entity

struct RemoveQueuedFilesIntent: AppIntent {
    static let title: LocalizedStringResource = "Remove Files from Queue"
    static let description = IntentDescription(
        "Removes one or more specific queued media files from the open MyConverter window without clearing the rest of the queue.",
        categoryName: "In-App Control",
        searchKeywords: ["remove", "delete", "drop", "file", "queue"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Queued Files",
        description: "One or more specific files currently loaded in MyConverter to remove from the queue."
    )
    var files: [QueuedMediaFileEntity]

    static var parameterSummary: some ParameterSummary {
        Summary("Remove \(\.$files) from MyConverter queue")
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
                    systemImage: "minus.circle"
                )
            )
        }

        guard !files.isEmpty else {
            let message = String(localized: "No files were specified to remove.")
            return .result(
                dialog: IntentDialog("\(message)"),
                view: SiriConversionSnippetView(
                    title: String(localized: "MyConverter"),
                    subtitle: message,
                    systemImage: "minus.circle"
                )
            )
        }

        let viewModel = session.viewModel
        var removedCount = 0
        var skippedBusyCount = 0

        for entity in files {
            let kind = entity.mediaKind.mediaKind
            if kind.isConversionBusy(in: viewModel) {
                skippedBusyCount += 1
                continue
            }
            kind.removeSelectedSource(entity.sourceURL, in: viewModel)
            removedCount += 1
        }

        if removedCount == 0 && skippedBusyCount > 0 {
            let message = String(localized: "Cannot remove files while a conversion is actively running.")
            return .result(
                dialog: IntentDialog("\(message)"),
                view: SiriConversionSnippetView(
                    title: String(localized: "MyConverter"),
                    subtitle: message,
                    systemImage: "exclamationmark.triangle.fill",
                    tint: .orange
                )
            )
        }

        let message = String(localized: "Removed \(removedCount) file(s) from the queue.")
        return .result(
            dialog: IntentDialog(full: "\(message)", supporting: "Removed \(removedCount) file(s)."),
            view: SiriConversionSnippetView(
                title: String(localized: "Queue Updated"),
                subtitle: message,
                systemImage: "minus.circle.fill",
                tint: .blue
            )
        )
    }
}

// MARK: - 7. List Supported Output Formats

struct ListSupportedFormatsIntent: AppIntent {
    static let title: LocalizedStringResource = "List Supported Formats"
    static let description = IntentDescription(
        "Lists the video, image, or audio output formats supported by MyConverter (such as MP4, MOV, MKV, WebM, GIF, PNG, WebP, HEIC, AVIF, MP3, M4A, FLAC, WAV, Opus).",
        categoryName: "Media Info",
        searchKeywords: ["formats", "supported", "codecs", "mkv", "webm", "avif", "webp", "flac", "mp4", "gif"],
        resultValueName: "Supported Formats"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Media Type",
        description: "Optional media type (Video, Image, or Audio). Leave empty to list all supported categories."
    )
    var mediaKind: MediaKindChoice?

    static var parameterSummary: some ParameterSummary {
        Summary("List supported \(\.$mediaKind) formats in MyConverter")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<[String]> & ProvidesDialog & ShowsSnippetView {
        let videoFormats = ["MP4", "MOV", "MKV", "WebM", "GIF", "M4V", "AVI", "TS"]
        let imageFormats = ["PNG", "JPEG", "WebP", "HEIC", "AVIF", "GIF", "TIFF", "APNG"]
        let audioFormats = ["M4A", "MP3", "FLAC", "WAV", "Opus", "OGG", "AIFF", "ALAC"]

        let formats: [String]
        let title: String
        let systemImage: String
        let tint: Color

        switch mediaKind {
        case .video:
            formats = videoFormats
            title = String(localized: "Supported Video Formats")
            systemImage = "film"
            tint = .blue
        case .image:
            formats = imageFormats
            title = String(localized: "Supported Image Formats")
            systemImage = "photo"
            tint = .purple
        case .audio:
            formats = audioFormats
            title = String(localized: "Supported Audio Formats")
            systemImage = "waveform"
            tint = .teal
        case .none:
            formats = videoFormats + imageFormats + audioFormats
            title = String(localized: "Supported Formats")
            systemImage = "sparkles"
            tint = .blue
        }

        let joined = formats.joined(separator: ", ")
        let message = mediaKind == nil
            ? String(localized: "MyConverter supports Video (\(videoFormats.prefix(5).joined(separator: ", "))…), Image (\(imageFormats.prefix(5).joined(separator: ", "))…), and Audio (\(audioFormats.prefix(5).joined(separator: ", "))…).")
            : "\(title): \(joined)"

        return .result(
            value: formats,
            dialog: IntentDialog(full: "\(message)", supporting: "\(formats.count) formats"),
            view: SiriConversionSnippetView(
                title: title,
                subtitle: joined,
                systemImage: systemImage,
                tint: tint,
                badges: Array(formats.prefix(4))
            )
        )
    }
}

// MARK: - 8. Diagnose Current Compatibility Warnings or Conversion Errors

struct DiagnoseCurrentIssuesIntent: AppIntent {
    static let title: LocalizedStringResource = "Diagnose Conversion Issues"
    static let description = IntentDescription(
        "Checks the open MyConverter window for any compatibility warnings or conversion errors and explains what caused them and how to resolve them.",
        categoryName: "In-App Control",
        searchKeywords: ["diagnose", "error", "warning", "problem", "why", "fix", "compatibility"],
        resultValueName: "Diagnosis Summary"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Media Type",
        description: "Optional media type (Video, Image, or Audio). Leave empty to inspect the active tab."
    )
    var mediaKind: MediaKindChoice?

    static var parameterSummary: some ParameterSummary {
        Summary("Diagnose \(\.$mediaKind) issues in MyConverter")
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
        let targetKind = mediaKind?.mediaKind
            ?? ActiveConverterSessionRegistry.shared.resolveTargetKind(
                in: viewModel,
                activeTab: session.entry.selectedTab
            )
        let targetChoice = MediaKindChoice(kind: targetKind)

        let conversionError = targetKind.conversionErrorMessage(in: viewModel)
        let compatibilityError = targetKind.compatibilityErrorMessage(in: viewModel)
        let compatibilityWarning = targetKind.compatibilityWarningMessage(in: viewModel)

        let activeIssue = conversionError ?? compatibilityError ?? compatibilityWarning
        guard let activeIssue, !activeIssue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            let count = targetKind.mediaStateSnapshot(in: viewModel).selectedFileCount
            let message = count > 0
                ? String(localized: "No compatibility issues or errors found. All \(count) file(s) are ready to convert.")
                : String(localized: "No errors or warnings found in MyConverter.")
            return .result(
                value: message,
                dialog: IntentDialog(full: "\(message)", supporting: "Ready to convert"),
                snippetIntent: ConversionControlSnippetIntent(
                    headline: targetKind.converterTitle,
                    detail: message,
                    mediaKind: targetChoice,
                    badges: ["Ready"],
                    tone: .success
                )
            )
        }

        let isWarningOnly = (conversionError == nil && compatibilityError == nil)
        let badge = isWarningOnly ? "Warning" : "Error"
        let currentSettingsText: String
        switch targetKind {
        case .video:
            let opts = viewModel.videoOptionsState
            currentSettingsText = "\(opts.selectedOutputFormat.displayName), \(opts.selectedVideoEncoder.rawValue), \(opts.selectedResolution.rawValue), \(opts.selectedVideoQuality.rawValue)"
        case .image:
            let opts = viewModel.imageOptionsState
            currentSettingsText = "\(opts.selectedOutputFormat.displayName), \(opts.selectedResolution.rawValue), \(opts.selectedQuality.rawValue)"
        case .audio:
            let opts = viewModel.audioOptionsState
            currentSettingsText = "\(opts.selectedOutputFormat.displayName), \(opts.selectedOutputEncoder.rawValue), \(opts.selectedOutputBitRate.rawValue)"
        }
        let explained = await SmartPresetAssistant.explainConversionIssue(
            rawIssue: activeIssue,
            mediaKindLabel: targetKind.converterTitle,
            currentSettingsContext: currentSettingsText
        )
        return .result(
            value: explained,
            dialog: IntentDialog(full: "\(explained)", supporting: isWarningOnly ? "Compatibility warning" : "Conversion issue"),
            snippetIntent: ConversionControlSnippetIntent(
                headline: targetKind.converterTitle,
                detail: explained,
                mediaKind: targetChoice,
                badges: [badge],
                tone: isWarningOnly ? .warning : .error
            )
        )
    }
}

// MARK: - 9. Reveal Converted Output Folder or Location

struct RevealOutputFolderIntent: AppIntent {
    static let title: LocalizedStringResource = "Show Output Folder"
    static let description = IntentDescription(
        "Reveals the converted files or selected output folder in Finder on macOS, or reports the output folder location on iPhone and iPad.",
        categoryName: "In-App Control",
        searchKeywords: ["folder", "finder", "output", "where", "saved", "reveal", "open"],
        resultValueName: "Output Folder Path"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Media Type",
        description: "Optional media type (Video, Image, or Audio). Leave empty to use the active tab."
    )
    var mediaKind: MediaKindChoice?

    init() {
        self.mediaKind = nil
    }

    init(mediaKind: MediaKindChoice?) {
        self.mediaKind = mediaKind
    }

    static var parameterSummary: some ParameterSummary {
        Summary("Show \(\.$mediaKind) output folder in MyConverter")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog & ShowsSnippetView {
        guard let session = ActiveConverterSessionRegistry.shared.activeSession else {
            let message = String(localized: "MyConverter is not currently open.")
            return .result(
                value: message,
                dialog: IntentDialog("\(message)"),
                view: SiriConversionSnippetView(
                    title: String(localized: "MyConverter"),
                    subtitle: message,
                    systemImage: "folder"
                )
            )
        }

        let viewModel = session.viewModel
        let targetKind = mediaKind?.mediaKind
            ?? ActiveConverterSessionRegistry.shared.resolveTargetKind(
                in: viewModel,
                activeTab: session.entry.selectedTab
            )
        let snapshot = targetKind.mediaStateSnapshot(in: viewModel)
        let outputDir = targetKind.selectedOutputDirectoryURL(in: viewModel)
        let convertedURLs = snapshot.convertedURLs

        #if os(macOS)
        if !convertedURLs.isEmpty {
            NSWorkspace.shared.activateFileViewerSelecting(convertedURLs)
            let folderName = convertedURLs.first?.deletingLastPathComponent().lastPathComponent ?? "Output"
            let message = String(localized: "Revealed \(convertedURLs.count) converted file(s) in Finder (\(folderName)).")
            return .result(
                value: convertedURLs.first?.deletingLastPathComponent().path(percentEncoded: false) ?? folderName,
                dialog: IntentDialog(full: "\(message)", supporting: "Opened in Finder"),
                view: SiriConversionSnippetView(
                    title: folderName,
                    subtitle: message,
                    systemImage: "folder.fill",
                    tint: targetKind.liquidGlassTint
                )
            )
        } else if let outputDir {
            NSWorkspace.shared.open(outputDir)
            let displayPath = viewModel.abbreviatedOutputDirectoryPath(outputDir)
            let message = String(localized: "Opened output folder: \(displayPath).")
            return .result(
                value: outputDir.path(percentEncoded: false),
                dialog: IntentDialog(full: "\(message)", supporting: "Opened in Finder"),
                view: SiriConversionSnippetView(
                    title: outputDir.lastPathComponent,
                    subtitle: displayPath,
                    systemImage: "folder.fill",
                    tint: targetKind.liquidGlassTint
                )
            )
        }
        #endif

        if let outputDir {
            let displayPath = viewModel.abbreviatedOutputDirectoryPath(outputDir)
            let message = String(localized: "Converted files are saved to \(displayPath).")
            return .result(
                value: displayPath,
                dialog: IntentDialog(full: "\(message)", supporting: "\(displayPath)"),
                view: SiriConversionSnippetView(
                    title: String(localized: "Output Folder"),
                    subtitle: displayPath,
                    systemImage: "folder.fill",
                    tint: targetKind.liquidGlassTint
                )
            )
        }

        let fallbackMessage = String(localized: "No custom output folder is selected; files save alongside their originals or to the default app folder.")
        return .result(
            value: fallbackMessage,
            dialog: IntentDialog("\(fallbackMessage)"),
            view: SiriConversionSnippetView(
                title: String(localized: "Output Folder"),
                subtitle: fallbackMessage,
                systemImage: "folder",
                tint: targetKind.liquidGlassTint
            )
        )
    }
}

// MARK: - 10. On-Device Apple Intelligence Media Advisor (FoundationModels Tool Calling)

struct AskMediaAssistantIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask MyConverter Assistant"
    static let description = IntentDescription(
        "Uses on-device Apple Intelligence with live queue inspection tools to answer questions about your loaded files, codecs, HDR/alpha traits, estimated output sizes, and recommended settings.",
        categoryName: "Media Info",
        searchKeywords: ["ask", "assistant", "ai", "apple intelligence", "codec", "hdr", "size", "recommend", "advice"],
        resultValueName: "Assistant Answer"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Question",
        description: "What you want to ask about the loaded files or conversion settings.",
        requestValueDialog: IntentDialog("What would you like to ask about your files in MyConverter?")
    )
    var question: String

    @Parameter(
        title: "Media Type",
        description: "Optional media type focus (Video, Image, or Audio). Leave empty to use the active tab."
    )
    var mediaKind: MediaKindChoice?

    static var parameterSummary: some ParameterSummary {
        Summary("Ask MyConverter \(\.$question)") {
            \.$mediaKind
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog & ShowsSnippetIntent {
        let answer = await SmartPresetAssistant.askMediaAssistant(
            question: question,
            preferredKind: mediaKind?.mediaKind
        )
        let resolvedKind: MediaKindChoice?
        if let mediaKind {
            resolvedKind = mediaKind
        } else if let session = ActiveConverterSessionRegistry.shared.activeSession {
            let kind = ActiveConverterSessionRegistry.shared.resolveTargetKind(
                in: session.viewModel,
                activeTab: session.entry.selectedTab
            )
            resolvedKind = MediaKindChoice(kind: kind)
        } else {
            resolvedKind = nil
        }

        return .result(
            value: answer,
            dialog: IntentDialog(full: "\(answer)", supporting: "MyConverter Assistant"),
            snippetIntent: ConversionControlSnippetIntent(
                headline: String(localized: "MyConverter Assistant"),
                detail: answer,
                mediaKind: resolvedKind,
                badges: ["Apple Intelligence"]
            )
        )
    }
}
