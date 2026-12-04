import AppIntents
import Foundation
import Observation
import UniformTypeIdentifiers
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Studio Suggestion Item (Dynamic Prompt & Siri Showcase)

struct StudioSuggestionItem: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let prompt: String
    let siriHint: String
    let systemImage: String
    let category: String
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
    }

    func removeFile(_ url: URL) {
        let path = url.standardizedFileURL.path(percentEncoded: false)
        attachedURLs.removeAll { $0.standardizedFileURL.path(percentEncoded: false) == path }
        if let scoped = activeSecurityScopedURLs.removeValue(forKey: path) {
            scoped.stopAccessingSecurityScopedResource()
        }
    }

    func clearFiles() {
        guard !isRunning else { return }
        attachedURLs.removeAll()
        for url in activeSecurityScopedURLs.values {
            url.stopAccessingSecurityScopedResource()
        }
        activeSecurityScopedURLs.removeAll()
        latestResult = nil
        errorMessage = nil
        statusMessage = nil
    }

    /// Feeds one or more Studio output files right back into the workspace for chained transformations.
    func useOutputAsInput(_ urls: [URL]) {
        guard !isRunning, !urls.isEmpty else { return }
        clearFiles()
        promptText = ""
        addFiles(urls)
    }

    func cancelExecution() {
        runningTask?.cancel()
        runningTask = nil
        isRunning = false
        statusMessage = nil
    }

    // MARK: - Dynamic Context-Aware Suggestions & Siri Examples

    var dynamicSuggestions: [StudioSuggestionItem] {
        if attachedURLs.isEmpty {
            return [
                StudioSuggestionItem(
                    id: "showcase-bg",
                    title: String(localized: "Remove Background"),
                    prompt: String(localized: "Remove background and save as transparent PNG"),
                    siriHint: String(localized: "\"Remove background from this photo with MyConverter\""),
                    systemImage: "person.and.background.dotted",
                    category: String(localized: "Vision")
                ),
                StudioSuggestionItem(
                    id: "showcase-srt",
                    title: String(localized: "Generate SRT Subtitles"),
                    prompt: String(localized: "Generate SRT subtitles from this video"),
                    siriHint: String(localized: "\"Generate SRT subtitles for this video with MyConverter\""),
                    systemImage: "captions.bubble",
                    category: String(localized: "Speech")
                ),
                StudioSuggestionItem(
                    id: "showcase-compress",
                    title: String(localized: "Compress Under 10 MB"),
                    prompt: String(localized: "Compress this video under 10 MB as MP4"),
                    siriHint: String(localized: "\"Compress a video with MyConverter\""),
                    systemImage: "arrow.down.right.and.arrow.up.left",
                    category: String(localized: "Video")
                ),
                StudioSuggestionItem(
                    id: "showcase-pdf",
                    title: String(localized: "Combine Images to PDF"),
                    prompt: String(localized: "Combine these images into a single PDF"),
                    siriHint: String(localized: "\"Combine these photos into a PDF with MyConverter\""),
                    systemImage: "doc.richtext",
                    category: String(localized: "PDF")
                ),
                StudioSuggestionItem(
                    id: "showcase-ocr",
                    title: String(localized: "Extract Text (OCR)"),
                    prompt: String(localized: "Extract all visible text from this image"),
                    siriHint: String(localized: "\"Extract text from this image with MyConverter\""),
                    systemImage: "text.viewfinder",
                    category: String(localized: "Vision")
                ),
                StudioSuggestionItem(
                    id: "showcase-privacy",
                    title: String(localized: "Strip GPS & EXIF"),
                    prompt: String(localized: "Remove GPS location and EXIF metadata"),
                    siriHint: String(localized: "\"Remove location metadata from these photos with MyConverter\""),
                    systemImage: "hand.raised.shield",
                    category: String(localized: "Privacy")
                )
            ]
        }

        var items: [StudioSuggestionItem] = []

        if hasImages && !hasVideos && !hasAudio {
            items.append(contentsOf: [
                StudioSuggestionItem(
                    id: "img-nobg",
                    title: String(localized: "Remove Background"),
                    prompt: String(localized: "Remove background as transparent PNG"),
                    siriHint: String(localized: "\"Remove image background with MyConverter\""),
                    systemImage: "person.and.background.dotted",
                    category: String(localized: "Vision")
                ),
                StudioSuggestionItem(
                    id: "img-ocr",
                    title: String(localized: "Extract Text (OCR)"),
                    prompt: String(localized: "Read and extract all text from this image"),
                    siriHint: String(localized: "\"Extract text from this image with MyConverter\""),
                    systemImage: "text.viewfinder",
                    category: String(localized: "Vision")
                ),
                StudioSuggestionItem(
                    id: "img-exif",
                    title: String(localized: "Remove GPS & EXIF"),
                    prompt: String(localized: "Strip GPS location and EXIF metadata"),
                    siriHint: String(localized: "\"Remove location metadata with MyConverter\""),
                    systemImage: "hand.raised.shield",
                    category: String(localized: "Privacy")
                ),
                StudioSuggestionItem(
                    id: "img-crop-square",
                    title: String(localized: "Smart Crop 1:1"),
                    prompt: String(localized: "Smart crop to 1:1 square around subject"),
                    siriHint: String(localized: "\"Smart crop this photo to 1:1 with MyConverter\""),
                    systemImage: "crop",
                    category: String(localized: "Vision")
                ),
                StudioSuggestionItem(
                    id: "img-pdf",
                    title: String(localized: "Combine to PDF"),
                    prompt: String(localized: "Combine images into a PDF document"),
                    siriHint: String(localized: "\"Combine these photos into a PDF with MyConverter\""),
                    systemImage: "doc.richtext",
                    category: String(localized: "PDF")
                ),
                StudioSuggestionItem(
                    id: "img-webp",
                    title: String(localized: "Web Optimize (WebP)"),
                    prompt: String(localized: "Convert to high-quality WebP for web"),
                    siriHint: String(localized: "\"Convert image to WebP with MyConverter\""),
                    systemImage: "globe",
                    category: String(localized: "Convert")
                )
            ])
        } else if hasVideos && !hasImages && !hasAudio {
            items.append(contentsOf: [
                StudioSuggestionItem(
                    id: "vid-10mb",
                    title: String(localized: "Compress Under 10 MB"),
                    prompt: String(localized: "Compress video under 10 MB for Discord"),
                    siriHint: String(localized: "\"Compress video under 10 MB with MyConverter\""),
                    systemImage: "arrow.down.right.and.arrow.up.left",
                    category: String(localized: "Compress")
                ),
                StudioSuggestionItem(
                    id: "vid-best-thumb",
                    title: String(localized: "AI Best Thumbnail"),
                    prompt: String(localized: "Pick the best-looking thumbnail from this video"),
                    siriHint: String(localized: "\"Pick best video thumbnail with MyConverter\""),
                    systemImage: "photo.badge.checkmark",
                    category: String(localized: "Vision")
                ),
                StudioSuggestionItem(
                    id: "vid-srt",
                    title: String(localized: "Generate SRT Subtitles"),
                    prompt: String(localized: "Generate SRT subtitles for this video"),
                    siriHint: String(localized: "\"Generate SRT subtitles with MyConverter\""),
                    systemImage: "captions.bubble",
                    category: String(localized: "Speech")
                ),
                StudioSuggestionItem(
                    id: "vid-gif",
                    title: String(localized: "Make Animated GIF"),
                    prompt: String(localized: "Make a smooth 720p 15fps GIF at 1.5x speed"),
                    siriHint: String(localized: "\"Create GIF from video with MyConverter\""),
                    systemImage: "sparkles.tv",
                    category: String(localized: "GIF")
                ),
                StudioSuggestionItem(
                    id: "vid-speed",
                    title: String(localized: "2x Fast Forward"),
                    prompt: String(localized: "Speed up this video to 2x"),
                    siriHint: String(localized: "\"Change video speed to 2x with MyConverter\""),
                    systemImage: "forward.fill",
                    category: String(localized: "Edit")
                ),
                StudioSuggestionItem(
                    id: "vid-audio",
                    title: String(localized: "Extract MP3 Audio"),
                    prompt: String(localized: "Extract MP3 audio from this video"),
                    siriHint: String(localized: "\"Extract MP3 audio with MyConverter\""),
                    systemImage: "waveform",
                    category: String(localized: "Audio")
                )
            ])
            if videoCount >= 2 {
                items.insert(
                    StudioSuggestionItem(
                        id: "vid-merge",
                        title: String(localized: "Merge \(videoCount) Clips"),
                        prompt: String(localized: "Merge these video clips into one MP4"),
                        siriHint: String(localized: "\"Merge video clips with MyConverter\""),
                        systemImage: "film.stack",
                        category: String(localized: "Assemble")
                    ),
                    at: 0
                )
            }
        } else if hasAudio && !hasVideos && !hasImages {
            items.append(contentsOf: [
                StudioSuggestionItem(
                    id: "aud-transcribe",
                    title: String(localized: "Transcribe Speech"),
                    prompt: String(localized: "Transcribe spoken audio into text"),
                    siriHint: String(localized: "\"Transcribe audio with MyConverter\""),
                    systemImage: "waveform.badge.mic",
                    category: String(localized: "Speech")
                ),
                StudioSuggestionItem(
                    id: "aud-srt",
                    title: String(localized: "Generate SRT Subtitles"),
                    prompt: String(localized: "Generate timestamped SRT subtitles"),
                    siriHint: String(localized: "\"Generate SRT subtitles with MyConverter\""),
                    systemImage: "captions.bubble",
                    category: String(localized: "Speech")
                ),
                StudioSuggestionItem(
                    id: "aud-podcast",
                    title: String(localized: "Podcast Mono MP3"),
                    prompt: String(localized: "Convert to mono 128 Kbps MP3 for podcast"),
                    siriHint: String(localized: "\"Extract MP3 audio with MyConverter\""),
                    systemImage: "mic.fill",
                    category: String(localized: "Preset")
                ),
                StudioSuggestionItem(
                    id: "aud-flac",
                    title: String(localized: "Lossless FLAC"),
                    prompt: String(localized: "Convert to lossless FLAC"),
                    siriHint: String(localized: "\"Extract FLAC audio with MyConverter\""),
                    systemImage: "waveform",
                    category: String(localized: "Convert")
                )
            ])
        } else {
            // Mixed media batch
            items.append(contentsOf: [
                StudioSuggestionItem(
                    id: "mix-batch",
                    title: String(localized: "Convert Mixed Batch"),
                    prompt: String(localized: "Convert videos to MP4, images to WebP, and audio to M4A"),
                    siriHint: String(localized: "\"Convert mixed media batch with MyConverter\""),
                    systemImage: "square.stack.3d.up.fill",
                    category: String(localized: "Batch")
                ),
                StudioSuggestionItem(
                    id: "mix-inspect",
                    title: String(localized: "Inspect Batch Summary"),
                    prompt: String(localized: "Inspect total size, duration, HDR, and codecs"),
                    siriHint: String(localized: "\"Inspect media batch summary with MyConverter\""),
                    systemImage: "doc.text.magnifyingglass",
                    category: String(localized: "Info")
                )
            ])
        }

        return items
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

        errorMessage = nil
        latestResult = nil
        isRunning = true
        statusMessage = String(localized: "Understanding your request…")

        runningTask = Task { [weak self] in
            guard let self else { return }
            do {
                let action = await StudioNaturalLanguageRouter.route(
                    prompt: trimmed,
                    fileCount: urls.count,
                    hasVideos: hasVid,
                    hasImages: hasImg,
                    hasAudio: hasAud
                )
                try Task.checkCancellation()
                self.statusMessage = action.progressLabel

                let intentFiles = urls.map { url in
                    let ext = url.pathExtension
                    let type = UTType(filenameExtension: ext) ?? .item
                    return IntentFile(fileURL: url, filename: url.lastPathComponent, type: type)
                }

                let executionResult = try await Self.execute(action: action, files: intentFiles, originalPrompt: trimmed)
                try Task.checkCancellation()

                self.latestResult = executionResult
                self.statusMessage = nil
                self.isRunning = false
            } catch is CancellationError {
                self.statusMessage = nil
                self.isRunning = false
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

    // MARK: - Intent Execution Bridge (100% Shared Logic with Siri Intents)

    private nonisolated static func execute(
        action: StudioResolvedAction,
        files: [IntentFile],
        originalPrompt: String
    ) async throws -> StudioExecutionResult {
        switch action {
        case let .removeBackground(cropToSubject):
            let intent = RemoveImageBackgroundIntent()
            intent.inputFiles = files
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
            let intent = ExtractBestVideoThumbnailIntent()
            intent.inputFile = files[0]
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
            let intent = ExtractMultipleVideoFramesIntent()
            intent.inputFile = files[0]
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
            let intent = SmartCropImageIntent()
            intent.inputFiles = files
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
            let intent = TrimVideoClipIntent()
            intent.inputFile = files[0]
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
            let intent = ChangeVideoSpeedIntent()
            intent.inputFile = files[0]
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
            let intent = MergeVideoClipsIntent()
            intent.inputFiles = files
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value.map { [$0] } ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Merged \(files.count) video clips into a single MP4."),
                actionLabel: String(localized: "Merge Videos"),
                systemImage: "film.stack",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .transcribeSpeech(languageCode):
            let intent = TranscribeMediaIntent()
            intent.inputFile = files[0]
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
            let intent = GenerateVideoSubtitlesIntent()
            intent.inputFile = files[0]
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
            let intent = CombineImagesToPDFIntent()
            intent.inputFiles = files
            intent.documentName = documentName
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value.map { [$0] } ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Combined \(files.count) image(s) into a multi-page PDF."),
                actionLabel: String(localized: "Images to PDF"),
                systemImage: "doc.richtext",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .stripMetadata(format):
            let intent = StripImageMetadataIntent()
            intent.inputFiles = files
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
            let intent = CompressVideoToTargetSizeIntent()
            intent.inputFiles = files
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
            let intent = CreateGIFFromVideoIntent()
            intent.inputFiles = files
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
            let intent = RemuxVideoContainerIntent()
            intent.inputFiles = files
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

        case .convertMixedBatch:
            let intent = ConvertMixedMediaBatchIntent()
            intent.inputFiles = files
            intent.videoFormat = .mp4
            intent.imageFormat = .webp
            intent.audioFormat = .m4a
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

// MARK: - Studio Action Routing (On-Device FoundationModels + Deterministic Fallback)

private enum StudioResolvedAction: Sendable {
    case removeBackground(cropToSubject: Bool)
    case extractTextOCR(timestampSeconds: Double?)
    case pickBestThumbnail(format: ThumbnailImageFormatChoice)
    case extractMultipleFrames(count: Int, format: ThumbnailImageFormatChoice)
    case smartCrop(aspectRatio: SmartCropAspectRatioChoice, format: ThumbnailImageFormatChoice)
    case trimVideo(startSeconds: Double, endSeconds: Double)
    case changeVideoSpeed(speed: VideoPlaybackSpeedChoice)
    case mergeVideoClips
    case transcribeSpeech(languageCode: String?)
    case generateSubtitlesSRT(languageCode: String?)
    case combineImagesToPDF(documentName: String?)
    case stripMetadata(format: ThumbnailImageFormatChoice)
    case compressVideoToTargetSize(targetMB: Double)
    case createGIF(resolution: MediaResolutionChoice, fps: VideoFrameRateChoice, speed: GIFSpeedChoice)
    case remuxVideo(container: RemuxContainerChoice)
    case extractAudio(format: AudioOutputFormatChoice)
    case inspectBatch
    case convertMixedBatch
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
        case .transcribeSpeech: String(localized: "Transcribing speech on-device…")
        case .generateSubtitlesSRT: String(localized: "Generating SRT subtitles…")
        case .combineImagesToPDF: String(localized: "Building PDF document…")
        case .stripMetadata: String(localized: "Removing GPS & EXIF metadata…")
        case .compressVideoToTargetSize: String(localized: "Compressing video to target size…")
        case .createGIF: String(localized: "Creating animated GIF…")
        case .remuxVideo: String(localized: "Remuxing video container…")
        case .extractAudio: String(localized: "Extracting audio track…")
        case .inspectBatch: String(localized: "Inspecting media files…")
        case .convertMixedBatch: String(localized: "Converting mixed media batch…")
        case .smartConvert: String(localized: "Running smart conversion…")
        }
    }
}

private enum StudioNaturalLanguageRouter {
    nonisolated static func route(
        prompt: String,
        fileCount: Int,
        hasVideos: Bool,
        hasImages: Bool,
        hasAudio: Bool
    ) async -> StudioResolvedAction {
        #if canImport(FoundationModels)
        if SmartPresetAssistant.availability == .available {
            let instructions = """
            You route a user's natural-language media task into one exact Studio tool action.
            Attached files: count=\(fileCount), hasVideos=\(hasVideos), hasImages=\(hasImages), hasAudio=\(hasAudio).
            Pick the SINGLE best action token from the allowed list:
            - removeBackground: remove photo background / cutout / transparent PNG / 누끼 / 배경 제거
            - extractTextOCR: read or extract visible text from image, screenshot, or video / OCR / 글자 추출
            - pickBestThumbnail: pick the best/sharpest/nicest thumbnail from a video / 최적 썸네일
            - extractMultipleFrames: extract multiple frames or storyboard thumbnails (set count 2..12)
            - smartCrop: crop image to 1:1, 16:9, 9:16, 4:3, or 4:5 around subject / 스마트 크롭
            - trimVideo: trim/cut video between startSeconds and endSeconds / 구간 자르기
            - changeVideoSpeed: slow motion (0.25x..0.75x) or fast forward/timelapse (1.25x..4x) / 배속
            - mergeVideoClips: merge/join 2+ video clips into one MP4 / 영상 합치기
            - transcribeSpeech: transcribe spoken audio/video to text / 받아쓰기 / 음성 전사
            - generateSubtitlesSRT: create .srt subtitles/captions from video or audio / 자막 / SRT
            - combineImagesToPDF: combine images/screenshots into a PDF / PDF 만들기
            - stripMetadata: remove GPS location or EXIF camera metadata / 위치 정보 제거 / 메타데이터 삭제
            - compressVideoToTargetSize: compress video under a specific MB limit (set targetMB) / 용량 줄이기
            - createGIF: turn video into animated GIF / 움짤
            - remuxVideo: fast lossless container-only swap (MP4/MOV/MKV) without re-encoding / 무손실 리먹스
            - extractAudio: extract audio track from video or convert audio (MP3/M4A/FLAC/WAV/Opus)
            - inspectBatch: inspect metadata, codecs, HDR, total size, or duration without converting
            - convertMixedBatch: convert a mixed batch of videos + images + audio together
            - smartConvert: general format/resolution/quality conversion
            """
            if let response = try? await LanguageModelSession(instructions: instructions).respond(
                to: prompt,
                generating: GenerableStudioActionPlan.self,
                options: GenerationOptions(samplingMode: .greedy)
            ) {
                return resolvePlan(response.content, fileCount: fileCount)
            }
        }
        #endif

        return deterministicRoute(
            prompt: prompt,
            fileCount: fileCount,
            hasVideos: hasVideos,
            hasImages: hasImages,
            hasAudio: hasAudio
        )
    }

    #if canImport(FoundationModels)
    private nonisolated static func resolvePlan(
        _ plan: GenerableStudioActionPlan,
        fileCount: Int
    ) -> StudioResolvedAction {
        switch plan.action {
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
        case "inspectBatch":
            return .inspectBatch
        case "convertMixedBatch":
            return .convertMixedBatch
        default:
            return .smartConvert
        }
    }
    #endif

    private nonisolated static func deterministicRoute(
        prompt: String,
        fileCount: Int,
        hasVideos: Bool,
        hasImages: Bool,
        hasAudio: Bool
    ) -> StudioResolvedAction {
        let lower = prompt.lowercased()

        if lower.contains("배경") || lower.contains("누끼") || lower.contains("background") || lower.contains("cutout") {
            let crop = lower.contains("타이트") || lower.contains("자르") || lower.contains("crop") || lower.contains("sticker")
            return .removeBackground(cropToSubject: crop)
        }
        if lower.contains("srt") || lower.contains("자막") || lower.contains("subtitle") || lower.contains("caption") {
            return .generateSubtitlesSRT(languageCode: nil)
        }
        if lower.contains("받아쓰") || lower.contains("전사") || lower.contains("transcrib") || lower.contains("speech to text") {
            return .transcribeSpeech(languageCode: nil)
        }
        if lower.contains("ocr") || lower.contains("글자") || lower.contains("텍스트 추출") || lower.contains("extract text") || lower.contains("read text") {
            return .extractTextOCR(timestampSeconds: nil)
        }
        if lower.contains("pdf") {
            return .combineImagesToPDF(documentName: nil)
        }
        if lower.contains("exif") || lower.contains("gps") || lower.contains("위치") || lower.contains("메타데이터") || lower.contains("metadata") || lower.contains("privacy") {
            return .stripMetadata(format: .jpeg)
        }
        if lower.contains("크롭") || lower.contains("crop") || lower.contains("16:9") || lower.contains("9:16") || lower.contains("1:1") || lower.contains("4:5") {
            let ratio: SmartCropAspectRatioChoice
            if lower.contains("16:9") || lower.contains("유튜브") { ratio = .landscape16x9 }
            else if lower.contains("9:16") || lower.contains("릴스") || lower.contains("쇼츠") || lower.contains("세로") { ratio = .portrait9x16 }
            else if lower.contains("4:5") || lower.contains("인스타") { ratio = .social4x5 }
            else if lower.contains("4:3") { ratio = .classic4x3 }
            else { ratio = .square1x1 }
            return .smartCrop(aspectRatio: ratio, format: .jpeg)
        }
        if lower.contains("최적 썸네일") || lower.contains("best thumbnail") || lower.contains("best-looking") || lower.contains("썸네일") || lower.contains("thumbnail") {
            if let count = firstInteger(in: lower), count >= 2, count <= 12 {
                return .extractMultipleFrames(count: count, format: .png)
            }
            return .pickBestThumbnail(format: .png)
        }
        if lower.contains("병합") || lower.contains("합치") || lower.contains("merge") || lower.contains("join") || lower.contains("stitch") {
            if hasVideos && fileCount >= 2 { return .mergeVideoClips }
        }
        if lower.contains("배속") || lower.contains("슬로우") || lower.contains("타임랩스") || lower.contains("slow") || lower.contains("speed") || lower.contains("timelapse") {
            if lower.contains("0.25") { return .changeVideoSpeed(speed: .x0_25) }
            if lower.contains("0.5") || lower.contains("슬로우") || lower.contains("slow") { return .changeVideoSpeed(speed: .x0_5) }
            if lower.contains("1.5") { return .changeVideoSpeed(speed: .x1_5) }
            if lower.contains("3배") || lower.contains("3x") { return .changeVideoSpeed(speed: .x3_0) }
            if lower.contains("4배") || lower.contains("4x") { return .changeVideoSpeed(speed: .x4_0) }
            return .changeVideoSpeed(speed: .x2_0)
        }
        if lower.contains("구간") || lower.contains("trim") || lower.contains("cut") {
            let nums = allDoubles(in: lower)
            if nums.count >= 2 {
                return .trimVideo(startSeconds: nums[0], endSeconds: max(nums[0] + 0.5, nums[1]))
            }
            return .trimVideo(startSeconds: 0, endSeconds: 10)
        }
        if lower.contains("mb") || lower.contains("메가") || lower.contains("디스코드") || lower.contains("discord") {
            let mb = allDoubles(in: lower).first ?? 10.0
            if hasVideos { return .compressVideoToTargetSize(targetMB: max(1.0, min(mb, 4096.0))) }
        }
        if lower.contains("움짤") || lower.contains("gif") {
            if hasVideos { return .createGIF(resolution: .hd720p, fps: .fps15, speed: .x1_5) }
        }
        if lower.contains("리먹스") || lower.contains("remux") || lower.contains("무손실") || lower.contains("재인코딩 없이") {
            if hasVideos {
                let container: RemuxContainerChoice = lower.contains("mov") ? .mov : (lower.contains("mkv") ? .mkv : .mp4)
                return .remuxVideo(container: container)
            }
        }
        if lower.contains("오디오 추출") || lower.contains("소리만") || lower.contains("음성만") || lower.contains("음원")
            || (lower.contains("extract") && (lower.contains("audio") || lower.contains("sound"))) {
            let fmt: AudioOutputFormatChoice = lower.contains("flac") ? .flac
                : (lower.contains("wav") ? .wav
                    : (lower.contains("mp3") ? .mp3
                        : (lower.contains("opus") ? .opus : .m4a)))
            return .extractAudio(format: fmt)
        }
        if lower.contains("분석") || lower.contains("정보") || lower.contains("inspect") || lower.contains("코덱") || lower.contains("용량") && !lower.contains("줄") {
            return .inspectBatch
        }

        let bucketCount = (hasVideos ? 1 : 0) + (hasImages ? 1 : 0) + (hasAudio ? 1 : 0)
        if bucketCount >= 2 {
            return .convertMixedBatch
        }
        return .smartConvert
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
        "transcribeSpeech", "generateSubtitlesSRT", "combineImagesToPDF", "stripMetadata",
        "compressVideoToTargetSize", "createGIF", "remuxVideo", "extractAudio",
        "inspectBatch", "convertMixedBatch", "smartConvert"
    ]))
    var action: String

    @Guide(description: "For removeBackground: true to crop tightly around subject.")
    var cropToSubject: Bool?

    @Guide(description: "For smartCrop: target aspect ratio.", .anyOf(["1:1", "16:9", "9:16", "4:3", "4:5"]))
    var aspectRatio: String?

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

    @Guide(description: "For remuxVideo: target container (mp4, mov, or mkv).")
    var containerFormat: String?

    @Guide(description: "For extractAudio: target audio format (mp3, m4a, flac, wav, opus).")
    var audioFormat: String?

    @Guide(description: "For transcribeSpeech or generateSubtitlesSRT: optional BCP-47 language code like ko-KR or en-US.")
    var languageCode: String?
}
#endif
