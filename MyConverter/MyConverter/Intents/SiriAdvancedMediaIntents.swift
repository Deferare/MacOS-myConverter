import AppIntents
import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 1. Compress Video to Exact Target File Size (MB)

struct CompressVideoToTargetSizeIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Compress Video to Target Size"
    static let description = IntentDescription(
        "Compresses one or more videos to fit under a specific target file size in megabytes (e.g. 10 MB for Discord or 25 MB for email) by automatically calculating the optimal bitrate and resolution.",
        categoryName: "Video",
        searchKeywords: ["compress", "shrink", "size", "mb", "discord", "email", "limit", "video", "mp4"],
        resultValueName: "Compressed Video Files"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Video Files",
        description: "One or more video files to compress.",
        supportedContentTypes: [.movie, .video, .audiovisualContent, .data, .item]
    )
    var inputFiles: [IntentFile]

    @Parameter(
        title: "Target Size (MB)",
        description: "Maximum desired output file size per video in megabytes (e.g. 8, 10, 25, 50).",
        default: 10.0,
        controlStyle: .field,
        inclusiveRange: (1.0, 4096.0)
    )
    var targetSizeMB: Double

    @Parameter(
        title: "Format",
        description: "Output video container format (MP4 or MOV recommended).",
        default: .mp4
    )
    var outputFormat: VideoOutputFormatChoice

    static var parameterSummary: some ParameterSummary {
        Summary("Compress \(\.$inputFiles) under \(\.$targetSizeMB) MB as \(\.$outputFormat)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog {
        guard !inputFiles.isEmpty else {
            return .result(
                value: [],
                dialog: IntentDialog("No video files were provided to compress.")
            )
        }

        let clampedTargetMB = max(1.0, min(targetSizeMB, 4096.0))
        let formatChoice = outputFormat == .gif ? .mp4 : outputFormat
        let formatOption = formatChoice.videoFormatOption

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
            progressTitle: String(localized: "Compressing Video"),
            prefersGPU: true,
            maxConcurrency: maxConcurrency,
            fallbackInputExtension: "mov",
            outputFileExtension: formatOption.fileExtension,
            outputContentType: formatChoice.contentType
        ) { inputURL, outputURL, onProgress in
            let metadata = await FileRowMetadataLoader.loadSourceMetadata(for: inputURL)
            let durationSeconds = max(metadata.durationSeconds ?? 30.0, 1.0)
            let plan = Self.computeTargetBitratePlan(
                targetMB: clampedTargetMB,
                durationSeconds: durationSeconds,
                sourceHeight: metadata.pixelHeight,
                formatOption: formatOption
            )

            let settings = VideoOutputSettings(
                containerFormat: formatOption,
                videoCodecCandidates: plan.videoEncoder.codecCandidates,
                prefersStreamCopy: false,
                useHEVCTag: plan.videoEncoder.usesHEVCCodec,
                resolution: plan.resolution,
                frameRate: nil,
                gifPlaybackSpeed: nil,
                videoQuality: .balanced,
                videoBitRateKbps: plan.videoBitRateKbps,
                audioCodecCandidates: formatOption.supportsAudioTrack ? AudioEncoderOption.aac.codecCandidates : [],
                audioChannels: nil,
                sampleRate: nil,
                audioBitRateKbps: formatOption.supportsAudioTrack ? plan.audioBitRateKbps : nil
            )

            return try await VideoConversionEngine.convert(
                inputURL: inputURL,
                outputURL: outputURL,
                outputSettings: settings,
                inputDurationSeconds: metadata.durationSeconds,
                ffmpegContext: ffmpegContext,
                onProgress: onProgress
            )
        }

        let formattedMB = clampedTargetMB.truncatingRemainder(dividingBy: 1) == 0
            ? "\(Int(clampedTargetMB))"
            : String(format: "%.1f", clampedTargetMB)
        let summary = String(localized: "Compressed \(convertedFiles.count) video(s) to target under \(formattedMB) MB.")
        return .result(
            value: convertedFiles,
            dialog: IntentDialog("\(summary)")
        )
    }

    private struct TargetBitratePlan: Sendable {
        let videoBitRateKbps: Int
        let audioBitRateKbps: Int
        let resolution: (width: Int, height: Int)?
        let videoEncoder: VideoEncoderOption
    }

    private nonisolated static func computeTargetBitratePlan(
        targetMB: Double,
        durationSeconds: Double,
        sourceHeight: Int?,
        formatOption: VideoFormatOption
    ) -> TargetBitratePlan {
        // Reserve ~8% headroom for container/muxing overhead so output stays safely under target.
        let usableBits = targetMB * 1_000_000.0 * 8.0 * 0.92
        let totalKbps = usableBits / (durationSeconds * 1000.0)
        let audioKbps: Int = totalKbps < 700 ? 64 : (totalKbps < 1800 ? 96 : 128)
        let videoKbps = max(250, min(Int((totalKbps - Double(audioKbps)).rounded()), 50_000))

        // Prefer H.265(GPU) for much better compression efficiency at tight bitrates when compatible.
        let videoEncoder: VideoEncoderOption
        if VideoEncoderOption.h265GPU.isCompatible(with: formatOption) {
            videoEncoder = .h265GPU
        } else if VideoEncoderOption.h264GPU.isCompatible(with: formatOption) {
            videoEncoder = .h264GPU
        } else {
            videoEncoder = .auto
        }

        // Automatically downscale if source is much larger than what the target bitrate can cleanly sustain.
        let resolution: (width: Int, height: Int)?
        let height = sourceHeight ?? 1080
        if videoKbps < 650 && height > 480 {
            resolution = (640, 480)
        } else if videoKbps < 1800 && height > 720 {
            resolution = (1280, 720)
        } else if videoKbps < 5000 && height > 1080 {
            resolution = (1920, 1080)
        } else {
            resolution = nil
        }

        return TargetBitratePlan(
            videoBitRateKbps: videoKbps,
            audioBitRateKbps: audioKbps,
            resolution: resolution,
            videoEncoder: videoEncoder
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension CompressVideoToTargetSizeIntent: CancellableIntent {}

@available(iOS 27.0, macOS 27.0, *)
extension CompressVideoToTargetSizeIntent: LongRunningIntent {}

// MARK: - 2. Extract Thumbnail / Still Frame from Video

nonisolated enum ThumbnailImageFormatChoice: String, AppEnum, Sendable {
    case png
    case jpeg
    case heic

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Thumbnail Format"

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .png: "PNG",
        .jpeg: "JPEG",
        .heic: "HEIC"
    ]

    var utType: UTType {
        switch self {
        case .png: .png
        case .jpeg: .jpeg
        case .heic: .heic
        }
    }

    var fileExtension: String {
        switch self {
        case .png: "png"
        case .jpeg: "jpg"
        case .heic: "heic"
        }
    }
}

struct ExtractVideoFrameIntent: AppIntent {
    static let title: LocalizedStringResource = "Extract Video Thumbnail"
    static let description = IntentDescription(
        "Captures a high-resolution still image frame or thumbnail from a video file at a specific timestamp (or automatically near the beginning if no time is specified).",
        categoryName: "Video",
        searchKeywords: ["thumbnail", "frame", "capture", "screenshot", "still", "image", "video", "png", "jpeg"],
        resultValueName: "Extracted Frame Image"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Video File",
        description: "The video file to capture a frame from.",
        supportedContentTypes: [.movie, .video, .audiovisualContent, .data, .item]
    )
    var inputFile: IntentFile

    @Parameter(
        title: "Timestamp (Seconds)",
        description: "Optional time in seconds at which to capture the frame. Leave empty to capture automatically at 10% into the video."
    )
    var timestampSeconds: Double?

    @Parameter(
        title: "Image Format",
        description: "Output image format for the captured frame (PNG, JPEG, or HEIC).",
        default: .png
    )
    var outputFormat: ThumbnailImageFormatChoice

    static var parameterSummary: some ParameterSummary {
        Summary("Extract \(\.$outputFormat) frame from \(\.$inputFile)") {
            \.$timestampSeconds
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog {
        let materialized = try Self.materializeVideo(inputFile)
        defer {
            if materialized.ownsTemporaryFile {
                try? OutputPathUtilities.removeFileIfExists(at: materialized.url)
            }
        }

        let (outputURL, actualSeconds) = try await SecurityScopedResourceAccess.withAccess(to: materialized.url) {
            let asset = AVURLAsset(url: materialized.url)
            let duration = try await asset.load(.duration)
            let totalSeconds = CMTimeGetSeconds(duration)
            let safeTotal = (totalSeconds.isFinite && totalSeconds > 0) ? totalSeconds : 0.0
            let chosenSeconds: Double
            if let requested = timestampSeconds, requested.isFinite, requested >= 0 {
                chosenSeconds = safeTotal > 0 ? min(requested, max(0, safeTotal - 0.05)) : requested
            } else {
                chosenSeconds = safeTotal > 1.0 ? min(safeTotal * 0.1, 3.0) : 0.0
            }

            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.requestedTimeToleranceBefore = CMTime(seconds: 0.25, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 0.25, preferredTimescale: 600)

            let targetTime = CMTime(seconds: chosenSeconds, preferredTimescale: 600)
            let (cgImage, _) = try await generator.image(at: targetTime)

            let outputDir = URL.temporaryDirectory.appending(path: "IntentOutputs", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true, attributes: nil)
            let stem = URL(filePath: inputFile.filename).deletingPathExtension().lastPathComponent
            let safeStem = stem.isEmpty ? "frame" : stem
            let outURL = outputDir.appending(
                path: "\(safeStem)_frame_\(UUID().uuidString.prefix(6)).\(outputFormat.fileExtension)",
                directoryHint: .notDirectory
            )

            guard let destination = CGImageDestinationCreateWithURL(
                outURL as CFURL,
                outputFormat.utType.identifier as CFString,
                1,
                nil
            ) else {
                throw FrameExtractionError.failedToEncodeImage
            }
            let props: [CFString: Any] = outputFormat == .png
                ? [:]
                : [kCGImageDestinationLossyCompressionQuality: 0.92]
            CGImageDestinationAddImage(destination, cgImage, props as CFDictionary)
            guard CGImageDestinationFinalize(destination) else {
                throw FrameExtractionError.failedToEncodeImage
            }
            return (outURL, chosenSeconds)
        }

        let stem = URL(filePath: inputFile.filename).deletingPathExtension().lastPathComponent
        let resultFilename = "\(stem.isEmpty ? "frame" : stem).\(outputFormat.fileExtension)"
        var resultFile = IntentFile(
            fileURL: outputURL,
            filename: resultFilename,
            type: outputFormat.utType
        )
        resultFile.removedOnCompletion = true

        let timeText = String(format: "%.1fs", actualSeconds)
        return .result(
            value: resultFile,
            dialog: IntentDialog("Captured \(outputFormat.rawValue.uppercased()) frame at \(timeText).")
        )
    }

    private nonisolated enum FrameExtractionError: LocalizedError {
        case failedToEncodeImage

        var errorDescription: String? {
            switch self {
            case .failedToEncodeImage:
                String(localized: "Failed to encode the extracted video frame.")
            }
        }
    }

    private nonisolated static func materializeVideo(_ file: IntentFile) throws -> (url: URL, ownsTemporaryFile: Bool) {
        if let fileURL = file.fileURL {
            return (fileURL, false)
        }
        let ext = URL(filePath: file.filename).pathExtension.isEmpty
            ? (file.type?.preferredFilenameExtension ?? "mov")
            : URL(filePath: file.filename).pathExtension
        let tempURL = OutputPathUtilities.workingDirectoryURL()
            .appending(path: "frame_src_\(UUID().uuidString).\(ext)", directoryHint: .notDirectory)
        try FileManager.default.createDirectory(
            at: tempURL.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: nil
        )
        try file.data.write(to: tempURL, options: .atomic)
        return (tempURL, true)
    }
}

// MARK: - 3. Set Output Folder on Open MyConverter Session

struct SetOutputFolderIntent: AppIntent {
    static let title: LocalizedStringResource = "Set Output Folder"
    static let description = IntentDescription(
        "Sets the destination output folder for converted files in the open MyConverter window.",
        categoryName: "In-App Control",
        searchKeywords: ["folder", "destination", "output", "save", "directory", "path"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Folder",
        description: "The destination folder where converted files should be saved.",
        supportedContentTypes: [.folder]
    )
    var folder: IntentFile

    @Parameter(
        title: "Media Type",
        description: "Optional media type (Video, Image, or Audio). Leave empty to apply to the active tab."
    )
    var mediaKind: MediaKindChoice?

    static var parameterSummary: some ParameterSummary {
        Summary("Set \(\.$mediaKind) output folder to \(\.$folder) in MyConverter")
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
                    systemImage: "folder"
                )
            )
        }

        guard let folderURL = folder.fileURL else {
            let message = String(localized: "Could not access the selected folder location.")
            return .result(
                dialog: IntentDialog("\(message)"),
                view: SiriConversionSnippetView(
                    title: String(localized: "Output Folder"),
                    subtitle: message,
                    systemImage: "exclamationmark.triangle.fill",
                    tint: .orange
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
            let message = String(localized: "Cannot change the output folder while a conversion is running.")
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

        viewModel.securityScopeManager.synchronizeOutputDirectoryScope(for: folderURL, kind: targetKind)
        switch targetKind {
        case .video:
            viewModel.videoOptionsState.selectedOutputDirectoryURL = folderURL
        case .image:
            viewModel.imageOptionsState.selectedOutputDirectoryURL = folderURL
        case .audio:
            viewModel.audioOptionsState.selectedOutputDirectoryURL = folderURL
        }

        let displayPath = viewModel.abbreviatedOutputDirectoryPath(folderURL)
        let message = String(localized: "Output folder set to \(displayPath).")
        return .result(
            dialog: IntentDialog(full: "\(message)", supporting: "\(displayPath)"),
            view: SiriConversionSnippetView(
                title: targetKind.converterTitle,
                subtitle: displayPath,
                systemImage: "folder.fill",
                tint: targetKind.liquidGlassTint
            )
        )
    }
}
