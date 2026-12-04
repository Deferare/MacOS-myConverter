import AppIntents
import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import Vision

// MARK: - Smart Crop Aspect Ratio AppEnum

nonisolated enum SmartCropAspectRatioChoice: String, AppEnum, Sendable {
    case square1x1
    case landscape16x9
    case portrait9x16
    case classic4x3
    case social4x5

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Aspect Ratio"

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .square1x1: "1:1 (Square)",
        .landscape16x9: "16:9 (Widescreen / YouTube)",
        .portrait9x16: "9:16 (Vertical / Reels / Shorts)",
        .classic4x3: "4:3 (Classic)",
        .social4x5: "4:5 (Instagram Portrait)"
    ]

    var ratio: CGFloat {
        switch self {
        case .square1x1: 1.0
        case .landscape16x9: 16.0 / 9.0
        case .portrait9x16: 9.0 / 16.0
        case .classic4x3: 4.0 / 3.0
        case .social4x5: 4.0 / 5.0
        }
    }
}

// MARK: - 1. On-Device Background Removal (Vision Foreground Instance Mask + CoreImage)

struct RemoveImageBackgroundIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Remove Image Background"
    static let description = IntentDescription(
        "Uses Apple's on-device Vision framework to isolate the foreground subject and remove the background from one or more photos, returning transparent PNG files.",
        categoryName: "Image",
        searchKeywords: ["remove background", "cutout", "transparent", "png", "subject", "isolate", "sticker", "누끼", "배경 제거"],
        resultValueName: "Transparent PNG Files"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Image Files",
        description: "One or more photos or images to remove the background from.",
        supportedContentTypes: [.image, .data, .item]
    )
    var inputFiles: [IntentFile]

    @Parameter(
        title: "Crop to Subject",
        description: "When true, tightly crops the output PNG around the isolated foreground subject.",
        default: false
    )
    var cropToSubject: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Remove background from \(\.$inputFiles)") {
            \.$cropToSubject
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog {
        guard !inputFiles.isEmpty else {
            return .result(value: [], dialog: IntentDialog("No images were provided to remove the background from."))
        }

        progress.totalUnitCount = Int64(inputFiles.count)
        let shouldCrop = cropToSubject
        let outputDir = URL.temporaryDirectory.appending(path: "IntentOutputs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true, attributes: nil)

        var outputs: [IntentFile] = []
        let ciContext = CIContext()

        for (index, file) in inputFiles.enumerated() {
            try Task.checkCancellation()
            let materialized = try SiriVisionHelper.materialize(file, fallbackExtension: "png")
            defer {
                if materialized.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: materialized.url) }
            }

            let outURL: URL? = try SecurityScopedResourceAccess.withAccess(to: materialized.url) {
                guard let cgImage = SiriVisionHelper.loadOrientedCGImage(from: materialized.url, context: ciContext) else {
                    return nil
                }
                let request = VNGenerateForegroundInstanceMaskRequest()
                let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                try handler.perform([request])
                guard let observation = request.results?.first,
                      !observation.allInstances.isEmpty else {
                    return nil
                }
                let maskedBuffer = try observation.generateMaskedImage(
                    ofInstances: observation.allInstances,
                    from: handler,
                    croppedToInstancesExtent: shouldCrop
                )
                let maskedCI = CIImage(cvPixelBuffer: maskedBuffer)
                guard let maskedCG = ciContext.createCGImage(maskedCI, from: maskedCI.extent) else {
                    return nil
                }
                let stem = URL(filePath: file.filename).deletingPathExtension().lastPathComponent
                let safeStem = stem.isEmpty ? "cutout" : stem
                let destURL = outputDir.appending(
                    path: "\(safeStem)_nobg_\(UUID().uuidString.prefix(6)).png",
                    directoryHint: .notDirectory
                )
                guard SiriVisionHelper.writeCGImage(maskedCG, to: destURL, format: .png) else {
                    return nil
                }
                return destURL
            }

            if let outURL {
                let stem = URL(filePath: file.filename).deletingPathExtension().lastPathComponent
                let safeStem = stem.isEmpty ? "cutout" : stem
                var resultFile = IntentFile(fileURL: outURL, filename: "\(safeStem)_nobg.png", type: .png)
                resultFile.removedOnCompletion = true
                outputs.append(resultFile)
            }
            progress.completedUnitCount = Int64(index + 1)
        }

        let message = outputs.isEmpty
            ? String(localized: "Could not isolate a foreground subject in the provided image(s).")
            : String(localized: "Removed background from \(outputs.count) image(s) as transparent PNG.")
        return .result(value: outputs, dialog: IntentDialog("\(message)"))
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension RemoveImageBackgroundIntent: CancellableIntent {}

// MARK: - 2. On-Device OCR Text Extraction from Image or Video Frame (Swift-Native Vision)

struct ExtractTextFromMediaIntent: AppIntent {
    static let title: LocalizedStringResource = "Extract Text from Media"
    static let description = IntentDescription(
        "Reads and extracts visible text (OCR with automatic language detection) from an image, screenshot, or a frame of a video file using Apple's on-device Vision framework.",
        categoryName: "Media Info",
        searchKeywords: ["ocr", "text", "read", "extract", "screenshot", "image", "video", "글자", "텍스트 추출"],
        resultValueName: "Extracted Text"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Media File",
        description: "An image, screenshot, or video file to read text from.",
        supportedContentTypes: [.image, .movie, .video, .audiovisualContent, .data, .item]
    )
    var inputFile: IntentFile

    @Parameter(
        title: "Video Timestamp (Seconds)",
        description: "Optional timestamp in seconds when reading text from a video. Leave empty to inspect near the start."
    )
    var timestampSeconds: Double?

    static var parameterSummary: some ParameterSummary {
        Summary("Extract text from \(\.$inputFile)") {
            \.$timestampSeconds
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog & ShowsSnippetView {
        let materialized = try SiriVisionHelper.materialize(inputFile, fallbackExtension: "png")
        defer {
            if materialized.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: materialized.url) }
        }

        let isVideo = SiriVisionHelper.isVideoFile(inputFile)
        let ciContext = CIContext()
        let cgImage: CGImage? = try await SecurityScopedResourceAccess.withAccess(to: materialized.url) {
            if isVideo {
                let asset = AVURLAsset(url: materialized.url)
                let duration = try await asset.load(.duration)
                let total = CMTimeGetSeconds(duration)
                let safeTotal = (total.isFinite && total > 0) ? total : 0.0
                let targetSec: Double
                if let req = timestampSeconds, req.isFinite, req >= 0 {
                    targetSec = safeTotal > 0 ? min(req, max(0, safeTotal - 0.05)) : req
                } else {
                    targetSec = safeTotal > 1.0 ? min(safeTotal * 0.1, 2.0) : 0.0
                }
                let generator = AVAssetImageGenerator(asset: asset)
                generator.appliesPreferredTrackTransform = true
                let (frame, _) = try await generator.image(at: CMTime(seconds: targetSec, preferredTimescale: 600))
                return frame
            } else {
                return SiriVisionHelper.loadOrientedCGImage(from: materialized.url, context: ciContext)
            }
        }

        guard let cgImage else {
            let message = String(localized: "Could not load an image frame from \(inputFile.filename).")
            return .result(
                value: "",
                dialog: IntentDialog("\(message)"),
                view: SiriConversionSnippetView(
                    title: inputFile.filename,
                    subtitle: message,
                    systemImage: "text.viewfinder",
                    tint: .orange
                )
            )
        }

        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.automaticallyDetectsLanguage = true
        let observations = try await request.perform(on: cgImage)
        let lines = observations.compactMap { $0.topCandidates(1).first?.string }
        let extracted = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)

        if extracted.isEmpty {
            let message = String(localized: "No readable text was found in \(inputFile.filename).")
            return .result(
                value: "",
                dialog: IntentDialog("\(message)"),
                view: SiriConversionSnippetView(
                    title: inputFile.filename,
                    subtitle: message,
                    systemImage: "text.viewfinder"
                )
            )
        }

        let preview = extracted.count > 160 ? String(extracted.prefix(160)) + "…" : extracted
        return .result(
            value: extracted,
            dialog: IntentDialog(full: "\(preview)", supporting: "Extracted \(lines.count) line(s)"),
            view: SiriConversionSnippetView(
                title: inputFile.filename,
                subtitle: preview,
                systemImage: "text.viewfinder",
                tint: .blue,
                badges: ["\(lines.count) lines", "Vision OCR"]
            )
        )
    }
}

// MARK: - 3. AI-Scored Best Video Thumbnail Picker (Vision Aesthetics Scoring)

struct ExtractBestVideoThumbnailIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Pick Best Video Thumbnail"
    static let description = IntentDescription(
        "Samples multiple frames across a video and uses Apple's on-device Vision Image Aesthetics scoring to automatically select and export the sharpest, best-composed thumbnail.",
        categoryName: "Video",
        searchKeywords: ["best thumbnail", "smart thumbnail", "cover", "frame", "aesthetics", "vision", "video", "썸네일"],
        resultValueName: "Best Thumbnail Image"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Video File",
        description: "The video file to analyze for the best thumbnail.",
        supportedContentTypes: [.movie, .video, .audiovisualContent, .data, .item]
    )
    var inputFile: IntentFile

    @Parameter(
        title: "Image Format",
        description: "Output image format for the selected thumbnail (PNG, JPEG, or HEIC).",
        default: .png
    )
    var outputFormat: ThumbnailImageFormatChoice

    static var parameterSummary: some ParameterSummary {
        Summary("Pick best \(\.$outputFormat) thumbnail from \(\.$inputFile)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog {
        let materialized = try SiriVisionHelper.materialize(inputFile, fallbackExtension: "mov")
        defer {
            if materialized.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: materialized.url) }
        }

        let sampleCount = 8
        progress.totalUnitCount = Int64(sampleCount)
        let format = outputFormat
        let stem = URL(filePath: inputFile.filename).deletingPathExtension().lastPathComponent
        let safeStem = stem.isEmpty ? "thumbnail" : stem

        let (bestURL, bestSeconds, bestScore): (URL, Double, Float) = try await SecurityScopedResourceAccess.withAccess(to: materialized.url) {
            let asset = AVURLAsset(url: materialized.url)
            let duration = try await asset.load(.duration)
            let totalSeconds = CMTimeGetSeconds(duration)
            let safeTotal = (totalSeconds.isFinite && totalSeconds > 0.2) ? totalSeconds : 1.0

            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.requestedTimeToleranceBefore = CMTime(seconds: 0.35, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 0.35, preferredTimescale: 600)

            var winningImage: CGImage?
            var winningSeconds: Double = 0
            var winningAdjustedScore: Float = -.greatestFiniteMagnitude
            var winningRawScore: Float = 0

            let aestheticsRequest = CalculateImageAestheticsScoresRequest()
            for idx in 0..<sampleCount {
                try Task.checkCancellation()
                let fraction = 0.08 + (0.84 * Double(idx) / Double(max(sampleCount - 1, 1)))
                let sec = max(0, min(safeTotal * fraction, max(0, safeTotal - 0.05)))
                if let (cgImage, _) = try? await generator.image(at: CMTime(seconds: sec, preferredTimescale: 600)) {
                    let observation = try? await aestheticsRequest.perform(on: cgImage)
                    let raw = observation?.overallScore ?? 0
                    let penalty: Float = (observation?.isUtility == true) ? 1.5 : 0
                    let adjusted = raw - penalty
                    if winningImage == nil || adjusted > winningAdjustedScore {
                        winningImage = cgImage
                        winningSeconds = sec
                        winningAdjustedScore = adjusted
                        winningRawScore = raw
                    }
                }
                progress.completedUnitCount = Int64(idx + 1)
            }

            guard let chosenImage = winningImage else {
                throw SiriVisionHelper.VisionIntentError.noFrameAvailable
            }

            let outputDir = URL.temporaryDirectory.appending(path: "IntentOutputs", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true, attributes: nil)
            let destURL = outputDir.appending(
                path: "\(safeStem)_best_\(UUID().uuidString.prefix(6)).\(format.fileExtension)",
                directoryHint: .notDirectory
            )
            guard SiriVisionHelper.writeCGImage(chosenImage, to: destURL, format: format) else {
                throw SiriVisionHelper.VisionIntentError.encodingFailed
            }
            return (destURL, winningSeconds, winningRawScore)
        }

        var resultFile = IntentFile(
            fileURL: bestURL,
            filename: "\(safeStem)_thumbnail.\(format.fileExtension)",
            type: format.utType
        )
        resultFile.removedOnCompletion = true
        let timeStr = String(format: "%.1fs", bestSeconds)
        let scoreStr = String(format: "%.2f", bestScore)
        return .result(
            value: resultFile,
            dialog: IntentDialog("Selected the best thumbnail at \(timeStr) (aesthetics score \(scoreStr)).")
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension ExtractBestVideoThumbnailIntent: CancellableIntent {}

// MARK: - 4. Subject-Aware Smart Crop (Vision Attention Saliency + CoreImage)

struct SmartCropImageIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Smart Crop Images"
    static let description = IntentDescription(
        "Crops one or more images to a target aspect ratio (1:1, 16:9, 9:16, 4:3, or 4:5) centered automatically around the main visual subject using Apple's on-device Vision saliency detection.",
        categoryName: "Image",
        searchKeywords: ["crop", "aspect ratio", "16:9", "9:16", "1:1", "square", "instagram", "youtube", "smart crop", "자르기"],
        resultValueName: "Cropped Image Files"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Image Files",
        description: "One or more images to crop intelligently around the main subject.",
        supportedContentTypes: [.image, .data, .item]
    )
    var inputFiles: [IntentFile]

    @Parameter(
        title: "Aspect Ratio",
        description: "Target aspect ratio (1:1 Square, 16:9 Widescreen, 9:16 Vertical, 4:3 Classic, or 4:5 Portrait).",
        default: .square1x1
    )
    var aspectRatio: SmartCropAspectRatioChoice

    @Parameter(
        title: "Output Format",
        description: "Output image format (PNG, JPEG, or HEIC).",
        default: .jpeg
    )
    var outputFormat: ThumbnailImageFormatChoice

    static var parameterSummary: some ParameterSummary {
        Summary("Smart crop \(\.$inputFiles) to \(\.$aspectRatio) as \(\.$outputFormat)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog {
        guard !inputFiles.isEmpty else {
            return .result(value: [], dialog: IntentDialog("No images were provided to crop."))
        }

        progress.totalUnitCount = Int64(inputFiles.count)
        let targetRatio = aspectRatio.ratio
        let format = outputFormat
        let outputDir = URL.temporaryDirectory.appending(path: "IntentOutputs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true, attributes: nil)

        var outputs: [IntentFile] = []
        let ciContext = CIContext()
        let saliencyRequest = GenerateAttentionBasedSaliencyImageRequest()

        for (index, file) in inputFiles.enumerated() {
            try Task.checkCancellation()
            let materialized = try SiriVisionHelper.materialize(file, fallbackExtension: "jpg")
            defer {
                if materialized.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: materialized.url) }
            }

            let outURL: URL? = await SecurityScopedResourceAccess.withAccess(to: materialized.url) {
                guard let cgImage = SiriVisionHelper.loadOrientedCGImage(from: materialized.url, context: ciContext) else {
                    return nil
                }
                let width = CGFloat(cgImage.width)
                let height = CGFloat(cgImage.height)
                guard width > 1, height > 1 else { return nil }

                var focusCenter = CGPoint(x: width / 2.0, y: height / 2.0)
                if let saliency = try? await saliencyRequest.perform(on: cgImage),
                   let box = saliency.salientObjects.first?.boundingBox {
                    let salientRect = box.toImageCoordinates(CGSize(width: width, height: height), origin: .upperLeft)
                    focusCenter = CGPoint(x: salientRect.midX, y: salientRect.midY)
                }

                let cropSize: CGSize
                if width / height > targetRatio {
                    cropSize = CGSize(width: height * targetRatio, height: height)
                } else {
                    cropSize = CGSize(width: width, height: width / targetRatio)
                }

                let clampedX = min(max(focusCenter.x - cropSize.width / 2.0, 0), max(0, width - cropSize.width))
                let clampedY = min(max(focusCenter.y - cropSize.height / 2.0, 0), max(0, height - cropSize.height))
                let cropRect = CGRect(
                    x: clampedX.rounded(),
                    y: clampedY.rounded(),
                    width: min(cropSize.width.rounded(), width),
                    height: min(cropSize.height.rounded(), height)
                )

                guard let croppedCG = cgImage.cropping(to: cropRect) else { return nil }
                let stem = URL(filePath: file.filename).deletingPathExtension().lastPathComponent
                let safeStem = stem.isEmpty ? "cropped" : stem
                let destURL = outputDir.appending(
                    path: "\(safeStem)_crop_\(UUID().uuidString.prefix(6)).\(format.fileExtension)",
                    directoryHint: .notDirectory
                )
                guard SiriVisionHelper.writeCGImage(croppedCG, to: destURL, format: format) else { return nil }
                return destURL
            }

            if let outURL {
                let stem = URL(filePath: file.filename).deletingPathExtension().lastPathComponent
                let safeStem = stem.isEmpty ? "cropped" : stem
                var resultFile = IntentFile(
                    fileURL: outURL,
                    filename: "\(safeStem)_cropped.\(format.fileExtension)",
                    type: format.utType
                )
                resultFile.removedOnCompletion = true
                outputs.append(resultFile)
            }
            progress.completedUnitCount = Int64(index + 1)
        }

        let message = String(localized: "Smart-cropped \(outputs.count) image(s).")
        return .result(value: outputs, dialog: IntentDialog("\(message)"))
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension SmartCropImageIntent: CancellableIntent {}

// MARK: - 5. Fast Lossless Video Clip Trimmer (AVFoundation Passthrough Export)

struct TrimVideoClipIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Trim Video Clip"
    static let description = IntentDescription(
        "Trims a video file to a specified start and end time (in seconds) using fast native AVFoundation passthrough export when possible, returning the trimmed video clip.",
        categoryName: "Video",
        searchKeywords: ["trim", "cut", "clip", "slice", "shorten", "segment", "video", "자르기", "구간"],
        resultValueName: "Trimmed Video File"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Video File",
        description: "The video file to trim.",
        supportedContentTypes: [.movie, .video, .audiovisualContent, .data, .item]
    )
    var inputFile: IntentFile

    @Parameter(
        title: "Start Time (Seconds)",
        description: "Start time in seconds (e.g. 0 or 5.0).",
        default: 0.0,
        inclusiveRange: (0.0, 86400.0)
    )
    var startSeconds: Double

    @Parameter(
        title: "End Time (Seconds)",
        description: "End time in seconds (e.g. 15.0). Must be greater than Start Time.",
        inclusiveRange: (0.1, 86400.0)
    )
    var endSeconds: Double

    static var parameterSummary: some ParameterSummary {
        Summary("Trim \(\.$inputFile) from \(\.$startSeconds)s to \(\.$endSeconds)s")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog {
        let materialized = try SiriVisionHelper.materialize(inputFile, fallbackExtension: "mp4")
        defer {
            if materialized.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: materialized.url) }
        }

        progress.totalUnitCount = 100
        let stem = URL(filePath: inputFile.filename).deletingPathExtension().lastPathComponent
        let safeStem = stem.isEmpty ? "clip" : stem

        let (outURL, clampedStart, clampedEnd): (URL, Double, Double) = try await SecurityScopedResourceAccess.withAccess(to: materialized.url) {
            let asset = AVURLAsset(url: materialized.url)
            let duration = try await asset.load(.duration)
            let totalSeconds = CMTimeGetSeconds(duration)
            guard totalSeconds.isFinite, totalSeconds > 0.1 else {
                throw SiriVisionHelper.VisionIntentError.invalidTrimRange
            }

            let safeStart = max(0.0, min(startSeconds, totalSeconds - 0.1))
            let safeEnd = max(safeStart + 0.1, min(endSeconds, totalSeconds))
            let timeRange = CMTimeRange(
                start: CMTime(seconds: safeStart, preferredTimescale: 600),
                end: CMTime(seconds: safeEnd, preferredTimescale: 600)
            )

            let outputDir = URL.temporaryDirectory.appending(path: "IntentOutputs", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true, attributes: nil)
            let destURL = outputDir.appending(
                path: "\(safeStem)_trim_\(UUID().uuidString.prefix(6)).mp4",
                directoryHint: .notDirectory
            )

            if let passthrough = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) {
                passthrough.timeRange = timeRange
                passthrough.shouldOptimizeForNetworkUse = true
                if (try? await passthrough.export(to: destURL, as: .mp4)) != nil {
                    progress.completedUnitCount = 100
                    return (destURL, safeStart, safeEnd)
                }
                try? OutputPathUtilities.removeFileIfExists(at: destURL)
            }

            guard let fallback = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
                throw SiriVisionHelper.VisionIntentError.encodingFailed
            }
            fallback.timeRange = timeRange
            fallback.shouldOptimizeForNetworkUse = true
            try await fallback.export(to: destURL, as: .mp4)
            progress.completedUnitCount = 100
            return (destURL, safeStart, safeEnd)
        }

        var resultFile = IntentFile(fileURL: outURL, filename: "\(safeStem)_trimmed.mp4", type: .mpeg4Movie)
        resultFile.removedOnCompletion = true
        let startStr = String(format: "%.1fs", clampedStart)
        let endStr = String(format: "%.1fs", clampedEnd)
        return .result(
            value: resultFile,
            dialog: IntentDialog("Trimmed \(inputFile.filename) from \(startStr) to \(endStr).")
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension TrimVideoClipIntent: CancellableIntent {}

@available(iOS 27.0, macOS 27.0, *)
extension TrimVideoClipIntent: LongRunningIntent {}

// MARK: - Shared Vision & ImageIO Helpers

private enum SiriVisionHelper {
    nonisolated enum VisionIntentError: LocalizedError {
        case noFrameAvailable
        case encodingFailed
        case invalidTrimRange

        var errorDescription: String? {
            switch self {
            case .noFrameAvailable:
                String(localized: "Could not extract a valid frame from the video.")
            case .encodingFailed:
                String(localized: "Failed to encode the processed media file.")
            case .invalidTrimRange:
                String(localized: "The requested trim range is not valid for this video.")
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
            .appending(path: "vision_src_\(UUID().uuidString).\(ext)", directoryHint: .notDirectory)
        try FileManager.default.createDirectory(
            at: tempURL.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: nil
        )
        try file.data.write(to: tempURL, options: .atomic)
        return (tempURL, true)
    }

    nonisolated static func isVideoFile(_ file: IntentFile) -> Bool {
        if let type = file.type {
            if type.conforms(to: .movie) || type.conforms(to: .video) || type.conforms(to: .audiovisualContent) {
                return true
            }
            if type.conforms(to: .image) {
                return false
            }
        }
        let ext = URL(filePath: file.filename).pathExtension.lowercased()
        let videoExts: Set<String> = ["mp4", "mov", "m4v", "mkv", "webm", "avi", "ts", "m2ts", "flv", "wmv", "ogv", "mxf"]
        return videoExts.contains(ext)
    }

    nonisolated static func loadOrientedCGImage(from url: URL, context: CIContext) -> CGImage? {
        if let ciImage = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]),
           let rendered = context.createCGImage(ciImage, from: ciImage.extent) {
            return rendered
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    nonisolated static func writeCGImage(
        _ cgImage: CGImage,
        to url: URL,
        format: ThumbnailImageFormatChoice
    ) -> Bool {
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL,
            format.utType.identifier as CFString,
            1,
            nil
        ) else {
            return false
        }
        let props: [CFString: Any] = format == .png
            ? [:]
            : [kCGImageDestinationLossyCompressionQuality: 0.92]
        CGImageDestinationAddImage(destination, cgImage, props as CFDictionary)
        return CGImageDestinationFinalize(destination)
    }
}
