import AppIntents
import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia
import Foundation
import ImageIO
import Speech
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Video Speed Preset AppEnum

nonisolated enum VideoPlaybackSpeedChoice: String, AppEnum, Sendable {
    case x0_25
    case x0_5
    case x0_75
    case x1_25
    case x1_5
    case x2_0
    case x3_0
    case x4_0

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Playback Speed"

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .x0_25: "0.25x (Super Slow Motion)",
        .x0_5: "0.5x (Slow Motion)",
        .x0_75: "0.75x (Slightly Slower)",
        .x1_25: "1.25x (Slightly Faster)",
        .x1_5: "1.5x (Fast)",
        .x2_0: "2.0x (Double Speed)",
        .x3_0: "3.0x (3x Fast)",
        .x4_0: "4.0x (4x Timelapse)"
    ]

    var multiplier: Double {
        switch self {
        case .x0_25: 0.25
        case .x0_5: 0.5
        case .x0_75: 0.75
        case .x1_25: 1.25
        case .x1_5: 1.5
        case .x2_0: 2.0
        case .x3_0: 3.0
        case .x4_0: 4.0
        }
    }
}

// MARK: - 1. On-Device Audio/Video Transcription (iOS 26 / macOS 26 SpeechAnalyzer + SpeechTranscriber)

struct TranscribeMediaIntent: AppIntent {
    static let title: LocalizedStringResource = "Transcribe Audio or Video"
    static let description = IntentDescription(
        "Transcribes spoken audio from any audio or video file into text completely on-device using the on-device SpeechAnalyzer and SpeechTranscriber framework.",
        categoryName: "Audio",
        searchKeywords: ["transcribe", "speech", "text", "voice", "memo", "audio", "video", "captions", "받아쓰기", "음성 인식"],
        resultValueName: "Transcript Text"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Media File",
        description: "An audio or video file containing speech to transcribe.",
        supportedContentTypes: [.audio, .movie, .video, .audiovisualContent, .data, .item]
    )
    var inputFile: IntentFile

    @Parameter(
        title: "Language Code",
        description: "Optional BCP-47 locale identifier (such as ko-KR, en-US, ja-JP). Leave empty to use the device's current language."
    )
    var languageCode: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Transcribe \(\.$inputFile)") {
            \.$languageCode
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog & ShowsSnippetView {
        let cues = try await SiriSpeechAndCompositionHelper.transcribeFile(
            inputFile,
            languageCode: languageCode
        )
        let transcript = cues.map(\.text).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)

        if transcript.isEmpty {
            let message = String(localized: "No speech was detected in \(inputFile.filename).")
            return .result(
                value: "",
                dialog: IntentDialog("\(message)"),
                view: SiriConversionSnippetView(
                    title: inputFile.filename,
                    subtitle: message,
                    systemImage: "waveform.badge.mic"
                )
            )
        }

        let preview = transcript.count > 180 ? String(transcript.prefix(180)) + "…" : transcript
        return .result(
            value: transcript,
            dialog: IntentDialog(full: "\(preview)", supporting: "Transcription complete"),
            view: SiriConversionSnippetView(
                title: inputFile.filename,
                subtitle: preview,
                systemImage: "waveform.badge.mic",
                tint: .teal,
                badges: ["SpeechAnalyzer", "\(cues.count) segments"]
            )
        )
    }
}

// MARK: - 2. On-Device SRT Subtitle Generator (SpeechAnalyzer + Timecoded Runs)

struct GenerateVideoSubtitlesIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Generate SRT Subtitles"
    static let description = IntentDescription(
        "Generates a timestamped .srt subtitle file from any video or audio file on-device using the on-device SpeechAnalyzer framework.",
        categoryName: "Video",
        searchKeywords: ["subtitles", "captions", "srt", "transcript", "video", "audio", "자막"],
        resultValueName: "SRT Subtitle File"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Media File",
        description: "A video or audio file to generate .srt subtitles for.",
        supportedContentTypes: [.movie, .video, .audiovisualContent, .audio, .data, .item]
    )
    var inputFile: IntentFile

    @Parameter(
        title: "Language Code",
        description: "Optional BCP-47 locale identifier (such as ko-KR, en-US, ja-JP). Leave empty to use the device's current language."
    )
    var languageCode: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Generate SRT subtitles for \(\.$inputFile)") {
            \.$languageCode
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog {
        progress.totalUnitCount = 100
        let cues = try await SiriSpeechAndCompositionHelper.transcribeFile(
            inputFile,
            languageCode: languageCode
        )
        progress.completedUnitCount = 85

        let srtBody = SiriSpeechAndCompositionHelper.formatSRT(cues: cues)
        let outputDir = URL.temporaryDirectory.appending(path: "IntentOutputs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true, attributes: nil)

        let stem = URL(filePath: inputFile.filename).deletingPathExtension().lastPathComponent
        let safeStem = stem.isEmpty ? "subtitles" : stem
        let outURL = outputDir.appending(
            path: "\(safeStem)_\(UUID().uuidString.prefix(6)).srt",
            directoryHint: .notDirectory
        )
        try srtBody.write(to: outURL, atomically: true, encoding: .utf8)
        progress.completedUnitCount = 100

        var resultFile = IntentFile(
            fileURL: outURL,
            filename: "\(safeStem).srt",
            type: .plainText
        )
        resultFile.removedOnCompletion = true

        let message = cues.isEmpty
            ? String(localized: "Created an empty subtitle file because no speech was detected.")
            : String(localized: "Generated \(cues.count) SRT subtitle cue(s) for \(inputFile.filename).")
        return .result(value: resultFile, dialog: IntentDialog("\(message)"))
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension GenerateVideoSubtitlesIntent: CancellableIntent {}

@available(iOS 27.0, macOS 27.0, *)
extension GenerateVideoSubtitlesIntent: LongRunningIntent {}

// MARK: - 3. Combine Images into Multi-Page PDF (CoreGraphics PDF Context)

struct CombineImagesToPDFIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Combine Images into PDF"
    static let description = IntentDescription(
        "Combines one or more photos or screenshots into a single multi-page PDF document with automatic orientation correction.",
        categoryName: "Image",
        searchKeywords: ["pdf", "combine", "merge", "images", "photos", "screenshots", "document", "PDF 변환"],
        resultValueName: "PDF Document"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Image Files",
        description: "One or more images to combine into a PDF document, in page order.",
        supportedContentTypes: [.image, .data, .item]
    )
    var inputFiles: [IntentFile]

    @Parameter(
        title: "Document Name",
        description: "Optional filename for the generated PDF (without .pdf extension)."
    )
    var documentName: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Combine \(\.$inputFiles) into a PDF") {
            \.$documentName
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog {
        guard !inputFiles.isEmpty else {
            throw SiriSpeechAndCompositionHelper.HelperError.noInputFiles
        }

        progress.totalUnitCount = Int64(inputFiles.count)
        let outputDir = URL.temporaryDirectory.appending(path: "IntentOutputs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true, attributes: nil)

        let rawTitle = documentName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let safeStem = (rawTitle?.isEmpty == false)
            ? rawTitle!
            : (URL(filePath: inputFiles[0].filename).deletingPathExtension().lastPathComponent.isEmpty
                ? "CombinedImages"
                : URL(filePath: inputFiles[0].filename).deletingPathExtension().lastPathComponent)
        let outURL = outputDir.appending(
            path: "\(safeStem)_\(UUID().uuidString.prefix(6)).pdf",
            directoryHint: .notDirectory
        )

        let ciContext = CIContext()
        var pagesWritten = 0
        var defaultBox = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let pdfContext = CGContext(outURL as CFURL, mediaBox: &defaultBox, nil) else {
            throw SiriSpeechAndCompositionHelper.HelperError.exportFailed
        }

        for (index, file) in inputFiles.enumerated() {
            try Task.checkCancellation()
            let materialized = try SiriSpeechAndCompositionHelper.materialize(file, fallbackExtension: "png")
            defer {
                if materialized.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: materialized.url) }
            }

            SecurityScopedResourceAccess.withAccess(to: materialized.url) {
                guard let cgImage = SiriSpeechAndCompositionHelper.loadOrientedCGImage(from: materialized.url, context: ciContext) else {
                    return
                }
                let pageRect = CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height)
                let pageInfo: [CFString: Any] = [
                    kCGPDFContextMediaBox: NSValue.pdfRectData(for: pageRect)
                ]
                pdfContext.beginPDFPage(pageInfo as CFDictionary)
                pdfContext.draw(cgImage, in: pageRect)
                pdfContext.endPDFPage()
                pagesWritten += 1
            }
            progress.completedUnitCount = Int64(index + 1)
        }
        pdfContext.closePDF()

        guard pagesWritten > 0 else {
            try? OutputPathUtilities.removeFileIfExists(at: outURL)
            throw SiriSpeechAndCompositionHelper.HelperError.exportFailed
        }

        var resultFile = IntentFile(fileURL: outURL, filename: "\(safeStem).pdf", type: .pdf)
        resultFile.removedOnCompletion = true
        let message = String(localized: "Combined \(pagesWritten) image(s) into \(safeStem).pdf.")
        return .result(value: resultFile, dialog: IntentDialog("\(message)"))
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension CombineImagesToPDFIntent: CancellableIntent {}

// MARK: - 4. Privacy Metadata Scrubber (Strip GPS & EXIF Metadata from Photos)

struct StripImageMetadataIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Remove Location & EXIF Metadata"
    static let description = IntentDescription(
        "Strips GPS location coordinates, camera EXIF data, and identifying metadata from one or more photos while preserving image orientation and visual quality.",
        categoryName: "Image",
        searchKeywords: ["privacy", "exif", "gps", "location", "metadata", "strip", "clean", "photo", "위치 정보 제거", "메타데이터 삭제"],
        resultValueName: "Cleaned Image Files"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Image Files",
        description: "One or more photos to strip GPS and EXIF metadata from.",
        supportedContentTypes: [.image, .data, .item]
    )
    var inputFiles: [IntentFile]

    @Parameter(
        title: "Output Format",
        description: "Output image format (JPEG, PNG, or HEIC).",
        default: .jpeg
    )
    var outputFormat: ThumbnailImageFormatChoice

    static var parameterSummary: some ParameterSummary {
        Summary("Strip metadata from \(\.$inputFiles) as \(\.$outputFormat)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog {
        guard !inputFiles.isEmpty else {
            return .result(value: [], dialog: IntentDialog("No images were provided to clean."))
        }

        progress.totalUnitCount = Int64(inputFiles.count)
        let format = outputFormat
        let outputDir = URL.temporaryDirectory.appending(path: "IntentOutputs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true, attributes: nil)

        var outputs: [IntentFile] = []
        let ciContext = CIContext()

        for (index, file) in inputFiles.enumerated() {
            try Task.checkCancellation()
            let materialized = try SiriSpeechAndCompositionHelper.materialize(file, fallbackExtension: "jpg")
            defer {
                if materialized.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: materialized.url) }
            }

            let outURL: URL? = SecurityScopedResourceAccess.withAccess(to: materialized.url) {
                // Re-encoding from an oriented CGImage strips all GPS, EXIF, IPTC, and camera maker notes cleanly.
                guard let cgImage = SiriSpeechAndCompositionHelper.loadOrientedCGImage(from: materialized.url, context: ciContext) else {
                    return nil
                }
                let stem = URL(filePath: file.filename).deletingPathExtension().lastPathComponent
                let safeStem = stem.isEmpty ? "photo" : stem
                let destURL = outputDir.appending(
                    path: "\(safeStem)_clean_\(UUID().uuidString.prefix(6)).\(format.fileExtension)",
                    directoryHint: .notDirectory
                )
                guard let destination = CGImageDestinationCreateWithURL(
                    destURL as CFURL,
                    format.utType.identifier as CFString,
                    1,
                    nil
                ) else {
                    return nil
                }
                // Re-encoding from a fresh CGImage already omits all EXIF, GPS, TIFF, and IPTC metadata.
                // Passing null metadata dictionaries to CGImageDestinationAddImage corrupts JPEG/PNG output on macOS 27.
                var props: [CFString: Any] = [:]
                if format != .png {
                    props[kCGImageDestinationLossyCompressionQuality] = 0.94
                }
                CGImageDestinationAddImage(destination, cgImage, props.isEmpty ? nil : (props as CFDictionary))
                return CGImageDestinationFinalize(destination) ? destURL : nil
            }

            if let outURL {
                let stem = URL(filePath: file.filename).deletingPathExtension().lastPathComponent
                let safeStem = stem.isEmpty ? "photo" : stem
                var resultFile = IntentFile(
                    fileURL: outURL,
                    filename: "\(safeStem)_clean.\(format.fileExtension)",
                    type: format.utType
                )
                resultFile.removedOnCompletion = true
                outputs.append(resultFile)
            }
            progress.completedUnitCount = Int64(index + 1)
        }

        let message = String(localized: "Removed GPS and EXIF metadata from \(outputs.count) image(s).")
        return .result(value: outputs, dialog: IntentDialog("\(message)"))
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension StripImageMetadataIntent: CancellableIntent {}

// MARK: - 5. Merge / Concatenate Multiple Video Clips (AVMutableComposition)

struct MergeVideoClipsIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Merge Video Clips"
    static let description = IntentDescription(
        "Combines two or more video clips sequentially in order into a single MP4 video file using native AVFoundation composition.",
        categoryName: "Video",
        searchKeywords: ["merge", "join", "combine", "concatenate", "stitch", "videos", "clips", "합치기", "병합"],
        resultValueName: "Merged Video File"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Video Clips",
        description: "Two or more video clips to join sequentially in order.",
        supportedContentTypes: [.movie, .video, .audiovisualContent, .data, .item]
    )
    var inputFiles: [IntentFile]

    static var parameterSummary: some ParameterSummary {
        Summary("Merge \(\.$inputFiles) into one video")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog {
        guard inputFiles.count >= 2 else {
            throw SiriSpeechAndCompositionHelper.HelperError.needsAtLeastTwoClips
        }

        progress.totalUnitCount = 100
        var tempURLs: [URL] = []
        defer {
            for url in tempURLs { try? OutputPathUtilities.removeFileIfExists(at: url) }
        }

        var sourceURLs: [URL] = []
        for file in inputFiles {
            let mat = try SiriSpeechAndCompositionHelper.materialize(file, fallbackExtension: "mp4")
            sourceURLs.append(mat.url)
            if mat.ownsTemp { tempURLs.append(mat.url) }
        }

        let composition = AVMutableComposition()
        guard let compVideo = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw SiriSpeechAndCompositionHelper.HelperError.exportFailed
        }
        let compAudio = composition.addMutableTrack(
            withMediaType: .audio,
            preferredTrackID: kCMPersistentTrackID_Invalid
        )

        var cursor = CMTime.zero
        var appliedFirstTransform = false
        for url in sourceURLs {
            try Task.checkCancellation()
            try await SecurityScopedResourceAccess.withAccess(to: url) {
                let asset = AVURLAsset(url: url)
                let duration = try await asset.load(.duration)
                guard duration.isValid, CMTimeGetSeconds(duration) > 0 else { return }
                let range = CMTimeRange(start: .zero, duration: duration)

                if let vTrack = try await asset.loadTracks(withMediaType: .video).first {
                    try compVideo.insertTimeRange(range, of: vTrack, at: cursor)
                    if !appliedFirstTransform {
                        compVideo.preferredTransform = try await vTrack.load(.preferredTransform)
                        appliedFirstTransform = true
                    }
                }
                if let aTrack = try await asset.loadTracks(withMediaType: .audio).first,
                   let compAudio {
                    try compAudio.insertTimeRange(range, of: aTrack, at: cursor)
                }
                cursor = CMTimeAdd(cursor, duration)
            }
        }

        guard CMTimeGetSeconds(cursor) > 0 else {
            throw SiriSpeechAndCompositionHelper.HelperError.exportFailed
        }

        progress.completedUnitCount = 30
        let outputDir = URL.temporaryDirectory.appending(path: "IntentOutputs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true, attributes: nil)
        let outURL = outputDir.appending(
            path: "MergedVideo_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        guard let session = AVAssetExportSession(
            asset: composition,
            presetName: AVAssetExportPresetHighestQuality
        ) else {
            throw SiriSpeechAndCompositionHelper.HelperError.exportFailed
        }
        session.shouldOptimizeForNetworkUse = true
        try await session.export(to: outURL, as: .mp4)
        progress.completedUnitCount = 100

        var resultFile = IntentFile(fileURL: outURL, filename: "MergedVideo.mp4", type: .mpeg4Movie)
        resultFile.removedOnCompletion = true
        let message = String(localized: "Merged \(sourceURLs.count) video clips into MergedVideo.mp4.")
        return .result(value: resultFile, dialog: IntentDialog("\(message)"))
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension MergeVideoClipsIntent: CancellableIntent {}

@available(iOS 27.0, macOS 27.0, *)
extension MergeVideoClipsIntent: LongRunningIntent {}

// MARK: - 6. Change Video Playback Speed (Slow-Mo / Fast-Forward / Timelapse)

struct ChangeVideoSpeedIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Change Video Playback Speed"
    static let description = IntentDescription(
        "Speeds up (timelapse / 1.5x–4x) or slows down (0.25x–0.75x slow motion) a video file using native AVFoundation time-scaling and returns the exported MP4.",
        categoryName: "Video",
        searchKeywords: ["speed", "slow motion", "fast forward", "timelapse", "2x", "0.5x", "배속", "슬로우 모션"],
        resultValueName: "Speed-Adjusted Video File"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Video File",
        description: "The video file whose playback speed should be adjusted.",
        supportedContentTypes: [.movie, .video, .audiovisualContent, .data, .item]
    )
    var inputFile: IntentFile

    @Parameter(
        title: "Playback Speed",
        description: "Target playback speed multiplier (0.25x slow motion to 4.0x timelapse).",
        default: .x2_0
    )
    var speed: VideoPlaybackSpeedChoice

    static var parameterSummary: some ParameterSummary {
        Summary("Change speed of \(\.$inputFile) to \(\.$speed)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog {
        let materialized = try SiriSpeechAndCompositionHelper.materialize(inputFile, fallbackExtension: "mp4")
        defer {
            if materialized.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: materialized.url) }
        }

        progress.totalUnitCount = 100
        let multiplier = speed.multiplier
        let stem = URL(filePath: inputFile.filename).deletingPathExtension().lastPathComponent
        let safeStem = stem.isEmpty ? "video" : stem

        let outURL: URL = try await SecurityScopedResourceAccess.withAccess(to: materialized.url) {
            let asset = AVURLAsset(url: materialized.url)
            let duration = try await asset.load(.duration)
            let totalSeconds = CMTimeGetSeconds(duration)
            guard totalSeconds.isFinite, totalSeconds > 0.05 else {
                throw SiriSpeechAndCompositionHelper.HelperError.exportFailed
            }

            let composition = AVMutableComposition()
            let fullRange = CMTimeRange(start: .zero, duration: duration)

            if let vTrack = try await asset.loadTracks(withMediaType: .video).first,
               let compVideo = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) {
                try compVideo.insertTimeRange(fullRange, of: vTrack, at: .zero)
                compVideo.preferredTransform = try await vTrack.load(.preferredTransform)
            }
            if let aTrack = try await asset.loadTracks(withMediaType: .audio).first,
               let compAudio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                try compAudio.insertTimeRange(fullRange, of: aTrack, at: .zero)
            }

            let scaledDuration = CMTimeMultiplyByFloat64(duration, multiplier: 1.0 / multiplier)
            composition.scaleTimeRange(fullRange, toDuration: scaledDuration)

            let outputDir = URL.temporaryDirectory.appending(path: "IntentOutputs", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true, attributes: nil)
            let destURL = outputDir.appending(
                path: "\(safeStem)_\(speed.rawValue)_\(UUID().uuidString.prefix(6)).mp4",
                directoryHint: .notDirectory
            )

            guard let session = AVAssetExportSession(
                asset: composition,
                presetName: AVAssetExportPresetHighestQuality
            ) else {
                throw SiriSpeechAndCompositionHelper.HelperError.exportFailed
            }
            session.shouldOptimizeForNetworkUse = true
            try await session.export(to: destURL, as: .mp4)
            progress.completedUnitCount = 100
            return destURL
        }

        let speedTag = String(format: "%.2gx", multiplier)
        var resultFile = IntentFile(fileURL: outURL, filename: "\(safeStem)_\(speedTag).mp4", type: .mpeg4Movie)
        resultFile.removedOnCompletion = true
        let message = String(localized: "Adjusted \(inputFile.filename) playback speed to \(speedTag).")
        return .result(value: resultFile, dialog: IntentDialog("\(message)"))
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension ChangeVideoSpeedIntent: CancellableIntent {}

@available(iOS 27.0, macOS 27.0, *)
extension ChangeVideoSpeedIntent: LongRunningIntent {}

// MARK: - Shared Helpers for Speech, PDF & Composition

private enum SiriSpeechAndCompositionHelper {
    struct TranscriptCue: Sendable {
        let startSeconds: Double
        let endSeconds: Double
        let text: String
    }

    nonisolated enum HelperError: LocalizedError {
        case noInputFiles
        case needsAtLeastTwoClips
        case unsupportedSpeechLocale
        case exportFailed

        var errorDescription: String? {
            switch self {
            case .noInputFiles:
                String(localized: "No media files were provided.")
            case .needsAtLeastTwoClips:
                String(localized: "Provide at least two video clips to merge.")
            case .unsupportedSpeechLocale:
                String(localized: "On-device speech transcription is not available for the requested language on this device.")
            case .exportFailed:
                String(localized: "Failed to export the processed media file.")
            }
        }
    }

    nonisolated static func materialize(
        _ file: IntentFile,
        fallbackExtension: String
    ) throws -> (url: URL, ownsTemp: Bool) {
        if let fileURL = file.fileURL {
            return (fileURL, false)
        }
        let ext = URL(filePath: file.filename).pathExtension.isEmpty
            ? (file.type?.preferredFilenameExtension ?? fallbackExtension)
            : URL(filePath: file.filename).pathExtension
        let tempURL = OutputPathUtilities.workingDirectoryURL()
            .appending(path: "speech_src_\(UUID().uuidString).\(ext)", directoryHint: .notDirectory)
        try FileManager.default.createDirectory(
            at: tempURL.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: nil
        )
        try file.data.write(to: tempURL, options: .atomic)
        return (tempURL, true)
    }

    nonisolated static func loadOrientedCGImage(from url: URL, context: CIContext) -> CGImage? {
        if let ciImage = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]),
           let rendered = context.createCGImage(ciImage, from: ciImage.extent) {
            return rendered
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    nonisolated static func transcribeFile(
        _ inputFile: IntentFile,
        languageCode: String?
    ) async throws -> [TranscriptCue] {
        let materialized = try materialize(inputFile, fallbackExtension: "m4a")
        defer {
            if materialized.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: materialized.url) }
        }

        let requestedLocale: Locale
        if let code = languageCode?.trimmingCharacters(in: .whitespacesAndNewlines), !code.isEmpty {
            requestedLocale = Locale(identifier: code)
        } else {
            requestedLocale = Locale.current
        }

        let resolvedLocale: Locale?
        if let matched = await SpeechTranscriber.supportedLocale(equivalentTo: requestedLocale) {
            resolvedLocale = matched
        } else {
            resolvedLocale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US"))
        }
        guard let supportedLocale = resolvedLocale else {
            throw HelperError.unsupportedSpeechLocale
        }

        // Open directly as AVAudioFile if supported; otherwise extract a lightweight M4A audio track first.
        var extractedTempAudioURL: URL?
        defer {
            if let extractedTempAudioURL {
                try? OutputPathUtilities.removeFileIfExists(at: extractedTempAudioURL)
            }
        }

        let readableAudioURL: URL = try await SecurityScopedResourceAccess.withAccess(to: materialized.url) {
            if (try? AVAudioFile(forReading: materialized.url)) != nil {
                return materialized.url
            }
            let tempOut = OutputPathUtilities.workingDirectoryURL()
                .appending(path: "speech_audio_\(UUID().uuidString).m4a", directoryHint: .notDirectory)
            try FileManager.default.createDirectory(
                at: tempOut.deletingLastPathComponent(),
                withIntermediateDirectories: true,
                attributes: nil
            )
            let settings = AudioOutputSettings(
                containerFormat: AudioOutputFormatChoice.m4a.audioFormatOption,
                audioCodecCandidates: [],
                prefersStreamCopy: false,
                audioChannels: 1,
                sampleRate: 16_000,
                audioBitRateKbps: 96
            )
            let ffmpegContext = VideoConversionEngine.makeFFmpegExecutionContext()
            _ = try await VideoConversionEngine.convertAudio(
                inputURL: materialized.url,
                outputURL: tempOut,
                outputSettings: settings,
                inputDurationSeconds: nil,
                ffmpegContext: ffmpegContext,
                onProgress: { _ in }
            )
            extractedTempAudioURL = tempOut
            return tempOut
        }

        return try await SecurityScopedResourceAccess.withAccess(to: readableAudioURL) {
            let transcriber = SpeechTranscriber(
                locale: supportedLocale,
                transcriptionOptions: [],
                reportingOptions: [],
                attributeOptions: [.audioTimeRange]
            )
            let analyzer = SpeechAnalyzer(modules: [transcriber])
            let audioFile = try AVAudioFile(forReading: readableAudioURL)

            async let collectedCues: [TranscriptCue] = {
                var cues: [TranscriptCue] = []
                for try await result in transcriber.results {
                    let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { continue }
                    let start = max(0, CMTimeGetSeconds(result.range.start))
                    let end = max(start + 0.2, CMTimeGetSeconds(result.range.end))
                    cues.append(TranscriptCue(startSeconds: start, endSeconds: end, text: text))
                }
                return cues
            }()

            let lastTime = try await analyzer.analyzeSequence(from: audioFile)
            if let lastTime {
                try await analyzer.finalizeAndFinish(through: lastTime)
            } else {
                await analyzer.cancelAndFinishNow()
            }
            return try await collectedCues
        }
    }

    nonisolated static func formatSRT(cues: [TranscriptCue]) -> String {
        cues.enumerated().map { idx, cue in
            "\(idx + 1)\n\(formatSRTTimestamp(cue.startSeconds)) --> \(formatSRTTimestamp(cue.endSeconds))\n\(cue.text)"
        }.joined(separator: "\n\n")
    }

    private nonisolated static func formatSRTTimestamp(_ seconds: Double) -> String {
        let clamped = max(0, seconds)
        let totalMillis = Int((clamped * 1000.0).rounded())
        let millis = totalMillis % 1000
        let totalSecs = totalMillis / 1000
        let secs = totalSecs % 60
        let mins = (totalSecs / 60) % 60
        let hours = totalSecs / 3600
        return String(format: "%02d:%02d:%02d,%03d", hours, mins, secs, millis)
    }
}

private extension NSValue {
    nonisolated static func pdfRectData(for rect: CGRect) -> Data {
        var mutableRect = rect
        return Data(bytes: &mutableRect, count: MemoryLayout<CGRect>.size)
    }
}
