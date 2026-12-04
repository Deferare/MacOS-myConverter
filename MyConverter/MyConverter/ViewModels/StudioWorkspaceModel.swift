import AppIntents
import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia
import Foundation
import ImageIO
import Observation
import UniformTypeIdentifiers
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Studio Suggestion Prompt

struct StudioSuggestionItem: Identifiable, Hashable, Sendable {
    let id: String
    let prompt: String
    let siriHint: String
}

// MARK: - Studio Image Filter Style

nonisolated enum StudioImageFilterStyle: String, Sendable {
    case mono
    case vivid
    case warm
    case sepia
    case autoEnhance
    case blur
    case sharpen

    var displayLabel: String {
        switch self {
        case .mono: String(localized: "Black & White")
        case .vivid: String(localized: "Vivid Color")
        case .warm: String(localized: "Warm Tone")
        case .sepia: String(localized: "Sepia Tone")
        case .autoEnhance: String(localized: "Auto Enhance")
        case .blur: String(localized: "Soft Blur")
        case .sharpen: String(localized: "Sharpen")
        }
    }
}

// MARK: - Studio Execution Result

struct StudioOutputFile: Identifiable, Hashable, Sendable {
    let id = UUID()
    let url: URL
    let filename: String
    let sizeBytes: Int64?
    let fileExtension: String
}

struct StudioExecutionResult: Identifiable, Sendable {
    let id = UUID()
    let summary: String
    let actionLabel: String
    let systemImage: String
    let textOutput: String?
    let outputFiles: [StudioOutputFile]
    let completedAt: Date
}

// MARK: - Studio Workspace ViewModel (Shared Across macOS, iPadOS, and iPhone)

@MainActor
@Observable
final class StudioWorkspaceModel {
    var attachedURLs: [URL] = []
    var promptText: String = ""
    var isRunning: Bool = false
    var showsSuggestions: Bool = true
    var statusMessage: String?
    var errorMessage: String?
    var latestResult: StudioExecutionResult?
    var isImportingFiles: Bool = false
    var isImportingPhotos: Bool = false
    var fileToExport: URL?

    @ObservationIgnored private var runningTask: Task<Void, Never>?
    @ObservationIgnored private var activeSecurityScopedURLs: [String: URL] = [:]

    isolated deinit {
        runningTask?.cancel()
        for url in activeSecurityScopedURLs.values {
            url.stopAccessingSecurityScopedResource()
        }
    }

    // MARK: - Media Classification

    var hasVideos: Bool {
        attachedURLs.contains { ContentViewModelSupport.isVideoInputURL($0) }
    }

    var hasImages: Bool {
        attachedURLs.contains { ContentViewModelSupport.isImageInputURL($0) }
    }

    var hasAudio: Bool {
        attachedURLs.contains { ContentViewModelSupport.isAudioInputURL($0) }
    }

    var videoCount: Int {
        attachedURLs.filter { ContentViewModelSupport.isVideoInputURL($0) }.count
    }

    var imageCount: Int {
        attachedURLs.filter { ContentViewModelSupport.isImageInputURL($0) }.count
    }

    var audioCount: Int {
        attachedURLs.filter { ContentViewModelSupport.isAudioInputURL($0) }.count
    }

    var canRun: Bool {
        !isRunning
            && !attachedURLs.isEmpty
            && !promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var shouldDisplaySuggestions: Bool {
        showsSuggestions
            && !isRunning
            && !attachedURLs.isEmpty
            && latestResult == nil
            && errorMessage == nil
    }

    // MARK: - File Management

    func addFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let expanded = OutputPathUtilities.expandImportedURLs(urls)
        let incoming = expanded.files.isEmpty ? urls : expanded.files
        var existingPaths = Set(attachedURLs.map { $0.standardizedFileURL.path(percentEncoded: false) })

        for url in incoming {
            let path = url.standardizedFileURL.path(percentEncoded: false)
            guard !existingPaths.contains(path) else { continue }
            if url.startAccessingSecurityScopedResource() {
                activeSecurityScopedURLs[path] = url
            }
            attachedURLs.append(url)
            existingPaths.insert(path)
        }
        errorMessage = nil
        latestResult = nil
        showsSuggestions = true
    }

    func removeFile(_ url: URL) {
        let path = url.standardizedFileURL.path(percentEncoded: false)
        attachedURLs.removeAll { $0.standardizedFileURL.path(percentEncoded: false) == path }
        if let scoped = activeSecurityScopedURLs.removeValue(forKey: path) {
            scoped.stopAccessingSecurityScopedResource()
        }
        latestResult = nil
        errorMessage = nil
        showsSuggestions = true
    }

    func clearFiles() {
        guard !isRunning else { return }
        attachedURLs.removeAll()
        for url in activeSecurityScopedURLs.values {
            url.stopAccessingSecurityScopedResource()
        }
        activeSecurityScopedURLs.removeAll()
        promptText = ""
        latestResult = nil
        errorMessage = nil
        statusMessage = nil
        showsSuggestions = true
    }

    /// Feeds one or more Studio output files right back into the workspace for chained transformations.
    func useOutputAsInput(_ urls: [URL]) {
        guard !isRunning, !urls.isEmpty else { return }
        clearFiles()
        addFiles(urls)
    }

    func dismissResult() {
        latestResult = nil
        errorMessage = nil
        showsSuggestions = true
    }

    func cancelExecution() {
        runningTask?.cancel()
        runningTask = nil
        isRunning = false
        statusMessage = nil
        showsSuggestions = true
    }

    // MARK: - Dynamic Context-Aware Natural-Language Suggestions

    var dynamicSuggestions: [StudioSuggestionItem] {
        guard !attachedURLs.isEmpty else { return [] }

        let vCount = videoCount
        let iCount = imageCount
        let aCount = audioCount
        let total = attachedURLs.count

        // 1. Video + Audio mixed
        if vCount > 0 && aCount > 0 && iCount == 0 {
            return [
                StudioSuggestionItem(
                    id: "va-mux",
                    prompt: String(localized: "Replace the video's audio with this audio track"),
                    siriHint: String(localized: "\"Combine this video and audio in Studio\"")
                ),
                StudioSuggestionItem(
                    id: "va-convert",
                    prompt: String(localized: "Convert the video to MP4 and audio to M4A"),
                    siriHint: String(localized: "\"Convert mixed media batch with MyConverter\"")
                ),
                StudioSuggestionItem(
                    id: "va-srt",
                    prompt: String(localized: "Generate SRT subtitles from the audio"),
                    siriHint: String(localized: "\"Generate SRT subtitles with MyConverter\"")
                ),
                StudioSuggestionItem(
                    id: "va-inspect",
                    prompt: String(localized: "Compare codecs, duration, and file sizes"),
                    siriHint: String(localized: "\"Inspect media batch summary with MyConverter\"")
                )
            ]
        }

        // 2. Video + Image mixed
        if vCount > 0 && iCount > 0 && aCount == 0 {
            return [
                StudioSuggestionItem(
                    id: "vi-batch",
                    prompt: String(localized: "Convert videos to MP4 and images to WebP"),
                    siriHint: String(localized: "\"Convert mixed media batch with MyConverter\"")
                ),
                StudioSuggestionItem(
                    id: "vi-nobg",
                    prompt: String(localized: "Remove backgrounds from the images as transparent PNG"),
                    siriHint: String(localized: "\"Remove image background with MyConverter\"")
                ),
                StudioSuggestionItem(
                    id: "vi-inspect",
                    prompt: String(localized: "Inspect resolution, HDR, codecs, and total size"),
                    siriHint: String(localized: "\"Inspect media batch summary with MyConverter\"")
                )
            ]
        }

        // 3. Image + Audio mixed
        if iCount > 0 && aCount > 0 && vCount == 0 {
            return [
                StudioSuggestionItem(
                    id: "ia-batch",
                    prompt: String(localized: "Convert images to WebP and audio to MP3"),
                    siriHint: String(localized: "\"Convert mixed media batch with MyConverter\"")
                ),
                StudioSuggestionItem(
                    id: "ia-pdf",
                    prompt: String(localized: "Combine the images into a single PDF"),
                    siriHint: String(localized: "\"Combine these photos into a PDF with MyConverter\"")
                ),
                StudioSuggestionItem(
                    id: "ia-transcribe",
                    prompt: String(localized: "Transcribe the spoken audio into text"),
                    siriHint: String(localized: "\"Transcribe audio with MyConverter\"")
                ),
                StudioSuggestionItem(
                    id: "ia-inspect",
                    prompt: String(localized: "Inspect total size, duration, and formats"),
                    siriHint: String(localized: "\"Inspect media batch summary with MyConverter\"")
                )
            ]
        }

        // 4. All 3 media types mixed (Video + Image + Audio)
        if vCount > 0 && iCount > 0 && aCount > 0 {
            return [
                StudioSuggestionItem(
                    id: "all-batch",
                    prompt: String(localized: "Convert videos to MP4, images to WebP, and audio to M4A"),
                    siriHint: String(localized: "\"Convert mixed media batch with MyConverter\"")
                ),
                StudioSuggestionItem(
                    id: "all-inspect",
                    prompt: String(localized: "Inspect total size, duration, HDR, and codecs for all \(total) files"),
                    siriHint: String(localized: "\"Inspect media batch summary with MyConverter\"")
                )
            ]
        }

        // 5. Video(s) only
        if vCount > 0 {
            if vCount == 1 {
                return [
                    StudioSuggestionItem(
                        id: "v1-compress",
                        prompt: String(localized: "Compress this video under 10 MB for sharing"),
                        siriHint: String(localized: "\"Compress video under 10 MB with MyConverter\"")
                    ),
                    StudioSuggestionItem(
                        id: "v1-audio",
                        prompt: String(localized: "Extract the audio as MP3"),
                        siriHint: String(localized: "\"Extract MP3 audio with MyConverter\"")
                    ),
                    StudioSuggestionItem(
                        id: "v1-srt",
                        prompt: String(localized: "Generate timestamped SRT subtitles"),
                        siriHint: String(localized: "\"Generate SRT subtitles with MyConverter\"")
                    ),
                    StudioSuggestionItem(
                        id: "v1-mute",
                        prompt: String(localized: "Mute this video without re-encoding"),
                        siriHint: String(localized: "\"Remove audio from this video\"")
                    ),
                    StudioSuggestionItem(
                        id: "v1-thumb",
                        prompt: String(localized: "Pick the sharpest AI thumbnail from this video"),
                        siriHint: String(localized: "\"Pick best video thumbnail with MyConverter\"")
                    )
                ]
            } else if vCount == 2 {
                return [
                    StudioSuggestionItem(
                        id: "v2-merge",
                        prompt: String(localized: "Merge these 2 videos into one MP4"),
                        siriHint: String(localized: "\"Merge video clips with MyConverter\"")
                    ),
                    StudioSuggestionItem(
                        id: "v2-compare",
                        prompt: String(localized: "Compare size, resolution, and codec of these two videos"),
                        siriHint: String(localized: "\"Compare two media files with MyConverter\"")
                    ),
                    StudioSuggestionItem(
                        id: "v2-compress",
                        prompt: String(localized: "Compress both videos under 10 MB"),
                        siriHint: String(localized: "\"Compress videos under 10 MB with MyConverter\"")
                    ),
                    StudioSuggestionItem(
                        id: "v2-audio",
                        prompt: String(localized: "Extract MP3 audio from both clips"),
                        siriHint: String(localized: "\"Extract MP3 audio with MyConverter\"")
                    )
                ]
            } else {
                return [
                    StudioSuggestionItem(
                        id: "vn-merge",
                        prompt: String(localized: "Merge all \(vCount) videos into a single MP4"),
                        siriHint: String(localized: "\"Merge video clips with MyConverter\"")
                    ),
                    StudioSuggestionItem(
                        id: "vn-compress",
                        prompt: String(localized: "Compress all \(vCount) videos under 10 MB"),
                        siriHint: String(localized: "\"Compress videos under 10 MB with MyConverter\"")
                    ),
                    StudioSuggestionItem(
                        id: "vn-audio",
                        prompt: String(localized: "Extract MP3 audio from every video"),
                        siriHint: String(localized: "\"Extract MP3 audio with MyConverter\"")
                    ),
                    StudioSuggestionItem(
                        id: "vn-inspect",
                        prompt: String(localized: "Inspect total duration, HDR, and codecs for all \(vCount) videos"),
                        siriHint: String(localized: "\"Inspect media batch summary with MyConverter\"")
                    )
                ]
            }
        }

        // 6. Image(s) only
        if iCount > 0 {
            if iCount == 1 {
                return [
                    StudioSuggestionItem(
                        id: "i1-nobg",
                        prompt: String(localized: "Remove the background and save as transparent PNG"),
                        siriHint: String(localized: "\"Remove image background with MyConverter\"")
                    ),
                    StudioSuggestionItem(
                        id: "i1-ocr",
                        prompt: String(localized: "Extract all visible text from this image"),
                        siriHint: String(localized: "\"Extract text from this image with MyConverter\"")
                    ),
                    StudioSuggestionItem(
                        id: "i1-exif",
                        prompt: String(localized: "Strip GPS location and EXIF metadata"),
                        siriHint: String(localized: "\"Remove location metadata with MyConverter\"")
                    ),
                    StudioSuggestionItem(
                        id: "i1-bw",
                        prompt: String(localized: "Convert this photo to crisp black and white"),
                        siriHint: String(localized: "\"Make this photo black and white\"")
                    ),
                    StudioSuggestionItem(
                        id: "i1-crop",
                        prompt: String(localized: "Smart crop to 1:1 square around the subject"),
                        siriHint: String(localized: "\"Smart crop this photo to 1:1 with MyConverter\"")
                    )
                ]
            } else if iCount == 2 {
                return [
                    StudioSuggestionItem(
                        id: "i2-pdf",
                        prompt: String(localized: "Combine these 2 images into a single PDF"),
                        siriHint: String(localized: "\"Combine these photos into a PDF with MyConverter\"")
                    ),
                    StudioSuggestionItem(
                        id: "i2-compare",
                        prompt: String(localized: "Compare resolution, format, and size of these two images"),
                        siriHint: String(localized: "\"Compare two media files with MyConverter\"")
                    ),
                    StudioSuggestionItem(
                        id: "i2-nobg",
                        prompt: String(localized: "Remove backgrounds from both images"),
                        siriHint: String(localized: "\"Remove image background with MyConverter\"")
                    ),
                    StudioSuggestionItem(
                        id: "i2-webp",
                        prompt: String(localized: "Resize and optimize both images as 1080p WebP"),
                        siriHint: String(localized: "\"Resize and optimize images with MyConverter\"")
                    )
                ]
            } else {
                return [
                    StudioSuggestionItem(
                        id: "in-pdf",
                        prompt: String(localized: "Combine all \(iCount) images into a single PDF"),
                        siriHint: String(localized: "\"Combine these photos into a PDF with MyConverter\"")
                    ),
                    StudioSuggestionItem(
                        id: "in-nobg",
                        prompt: String(localized: "Remove backgrounds from all \(iCount) images"),
                        siriHint: String(localized: "\"Remove image background with MyConverter\"")
                    ),
                    StudioSuggestionItem(
                        id: "in-exif",
                        prompt: String(localized: "Remove GPS & EXIF metadata from all \(iCount) photos"),
                        siriHint: String(localized: "\"Remove location metadata with MyConverter\"")
                    ),
                    StudioSuggestionItem(
                        id: "in-webp",
                        prompt: String(localized: "Resize and optimize all \(iCount) images to 1080p WebP"),
                        siriHint: String(localized: "\"Resize and optimize images with MyConverter\"")
                    )
                ]
            }
        }

        // 7. Audio only
        if aCount > 0 {
            if aCount == 1 {
                return [
                    StudioSuggestionItem(
                        id: "a1-transcribe",
                        prompt: String(localized: "Transcribe spoken audio into text"),
                        siriHint: String(localized: "\"Transcribe audio with MyConverter\"")
                    ),
                    StudioSuggestionItem(
                        id: "a1-srt",
                        prompt: String(localized: "Generate timestamped SRT subtitles"),
                        siriHint: String(localized: "\"Generate SRT subtitles with MyConverter\"")
                    ),
                    StudioSuggestionItem(
                        id: "a1-podcast",
                        prompt: String(localized: "Convert to podcast-ready mono 128 Kbps MP3"),
                        siriHint: String(localized: "\"Apply Podcast Voice preset with MyConverter\"")
                    ),
                    StudioSuggestionItem(
                        id: "a1-flac",
                        prompt: String(localized: "Convert to lossless FLAC"),
                        siriHint: String(localized: "\"Convert audio to FLAC with MyConverter\"")
                    )
                ]
            } else if aCount == 2 {
                return [
                    StudioSuggestionItem(
                        id: "a2-compare",
                        prompt: String(localized: "Compare format, bitrate, and size of these two audio files"),
                        siriHint: String(localized: "\"Compare two media files with MyConverter\"")
                    ),
                    StudioSuggestionItem(
                        id: "a2-flac",
                        prompt: String(localized: "Convert both audio files to lossless FLAC"),
                        siriHint: String(localized: "\"Convert audio to FLAC with MyConverter\"")
                    ),
                    StudioSuggestionItem(
                        id: "a2-mp3",
                        prompt: String(localized: "Convert both to mono MP3 for podcast"),
                        siriHint: String(localized: "\"Convert audio to MP3 with MyConverter\"")
                    )
                ]
            } else {
                return [
                    StudioSuggestionItem(
                        id: "an-flac",
                        prompt: String(localized: "Convert all \(aCount) audio files to lossless FLAC"),
                        siriHint: String(localized: "\"Convert audio to FLAC with MyConverter\"")
                    ),
                    StudioSuggestionItem(
                        id: "an-mp3",
                        prompt: String(localized: "Convert all \(aCount) files to 128 Kbps MP3"),
                        siriHint: String(localized: "\"Convert audio to MP3 with MyConverter\"")
                    ),
                    StudioSuggestionItem(
                        id: "an-inspect",
                        prompt: String(localized: "Inspect total duration, codecs, and file sizes"),
                        siriHint: String(localized: "\"Inspect media batch summary with MyConverter\"")
                    )
                ]
            }
        }

        // 8. Fallback for other file types
        return [
            StudioSuggestionItem(
                id: "other-inspect",
                prompt: String(localized: "Inspect file details, codecs, and metadata"),
                siriHint: String(localized: "\"Inspect media batch summary with MyConverter\"")
            ),
            StudioSuggestionItem(
                id: "other-smart",
                prompt: String(localized: "Convert to the most compatible format"),
                siriHint: String(localized: "\"Smart convert media with MyConverter\"")
            )
        ]
    }

    // MARK: - Natural-Language Task Execution

    func runSuggestion(_ item: StudioSuggestionItem) {
        promptText = item.prompt
        if !attachedURLs.isEmpty {
            runPrompt()
        }
    }

    func runPrompt() {
        let trimmed = promptText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !attachedURLs.isEmpty, !isRunning else { return }

        let urls = attachedURLs
        let hasVid = hasVideos
        let hasImg = hasImages
        let hasAud = hasAudio

        showsSuggestions = false
        errorMessage = nil
        latestResult = nil
        isRunning = true
        statusMessage = String(localized: "Understanding your request…")

        runningTask = Task { [weak self] in
            guard let self else { return }
            do {
                let actions = await StudioNaturalLanguageRouter.routePipeline(
                    prompt: trimmed,
                    fileCount: urls.count,
                    hasVideos: hasVid,
                    hasImages: hasImg,
                    hasAudio: hasAud
                )
                try Task.checkCancellation()

                var currentFiles = urls.map { url in
                    let ext = url.pathExtension
                    let type = UTType(filenameExtension: ext) ?? .item
                    return IntentFile(fileURL: url, filename: url.lastPathComponent, type: type)
                }

                var finalResult: StudioExecutionResult?
                let totalSteps = actions.count

                for (idx, action) in actions.enumerated() {
                    try Task.checkCancellation()
                    if totalSteps > 1 {
                        self.statusMessage = String(localized: "Step \(idx + 1)/\(totalSteps): \(action.progressLabel)")
                    } else {
                        self.statusMessage = action.progressLabel
                    }

                    let stepResult = try await Self.execute(
                        action: action,
                        files: currentFiles,
                        originalPrompt: trimmed
                    )
                    finalResult = stepResult

                    if idx + 1 < totalSteps, !stepResult.outputFiles.isEmpty {
                        currentFiles = stepResult.outputFiles.map { out in
                            let ext = out.url.pathExtension
                            let type = UTType(filenameExtension: ext) ?? .item
                            return IntentFile(fileURL: out.url, filename: out.filename, type: type)
                        }
                    }
                }

                try Task.checkCancellation()
                self.latestResult = finalResult
                self.statusMessage = nil
                self.isRunning = false
            } catch is CancellationError {
                self.statusMessage = nil
                self.isRunning = false
                self.showsSuggestions = true
            } catch {
                self.errorMessage = Self.formattedErrorMessage(for: error)
                self.statusMessage = nil
                self.isRunning = false
            }
        }
    }

    private nonisolated static func formattedErrorMessage(for error: Error) -> String {
        if case let ConversionError.ffmpegFailed(_, detail) = error {
            let base = error.localizedDescription
            if base == String(localized: "FFmpeg conversion failed.") {
                let lastLine = detail
                    .split(whereSeparator: \.isNewline)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .last(where: { !$0.isEmpty })
                if let lastLine, !lastLine.isEmpty {
                    let clipped = lastLine.count > 180 ? String(lastLine.prefix(180)) + "…" : lastLine
                    return "\(base) (\(clipped))"
                }
            }
            return base
        }
        return error.localizedDescription
    }

    // MARK: - Intent & Native Engine Execution Bridge

    private nonisolated static func execute(
        action: StudioResolvedAction,
        files: [IntentFile],
        originalPrompt: String
    ) async throws -> StudioExecutionResult {
        switch action {
        case let .removeBackground(cropToSubject):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let intent = RemoveImageBackgroundIntent()
            intent.inputFiles = targetFiles
            intent.cropToSubject = cropToSubject
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value ?? [])
            return StudioExecutionResult(
                summary: saved.isEmpty
                    ? String(localized: "Could not isolate a foreground subject in the provided image(s).")
                    : String(localized: "Removed background from \(saved.count) image(s) as transparent PNG."),
                actionLabel: String(localized: "Remove Background"),
                systemImage: "person.and.background.dotted",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .extractTextOCR(timestampSeconds):
            let intent = ExtractTextFromMediaIntent()
            intent.inputFile = files[0]
            intent.timestampSeconds = timestampSeconds
            let result = try await intent.perform()
            donate(intent)
            let text = result.value ?? ""
            return StudioExecutionResult(
                summary: text.isEmpty
                    ? String(localized: "No readable text was found.")
                    : String(localized: "Extracted text using on-device Vision OCR."),
                actionLabel: String(localized: "Vision OCR"),
                systemImage: "text.viewfinder",
                textOutput: text,
                outputFiles: [],
                completedAt: .now
            )

        case let .pickBestThumbnail(format):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let intent = ExtractBestVideoThumbnailIntent()
            intent.inputFile = videoFile
            intent.outputFormat = format
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value.map { [$0] } ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Selected the highest-scoring thumbnail using Vision Image Aesthetics."),
                actionLabel: String(localized: "AI Best Thumbnail"),
                systemImage: "photo.badge.checkmark",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .extractMultipleFrames(count, format):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let intent = ExtractMultipleVideoFramesIntent()
            intent.inputFile = videoFile
            intent.frameCount = max(2, min(count, 12))
            intent.outputFormat = format
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Extracted \(saved.count) evenly spaced frames."),
                actionLabel: String(localized: "Extract Frames"),
                systemImage: "rectangle.grid.2x2",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .smartCrop(aspectRatio, format):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let intent = SmartCropImageIntent()
            intent.inputFiles = targetFiles
            intent.aspectRatio = aspectRatio
            intent.outputFormat = format
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Smart-cropped \(saved.count) image(s) around the main subject."),
                actionLabel: String(localized: "Smart Crop"),
                systemImage: "crop",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .trimVideo(startSeconds, endSeconds):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let intent = TrimVideoClipIntent()
            intent.inputFile = videoFile
            intent.startSeconds = startSeconds
            intent.endSeconds = endSeconds
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value.map { [$0] } ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Trimmed video from \(String(format: "%.1fs", startSeconds)) to \(String(format: "%.1fs", endSeconds))."),
                actionLabel: String(localized: "Trim Video"),
                systemImage: "scissors",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .changeVideoSpeed(speed):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let intent = ChangeVideoSpeedIntent()
            intent.inputFile = videoFile
            intent.speed = speed
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value.map { [$0] } ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Adjusted playback speed to \(String(format: "%.2gx", speed.multiplier))."),
                actionLabel: String(localized: "Video Speed"),
                systemImage: "forward.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .mergeVideoClips:
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.count >= 2 ? videoFiles : files
            let intent = MergeVideoClipsIntent()
            intent.inputFiles = targetFiles
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value.map { [$0] } ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Merged \(targetFiles.count) video clips into a single MP4."),
                actionLabel: String(localized: "Merge Videos"),
                systemImage: "film.stack",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .muteVideo:
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? files : videoFiles
            let saved = try await StudioNativeMediaOperations.muteVideos(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Removed audio track from \(saved.count) video(s) without re-encoding."),
                actionLabel: String(localized: "Mute Video"),
                systemImage: "speaker.slash.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .muxVideoAndAudio:
            guard let videoFile = files.first(where: { isVideoFile($0) }),
                  let audioFile = files.first(where: { isAudioFile($0) }) else {
                throw StudioNativeError.missingVideoAndAudioPair
            }
            let saved = try await StudioNativeMediaOperations.muxVideo(videoFile, withAudio: audioFile)
            return StudioExecutionResult(
                summary: String(localized: "Replaced audio track on \(videoFile.filename) with \(audioFile.filename)."),
                actionLabel: String(localized: "Mux Video & Audio"),
                systemImage: "film.stack",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .applyImageFilter(style):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioNativeMediaOperations.applyImageFilter(style, to: targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Applied \(style.displayLabel) filter to \(saved.count) image(s)."),
                actionLabel: style.displayLabel,
                systemImage: "camera.filters",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .rotateOrFlipImages(degrees, flipHorizontal):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioNativeMediaOperations.rotateOrFlipImages(
                targetFiles,
                clockwiseDegrees: degrees,
                flipHorizontal: flipHorizontal
            )
            let desc = flipHorizontal
                ? String(localized: "Flipped \(saved.count) image(s) horizontally.")
                : String(localized: "Rotated \(saved.count) image(s) by \(degrees)°.")
            return StudioExecutionResult(
                summary: desc,
                actionLabel: flipHorizontal ? String(localized: "Flip Image") : String(localized: "Rotate Image"),
                systemImage: flipHorizontal ? "arrow.left.and.right.righttriangle.left.righttriangle.right" : "rotate.right",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .resizeImages(resolution, format, quality):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let intent = ResizeAndOptimizeImagesIntent()
            intent.inputFiles = targetFiles
            intent.resolution = resolution
            intent.outputFormat = format
            intent.quality = quality
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Resized and optimized \(saved.count) image(s) to \(format.rawValue.uppercased())."),
                actionLabel: String(localized: "Resize & Optimize"),
                systemImage: "arrow.up.left.and.arrow.down.right",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .applyPreset(preset):
            let intent = ConvertFilesWithPresetIntent()
            intent.inputFiles = files
            intent.preset = preset
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Converted \(saved.count) file(s) using the selected preset."),
                actionLabel: String(localized: "Preset Convert"),
                systemImage: "slider.horizontal.3",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .transcribeSpeech(languageCode):
            let mediaFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let intent = TranscribeMediaIntent()
            intent.inputFile = mediaFile
            intent.languageCode = languageCode
            let result = try await intent.perform()
            donate(intent)
            let text = result.value ?? ""
            return StudioExecutionResult(
                summary: text.isEmpty
                    ? String(localized: "No speech was detected.")
                    : String(localized: "Transcribed audio on-device using Apple SpeechAnalyzer."),
                actionLabel: String(localized: "Speech Transcript"),
                systemImage: "waveform.badge.mic",
                textOutput: text,
                outputFiles: [],
                completedAt: .now
            )

        case let .generateSubtitlesSRT(languageCode):
            let mediaFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let intent = GenerateVideoSubtitlesIntent()
            intent.inputFile = mediaFile
            intent.languageCode = languageCode
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value.map { [$0] } ?? [])
            let previewText = saved.first.flatMap { try? String(contentsOf: $0.url, encoding: .utf8) }
            return StudioExecutionResult(
                summary: String(localized: "Generated timestamped SRT subtitles on-device."),
                actionLabel: String(localized: "SRT Subtitles"),
                systemImage: "captions.bubble",
                textOutput: previewText,
                outputFiles: saved,
                completedAt: .now
            )

        case let .combineImagesToPDF(documentName):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let intent = CombineImagesToPDFIntent()
            intent.inputFiles = targetFiles
            intent.documentName = documentName
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value.map { [$0] } ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Combined \(targetFiles.count) image(s) into a multi-page PDF."),
                actionLabel: String(localized: "Images to PDF"),
                systemImage: "doc.richtext",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .stripMetadata(format):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let intent = StripImageMetadataIntent()
            intent.inputFiles = targetFiles
            intent.outputFormat = format
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Removed GPS location and EXIF metadata from \(saved.count) image(s)."),
                actionLabel: String(localized: "Privacy Scrub"),
                systemImage: "hand.raised.shield",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .compressVideoToTargetSize(targetMB):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? files : videoFiles
            let intent = CompressVideoToTargetSizeIntent()
            intent.inputFiles = targetFiles
            intent.targetSizeMB = targetMB
            intent.outputFormat = .mp4
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value ?? [])
            let mbStr = targetMB.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(targetMB))" : String(format: "%.1f", targetMB)
            return StudioExecutionResult(
                summary: String(localized: "Compressed \(saved.count) video(s) to target under \(mbStr) MB."),
                actionLabel: String(localized: "Target-Size Compress"),
                systemImage: "arrow.down.right.and.arrow.up.left",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createGIF(resolution, fps, speed):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? files : videoFiles
            let intent = CreateGIFFromVideoIntent()
            intent.inputFiles = targetFiles
            intent.resolution = resolution
            intent.frameRate = fps
            intent.playbackSpeed = speed
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Created \(saved.count) animated GIF(s)."),
                actionLabel: String(localized: "Animated GIF"),
                systemImage: "sparkles.tv",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .remuxVideo(container):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? files : videoFiles
            let intent = RemuxVideoContainerIntent()
            intent.inputFiles = targetFiles
            intent.targetContainer = container
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Losslessly remuxed \(saved.count) video(s) to \(container.rawValue.uppercased())."),
                actionLabel: String(localized: "Lossless Remux"),
                systemImage: "bolt.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .extractAudio(format):
            let intent = ExtractAudioIntent()
            intent.inputFiles = files
            intent.outputFormat = format
            intent.audioBitRate = .auto
            intent.audioChannels = .auto
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Extracted \(saved.count) \(format.rawValue.uppercased()) audio file(s)."),
                actionLabel: String(localized: "Extract Audio"),
                systemImage: "waveform",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .compareFiles:
            if files.count >= 2 {
                let intent = CompareMediaFilesIntent()
                intent.firstFile = files[0]
                intent.secondFile = files[1]
                let result = try await intent.perform()
                donate(intent)
                let summary = result.value ?? ""
                return StudioExecutionResult(
                    summary: summary,
                    actionLabel: String(localized: "Media Comparison"),
                    systemImage: "arrow.left.arrow.right",
                    textOutput: summary,
                    outputFiles: [],
                    completedAt: .now
                )
            }
            let intent = InspectMediaBatchSummaryIntent()
            intent.inputFiles = files
            let result = try await intent.perform()
            donate(intent)
            let summary = result.value ?? ""
            return StudioExecutionResult(
                summary: summary,
                actionLabel: String(localized: "Media Inspection"),
                systemImage: "doc.text.magnifyingglass",
                textOutput: summary,
                outputFiles: [],
                completedAt: .now
            )

        case let .checkCompatibility(targetFormat):
            let intent = CheckFormatCompatibilityIntent()
            intent.inputFile = files[0]
            intent.targetFormat = targetFormat
            let result = try await intent.perform()
            donate(intent)
            let report = result.value ?? ""
            return StudioExecutionResult(
                summary: report,
                actionLabel: String(localized: "Format Compatibility"),
                systemImage: "checkmark.seal.fill",
                textOutput: report,
                outputFiles: [],
                completedAt: .now
            )

        case .inspectBatch:
            let intent = InspectMediaBatchSummaryIntent()
            intent.inputFiles = files
            let result = try await intent.perform()
            donate(intent)
            let summary = result.value ?? ""
            return StudioExecutionResult(
                summary: summary,
                actionLabel: String(localized: "Media Inspection"),
                systemImage: "doc.text.magnifyingglass",
                textOutput: summary,
                outputFiles: [],
                completedAt: .now
            )

        case let .convertMixedBatch(videoFormat, imageFormat, audioFormat):
            let intent = ConvertMixedMediaBatchIntent()
            intent.inputFiles = files
            intent.videoFormat = videoFormat
            intent.imageFormat = imageFormat
            intent.audioFormat = audioFormat
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Converted mixed batch (\(saved.count) output file(s))."),
                actionLabel: String(localized: "Mixed Batch Convert"),
                systemImage: "square.stack.3d.up.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .smartConvert:
            let intent = SmartConvertMediaIntent()
            intent.inputFiles = files
            intent.request = originalPrompt
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Converted \(saved.count) file(s) using Smart Convert."),
                actionLabel: String(localized: "Smart Convert"),
                systemImage: "sparkles",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )
        }
    }

    private nonisolated static func isImageFile(_ file: IntentFile) -> Bool {
        if let url = file.fileURL {
            return ContentViewModelSupport.isImageInputURL(url)
        }
        if let type = file.type, type.conforms(to: .image) && !type.conforms(to: .gif) {
            return true
        }
        let ext = URL(filePath: file.filename).pathExtension.lowercased()
        return ["png", "jpg", "jpeg", "webp", "heic", "heif", "avif", "tiff", "tif", "bmp"].contains(ext)
    }

    private nonisolated static func isVideoFile(_ file: IntentFile) -> Bool {
        if let url = file.fileURL {
            return ContentViewModelSupport.isVideoInputURL(url)
        }
        if let type = file.type, type.conforms(to: .movie) || type.conforms(to: .video) || type.conforms(to: .audiovisualContent) {
            return true
        }
        let ext = URL(filePath: file.filename).pathExtension.lowercased()
        return ["mp4", "mov", "m4v", "mkv", "webm", "avi", "ts", "m2ts", "flv", "wmv"].contains(ext)
    }

    private nonisolated static func isAudioFile(_ file: IntentFile) -> Bool {
        if let url = file.fileURL {
            return ContentViewModelSupport.isAudioInputURL(url)
        }
        if let type = file.type, type.conforms(to: .audio) {
            return true
        }
        let ext = URL(filePath: file.filename).pathExtension.lowercased()
        return ["mp3", "m4a", "wav", "flac", "aac", "ogg", "opus", "aiff", "caf"].contains(ext)
    }

    private nonisolated static func donate<I: AppIntent>(_ intent: I) {
        Task.detached(priority: .utility) {
            _ = try? await IntentDonationManager.shared.donate(intent: intent)
        }
    }

    /// Copies intent outputs into a stable Studio outputs folder so they remain accessible for
    /// Quick Look, Finder reveal, ShareLink, and fileExporter after the intent finishes.
    private nonisolated static func persistIntentFiles(_ intentFiles: [IntentFile]) throws -> [StudioOutputFile] {
        let studioDir = URL.temporaryDirectory
            .appending(path: "StudioOutputs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: studioDir, withIntermediateDirectories: true, attributes: nil)

        var outputs: [StudioOutputFile] = []
        for file in intentFiles {
            let ext = URL(filePath: file.filename).pathExtension.isEmpty
                ? (file.type?.preferredFilenameExtension ?? "bin")
                : URL(filePath: file.filename).pathExtension
            let stem = URL(filePath: file.filename).deletingPathExtension().lastPathComponent
            let safeStem = stem.isEmpty ? "output" : stem
            let destURL = studioDir.appending(
                path: "\(safeStem)_\(UUID().uuidString.prefix(6)).\(ext)",
                directoryHint: .notDirectory
            )

            if let srcURL = file.fileURL, FileManager.default.fileExists(atPath: srcURL.path(percentEncoded: false)) {
                try? FileManager.default.removeItem(at: destURL)
                try FileManager.default.copyItem(at: srcURL, to: destURL)
            } else {
                try file.data.write(to: destURL, options: .atomic)
            }

            let size = (try? destURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
            outputs.append(
                StudioOutputFile(
                    url: destURL,
                    filename: file.filename,
                    sizeBytes: size,
                    fileExtension: ext.uppercased()
                )
            )
        }
        return outputs
    }
}

// MARK: - Native Studio Media Operations (Mute, Mux Video+Audio, CoreImage Filters & Rotate/Flip)

private enum StudioNativeError: LocalizedError {
    case missingVideoAndAudioPair
    case noVideoTrackFound
    case exportFailed
    case imageProcessingFailed

    var errorDescription: String? {
        switch self {
        case .missingVideoAndAudioPair:
            String(localized: "Attach at least one video file and one audio file to combine them.")
        case .noVideoTrackFound:
            String(localized: "No video track was found in the selected file.")
        case .exportFailed:
            String(localized: "Could not export the processed media file.")
        case .imageProcessingFailed:
            String(localized: "Could not process one or more image files.")
        }
    }
}

private enum StudioNativeMediaOperations {
    nonisolated static func muteVideos(_ files: [IntentFile]) async throws -> [StudioOutputFile] {
        let outputDir = URL.temporaryDirectory.appending(path: "StudioOutputs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true, attributes: nil)

        var outputs: [StudioOutputFile] = []
        for file in files {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "mp4")
            defer {
                if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) }
            }

            let stem = URL(filePath: file.filename).deletingPathExtension().lastPathComponent
            let safeStem = stem.isEmpty ? "muted" : stem
            let destURL = outputDir.appending(
                path: "\(safeStem)_muted_\(UUID().uuidString.prefix(6)).mp4",
                directoryHint: .notDirectory
            )

            try await SecurityScopedResourceAccess.withAccess(to: src.url) {
                let asset = AVURLAsset(url: src.url)
                let duration = try await asset.load(.duration)
                guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
                    throw StudioNativeError.noVideoTrackFound
                }

                let composition = AVMutableComposition()
                guard let compVideo = composition.addMutableTrack(
                    withMediaType: .video,
                    preferredTrackID: kCMPersistentTrackID_Invalid
                ) else {
                    throw StudioNativeError.exportFailed
                }
                try compVideo.insertTimeRange(
                    CMTimeRange(start: .zero, duration: duration),
                    of: videoTrack,
                    at: .zero
                )
                compVideo.preferredTransform = try await videoTrack.load(.preferredTransform)

                if let passthrough = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) {
                    passthrough.shouldOptimizeForNetworkUse = true
                    if (try? await passthrough.export(to: destURL, as: .mp4)) != nil {
                        return
                    }
                    try? OutputPathUtilities.removeFileIfExists(at: destURL)
                }

                guard let fallback = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
                    throw StudioNativeError.exportFailed
                }
                fallback.shouldOptimizeForNetworkUse = true
                try await fallback.export(to: destURL, as: .mp4)
            }

            let size = (try? destURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
            outputs.append(
                StudioOutputFile(
                    url: destURL,
                    filename: "\(safeStem)_muted.mp4",
                    sizeBytes: size,
                    fileExtension: "MP4"
                )
            )
        }
        return outputs
    }

    nonisolated static func muxVideo(_ videoFile: IntentFile, withAudio audioFile: IntentFile) async throws -> StudioOutputFile {
        let outputDir = URL.temporaryDirectory.appending(path: "StudioOutputs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true, attributes: nil)

        let videoSrc = try materialize(videoFile, fallbackExtension: "mp4")
        let audioSrc = try materialize(audioFile, fallbackExtension: "m4a")
        defer {
            if videoSrc.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: videoSrc.url) }
            if audioSrc.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: audioSrc.url) }
        }

        let stem = URL(filePath: videoFile.filename).deletingPathExtension().lastPathComponent
        let safeStem = stem.isEmpty ? "combined" : stem
        let destURL = outputDir.appending(
            path: "\(safeStem)_audio_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        try await SecurityScopedResourceAccess.withAccess(to: videoSrc.url) {
            try await SecurityScopedResourceAccess.withAccess(to: audioSrc.url) {
                let videoAsset = AVURLAsset(url: videoSrc.url)
                let audioAsset = AVURLAsset(url: audioSrc.url)

                let videoDuration = try await videoAsset.load(.duration)
                let audioDuration = try await audioAsset.load(.duration)
                guard let videoTrack = try await videoAsset.loadTracks(withMediaType: .video).first else {
                    throw StudioNativeError.noVideoTrackFound
                }
                guard let audioTrack = try await audioAsset.loadTracks(withMediaType: .audio).first else {
                    throw StudioNativeError.missingVideoAndAudioPair
                }

                let composition = AVMutableComposition()
                guard let compVideo = composition.addMutableTrack(
                    withMediaType: .video,
                    preferredTrackID: kCMPersistentTrackID_Invalid
                ),
                let compAudio = composition.addMutableTrack(
                    withMediaType: .audio,
                    preferredTrackID: kCMPersistentTrackID_Invalid
                ) else {
                    throw StudioNativeError.exportFailed
                }

                try compVideo.insertTimeRange(
                    CMTimeRange(start: .zero, duration: videoDuration),
                    of: videoTrack,
                    at: .zero
                )
                compVideo.preferredTransform = try await videoTrack.load(.preferredTransform)

                let audioInsertDuration = CMTimeMinimum(videoDuration, audioDuration)
                try compAudio.insertTimeRange(
                    CMTimeRange(start: .zero, duration: audioInsertDuration),
                    of: audioTrack,
                    at: .zero
                )

                if let passthrough = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) {
                    passthrough.shouldOptimizeForNetworkUse = true
                    if (try? await passthrough.export(to: destURL, as: .mp4)) != nil {
                        return
                    }
                    try? OutputPathUtilities.removeFileIfExists(at: destURL)
                }

                guard let fallback = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
                    throw StudioNativeError.exportFailed
                }
                fallback.shouldOptimizeForNetworkUse = true
                try await fallback.export(to: destURL, as: .mp4)
            }
        }

        let size = (try? destURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
        return StudioOutputFile(
            url: destURL,
            filename: "\(safeStem)_with_audio.mp4",
            sizeBytes: size,
            fileExtension: "MP4"
        )
    }

    nonisolated static func applyImageFilter(
        _ style: StudioImageFilterStyle,
        to files: [IntentFile]
    ) async throws -> [StudioOutputFile] {
        let outputDir = URL.temporaryDirectory.appending(path: "StudioOutputs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true, attributes: nil)

        let ciContext = CIContext()
        var outputs: [StudioOutputFile] = []

        for file in files {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "jpg")
            defer {
                if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) }
            }

            let stem = URL(filePath: file.filename).deletingPathExtension().lastPathComponent
            let safeStem = stem.isEmpty ? "filtered" : stem
            let ext = src.url.pathExtension.lowercased() == "png" ? "png" : "jpg"
            let utType: UTType = ext == "png" ? .png : .jpeg
            let destURL = outputDir.appending(
                path: "\(safeStem)_\(style.rawValue)_\(UUID().uuidString.prefix(6)).\(ext)",
                directoryHint: .notDirectory
            )

            let succeeded: Bool = SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let baseImage = CIImage(contentsOf: src.url, options: [.applyOrientationProperty: true]) else {
                    return false
                }
                var processed = baseImage

                switch style {
                case .mono:
                    if let filter = CIFilter(name: "CIPhotoEffectMono") {
                        filter.setValue(processed, forKey: kCIInputImageKey)
                        if let out = filter.outputImage { processed = out }
                    }
                case .vivid:
                    if let filter = CIFilter(name: "CIVibrance") {
                        filter.setValue(processed, forKey: kCIInputImageKey)
                        filter.setValue(0.65, forKey: kCIInputAmountKey)
                        if let out = filter.outputImage { processed = out }
                    }
                case .warm:
                    if let filter = CIFilter(name: "CITemperatureAndTint") {
                        filter.setValue(processed, forKey: kCIInputImageKey)
                        filter.setValue(CIVector(x: 7800, y: 0), forKey: "inputNeutral")
                        filter.setValue(CIVector(x: 6500, y: 0), forKey: "inputTargetNeutral")
                        if let out = filter.outputImage { processed = out }
                    }
                case .sepia:
                    if let filter = CIFilter(name: "CISepiaTone") {
                        filter.setValue(processed, forKey: kCIInputImageKey)
                        filter.setValue(0.8, forKey: kCIInputIntensityKey)
                        if let out = filter.outputImage { processed = out }
                    }
                case .autoEnhance:
                    for filter in processed.autoAdjustmentFilters() {
                        filter.setValue(processed, forKey: kCIInputImageKey)
                        if let out = filter.outputImage { processed = out }
                    }
                case .blur:
                    if let filter = CIFilter(name: "CIGaussianBlur") {
                        filter.setValue(processed.clampedToExtent(), forKey: kCIInputImageKey)
                        filter.setValue(6.0, forKey: kCIInputRadiusKey)
                        if let out = filter.outputImage?.cropped(to: baseImage.extent) { processed = out }
                    }
                case .sharpen:
                    if let filter = CIFilter(name: "CIUnsharpMask") {
                        filter.setValue(processed, forKey: kCIInputImageKey)
                        filter.setValue(2.5, forKey: kCIInputRadiusKey)
                        filter.setValue(0.65, forKey: kCIInputIntensityKey)
                        if let out = filter.outputImage { processed = out }
                    }
                }

                guard let cgImage = ciContext.createCGImage(processed, from: baseImage.extent) else {
                    return false
                }
                return writeCGImage(cgImage, to: destURL, utType: utType)
            }

            if succeeded {
                let size = (try? destURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
                outputs.append(
                    StudioOutputFile(
                        url: destURL,
                        filename: "\(safeStem)_\(style.rawValue).\(ext)",
                        sizeBytes: size,
                        fileExtension: ext.uppercased()
                    )
                )
            }
        }

        if outputs.isEmpty { throw StudioNativeError.imageProcessingFailed }
        return outputs
    }

    nonisolated static func rotateOrFlipImages(
        _ files: [IntentFile],
        clockwiseDegrees: Int,
        flipHorizontal: Bool
    ) async throws -> [StudioOutputFile] {
        let outputDir = URL.temporaryDirectory.appending(path: "StudioOutputs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true, attributes: nil)

        let ciContext = CIContext()
        var outputs: [StudioOutputFile] = []

        for file in files {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer {
                if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) }
            }

            let stem = URL(filePath: file.filename).deletingPathExtension().lastPathComponent
            let safeStem = stem.isEmpty ? "edited" : stem
            let ext = src.url.pathExtension.lowercased() == "png" ? "png" : "jpg"
            let utType: UTType = ext == "png" ? .png : .jpeg
            let suffix = flipHorizontal ? "flipped" : "rot\(clockwiseDegrees)"
            let destURL = outputDir.appending(
                path: "\(safeStem)_\(suffix)_\(UUID().uuidString.prefix(6)).\(ext)",
                directoryHint: .notDirectory
            )

            let succeeded: Bool = SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let baseImage = CIImage(contentsOf: src.url, options: [.applyOrientationProperty: true]) else {
                    return false
                }
                let orientation: CGImagePropertyOrientation
                if flipHorizontal {
                    orientation = .upMirrored
                } else {
                    switch ((clockwiseDegrees % 360) + 360) % 360 {
                    case 90: orientation = .right
                    case 180: orientation = .down
                    case 270: orientation = .left
                    default: orientation = .up
                    }
                }
                let transformed = baseImage.oriented(orientation)
                guard let cgImage = ciContext.createCGImage(transformed, from: transformed.extent) else {
                    return false
                }
                return writeCGImage(cgImage, to: destURL, utType: utType)
            }

            if succeeded {
                let size = (try? destURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
                outputs.append(
                    StudioOutputFile(
                        url: destURL,
                        filename: "\(safeStem)_\(suffix).\(ext)",
                        sizeBytes: size,
                        fileExtension: ext.uppercased()
                    )
                )
            }
        }

        if outputs.isEmpty { throw StudioNativeError.imageProcessingFailed }
        return outputs
    }

    private nonisolated static func materialize(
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
            .appending(path: "studio_native_\(UUID().uuidString).\(ext)", directoryHint: .notDirectory)
        try FileManager.default.createDirectory(
            at: tempURL.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: nil
        )
        try file.data.write(to: tempURL, options: .atomic)
        return (tempURL, true)
    }

    private nonisolated static func writeCGImage(_ cgImage: CGImage, to url: URL, utType: UTType) -> Bool {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, utType.identifier as CFString, 1, nil) else {
            return false
        }
        let props: [CFString: Any] = utType == .png ? [:] : [kCGImageDestinationLossyCompressionQuality: 0.92]
        CGImageDestinationAddImage(dest, cgImage, props as CFDictionary)
        return CGImageDestinationFinalize(dest)
    }
}

// MARK: - Studio Action Routing (On-Device FoundationModels + Chained Pipeline + Deterministic Fallback)

private enum StudioResolvedAction: Sendable {
    case removeBackground(cropToSubject: Bool)
    case extractTextOCR(timestampSeconds: Double?)
    case pickBestThumbnail(format: ThumbnailImageFormatChoice)
    case extractMultipleFrames(count: Int, format: ThumbnailImageFormatChoice)
    case smartCrop(aspectRatio: SmartCropAspectRatioChoice, format: ThumbnailImageFormatChoice)
    case trimVideo(startSeconds: Double, endSeconds: Double)
    case changeVideoSpeed(speed: VideoPlaybackSpeedChoice)
    case mergeVideoClips
    case muteVideo
    case muxVideoAndAudio
    case applyImageFilter(style: StudioImageFilterStyle)
    case rotateOrFlipImages(degrees: Int, flipHorizontal: Bool)
    case resizeImages(resolution: MediaResolutionChoice, format: ImageOutputFormatChoice, quality: ImageQualityChoice)
    case applyPreset(preset: ConversionUseCasePreset)
    case transcribeSpeech(languageCode: String?)
    case generateSubtitlesSRT(languageCode: String?)
    case combineImagesToPDF(documentName: String?)
    case stripMetadata(format: ThumbnailImageFormatChoice)
    case compressVideoToTargetSize(targetMB: Double)
    case createGIF(resolution: MediaResolutionChoice, fps: VideoFrameRateChoice, speed: GIFSpeedChoice)
    case remuxVideo(container: RemuxContainerChoice)
    case extractAudio(format: AudioOutputFormatChoice)
    case compareFiles
    case checkCompatibility(targetFormat: String)
    case inspectBatch
    case convertMixedBatch(videoFormat: VideoOutputFormatChoice, imageFormat: ImageOutputFormatChoice, audioFormat: AudioOutputFormatChoice)
    case smartConvert

    nonisolated var progressLabel: String {
        switch self {
        case .removeBackground: String(localized: "Removing background with Vision…")
        case .extractTextOCR: String(localized: "Extracting text with Vision OCR…")
        case .pickBestThumbnail: String(localized: "Scoring frames with Vision Aesthetics…")
        case .extractMultipleFrames: String(localized: "Extracting video frames…")
        case .smartCrop: String(localized: "Smart-cropping around subject…")
        case .trimVideo: String(localized: "Trimming video clip…")
        case .changeVideoSpeed: String(localized: "Adjusting video playback speed…")
        case .mergeVideoClips: String(localized: "Merging video clips…")
        case .muteVideo: String(localized: "Removing audio track…")
        case .muxVideoAndAudio: String(localized: "Combining video and audio tracks…")
        case let .applyImageFilter(style): String(localized: "Applying \(style.displayLabel) filter…")
        case let .rotateOrFlipImages(_, flip): flip ? String(localized: "Flipping image…") : String(localized: "Rotating image…")
        case .resizeImages: String(localized: "Resizing and optimizing images…")
        case .applyPreset: String(localized: "Applying conversion preset…")
        case .transcribeSpeech: String(localized: "Transcribing speech on-device…")
        case .generateSubtitlesSRT: String(localized: "Generating SRT subtitles…")
        case .combineImagesToPDF: String(localized: "Building PDF document…")
        case .stripMetadata: String(localized: "Removing GPS & EXIF metadata…")
        case .compressVideoToTargetSize: String(localized: "Compressing video to target size…")
        case .createGIF: String(localized: "Creating animated GIF…")
        case .remuxVideo: String(localized: "Remuxing video container…")
        case .extractAudio: String(localized: "Extracting audio track…")
        case .compareFiles: String(localized: "Comparing media files…")
        case .checkCompatibility: String(localized: "Checking format compatibility…")
        case .inspectBatch: String(localized: "Inspecting media files…")
        case .convertMixedBatch: String(localized: "Converting mixed media batch…")
        case .smartConvert: String(localized: "Running smart conversion…")
        }
    }
}

private enum StudioNaturalLanguageRouter {
    nonisolated static func routePipeline(
        prompt: String,
        fileCount: Int,
        hasVideos: Bool,
        hasImages: Bool,
        hasAudio: Bool
    ) async -> [StudioResolvedAction] {
        #if canImport(FoundationModels)
        if SmartPresetAssistant.availability == .available {
            let instructions = """
            You route a user's natural-language media task into 1 exact Studio action (plus an optional followUpAction ONLY if the user explicitly requested a 2-step chain like "remove background and combine into PDF" or "trim and make a GIF").
            Attached files: count=\(fileCount), hasVideos=\(hasVideos), hasImages=\(hasImages), hasAudio=\(hasAudio).
            Allowed action tokens:
            - removeBackground: remove photo background / cutout / transparent PNG / 누끼 / 배경 제거
            - extractTextOCR: read or extract visible text from image, screenshot, or video / OCR / 글자 추출
            - pickBestThumbnail: pick the best/sharpest/nicest thumbnail from a video / 최적 썸네일
            - extractMultipleFrames: extract multiple frames or storyboard thumbnails (set frameCount 2..12)
            - smartCrop: crop image to 1:1, 16:9, 9:16, 4:3, or 4:5 around subject / 스마트 크롭
            - trimVideo: trim/cut video between startSeconds and endSeconds / 구간 자르기
            - changeVideoSpeed: slow motion (0.25x..0.75x) or fast forward/timelapse (1.25x..4x) / 배속
            - mergeVideoClips: merge/join 2+ video clips into one MP4 / 영상 합치기
            - muteVideo: remove audio / mute video / 소리 제거 / 음소거
            - muxVideoAndAudio: replace or add audio track onto a video when both video & audio are attached / 오디오 입히기 / 배경음악 교체
            - applyImageFilter: apply visual filter to images (set imageFilter: mono, vivid, warm, sepia, autoEnhance, blur, sharpen) / 흑백 / 보정 / 필터
            - rotateOrFlipImages: rotate (90/180/270) or flip images horizontally / 회전 / 좌우 반전
            - resizeImages: resize/shrink/optimize images (set resolution, imageFormat) / 리사이즈 / 크기 줄이기
            - applyPreset: apply a named preset (discordCompact, youtubeHighQuality, appleHEVC, smoothGIF, webImageWebP, transparentPNG, podcastVoice, losslessAudio)
            - transcribeSpeech: transcribe spoken audio/video to text / 받아쓰기 / 음성 전사
            - generateSubtitlesSRT: create .srt subtitles/captions from video or audio / 자막 / SRT
            - combineImagesToPDF: combine images/screenshots into a PDF / PDF 만들기
            - stripMetadata: remove GPS location or EXIF camera metadata / 위치 정보 제거 / 메타데이터 삭제
            - compressVideoToTargetSize: compress video under a specific MB limit (set targetSizeMB) / 용량 줄이기
            - createGIF: turn video into animated GIF / 움짤
            - remuxVideo: fast lossless container-only swap (MP4/MOV/MKV) without re-encoding / 무손실 리먹스
            - extractAudio: extract audio track from video or convert audio (MP3/M4A/FLAC/WAV/Opus)
            - compareFiles: compare two attached files (size, resolution, codec, bitrate) / 비교
            - checkCompatibility: check if a file can convert or stream-copy to targetFormat / 호환성 확인
            - inspectBatch: inspect metadata, codecs, HDR, total size, or duration without converting
            - convertMixedBatch: convert a mixed batch of videos + images + audio together
            - smartConvert: general format/resolution/quality conversion
            """
            if let response = try? await LanguageModelSession(instructions: instructions).respond(
                to: prompt,
                generating: GenerableStudioActionPlan.self,
                options: GenerationOptions(samplingMode: .greedy)
            ) {
                let primary = resolveAction(
                    token: response.content.action,
                    plan: response.content,
                    fileCount: fileCount,
                    hasVideos: hasVideos,
                    hasAudio: hasAudio
                )
                if let followUp = response.content.followUpAction,
                   !followUp.isEmpty,
                   followUp != response.content.action {
                    let secondary = resolveAction(
                        token: followUp,
                        plan: response.content,
                        fileCount: fileCount,
                        hasVideos: hasVideos,
                        hasAudio: hasAudio
                    )
                    return [primary, secondary]
                }
                return [primary]
            }
        }
        #endif

        return deterministicRoutePipeline(
            prompt: prompt,
            fileCount: fileCount,
            hasVideos: hasVideos,
            hasImages: hasImages,
            hasAudio: hasAudio
        )
    }

    #if canImport(FoundationModels)
    private nonisolated static func resolveAction(
        token: String,
        plan: GenerableStudioActionPlan,
        fileCount: Int,
        hasVideos: Bool,
        hasAudio: Bool
    ) -> StudioResolvedAction {
        switch token {
        case "removeBackground":
            return .removeBackground(cropToSubject: plan.cropToSubject ?? false)
        case "extractTextOCR":
            return .extractTextOCR(timestampSeconds: plan.startSeconds)
        case "pickBestThumbnail":
            return .pickBestThumbnail(format: .png)
        case "extractMultipleFrames":
            return .extractMultipleFrames(count: max(2, min(plan.frameCount ?? 4, 12)), format: .png)
        case "smartCrop":
            let ratio: SmartCropAspectRatioChoice = switch plan.aspectRatio {
            case "16:9": .landscape16x9
            case "9:16": .portrait9x16
            case "4:3": .classic4x3
            case "4:5": .social4x5
            default: .square1x1
            }
            return .smartCrop(aspectRatio: ratio, format: .jpeg)
        case "trimVideo":
            let start = max(0, plan.startSeconds ?? 0)
            let end = max(start + 1.0, plan.endSeconds ?? (start + 10.0))
            return .trimVideo(startSeconds: start, endSeconds: end)
        case "changeVideoSpeed":
            let speed = nearestVideoSpeed(plan.speedMultiplier ?? 2.0)
            return .changeVideoSpeed(speed: speed)
        case "mergeVideoClips":
            return fileCount >= 2 ? .mergeVideoClips : .smartConvert
        case "muteVideo":
            return .muteVideo
        case "muxVideoAndAudio":
            return (hasVideos && hasAudio) ? .muxVideoAndAudio : .smartConvert
        case "applyImageFilter":
            let style = StudioImageFilterStyle(rawValue: plan.imageFilter ?? "") ?? .autoEnhance
            return .applyImageFilter(style: style)
        case "rotateOrFlipImages":
            let deg = plan.rotationDegrees ?? 90
            return .rotateOrFlipImages(degrees: deg, flipHorizontal: plan.flipHorizontal ?? false)
        case "resizeImages":
            let res = resolutionChoice(from: plan.resolution) ?? .fhd1080p
            let fmt = ImageOutputFormatChoice(rawValue: plan.imageFormat?.lowercased() ?? "") ?? .webp
            return .resizeImages(resolution: res, format: fmt, quality: .high)
        case "applyPreset":
            let preset = ConversionUseCasePreset(rawValue: plan.preset ?? "") ?? .discordCompact
            return .applyPreset(preset: preset)
        case "transcribeSpeech":
            return .transcribeSpeech(languageCode: plan.languageCode)
        case "generateSubtitlesSRT":
            return .generateSubtitlesSRT(languageCode: plan.languageCode)
        case "combineImagesToPDF":
            return .combineImagesToPDF(documentName: nil)
        case "stripMetadata":
            return .stripMetadata(format: .jpeg)
        case "compressVideoToTargetSize":
            return .compressVideoToTargetSize(targetMB: max(1.0, min(plan.targetSizeMB ?? 10.0, 4096.0)))
        case "createGIF":
            return .createGIF(resolution: .hd720p, fps: .fps15, speed: .x1_5)
        case "remuxVideo":
            let container: RemuxContainerChoice = switch plan.containerFormat?.lowercased() {
            case "mov": .mov
            case "mkv": .mkv
            default: .mp4
            }
            return .remuxVideo(container: container)
        case "extractAudio":
            let audioFmt = AudioOutputFormatChoice(rawValue: plan.audioFormat?.lowercased() ?? "") ?? .m4a
            return .extractAudio(format: audioFmt)
        case "compareFiles":
            return fileCount >= 2 ? .compareFiles : .inspectBatch
        case "checkCompatibility":
            return .checkCompatibility(targetFormat: plan.containerFormat ?? plan.imageFormat ?? plan.audioFormat ?? "mp4")
        case "inspectBatch":
            return .inspectBatch
        case "convertMixedBatch":
            let vFmt = VideoOutputFormatChoice(rawValue: plan.containerFormat?.lowercased() ?? "") ?? .mp4
            let iFmt = ImageOutputFormatChoice(rawValue: plan.imageFormat?.lowercased() ?? "") ?? .webp
            let aFmt = AudioOutputFormatChoice(rawValue: plan.audioFormat?.lowercased() ?? "") ?? .m4a
            return .convertMixedBatch(videoFormat: vFmt, imageFormat: iFmt, audioFormat: aFmt)
        default:
            return .smartConvert
        }
    }
    #endif

    private nonisolated static func deterministicRoutePipeline(
        prompt: String,
        fileCount: Int,
        hasVideos: Bool,
        hasImages: Bool,
        hasAudio: Bool
    ) -> [StudioResolvedAction] {
        let lower = prompt.lowercased()

        // Detect obvious 2-step chains ("remove background ... pdf", "trim ... gif", "mute ... compress")
        if (lower.contains("배경") || lower.contains("background") || lower.contains("누끼")) && lower.contains("pdf") {
            return [.removeBackground(cropToSubject: false), .combineImagesToPDF(documentName: nil)]
        }
        if (lower.contains("mute") || lower.contains("음소거") || lower.contains("소리 제거"))
            && (lower.contains("mb") || lower.contains("compress") || lower.contains("압축")) {
            let mb = allDoubles(in: lower).first ?? 10.0
            return [.muteVideo, .compressVideoToTargetSize(targetMB: max(1.0, min(mb, 4096.0)))]
        }

        return [
            deterministicRouteSingle(
                prompt: prompt,
                fileCount: fileCount,
                hasVideos: hasVideos,
                hasImages: hasImages,
                hasAudio: hasAudio
            )
        ]
    }

    private nonisolated static func deterministicRouteSingle(
        prompt: String,
        fileCount: Int,
        hasVideos: Bool,
        hasImages: Bool,
        hasAudio: Bool
    ) -> StudioResolvedAction {
        let lower = prompt.lowercased()
        let langCode = detectLanguageCode(in: lower)

        // Video + Audio muxing
        if hasVideos && hasAudio && (
            lower.contains("replace") || lower.contains("put this audio") || lower.contains("add audio")
                || lower.contains("입혀") || lower.contains("합쳐") || lower.contains("배경음악") || lower.contains("mux")
        ) {
            return .muxVideoAndAudio
        }

        // Mute / remove audio from video
        if hasVideos && (
            lower.contains("mute") || lower.contains("remove audio") || lower.contains("no audio") || lower.contains("silent")
                || lower.contains("음소거") || lower.contains("소리 제거") || lower.contains("오디오 제거") || lower.contains("소리 없")
        ) {
            return .muteVideo
        }

        // Compare 2 files
        if fileCount >= 2 && (lower.contains("compare") || lower.contains("diff") || lower.contains("비교")) {
            return .compareFiles
        }

        // Compatibility check
        if lower.contains("compatible") || lower.contains("compatibility") || lower.contains("호환") {
            let target = detectAnyFormatToken(in: lower) ?? "mp4"
            return .checkCompatibility(targetFormat: target)
        }

        // Background removal
        if lower.contains("배경") || lower.contains("누끼") || lower.contains("background") || lower.contains("cutout") {
            let crop = lower.contains("타이트") || lower.contains("자르") || lower.contains("crop") || lower.contains("sticker")
            return .removeBackground(cropToSubject: crop)
        }

        // Subtitles / Speech
        if lower.contains("srt") || lower.contains("자막") || lower.contains("subtitle") || lower.contains("caption") {
            return .generateSubtitlesSRT(languageCode: langCode)
        }
        if lower.contains("받아쓰") || lower.contains("전사") || lower.contains("transcrib") || lower.contains("speech to text") {
            return .transcribeSpeech(languageCode: langCode)
        }

        // OCR
        if lower.contains("ocr") || lower.contains("글자") || lower.contains("텍스트 추출") || lower.contains("extract text") || lower.contains("read text") {
            return .extractTextOCR(timestampSeconds: nil)
        }

        // PDF
        if lower.contains("pdf") {
            return .combineImagesToPDF(documentName: nil)
        }

        // Privacy / EXIF
        if lower.contains("exif") || lower.contains("gps") || lower.contains("위치") || lower.contains("메타데이터") || lower.contains("metadata") || lower.contains("privacy") {
            return .stripMetadata(format: .jpeg)
        }

        // Image filters
        if hasImages && !hasVideos {
            if lower.contains("black and white") || lower.contains("grayscale") || lower.contains("monochrome") || lower.contains("흑백") {
                return .applyImageFilter(style: .mono)
            }
            if lower.contains("sepia") || lower.contains("세피아") {
                return .applyImageFilter(style: .sepia)
            }
            if lower.contains("vivid") || lower.contains("생생") || lower.contains("채도") {
                return .applyImageFilter(style: .vivid)
            }
            if lower.contains("warm") || lower.contains("따뜻") {
                return .applyImageFilter(style: .warm)
            }
            if lower.contains("auto enhance") || lower.contains("enhance") || lower.contains("자동 보정") || lower.contains("보정") {
                return .applyImageFilter(style: .autoEnhance)
            }
            if lower.contains("blur") || lower.contains("블러") || lower.contains("흐리") {
                return .applyImageFilter(style: .blur)
            }
            if lower.contains("sharpen") || lower.contains("선명") {
                return .applyImageFilter(style: .sharpen)
            }
            if lower.contains("flip") || lower.contains("mirror") || lower.contains("반전") {
                return .rotateOrFlipImages(degrees: 0, flipHorizontal: true)
            }
            if lower.contains("rotate") || lower.contains("회전") {
                let deg: Int
                if lower.contains("180") { deg = 180 }
                else if lower.contains("270") || lower.contains("left") || lower.contains("왼쪽") || lower.contains("반시계") { deg = 270 }
                else { deg = 90 }
                return .rotateOrFlipImages(degrees: deg, flipHorizontal: false)
            }
        }

        // Smart crop
        if lower.contains("크롭") || lower.contains("crop") || lower.contains("16:9") || lower.contains("9:16") || lower.contains("1:1") || lower.contains("4:5") {
            let ratio: SmartCropAspectRatioChoice
            if lower.contains("16:9") || lower.contains("유튜브") { ratio = .landscape16x9 }
            else if lower.contains("9:16") || lower.contains("릴스") || lower.contains("쇼츠") || lower.contains("세로") { ratio = .portrait9x16 }
            else if lower.contains("4:5") || lower.contains("인스타") { ratio = .social4x5 }
            else if lower.contains("4:3") { ratio = .classic4x3 }
            else { ratio = .square1x1 }
            return .smartCrop(aspectRatio: ratio, format: .jpeg)
        }

        // Resize / optimize images
        if hasImages && !hasVideos && (lower.contains("resize") || lower.contains("리사이즈") || lower.contains("optimize") || lower.contains("최적화")) {
            let res: MediaResolutionChoice
            if lower.contains("4k") || lower.contains("2160") { res = .uhd4K }
            else if lower.contains("1440") { res = .qhd1440p }
            else if lower.contains("720") { res = .hd720p }
            else if lower.contains("480") { res = .sd480p }
            else { res = .fhd1080p }

            let fmt: ImageOutputFormatChoice
            if lower.contains("png") { fmt = .png }
            else if lower.contains("jpg") || lower.contains("jpeg") { fmt = .jpeg }
            else if lower.contains("heic") { fmt = .heic }
            else if lower.contains("avif") { fmt = .avif }
            else { fmt = .webp }
            return .resizeImages(resolution: res, format: fmt, quality: .high)
        }

        // Best thumbnail / frames
        if lower.contains("최적 썸네일") || lower.contains("best thumbnail") || lower.contains("sharpest") || lower.contains("썸네일") || lower.contains("thumbnail") || lower.contains("frames") {
            if let count = firstInteger(in: lower), count >= 2, count <= 12 {
                return .extractMultipleFrames(count: count, format: .png)
            }
            return .pickBestThumbnail(format: .png)
        }

        // Merge videos
        if lower.contains("병합") || lower.contains("합치") || lower.contains("merge") || lower.contains("join") || lower.contains("stitch") {
            if hasVideos && fileCount >= 2 { return .mergeVideoClips }
        }

        // Video speed
        if lower.contains("배속") || lower.contains("슬로우") || lower.contains("타임랩스") || lower.contains("slow") || lower.contains("speed") || lower.contains("timelapse") {
            if lower.contains("0.25") { return .changeVideoSpeed(speed: .x0_25) }
            if lower.contains("0.5") || lower.contains("슬로우") || lower.contains("slow") { return .changeVideoSpeed(speed: .x0_5) }
            if lower.contains("1.5") { return .changeVideoSpeed(speed: .x1_5) }
            if lower.contains("3배") || lower.contains("3x") { return .changeVideoSpeed(speed: .x3_0) }
            if lower.contains("4배") || lower.contains("4x") { return .changeVideoSpeed(speed: .x4_0) }
            return .changeVideoSpeed(speed: .x2_0)
        }

        // Trim video
        if lower.contains("구간") || lower.contains("trim") || lower.contains("cut") {
            let nums = allDoubles(in: lower)
            if nums.count >= 2 {
                return .trimVideo(startSeconds: nums[0], endSeconds: max(nums[0] + 0.5, nums[1]))
            }
            if nums.count == 1 {
                return .trimVideo(startSeconds: 0, endSeconds: max(1.0, nums[0]))
            }
            return .trimVideo(startSeconds: 0, endSeconds: 10)
        }

        // Compress under target MB
        if lower.contains("mb") || lower.contains("메가") || lower.contains("디스코드") || lower.contains("discord") {
            let mb = allDoubles(in: lower).first ?? 10.0
            if hasVideos { return .compressVideoToTargetSize(targetMB: max(1.0, min(mb, 4096.0))) }
        }

        // Podcast preset
        if lower.contains("podcast") || lower.contains("팟캐스트") {
            return .applyPreset(preset: .podcastVoice)
        }

        // GIF
        if lower.contains("움짤") || lower.contains("gif") {
            if hasVideos { return .createGIF(resolution: .hd720p, fps: .fps15, speed: .x1_5) }
        }

        // Lossless remux
        if lower.contains("리먹스") || lower.contains("remux") || lower.contains("무손실") || lower.contains("재인코딩 없이") || lower.contains("without re-encoding") {
            if hasVideos {
                let container: RemuxContainerChoice = lower.contains("mov") ? .mov : (lower.contains("mkv") ? .mkv : .mp4)
                return .remuxVideo(container: container)
            }
        }

        // Extract audio / audio conversion
        if lower.contains("오디오 추출") || lower.contains("소리만") || lower.contains("음성만") || lower.contains("음원")
            || (lower.contains("extract") && (lower.contains("audio") || lower.contains("sound") || lower.contains("mp3") || lower.contains("m4a") || lower.contains("wav") || lower.contains("flac"))) {
            let fmt: AudioOutputFormatChoice = lower.contains("flac") ? .flac
                : (lower.contains("wav") ? .wav
                    : (lower.contains("mp3") ? .mp3
                        : (lower.contains("opus") ? .opus : .m4a)))
            return .extractAudio(format: fmt)
        }

        // Inspect
        if lower.contains("분석") || lower.contains("정보") || lower.contains("inspect") || lower.contains("코덱") || (lower.contains("용량") && !lower.contains("줄")) {
            return .inspectBatch
        }

        let bucketCount = (hasVideos ? 1 : 0) + (hasImages ? 1 : 0) + (hasAudio ? 1 : 0)
        if bucketCount >= 2 {
            let vFmt: VideoOutputFormatChoice = lower.contains("mov") ? .mov : (lower.contains("mkv") ? .mkv : .mp4)
            let iFmt: ImageOutputFormatChoice = lower.contains("png") ? .png : (lower.contains("jpg") || lower.contains("jpeg") ? .jpeg : .webp)
            let aFmt: AudioOutputFormatChoice = lower.contains("mp3") ? .mp3 : (lower.contains("flac") ? .flac : (lower.contains("wav") ? .wav : .m4a))
            return .convertMixedBatch(videoFormat: vFmt, imageFormat: iFmt, audioFormat: aFmt)
        }
        return .smartConvert
    }

    private nonisolated static func resolutionChoice(from raw: String?) -> MediaResolutionChoice? {
        guard let raw = raw?.lowercased() else { return nil }
        if raw.contains("4k") || raw.contains("2160") { return .uhd4K }
        if raw.contains("1440") { return .qhd1440p }
        if raw.contains("1080") { return .fhd1080p }
        if raw.contains("720") { return .hd720p }
        if raw.contains("480") { return .sd480p }
        return nil
    }

    private nonisolated static func detectLanguageCode(in lower: String) -> String? {
        if lower.contains("한국어") || lower.contains("korean") { return "ko-KR" }
        if lower.contains("영어") || lower.contains("english") { return "en-US" }
        if lower.contains("일본어") || lower.contains("japanese") { return "ja-JP" }
        if lower.contains("중국어") || lower.contains("chinese") { return "zh-CN" }
        return nil
    }

    private nonisolated static func detectAnyFormatToken(in lower: String) -> String? {
        let tokens = ["mp4", "mov", "mkv", "webm", "gif", "webp", "png", "jpeg", "jpg", "heic", "avif", "mp3", "m4a", "flac", "wav", "opus"]
        return tokens.first { lower.contains($0) }
    }

    private nonisolated static func nearestVideoSpeed(_ value: Double) -> VideoPlaybackSpeedChoice {
        VideoPlaybackSpeedChoice.allCases.min(by: { abs($0.multiplier - value) < abs($1.multiplier - value) }) ?? .x2_0
    }

    private nonisolated static func firstInteger(in text: String) -> Int? {
        let digits = text.split { !$0.isNumber }
        return digits.first.flatMap { Int($0) }
    }

    private nonisolated static func allDoubles(in text: String) -> [Double] {
        var results: [Double] = []
        var current = ""
        for ch in text {
            if ch.isNumber || ch == "." {
                current.append(ch)
            } else if !current.isEmpty {
                if let val = Double(current) { results.append(val) }
                current = ""
            }
        }
        if !current.isEmpty, let val = Double(current) { results.append(val) }
        return results
    }
}

#if canImport(FoundationModels)
@Generable(description: "Structured Studio task plan routed from a user's natural-language request.")
private struct GenerableStudioActionPlan {
    @Guide(description: "Exact Studio action token.", .anyOf([
        "removeBackground", "extractTextOCR", "pickBestThumbnail", "extractMultipleFrames",
        "smartCrop", "trimVideo", "changeVideoSpeed", "mergeVideoClips",
        "muteVideo", "muxVideoAndAudio", "applyImageFilter", "rotateOrFlipImages",
        "resizeImages", "applyPreset", "transcribeSpeech", "generateSubtitlesSRT",
        "combineImagesToPDF", "stripMetadata", "compressVideoToTargetSize", "createGIF",
        "remuxVideo", "extractAudio", "compareFiles", "checkCompatibility",
        "inspectBatch", "convertMixedBatch", "smartConvert"
    ]))
    var action: String

    @Guide(description: "Optional second chained action ONLY if user asked for two sequential tasks.")
    var followUpAction: String?

    @Guide(description: "For removeBackground: true to crop tightly around subject.")
    var cropToSubject: Bool?

    @Guide(description: "For smartCrop: target aspect ratio.", .anyOf(["1:1", "16:9", "9:16", "4:3", "4:5"]))
    var aspectRatio: String?

    @Guide(description: "For applyImageFilter: filter style.", .anyOf(["mono", "vivid", "warm", "sepia", "autoEnhance", "blur", "sharpen"]))
    var imageFilter: String?

    @Guide(description: "For rotateOrFlipImages: clockwise rotation degrees (90, 180, or 270).")
    var rotationDegrees: Int?

    @Guide(description: "For rotateOrFlipImages: true to flip horizontally.")
    var flipHorizontal: Bool?

    @Guide(description: "For resizeImages: target resolution like 1080p, 720p, or 4K.")
    var resolution: String?

    @Guide(description: "For resizeImages or convertMixedBatch: target image format (webp, png, jpeg, heic, avif).")
    var imageFormat: String?

    @Guide(description: "For applyPreset: preset identifier.")
    var preset: String?

    @Guide(description: "For trimVideo or extractTextOCR: start or target timestamp in seconds.")
    var startSeconds: Double?

    @Guide(description: "For trimVideo: end timestamp in seconds.")
    var endSeconds: Double?

    @Guide(description: "For changeVideoSpeed: playback speed multiplier (0.25 to 4.0).")
    var speedMultiplier: Double?

    @Guide(description: "For extractMultipleFrames: number of frames (2 to 12).")
    var frameCount: Int?

    @Guide(description: "For compressVideoToTargetSize: target file size in megabytes.")
    var targetSizeMB: Double?

    @Guide(description: "For remuxVideo, checkCompatibility, or convertMixedBatch: target video container (mp4, mov, mkv).")
    var containerFormat: String?

    @Guide(description: "For extractAudio or convertMixedBatch: target audio format (mp3, m4a, flac, wav, opus).")
    var audioFormat: String?

    @Guide(description: "For transcribeSpeech or generateSubtitlesSRT: optional BCP-47 language code like ko-KR or en-US.")
    var languageCode: String?
}
#endif
