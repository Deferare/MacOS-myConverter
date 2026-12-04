import AppIntents
import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 1. Out-of-App One-Shot Preset Converter (Files / Photos / Cross-App Sharing)

struct ConvertFilesWithPresetIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Convert Files with Preset"
    static let description = IntentDescription(
        "Applies a curated real-world conversion preset (Discord Compact, YouTube 1080p, Apple HEVC, Animated GIF, Web WebP, Transparent PNG, Podcast Voice, or Lossless FLAC) directly to one or more files and returns the converted files.",
        categoryName: "Media Conversion",
        searchKeywords: ["preset", "discord", "youtube", "apple", "hevc", "gif", "web", "webp", "podcast", "lossless", "convert"],
        resultValueName: "Converted Media Files"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Media Files",
        description: "One or more video, image, or audio files to convert with the chosen preset.",
        supportedContentTypes: [.movie, .video, .audiovisualContent, .image, .audio, .data, .item]
    )
    var inputFiles: [IntentFile]

    @Parameter(
        title: "Preset",
        description: "The real-world conversion preset to apply to the files."
    )
    var preset: ConversionUseCasePreset

    static var parameterSummary: some ParameterSummary {
        Summary("Convert \(\.$inputFiles) using \(\.$preset) preset")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog {
        guard !inputFiles.isEmpty else {
            return .result(value: [], dialog: IntentDialog("No files were provided to convert."))
        }

        #if os(macOS)
        let isMacOS = true
        #else
        let isMacOS = false
        #endif

        let convertedFiles: [IntentFile]
        switch preset {
        case .discordCompact, .youtubeHighQuality, .appleHEVC, .smoothGIF:
            let formatChoice: VideoOutputFormatChoice = (preset == .smoothGIF) ? .gif : .mp4
            let formatOption = formatChoice.videoFormatOption
            let encoder: VideoEncoderOption = switch preset {
            case .youtubeHighQuality: .h264GPU
            case .appleHEVC: .h265GPU
            default: .auto
            }
            let resolution: (width: Int, height: Int)? = switch preset {
            case .discordCompact, .smoothGIF: (1280, 720)
            case .youtubeHighQuality: (1920, 1080)
            default: nil
            }
            let quality: VideoQualityPreset = switch preset {
            case .discordCompact: .compact
            case .youtubeHighQuality, .appleHEVC: .high
            default: .balanced
            }
            let settings = VideoOutputSettings(
                containerFormat: formatOption,
                videoCodecCandidates: encoder.codecCandidates,
                prefersStreamCopy: false,
                useHEVCTag: encoder.usesHEVCCodec,
                resolution: resolution,
                frameRate: preset == .smoothGIF ? 15 : nil,
                gifPlaybackSpeed: preset == .smoothGIF ? 1.5 : nil,
                videoQuality: quality,
                videoBitRateKbps: nil,
                audioCodecCandidates: [],
                audioChannels: nil,
                sampleRate: nil,
                audioBitRateKbps: nil
            )
            let workload: HardwareCapabilitySupport.VideoBatchWorkload = (preset == .smoothGIF)
                ? .gifPalette
                : .hardwareEncoded
            let maxConcurrency = HardwareCapabilitySupport.recommendedVideoBatchConcurrency(
                isMacOS: isMacOS,
                workload: workload
            )
            let ffmpegContext = VideoConversionEngine.makeFFmpegExecutionContext()
            convertedFiles = try await performBatchConversion(
                files: inputFiles,
                progressTitle: String(localized: "Applying Preset"),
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

        case .webImageWebP, .transparentPNG:
            let formatChoice: ImageOutputFormatChoice = (preset == .webImageWebP) ? .webp : .png
            let formatOption = formatChoice.imageFormatOption
            let usesAnimatedFFmpeg = !ImageConversionEngine.canEncodeWithImageIO(formatOption)
            let maxConcurrency = HardwareCapabilitySupport.recommendedImageBatchConcurrency(
                isMacOS: isMacOS,
                usesAnimatedFFmpeg: usesAnimatedFFmpeg
            )
            let ffmpegContext = ImageConversionEngine.makeFFmpegExecutionContext()
            convertedFiles = try await performBatchConversion(
                files: inputFiles,
                progressTitle: String(localized: "Applying Preset"),
                prefersGPU: true,
                maxConcurrency: maxConcurrency,
                fallbackInputExtension: "png",
                outputFileExtension: formatOption.fileExtension,
                outputContentType: formatChoice.contentType
            ) { inputURL, outputURL, onProgress in
                let capabilities = await ImageConversionEngine.sourceCapabilities(for: inputURL)
                let settings = ImageOutputSettings(
                    containerFormat: formatOption,
                    resolution: nil,
                    compressionQuality: formatOption.supportsCompressionQuality ? 0.90 : nil,
                    pngCompressionLevel: formatOption.supportsPNGCompressionLevel ? 9 : nil,
                    preserveAnimation: formatOption.supportsAnimation,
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

        case .podcastVoice, .losslessAudio:
            let formatChoice: AudioOutputFormatChoice = (preset == .podcastVoice) ? .mp3 : .flac
            let formatOption = formatChoice.audioFormatOption
            let settings = AudioOutputSettings(
                containerFormat: formatOption,
                audioCodecCandidates: [],
                prefersStreamCopy: false,
                audioChannels: preset == .podcastVoice ? 1 : nil,
                sampleRate: nil,
                audioBitRateKbps: preset == .podcastVoice ? 128 : nil
            )
            #if os(macOS)
            let supportsParallelNativeAudio = false
            #else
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
            convertedFiles = try await performBatchConversion(
                files: inputFiles,
                progressTitle: String(localized: "Applying Preset"),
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
        }

        let message = String(localized: "Converted \(convertedFiles.count) file(s) using the selected preset.")
        return .result(value: convertedFiles, dialog: IntentDialog("\(message)"))
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension ConvertFilesWithPresetIntent: CancellableIntent {}

@available(iOS 27.0, macOS 27.0, *)
extension ConvertFilesWithPresetIntent: LongRunningIntent {}

// MARK: - 2. Mixed-Media Batch Converter (Auto-Routes Videos, Images, and Audio)

struct ConvertMixedMediaBatchIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Convert Mixed Media Batch"
    static let description = IntentDescription(
        "Automatically separates a mixed batch of videos, images, and audio files by media type and converts each group to its target format in a single operation.",
        categoryName: "Media Conversion",
        searchKeywords: ["batch", "mixed", "all", "convert", "video", "image", "audio", "folder", "multiple"],
        resultValueName: "Converted Media Files"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Media Files",
        description: "A mixed collection of video, image, and/or audio files to convert.",
        supportedContentTypes: [.movie, .video, .audiovisualContent, .image, .audio, .data, .item]
    )
    var inputFiles: [IntentFile]

    @Parameter(
        title: "Video Format",
        description: "Target format for any video files in the batch.",
        default: .mp4
    )
    var videoFormat: VideoOutputFormatChoice

    @Parameter(
        title: "Image Format",
        description: "Target format for any image files in the batch.",
        default: .webp
    )
    var imageFormat: ImageOutputFormatChoice

    @Parameter(
        title: "Audio Format",
        description: "Target format for any audio files in the batch.",
        default: .m4a
    )
    var audioFormat: AudioOutputFormatChoice

    static var parameterSummary: some ParameterSummary {
        Summary("Convert mixed batch \(\.$inputFiles)") {
            \.$videoFormat
            \.$imageFormat
            \.$audioFormat
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog {
        guard !inputFiles.isEmpty else {
            return .result(value: [], dialog: IntentDialog("No media files were provided."))
        }

        var videoFiles: [IntentFile] = []
        var imageFiles: [IntentFile] = []
        var audioFiles: [IntentFile] = []

        for file in inputFiles {
            switch Self.classify(file) {
            case .video: videoFiles.append(file)
            case .image: imageFiles.append(file)
            case .audio: audioFiles.append(file)
            }
        }

        #if os(macOS)
        let isMacOS = true
        #else
        let isMacOS = false
        #endif

        var allOutputs: [IntentFile] = []

        if !videoFiles.isEmpty {
            let formatOption = videoFormat.videoFormatOption
            let settings = VideoOutputSettings(
                containerFormat: formatOption,
                videoCodecCandidates: [],
                prefersStreamCopy: !formatOption.usesGIFPalettePipeline,
                useHEVCTag: false,
                resolution: nil,
                frameRate: nil,
                gifPlaybackSpeed: formatOption.usesGIFPalettePipeline ? 1.5 : nil,
                videoQuality: .high,
                videoBitRateKbps: nil,
                audioCodecCandidates: [],
                audioChannels: nil,
                sampleRate: nil,
                audioBitRateKbps: nil
            )
            let maxConcurrency = HardwareCapabilitySupport.recommendedVideoBatchConcurrency(
                isMacOS: isMacOS,
                workload: formatOption.usesGIFPalettePipeline ? .gifPalette : .hardwareEncoded
            )
            let ffmpegContext = VideoConversionEngine.makeFFmpegExecutionContext()
            let videos = try await performBatchConversion(
                files: videoFiles,
                progressTitle: String(localized: "Converting Videos"),
                prefersGPU: true,
                maxConcurrency: maxConcurrency,
                fallbackInputExtension: "mov",
                outputFileExtension: formatOption.fileExtension,
                outputContentType: videoFormat.contentType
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
            allOutputs.append(contentsOf: videos)
        }

        if !imageFiles.isEmpty {
            let formatOption = imageFormat.imageFormatOption
            let usesAnimatedFFmpeg = !ImageConversionEngine.canEncodeWithImageIO(formatOption)
            let maxConcurrency = HardwareCapabilitySupport.recommendedImageBatchConcurrency(
                isMacOS: isMacOS,
                usesAnimatedFFmpeg: usesAnimatedFFmpeg
            )
            let ffmpegContext = ImageConversionEngine.makeFFmpegExecutionContext()
            let images = try await performBatchConversion(
                files: imageFiles,
                progressTitle: String(localized: "Converting Images"),
                prefersGPU: true,
                maxConcurrency: maxConcurrency,
                fallbackInputExtension: "png",
                outputFileExtension: formatOption.fileExtension,
                outputContentType: imageFormat.contentType
            ) { inputURL, outputURL, onProgress in
                let capabilities = await ImageConversionEngine.sourceCapabilities(for: inputURL)
                let settings = ImageOutputSettings(
                    containerFormat: formatOption,
                    resolution: nil,
                    compressionQuality: formatOption.supportsCompressionQuality ? 0.90 : nil,
                    pngCompressionLevel: nil,
                    preserveAnimation: formatOption.supportsAnimation,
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
            allOutputs.append(contentsOf: images)
        }

        if !audioFiles.isEmpty {
            let formatOption = audioFormat.audioFormatOption
            let settings = AudioOutputSettings(
                containerFormat: formatOption,
                audioCodecCandidates: [],
                prefersStreamCopy: true,
                audioChannels: nil,
                sampleRate: nil,
                audioBitRateKbps: nil
            )
            #if os(macOS)
            let supportsParallelNativeAudio = false
            #else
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
            let audios = try await performBatchConversion(
                files: audioFiles,
                progressTitle: String(localized: "Converting Audio"),
                prefersGPU: false,
                maxConcurrency: maxConcurrency,
                fallbackInputExtension: "m4a",
                outputFileExtension: formatOption.fileExtension,
                outputContentType: audioFormat.contentType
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
            allOutputs.append(contentsOf: audios)
        }

        var breakdown: [String] = []
        if !videoFiles.isEmpty { breakdown.append("\(videoFiles.count) video(s)") }
        if !imageFiles.isEmpty { breakdown.append("\(imageFiles.count) image(s)") }
        if !audioFiles.isEmpty { breakdown.append("\(audioFiles.count) audio file(s)") }
        let message = String(localized: "Converted \(allOutputs.count) file(s): \(breakdown.joined(separator: ", ")).")
        return .result(value: allOutputs, dialog: IntentDialog("\(message)"))
    }

    private enum Bucket {
        case video, image, audio
    }

    private nonisolated static func classify(_ file: IntentFile) -> Bucket {
        if let type = file.type {
            if type.conforms(to: .image) && !type.conforms(to: .gif) { return .image }
            if type.conforms(to: .movie) || type.conforms(to: .video) || type.conforms(to: .audiovisualContent) { return .video }
            if type.conforms(to: .audio) { return .audio }
            if type.conforms(to: .image) { return .image }
        }
        let ext = URL(filePath: file.filename).pathExtension.lowercased()
        let imageExts: Set<String> = ["png", "jpg", "jpeg", "webp", "heic", "heif", "avif", "tiff", "tif", "bmp"]
        let audioExts: Set<String> = ["mp3", "m4a", "wav", "flac", "aac", "ogg", "opus", "aiff", "caf"]
        if imageExts.contains(ext) { return .image }
        if audioExts.contains(ext) { return .audio }
        return .video
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension ConvertMixedMediaBatchIntent: CancellableIntent {}

@available(iOS 27.0, macOS 27.0, *)
extension ConvertMixedMediaBatchIntent: LongRunningIntent {}

// MARK: - 3. Extract Multiple Evenly Spaced Video Frames / Storyboard Thumbnails

struct ExtractMultipleVideoFramesIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Extract Multiple Video Frames"
    static let description = IntentDescription(
        "Captures multiple evenly spaced still image frames (2 to 12 frames) across a video file as PNG, JPEG, or HEIC images—ideal for choosing thumbnails or creating a storyboard.",
        categoryName: "Video",
        searchKeywords: ["frames", "thumbnails", "storyboard", "snapshots", "capture", "images", "video"],
        resultValueName: "Extracted Frame Images"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Video File",
        description: "The video file to extract frames from.",
        supportedContentTypes: [.movie, .video, .audiovisualContent, .data, .item]
    )
    var inputFile: IntentFile

    @Parameter(
        title: "Frame Count",
        description: "Number of evenly spaced frames to capture (between 2 and 12).",
        default: 4,
        inclusiveRange: (2, 12)
    )
    var frameCount: Int

    @Parameter(
        title: "Image Format",
        description: "Output image format for the captured frames (PNG, JPEG, or HEIC).",
        default: .png
    )
    var outputFormat: ThumbnailImageFormatChoice

    static var parameterSummary: some ParameterSummary {
        Summary("Extract \(\.$frameCount) \(\.$outputFormat) frames from \(\.$inputFile)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog {
        let clampedCount = max(2, min(frameCount, 12))
        let materialized: (url: URL, ownsTemp: Bool)
        if let fileURL = inputFile.fileURL {
            materialized = (fileURL, false)
        } else {
            let ext = URL(filePath: inputFile.filename).pathExtension.isEmpty
                ? (inputFile.type?.preferredFilenameExtension ?? "mov")
                : URL(filePath: inputFile.filename).pathExtension
            let tempURL = OutputPathUtilities.workingDirectoryURL()
                .appending(path: "multiframe_src_\(UUID().uuidString).\(ext)", directoryHint: .notDirectory)
            try FileManager.default.createDirectory(
                at: tempURL.deletingLastPathComponent(),
                withIntermediateDirectories: true,
                attributes: nil
            )
            try inputFile.data.write(to: tempURL, options: .atomic)
            materialized = (tempURL, true)
        }
        defer {
            if materialized.ownsTemp {
                try? OutputPathUtilities.removeFileIfExists(at: materialized.url)
            }
        }

        progress.totalUnitCount = Int64(clampedCount)
        let format = outputFormat
        let stem = URL(filePath: inputFile.filename).deletingPathExtension().lastPathComponent
        let safeStem = stem.isEmpty ? "frame" : stem

        let outputFiles: [IntentFile] = try await SecurityScopedResourceAccess.withAccess(to: materialized.url) {
            let asset = AVURLAsset(url: materialized.url)
            let duration = try await asset.load(.duration)
            let totalSeconds = CMTimeGetSeconds(duration)
            let safeTotal = (totalSeconds.isFinite && totalSeconds > 0.2) ? totalSeconds : 1.0

            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.requestedTimeToleranceBefore = CMTime(seconds: 0.3, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 0.3, preferredTimescale: 600)

            let outputDir = URL.temporaryDirectory.appending(path: "IntentOutputs", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true, attributes: nil)

            var results: [IntentFile] = []
            for idx in 0..<clampedCount {
                try Task.checkCancellation()
                let fraction = Double(idx + 1) / Double(clampedCount + 1)
                let seconds = max(0, min(safeTotal * fraction, max(0, safeTotal - 0.05)))
                let targetTime = CMTime(seconds: seconds, preferredTimescale: 600)
                let (cgImage, _) = try await generator.image(at: targetTime)

                let outURL = outputDir.appending(
                    path: "\(safeStem)_frame\(idx + 1)_\(UUID().uuidString.prefix(5)).\(format.fileExtension)",
                    directoryHint: .notDirectory
                )
                guard let destination = CGImageDestinationCreateWithURL(
                    outURL as CFURL,
                    format.utType.identifier as CFString,
                    1,
                    nil
                ) else {
                    continue
                }
                let props: [CFString: Any] = format == .png
                    ? [:]
                    : [kCGImageDestinationLossyCompressionQuality: 0.92]
                CGImageDestinationAddImage(destination, cgImage, props as CFDictionary)
                if CGImageDestinationFinalize(destination) {
                    var file = IntentFile(
                        fileURL: outURL,
                        filename: "\(safeStem)_frame\(idx + 1).\(format.fileExtension)",
                        type: format.utType
                    )
                    file.removedOnCompletion = true
                    results.append(file)
                }
                progress.completedUnitCount = Int64(idx + 1)
            }
            return results
        }

        let message = String(localized: "Extracted \(outputFiles.count) \(format.rawValue.uppercased()) frames from \(inputFile.filename).")
        return .result(value: outputFiles, dialog: IntentDialog("\(message)"))
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension ExtractMultipleVideoFramesIntent: CancellableIntent {}

// MARK: - 4. Batch Media Inspection Summary (Total Size, Duration, HDR/4K/Codec Breakdown)

struct InspectMediaBatchSummaryIntent: AppIntent {
    static let title: LocalizedStringResource = "Inspect Media Batch Summary"
    static let description = IntentDescription(
        "Inspects multiple video, image, or audio files at once and reports total file count, combined file size, combined duration, and counts of 4K, HDR, animated, or alpha files.",
        categoryName: "Media Info",
        searchKeywords: ["inspect", "batch", "total", "duration", "size", "storage", "hdr", "4k", "summary"],
        resultValueName: "Batch Inspection Summary"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Media Files",
        description: "One or more video, image, or audio files to analyze together.",
        supportedContentTypes: [.movie, .video, .audiovisualContent, .image, .audio, .data, .item]
    )
    var inputFiles: [IntentFile]

    static var parameterSummary: some ParameterSummary {
        Summary("Inspect batch summary for \(\.$inputFiles)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog & ShowsSnippetView {
        guard !inputFiles.isEmpty else {
            let message = String(localized: "No media files were provided to inspect.")
            return .result(
                value: message,
                dialog: IntentDialog("\(message)"),
                view: SiriConversionSnippetView(
                    title: String(localized: "Batch Summary"),
                    subtitle: message,
                    systemImage: "doc.text.magnifyingglass"
                )
            )
        }

        var tempURLs: [URL] = []
        defer {
            for url in tempURLs {
                try? OutputPathUtilities.removeFileIfExists(at: url)
            }
        }

        var urls: [URL] = []
        for file in inputFiles {
            if let fileURL = file.fileURL {
                urls.append(fileURL)
            } else {
                let ext = URL(filePath: file.filename).pathExtension.isEmpty
                    ? (file.type?.preferredFilenameExtension ?? "bin")
                    : URL(filePath: file.filename).pathExtension
                let tempURL = OutputPathUtilities.workingDirectoryURL()
                    .appending(path: "batch_inspect_\(UUID().uuidString).\(ext)", directoryHint: .notDirectory)
                try? FileManager.default.createDirectory(
                    at: tempURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true,
                    attributes: nil
                )
                if (try? file.data.write(to: tempURL, options: .atomic)) != nil {
                    urls.append(tempURL)
                    tempURLs.append(tempURL)
                }
            }
        }

        var totalBytes: Int64 = 0
        var totalDuration: Double = 0
        var count4K = 0
        var countHDR = 0
        var countAlpha = 0
        var countAnimated = 0
        var codecCounts: [String: Int] = [:]

        for url in urls {
            let meta = await FileRowMetadataLoader.loadSourceMetadata(for: url)
            if let b = meta.sizeBytes, b > 0 { totalBytes += b }
            if let d = meta.durationSeconds, d > 0 { totalDuration += d }
            if let h = meta.pixelHeight, h >= 2160 { count4K += 1 }
            if meta.videoIsHDR == true { countHDR += 1 }
            if meta.videoHasAlpha == true || meta.imageHasAlpha == true { countAlpha += 1 }
            if let frames = meta.imageFrameCount, frames > 1 { countAnimated += 1 }
            if let codec = (meta.videoCodec ?? meta.audioCodec)?.uppercased() {
                codecCounts[codec, default: 0] += 1
            }
        }

        var parts: [String] = ["\(urls.count) file(s)"]
        var badges: [String] = ["\(urls.count) files"]

        if totalBytes > 0 {
            let sizeText = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
            parts.append("Total size: \(sizeText)")
            badges.append(sizeText)
        }
        if totalDuration > 0 {
            let mins = Int(totalDuration) / 60
            let secs = Int(totalDuration) % 60
            let durText = mins > 0 ? "\(mins)m \(secs)s" : "\(secs)s"
            parts.append("Total duration: \(durText)")
            badges.append(durText)
        }
        if count4K > 0 { parts.append("\(count4K) in 4K+"); badges.append("\(count4K) 4K") }
        if countHDR > 0 { parts.append("\(countHDR) HDR"); badges.append("\(countHDR) HDR") }
        if countAlpha > 0 { parts.append("\(countAlpha) with Alpha") }
        if countAnimated > 0 { parts.append("\(countAnimated) animated") }

        let topCodecs = codecCounts.sorted { $0.value > $1.value }.prefix(3).map(\.key)
        if !topCodecs.isEmpty {
            parts.append("Codecs: \(topCodecs.joined(separator: ", "))")
        }

        let summary = parts.joined(separator: " · ")
        return .result(
            value: summary,
            dialog: IntentDialog(full: "\(summary)", supporting: "\(urls.count) files analyzed"),
            view: SiriConversionSnippetView(
                title: String(localized: "Batch Media Summary"),
                subtitle: summary,
                systemImage: "square.stack.3d.up.fill",
                tint: .blue,
                badges: badges
            )
        )
    }
}

// MARK: - 5. Clear All Queues Across Video, Image & Audio (With Safe Confirmation Guardrail)

struct ClearAllQueuesIntent: AppIntent {
    static let title: LocalizedStringResource = "Clear All Conversion Queues"
    static let description = IntentDescription(
        "Removes all loaded files from the Video, Image, and Audio queues in the open MyConverter window after asking for confirmation, skipping any tab currently running a conversion.",
        categoryName: "In-App Control",
        searchKeywords: ["clear all", "empty", "reset", "remove all", "queues", "files"]
    )
    static let openAppWhenRun: Bool = false

    static var parameterSummary: some ParameterSummary {
        Summary("Clear all queues in MyConverter")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent {
        guard let session = ActiveConverterSessionRegistry.shared.activeSession else {
            let message = String(localized: "MyConverter is not currently open.")
            return .result(
                dialog: IntentDialog("\(message)"),
                snippetIntent: ConversionControlSnippetIntent(
                    headline: String(localized: "MyConverter"),
                    detail: message
                )
            )
        }

        let viewModel = session.viewModel
        var clearableCount = 0
        var busyTabs: [String] = []
        for kind in ContentViewModel.MediaKind.allCases {
            let count = kind.mediaStateSnapshot(in: viewModel).selectedFileCount
            if kind.isConversionBusy(in: viewModel) {
                busyTabs.append(kind.converterTitle)
            } else {
                clearableCount += count
            }
        }

        guard clearableCount > 0 else {
            let message = busyTabs.isEmpty
                ? String(localized: "All queues in MyConverter are already empty.")
                : String(localized: "No idle queues to clear (\(busyTabs.joined(separator: ", ")) is currently converting).")
            return .result(
                dialog: IntentDialog("\(message)"),
                snippetIntent: ConversionControlSnippetIntent(
                    headline: String(localized: "MyConverter"),
                    detail: message
                )
            )
        }

        try await requestConfirmation(
            conditions: [],
            actionName: .continue,
            dialog: IntentDialog("Clear \(clearableCount) queued file(s) across MyConverter?")
        )

        var clearedTotal = 0
        for kind in ContentViewModel.MediaKind.allCases where !kind.isConversionBusy(in: viewModel) {
            let count = kind.mediaStateSnapshot(in: viewModel).selectedFileCount
            if count > 0 {
                kind.clearSelectedSource(in: viewModel)
                clearedTotal += count
            }
        }

        let message = String(localized: "Cleared \(clearedTotal) file(s) across MyConverter.")
        return .result(
            dialog: IntentDialog(full: "\(message)", supporting: "All idle queues cleared"),
            snippetIntent: ConversionControlSnippetIntent(
                headline: String(localized: "Queues Cleared"),
                detail: message,
                badges: ["Cleared \(clearedTotal)"]
            )
        )
    }
}
