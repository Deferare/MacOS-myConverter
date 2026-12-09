import Accelerate
import AppIntents
import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia
import CoreSpotlight
import Foundation
import ImageIO
import NaturalLanguage
import Observation
import UniformTypeIdentifiers


extension StudioWorkspaceModel {
    // MARK: - Intent & Native Engine Execution Bridge

    nonisolated static func execute(
        action: StudioResolvedAction,
        files: [IntentFile],
        originalPrompt: String,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> StudioExecutionResult {
        if action.requiresInputFiles && files.isEmpty {
            throw StudioAdvancedEngineError.missingRequiredFile(String(localized: "at least one file"))
        }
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
            let ocrCandidates = files.filter { isImageFile($0) || isVideoFile($0) || isPDFFile($0) }
            let targetFiles = Array((ocrCandidates.isEmpty ? files : ocrCandidates).prefix(6))
            var sections: [String] = []
            for (index, file) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let extracted: String
                if isPDFFile(file) {
                    extracted = (try await StudioAdvancedEngines.extractPDFText(
                        file,
                        startPage: nil,
                        endPage: nil
                    )).trimmingCharacters(in: .whitespacesAndNewlines)
                } else {
                    let intent = ExtractTextFromMediaIntent()
                    intent.inputFile = file
                    intent.timestampSeconds = timestampSeconds
                    let result = try await intent.perform()
                    if file.filename == targetFiles.first?.filename {
                        donate(intent)
                    }
                    extracted = (result.value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if !extracted.isEmpty {
                    sections.append(targetFiles.count > 1 ? "=== \(file.filename) ===\n\(extracted)" : extracted)
                }
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            let text = sections.joined(separator: "\n\n")
            return StudioExecutionResult(
                summary: text.isEmpty
                    ? String(localized: "No readable text was found.")
                    : (targetFiles.count > 1
                        ? String(localized: "Extracted text from \(sections.count) of \(targetFiles.count) files using Vision OCR.")
                        : String(localized: "Extracted text using on-device Vision OCR.")),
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
            let saved = try await StudioNativeMediaOperations.muteVideos(targetFiles, onSubProgress: onSubProgress)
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
            let saved = try await StudioNativeMediaOperations.applyImageFilter(style, to: targetFiles, onSubProgress: onSubProgress)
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
                flipHorizontal: flipHorizontal,
                onSubProgress: onSubProgress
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
            let mediaCandidates = files.filter { isAudioFile($0) || isVideoFile($0) }
            let targetFiles = Array((mediaCandidates.isEmpty ? [files[0]] : mediaCandidates).prefix(4))
            var sections: [String] = []
            for (index, mediaFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let intent = TranscribeMediaIntent()
                intent.inputFile = mediaFile
                intent.languageCode = languageCode
                let result = try await intent.perform()
                if mediaFile.filename == targetFiles.first?.filename {
                    donate(intent)
                }
                let transcript = (result.value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !transcript.isEmpty {
                    sections.append(targetFiles.count > 1 ? "=== \(mediaFile.filename) ===\n\(transcript)" : transcript)
                }
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            let text = sections.joined(separator: "\n\n")
            return StudioExecutionResult(
                summary: text.isEmpty
                    ? String(localized: "No speech was detected.")
                    : (targetFiles.count > 1
                        ? String(localized: "Transcribed \(sections.count) media file(s) on-device using Apple SpeechAnalyzer.")
                        : String(localized: "Transcribed audio on-device using Apple SpeechAnalyzer.")),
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

        case let .renderPDFToImages(format, startPage, endPage):
            let pdfFile = files.first(where: { isPDFFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.renderPDFToImages(
                pdfFile,
                format: format,
                startPage: startPage,
                endPage: endPage
            )
            return StudioExecutionResult(
                summary: String(localized: "Rendered \(saved.count) PDF page(s) as \(format.rawValue.uppercased()) images."),
                actionLabel: String(localized: "PDF to Images"),
                systemImage: "photo.on.rectangle.angled",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .mergePDFs:
            let pdfFiles = files.filter { isPDFFile($0) }
            let targetFiles = pdfFiles.count >= 2 ? pdfFiles : files
            let saved = try await StudioAdvancedEngines.mergePDFs(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Merged \(targetFiles.count) PDF documents into one PDF."),
                actionLabel: String(localized: "Merge PDFs"),
                systemImage: "doc.on.doc.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .extractPDFText(startPage, endPage):
            let pdfFiles = files.filter { isPDFFile($0) }
            let targetFiles = Array((pdfFiles.isEmpty ? [files[0]] : pdfFiles).prefix(6))
            var sections: [String] = []
            for (index, pdfFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let extracted = try await StudioAdvancedEngines.extractPDFText(
                    pdfFile,
                    startPage: startPage,
                    endPage: endPage
                ).trimmingCharacters(in: .whitespacesAndNewlines)
                if !extracted.isEmpty {
                    sections.append(targetFiles.count > 1 ? "=== \(pdfFile.filename) ===\n\(extracted)" : extracted)
                }
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            let text = sections.joined(separator: "\n\n")
            return StudioExecutionResult(
                summary: text.isEmpty
                    ? String(localized: "No readable text was found in this PDF.")
                    : (targetFiles.count > 1
                        ? String(localized: "Extracted text from \(sections.count) PDF document(s).")
                        : String(localized: "Extracted text from \(targetFiles[0].filename).")),
                actionLabel: String(localized: "PDF Text"),
                systemImage: "doc.text.magnifyingglass",
                textOutput: text,
                outputFiles: [],
                completedAt: .now
            )

        case .compressPDF:
            let pdfFiles = files.filter { isPDFFile($0) }
            let targetFiles = pdfFiles.isEmpty ? [files[0]] : pdfFiles
            var saved: [StudioOutputFile] = []
            for (index, pdfFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.compressPDF(pdfFile))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Compressed \(saved.count) PDF documents into smaller PDFs.")
                    : String(localized: "Compressed \(targetFiles[0].filename) into a smaller PDF."),
                actionLabel: String(localized: "Compress PDF"),
                systemImage: "arrow.down.right.and.arrow.up.left",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createImageCollage(format):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.count >= 2 ? imageFiles : files
            let saved = try await StudioAdvancedEngines.createImageCollage(targetFiles, format: format)
            return StudioExecutionResult(
                summary: String(localized: "Created a photo collage from \(targetFiles.count) image(s)."),
                actionLabel: String(localized: "Photo Collage"),
                systemImage: "rectangle.grid.2x2.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .watermarkImages(text):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.watermarkImages(targetFiles, text: text)
            return StudioExecutionResult(
                summary: String(localized: "Added watermark to \(saved.count) image(s)."),
                actionLabel: String(localized: "Watermark"),
                systemImage: "textformat",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createSlideshowVideo(secondsPerPhoto):
            let imageFiles = files.filter { isImageFile($0) }
            let audioFile = files.first(where: { isAudioFile($0) })
            let targetImages = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.createSlideshowVideo(
                imageFiles: targetImages,
                audioFile: audioFile,
                secondsPerPhoto: secondsPerPhoto
            )
            let desc = audioFile != nil
                ? String(localized: "Created a 1080p slideshow video from \(targetImages.count) photo(s) with soundtrack.")
                : String(localized: "Created a 1080p slideshow video from \(targetImages.count) photo(s).")
            return StudioExecutionResult(
                summary: desc,
                actionLabel: String(localized: "Photo Slideshow"),
                systemImage: "play.rectangle.on.rectangle.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .mergeAudioClips:
            let audioFiles = files.filter { isAudioFile($0) }
            let targetFiles = audioFiles.count >= 2 ? audioFiles : files
            let saved = try await StudioAdvancedEngines.mergeAudioClips(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Merged \(targetFiles.count) audio clips into one M4A."),
                actionLabel: String(localized: "Merge Audio"),
                systemImage: "waveform",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .trimAudio(startSeconds, endSeconds):
            let audioFile = files.first(where: { isAudioFile($0) }) ?? files[0]
            let trimmed = try await StudioAdvancedEngines.trimAudio(
                audioFile,
                startSeconds: startSeconds,
                endSeconds: endSeconds
            )
            return StudioExecutionResult(
                summary: String(localized: "Trimmed audio from \(String(format: "%.1fs", trimmed.start)) to \(String(format: "%.1fs", trimmed.end))."),
                actionLabel: String(localized: "Trim Audio"),
                systemImage: "scissors",
                textOutput: nil,
                outputFiles: [trimmed.output],
                completedAt: .now
            )

        case let .rotateVideo(degrees):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.rotateVideo(videoFile, clockwiseDegrees: degrees))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Rotated \(saved.count) videos by \(degrees)°.")
                    : String(localized: "Rotated \(targetFiles[0].filename) by \(degrees)°."),
                actionLabel: String(localized: "Rotate Video"),
                systemImage: "rotate.right",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .extractPDFPages(startPage, endPage, splitIndividually):
            let pdfFile = files.first(where: { isPDFFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.extractPDFPages(
                pdfFile,
                startPage: startPage,
                endPage: endPage,
                splitIndividually: splitIndividually
            )
            let label = splitIndividually ? String(localized: "Split PDF") : String(localized: "Extract PDF Pages")
            let desc = splitIndividually
                ? String(localized: "Split \(pdfFile.filename) into \(saved.count) separate PDF file(s).")
                : String(localized: "Extracted selected pages from \(pdfFile.filename).")
            return StudioExecutionResult(
                summary: desc,
                actionLabel: label,
                systemImage: "doc.on.doc",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createZIPArchive(archiveName):
            let saved = try await StudioAdvancedEngines.createZIPArchive(files, archiveName: archiveName)
            return StudioExecutionResult(
                summary: String(localized: "Bundled \(files.count) file(s) into \(saved.filename)."),
                actionLabel: String(localized: "ZIP Archive"),
                systemImage: "doc.zipper",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .padImagesToAspectRatio(aspectRatio, backgroundStyle):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.padImagesToAspectRatio(
                targetFiles,
                aspectRatio: aspectRatio,
                backgroundStyle: backgroundStyle
            )
            return StudioExecutionResult(
                summary: String(localized: "Fitted \(saved.count) image(s) to \(aspectRatio) with \(backgroundStyle) canvas."),
                actionLabel: String(localized: "Fit Canvas"),
                systemImage: "aspectratio",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .adjustAudioVolume(volumeMultiplier, fadeInSeconds, fadeOutSeconds):
            let audioFile = files.first(where: { isAudioFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.adjustAudioVolume(
                audioFile,
                volumeMultiplier: volumeMultiplier,
                fadeInSeconds: fadeInSeconds,
                fadeOutSeconds: fadeOutSeconds
            )
            return StudioExecutionResult(
                summary: String(localized: "Adjusted audio volume and fades for \(audioFile.filename)."),
                actionLabel: String(localized: "Audio Mix"),
                systemImage: "speaker.wave.3.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .blurFacesInImages(mosaic):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let res = try await StudioAdvancedEngines.blurFacesInImages(targetFiles, mosaic: mosaic)
            let styleLabel = mosaic ? String(localized: "Face Mosaic") : String(localized: "Face Blur")
            let summaryText = res.totalFacesDetected == 0
                ? String(localized: "No faces were detected in the provided image(s).")
                : String(localized: "Anonymized \(res.totalFacesDetected) face(s) across \(res.outputs.count) image(s).")
            return StudioExecutionResult(
                summary: summaryText,
                actionLabel: styleLabel,
                systemImage: "eye.slash.fill",
                textOutput: nil,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case .scanBarcodes:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let text = try await StudioAdvancedEngines.scanBarcodes(targetFiles)
            return StudioExecutionResult(
                summary: text.isEmpty
                    ? String(localized: "No QR codes or barcodes were detected.")
                    : String(localized: "Decoded QR / barcode content using Vision."),
                actionLabel: String(localized: "QR & Barcode Scan"),
                systemImage: "qrcode.viewfinder",
                textOutput: text,
                outputFiles: [],
                completedAt: .now
            )

        case let .generateQRCode(content):
            let saved = try StudioAdvancedEngines.generateQRCode(content: content)
            return StudioExecutionResult(
                summary: String(localized: "Generated a high-resolution QR code PNG."),
                actionLabel: String(localized: "QR Code"),
                systemImage: "qrcode",
                textOutput: content,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createVideoStoryboard(frameCount, format):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.createVideoStoryboard(
                videoFile,
                frameCount: frameCount,
                format: format
            )
            return StudioExecutionResult(
                summary: String(localized: "Created a \(frameCount)-frame storyboard grid from \(videoFile.filename)."),
                actionLabel: String(localized: "Video Storyboard"),
                systemImage: "rectangle.grid.3x2.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .captureVideoFrameAt(timestampSeconds, format):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let intent = ExtractVideoFrameIntent()
            intent.inputFile = videoFile
            intent.timestampSeconds = max(0, timestampSeconds)
            intent.outputFormat = format
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value.map { [$0] } ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Captured frame at \(String(format: "%.1fs", max(0, timestampSeconds))) as \(format.rawValue.uppercased())."),
                actionLabel: String(localized: "Capture Frame"),
                systemImage: "camera.viewfinder",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .modifyPDFPages(reverseOrder, removePageNumber):
            let pdfFile = files.first(where: { isPDFFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.modifyPDFPages(
                pdfFile,
                reverseOrder: reverseOrder,
                removePageNumber: removePageNumber
            )
            let label = reverseOrder ? String(localized: "Reverse PDF") : String(localized: "Edit PDF Pages")
            let desc = reverseOrder
                ? String(localized: "Reversed the page order of \(pdfFile.filename).")
                : String(localized: "Updated pages in \(pdfFile.filename).")
            return StudioExecutionResult(
                summary: desc,
                actionLabel: label,
                systemImage: "doc.badge.gearshape",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .readTextDocument(searchQuery, startLine, lineCount):
            let textFiles = files.filter { isTextDocumentFile($0) }
            let targetFiles = Array((textFiles.isEmpty ? [files[0]] : textFiles).prefix(6))
            var sections: [String] = []
            for (index, textFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let content = try StudioAdvancedEngines.readTextFileExcerpt(
                    textFile,
                    searchQuery: searchQuery,
                    startLine: startLine,
                    lineCount: lineCount
                ).trimmingCharacters(in: .whitespacesAndNewlines)
                if !content.isEmpty {
                    sections.append(targetFiles.count > 1 ? "=== \(textFile.filename) ===\n\(content)" : content)
                }
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            let text = sections.joined(separator: "\n\n")
            return StudioExecutionResult(
                summary: text.isEmpty
                    ? String(localized: "The selected text file is empty.")
                    : (targetFiles.count > 1
                        ? String(localized: "Read \(sections.count) text document(s) (\(text.count) characters).")
                        : String(localized: "Read \(targetFiles[0].filename) (\(text.count) characters).")),
                actionLabel: String(localized: "Read Document"),
                systemImage: "doc.plaintext",
                textOutput: text,
                outputFiles: [],
                completedAt: .now
            )

        case let .extractColorPalette(colorCount):
            let imageFile = files.first(where: { isImageFile($0) }) ?? files[0]
            let res = try await StudioAdvancedEngines.extractColorPalette(imageFile, colorCount: colorCount)
            return StudioExecutionResult(
                summary: String(localized: "Extracted \(res.hexList.count) dominant colors from \(imageFile.filename)."),
                actionLabel: String(localized: "Color Palette"),
                systemImage: "paintpalette.fill",
                textOutput: res.hexList.joined(separator: "  "),
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .reframeVideo(aspectRatio, backgroundStyle):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.reframeVideo(
                    videoFile,
                    aspectRatio: aspectRatio,
                    backgroundStyle: backgroundStyle
                ))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Reframed \(saved.count) videos to \(aspectRatio) with \(backgroundStyle) background.")
                    : String(localized: "Reframed \(targetFiles[0].filename) to \(aspectRatio) with \(backgroundStyle) background."),
                actionLabel: String(localized: "Reframe Video"),
                systemImage: "aspectratio.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .watermarkPDF(text):
            let pdfFiles = files.filter { isPDFFile($0) }
            let targetFiles = pdfFiles.isEmpty ? [files[0]] : pdfFiles
            var saved: [StudioOutputFile] = []
            for (index, pdfFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.watermarkPDF(pdfFile, text: text))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Stamped watermark across \(saved.count) PDF documents.")
                    : String(localized: "Stamped watermark across every page of \(targetFiles[0].filename)."),
                actionLabel: String(localized: "PDF Watermark"),
                systemImage: "doc.badge.gearshape",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createWaveformVideo(title):
            let audioFile = files.first(where: { isAudioFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.createWaveformPosterVideo(audioFile, title: title)
            return StudioExecutionResult(
                summary: String(localized: "Created a 1080p audio waveform video from \(audioFile.filename)."),
                actionLabel: String(localized: "Waveform Video"),
                systemImage: "waveform.circle.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .mixBackgroundMusic(musicVolume):
            guard let videoFile = files.first(where: { isVideoFile($0) }),
                  let audioFile = files.first(where: { isAudioFile($0) }) else {
                throw StudioNativeError.missingVideoAndAudioPair
            }
            let saved = try await StudioAdvancedEngines.mixBackgroundMusic(
                videoFile: videoFile,
                audioFile: audioFile,
                musicVolume: musicVolume
            )
            return StudioExecutionResult(
                summary: String(localized: "Mixed \(audioFile.filename) as background music onto \(videoFile.filename) while keeping original audio."),
                actionLabel: String(localized: "Mix BGM"),
                systemImage: "music.note.tv",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .replaceImageBackgroundColor(hexColor):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.replaceImageBackgroundColor(targetFiles, hexColor: hexColor)
            return StudioExecutionResult(
                summary: String(localized: "Replaced background with \(hexColor) on \(saved.count) image(s)."),
                actionLabel: String(localized: "Solid Background"),
                systemImage: "person.crop.square.filled.and.at.rectangle",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .rotatePDFPages(degrees):
            let pdfFiles = files.filter { isPDFFile($0) }
            let targetFiles = pdfFiles.isEmpty ? [files[0]] : pdfFiles
            var saved: [StudioOutputFile] = []
            for (index, pdfFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.rotatePDFPages(pdfFile, clockwiseDegrees: degrees))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Rotated all pages of \(saved.count) PDF documents by \(degrees)°.")
                    : String(localized: "Rotated all pages of \(targetFiles[0].filename) by \(degrees)°."),
                actionLabel: String(localized: "Rotate PDF"),
                systemImage: "rotate.right",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createSideBySideComparison(format):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.count >= 2 ? imageFiles : files
            let saved = try await StudioAdvancedEngines.createSideBySideComparison(targetFiles, format: format)
            return StudioExecutionResult(
                summary: String(localized: "Created a before/after side-by-side comparison image."),
                actionLabel: String(localized: "Side-by-Side Compare"),
                systemImage: "rectangle.split.2x1.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createGradientPoster(title, subtitle, aspectRatio, theme):
            let saved = try StudioAdvancedEngines.createGradientPosterImage(
                title: title,
                subtitle: subtitle,
                aspectRatio: aspectRatio,
                theme: theme
            )
            return StudioExecutionResult(
                summary: String(localized: "Created a \(aspectRatio) \(theme) poster card PNG."),
                actionLabel: String(localized: "Poster Card"),
                systemImage: "rectangle.portrait.on.rectangle.portrait.angled",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .loopVideo(repeatCount):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.loopVideo(videoFile, repeatCount: repeatCount)
            return StudioExecutionResult(
                summary: String(localized: "Looped \(videoFile.filename) \(max(2, min(repeatCount, 10)))× seamlessly."),
                actionLabel: String(localized: "Loop Video"),
                systemImage: "repeat",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .classifyImages:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let description = try await StudioAdvancedEngines.classifyImages(targetFiles)
            return StudioExecutionResult(
                summary: description.isEmpty
                    ? String(localized: "Could not classify objects in the provided image(s).")
                    : String(localized: "Analyzed visual scenes in \(targetFiles.count) image(s) using on-device Vision."),
                actionLabel: String(localized: "Vision Scene Analysis"),
                systemImage: "eye.fill",
                textOutput: description,
                outputFiles: [],
                completedAt: .now
            )

        case .createAppIconSet:
            let imageFile = files.first(where: { isImageFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.createAppIconSet(imageFile)
            return StudioExecutionResult(
                summary: String(localized: "Generated multi-size App Icon & Favicon PNG set (1024px down to 16px) in \(saved.filename)."),
                actionLabel: String(localized: "App Icon Set"),
                systemImage: "app.badge.checkmark",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .addVideoTextOverlay(text, position):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.addVideoTextOverlay(
                videoFile,
                text: text,
                position: position
            )
            return StudioExecutionResult(
                summary: String(localized: "Added text overlay to \(videoFile.filename) at \(position)."),
                actionLabel: String(localized: "Video Text Overlay"),
                systemImage: "textformat.abc",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .stitchImagesVertically(format):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.count >= 2 ? imageFiles : files
            let saved = try await StudioAdvancedEngines.stitchImagesVertically(targetFiles, format: format)
            return StudioExecutionResult(
                summary: String(localized: "Stitched \(targetFiles.count) image(s) vertically into one long \(format.rawValue.uppercased())."),
                actionLabel: String(localized: "Vertical Stitch"),
                systemImage: "rectangle.split.1x2.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .encryptPDF(password):
            let pdfFiles = files.filter { isPDFFile($0) }
            let targetFiles = pdfFiles.isEmpty ? [files[0]] : pdfFiles
            var saved: [StudioOutputFile] = []
            for (index, pdfFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.encryptPDF(pdfFile, password: password))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Password-protected \(saved.count) PDF documents with AES-256 encryption.")
                    : String(localized: "Password-protected \(targetFiles[0].filename) with AES-256 encryption."),
                actionLabel: String(localized: "Lock PDF"),
                systemImage: "lock.doc.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createRingtoneM4R(startSeconds, durationSeconds):
            let mediaFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let res = try await StudioAdvancedEngines.createRingtoneM4R(
                mediaFile,
                startSeconds: startSeconds,
                durationSeconds: durationSeconds
            )
            return StudioExecutionResult(
                summary: String(localized: "Created a \(String(format: "%.1fs", res.duration)) iPhone ringtone (.m4r) starting at \(String(format: "%.1fs", res.start))."),
                actionLabel: String(localized: "iPhone Ringtone"),
                systemImage: "bell.and.waves.left.and.right.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createScreenshotMockup(theme):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.createScreenshotMockup(targetFiles, theme: theme)
            return StudioExecutionResult(
                summary: String(localized: "Framed \(saved.count) screenshot(s) in a \(theme) presentation mockup."),
                actionLabel: String(localized: "Mockup Frame"),
                systemImage: "macwindow.on.rectangle",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .batchRenameFiles(prefix, suffix, startNumber, lowercaseSlug):
            let saved = try await StudioAdvancedEngines.batchRenameFiles(
                files,
                prefix: prefix,
                suffix: suffix,
                startNumber: startNumber,
                lowercaseSlug: lowercaseSlug
            )
            return StudioExecutionResult(
                summary: String(localized: "Renamed \(saved.count) file(s) cleanly."),
                actionLabel: String(localized: "Batch Rename"),
                systemImage: "pencil.and.list.clipboard",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .decryptPDF(password):
            let pdfFiles = files.filter { isPDFFile($0) }
            let targetFiles = pdfFiles.isEmpty ? [files[0]] : pdfFiles
            var saved: [StudioOutputFile] = []
            for (index, pdfFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.decryptPDF(pdfFile, password: password))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Unlocked \(saved.count) PDF documents and saved unprotected copies.")
                    : String(localized: "Unlocked \(targetFiles[0].filename) and saved an unprotected PDF copy."),
                actionLabel: String(localized: "Unlock PDF"),
                systemImage: "lock.open.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .splitVideoIntoEqualClips(segmentCount):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.splitVideoIntoEqualClips(videoFile, segmentCount: segmentCount)
            return StudioExecutionResult(
                summary: String(localized: "Split \(videoFile.filename) into \(saved.count) equal-length MP4 clip(s)."),
                actionLabel: String(localized: "Split Video"),
                systemImage: "rectangle.split.3x1.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createImageContactSheetPDF(columns):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.createImageContactSheetPDF(targetFiles, columns: columns)
            return StudioExecutionResult(
                summary: String(localized: "Created a \(columns)×\(columns) multi-up photo contact-sheet PDF from \(targetFiles.count) image(s)."),
                actionLabel: String(localized: "Contact Sheet PDF"),
                systemImage: "square.grid.2x2.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .synthesizeSpeechAudio(text, languageCode):
            let saved = try await StudioAdvancedEngines.synthesizeSpeechAudio(
                text: text,
                languageCode: languageCode
            )
            return StudioExecutionResult(
                summary: String(localized: "Synthesized on-device spoken voiceover audio (\(saved.filename))."),
                actionLabel: String(localized: "Voiceover Audio"),
                systemImage: "waveform.and.person.filled",
                textOutput: text,
                outputFiles: [saved],
                completedAt: .now
            )

        case .computeFileChecksums:
            let report = try await StudioAdvancedEngines.computeFileChecksums(files)
            return StudioExecutionResult(
                summary: String(localized: "Computed SHA-256 checksums for \(files.count) file(s)."),
                actionLabel: String(localized: "SHA-256 Checksum"),
                systemImage: "number.square.fill",
                textOutput: report,
                outputFiles: [],
                completedAt: .now
            )

        case .inspectPhotoEXIF:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let report = try await StudioAdvancedEngines.inspectPhotoEXIFMetadata(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Inspected camera EXIF, exposure, and GPS details for \(targetFiles.count) photo(s)."),
                actionLabel: String(localized: "Photo EXIF Details"),
                systemImage: "camera.aperture",
                textOutput: report,
                outputFiles: [],
                completedAt: .now
            )

        case .inspectStreams:
            let report = try await StudioAdvancedEngines.inspectMediaStreams(files)
            return StudioExecutionResult(
                summary: String(localized: "Inspected exact FFmpeg stream indices, language tags, metadata, and chapters for \(files.count) file(s)."),
                actionLabel: String(localized: "Stream & Track Inspector"),
                systemImage: "list.bullet.indent",
                textOutput: report,
                outputFiles: [],
                completedAt: .now
            )

        case .compareVideoQualitySSIM:
            let report = try await StudioAdvancedEngines.compareVideoQualitySSIMPSNR(files)
            return StudioExecutionResult(
                summary: String(localized: "Measured objective FFmpeg SSIM and PSNR quality scores between 2 videos."),
                actionLabel: String(localized: "Quality Comparison (SSIM/PSNR)"),
                systemImage: "checkmark.seal.fill",
                textOutput: report,
                outputFiles: [],
                completedAt: .now
            )

        case .autoCropBlackBars:
            let saved = try await StudioAdvancedEngines.autoCropBlackBars(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Automatically detected and cropped black letterbox/pillarbox bars from \(saved.count) video(s)."),
                actionLabel: String(localized: "Auto-Crop Black Bars"),
                systemImage: "crop",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .losslessSegmentSplit(segmentSeconds):
            let saved = try await StudioAdvancedEngines.losslessSegmentSplit(files, segmentSeconds: segmentSeconds, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Losslessly split into \(saved.count) keyframe-aligned \(segmentSeconds)s segment(s) without re-encoding."),
                actionLabel: String(localized: "Lossless Segment Split"),
                systemImage: "scissors",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createPrivacySafeImages(mosaicFaces):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let res = try await StudioAdvancedEngines.createPrivacySafeImages(targetFiles, mosaicFaces: mosaicFaces)
            return StudioExecutionResult(
                summary: String(localized: "Protected \(res.outputs.count) photo(s): anonymized \(res.facesDetected) face(s), redacted \(res.redactedTextRegions) sensitive text region(s), and scrubbed all GPS/EXIF metadata."),
                actionLabel: String(localized: "Privacy Shield"),
                systemImage: "hand.raised.shield.fill",
                textOutput: nil,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case .proAutoEnhanceImages:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let res = try await StudioAdvancedEngines.proAutoEnhanceImages(targetFiles)
            let desc = res.leveledCount > 0
                ? String(localized: "Auto-leveled \(res.leveledCount) photo(s) and enhanced exposure, color, and clarity on GPU.")
                : String(localized: "Enhanced exposure, white balance, and clarity on GPU for \(res.outputs.count) photo(s).")
            return StudioExecutionResult(
                summary: desc,
                actionLabel: String(localized: "Pro Auto-Enhance"),
                systemImage: "wand.and.stars",
                textOutput: nil,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case .enhanceVoiceClarity:
            let target = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let res = try await StudioAdvancedEngines.enhanceVoiceClarity(target)
            return StudioExecutionResult(
                summary: String(localized: "Enhanced spoken voice clarity and normalized loudness (\(String(format: "%+.1f dB", res.appliedGainDB)))."),
                actionLabel: String(localized: "Voice Clarity"),
                systemImage: "waveform.badge.mic",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .trimImageMargins:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let res = try await StudioAdvancedEngines.trimWhitespaceMargins(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Auto-trimmed uniform outer margins on \(res.trimmedCount) of \(res.outputs.count) image(s)."),
                actionLabel: String(localized: "Auto-Trim Margins"),
                systemImage: "crop",
                textOutput: nil,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case .analyzePhotoQuality:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let report = try await StudioAdvancedEngines.analyzePhotoQualityWithVision(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Evaluated \(targetFiles.count) photo(s) with Apple Vision Aesthetics & Horizon analysis."),
                actionLabel: String(localized: "Vision Quality Report"),
                systemImage: "sparkles.rectangle.stack",
                textOutput: report,
                outputFiles: [],
                completedAt: .now
            )

        case .separateImageSubjects:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let res = try await StudioAdvancedEngines.separateForegroundSubjects(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Separated \(res.subjectCount) foreground subject(s) into \(res.outputs.count) transparent PNG file(s) with Vision."),
                actionLabel: String(localized: "Separate Subjects"),
                systemImage: "square.on.square.dashed",
                textOutput: nil,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case .analyzeAudioSpectrum:
            let resolved = preferredAudioOrVideoFiles(files)
            let report = try await StudioAdvancedEngines.analyzeAudioLoudnessAndSpectrum(resolved)
            return StudioExecutionResult(
                summary: String(localized: "Analyzed LUFS loudness, True Peak, and 3-band vDSP FFT spectrum for \(resolved.count) file(s)."),
                actionLabel: String(localized: "Audio Loudness & Spectrum"),
                systemImage: "waveform.path.ecg",
                textOutput: report,
                outputFiles: [],
                completedAt: .now
            )

        case .convertDocumentToMarkdown:
            let targetFiles = files.filter { isImageFile($0) || isPDFFile($0) }
            let resolved = targetFiles.isEmpty ? files : targetFiles
            let res = try await StudioModernAppleEngines.convertDocumentToMarkdown(resolved)
            var detailParts: [String] = []
            if res.tableCount > 0 { detailParts.append(String(localized: "\(res.tableCount) table(s)")) }
            if res.listCount > 0 { detailParts.append(String(localized: "\(res.listCount) list(s)")) }
            let extra = detailParts.isEmpty ? "" : " (\(detailParts.joined(separator: ", ")))"
            return StudioExecutionResult(
                summary: String(localized: "Reconstructed structured Markdown document using Vision Document Recognition\(extra)."),
                actionLabel: String(localized: "Structured Document → Markdown"),
                systemImage: "doc.richtext",
                textOutput: res.markdown,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .translateFileWithAppleTranslation(targetLanguage, bilingualSubtitles):
            let res = try await StudioModernAppleEngines.translateFileOnDevice(
                files,
                targetLanguageCode: targetLanguage,
                bilingualSubtitles: bilingualSubtitles,
                onSubProgress: onSubProgress
            )
            let engineLabel = res.usedAppleTranslation ? "Apple Translation" : "Apple Intelligence"
            let actionTitle = bilingualSubtitles
                ? String(localized: "Bilingual Subtitles (.srt)")
                : String(localized: "On-Device Translation")
            let summaryText = bilingualSubtitles
                ? String(localized: "Created dual-language subtitles (\(res.segmentCount) cues) on-device with \(engineLabel).")
                : String(localized: "Translated \(res.segmentCount) section(s) on-device with \(engineLabel).")
            return StudioExecutionResult(
                summary: summaryText,
                actionLabel: actionTitle,
                systemImage: "translate",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .generateImagePlaygroundArt(concept, style):
            let refImg = files.first { isImageFile($0) }
            let out = try await StudioModernAppleEngines.generateImagePlaygroundArt(
                prompt: concept,
                style: style,
                referenceImageFile: refImg
            )
            return StudioExecutionResult(
                summary: refImg != nil
                    ? String(localized: "Remixed photo with Apple Intelligence Image Playground.")
                    : String(localized: "Generated artwork on-device with Apple Intelligence Image Playground."),
                actionLabel: String(localized: "Image Playground"),
                systemImage: "wand.and.stars",
                textOutput: nil,
                outputFiles: [out],
                completedAt: .now
            )

        case .tagContentWithAppleIntelligence:
            let res = try await StudioModernAppleEngines.tagContentWithAppleIntelligence(files)
            return StudioExecutionResult(
                summary: String(localized: "Extracted \(res.topics.count) topic(s) and \(res.tags.count) tag(s) with Apple Intelligence Content Tagging."),
                actionLabel: String(localized: "Semantic Content Tagging"),
                systemImage: "tag.fill",
                textOutput: res.report,
                outputFiles: [],
                completedAt: .now
            )

        case .extractStructuredDocumentJSON:
            let res = try await StudioModernAppleEngines.extractStructuredDocumentJSON(files)
            return StudioExecutionResult(
                summary: String(localized: "Extracted \(res.fieldCount) structured field(s) into \(res.output.filename)."),
                actionLabel: String(localized: "Structured Data (JSON)"),
                systemImage: "curlybraces.square.fill",
                textOutput: res.report,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateMediaChaptersAndBrief:
            let res = try await StudioModernAppleEngines.generateMediaChaptersAndBrief(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Generated \(res.chapterCount) timestamped chapter(s) and brief in \(res.output.filename)."),
                actionLabel: String(localized: "Chapters & Brief"),
                systemImage: "list.bullet.rectangle.portrait.fill",
                textOutput: res.markdown,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .applyStudioPortraitBackdrop(style):
            let outputs = try await StudioModernAppleEngines.applyStudioPortraitBackdrop(files, style: style)
            return StudioExecutionResult(
                summary: String(localized: "Applied studio lighting backdrop to \(outputs.count) photo(s) using Vision Instance Mask."),
                actionLabel: String(localized: "Studio Lighting Backdrop"),
                systemImage: "light.max",
                textOutput: nil,
                outputFiles: outputs,
                completedAt: .now
            )

        case .compareDocumentsWithAI:
            let res = try await StudioModernAppleEngines.compareDocumentsWithAI(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Compared \(files.count) documents and found \(res.diffCount) key difference(s) in \(res.output.filename)."),
                actionLabel: String(localized: "AI Document Comparison"),
                systemImage: "doc.on.doc.fill",
                textOutput: res.markdown,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .applySelectiveColorPop:
            let outputs = try await StudioModernAppleEngines.applySelectiveColorPop(files)
            return StudioExecutionResult(
                summary: String(localized: "Kept foreground subject in color over a monochrome backdrop for \(outputs.count) photo(s)."),
                actionLabel: String(localized: "Selective Color Pop"),
                systemImage: "camera.filters",
                textOutput: nil,
                outputFiles: outputs,
                completedAt: .now
            )

        case .auditDocumentRisksAndActions:
            let res = try await StudioModernAppleEngines.auditDocumentRisksAndActions(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Audited document: \(res.riskCount) risk(s) and \(res.actionCount) action item(s) saved to \(res.output.filename)."),
                actionLabel: String(localized: "Document Risk Audit"),
                systemImage: "checklist.checked",
                textOutput: res.markdown,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateSocialCropPack:
            let outputs = try await StudioModernAppleEngines.generateSocialCropPack(files)
            return StudioExecutionResult(
                summary: String(localized: "Generated \(outputs.count) smart-framed social crop(s) (1:1, 4:5, 9:16, 16:9)."),
                actionLabel: String(localized: "Social Crop Pack"),
                systemImage: "aspectratio",
                textOutput: nil,
                outputFiles: outputs,
                completedAt: .now
            )

        case let .draftShareMessage(toneHint):
            let res = try await StudioModernAppleEngines.draftReplyOrShareMessage(files, toneHint: toneHint, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Drafted ready-to-send message: \(res.subject)"),
                actionLabel: String(localized: "AI Share Draft"),
                systemImage: "envelope.badge.fill",
                textOutput: res.markdown,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .enhanceCleanDocumentScan(monochrome):
            let res = try await StudioModernAppleEngines.enhanceCleanDocumentScan(files, monochrome: monochrome)
            return StudioExecutionResult(
                summary: String(localized: "Enhanced \(res.outputs.count) clean document scan(s) (\(res.rectifiedCount) perspective-rectified)."),
                actionLabel: String(localized: "Clean Document Scan"),
                systemImage: "doc.viewfinder.fill",
                textOutput: nil,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case .extractCalendarEventFromContent:
            let res = try await StudioModernAppleEngines.extractCalendarEventFromContent(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: res.summary,
                actionLabel: String(localized: "Calendar Event"),
                systemImage: "calendar.badge.plus",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .generateSmartVideoThumbnailPack(count):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let outputs = try await StudioModernAppleEngines.generateSmartVideoThumbnailPack(videoFile, count: count, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Selected \(outputs.count) sharpest hero thumbnail(s) using Vision AI."),
                actionLabel: String(localized: "Smart Thumbnail Pack"),
                systemImage: "photo.stack.fill",
                textOutput: nil,
                outputFiles: outputs,
                completedAt: .now
            )

        case .generateInteractiveStudySheetHTML:
            let res = try await StudioModernAppleEngines.generateInteractiveStudySheetHTML(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Built interactive study guide '\(res.title)' with \(res.cardCount) flashcards and \(res.quizCount) quiz questions."),
                actionLabel: String(localized: "Interactive Study Guide"),
                systemImage: "graduationcap.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .applyCinematicDepthFocus(blurRadius):
            let outputs = try await StudioModernAppleEngines.applyCinematicDepthFocus(files, blurRadius: blurRadius)
            return StudioExecutionResult(
                summary: String(localized: "Applied cinematic depth bokeh to \(outputs.count) photo(s)."),
                actionLabel: String(localized: "Cinematic Depth Focus"),
                systemImage: "camera.aperture",
                textOutput: nil,
                outputFiles: outputs,
                completedAt: .now
            )

        case let .generateDepthCoverPoster(headline, subtitle):
            let outputs = try await StudioModernAppleEngines.generateDepthCoverPoster(
                files,
                customHeadline: headline,
                customSubtitle: subtitle,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Created \(outputs.count) depth-layered editorial cover poster(s)."),
                actionLabel: String(localized: "Depth-Layered Cover Poster"),
                systemImage: "magazine.fill",
                textOutput: nil,
                outputFiles: outputs,
                completedAt: .now
            )

        case .generateInteractiveBriefingHTML:
            let res = try await StudioModernAppleEngines.generateInteractiveBriefingHTML(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Created interactive briefing '\(res.title)' with \(res.metricCount) KPIs and \(res.actionCount) action items."),
                actionLabel: String(localized: "Interactive Executive Briefing"),
                systemImage: "safari.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .generateProductStudioPackshot(style):
            let outputs = try await StudioModernAppleEngines.generateProductStudioPackshot(
                files,
                style: style,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Rendered \(outputs.count) product studio packshot(s) with grounded shadow."),
                actionLabel: String(localized: "Product Studio Packshot"),
                systemImage: "shippingbox.fill",
                textOutput: nil,
                outputFiles: outputs,
                completedAt: .now
            )

        case .extractExpenseLedgerCSV:
            let res = try await StudioModernAppleEngines.extractExpenseLedgerCSV(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Extracted \(res.entryCount) receipt/invoice entry(s) into an expense ledger CSV."),
                actionLabel: String(localized: "Expense Ledger CSV"),
                systemImage: "tablecells.fill",
                textOutput: res.markdown,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .createAudiogramQuoteVideo:
            let res = try await StudioModernAppleEngines.createAudiogramQuoteVideo(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Rendered animated audiogram quote video '\(res.headline)'."),
                actionLabel: String(localized: "Audiogram Quote Video"),
                systemImage: "waveform.and.magnifyingglass",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateInteractiveDataDashboardHTML:
            let res = try await StudioModernAppleEngines.generateInteractiveDataDashboardHTML(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Built interactive data dashboard '\(res.title)' (\(res.rowCount) rows · \(res.colCount) cols)."),
                actionLabel: String(localized: "Interactive Data Dashboard"),
                systemImage: "chart.bar.xaxis",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateTravelPhotoJournalHTML:
            let res = try await StudioModernAppleEngines.generateTravelPhotoJournalHTML(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Built travel photo journal '\(res.title)' (\(res.photoCount) photos · \(res.gpsStopCount) GPS stops)."),
                actionLabel: String(localized: "Travel Photo Journal"),
                systemImage: "map.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateBrandColorSystemHTML:
            let res = try await StudioModernAppleEngines.generateBrandColorSystemHTML(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Built brand color system '\(res.paletteName)' (\(res.hexCodes.joined(separator: " · ")))."),
                actionLabel: String(localized: "Brand Color System"),
                systemImage: "paintpalette.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateInteractivePodcastShowNotesHTML:
            let res = try await StudioModernAppleEngines.generateInteractivePodcastShowNotesHTML(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Built interactive show notes '\(res.title)' (\(res.chapterCount) chapters)."),
                actionLabel: String(localized: "Podcast Show Notes"),
                systemImage: "mic.badge.waveform.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateInteractiveVideoStoryboardHTML:
            let res = try await StudioModernAppleEngines.generateInteractiveVideoStoryboardHTML(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Built interactive storyboard '\(res.title)' across \(res.sceneCount) scenes."),
                actionLabel: String(localized: "Vision Video Storyboard"),
                systemImage: "film.stack.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateUIDesignAuditHTML:
            let res = try await StudioModernAppleEngines.generateUIDesignAuditHTML(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Audited '\(res.title)' (\(res.aaPassCount)/\(res.tokenCount) WCAG AA+ color tokens)."),
                actionLabel: String(localized: "UI Design Audit"),
                systemImage: "slider.horizontal.2.rectangle.and.arrow.trianglehead.2.clockwise.rotate.90",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .extractSoundEventHighlightClip(let targetSoundHint):
            let res = try await StudioModernAppleEngines.extractSoundEventHighlightClip(files, targetSoundHint: targetSoundHint, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Extracted peak '\(res.topEvent)' highlight clip starting at \(String(format: "%.1fs", res.startSeconds))."),
                actionLabel: String(localized: "Sound Event Highlight"),
                systemImage: "waveform.badge.magnifyingglass",
                textOutput: res.report,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateSpatialParallaxCardHTML:
            let res = try await StudioModernAppleEngines.generateSpatialParallaxCardHTML(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Created interactive 3D spatial depth card '\(res.title)'."),
                actionLabel: String(localized: "3D Spatial Photo Card"),
                systemImage: "cube.transparent.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateInteractiveKnowledgeGraphHTML:
            let res = try await StudioModernAppleEngines.generateInteractiveKnowledgeGraphHTML(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Mapped '\(res.title)' with \(res.nodeCount) concepts and \(res.edgeCount) links."),
                actionLabel: String(localized: "Interactive Knowledge Graph"),
                systemImage: "point.3.connected.trianglepath.dotted",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateSpokenAudioBriefing:
            let res = try await StudioModernAppleEngines.generateSpokenAudioBriefing(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Created playable AI audio briefing '\(res.title)'."),
                actionLabel: String(localized: "AI Audio Briefing"),
                systemImage: "headphones.circle.fill",
                textOutput: res.scriptMarkdown,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateSpatial3DUSDZ:
            let res = try await StudioNextGenAppleEngines.generateSpatial3DUSDZ(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Crafted interactive 3D AR spatial model '\(res.title)' (.usdz)."),
                actionLabel: String(localized: "3D AR Spatial Model"),
                systemImage: "arkit",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateTwoHostAIPodcast:
            let res = try await StudioNextGenAppleEngines.generateTwoHostAIPodcast(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Produced two-host AI podcast '\(res.title)' (\(res.turnCount) dialogue turns)."),
                actionLabel: String(localized: "Two-Host AI Podcast"),
                systemImage: "person.2.wave.2.fill",
                textOutput: res.transcriptMarkdown,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateGeospatialRouteGPX:
            let res = try await StudioNextGenAppleEngines.generateGeospatialRouteGPX(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Mapped '\(res.title)' across \(res.stopCount) GPS stop(s) (\(String(format: "%.1f", res.totalDistanceKM)) km)."),
                actionLabel: String(localized: "GPS Route Atlas"),
                systemImage: "map.fill",
                textOutput: res.summaryMarkdown,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateCodeArchitectureBlueprintHTML:
            let res = try await StudioNextGenAppleEngines.generateCodeArchitectureBlueprintHTML(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Mapped '\(res.title)' (\(res.symbolCount) symbols, \(res.importCount) imports)."),
                actionLabel: String(localized: "Code Architecture Blueprint"),
                systemImage: "cpu.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .vectorizeImageToSVG(colorLayers):
            let res = try await StudioUltraAppleEngines.vectorizeImageToSVG(files, colorLayers: colorLayers, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Vectorized '\(res.title)' into crisp scalable SVG (\(res.pathCount) Bézier paths across \(res.layerCount) color layers)."),
                actionLabel: String(localized: "Scalable SVG Vector"),
                systemImage: "scribble.variable",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .publishEBookEPUB:
            let res = try await StudioUltraAppleEngines.publishEBookEPUB(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Published Apple Books eBook '\(res.title)' (\(res.chapterCount) chapters · \(res.wordCount) words)."),
                actionLabel: String(localized: "Apple Books eBook"),
                systemImage: "book.closed.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .extractCinematicLUT:
            let res = try await StudioUltraAppleEngines.extractCinematicLUT(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Synthesized 17×17×17 3D film LUT '\(res.lookName)' (.cube)."),
                actionLabel: String(localized: "3D Film Color LUT"),
                systemImage: "cube.fill",
                textOutput: res.summaryMarkdown,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .applyColorLUT(intensity):
            let res = try await StudioUltraAppleEngines.applyColorLUT(files, intensity: intensity, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Graded photo with 3D color LUT '\(res.lookName)' on Metal GPU."),
                actionLabel: String(localized: "3D LUT Color Grade"),
                systemImage: "camera.filters",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .createBeatSyncedVisualizerVideo:
            let res = try await StudioUltraAppleEngines.createBeatSyncedVisualizerVideo(files, onSubProgress: onSubProgress)
            let bpmBadge = res.bpm > 0 ? " (\(res.bpm) BPM)" : ""
            return StudioExecutionResult(
                summary: String(localized: "Rendered 32-band Accelerate FFT visualizer '\(res.headline)'\(bpmBadge)."),
                actionLabel: String(localized: "Beat Spectrum Visualizer"),
                systemImage: "waveform.circle.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateInteractiveKanbanHTML:
            let res = try await StudioUltraAppleEngines.generateInteractiveKanbanHTML(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Created interactive Kanban board '\(res.title)' (\(res.cardCount) actionable cards)."),
                actionLabel: String(localized: "Interactive Kanban Board"),
                systemImage: "rectangle.split.3x1.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .transcribeAudioToMIDI:
            let res = try await StudioQuantumAppleEngines.transcribeAudioToMIDI(files, onSubProgress: onSubProgress)
            let chordLine = res.chords.isEmpty ? "" : "\nChords: \(res.chords.joined(separator: " → "))"
            return StudioExecutionResult(
                summary: String(localized: "Transcribed \(res.noteCount) MIDI notes in \(res.keyName) (~ \(res.bpm) BPM)."),
                actionLabel: String(localized: "Audio to MIDI Score"),
                systemImage: "pianokeys.inverse",
                textOutput: "Key: \(res.keyName) · Tempo: \(res.bpm) BPM · Notes: \(res.noteCount)\(chordLine)",
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .renderMIDIToAudio(timbre):
            let res = try await StudioQuantumAppleEngines.renderMIDIToAudio(files, timbre: timbre, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Synthesized studio audio (\(res.noteCount) notes, \(String(format: "%.1fs", res.durationSeconds)))."),
                actionLabel: String(localized: "MIDI Studio Audio"),
                systemImage: "music.note",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .separateAudioStems(mode):
            let res = try await StudioQuantumAppleEngines.separateAudioStems(files, mode: mode, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Separated \(res.modeLabel) via Accelerate vDSP STFT (\(res.outputs.count) stem track(s))."),
                actionLabel: String(localized: "Vocal & Instrumental Stems"),
                systemImage: "slider.vertical.3",
                textOutput: nil,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case let .renderSpatial3DAudio(preset):
            let res = try await StudioQuantumAppleEngines.renderSpatial3DAudio(files, preset: preset, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Rendered immersive '\(res.presetTitle)' HRTF binaural spatial audio (.m4a)."),
                actionLabel: String(localized: "Spatial 3D Audio"),
                systemImage: "airpodsmax",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createDepthParallaxVideo(motionStyle):
            let res = try await StudioQuantumAppleEngines.createDepthParallaxVideo(files, motionStyle: motionStyle, onSubProgress: onSubProgress)
            let label = res.isBeforeAfterWipe ? String(localized: "Before/After Wipe Video") : String(localized: "2.5D Depth-Parallax Video")
            let sum = res.isBeforeAfterWipe
                ? String(localized: "Rendered Vision-aligned Before & After liquid wipe reveal video (.mp4).")
                : String(localized: "Rendered 2.5D neural depth-parallax motion video (.mp4) with Vision subject separation.")
            return StudioExecutionResult(
                summary: sum,
                actionLabel: label,
                systemImage: res.isBeforeAfterWipe ? "rectangle.split.2x1.fill" : "cube.transparent.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateFontSpecimenStudio:
            let res = try await StudioQuantumAppleEngines.generateFontSpecimenStudio(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Built interactive CoreText Type Specimen for '\(res.familyName)' (\(res.glyphCount) glyphs)."),
                actionLabel: String(localized: "CoreText Type Specimen"),
                systemImage: "textformat",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .synthesizeMultiDocumentResearchMatrix:
            let res = try await StudioQuantumAppleEngines.synthesizeMultiDocumentResearchMatrix(files, userPrompt: originalPrompt, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Cross-checked \(res.documentCount) documents with \(res.findingCount) cited findings."),
                actionLabel: String(localized: "Cited Research Matrix"),
                systemImage: "doc.text.magnifyingglass",
                textOutput: res.summaryText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .generateHapticPatternAHAP(preset):
            guard let target = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files.first else {
                throw StudioPrismEngineError.unsupportedInput
            }
            let res = try await StudioPrismAppleEngines.generateHapticPatternAHAP(target, preset: preset, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Generated \(res.presetLabel) CoreHaptics pattern with \(res.transientCount) transient hits & \(res.continuousCount) bass swells (.ahap)."),
                actionLabel: String(localized: "CoreHaptics Pattern"),
                systemImage: "iphone.radiowaves.left.and.right",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .createDynamicAppearanceWallpaperHEIC:
            let res = try await StudioPrismAppleEngines.createDynamicAppearanceWallpaperHEIC(files, onSubProgress: onSubProgress)
            let summary = res.synthesizedDark
                ? String(localized: "Synthesized twilight Dark variant & packaged dynamic Light/Dark wallpaper (\(res.width)×\(res.height), .heic).")
                : String(localized: "Combined Light & Dark photos into a macOS Dynamic Appearance Wallpaper (\(res.width)×\(res.height), .heic).")
            return StudioExecutionResult(
                summary: summary,
                actionLabel: String(localized: "Dynamic Wallpaper"),
                systemImage: "sun.horizon.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .analyzeBodyPoseBiomechanics(style):
            guard let target = files.first(where: { isImageFile($0) || isVideoFile($0) }) ?? files.first else {
                throw StudioPrismEngineError.unsupportedInput
            }
            let res = try await StudioPrismAppleEngines.analyzeBodyPoseBiomechanics(target, style: style, onSubProgress: onSubProgress)
            let s = res.summary
            var details: [String] = [
                String(localized: "\(s.jointCount) joints · \(s.symmetryScore)% symmetry")
            ]
            if let lk = s.leftKneeDeg { details.append("L-Knee \(lk)°") }
            if let rk = s.rightKneeDeg { details.append("R-Knee \(rk)°") }
            if let le = s.leftElbowDeg { details.append("L-Elbow \(le)°") }
            if let re = s.rightElbowDeg { details.append("R-Elbow \(re)°") }
            if let lean = s.torsoLeanDeg { details.append("Torso lean \(lean)°") }
            return StudioExecutionResult(
                summary: String(localized: "Rendered Vision AI biomechanical pose HUD (\(details.joined(separator: " · ")))."),
                actionLabel: String(localized: "Body Pose HUD"),
                systemImage: "figure.walk.motion",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createSyncedLyricVideo(aspect):
            let res = try await StudioPrismAppleEngines.createSyncedLyricVideo(files, aspect: aspect, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Rendered Liquid Glass synced lyric video with \(res.lineCount) timed verses (\(Int(res.durationSeconds.rounded()))s, .mp4)."),
                actionLabel: String(localized: "Synced Lyric Video"),
                systemImage: "quote.bubble.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .convertToLRCLyrics:
            guard let target = files.first else { throw StudioPrismEngineError.unsupportedInput }
            let res = try await StudioPrismAppleEngines.convertToLRCLyrics(target, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Exported \(res.lineCount) timestamped lyric lines to standard .lrc format."),
                actionLabel: String(localized: "Synced LRC Lyrics"),
                systemImage: "music.note.list",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .masterOrStyleAudio(preset, targetLUFS):
            guard let target = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files.first else {
                throw StudioPrismEngineError.unsupportedInput
            }
            let res = try await StudioPrismAppleEngines.masterOrStyleAudio(target, preset: preset, targetLUFS: targetLUFS, onSubProgress: onSubProgress)
            let m = res.metrics
            return StudioExecutionResult(
                summary: String(localized: "Processed '\(m.presetName)': \(String(format: "%.1f", m.inputLUFS)) → \(String(format: "%.1f", m.outputLUFS)) LUFS (peak \(String(format: "%.1f", m.truePeakDB)) dBTP)."),
                actionLabel: m.presetName,
                systemImage: "dial.high.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .exportSQLiteStudioReport(format, tableFilter):
            guard let target = files.first(where: {
                let e = URL(filePath: $0.filename).pathExtension.lowercased()
                return e == "sqlite" || e == "sqlite3" || e == "db"
            }) ?? files.first else { throw StudioPrismEngineError.unsupportedInput }
            let res = try await StudioPrismAppleEngines.exportSQLiteStudioReport(target, outputFormat: format, tableNameFilter: tableFilter, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Exported SQLite snapshot (\(res.tableCount) tables, \(res.totalRows) rows) as .\(format.lowercased())."),
                actionLabel: String(localized: "SQLite Explorer"),
                systemImage: "cylinder.split.1x2.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .extractColorSwatchASE(swatchCount):
            guard let target = files.first(where: { isImageFile($0) }) ?? files.first else {
                throw StudioPrismEngineError.unsupportedInput
            }
            let res = try await StudioPrismAppleEngines.extractColorSwatchASE(target, swatchCount: swatchCount, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Extracted \(res.swatches.count)-color Adobe Swatch palette '\(res.paletteTitle)' (.ase)."),
                actionLabel: String(localized: "Adobe Swatch Palette"),
                systemImage: "swatchpalette.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .developCameraRAW(preset, exposureEV, outputFormat):
            guard let target = files.first(where: { isImageFile($0) }) ?? files.first else {
                throw StudioAuroraEngineError.unsupportedInput
            }
            let res = try await StudioAuroraAppleEngines.developCameraRAW(
                target,
                preset: preset,
                exposureEV: exposureEV,
                outputFormat: outputFormat,
                onSubProgress: onSubProgress
            )
            let evNote = abs(res.appliedEV) > 0.01
                ? String(format: " (%@%.1f EV)", res.appliedEV > 0 ? "+" : "", res.appliedEV)
                : ""
            return StudioExecutionResult(
                summary: String(localized: "Developed \(res.cameraModel) RAW with \(res.presetLabel)\(evNote) · \(res.dimensions) Display P3."),
                actionLabel: String(localized: "Camera RAW Lab"),
                systemImage: "camera.filters",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createWalletPassPKPass(styleHint, titleHint, promptContext):
            let res = try await StudioAuroraAppleEngines.createWalletPassPKPass(
                files,
                styleHint: styleHint,
                titleHint: titleHint,
                promptContext: promptContext,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Apple Wallet Pass"),
                systemImage: "wallet.pass.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .generateMusicXMLScore(titleHint, transposeSemitones):
            let res = try await StudioAuroraAppleEngines.generateMusicXMLScore(
                files,
                titleHint: titleHint,
                transposeSemitones: transposeSemitones,
                onSubProgress: onSubProgress
            )
            let noteCount = res.score.notes.filter { !$0.isRest }.count
            return StudioExecutionResult(
                summary: String(localized: "Engraved '\(res.score.title)' (\(res.score.measureCount) measures, \(noteCount) notes, \(res.score.keyName), \(res.score.tempoBPM) BPM) as MusicXML 4.0."),
                actionLabel: String(localized: "MusicXML Sheet Score"),
                systemImage: "music.quarternote.3",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .generateAnkiFlashcardDeck(deckTitle, cardCount, promptTopic):
            let res = try await StudioAuroraAppleEngines.generateAnkiFlashcardDeck(
                files,
                deckTitle: deckTitle,
                cardCount: cardCount,
                promptTopic: promptTopic,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Compiled '\(res.deck.deckName)' with \(res.deck.cards.count) spaced-repetition flashcards (.apkg)."),
                actionLabel: String(localized: "Anki Flashcard Deck"),
                systemImage: "rectangle.stack.fill.badge.plus",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createComputationalLongExposure(mode, frameCount, stabilize):
            let res = try await StudioAuroraAppleEngines.createComputationalLongExposure(
                files,
                mode: mode,
                frameCount: frameCount,
                stabilize: stabilize,
                onSubProgress: onSubProgress
            )
            let spanStr = String(format: "%.1fs", res.simulatedSpanSeconds)
            return StudioExecutionResult(
                summary: String(localized: "Blended \(res.usedFrames) Vision-aligned frames (\(spanStr)) into \(res.modeLabel)."),
                actionLabel: res.modeLabel,
                systemImage: "camera.shutter.button.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .generateUnifiedDiffPatch(contextLines):
            let textFiles = files.filter { isTextDocumentFile($0) }
            let pair = textFiles.count >= 2 ? textFiles : files
            guard pair.count >= 2 else { throw StudioAuroraEngineError.diffRequiresTwoFiles }
            let res = try StudioAuroraAppleEngines.generateUnifiedDiffPatch(pair[0], pair[1], contextLines: contextLines)
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Unified Diff Patch"),
                systemImage: "arrow.left.arrow.right.square.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .convertOrAuditPlistOrCatalog(targetFormat):
            guard let target = files.first(where: {
                let e = URL(filePath: $0.filename).pathExtension.lowercased()
                return e == "plist" || e == "xcstrings" || e == "json"
            }) ?? files.first else {
                throw StudioAuroraEngineError.unsupportedInput
            }
            let res = try await StudioAuroraAppleEngines.convertOrAuditPlistOrCatalog(
                target,
                targetFormat: targetFormat,
                onSubProgress: onSubProgress
            )
            let isCat = URL(filePath: target.filename).pathExtension.lowercased() == "xcstrings"
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: isCat ? String(localized: "Localization Audit") : String(localized: "Property List Studio"),
                systemImage: isCat ? "globe.badge.chevron.backward" : "list.bullet.rectangle.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrConvertExcelXLSX(targetFormat, titleHint, promptTopic):
            let res = try await StudioNebulaAppleEngines.createOrConvertExcelXLSX(
                files,
                targetFormat: targetFormat,
                titleHint: titleHint,
                promptTopic: promptTopic,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Excel Workbook Studio"),
                systemImage: "tablecells.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrConvertWordDOCX(targetFormat, titleHint, promptTopic):
            let res = try await StudioNebulaAppleEngines.createOrConvertWordDOCX(
                files,
                targetFormat: targetFormat,
                titleHint: titleHint,
                promptTopic: promptTopic,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Word Document Studio"),
                systemImage: "doc.text.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .encryptOrDecryptVault(mode, passphrase, hint):
            let res = try await StudioNebulaAppleEngines.encryptOrDecryptVault(
                files,
                mode: mode,
                passphrase: passphrase,
                hint: hint,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: res.isEncrypted ? String(localized: "AES-256 Studio Vault") : String(localized: "Vault Unlocked"),
                systemImage: res.isEncrypted ? "lock.shield.fill" : "lock.open.fill",
                textOutput: res.detailText,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case let .applyOrInspectInvisibleImageSeal(mode, message, author):
            guard let target = files.first(where: { isImageFile($0) }) ?? files.first else {
                throw StudioNebulaEngineError.unsupportedInput
            }
            let res = try StudioNebulaAppleEngines.applyOrInspectInvisibleImageSeal(
                target,
                mode: mode,
                message: message,
                author: author,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Invisible Provenance Seal"),
                systemImage: "checkmark.seal.fill",
                textOutput: res.output == nil ? res.summaryText : nil,
                outputFiles: res.output.map { [$0] } ?? [],
                completedAt: .now
            )

        case let .inspectOrConvertCertificate(targetFormat):
            guard let target = files.first else { throw StudioNebulaEngineError.unsupportedInput }
            let res = try StudioNebulaAppleEngines.inspectOrConvertCertificate(
                target,
                targetFormat: targetFormat,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "X.509 Certificate Lab"),
                systemImage: "checkerboard.shield",
                textOutput: res.detailMarkdown,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .processOrCreateJupyterNotebook(targetFormat, promptTopic):
            let res = try await StudioNebulaAppleEngines.processOrCreateJupyterNotebook(
                files,
                targetFormat: targetFormat,
                promptTopic: promptTopic,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Jupyter Notebook Lab"),
                systemImage: "book.pages.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .processEmailEML(mode):
            guard let target = files.first else { throw StudioNebulaEngineError.unsupportedInput }
            let res = try await StudioNebulaAppleEngines.processEmailEML(
                target,
                mode: mode,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Email Archive Studio"),
                systemImage: "envelope.open.fill",
                textOutput: res.textOutput,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case let .analyzeAudioSpectrogram(colorMap, scale):
            guard let target = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files.first else {
                throw StudioNebulaEngineError.unsupportedInput
            }
            let res = try await StudioNebulaAppleEngines.analyzeAudioSpectrogram(
                target,
                colorMap: colorMap,
                scale: scale,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Forensic Spectrogram"),
                systemImage: "waveform.path.ecg.rectangle.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectComicCBZ(titleHint, isMangaRTL):
            let res = try await StudioNebulaAppleEngines.createOrInspectComicCBZ(
                files,
                titleHint: titleHint,
                isMangaRTL: isMangaRTL,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Comic Archive Studio"),
                systemImage: "books.vertical.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectMermaidDiagram(diagramType, promptTopic):
            let res = try await StudioNebulaAppleEngines.createOrInspectMermaidDiagram(
                files,
                diagramType: diagramType,
                promptTopic: promptTopic,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Mermaid Diagram Studio"),
                systemImage: "point.3.connected.trianglepath.dotted",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .convertStructuredConfig(targetFormat):
            guard let target = files.first else { throw StudioNebulaEngineError.unsupportedInput }
            let res = try StudioNebulaAppleEngines.convertStructuredConfig(
                target,
                targetFormat: targetFormat,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Config Transcoder"),
                systemImage: "curlybraces.square.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrConvertPresentationPPTX(targetFormat, theme, slideCount, titleHint, promptTopic):
            let res = try await StudioCelestiaAppleEngines.createOrConvertPresentationPPTX(
                files,
                targetFormat: targetFormat,
                theme: theme,
                slideCount: slideCount,
                titleHint: titleHint,
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "PowerPoint Studio"),
                systemImage: "rectangle.on.rectangle.angled",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .generateOrConvertChordPro(targetFormat, transposeSemitones, titleHint, promptTopic):
            let res = try await StudioCelestiaAppleEngines.generateOrConvertChordPro(
                files,
                targetFormat: targetFormat,
                transposeSemitones: transposeSemitones,
                titleHint: titleHint,
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "ChordPro Lead Sheet"),
                systemImage: "guitars.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrConvertMindMapOPML(targetFormat, titleHint, promptTopic):
            let res = try await StudioCelestiaAppleEngines.createOrConvertMindMapOPML(
                files,
                targetFormat: targetFormat,
                titleHint: titleHint,
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "OPML Mind Map"),
                systemImage: "circle.hexagongrid.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .extractOrConvertBibliography(targetFormat, citationStyle, promptTopic):
            let res = try await StudioCelestiaAppleEngines.extractOrConvertBibliography(
                files,
                targetFormat: targetFormat,
                citationStyle: citationStyle,
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Citation Studio"),
                systemImage: "text.book.closed.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .auditOrSanitizeHARTrace(mode):
            guard let target = files.first else { throw StudioCelestiaEngineError.harParseFailed }
            let res = try await StudioCelestiaAppleEngines.auditOrSanitizeHARTrace(target, mode: mode)
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "HAR Network Lab"),
                systemImage: "network",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .inspectOrConvertICCProfile(mode, targetProfileName):
            let res = try StudioCelestiaAppleEngines.inspectOrConvertICCProfile(
                files,
                mode: mode,
                targetProfileName: targetProfileName
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "ICC Gamut Lab"),
                systemImage: "scope",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .generateOrConvertLaTeX(targetFormat, titleHint, promptTopic):
            let res = try await StudioCelestiaAppleEngines.generateOrConvertLaTeX(
                files,
                targetFormat: targetFormat,
                titleHint: titleHint,
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "LaTeX Paper Studio"),
                systemImage: "function",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .buildOrParseRSSFeed(targetFormat, titleHint, authorHint, promptTopic):
            let res = try await StudioCelestiaAppleEngines.buildOrParseRSSFeed(
                files,
                targetFormat: targetFormat,
                titleHint: titleHint,
                authorHint: authorHint,
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "RSS Feed Studio"),
                systemImage: "dot.radiowaves.up.forward",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .sculptImageTo3DSTL(mode, widthMM, maxDepthMM, isolateSubject):
            guard let target = files.first else { throw StudioCelestiaEngineError.stlSculptFailed }
            let res = try await StudioCelestiaAppleEngines.sculptImageTo3DSTL(
                target,
                mode: mode,
                widthMM: widthMM,
                maxDepthMM: maxDepthMM,
                isolateSubject: isolateSubject
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "3D STL Sculptor"),
                systemImage: "cube.transparent.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrEnhanceSubtitles(mode, targetFormat, targetLanguage, shiftSeconds, promptTopic):
            let res = try await StudioSolsticeAppleEngines.createOrEnhanceSubtitles(
                files.compactMap(\.fileURL),
                mode: mode,
                targetFormat: targetFormat,
                targetLanguage: targetLanguage,
                shiftSeconds: shiftSeconds,
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Subtitle & SDH Studio"),
                systemImage: "captions.bubble.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrConvertExcalidrawDiagram(targetFormat, promptTopic):
            let res = try await StudioSolsticeAppleEngines.createOrConvertExcalidrawDiagram(
                files.compactMap(\.fileURL),
                targetFormat: targetFormat,
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Excalidraw Sketch"),
                systemImage: "scribble.variable",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectConfigSpec(mode, targetFormat, promptTopic):
            let res = try await StudioSolsticeAppleEngines.createOrInspectConfigSpec(
                files.compactMap(\.fileURL),
                mode: mode,
                targetFormat: targetFormat,
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: mode.lowercased() == "openapi"
                    ? String(localized: "OpenAPI 3.1 Studio")
                    : String(localized: "Config & Spec Lab"),
                systemImage: "slider.horizontal.below.square.filled.and.square",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .analyzeOrGenerateGCode(promptTopic):
            let res = try await StudioSolsticeAppleEngines.analyzeOrGenerateGCode(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "G-Code Toolpath Lab"),
                systemImage: "cube.transparent.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .extractOrGenerateDesignTokens(targetFormat, promptTopic):
            let res = try await StudioSolsticeAppleEngines.extractOrGenerateDesignTokens(
                files.compactMap(\.fileURL),
                targetFormat: targetFormat,
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Design Tokens Studio"),
                systemImage: "paintpalette.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrCustomizeLottieAnimation(preset, fps, primaryHex, promptTopic):
            let res = try await StudioZenithAppleEngines.createOrCustomizeLottieAnimation(
                files.compactMap(\.fileURL),
                preset: preset,
                fps: fps,
                primaryHex: primaryHex,
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Lottie Motion Studio"),
                systemImage: "sparkles.rectangle.stack.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .synthesizeOrInspectMaterialX(finishHint, promptTopic):
            let res = try await StudioZenithAppleEngines.synthesizeOrInspectMaterialX(
                files.compactMap(\.fileURL),
                finishHint: finishHint,
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "MaterialX PBR Studio"),
                systemImage: "circle.hexagongrid.circle.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectDXFBlueprint(targetFormat, promptTopic):
            let res = try await StudioZenithAppleEngines.createOrInspectDXFBlueprint(
                files.compactMap(\.fileURL),
                targetFormat: targetFormat,
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "CAD Blueprint Lab"),
                systemImage: "ruler.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .generateOrInspectGraphQLSchema(promptTopic):
            let res = try await StudioZenithAppleEngines.generateOrInspectGraphQLSchema(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "GraphQL Schema Studio"),
                systemImage: "point.3.filled.connected.trianglepath.dotted",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .generateOrInspectMetalShader(styleHint, promptTopic):
            let res = try await StudioZenithAppleEngines.generateOrInspectMetalShader(
                files.compactMap(\.fileURL),
                styleHint: styleHint,
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Metal Shader Studio"),
                systemImage: "wand.and.rays",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectMeshGradient(moodHint, promptTopic):
            let res = try await StudioLuminaAppleEngines.createOrInspectMeshGradient(
                files.compactMap(\.fileURL),
                moodHint: moodHint,
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Mesh Gradient Studio"),
                systemImage: "circle.grid.3x3.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectHTTPCollection(promptTopic):
            let res = try await StudioLuminaAppleEngines.createOrInspectHTTPCollection(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "HTTP Playground"),
                systemImage: "arrow.left.arrow.right.circle.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectRegexLab(promptTopic):
            let res = try await StudioLuminaAppleEngines.createOrInspectRegexLab(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Regex Pattern Lab"),
                systemImage: "text.magnifyingglass",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectCronSchedule(promptTopic):
            let res = try await StudioLuminaAppleEngines.createOrInspectCronSchedule(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Cron Schedule Lab"),
                systemImage: "clock.arrow.2.circlepath",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectProtobufSchema(promptTopic):
            let res = try await StudioLuminaAppleEngines.createOrInspectProtobufSchema(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Protobuf Schema Studio"),
                systemImage: "shippingbox.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectParallaxCard(promptTopic):
            let res = try await StudioAetherAppleEngines.createOrInspectParallaxCard(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "3D Parallax Card"),
                systemImage: "square.stack.3d.forward.dottedline.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectReceiptLedger(promptTopic):
            let res = try await StudioAetherAppleEngines.createOrInspectReceiptLedger(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Smart Receipt Splitter"),
                systemImage: "receipt.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectBeatGrid(promptTopic):
            let res = try await StudioAetherAppleEngines.createOrInspectBeatGrid(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Beat Grid Studio"),
                systemImage: "square.grid.4x3.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectSQLSchema(promptTopic):
            let res = try await StudioAetherAppleEngines.createOrInspectSQLSchema(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "SQL ER Schema Studio"),
                systemImage: "cylinder.split.1x2.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectContrastLab(promptTopic):
            let res = try await StudioAetherAppleEngines.createOrInspectContrastLab(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "WCAG Contrast Lab"),
                systemImage: "circle.lefthalf.filled",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectSoundscape(promptTopic):
            let res = try await StudioNovaAppleEngines.createOrInspectSoundscape(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Ambient Soundscape"),
                systemImage: "waveform.badge.magnifyingglass",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectAppIconKit(promptTopic):
            let res = try await StudioNovaAppleEngines.createOrInspectAppIconKit(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Liquid Glass Icon Kit"),
                systemImage: "app.badge.checkmark.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectTimeline(promptTopic):
            let res = try await StudioNovaAppleEngines.createOrInspectTimeline(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Interactive Timeline"),
                systemImage: "calendar.day.timeline.leading",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectClauseXRay(promptTopic):
            let res = try await StudioNovaAppleEngines.createOrInspectClauseXRay(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Clause Risk X-Ray"),
                systemImage: "doc.text.magnifyingglass",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectKineticPoster(promptTopic):
            let res = try await StudioNovaAppleEngines.createOrInspectKineticPoster(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Kinetic Motion Poster"),
                systemImage: "text.word.spacing",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectPhotoCoach(promptTopic):
            let res = try await StudioOrionAppleEngines.createOrInspectPhotoCoach(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Photo Composition Coach"),
                systemImage: "camera.viewfinder",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectVocalIQ(promptTopic):
            let res = try await StudioOrionAppleEngines.createOrInspectVocalIQ(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Vocal IQ Mastering"),
                systemImage: "slider.vertical.3",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectStyleLab(promptTopic):
            let res = try await StudioOrionAppleEngines.createOrInspectStyleLab(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Writing Style Lab"),
                systemImage: "text.quote",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectDecisionMatrix(promptTopic):
            let res = try await StudioOrionAppleEngines.createOrInspectDecisionMatrix(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Decision Matrix"),
                systemImage: "scale.3d",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectActionHub(promptTopic):
            let res = try await StudioOrionAppleEngines.createOrInspectActionHub(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Meeting Action Hub"),
                systemImage: "checklist",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectBestShot(promptTopic):
            let res = try await StudioVegaAppleEngines.createOrInspectBestShot(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Best-Shot Curator"),
                systemImage: "crown.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectSoundRadar(promptTopic):
            let res = try await StudioVegaAppleEngines.createOrInspectSoundRadar(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Sound Event Radar"),
                systemImage: "waveform.badge.magnifyingglass",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectPrivacyShield(promptTopic):
            let res = try await StudioVegaAppleEngines.createOrInspectPrivacyShield(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Privacy Shield"),
                systemImage: "lock.shield.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectPaceDirector(promptTopic):
            let res = try await StudioVegaAppleEngines.createOrInspectPaceDirector(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Pace Director"),
                systemImage: "film.stack.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectSemanticAtlas(promptTopic):
            let res = try await StudioVegaAppleEngines.createOrInspectSemanticAtlas(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Semantic Atlas"),
                systemImage: "point.3.connected.trianglepath.dotted",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectCodeForge(promptTopic):
            let res = try await StudioSiriusAppleEngines.createOrInspectCodeForge(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Code Forge"),
                systemImage: "chevron.left.forwardslash.chevron.right",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectDataScope(promptTopic):
            let res = try await StudioSiriusAppleEngines.createOrInspectDataScope(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "DataScope"),
                systemImage: "tablecells.badge.ellipsis",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectFaceCast(promptTopic):
            let res = try await StudioSiriusAppleEngines.createOrInspectFaceCast(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Face Cast"),
                systemImage: "person.2.crop.square.stack.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectVideoHighlights(promptTopic):
            let res = try await StudioSiriusAppleEngines.createOrInspectVideoHighlights(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Highlight Reel"),
                systemImage: "sparkles.tv.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectAudioID(promptTopic):
            let res = try await StudioSiriusAppleEngines.createOrInspectAudioID(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Audio ID"),
                systemImage: "shazam.logo.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectTableForge(promptTopic):
            let res = try await StudioPolarisAppleEngines.createOrInspectTableForge(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Table Forge"),
                systemImage: "tablecells.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectSpeechDiarize(promptTopic):
            let res = try await StudioPolarisAppleEngines.createOrInspectSpeechDiarize(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Speech Diarize"),
                systemImage: "person.wave.2.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectRelightStudio(promptTopic):
            let res = try await StudioPolarisAppleEngines.createOrInspectRelightStudio(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Relight Studio"),
                systemImage: "sun.max.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectExifForensics(promptTopic):
            let res = try await StudioPolarisAppleEngines.createOrInspectExifForensics(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "EXIF Forensics"),
                systemImage: "camera.metering.matrix",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectSpatialSoundstage(promptTopic):
            let res = try await StudioPolarisAppleEngines.createOrInspectSpatialSoundstage(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "3D Soundstage"),
                systemImage: "dot.radiowaves.left.and.right",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectMathLab(promptTopic):
            let res = try await StudioAltairAppleEngines.createOrInspectMathLab(
                urls: files.compactMap(\.fileURL),
                userPrompt: promptTopic ?? ""
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Math Lab"),
                systemImage: "function",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectSmartChapters(promptTopic):
            let res = try await StudioAltairAppleEngines.createOrInspectSmartChapters(
                urls: files.compactMap(\.fileURL),
                userPrompt: promptTopic ?? ""
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Smart Chapters"),
                systemImage: "list.bullet.rectangle.portrait.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectHarmonyLab(promptTopic):
            let res = try await StudioAltairAppleEngines.createOrInspectHarmonyLab(
                urls: files.compactMap(\.fileURL),
                userPrompt: promptTopic ?? ""
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Color Harmony"),
                systemImage: "paintpalette.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectFileXRay(promptTopic):
            let res = try await StudioAltairAppleEngines.createOrInspectFileXRay(
                urls: files.compactMap(\.fileURL),
                userPrompt: promptTopic ?? ""
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "File X-Ray"),
                systemImage: "waveform.path.ecg.rectangle.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .smartAutoRenameFiles:
            let renamed = try await StudioAdvancedEngines.smartAutoRenameFiles(files)
            return StudioExecutionResult(
                summary: String(localized: "Smart-renamed \(renamed.count) file(s) using capture date and on-device Vision AI content."),
                actionLabel: String(localized: "Smart Auto-Rename"),
                systemImage: "text.badge.star",
                textOutput: nil,
                outputFiles: renamed,
                completedAt: .now
            )

        case let .extractAnimatedImageFrames(maxFrames):
            let imageFile = files.first(where: { isImageFile($0) }) ?? files[0]
            let res = try await StudioAdvancedEngines.extractAnimatedImageFrames(imageFile, maxFrames: maxFrames)
            return StudioExecutionResult(
                summary: String(localized: "Extracted \(res.outputs.count) PNG frame(s) from \(imageFile.filename) (\(res.totalFrames) total frames)."),
                actionLabel: String(localized: "Animated Frames"),
                systemImage: "photo.stack.fill",
                textOutput: nil,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case .redactSensitiveDocument:
            let textFiles = files.filter { isTextDocumentFile($0) }
            let targetFiles = textFiles.isEmpty ? files : textFiles
            let res = try await StudioAdvancedEngines.redactSensitiveTextInDocuments(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Redacted \(res.totalRedactions) sensitive item(s) across \(res.outputs.count) document(s)."),
                actionLabel: String(localized: "Document Privacy Redact"),
                systemImage: "hand.raised.shield.fill",
                textOutput: nil,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case .analyzeDocumentTextMetrics:
            let report = try await StudioAdvancedEngines.analyzeDocumentTextMetrics(files)
            return StudioExecutionResult(
                summary: String(localized: "Analyzed word count, reading time, named entities, and keywords with Apple NaturalLanguage."),
                actionLabel: String(localized: "Document Analytics"),
                systemImage: "text.magnifyingglass",
                textOutput: report,
                outputFiles: [],
                completedAt: .now
            )

        case let .stampPhotoDateOverlay(customDateText):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let stamped = try await StudioAdvancedEngines.stampPhotoDateOverlay(targetFiles, customDateText: customDateText)
            return StudioExecutionResult(
                summary: String(localized: "Stamped retro 35mm film date on \(stamped.count) photo(s)."),
                actionLabel: String(localized: "Film Date Stamp"),
                systemImage: "calendar.badge.clock",
                textOutput: nil,
                outputFiles: stamped,
                completedAt: .now
            )

        case .analyzeDocumentSentiment:
            let report = try await StudioAdvancedEngines.analyzeDocumentSentiment(files)
            return StudioExecutionResult(
                summary: String(localized: "Analyzed overall tone and paragraph sentiment with Apple NaturalLanguage."),
                actionLabel: String(localized: "Sentiment & Tone"),
                systemImage: "face.smiling",
                textOutput: report,
                outputFiles: [],
                completedAt: .now
            )

        case .addPDFPageNumbers:
            let pdfFiles = files.filter { isPDFFile($0) }
            let targetFiles = pdfFiles.isEmpty ? [files[0]] : pdfFiles
            var saved: [StudioOutputFile] = []
            for (index, pdfFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.addPDFPageNumbers(pdfFile))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Stamped page numbers across \(saved.count) PDF documents.")
                    : String(localized: "Stamped page numbers across every page of \(targetFiles[0].filename)."),
                actionLabel: String(localized: "PDF Page Numbers"),
                systemImage: "list.number",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .generateDataChart(title, labels, values, horizontal):
            let saved = try StudioAdvancedEngines.generateDataChartPNG(
                title: title,
                labels: labels,
                values: values,
                horizontal: horizontal
            )
            return StudioExecutionResult(
                summary: String(localized: "Generated high-resolution bar chart PNG (\(saved.filename))."),
                actionLabel: String(localized: "Data Chart"),
                systemImage: "chart.bar.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createCircularAvatar(size):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.createCircularAvatar(targetFiles, size: size)
            return StudioExecutionResult(
                summary: String(localized: "Created \(saved.count) circular transparent avatar PNG(s)."),
                actionLabel: String(localized: "Circular Avatar"),
                systemImage: "person.crop.circle.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )


        case let .analyzeStructuredData(groupByColumn, valueColumn):
            let dataFile = files.first(where: { isTextDocumentFile($0) }) ?? files[0]
            let report = try StudioAdvancedEngines.analyzeStructuredData(
                dataFile,
                groupByColumn: groupByColumn,
                valueColumn: valueColumn
            )
            return StudioExecutionResult(
                summary: String(localized: "Computed exact statistics for \(dataFile.filename)."),
                actionLabel: String(localized: "Data Analysis"),
                systemImage: "chart.bar.doc.horizontal",
                textOutput: report,
                outputFiles: [],
                completedAt: .now
            )

        case let .replaceTextInDocument(find, replaceWith, caseSensitive):
            let textFiles = files.filter { isTextDocumentFile($0) }
            let targetFiles = textFiles.isEmpty ? [files[0]] : textFiles
            var saved: [StudioOutputFile] = []
            var totalReplaced = 0
            for (index, textFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try StudioAdvancedEngines.replaceTextInDocument(
                    textFile,
                    find: find,
                    replaceWith: replaceWith,
                    caseSensitive: caseSensitive
                )
                saved.append(res.output)
                totalReplaced += res.replacementCount
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: String(localized: "Replaced \(totalReplaced) occurrence(s) across \(saved.count) file(s)."),
                actionLabel: String(localized: "Find & Replace"),
                systemImage: "magnifyingglass",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )


        case let .createPolaroidFrame(caption):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.createPolaroidFrame(targetFiles, caption: caption)
            return StudioExecutionResult(
                summary: String(localized: "Framed \(saved.count) photo(s) as Polaroid print card(s)."),
                actionLabel: String(localized: "Polaroid Frame"),
                systemImage: "photo.artframe",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .convertImageToBase64DataURI:
            let imageFile = files.first(where: { isImageFile($0) }) ?? files[0]
            let uri = try StudioAdvancedEngines.convertImageToBase64DataURI(imageFile)
            return StudioExecutionResult(
                summary: String(localized: "Encoded \(imageFile.filename) as a Base64 Data URI (\(uri.count) chars)."),
                actionLabel: String(localized: "Base64 Data URI"),
                systemImage: "chevron.left.forwardslash.chevron.right",
                textOutput: uri,
                outputFiles: [],
                completedAt: .now
            )

        case let .changeAudioSpeed(speedMultiplier):
            let targetFiles = preferredAudioOrVideoFiles(files)
            var saved: [StudioOutputFile] = []
            var applied = speedMultiplier
            for (index, audioFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioAdvancedEngines.changeAudioSpeed(audioFile, speedMultiplier: speedMultiplier)
                saved.append(res.output)
                applied = res.appliedSpeed
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Adjusted playback speed to \(String(format: "%.2gx", applied)) for \(saved.count) audio files.")
                    : String(localized: "Adjusted audio playback speed to \(String(format: "%.2gx", applied))."),
                actionLabel: String(localized: "Audio Speed"),
                systemImage: "gauge.with.dots.needle.67percent",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .applyImageRoundedCorners(cornerRadiusPercent):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.applyImageRoundedCorners(
                targetFiles,
                cornerRadiusPercent: cornerRadiusPercent
            )
            return StudioExecutionResult(
                summary: String(localized: "Rounded corners on \(saved.count) image(s) as transparent PNG."),
                actionLabel: String(localized: "Rounded Corners"),
                systemImage: "square.on.square.dashed",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .applyVideoFilter(style):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.applyVideoFilter(videoFile, style: style))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Applied \(style.displayLabel) GPU video filter to \(saved.count) videos.")
                    : String(localized: "Applied \(style.displayLabel) GPU video filter to \(targetFiles[0].filename)."),
                actionLabel: String(localized: "Video \(style.displayLabel)"),
                systemImage: "camera.filters",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createAnimatedGIFFromImages(frameDelaySeconds):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.count >= 2 ? imageFiles : files
            let saved = try await StudioAdvancedEngines.createAnimatedGIFFromImages(
                targetFiles,
                frameDelaySeconds: frameDelaySeconds
            )
            return StudioExecutionResult(
                summary: String(localized: "Created an animated GIF from \(targetFiles.count) image(s)."),
                actionLabel: String(localized: "Images to GIF"),
                systemImage: "sparkles.tv",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .createSplitScreenVideo:
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.count >= 2 ? videoFiles : files
            let saved = try await StudioAdvancedEngines.createSplitScreenVideo(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Created a 1080p side-by-side split-screen comparison video."),
                actionLabel: String(localized: "Split-Screen Video"),
                systemImage: "rectangle.split.2x1.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createPictureInPictureVideo(corner):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.count >= 2 ? videoFiles : files
            let saved = try await StudioAdvancedEngines.createPictureInPictureVideo(targetFiles, corner: corner)
            return StudioExecutionResult(
                summary: String(localized: "Created a 1080p Picture-in-Picture video with overlay in \(corner)."),
                actionLabel: String(localized: "Picture-in-Picture"),
                systemImage: "pip.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .renderAudioWaveformPNG(title):
            let audioFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.renderAudioWaveformPNG(audioFile, title: title)
            return StudioExecutionResult(
                summary: String(localized: "Rendered a high-resolution audio waveform PNG from \(audioFile.filename)."),
                actionLabel: String(localized: "Waveform PNG"),
                systemImage: "waveform",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .extractZIPArchive:
            let zipFile = files.first(where: { $0.filename.lowercased().hasSuffix(".zip") }) ?? files[0]
            let saved = try await StudioAdvancedEngines.extractZIPArchive(zipFile)
            return StudioExecutionResult(
                summary: String(localized: "Extracted \(saved.count) file(s) from \(zipFile.filename)."),
                actionLabel: String(localized: "Extract ZIP"),
                systemImage: "doc.zipper",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .addVideoFadeInOut(fadeInSeconds, fadeOutSeconds):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.addVideoFadeInOut(
                    videoFile,
                    fadeInSeconds: fadeInSeconds,
                    fadeOutSeconds: fadeOutSeconds
                ))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Added smooth fade-in/out to \(saved.count) videos.")
                    : String(localized: "Added smooth fade-in (\(String(format: "%.1fs", fadeInSeconds))) and fade-out (\(String(format: "%.1fs", fadeOutSeconds))) to \(targetFiles[0].filename)."),
                actionLabel: String(localized: "Video Fade"),
                systemImage: "circle.lefthalf.filled",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createIntroTitleVideo(title, subtitle, aspectRatio, theme, durationSeconds):
            let audioFile = files.first(where: { isAudioFile($0) })
            let saved = try await StudioAdvancedEngines.createIntroTitleVideo(
                title: title,
                subtitle: subtitle,
                aspectRatio: aspectRatio,
                theme: theme,
                durationSeconds: durationSeconds,
                audioFile: audioFile
            )
            return StudioExecutionResult(
                summary: String(localized: "Created a \(String(format: "%.1fs", durationSeconds)) \(aspectRatio) intro title video (\(saved.filename))."),
                actionLabel: String(localized: "Intro Title Video"),
                systemImage: "sparkles.tv",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .mergeTextDocuments:
            let textFiles = files.filter { isTextDocumentFile($0) }
            let targetFiles = textFiles.isEmpty ? files : textFiles
            let res = try StudioAdvancedEngines.mergeTextDocuments(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Merged \(targetFiles.count) text document(s) into \(res.output.filename)."),
                actionLabel: String(localized: "Merge Text Docs"),
                systemImage: "doc.on.doc",
                textOutput: res.combinedText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .splitImageIntoGrid(columns, rows):
            let imageFile = files.first(where: { isImageFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.createImageGridSplit(imageFile, columns: columns, rows: rows)
            return StudioExecutionResult(
                summary: String(localized: "Split \(imageFile.filename) into \(saved.count) PNG grid tile(s) (\(columns)×\(rows))."),
                actionLabel: String(localized: "Grid Split"),
                systemImage: "square.grid.3x3",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )


        case let .scanDocumentPerspective(enhanceContrast):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let res = try await StudioAdvancedEngines.scanAndDeskewDocuments(targetFiles, enhanceContrast: enhanceContrast)
            let desc = res.detectedCount > 0
                ? String(localized: "Deskewed and scanned \(res.detectedCount) document(s) using Vision.")
                : String(localized: "Enhanced \(res.outputs.count) image(s) for crisp document readability.")
            return StudioExecutionResult(
                summary: desc,
                actionLabel: String(localized: "Document Scan"),
                systemImage: "doc.viewfinder.fill",
                textOutput: nil,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case let .stitchImagesHorizontally(format):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.count >= 2 ? imageFiles : files
            let saved = try await StudioAdvancedEngines.stitchImagesHorizontally(targetFiles, format: format)
            return StudioExecutionResult(
                summary: String(localized: "Stitched \(targetFiles.count) image(s) horizontally into one \(format.rawValue.uppercased())."),
                actionLabel: String(localized: "Horizontal Stitch"),
                systemImage: "rectangle.split.2x1.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .generateBarcode(content, symbology):
            let saved = try StudioAdvancedEngines.generateBarcodePNG(content: content, symbology: symbology)
            return StudioExecutionResult(
                summary: String(localized: "Generated a high-resolution \(symbology.uppercased()) barcode PNG."),
                actionLabel: String(localized: "Barcode"),
                systemImage: "barcode",
                textOutput: content,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .cropVideoToAspectRatio(aspectRatio):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.cropVideoToAspectRatio(videoFile, aspectRatio: aspectRatio))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Center-cropped \(saved.count) videos to fill \(aspectRatio) with zero borders.")
                    : String(localized: "Center-cropped \(targetFiles[0].filename) to fill \(aspectRatio) with zero borders."),
                actionLabel: String(localized: "Crop Video"),
                systemImage: "crop",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .normalizeAudioLoudness:
            let targetFiles = preferredAudioOrVideoFiles(files)
            var saved: [StudioOutputFile] = []
            var lastGainDB: Double = 0
            for (index, audioFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioAdvancedEngines.normalizeAudioLoudness(audioFile)
                saved.append(res.output)
                lastGainDB = res.appliedGainDB
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            let sign = lastGainDB >= 0 ? "+" : ""
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Normalized audio loudness for \(saved.count) files.")
                    : String(localized: "Normalized audio loudness for \(targetFiles[0].filename) (\(sign)\(String(format: "%.1f", lastGainDB)) dB)."),
                actionLabel: String(localized: "Normalize Audio"),
                systemImage: "waveform.badge.plus",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .redactSensitiveText(keywords):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let res = try await StudioAdvancedEngines.redactSensitiveTextInImages(targetFiles, keywords: keywords)
            let desc = res.redactedCount == 0
                ? String(localized: "No matching sensitive text was detected in the image(s).")
                : String(localized: "Redacted \(res.redactedCount) sensitive text region(s) across \(res.outputs.count) image(s).")
            return StudioExecutionResult(
                summary: desc,
                actionLabel: String(localized: "Redact Text"),
                systemImage: "eye.slash.fill",
                textOutput: nil,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case .flipVideoHorizontally:
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.flipVideoHorizontally(videoFile))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Flipped \(saved.count) videos horizontally on GPU.")
                    : String(localized: "Flipped \(targetFiles[0].filename) horizontally on GPU."),
                actionLabel: String(localized: "Flip Video"),
                systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .trimAudioSilence:
            let targetFiles = preferredAudioOrVideoFiles(files)
            var saved: [StudioOutputFile] = []
            var lastRange: (Double, Double) = (0, 0)
            for (index, audioFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioAdvancedEngines.trimAudioSilence(audioFile)
                saved.append(res.output)
                lastRange = (res.trimmedStart, res.trimmedEnd)
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Trimmed leading/trailing silence from \(saved.count) audio files.")
                    : String(localized: "Trimmed leading/trailing silence (kept \(String(format: "%.1fs", lastRange.0))–\(String(format: "%.1fs", lastRange.1)))."),
                actionLabel: String(localized: "Trim Silence"),
                systemImage: "scissors",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .adjustImageColor(brightness, contrast, saturation):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.adjustImageColor(
                targetFiles,
                brightness: brightness,
                contrast: contrast,
                saturation: saturation
            )
            return StudioExecutionResult(
                summary: String(localized: "Adjusted brightness, contrast, and saturation on \(saved.count) image(s)."),
                actionLabel: String(localized: "Color Grade"),
                systemImage: "slider.horizontal.3",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .createBoomerangVideo:
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.createBoomerangVideo(videoFile)
            return StudioExecutionResult(
                summary: String(localized: "Created a smooth forward-and-reverse Boomerang MP4 from \(videoFile.filename)."),
                actionLabel: String(localized: "Boomerang"),
                systemImage: "repeat.circle.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createDieCutStickers(borderWidth):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.createDieCutStickers(targetFiles, borderWidth: borderWidth)
            return StudioExecutionResult(
                summary: String(localized: "Created \(saved.count) white-bordered die-cut sticker PNG(s)."),
                actionLabel: String(localized: "Die-Cut Sticker"),
                systemImage: "star.square.on.square.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .crossfadeAudioClips(crossfadeSeconds):
            let audioFiles = files.filter { isAudioFile($0) }
            let targetFiles = audioFiles.count >= 2 ? audioFiles : files
            let saved = try await StudioAdvancedEngines.createAudioCrossfadeMix(targetFiles, crossfadeSeconds: crossfadeSeconds)
            return StudioExecutionResult(
                summary: String(localized: "Merged \(targetFiles.count) audio tracks with a \(String(format: "%.1fs", crossfadeSeconds)) crossfade."),
                actionLabel: String(localized: "Crossfade Audio"),
                systemImage: "waveform.path",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .createDarkModePDF:
            let pdfFiles = files.filter { isPDFFile($0) }
            let targetFiles = pdfFiles.isEmpty ? [files[0]] : pdfFiles
            var saved: [StudioOutputFile] = []
            for (index, pdfFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.createDarkModePDF(pdfFile))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Converted \(saved.count) PDF documents into Dark Mode PDFs.")
                    : String(localized: "Converted \(targetFiles[0].filename) into an eye-friendly Dark Mode PDF."),
                actionLabel: String(localized: "Dark Mode PDF"),
                systemImage: "moon.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .watermarkImagesTiled(text):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.watermarkImagesTiled(targetFiles, text: text)
            return StudioExecutionResult(
                summary: String(localized: "Applied diagonal repeating proof watermark to \(saved.count) image(s)."),
                actionLabel: String(localized: "Tiled Watermark"),
                systemImage: "textformat",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createCalendarICS(title, startISO, endISO, location, notes):
            let saved = try StudioAdvancedEngines.createCalendarICS(
                title: title,
                startISO: startISO,
                endISO: endISO,
                location: location,
                notes: notes
            )
            return StudioExecutionResult(
                summary: String(localized: "Created Apple Calendar event file (\(saved.filename))."),
                actionLabel: String(localized: "Calendar Event"),
                systemImage: "calendar.badge.plus",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createContactVCard(fullName, organization, title, phone, email, website, notes):
            let saved = try StudioAdvancedEngines.createContactVCard(
                fullName: fullName,
                organization: organization,
                title: title,
                phone: phone,
                email: email,
                website: website,
                notes: notes
            )
            return StudioExecutionResult(
                summary: String(localized: "Created Apple Contacts vCard (\(saved.filename))."),
                actionLabel: String(localized: "Contact Card"),
                systemImage: "person.crop.rectangle.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .createPDFTwoUpHandout:
            let pdfFile = files.first(where: { isPDFFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.createPDFTwoUpHandout(pdfFile)
            return StudioExecutionResult(
                summary: String(localized: "Created a 2-up landscape handout PDF from \(pdfFile.filename)."),
                actionLabel: String(localized: "2-Up Handout PDF"),
                systemImage: "rectangle.split.2x1",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createTitleThumbnail(title, subtitle):
            let targetFile = files.first(where: { isVideoFile($0) || isImageFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.createTitleThumbnail(targetFile, title: title, subtitle: subtitle)
            return StudioExecutionResult(
                summary: String(localized: "Designed a cover thumbnail PNG with title overlay (\(saved.filename))."),
                actionLabel: String(localized: "Cover Thumbnail"),
                systemImage: "photo.artframe",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createWiFiQRCodeCard(ssid, password, security):
            let saved = try StudioAdvancedEngines.createWiFiQRCodeCard(ssid: ssid, password: password, security: security)
            return StudioExecutionResult(
                summary: String(localized: "Created a printable Wi-Fi auto-join QR card for \(ssid)."),
                actionLabel: String(localized: "Wi-Fi QR Card"),
                systemImage: "wifi",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createImageBorderFrame(borderPercent, colorHex):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.createImageBorderFrame(
                targetFiles,
                borderPercent: borderPercent,
                colorHex: colorHex
            )
            return StudioExecutionResult(
                summary: String(localized: "Added a clean \(colorHex) gallery border frame to \(saved.count) image(s)."),
                actionLabel: String(localized: "Border Frame"),
                systemImage: "square.dashed",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .overlayLogoOnVideo(corner):
            guard let videoFile = files.first(where: { isVideoFile($0) }),
                  let logoFile = files.first(where: { isImageFile($0) }) else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }
            let saved = try await StudioAdvancedEngines.overlayLogoOnVideo(
                videoFile: videoFile,
                logoFile: logoFile,
                corner: corner
            )
            return StudioExecutionResult(
                summary: String(localized: "Overlaid \(logoFile.filename) onto \(videoFile.filename) in \(corner)."),
                actionLabel: String(localized: "Logo Overlay"),
                systemImage: "photo.badge.plus",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .createPassportIDPhotoSheet:
            let imageFile = files.first(where: { isImageFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.createPassportIDPhotoSheet(imageFile)
            return StudioExecutionResult(
                summary: String(localized: "Created a printable 4×6-inch 6-up ID/passport photo sheet from \(imageFile.filename)."),
                actionLabel: String(localized: "ID Photo Sheet"),
                systemImage: "person.crop.rectangle.stack.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .stripPDFMetadata:
            let pdfFiles = files.filter { isPDFFile($0) }
            let targetFiles = pdfFiles.isEmpty ? [files[0]] : pdfFiles
            var saved: [StudioOutputFile] = []
            for (index, pdfFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.stripPDFMetadata(pdfFile))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Removed hidden metadata from \(saved.count) PDF documents.")
                    : String(localized: "Removed author, creator, and hidden metadata from \(targetFiles[0].filename)."),
                actionLabel: String(localized: "Scrub PDF Metadata"),
                systemImage: "hand.raised.shield.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createPresentationSlidesPDF(deckTitle, subtitle, slideTitles, slideBullets, theme):
            let saved = try StudioAdvancedEngines.createPresentationSlidesPDF(
                deckTitle: deckTitle,
                subtitle: subtitle,
                slideTitles: slideTitles,
                slideBullets: slideBullets,
                theme: theme
            )
            return StudioExecutionResult(
                summary: String(localized: "Generated a \(slideTitles.count + 1)-slide 16:9 presentation deck PDF (\(saved.filename))."),
                actionLabel: String(localized: "Slide Deck PDF"),
                systemImage: "rectangle.on.rectangle.angled",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .extractSignaturePNG:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.createSignatureTransparentPNG(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Extracted \(saved.count) transparent handwritten signature PNG(s)."),
                actionLabel: String(localized: "Signature PNG"),
                systemImage: "signature",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .generatePieChart(title, labels, values):
            let saved = try StudioAdvancedEngines.generatePieChartPNG(title: title, labels: labels, values: values)
            return StudioExecutionResult(
                summary: String(localized: "Generated high-resolution donut/pie chart PNG (\(saved.filename))."),
                actionLabel: String(localized: "Pie Chart"),
                systemImage: "chart.pie.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .inspectZIPContents:
            let zipFile = files.first(where: { $0.filename.lowercased().hasSuffix(".zip") }) ?? files[0]
            let report = try StudioAdvancedEngines.inspectZIPContents(zipFile)
            return StudioExecutionResult(
                summary: String(localized: "Inspected contents of \(zipFile.filename) without extracting."),
                actionLabel: String(localized: "Inspect ZIP"),
                systemImage: "doc.zipper",
                textOutput: report,
                outputFiles: [],
                completedAt: .now
            )

        case let .signPDFWithImage(pageNumber, corner):
            guard let pdfFile = files.first(where: { isPDFFile($0) }),
                  let sigFile = files.first(where: { isImageFile($0) }) else {
                throw StudioAdvancedEngineError.invalidPDF
            }
            let saved = try await StudioAdvancedEngines.stampSignatureOnPDF(
                pdfFile: pdfFile,
                signatureFile: sigFile,
                pageNumber: pageNumber,
                corner: corner
            )
            return StudioExecutionResult(
                summary: String(localized: "Stamped signature onto \(pdfFile.filename) (\(saved.filename))."),
                actionLabel: String(localized: "Sign PDF"),
                systemImage: "signature",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .generateLineChart(title, labels, values):
            let saved = try StudioAdvancedEngines.generateLineChartPNG(title: title, labels: labels, values: values)
            return StudioExecutionResult(
                summary: String(localized: "Generated high-resolution trend line chart PNG (\(saved.filename))."),
                actionLabel: String(localized: "Line Chart"),
                systemImage: "chart.xyaxis.line",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .addPDFHeaderFooter(headerText, footerText):
            let pdfFile = files.first(where: { isPDFFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.addPDFHeaderFooter(
                pdfFile,
                headerText: headerText,
                footerText: footerText
            )
            return StudioExecutionResult(
                summary: String(localized: "Added custom header/footer across every page of \(pdfFile.filename)."),
                actionLabel: String(localized: "PDF Header & Footer"),
                systemImage: "doc.text.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .burnSubtitlesOnVideo:
            guard let videoFile = files.first(where: { isVideoFile($0) }),
                  let subFile = files.first(where: { isTextDocumentFile($0) }) else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }
            let saved = try await StudioAdvancedEngines.burnSubtitlesOnVideo(
                videoFile: videoFile,
                subtitleFile: subFile
            )
            return StudioExecutionResult(
                summary: String(localized: "Burned synchronized subtitles from \(subFile.filename) onto \(videoFile.filename) on GPU."),
                actionLabel: String(localized: "Burn Subtitles"),
                systemImage: "captions.bubble.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createInvoicePDF(title, issuer, client, itemNames, itemAmounts, currency, notes):
            let saved = try StudioAdvancedEngines.createInvoicePDF(
                invoiceTitle: title,
                issuer: issuer,
                client: client,
                itemNames: itemNames,
                itemAmounts: itemAmounts,
                currency: currency,
                notes: notes
            )
            return StudioExecutionResult(
                summary: String(localized: "Generated clean vector invoice/quote PDF (\(saved.filename))."),
                actionLabel: String(localized: "Invoice PDF"),
                systemImage: "doc.plaintext.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )


        case .reverseVideo:
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.reverseVideo(videoFile)
            return StudioExecutionResult(
                summary: String(localized: "Reversed video playback for \(videoFile.filename)."),
                actionLabel: String(localized: "Reverse Video"),
                systemImage: "backward.frame.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .createColoringPageLineArt:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.createColoringPageLineArt(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Converted \(saved.count) photo(s) into sketch / coloring-page line art PNG."),
                actionLabel: String(localized: "Line Art Sketch"),
                systemImage: "pencil.and.outline",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createChecklistPDF(title, items, subtitle):
            let saved = try StudioAdvancedEngines.createChecklistPDF(title: title, items: items, subtitle: subtitle)
            return StudioExecutionResult(
                summary: String(localized: "Created printable vector checklist PDF with \(items.count) items (\(saved.filename))."),
                actionLabel: String(localized: "Checklist PDF"),
                systemImage: "checklist",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .loopAudio(repeatCount):
            let audioFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.loopAudio(audioFile, repeatCount: repeatCount)
            return StudioExecutionResult(
                summary: String(localized: "Looped \(audioFile.filename) \(max(2, min(repeatCount, 10)))× seamlessly."),
                actionLabel: String(localized: "Loop Audio"),
                systemImage: "repeat",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .blurImageBackground(blurRadius):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.blurImageBackground(targetFiles, blurRadius: blurRadius)
            return StudioExecutionResult(
                summary: String(localized: "Applied portrait bokeh background blur to \(saved.count) photo(s)."),
                actionLabel: String(localized: "Background Blur"),
                systemImage: "camera.aperture",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createFlashcardsPDF(title, questions, answers):
            let saved = try StudioAdvancedEngines.createFlashcardsPDF(title: title, questions: questions, answers: answers)
            return StudioExecutionResult(
                summary: String(localized: "Created printable cut-out flashcards PDF with \(min(questions.count, answers.count)) cards (\(saved.filename))."),
                actionLabel: String(localized: "Flashcards PDF"),
                systemImage: "rectangle.on.rectangle.angled",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .extractVideoHighlightClip(clipDurationSeconds):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let res = try await StudioAdvancedEngines.extractVideoHighlightClip(videoFile, clipDurationSeconds: clipDurationSeconds)
            return StudioExecutionResult(
                summary: String(localized: "Extracted AI-scored highlight clip (\(String(format: "%.1fs", res.startSec))–\(String(format: "%.1fs", res.endSec))) from \(videoFile.filename)."),
                actionLabel: String(localized: "AI Highlight Clip"),
                systemImage: "sparkles.tv",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createResumeProfilePDF(fullName, headline, contactLine, summary, sectionTitles, sectionBodies):
            let saved = try StudioAdvancedEngines.createResumeOrProfilePDF(
                fullName: fullName,
                headline: headline,
                contactLine: contactLine,
                summary: summary,
                sectionTitles: sectionTitles,
                sectionBodies: sectionBodies
            )
            return StudioExecutionResult(
                summary: String(localized: "Generated clean vector profile/resume PDF (\(saved.filename))."),
                actionLabel: String(localized: "Profile PDF"),
                systemImage: "person.text.rectangle.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .overlayLogoOnImages(corner):
            let imageFiles = files.filter { isImageFile($0) }
            guard imageFiles.count >= 2 else {
                throw StudioAdvancedEngineError.needsAtLeastTwoImages
            }
            let logoFile = imageFiles.last!
            let photoFiles = Array(imageFiles.dropLast())
            let saved = try await StudioAdvancedEngines.overlayLogoOnImages(photoFiles: photoFiles, logoFile: logoFile, corner: corner)
            return StudioExecutionResult(
                summary: String(localized: "Stamped \(logoFile.filename) onto \(saved.count) photo(s) in \(corner)."),
                actionLabel: String(localized: "Logo Watermark"),
                systemImage: "photo.badge.plus",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createSocialCarouselPNGs(slideHeadlines, slideBodies, theme):
            let saved = try StudioAdvancedEngines.createSocialCarouselPNGs(
                slideHeadlines: slideHeadlines,
                slideBodies: slideBodies,
                theme: theme
            )
            return StudioExecutionResult(
                summary: String(localized: "Designed \(saved.count) 4:5 social carousel slide PNG(s) in \(theme) theme."),
                actionLabel: String(localized: "Social Carousel"),
                systemImage: "rectangle.stack.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .splitAudioIntoEqualClips(segmentCount):
            let audioFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.splitAudioIntoEqualClips(audioFile, segmentCount: segmentCount)
            return StudioExecutionResult(
                summary: String(localized: "Split \(audioFile.filename) into \(saved.count) equal-length M4A clip(s)."),
                actionLabel: String(localized: "Split Audio"),
                systemImage: "scissors",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createVisualBusinessCardPNG(fullName, title, organization, phone, email, website, theme):
            let saved = try StudioAdvancedEngines.createVisualBusinessCardPNG(
                fullName: fullName,
                title: title,
                organization: organization,
                phone: phone,
                email: email,
                website: website,
                theme: theme
            )
            return StudioExecutionResult(
                summary: String(localized: "Designed a printable QR business card PNG for \(fullName)."),
                actionLabel: String(localized: "QR Business Card"),
                systemImage: "person.crop.rectangle.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createCertificateAwardPDF(recipientName, awardTitle, descriptionText, issuer, dateText):
            let saved = try StudioAdvancedEngines.createCertificateAwardPDF(
                recipientName: recipientName,
                awardTitle: awardTitle,
                descriptionText: descriptionText,
                issuer: issuer,
                dateText: dateText
            )
            return StudioExecutionResult(
                summary: String(localized: "Created printable landscape vector certificate PDF for \(recipientName) (\(saved.filename))."),
                actionLabel: String(localized: "Certificate PDF"),
                systemImage: "rosette",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .applyImageDuotone(theme):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.applyImageDuotoneEffect(targetFiles, theme: theme)
            return StudioExecutionResult(
                summary: String(localized: "Applied \(theme) editorial duotone effect to \(saved.count) image(s)."),
                actionLabel: String(localized: "Duotone Art"),
                systemImage: "paintpalette.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createMultiQRLinkCard(title, subtitle, labels, urls, theme):
            let saved = try StudioAdvancedEngines.createMultiQRLinkCardPNG(
                title: title,
                subtitle: subtitle,
                labels: labels,
                urls: urls,
                theme: theme
            )
            return StudioExecutionResult(
                summary: String(localized: "Designed a printable multi-QR link card PNG with \(min(labels.count, urls.count)) QR codes."),
                actionLabel: String(localized: "Multi-QR Link Card"),
                systemImage: "qrcode",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createTimelineInfographic(title, dates, events, theme):
            let saved = try StudioAdvancedEngines.createTimelineInfographicPNG(
                title: title,
                dates: dates,
                events: events,
                theme: theme
            )
            return StudioExecutionResult(
                summary: String(localized: "Rendered a \(min(dates.count, events.count))-milestone visual timeline infographic PNG."),
                actionLabel: String(localized: "Timeline Roadmap"),
                systemImage: "timeline.selection",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .applyImagePixelArt:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.applyImagePixelArtEffect(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Converted \(saved.count) photo(s) into retro 8-bit pixel art PNG."),
                actionLabel: String(localized: "Pixel Art"),
                systemImage: "squareshape.split.3x3",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .prependPDFCoverPage(title, subtitle, theme):
            let pdfFile = files.first(where: { isPDFFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.prependCoverPageToPDF(
                pdfFile,
                title: title,
                subtitle: subtitle,
                theme: theme
            )
            return StudioExecutionResult(
                summary: String(localized: "Prepended a styled \(theme) cover page to \(pdfFile.filename)."),
                actionLabel: String(localized: "PDF Cover Page"),
                systemImage: "doc.richtext.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createComparisonMatrix(title, optionNames, criteria, rows, theme):
            let saved = try StudioAdvancedEngines.createComparisonMatrixPNG(
                title: title,
                optionNames: optionNames,
                criteria: criteria,
                rows: rows,
                theme: theme
            )
            return StudioExecutionResult(
                summary: String(localized: "Rendered a \(optionNames.count)-option comparison matrix PNG (\(saved.filename))."),
                actionLabel: String(localized: "Comparison Matrix"),
                systemImage: "tablecells.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createNotesTemplatePDF(title, style, pageCount):
            let saved = try StudioAdvancedEngines.createNotesTemplatePDF(
                title: title,
                style: style,
                pageCount: pageCount
            )
            return StudioExecutionResult(
                summary: String(localized: "Generated a \(max(1, min(pageCount, 10)))-page printable \(style) notes template PDF (\(saved.filename))."),
                actionLabel: String(localized: "Notes Template PDF"),
                systemImage: "note.text",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .applyImageVintageFilm:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.applyImageVintageFilmLook(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Applied 35mm vintage film look with grain and vignette to \(saved.count) photo(s)."),
                actionLabel: String(localized: "Vintage Film"),
                systemImage: "camera.filters",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createWeeklyPlannerPDF(weekTitle, theme):
            let saved = try StudioAdvancedEngines.createWeeklyPlannerPDF(weekTitle: weekTitle, theme: theme)
            return StudioExecutionResult(
                summary: String(localized: "Generated printable A4 landscape weekly planner PDF (\(saved.filename))."),
                actionLabel: String(localized: "Weekly Planner PDF"),
                systemImage: "calendar",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createQuoteCardPNG(quote, author, aspectRatio, theme):
            let saved = try StudioAdvancedEngines.createQuoteCardPNG(
                quote: quote,
                author: author,
                aspectRatio: aspectRatio,
                theme: theme
            )
            return StudioExecutionResult(
                summary: String(localized: "Designed a \(aspectRatio) \(theme) editorial quote card PNG (\(saved.filename))."),
                actionLabel: String(localized: "Quote Card"),
                systemImage: "quote.bubble.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .applyImageComicArt:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.applyImageComicArtEffect(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Converted \(saved.count) photo(s) into pop-art comic illustration PNG."),
                actionLabel: String(localized: "Comic Art"),
                systemImage: "sparkles.rectangle.stack.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createMindMapDiagram(centralTopic, branches, theme):
            let saved = try StudioAdvancedEngines.createMindMapDiagramPNG(
                centralTopic: centralTopic,
                branches: branches,
                theme: theme
            )
            return StudioExecutionResult(
                summary: String(localized: "Rendered a \(min(branches.count, 8))-branch visual mind map PNG (\(saved.filename))."),
                actionLabel: String(localized: "Mind Map"),
                systemImage: "point.3.connected.trianglepath.dotted",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .inspectPDFStructure:
            let pdfFile = files.first(where: { isPDFFile($0) }) ?? files[0]
            let report = try await StudioAdvancedEngines.inspectPDFStructure(pdfFile)
            return StudioExecutionResult(
                summary: String(localized: "Inspected page structure and table of contents for \(pdfFile.filename)."),
                actionLabel: String(localized: "PDF Structure"),
                systemImage: "list.bullet.indent",
                textOutput: report,
                outputFiles: [],
                completedAt: .now
            )

        case .applyImageTiltShift:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.applyImageTiltShiftMiniature(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Applied tilt-shift miniature depth-of-field effect to \(saved.count) photo(s)."),
                actionLabel: String(localized: "Tilt-Shift"),
                systemImage: "camera.aperture",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .pickBestPhotos(topCount):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let res = try await StudioAdvancedEngines.pickBestPhotos(targetFiles, topCount: topCount)
            return StudioExecutionResult(
                summary: String(localized: "Selected top \(res.outputs.count) photo(s) using Vision Aesthetics & Face Quality."),
                actionLabel: String(localized: "Best Photos"),
                systemImage: "star.bubble.fill",
                textOutput: res.reportText,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case .straightenHorizon:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let res = try await StudioAdvancedEngines.straightenPhotoHorizon(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Auto-leveled horizon on \(res.correctedCount) of \(res.outputs.count) photo(s) with Vision."),
                actionLabel: String(localized: "Auto-Straighten"),
                systemImage: "level.fill",
                textOutput: res.summaryLines.joined(separator: "\n"),
                outputFiles: res.outputs,
                completedAt: .now
            )

        case let .highlightPDFKeywords(keywords):
            guard let pdfFile = files.first(where: { isPDFFile($0) }) ?? files.first else {
                throw StudioAdvancedEngineError.missingRequiredFile("a PDF document")
            }
            let res = try await StudioAdvancedEngines.highlightPDFKeywords(pdfFile, keywords: keywords)
            let pageSummary = res.matchedPages.isEmpty
                ? String(localized: "No matching keywords found.")
                : String(localized: "Highlighted \(res.matchCount) match(es) across page(s) \(res.matchedPages.map(String.init).joined(separator: ", ")).")
            return StudioExecutionResult(
                summary: pageSummary,
                actionLabel: String(localized: "Highlight PDF"),
                systemImage: "highlighter",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .classifyAudioSounds:
            guard let targetFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files.first else {
                throw StudioAdvancedEngineError.missingRequiredFile("an audio or video file")
            }
            let report = try await StudioAdvancedEngines.classifyAudioSounds(targetFile)
            return StudioExecutionResult(
                summary: String(localized: "Classified on-device sound events in \(targetFile.filename) with SoundAnalysis."),
                actionLabel: String(localized: "Sound Analysis"),
                systemImage: "waveform.badge.magnifyingglass",
                textOutput: report,
                outputFiles: [],
                completedAt: .now
            )

        case let .findSimilarPhotos(maxDistance):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let res = try await StudioAdvancedEngines.findSimilarPhotos(targetFiles, maxDistance: maxDistance)
            let summaryText = res.duplicateGroupsCount == 0
                ? String(localized: "All \(res.outputs.count) photos are visually unique.")
                : String(localized: "Found \(res.duplicateGroupsCount) similar group(s) and kept \(res.outputs.count) best unique photo(s).")
            return StudioExecutionResult(
                summary: summaryText,
                actionLabel: String(localized: "Find Similar Photos"),
                systemImage: "photo.stack.fill",
                textOutput: res.reportText,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case let .detectVideoScenes(sensitivity, exportKeyframes):
            guard let videoFile = files.first(where: { isVideoFile($0) }) ?? files.first else {
                throw StudioAdvancedEngineError.missingRequiredFile("a video file")
            }
            let res = try await StudioAdvancedEngines.detectVideoScenes(
                videoFile,
                sensitivity: sensitivity,
                exportKeyframes: exportKeyframes
            )
            return StudioExecutionResult(
                summary: String(localized: "Detected \(res.sceneCount) scene/slide transition(s) in \(videoFile.filename) with Vision FeaturePrint."),
                actionLabel: String(localized: "Video Scenes"),
                systemImage: "film.stack",
                textOutput: res.reportText,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case .extractTableToCSV:
            let res = try await StudioAdvancedEngines.extractTableToCSV(files)
            return StudioExecutionResult(
                summary: String(localized: "Extracted \(res.rowCount) table row(s) with Vision OCR into \(res.output.filename)."),
                actionLabel: String(localized: "Table to CSV"),
                systemImage: "tablecells.fill",
                textOutput: res.markdownPreview,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .makeSearchablePDF:
            guard let pdfFile = files.first(where: { isPDFFile($0) }) ?? files.first else {
                throw StudioAdvancedEngineError.missingRequiredFile("a PDF document")
            }
            let res = try await StudioAdvancedEngines.createSearchablePDF(pdfFile)
            let msg = res.ocrPageCount > 0
                ? String(localized: "Embedded searchable Vision OCR text across \(res.ocrPageCount) page(s) (\(res.totalBlocks) blocks).")
                : String(localized: "This PDF already contains selectable digital text.")
            return StudioExecutionResult(
                summary: msg,
                actionLabel: String(localized: "Searchable OCR PDF"),
                systemImage: "doc.text.viewfinder",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .upscaleImages(scaleFactor, denoise):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.upscaleAndEnhanceImages(
                targetFiles,
                scaleFactor: scaleFactor,
                denoise: denoise
            )
            let factorStr = scaleFactor.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(scaleFactor))×" : String(format: "%.1f×", scaleFactor)
            return StudioExecutionResult(
                summary: String(localized: "Upscaled and denoised \(saved.count) image(s) by \(factorStr) on GPU."),
                actionLabel: String(localized: "Upscale \(factorStr)"),
                systemImage: "sparkles.rectangle.stack",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .removeVideoSilence:
            guard let videoFile = files.first(where: { isVideoFile($0) }) ?? files.first else {
                throw StudioAdvancedEngineError.missingRequiredFile("a video file")
            }
            let res = try await StudioAdvancedEngines.removeVideoSilence(videoFile)
            return StudioExecutionResult(
                summary: String(localized: "Removed \(String(format: "%.1fs", res.removedSeconds)) of silent pauses across \(res.keptSegments) active segment(s)."),
                actionLabel: String(localized: "Jump-Cut Silence"),
                systemImage: "scissors",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .upscaleVideoSuperResolution(scaleFactor):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.upscaleVideoSuperResolution(
                    videoFile,
                    scaleFactor: scaleFactor,
                    onSubProgress: { sub in
                        let overall = (Double(index) + sub) / Double(max(1, targetFiles.count))
                        onSubProgress?(overall)
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            let scaleLabel = scaleFactor >= 3.0 ? "4×" : "2×"
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Upscaled \(saved.count) videos by \(scaleLabel) using Apple Silicon Super-Resolution.")
                    : String(localized: "Upscaled \(targetFiles[0].filename) (\(lastDetail))."),
                actionLabel: String(localized: "Super-Resolution \(scaleLabel)"),
                systemImage: "sparkles.tv.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .interpolateVideoFrameRate(multiplier, slowMotion):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.interpolateVideoFrameRate(
                    videoFile,
                    multiplier: multiplier,
                    slowMotion: slowMotion,
                    onSubProgress: { sub in
                        let overall = (Double(index) + sub) / Double(max(1, targetFiles.count))
                        onSubProgress?(overall)
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            let title = slowMotion
                ? String(localized: "Optical-Flow Slow-Motion")
                : String(localized: "Frame Interpolation")
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Processed \(saved.count) videos with \(lastDetail).")
                    : String(localized: "Processed \(targetFiles[0].filename) with \(lastDetail)."),
                actionLabel: title,
                systemImage: "timelapse",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .denoiseVideoTemporally(strength):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.denoiseVideoTemporally(
                    videoFile,
                    strength: strength,
                    onSubProgress: { sub in
                        let overall = (Double(index) + sub) / Double(max(1, targetFiles.count))
                        onSubProgress?(overall)
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Temporally denoised \(saved.count) videos (\(lastDetail)).")
                    : String(localized: "Denoised \(targetFiles[0].filename) (\(lastDetail))."),
                actionLabel: String(localized: "Temporal Video Denoise"),
                systemImage: "wand.and.stars",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .applyVideoMotionBlur(strength):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.applyVideoMotionBlur(
                    videoFile,
                    strength: strength,
                    onSubProgress: { sub in
                        let overall = (Double(index) + sub) / Double(max(1, targetFiles.count))
                        onSubProgress?(overall)
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Applied cinematic motion blur to \(saved.count) videos (\(lastDetail)).")
                    : String(localized: "Applied \(lastDetail) to \(targetFiles[0].filename)."),
                actionLabel: String(localized: "Optical-Flow Motion Blur"),
                systemImage: "wind",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .stabilizeVideoWithVision(smoothness):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.stabilizeVideoWithVision(
                    videoFile,
                    smoothness: smoothness,
                    onSubProgress: { sub in
                        let overall = (Double(index) + sub) / Double(max(1, targetFiles.count))
                        onSubProgress?(overall)
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Stabilized \(saved.count) videos with Apple Vision & Metal.")
                    : String(localized: "Stabilized \(targetFiles[0].filename) (\(lastDetail))."),
                actionLabel: String(localized: "Vision Video Stabilize"),
                systemImage: "gyroscope",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .autoEnhanceVideo(sharpen):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.autoEnhanceVideoColorAndClarity(
                    videoFile,
                    sharpen: sharpen,
                    onSubProgress: { sub in
                        let overall = (Double(index) + sub) / Double(max(1, targetFiles.count))
                        onSubProgress?(overall)
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Auto-enhanced color & clarity for \(saved.count) videos on Metal GPU.")
                    : String(localized: "Auto-enhanced \(targetFiles[0].filename) (\(lastDetail))."),
                actionLabel: String(localized: "Auto-Enhance Video"),
                systemImage: "wand.and.stars",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .blurFacesInVideo(mosaic):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.blurFacesInVideo(
                    videoFile,
                    mosaic: mosaic,
                    onSubProgress: { sub in
                        let overall = (Double(index) + sub) / Double(max(1, targetFiles.count))
                        onSubProgress?(overall)
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            let title = mosaic ? String(localized: "Video Face Mosaic") : String(localized: "Video Face Blur")
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Anonymized faces across \(saved.count) videos using Apple Vision.")
                    : String(localized: "Processed \(targetFiles[0].filename) (\(lastDetail))."),
                actionLabel: title,
                systemImage: "eye.slash.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .blurVideoBackground(blurRadius):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.blurVideoBackground(
                    videoFile,
                    blurRadius: blurRadius,
                    onSubProgress: { sub in
                        let overall = (Double(index) + sub) / Double(max(1, targetFiles.count))
                        onSubProgress?(overall)
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Applied Vision portrait background blur to \(saved.count) videos.")
                    : String(localized: "Blurred background on \(targetFiles[0].filename) (\(lastDetail))."),
                actionLabel: String(localized: "Video Portrait Bokeh"),
                systemImage: "camera.aperture",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .replaceVideoBackground(hexColor):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            let bgImage = files.first(where: { isImageFile($0) })
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.replaceVideoBackground(
                    videoFile,
                    hexColor: hexColor,
                    backgroundImageFile: bgImage,
                    onSubProgress: { sub in
                        let overall = (Double(index) + sub) / Double(max(1, targetFiles.count))
                        onSubProgress?(overall)
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Replaced video background across \(saved.count) videos with Apple Vision.")
                    : String(localized: "Replaced background on \(targetFiles[0].filename) (\(lastDetail))."),
                actionLabel: String(localized: "Replace Video Background"),
                systemImage: "person.and.background.dotted",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .removeVideoBackgroundWithAlpha(codec):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.removeVideoBackgroundWithAlpha(
                    videoFile,
                    codec: codec,
                    onSubProgress: { sub in
                        let overall = (Double(index) + sub) / Double(max(1, targetFiles.count))
                        onSubProgress?(overall)
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Exported \(saved.count) transparent-background alpha videos (.mov).")
                    : String(localized: "Exported \(targetFiles[0].filename) (\(lastDetail))."),
                actionLabel: String(localized: "Transparent Alpha Video"),
                systemImage: "person.and.background.dotted",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .smartSubjectReframeVideo(aspectRatio):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.smartSubjectReframeVideo(
                    videoFile,
                    aspectRatio: aspectRatio,
                    onSubProgress: { sub in
                        let overall = (Double(index) + sub) / Double(max(1, targetFiles.count))
                        onSubProgress?(overall)
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Smart-tracked & reframed \(saved.count) videos to \(aspectRatio).")
                    : String(localized: "Smart-tracked & reframed \(targetFiles[0].filename) (\(lastDetail))."),
                actionLabel: String(localized: "AI Subject-Track Reframe"),
                systemImage: "viewfinder",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .extractPhotoAuxiliaryMaps:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let res = try await StudioImageIOAppleEngines.extractPhotoAuxiliaryMaps(
                targetFiles,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: res.mapCount == 0
                    ? String(localized: "No embedded ImageIO auxiliary maps (Depth, Portrait Matte, or HDR Gain Map) were found.")
                    : String(localized: "Extracted \(res.mapCount) embedded ImageIO auxiliary map(s) as PNG."),
                actionLabel: String(localized: "Photo Depth & HDR Maps"),
                systemImage: "sun.max.trianglebadge.exclamationmark",
                textOutput: res.reportText,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case let .convertHDRGainMapPhoto(mode, outputFormat):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? [files[0]] : imageFiles
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, imageFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioImageIOAppleEngines.convertHDRGainMapPhoto(
                    imageFile,
                    mode: mode,
                    outputFormat: outputFormat,
                    onSubProgress: { sub in
                        let overall = (Double(index) + sub) / Double(max(1, targetFiles.count))
                        onSubProgress?(overall)
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Converted \(saved.count) photos with ImageIO HDR Gain Map pipeline (\(lastDetail)).")
                    : String(localized: "Converted \(targetFiles[0].filename) (\(lastDetail))."),
                actionLabel: String(localized: "HDR Gain Map Convert"),
                systemImage: "sun.max.trianglebadge.exclamationmark",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .redactTextInVideo(keywords, mosaic):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.redactTextInVideo(
                    videoFile,
                    keywords: keywords,
                    mosaic: mosaic,
                    onSubProgress: { sub in
                        let overall = (Double(index) + sub) / Double(max(1, targetFiles.count))
                        onSubProgress?(overall)
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Redacted sensitive text across \(saved.count) videos using Apple Vision.")
                    : String(localized: "Processed \(targetFiles[0].filename) (\(lastDetail))."),
                actionLabel: String(localized: "Video Text Redact"),
                systemImage: "text.viewfinder",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .applyColorLUTToVideo(preset, intensity):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            let lutFile = files.first { URL(filePath: $0.filename).pathExtension.lowercased() == "cube" }
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.applyColorLUTToVideo(
                    videoFile,
                    lutFile: lutFile,
                    preset: preset,
                    intensity: intensity,
                    onSubProgress: { sub in
                        let overall = (Double(index) + sub) / Double(max(1, targetFiles.count))
                        onSubProgress?(overall)
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Applied 3D color LUT grading to \(saved.count) videos on Metal GPU.")
                    : String(localized: "Graded \(targetFiles[0].filename) (\(lastDetail))."),
                actionLabel: String(localized: "Video 3D LUT Grade"),
                systemImage: "camera.filters",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .convertSpatialVideo(mode):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.convertSpatialVideo(
                    videoFile,
                    mode: mode,
                    onSubProgress: { sub in
                        let overall = (Double(index) + sub) / Double(max(1, targetFiles.count))
                        onSubProgress?(overall)
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Converted \(saved.count) Spatial/3D videos (\(lastDetail)).")
                    : String(localized: "Converted \(targetFiles[0].filename) (\(lastDetail))."),
                actionLabel: String(localized: "Spatial Video Convert"),
                systemImage: "visionpro",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .editPhotoMetadataLossless(metadataSpec):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let res = try await StudioImageIOAppleEngines.editPhotoMetadataLossless(
                targetFiles,
                metadataSpec: metadataSpec,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Losslessly updated \(res.updatedFieldsSummary) metadata on \(res.outputs.count) photo(s) with ImageIO."),
                actionLabel: String(localized: "Lossless EXIF/IPTC Edit"),
                systemImage: "tag.circle.fill",
                textOutput: nil,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case let .createAnimatedWebPOrAPNG(format, frameDelaySeconds):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.count >= 2 ? imageFiles : files
            let saved = try await StudioImageIOAppleEngines.createAnimatedWebPOrAPNG(
                targetFiles,
                format: format,
                frameDelaySeconds: frameDelaySeconds,
                onSubProgress: onSubProgress
            )
            let fmtLabel = saved.fileExtension.uppercased() == "PNG" ? "APNG" : "Animated WebP"
            return StudioExecutionResult(
                summary: String(localized: "Created a 24-bit \(fmtLabel) from \(targetFiles.count) image(s)."),
                actionLabel: fmtLabel,
                systemImage: "sparkles.tv",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .autoDuckBackgroundMusic(duckDepthDB):
            let primaryFile: IntentFile
            let bgmFile: IntentFile
            if let video = files.first(where: { isVideoFile($0) }),
               let audio = files.first(where: { isAudioFile($0) }) {
                primaryFile = video
                bgmFile = audio
            } else {
                let audios = files.filter { isAudioFile($0) }
                guard audios.count >= 2 else {
                    throw StudioNativeError.missingVideoAndAudioPair
                }
                primaryFile = audios[0]
                bgmFile = audios[1]
            }
            let res = try await StudioVideoToolboxAppleEngines.autoDuckBackgroundMusic(
                primaryFile: primaryFile,
                bgmFile: bgmFile,
                duckDepthDB: duckDepthDB,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Auto-ducked \(bgmFile.filename) under \(primaryFile.filename) (\(res.detailLabel))."),
                actionLabel: String(localized: "Auto-Duck BGM"),
                systemImage: "waveform.and.mic",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .packageHLSStream(maxRenditions):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.packageHLSStream(
                videoFile,
                maxRenditions: maxRenditions,
                onSubProgress: onSubProgress
            )
            let rungs = res.renditionLabels.joined(separator: " / ")
            return StudioExecutionResult(
                summary: String(localized: "Packaged adaptive HLS stream (\(rungs), \(res.segmentCount) segments + master.m3u8) into \(res.output.filename)."),
                actionLabel: String(localized: "HLS Stream Package"),
                systemImage: "dot.radiowaves.left.and.right",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .embedVideoChapters(chaptersSpec):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.embedVideoChapters(
                videoFile,
                chaptersSpec: chaptersSpec,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Losslessly embedded \(res.chapterCount) native chapter marker(s) into \(res.output.filename)."),
                actionLabel: String(localized: "Video Chapters"),
                systemImage: "list.bullet.rectangle.portrait.fill",
                textOutput: res.reportText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateColorScopes:
            let targetFile = files.first(where: { isVideoFile($0) || isImageFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.generateColorScopes(
                targetFile,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Rendered Broadcast QC Color Scopes for \(targetFile.filename) (\(res.detailLabel))."),
                actionLabel: String(localized: "Broadcast Color Scopes"),
                systemImage: "waveform.path.ecg.rectangle.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .denoiseAudio(strength):
            let targetFiles = preferredAudioOrVideoFiles(files)
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, item) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.denoiseAudio(
                    item,
                    strength: strength,
                    onSubProgress: { sub in
                        onSubProgress?((Double(index) + sub) / Double(max(1, targetFiles.count)))
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Denoised audio across \(saved.count) files (\(lastDetail)).")
                    : String(localized: "Cleaned background noise from \(targetFiles[0].filename) (\(lastDetail))."),
                actionLabel: String(localized: "Audio Denoise"),
                systemImage: "waveform.badge.minus",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .pitchShiftAudio(semitones):
            let targetFiles = preferredAudioOrVideoFiles(files)
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, item) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.pitchShiftAudio(
                    item,
                    semitones: semitones,
                    onSubProgress: { sub in
                        onSubProgress?((Double(index) + sub) / Double(max(1, targetFiles.count)))
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Pitch-shifted \(saved.count) files (\(lastDetail)).")
                    : String(localized: "Pitch-shifted \(targetFiles[0].filename) (\(lastDetail))."),
                actionLabel: String(localized: "Pitch Shift"),
                systemImage: "tuningfork",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .mergeExposureHDR:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.count >= 2 ? imageFiles : files
            let res = try await StudioImageIOAppleEngines.mergeExposureHDR(
                targetFiles,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Fused \(targetFiles.count) bracketed exposures (\(res.alignedCount) Vision-aligned, \(res.dimensions) Display P3) into \(res.output.filename)."),
                actionLabel: String(localized: "HDR Exposure Fusion"),
                systemImage: "sun.max.trianglebadge.exclamationmark",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .createMultiPageTIFF:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.count >= 2 ? imageFiles : files
            let saved = try await StudioImageIOAppleEngines.createMultiPageTIFF(
                targetFiles,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Combined \(targetFiles.count) images into lossless multi-page LZW TIFF (\(saved.filename))."),
                actionLabel: String(localized: "Multi-Page TIFF"),
                systemImage: "square.stack.3d.down.right.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .createFaviconICO:
            let imageFile = files.first(where: { isImageFile($0) }) ?? files[0]
            let saved = try await StudioImageIOAppleEngines.createFaviconICO(
                imageFile,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Generated multi-resolution Windows/Web favicon.ico (16–256px) from \(imageFile.filename)."),
                actionLabel: String(localized: "Favicon ICO"),
                systemImage: "app.badge.checkmark",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .measureLoudnessLUFS:
            let targetFiles = preferredAudioOrVideoFiles(files)
            let res = try await StudioVideoToolboxAppleEngines.measureLoudnessLUFS(
                targetFiles,
                onSubProgress: onSubProgress
            )
            let summaryText: String
            if let lufs = res.integratedLUFS, let peak = res.truePeakDBTP {
                summaryText = String(localized: "Measured EBU R128 loudness: \(String(format: "%.1f", lufs)) LUFS (True Peak \(String(format: "%.1f", peak)) dBTP) with YouTube/Spotify/Podcast/Broadcast QC.")
            } else {
                summaryText = String(localized: "Measured EBU R128 loudness & True Peak for \(targetFiles.count) file(s).")
            }
            return StudioExecutionResult(
                summary: summaryText,
                actionLabel: String(localized: "Loudness QC (LUFS)"),
                systemImage: "waveform.path.ecg",
                textOutput: res.reportMarkdown,
                outputFiles: [],
                completedAt: .now
            )

        case let .createTimelapseVideo(speedMultiplier, blendFrames):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.createTimelapseVideo(
                    videoFile,
                    speedMultiplier: speedMultiplier,
                    blendFrames: blendFrames,
                    onSubProgress: { sub in
                        let overall = (Double(index) + sub) / Double(max(1, targetFiles.count))
                        onSubProgress?(overall)
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Created \(saved.count) timelapse videos (\(lastDetail)).")
                    : String(localized: "Created timelapse from \(targetFiles[0].filename) (\(lastDetail))."),
                actionLabel: String(localized: "Timelapse Video"),
                systemImage: "timelapse",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .crossfadeMergeVideos(transition, durationSeconds):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.count >= 2 ? videoFiles : files
            let res = try await StudioVideoToolboxAppleEngines.crossfadeMergeVideos(
                targetFiles,
                transition: transition,
                durationSeconds: durationSeconds,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Merged \(targetFiles.count) videos with smooth transitions (\(res.detailLabel))."),
                actionLabel: String(localized: "Crossfade Montage"),
                systemImage: "film.stack.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .createVideoGridWall:
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.count >= 2 ? videoFiles : files
            let res = try await StudioVideoToolboxAppleEngines.createVideoGridWall(
                targetFiles,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Composed synchronized video wall (\(res.detailLabel))."),
                actionLabel: String(localized: "Video Grid Wall"),
                systemImage: "rectangle.grid.2x2.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .deflickerVideo(windowSize, deband):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.deflickerVideo(
                    videoFile,
                    windowSize: windowSize,
                    deband: deband,
                    onSubProgress: { sub in
                        let overall = (Double(index) + sub) / Double(max(1, targetFiles.count))
                        onSubProgress?(overall)
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Removed flicker across \(saved.count) videos (\(lastDetail)).")
                    : String(localized: "Removed flicker from \(targetFiles[0].filename) (\(lastDetail))."),
                actionLabel: String(localized: "Video Deflicker"),
                systemImage: "wand.and.stars",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .deinterlaceVideo:
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.deinterlaceVideo(
                    videoFile,
                    onSubProgress: { sub in
                        let overall = (Double(index) + sub) / Double(max(1, targetFiles.count))
                        onSubProgress?(overall)
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Deinterlaced \(saved.count) videos to smooth progressive HEVC.")
                    : String(localized: "Deinterlaced \(targetFiles[0].filename) (\(lastDetail))."),
                actionLabel: String(localized: "Deinterlace Video"),
                systemImage: "wand.and.stars",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .reverseAudio:
            let targetFiles = preferredAudioOrVideoFiles(files)
            var saved: [StudioOutputFile] = []
            for (index, mediaFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.reverseAudio(
                    mediaFile,
                    onSubProgress: { sub in
                        let overall = (Double(index) + sub) / Double(max(1, targetFiles.count))
                        onSubProgress?(overall)
                    }
                )
                saved.append(res.output)
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Reversed audio playback for \(saved.count) files.")
                    : String(localized: "Reversed audio playback for \(targetFiles[0].filename)."),
                actionLabel: String(localized: "Reverse Audio"),
                systemImage: "backward.frame.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .applyAudioReverb(preset, wetDryMix):
            let targetFiles = preferredAudioOrVideoFiles(files)
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, mediaFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.applyAudioReverb(
                    mediaFile,
                    preset: preset,
                    wetDryMix: wetDryMix,
                    onSubProgress: { sub in
                        let overall = (Double(index) + sub) / Double(max(1, targetFiles.count))
                        onSubProgress?(overall)
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Applied offline Apple AudioUnit reverb to \(saved.count) files (\(lastDetail)).")
                    : String(localized: "Processed \(targetFiles[0].filename) (\(lastDetail))."),
                actionLabel: String(localized: "Studio Reverb"),
                systemImage: "hifispeaker.2.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .stitchPanorama:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.count >= 2 ? imageFiles : files
            let res = try await StudioImageIOAppleEngines.stitchPanorama(
                targetFiles,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Aligned and stitched \(res.stitchedCount) photos into a seamless \(res.dimensions) Display P3 panorama (\(res.output.filename))."),
                actionLabel: String(localized: "Vision Panorama"),
                systemImage: "pano.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .mergeFocusStack:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.count >= 2 ? imageFiles : files
            let res = try await StudioImageIOAppleEngines.mergeFocusStack(
                targetFiles,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Aligned and focus-stacked \(res.stackedCount) photos into an all-in-focus \(res.dimensions) Display P3 PNG (\(res.output.filename))."),
                actionLabel: String(localized: "Focus Stack HDR"),
                systemImage: "camera.aperture",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createSpriteSheetPNG(columns):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.count >= 2 ? imageFiles : files
            let res = try await StudioImageIOAppleEngines.createSpriteSheetPNG(
                targetFiles,
                columns: columns,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Packed \(res.frameCount) images into a \(res.columns)×\(res.rows) transparent sprite sheet (\(res.cellSize) cells) + JSON atlas."),
                actionLabel: String(localized: "Sprite Sheet & Atlas"),
                systemImage: "square.grid.3x3.fill",
                textOutput: nil,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case let .chromaKeyVideo(keyColor, tolerance, transparentAlpha):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            let bgImage = files.first(where: { isImageFile($0) })
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.chromaKeyVideo(
                    videoFile,
                    keyColor: keyColor,
                    tolerance: tolerance,
                    transparentAlpha: transparentAlpha,
                    backgroundImageFile: bgImage,
                    onSubProgress: { sub in
                        let overall = (Double(index) + sub) / Double(max(1, targetFiles.count))
                        onSubProgress?(overall)
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Chroma-keyed \(saved.count) videos on Metal GPU.")
                    : String(localized: "Chroma-keyed \(targetFiles[0].filename) (\(lastDetail))."),
                actionLabel: String(localized: "Chroma Key Video"),
                systemImage: "person.and.background.dotted",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .burnTimecodeOnVideo(label, corner):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.burnTimecodeOnVideo(
                    videoFile,
                    label: label,
                    corner: corner,
                    onSubProgress: { sub in
                        let overall = (Double(index) + sub) / Double(max(1, targetFiles.count))
                        onSubProgress?(overall)
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Burned SMPTE timecode onto \(saved.count) videos.")
                    : String(localized: "Burned SMPTE timecode onto \(targetFiles[0].filename) (\(lastDetail))."),
                actionLabel: String(localized: "SMPTE Timecode Burn-In"),
                systemImage: "timer",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createKenBurnsVideo(motionStyle, secondsPerPhoto):
            let imageFiles = files.filter { isImageFile($0) }
            let targetImages = imageFiles.isEmpty ? files : imageFiles
            let bgAudio = files.first(where: { isAudioFile($0) })
            let res = try await StudioVideoToolboxAppleEngines.createKenBurnsVideo(
                targetImages,
                motionStyle: motionStyle,
                secondsPerPhoto: secondsPerPhoto,
                audioFile: bgAudio,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Rendered Ken Burns video from \(targetImages.count) photo(s) (\(res.detailLabel))."),
                actionLabel: String(localized: "Ken Burns Video"),
                systemImage: "photo.tv",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createVideoPreviewLoop(clipCount, clipDurationSeconds):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.createVideoPreviewLoop(
                    videoFile,
                    clipCount: clipCount,
                    clipDurationSeconds: clipDurationSeconds,
                    onSubProgress: { sub in
                        let overall = (Double(index) + sub) / Double(max(1, targetFiles.count))
                        onSubProgress?(overall)
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Created highlight preview loops for \(saved.count) videos.")
                    : String(localized: "Created highlight preview loop for \(targetFiles[0].filename) (\(lastDetail))."),
                actionLabel: String(localized: "Video Preview Loop"),
                systemImage: "repeat.circle.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .freezeFrameHighlight(atSeconds, holdSeconds, emphasize):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.freezeFrameHighlight(
                    videoFile,
                    atSeconds: atSeconds,
                    holdSeconds: holdSeconds,
                    emphasize: emphasize,
                    onSubProgress: { sub in
                        let overall = (Double(index) + sub) / Double(max(1, targetFiles.count))
                        onSubProgress?(overall)
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Rendered freeze-frame highlights on \(saved.count) videos.")
                    : String(localized: "Rendered freeze-frame highlight on \(targetFiles[0].filename) (\(lastDetail))."),
                actionLabel: String(localized: "Freeze-Frame Highlight"),
                systemImage: "pause.circle.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .applyAudioEQ(preset):
            let mediaFiles = files.filter { isAudioFile($0) || isVideoFile($0) }
            let targetFiles = mediaFiles.isEmpty ? [files[0]] : mediaFiles
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, mediaFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.applyAudioEQ(
                    mediaFile,
                    preset: preset,
                    onSubProgress: { sub in
                        let overall = (Double(index) + sub) / Double(max(1, targetFiles.count))
                        onSubProgress?(overall)
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Applied 5-band AVAudioUnitEQ across \(saved.count) files (\(lastDetail)).")
                    : String(localized: "Applied 5-band EQ to \(targetFiles[0].filename) (\(lastDetail))."),
                actionLabel: String(localized: "Audio 5-Band EQ"),
                systemImage: "slider.vertical.3",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .splitAudioBySilence(minSilenceSeconds, noiseThresholdDB):
            let mediaFiles = files.filter { isAudioFile($0) || isVideoFile($0) }
            let targetFile = mediaFiles.first ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.splitAudioBySilence(
                targetFile,
                minSilenceSeconds: minSilenceSeconds,
                noiseThresholdDB: noiseThresholdDB,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Split \(targetFile.filename) into \(res.segmentCount) tracks by silence."),
                actionLabel: String(localized: "Split Audio by Silence"),
                systemImage: "scissors",
                textOutput: res.reportText,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case let .matchPhotoColorStyle(strength):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.count >= 2 ? imageFiles : files
            let res = try await StudioImageIOAppleEngines.matchPhotoColorStyle(
                targetFiles,
                strength: strength,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Matched color style from \(res.referenceName) onto \(res.outputs.count) photo(s) at \(res.strengthPercent)% strength."),
                actionLabel: String(localized: "Color Style Match"),
                systemImage: "paintpalette.fill",
                textOutput: nil,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case .makeSeamlessTexture:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioImageIOAppleEngines.makeSeamlessTexture(
                targetFiles,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: saved.count > 1
                    ? String(localized: "Generated \(saved.count) seamless tileable textures on Metal GPU.")
                    : String(localized: "Generated seamless tileable texture from \(targetFiles[0].filename)."),
                actionLabel: String(localized: "Seamless Texture"),
                systemImage: "square.grid.2x2.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .extractFacePortraits(outputSizePx):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let res = try await StudioImageIOAppleEngines.extractFacePortraits(
                targetFiles,
                outputSizePx: outputSizePx,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: res.faceCount > 0
                    ? String(localized: "Extracted \(res.faceCount) square face portrait(s) (\(res.outputSizePx)×\(res.outputSizePx)px) with Apple Vision.")
                    : String(localized: "No faces were detected in the attached image(s)."),
                actionLabel: String(localized: "Extract Face Portraits"),
                systemImage: "person.crop.square.fill",
                textOutput: nil,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case let .generateEditProxyVideo(profile):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.generateEditProxyVideo(
                    videoFile,
                    profile: profile,
                    onSubProgress: { sub in
                        onSubProgress?((Double(index) + sub) / Double(max(1, targetFiles.count)))
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Generated \(saved.count) NLE editing proxy videos (\(lastDetail)).")
                    : String(localized: "Generated NLE editing proxy for \(targetFiles[0].filename) (\(lastDetail))."),
                actionLabel: String(localized: "NLE Editing Proxy"),
                systemImage: "film.stack",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .detectVideoBlackAndFreezeFrames(blackDuration, freezeDuration):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.detectVideoBlackAndFreezeFrames(
                videoFile,
                blackDuration: blackDuration,
                freezeDuration: freezeDuration,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Broadcast QC scan on \(videoFile.filename): \(res.blackCount) blackout(s), \(res.freezeCount) frozen-frame interval(s)."),
                actionLabel: String(localized: "Black & Freeze QC"),
                systemImage: "exclamationmark.triangle.fill",
                textOutput: res.reportText,
                outputFiles: [],
                completedAt: .now
            )

        case let .applyVideoVignetteAndGrain(style, intensity):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.applyVideoVignetteAndGrain(
                    videoFile,
                    style: style,
                    intensity: intensity,
                    onSubProgress: { sub in
                        onSubProgress?((Double(index) + sub) / Double(max(1, targetFiles.count)))
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Applied analog film grain & vignette to \(saved.count) videos (\(lastDetail)).")
                    : String(localized: "Applied \(lastDetail) to \(targetFiles[0].filename)."),
                actionLabel: String(localized: "Film Grain & Vignette"),
                systemImage: "camera.filters",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .burnLowerThirdTitle(name, subtitle, startSeconds, durationSeconds):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.burnLowerThirdTitle(
                videoFile,
                name: name,
                subtitle: subtitle,
                startSeconds: startSeconds,
                durationSeconds: durationSeconds,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Burned broadcast lower-third chyron onto \(videoFile.filename) (\(res.detailLabel))."),
                actionLabel: String(localized: "Lower-Third Chyron"),
                systemImage: "rectangle.bottomthird.inset.filled",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .compressAndLimitAudio(preset):
            let targetFiles = preferredAudioOrVideoFiles(files)
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, mediaFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.compressAndLimitAudio(
                    mediaFile,
                    preset: preset,
                    onSubProgress: { sub in
                        onSubProgress?((Double(index) + sub) / Double(max(1, targetFiles.count)))
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Compressed & limited \(saved.count) audio files (\(lastDetail)).")
                    : String(localized: "Processed \(targetFiles[0].filename) (\(lastDetail))."),
                actionLabel: String(localized: "Dynamics Compressor"),
                systemImage: "waveform.badge.plus",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .applyAudioStereoProcessor(mode, width):
            let targetFiles = preferredAudioOrVideoFiles(files)
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, mediaFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.applyAudioStereoProcessor(
                    mediaFile,
                    mode: mode,
                    width: width,
                    onSubProgress: { sub in
                        onSubProgress?((Double(index) + sub) / Double(max(1, targetFiles.count)))
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Applied stereo processing to \(saved.count) files (\(lastDetail)).")
                    : String(localized: "Processed \(targetFiles[0].filename) (\(lastDetail))."),
                actionLabel: String(localized: "Stereo Processor"),
                systemImage: "hifispeaker.2.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .applyAudioDelayEcho(preset, wetDryMix):
            let targetFiles = preferredAudioOrVideoFiles(files)
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, mediaFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.applyAudioDelayEcho(
                    mediaFile,
                    preset: preset,
                    wetDryMix: wetDryMix,
                    onSubProgress: { sub in
                        onSubProgress?((Double(index) + sub) / Double(max(1, targetFiles.count)))
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Applied offline delay/echo to \(saved.count) files (\(lastDetail)).")
                    : String(localized: "Processed \(targetFiles[0].filename) (\(lastDetail))."),
                actionLabel: String(localized: "Audio Delay & Echo"),
                systemImage: "waveform.path",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .simulateColorBlindness(mode):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let res = try await StudioImageIOAppleEngines.simulateColorBlindness(
                targetFiles,
                mode: mode,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Rendered \(res.modeLabel) simulation for \(res.outputs.count) image(s)."),
                actionLabel: String(localized: "Color-Vision Simulator"),
                systemImage: "eye.fill",
                textOutput: nil,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case .generateImageDiffHeatmap:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.count >= 2 ? imageFiles : files
            let res = try await StudioImageIOAppleEngines.generateImageDiffHeatmap(
                targetFiles,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Computed pixel-level diff heatmap (PSNR \(String(format: "%.2f dB", res.psnrDB)), \(String(format: "%.2f%%", res.changedPercent)) changed)."),
                actionLabel: String(localized: "Image Diff Heatmap"),
                systemImage: "square.on.square.intersection.dashed",
                textOutput: res.reportText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .dehazeAndLocalClarity(strength):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioImageIOAppleEngines.dehazeAndLocalClarity(
                targetFiles,
                strength: strength,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: saved.count > 1
                    ? String(localized: "Dehazed and enhanced local clarity on \(saved.count) photos on Metal GPU.")
                    : String(localized: "Dehazed and enhanced local clarity on \(targetFiles[0].filename)."),
                actionLabel: String(localized: "Dehaze & Clarity"),
                systemImage: "sun.haze.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .toneMapHDRVideo(targetPeakNits, saturationBoost):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.toneMapHDRVideo(
                videoFile,
                targetPeakNits: targetPeakNits,
                saturationBoost: saturationBoost,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Tone-mapped HDR video \(videoFile.filename) to Rec.709 SDR (\(res.detailLabel))."),
                actionLabel: String(localized: "HDR→SDR Tone Map"),
                systemImage: "sun.max.trianglebadge.exclamationmark.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .speedRampVideo(startSeconds, endSeconds, speedMultiplier):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.speedRampVideo(
                videoFile,
                startSeconds: startSeconds,
                endSeconds: endSeconds,
                speedMultiplier: speedMultiplier,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Applied speed ramp to \(videoFile.filename) (\(res.detailLabel))."),
                actionLabel: String(localized: "Speed Ramp"),
                systemImage: "gauge.with.needle.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .fixAVSyncOffset(offsetMilliseconds):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.fixAVSyncOffset(
                videoFile,
                offsetMilliseconds: offsetMilliseconds,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Adjusted A/V lip-sync offset on \(videoFile.filename) (\(res.detailLabel))."),
                actionLabel: String(localized: "A/V Sync Fix"),
                systemImage: "waveform.and.magnifyingglass",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .addVideoProgressBar(position, colorHex, heightPixels):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.addVideoProgressBar(
                videoFile,
                position: position,
                colorHex: colorHex,
                heightPixels: heightPixels,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Added animated progress bar to \(videoFile.filename) (\(res.detailLabel))."),
                actionLabel: String(localized: "Video Progress Bar"),
                systemImage: "slider.horizontal.below.rectangle",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .addLetterboxBars(aspectRatio, colorHex):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.addLetterboxBars(
                videoFile,
                aspectRatio: aspectRatio,
                colorHex: colorHex,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Applied cinematic letterbox bars to \(videoFile.filename) (\(res.detailLabel))."),
                actionLabel: String(localized: "Cinematic Letterbox"),
                systemImage: "rectangle.compress.vertical",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .analyzeVideoBitrateProfile:
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.analyzeVideoBitrateProfile(
                videoFile,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Analyzed bitrate profile for \(videoFile.filename) (avg \(String(format: "%.0f kbps", res.averageBitrateKbps)), \(res.keyframeCount) keyframes)."),
                actionLabel: String(localized: "Bitrate & GOP Profile"),
                systemImage: "chart.xyaxis.line",
                textOutput: res.reportText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .applyAudioNoiseGate(thresholdDB, attackMs, releaseMs):
            let mediaFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.applyAudioNoiseGate(
                mediaFile,
                thresholdDB: thresholdDB,
                attackMs: attackMs,
                releaseMs: releaseMs,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Applied Accelerate vDSP noise gate to \(mediaFile.filename) (\(res.detailLabel))."),
                actionLabel: String(localized: "Audio Noise Gate"),
                systemImage: "waveform.slash",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createSeamlessAudioLoop(crossfadeSeconds, loopCount):
            let mediaFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.createSeamlessAudioLoop(
                mediaFile,
                crossfadeSeconds: crossfadeSeconds,
                loopCount: loopCount,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Created seamless audio loop from \(mediaFile.filename) (\(res.detailLabel))."),
                actionLabel: String(localized: "Seamless Audio Loop"),
                systemImage: "repeat.circle.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .analyzeAudioPhaseAndClipping:
            let mediaFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.analyzeAudioPhaseAndClipping(
                mediaFile,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Analyzed stereo phase & clipping for \(mediaFile.filename) (correlation \(String(format: "%+.2f", res.phaseCorrelation)), \(res.clippedSamples) clipped)."),
                actionLabel: String(localized: "Audio Phase & Clipping QC"),
                systemImage: "waveform.badge.magnifyingglass",
                textOutput: res.reportText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .autoWhiteBalancePhoto(strength):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioImageIOAppleEngines.autoWhiteBalancePhoto(
                targetFiles,
                strength: strength,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: saved.count > 1
                    ? String(localized: "Auto white-balanced \(saved.count) photos with vDSP & Metal GPU.")
                    : String(localized: "Auto white-balanced \(targetFiles[0].filename) with vDSP & Metal GPU."),
                actionLabel: String(localized: "Auto White Balance"),
                systemImage: "camera.filters",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .analyzeSaliencyHeatmap:
            let imageFile = files.first(where: { isImageFile($0) }) ?? files[0]
            let res = try await StudioImageIOAppleEngines.analyzeSaliencyHeatmap(
                imageFile,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Generated Vision attention saliency heatmap for \(imageFile.filename) (\(res.focalRegionCount) focal regions)."),
                actionLabel: String(localized: "Saliency Heatmap"),
                systemImage: "eye.trianglebadge.exclamationmark.fill",
                textOutput: res.reportText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createAnimatedHEICS(fps, loopCount):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioImageIOAppleEngines.createAnimatedHEICS(
                targetFiles,
                fps: fps,
                loopCount: loopCount,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Created animated HEICS sequence from \(targetFiles.count) images (\(String(format: "%.1f fps", fps)))."),
                actionLabel: String(localized: "Animated HEICS"),
                systemImage: "photo.stack.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .colorCorrectVideo(exposureEV, temperatureShift, contrast, saturation):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.colorCorrectVideo(
                videoFile,
                exposureEV: exposureEV,
                temperatureShift: temperatureShift,
                contrast: contrast,
                saturation: saturation,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Color-corrected \(videoFile.filename) (\(res.detailLabel))."),
                actionLabel: String(localized: "Video Color Correction"),
                systemImage: "slider.horizontal.3",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .correctVideoLensDistortion(strength):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.correctVideoLensDistortion(
                videoFile,
                strength: strength,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Corrected lens distortion on \(videoFile.filename) (\(res.detailLabel))."),
                actionLabel: String(localized: "Lens Distortion Correction"),
                systemImage: "camera.aperture",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .splitVideoByScenes(sensitivity):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let clips = try await StudioVideoToolboxAppleEngines.splitVideoByScenes(
                videoFile,
                sensitivity: sensitivity,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Split \(videoFile.filename) into \(clips.count) scene clips using Vision scene detection."),
                actionLabel: String(localized: "Split Video by Scenes"),
                systemImage: "scissors",
                textOutput: nil,
                outputFiles: clips,
                completedAt: .now
            )

        case let .addSafeZoneGuide(platform):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.addSafeZoneGuide(
                videoFile,
                platform: platform,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Overlaid \(res.detailLabel) onto \(videoFile.filename)."),
                actionLabel: String(localized: "Safe-Zone QC Guide"),
                systemImage: "viewfinder",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .addVideoAudioSpectrumOverlay(position, colorHex):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.addVideoAudioSpectrumOverlay(
                videoFile,
                position: position,
                colorHex: colorHex,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Rendered vDSP FFT audio spectrum overlay onto \(videoFile.filename) (\(res.detailLabel))."),
                actionLabel: String(localized: "Audio Spectrum Overlay"),
                systemImage: "waveform.path.ecg.rectangle",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .applyAudioDeEsser(thresholdDB, frequencyHz):
            let mediaFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.applyAudioDeEsser(
                mediaFile,
                thresholdDB: thresholdDB,
                frequencyHz: frequencyHz,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Applied Accelerate vDSP de-esser to \(mediaFile.filename) (\(res.detailLabel))."),
                actionLabel: String(localized: "Audio De-Esser"),
                systemImage: "waveform.badge.minus",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .removeAudioMainsHum(frequencyHz):
            let mediaFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.removeAudioMainsHum(
                mediaFile,
                frequencyHz: frequencyHz,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Filtered \(frequencyHz) Hz AC mains hum & harmonics from \(mediaFile.filename)."),
                actionLabel: String(localized: "Mains Hum Removal"),
                systemImage: "bolt.slash.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .applyVocalEffect(preset):
            let mediaFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.applyVocalEffect(
                mediaFile,
                preset: preset,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Applied vocal effect to \(mediaFile.filename) (\(res.detailLabel))."),
                actionLabel: String(localized: "Vocal FX"),
                systemImage: "mic.badge.plus",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .analyzeAudioBPMAndKey:
            let mediaFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.analyzeAudioBPMAndKey(
                mediaFile,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Detected \(String(format: "%.1f BPM", res.bpm)) and key \(res.keyName) for \(mediaFile.filename)."),
                actionLabel: String(localized: "BPM & Musical Key"),
                systemImage: "metronome.fill",
                textOutput: res.reportText,
                outputFiles: [],
                completedAt: .now
            )

        case let .recoverPhotoShadowsHighlights(shadowBoost, highlightRecovery):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioImageIOAppleEngines.recoverPhotoShadowsHighlights(
                targetFiles,
                shadowBoost: shadowBoost,
                highlightRecovery: highlightRecovery,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Recovered shadows & highlights for \(saved.count) photo(s) on Metal GPU."),
                actionLabel: String(localized: "Shadows & Highlights Recovery"),
                systemImage: "sun.and.horizon.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .replacePhotoColorHue(targetHueDegrees, hueShiftDegrees, saturationScale):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioImageIOAppleEngines.replacePhotoColorHue(
                targetFiles,
                targetHueDegrees: targetHueDegrees,
                hueShiftDegrees: hueShiftDegrees,
                saturationScale: saturationScale,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Replaced selective color hue for \(saved.count) photo(s) using 3D Metal ColorCube."),
                actionLabel: String(localized: "Selective Color Replace"),
                systemImage: "paintpalette.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .analyzeImageHistogramQC:
            let imageFile = files.first(where: { isImageFile($0) }) ?? files[0]
            let res = try await StudioImageIOAppleEngines.analyzeImageHistogramQC(
                imageFile,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Generated RGB/Luminance histogram QC for \(imageFile.filename) (shadow clip \(String(format: "%.1f%%", res.shadowClipPercent)), highlight clip \(String(format: "%.1f%%", res.highlightClipPercent)))."),
                actionLabel: String(localized: "Image Histogram QC"),
                systemImage: "chart.bar.xaxis",
                textOutput: res.reportText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .autoWhiteBalanceVideo(strength):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.autoWhiteBalanceVideo(
                videoFile,
                strength: strength,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Balanced white point for \(videoFile.filename) (\(res.detailLabel))."),
                actionLabel: String(localized: "Video Auto White Balance"),
                systemImage: "camera.filters",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .recoverVideoShadowsHighlights(shadowBoost, highlightRecovery):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.recoverVideoShadowsHighlights(
                videoFile,
                shadowBoost: shadowBoost,
                highlightRecovery: highlightRecovery,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Recovered shadows & highlights for \(videoFile.filename) (\(res.detailLabel))."),
                actionLabel: String(localized: "Video Shadows & Highlights"),
                systemImage: "sun.and.horizon.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .dehazeVideo(strength):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.dehazeVideo(
                videoFile,
                strength: strength,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Dehazed & enhanced clarity for \(videoFile.filename) (\(res.detailLabel))."),
                actionLabel: String(localized: "Video Dehaze"),
                systemImage: "sun.haze.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .cropVideoMargins(topPercent, bottomPercent, leftPercent, rightPercent):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.cropVideoMargins(
                videoFile,
                topPercent: topPercent,
                bottomPercent: bottomPercent,
                leftPercent: leftPercent,
                rightPercent: rightPercent,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Cropped margins on \(videoFile.filename) (\(res.detailLabel))."),
                actionLabel: String(localized: "Crop Video Margins"),
                systemImage: "crop",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .applyAudioModulation(effect, rateHz, depth):
            let mediaFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.applyAudioModulation(
                mediaFile,
                effect: effect,
                rateHz: rateHz,
                depth: depth,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Applied audio modulation to \(mediaFile.filename) (\(res.detailLabel))."),
                actionLabel: String(localized: "Audio Modulation"),
                systemImage: "waveform.path",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .repairAudioDCOffsetAndClicks(sensitivity):
            let mediaFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.repairAudioDCOffsetAndClicks(
                mediaFile,
                sensitivity: sensitivity,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Repaired DC offset & clicks in \(mediaFile.filename) (\(res.detailLabel))."),
                actionLabel: String(localized: "Audio De-Click & DC Repair"),
                systemImage: "waveform.badge.minus",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .enhanceAudioSubBass(boostDB, cutoffHz):
            let mediaFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.enhanceAudioSubBass(
                mediaFile,
                boostDB: boostDB,
                cutoffHz: cutoffHz,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Enhanced sub-bass on \(mediaFile.filename) (\(res.detailLabel))."),
                actionLabel: String(localized: "Sub-Bass Enhancer"),
                systemImage: "speaker.wave.3.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .analyzeAudioDynamicRangeQC:
            let mediaFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.analyzeAudioDynamicRangeQC(
                mediaFile,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Measured DR\(res.drScore) (Crest Factor \(String(format: "%.1f dB", res.crestFactorDB))) for \(mediaFile.filename)."),
                actionLabel: String(localized: "Audio Dynamic Range QC"),
                systemImage: "chart.bar.xaxis",
                textOutput: res.reportText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .correctPhotoLensAberration(chromaticShiftPx, vignetteCorrection):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioImageIOAppleEngines.correctPhotoLensAberration(
                targetFiles,
                chromaticShiftPx: chromaticShiftPx,
                vignetteCorrection: vignetteCorrection,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Corrected chromatic aberration & lens vignette for \(saved.count) photo(s) on Metal GPU."),
                actionLabel: String(localized: "Lens Aberration Fix"),
                systemImage: "camera.aperture",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .sharpenPhotoClarity(amount, radius):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioImageIOAppleEngines.sharpenPhotoClarity(
                targetFiles,
                amount: amount,
                radius: radius,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Sharpened luminance detail & clarity for \(saved.count) photo(s) on Metal GPU."),
                actionLabel: String(localized: "Luminance Sharpen & Clarity"),
                systemImage: "wand.and.stars",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .applyPhotoSplitToning(highlightHex, shadowHex, balance):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioImageIOAppleEngines.applyPhotoSplitToning(
                targetFiles,
                highlightHex: highlightHex,
                shadowHex: shadowHex,
                balance: balance,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Applied dual-color split toning (\(highlightHex) / \(shadowHex)) to \(saved.count) photo(s) on Metal GPU."),
                actionLabel: String(localized: "Split Toning"),
                systemImage: "paintpalette.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .analyzePhotoSharpnessAndGamutQC:
            let imageFile = files.first(where: { isImageFile($0) }) ?? files[0]
            let res = try await StudioImageIOAppleEngines.analyzePhotoSharpnessAndGamutQC(
                imageFile,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Scored focus sharpness \(String(format: "%.1f/100", res.sharpnessScore)) (wide-gamut \(String(format: "%.1f%%", res.wideGamutPercent))) for \(imageFile.filename)."),
                actionLabel: String(localized: "Sharpness & Gamut QC"),
                systemImage: "viewfinder",
                textOutput: res.reportText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .convertVideoLogToRec709(profile, exposureEV, saturation):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.convertVideoLogToRec709(
                videoFile,
                profile: profile,
                exposureEV: exposureEV,
                saturation: saturation,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Converted \(videoFile.filename) using \(res.detailLabel)."),
                actionLabel: String(localized: "Log to Rec.709"),
                systemImage: "camera.filters",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .applyVideoHalationGlow(style, intensity):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.applyVideoHalationGlow(
                videoFile,
                style: style,
                intensity: intensity,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Applied \(res.detailLabel) to \(videoFile.filename)."),
                actionLabel: String(localized: "Halation Glow"),
                systemImage: "sun.max.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .normalizeVideoFrameRate(targetFPS):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.normalizeVideoFrameRate(
                videoFile,
                targetFPS: targetFPS,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Normalized \(videoFile.filename) to \(res.detailLabel)."),
                actionLabel: String(localized: "CFR Frame Rate"),
                systemImage: "timelapse",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .analyzeVideoMotionAndExposureQC:
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.analyzeVideoMotionAndExposureQC(
                videoFile,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Analyzed motion (\(String(format: "%.1f px", res.avgMotionPx))) & exposure flicker (\(String(format: "%.2f%%", res.flickerIndex))) for \(videoFile.filename)."),
                actionLabel: String(localized: "Motion & Exposure QC"),
                systemImage: "gyroscope",
                textOutput: res.reportText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .applyAudioTransientShaper(attack, sustain):
            let audioFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.applyAudioTransientShaper(
                audioFile,
                attack: attack,
                sustain: sustain,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Processed \(audioFile.filename) with \(res.detailLabel)."),
                actionLabel: String(localized: "Transient Shaper"),
                systemImage: "waveform.path.ecg",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .applyAudioTapeSaturation(style, drive, mix):
            let audioFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.applyAudioTapeSaturation(
                audioFile,
                style: style,
                drive: drive,
                mix: mix,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Processed \(audioFile.filename) with \(res.detailLabel)."),
                actionLabel: String(localized: "Tape Saturation"),
                systemImage: "recordingtape",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .applyAudioShapedFade(fadeInSeconds, fadeOutSeconds, curve):
            let audioFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.applyAudioShapedFade(
                audioFile,
                fadeInSeconds: fadeInSeconds,
                fadeOutSeconds: fadeOutSeconds,
                curve: curve,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Processed \(audioFile.filename) with \(res.detailLabel)."),
                actionLabel: String(localized: "Shaped Fade"),
                systemImage: "waveform.badge.plus",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .analyzeAudioSpeechClarityQC:
            let audioFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.analyzeAudioSpeechClarityQC(
                audioFile,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Scored speech clarity \(res.clarityScore)/100 (SNR \(String(format: "%.1f dB", res.snrDB))) for \(audioFile.filename)."),
                actionLabel: String(localized: "Speech Clarity QC"),
                systemImage: "waveform.badge.mic",
                textOutput: res.reportText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .applyPhotoOrtonGlow(radius, strength):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? [files[0]] : imageFiles
            let saved = try await StudioImageIOAppleEngines.applyPhotoOrtonGlow(
                targetFiles,
                radius: radius,
                strength: strength,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Applied dreamy Orton highlight glow to \(saved.count) photo(s) on Metal GPU."),
                actionLabel: String(localized: "Orton Glow"),
                systemImage: "sparkles",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .correctPhotoPerspective(verticalTilt, horizontalTilt):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? [files[0]] : imageFiles
            let saved = try await StudioImageIOAppleEngines.correctPhotoPerspective(
                targetFiles,
                verticalTilt: verticalTilt,
                horizontalTilt: horizontalTilt,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Corrected architectural perspective keystone on \(saved.count) photo(s) on Metal GPU."),
                actionLabel: String(localized: "Perspective Correction"),
                systemImage: "perspective",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .applyPhotoChannelMixer(preset):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? [files[0]] : imageFiles
            let saved = try await StudioImageIOAppleEngines.applyPhotoChannelMixer(
                targetFiles,
                preset: preset,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Applied RGB channel mixer (\(preset)) to \(saved.count) photo(s) on Metal GPU."),
                actionLabel: String(localized: "Channel Mixer"),
                systemImage: "slider.horizontal.3",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .analyzePhotoNoiseAndExposureQC:
            let imageFile = files.first(where: { isImageFile($0) }) ?? files[0]
            let res = try await StudioImageIOAppleEngines.analyzePhotoNoiseAndExposureQC(
                imageFile,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Measured sensor noise σ=\(String(format: "%.2f", res.noiseSigma)) & exposure \(String(format: "%+.2f EV", res.exposureEVOffset)) for \(imageFile.filename)."),
                actionLabel: String(localized: "Noise & Exposure QC"),
                systemImage: "chart.bar.xaxis",
                textOutput: res.reportText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .applyVideoSplitToning(highlightHex, shadowHex, balance):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.applyVideoSplitToning(
                videoFile,
                highlightHex: highlightHex,
                shadowHex: shadowHex,
                balance: balance,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Applied \(res.detailLabel) to \(videoFile.filename)."),
                actionLabel: String(localized: "Video Split Toning"),
                systemImage: "paintpalette.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .sharpenVideoClarity(amount, radius):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.sharpenVideoClarity(
                videoFile,
                amount: amount,
                radius: radius,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Applied \(res.detailLabel) to \(videoFile.filename)."),
                actionLabel: String(localized: "Video Clarity"),
                systemImage: "wand.and.stars",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .applyVideoTiltShift(focusY, bandHeight, blurRadius):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.applyVideoTiltShift(
                videoFile,
                focusY: focusY,
                bandHeight: bandHeight,
                blurRadius: blurRadius,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Applied \(res.detailLabel) to \(videoFile.filename)."),
                actionLabel: String(localized: "Video Tilt-Shift"),
                systemImage: "camera.aperture",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .analyzeVideoColorHistogramQC:
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.analyzeVideoColorHistogramQC(
                videoFile,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Analyzed Rec.709 legal-range color (\(String(format: "%.1f%%", res.legalRangePercent))) for \(videoFile.filename)."),
                actionLabel: String(localized: "Video Color QC"),
                systemImage: "chart.bar.xaxis",
                textOutput: res.reportText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .applyAudioHarmonicExciter(drive, cutoffHz, mix):
            let audioFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.applyAudioHarmonicExciter(
                audioFile,
                drive: drive,
                cutoffHz: cutoffHz,
                mix: mix,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Processed \(audioFile.filename) with \(res.detailLabel)."),
                actionLabel: String(localized: "Harmonic Exciter"),
                systemImage: "sparkles",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .applyAudioBitcrusher(bitDepth, downsampleFactor, mix):
            let audioFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.applyAudioBitcrusher(
                audioFile,
                bitDepth: bitDepth,
                downsampleFactor: downsampleFactor,
                mix: mix,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Processed \(audioFile.filename) with \(res.detailLabel)."),
                actionLabel: String(localized: "Audio Bitcrusher"),
                systemImage: "waveform.path",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .applyAudioResonantFilter(mode, cutoffHz, resonanceQ):
            let audioFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.applyAudioResonantFilter(
                audioFile,
                mode: mode,
                cutoffHz: cutoffHz,
                resonanceQ: resonanceQ,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Processed \(audioFile.filename) with \(res.detailLabel)."),
                actionLabel: String(localized: "Resonant Filter"),
                systemImage: "slider.vertical.3",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .analyzeAudioSpectralBalanceQC:
            let audioFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.analyzeAudioSpectralBalanceQC(
                audioFile,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Measured spectral centroid \(String(format: "%.0f Hz", res.spectralCentroidHz)) & 85% rolloff \(String(format: "%.0f Hz", res.rolloff85Hz)) for \(audioFile.filename)."),
                actionLabel: String(localized: "Spectral Balance QC"),
                systemImage: "waveform.path.ecg",
                textOutput: res.reportText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .applyPhotoFilmHalation(style, intensity):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? [files[0]] : imageFiles
            let saved = try await StudioImageIOAppleEngines.applyPhotoFilmHalation(
                targetFiles,
                style: style,
                intensity: intensity,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Applied 35mm film halation (\(style)) to \(saved.count) photo(s) on Metal GPU."),
                actionLabel: String(localized: "Film Halation"),
                systemImage: "sun.max.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .applyPhotoToneCurve(preset, contrast):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? [files[0]] : imageFiles
            let saved = try await StudioImageIOAppleEngines.applyPhotoToneCurve(
                targetFiles,
                preset: preset,
                contrast: contrast,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Applied \(preset) filmic tone curve to \(saved.count) photo(s) on Metal GPU."),
                actionLabel: String(localized: "Tone Curve"),
                systemImage: "chart.xyaxis.line",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .applyPhotoFilmGrainAndVignette(style, intensity):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? [files[0]] : imageFiles
            let saved = try await StudioImageIOAppleEngines.applyPhotoFilmGrainAndVignette(
                targetFiles,
                style: style,
                intensity: intensity,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Applied \(style) film grain & vignette to \(saved.count) photo(s) on Metal GPU."),
                actionLabel: String(localized: "Film Grain & Vignette"),
                systemImage: "camera.filters",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .analyzePhotoCompositionQC:
            let imageFile = files.first(where: { isImageFile($0) }) ?? files[0]
            let res = try await StudioImageIOAppleEngines.analyzePhotoCompositionQC(
                imageFile,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Scored composition \(res.compositionScore)/100 (horizon \(String(format: "%+.2f°", res.horizonAngleDegrees))) for \(imageFile.filename)."),
                actionLabel: String(localized: "Composition QC"),
                systemImage: "viewfinder",
                textOutput: res.reportText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .applyVideoChromaticAberration(shiftPx, radialFalloff):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.applyVideoChromaticAberration(
                videoFile,
                shiftPx: shiftPx,
                radialFalloff: radialFalloff,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Applied \(res.detailLabel) to \(videoFile.filename)."),
                actionLabel: String(localized: "Video Chromatic Aberration"),
                systemImage: "camera.aperture",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .applyVideoToneCurve(preset, strength):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.applyVideoToneCurve(
                videoFile,
                preset: preset,
                strength: strength,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Graded \(videoFile.filename) with \(res.detailLabel)."),
                actionLabel: String(localized: "Video Tone Curve"),
                systemImage: "chart.xyaxis.line",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .applyVideoSelectiveColorPop(targetHueDegrees, toleranceDegrees):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.applyVideoSelectiveColorPop(
                videoFile,
                targetHueDegrees: targetHueDegrees,
                toleranceDegrees: toleranceDegrees,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Applied \(res.detailLabel) to \(videoFile.filename)."),
                actionLabel: String(localized: "Video Selective Color Pop"),
                systemImage: "eyedropper.halffull",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .analyzeVideoExposureQC:
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.analyzeVideoExposureAndFrameRateQC(
                videoFile,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Audited exposure (mean luma \(String(format: "%.1f", res.meanLuminance))/255, \(res.frameDropCount) timing gap(s)) for \(videoFile.filename)."),
                actionLabel: String(localized: "Video Exposure & Cadence QC"),
                systemImage: "sun.max.trianglebadge.exclamationmark",
                textOutput: res.reportText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .applyAudioMultiBandCompressor(preset, strength):
            let audioFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.applyAudioMultiBandCompressor(
                audioFile,
                preset: preset,
                strength: strength,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Processed \(audioFile.filename) with \(res.detailLabel)."),
                actionLabel: String(localized: "Multiband Compressor"),
                systemImage: "slider.vertical.3",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .applyAudioMonoBassAnchor(cutoffHz, sideGain):
            let audioFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.applyAudioMonoBassAnchor(
                audioFile,
                cutoffHz: cutoffHz,
                sideGain: sideGain,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Anchored sub-bass on \(audioFile.filename) with \(res.detailLabel)."),
                actionLabel: String(localized: "Mono-Bass Anchor"),
                systemImage: "speaker.wave.2.circle",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .applyAudioRingModulator(carrierHz, wetDryMix):
            let audioFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.applyAudioRingModulator(
                audioFile,
                carrierHz: carrierHz,
                wetDryMix: wetDryMix,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Applied \(res.detailLabel) to \(audioFile.filename)."),
                actionLabel: String(localized: "Ring Modulator"),
                systemImage: "waveform.path.ecg",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .analyzeAudioClippingQC:
            let audioFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.analyzeAudioClippingAndSilenceQC(
                audioFile,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Scanned \(audioFile.filename): \(res.clippedSampleCount) clipped sample(s), \(String(format: "%.1f%%", res.silencePercent)) silence."),
                actionLabel: String(localized: "Audio Clipping & Silence QC"),
                systemImage: "waveform.badge.exclamationmark",
                textOutput: res.reportText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .applyPhotoCrossProcess(style, intensity):
            let imgFiles = files.filter { isImageFile($0) }
            let targets = imgFiles.isEmpty ? files : imgFiles
            let saved = try await StudioImageIOAppleEngines.applyPhotoCrossProcess(
                targets,
                style: style,
                intensity: intensity,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Applied \(style) cross-process grading to \(saved.count) photo(s)."),
                actionLabel: String(localized: "Cross-Process Emulsion"),
                systemImage: "camera.filters",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .applyPhotoChromaticAberration(shiftPx, intensity):
            let imgFiles = files.filter { isImageFile($0) }
            let targets = imgFiles.isEmpty ? files : imgFiles
            let saved = try await StudioImageIOAppleEngines.applyPhotoChromaticAberration(
                targets,
                shiftPx: shiftPx,
                intensity: intensity,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Applied ±\(Int(shiftPx.rounded()))px RGB chromatic aberration to \(saved.count) photo(s)."),
                actionLabel: String(localized: "Photo Chromatic Aberration"),
                systemImage: "camera.aperture",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .applyPhotoRadialDodgeBurn(centerEV, edgeEV, radius):
            let imgFiles = files.filter { isImageFile($0) }
            let targets = imgFiles.isEmpty ? files : imgFiles
            let saved = try await StudioImageIOAppleEngines.applyPhotoRadialDodgeBurn(
                targets,
                centerEV: centerEV,
                edgeEV: edgeEV,
                radius: radius,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Applied radial dodge & burn lighting to \(saved.count) photo(s)."),
                actionLabel: String(localized: "Radial Dodge & Burn"),
                systemImage: "light.max",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .analyzePhotoColorHarmonyQC:
            let imageFile = files.first(where: { isImageFile($0) }) ?? files[0]
            let res = try await StudioImageIOAppleEngines.analyzePhotoColorHarmonyQC(
                imageFile,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Detected \(res.harmonyScheme) color harmony (\(String(format: "%.0f%%", res.warmPercent)) warm) for \(imageFile.filename)."),
                actionLabel: String(localized: "Color Harmony QC"),
                systemImage: "paintpalette",
                textOutput: res.reportText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .applyVideoAnamorphicFlare(intensity, tintHex):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.applyVideoAnamorphicFlare(
                    videoFile,
                    intensity: intensity,
                    tintHex: tintHex,
                    onSubProgress: { sub in
                        onSubProgress?((Double(index) + sub) / Double(max(1, targetFiles.count)))
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Rendered anamorphic lens flare on \(saved.count) videos on Metal GPU.")
                    : String(localized: "Rendered \(lastDetail) on \(targetFiles[0].filename)."),
                actionLabel: String(localized: "Video Anamorphic Flare"),
                systemImage: "sparkle",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .applyVideoThermalFalseColor(mode, intensity):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.applyVideoThermalFalseColor(
                    videoFile,
                    mode: mode,
                    intensity: intensity,
                    onSubProgress: { sub in
                        onSubProgress?((Double(index) + sub) / Double(max(1, targetFiles.count)))
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Rendered false-color / thermal map on \(saved.count) videos on Metal GPU.")
                    : String(localized: "Rendered \(lastDetail) on \(targetFiles[0].filename)."),
                actionLabel: String(localized: "False-Color & Thermal"),
                systemImage: "thermometer.sun.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .applyVideoGlitchScanlines(style, intensity):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.applyVideoGlitchScanlines(
                    videoFile,
                    style: style,
                    intensity: intensity,
                    onSubProgress: { sub in
                        onSubProgress?((Double(index) + sub) / Double(max(1, targetFiles.count)))
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Applied retro CRT scanlines & bloom to \(saved.count) videos on Metal GPU.")
                    : String(localized: "Applied \(lastDetail) to \(targetFiles[0].filename)."),
                actionLabel: String(localized: "CRT Scanlines"),
                systemImage: "tv",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .analyzeVideoSharpnessAndNoiseQC:
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.analyzeVideoSharpnessAndNoiseQC(
                videoFile,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Audited sharpness (\(String(format: "%.1f", res.avgSharpness))) & sensor noise σ (\(String(format: "%.2f", res.avgNoiseSigma))) for \(videoFile.filename)."),
                actionLabel: String(localized: "Video Sharpness & Noise QC"),
                systemImage: "scope",
                textOutput: res.reportText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .applyAudioAutoWahFilter(sensitivity, resonanceQ):
            let audioFiles = preferredAudioOrVideoFiles(files)
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, audioFile) in audioFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.applyAudioAutoWahFilter(
                    audioFile,
                    sensitivity: sensitivity,
                    resonanceQ: resonanceQ,
                    onSubProgress: { sub in
                        onSubProgress?((Double(index) + sub) / Double(max(1, audioFiles.count)))
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            return StudioExecutionResult(
                summary: audioFiles.count > 1
                    ? String(localized: "Applied envelope auto-wah filter to \(saved.count) audio files.")
                    : String(localized: "Applied \(lastDetail) to \(audioFiles[0].filename)."),
                actionLabel: String(localized: "Auto-Wah Filter"),
                systemImage: "waveform.path",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .applyAudioStereoHaasWidener(delayMs, mix):
            let audioFiles = preferredAudioOrVideoFiles(files)
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, audioFile) in audioFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.applyAudioStereoHaasWidener(
                    audioFile,
                    delayMs: delayMs,
                    mix: mix,
                    onSubProgress: { sub in
                        onSubProgress?((Double(index) + sub) / Double(max(1, audioFiles.count)))
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            return StudioExecutionResult(
                summary: audioFiles.count > 1
                    ? String(localized: "Applied Haas psychoacoustic stereo widening to \(saved.count) audio files.")
                    : String(localized: "Applied \(lastDetail) to \(audioFiles[0].filename)."),
                actionLabel: String(localized: "Haas Stereo Widener"),
                systemImage: "hifispeaker.2.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .applyAudioSubHarmonicSynth(subMix, cutoffHz):
            let audioFiles = preferredAudioOrVideoFiles(files)
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, audioFile) in audioFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.applyAudioSubHarmonicSynth(
                    audioFile,
                    subMix: subMix,
                    cutoffHz: cutoffHz,
                    onSubProgress: { sub in
                        onSubProgress?((Double(index) + sub) / Double(max(1, audioFiles.count)))
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            return StudioExecutionResult(
                summary: audioFiles.count > 1
                    ? String(localized: "Synthesized octave-down sub-harmonic bass on \(saved.count) audio files.")
                    : String(localized: "Applied \(lastDetail) to \(audioFiles[0].filename)."),
                actionLabel: String(localized: "Sub-Harmonic Bass Synth"),
                systemImage: "speaker.wave.3.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .analyzeAudioStereoFieldQC:
            let audioFile = preferredAudioOrVideoFiles(files).first ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.analyzeAudioStereoFieldQC(
                audioFile,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Analyzed stereo field (phase \(String(format: "%+.2f", res.phaseCorrelation)), width \(String(format: "%.0f%%", res.stereoWidthPercent))) for \(audioFile.filename)."),
                actionLabel: String(localized: "Stereo Goniometer QC"),
                systemImage: "circle.circle",
                textOutput: res.reportText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .applyPhotoAnamorphicFlare(intensity, tintHex):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? [files[0]] : imageFiles
            var saved: [StudioOutputFile] = []
            for (index, imageFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let out = try await StudioImageIOAppleEngines.applyPhotoAnamorphicFlare(
                    imageFile,
                    intensity: intensity,
                    tintHex: tintHex,
                    onSubProgress: { sub in
                        onSubProgress?((Double(index) + sub) / Double(max(1, targetFiles.count)))
                    }
                )
                saved.append(out)
            }
            return StudioExecutionResult(
                summary: String(localized: "Rendered horizontal anamorphic lens flare on \(saved.count) photo(s)."),
                actionLabel: String(localized: "Photo Anamorphic Flare"),
                systemImage: "sparkle",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .applyPhotoInfraredFalseColor(style, intensity):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? [files[0]] : imageFiles
            var saved: [StudioOutputFile] = []
            for (index, imageFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let out = try await StudioImageIOAppleEngines.applyPhotoInfraredFalseColor(
                    imageFile,
                    style: style,
                    intensity: intensity,
                    onSubProgress: { sub in
                        onSubProgress?((Double(index) + sub) / Double(max(1, targetFiles.count)))
                    }
                )
                saved.append(out)
            }
            return StudioExecutionResult(
                summary: String(localized: "Developed infrared false-color emulsion (\(style)) on \(saved.count) photo(s)."),
                actionLabel: String(localized: "Infrared Aerochrome"),
                systemImage: "camera.filters",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .applyPhotoSoftFocusDiffusion(strength, warmth):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? [files[0]] : imageFiles
            var saved: [StudioOutputFile] = []
            for (index, imageFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let out = try await StudioImageIOAppleEngines.applyPhotoSoftFocusDiffusion(
                    imageFile,
                    strength: strength,
                    warmth: warmth,
                    onSubProgress: { sub in
                        onSubProgress?((Double(index) + sub) / Double(max(1, targetFiles.count)))
                    }
                )
                saved.append(out)
            }
            return StudioExecutionResult(
                summary: String(localized: "Applied Black Pro-Mist highlight diffusion to \(saved.count) photo(s)."),
                actionLabel: String(localized: "Black Pro-Mist Diffusion"),
                systemImage: "sun.haze.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .analyzePhotoDynamicRangeQC:
            let imageFile = files.first(where: { isImageFile($0) }) ?? files[0]
            let res = try await StudioImageIOAppleEngines.analyzePhotoDynamicRangeQC(
                imageFile,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Measured \(String(format: "%.1f EV", res.effectiveEVStops)) dynamic range & \(String(format: "%.2f", res.tonalEntropyBits)) bits tonal entropy for \(imageFile.filename)."),
                actionLabel: String(localized: "Dynamic Range QC"),
                systemImage: "chart.bar.xaxis",
                textOutput: res.reportText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .applyVideoCrossProcess(style, intensity):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.applyVideoCrossProcess(
                    videoFile,
                    style: style,
                    intensity: intensity,
                    onSubProgress: { sub in
                        onSubProgress?((Double(index) + sub) / Double(max(1, targetFiles.count)))
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Applied darkroom cross-process film grade to \(saved.count) videos (\(lastDetail)).")
                    : String(localized: "Applied \(lastDetail) to \(targetFiles[0].filename)."),
                actionLabel: String(localized: "Video Cross-Process"),
                systemImage: "camera.filters",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .applyVideoDiffusionGlow(strength, warmth):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.applyVideoDiffusionGlow(
                    videoFile,
                    strength: strength,
                    warmth: warmth,
                    onSubProgress: { sub in
                        onSubProgress?((Double(index) + sub) / Double(max(1, targetFiles.count)))
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Applied Black Pro-Mist highlight diffusion to \(saved.count) videos (\(lastDetail)).")
                    : String(localized: "Applied \(lastDetail) to \(targetFiles[0].filename)."),
                actionLabel: String(localized: "Video Pro-Mist Diffusion"),
                systemImage: "sun.haze.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .applyVideoRadialDodgeBurn(centerEV, edgeEV, radius):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.applyVideoRadialDodgeBurn(
                    videoFile,
                    centerEV: centerEV,
                    edgeEV: edgeEV,
                    radius: radius,
                    onSubProgress: { sub in
                        onSubProgress?((Double(index) + sub) / Double(max(1, targetFiles.count)))
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Applied radial dodge & burn spotlight lighting to \(saved.count) videos (\(lastDetail)).")
                    : String(localized: "Applied \(lastDetail) to \(targetFiles[0].filename)."),
                actionLabel: String(localized: "Video Radial Dodge & Burn"),
                systemImage: "light.max",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .analyzeVideoTemporalFlickerQC:
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let res = try await StudioVideoToolboxAppleEngines.analyzeVideoTemporalFlickerQC(
                videoFile,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: res.wcagPass
                    ? String(localized: "Flicker QC PASS: peak \(String(format: "%.1f", res.flashEventsPerSec)) flashes/sec (max ΔLuma \(String(format: "%.1f%%", res.peakLumaDelta * 100))) for \(videoFile.filename).")
                    : String(localized: "Flicker QC WARNING: peak \(String(format: "%.1f", res.flashEventsPerSec)) flashes/sec exceeds WCAG 2.3.1 (3.0 Hz) for \(videoFile.filename)."),
                actionLabel: String(localized: "Video Flicker QC"),
                systemImage: "bolt.badge.checkmark.fill",
                textOutput: res.reportText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .applyAudioPhaserEffect(rateHz, depth, feedback):
            let audioFiles = preferredAudioOrVideoFiles(files)
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, audioFile) in audioFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.applyAudioPhaserEffect(
                    audioFile,
                    rateHz: rateHz,
                    depth: depth,
                    feedback: feedback,
                    onSubProgress: { sub in
                        onSubProgress?((Double(index) + sub) / Double(max(1, audioFiles.count)))
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            return StudioExecutionResult(
                summary: audioFiles.count > 1
                    ? String(localized: "Applied 4-stage stereo phaser to \(saved.count) audio files (\(lastDetail)).")
                    : String(localized: "Applied \(lastDetail) to \(audioFiles[0].filename)."),
                actionLabel: String(localized: "Stereo Phaser"),
                systemImage: "waveform.path",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .applyAudioMidSideEQ(lowCutSideHz, midGainDB, sideGainDB, highShelfSideDB):
            let audioFiles = preferredAudioOrVideoFiles(files)
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, audioFile) in audioFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.applyAudioMidSideEQ(
                    audioFile,
                    lowCutSideHz: lowCutSideHz,
                    midGainDB: midGainDB,
                    sideGainDB: sideGainDB,
                    highShelfSideDB: highShelfSideDB,
                    onSubProgress: { sub in
                        onSubProgress?((Double(index) + sub) / Double(max(1, audioFiles.count)))
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            return StudioExecutionResult(
                summary: audioFiles.count > 1
                    ? String(localized: "Mastered Mid/Side matrix EQ on \(saved.count) audio files (\(lastDetail)).")
                    : String(localized: "Applied \(lastDetail) to \(audioFiles[0].filename)."),
                actionLabel: String(localized: "Mid/Side Mastering EQ"),
                systemImage: "slider.vertical.3",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .applyAudioSoftClipper(driveDB, ceilingDB):
            let audioFiles = preferredAudioOrVideoFiles(files)
            var saved: [StudioOutputFile] = []
            var lastDetail = ""
            for (index, audioFile) in audioFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioVideoToolboxAppleEngines.applyAudioSoftClipper(
                    audioFile,
                    driveDB: driveDB,
                    ceilingDB: ceilingDB,
                    onSubProgress: { sub in
                        onSubProgress?((Double(index) + sub) / Double(max(1, audioFiles.count)))
                    }
                )
                saved.append(res.output)
                lastDetail = res.detailLabel
            }
            return StudioExecutionResult(
                summary: audioFiles.count > 1
                    ? String(localized: "Applied analog mastering soft clipper to \(saved.count) audio files (\(lastDetail)).")
                    : String(localized: "Applied \(lastDetail) to \(audioFiles[0].filename)."),
                actionLabel: String(localized: "Soft Clipper Maximizer"),
                systemImage: "waveform.badge.plus",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .analyzeAudioPitchAndTuningQC:
            let audioFile = preferredAudioOrVideoFiles(files)[0]
            let res = try await StudioVideoToolboxAppleEngines.analyzeAudioPitchAndTuningQC(
                audioFile,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Tracked median pitch \(String(format: "%.1f Hz", res.medianHz)) (\(res.nearestNote), \(String(format: "%+.1f", res.tuningOffsetCents)) cents) for \(audioFile.filename)."),
                actionLabel: String(localized: "Pitch & Tuning QC"),
                systemImage: "tuningfork",
                textOutput: res.reportText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .applyPhotoBleachBypass(intensity, contrast):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? [files[0]] : imageFiles
            var saved: [StudioOutputFile] = []
            for (index, imageFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let out = try await StudioImageIOAppleEngines.applyPhotoBleachBypass(
                    imageFile,
                    intensity: intensity,
                    contrast: contrast,
                    onSubProgress: { sub in
                        onSubProgress?((Double(index) + sub) / Double(max(1, targetFiles.count)))
                    }
                )
                saved.append(out)
            }
            return StudioExecutionResult(
                summary: String(localized: "Applied darkroom silver-retention Bleach Bypass to \(saved.count) photo(s)."),
                actionLabel: String(localized: "Bleach Bypass"),
                systemImage: "film.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .applyPhotoSunburstFlare(intensity, angleDegrees):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? [files[0]] : imageFiles
            var saved: [StudioOutputFile] = []
            for (index, imageFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let out = try await StudioImageIOAppleEngines.applyPhotoSunburstFlare(
                    imageFile,
                    intensity: intensity,
                    angleDegrees: angleDegrees,
                    onSubProgress: { sub in
                        onSubProgress?((Double(index) + sub) / Double(max(1, targetFiles.count)))
                    }
                )
                saved.append(out)
            }
            return StudioExecutionResult(
                summary: String(localized: "Rendered golden-hour optical sunburst flare on \(saved.count) photo(s)."),
                actionLabel: String(localized: "Golden Sunburst Flare"),
                systemImage: "sun.max.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .applyPhotoGlitchScanlines(style, intensity):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? [files[0]] : imageFiles
            var saved: [StudioOutputFile] = []
            for (index, imageFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let out = try await StudioImageIOAppleEngines.applyPhotoGlitchScanlines(
                    imageFile,
                    style: style,
                    intensity: intensity,
                    onSubProgress: { sub in
                        onSubProgress?((Double(index) + sub) / Double(max(1, targetFiles.count)))
                    }
                )
                saved.append(out)
            }
            return StudioExecutionResult(
                summary: String(localized: "Applied \(style.uppercased()) scanlines & RGB glitch to \(saved.count) photo(s)."),
                actionLabel: String(localized: "CRT Scanlines & Glitch"),
                systemImage: "tv.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .analyzePhotoClippingAndColorCastQC:
            let imageFile = files.first(where: { isImageFile($0) }) ?? files[0]
            let res = try await StudioImageIOAppleEngines.analyzePhotoClippingAndColorCastQC(
                imageFile,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Audited RGB clipping (shadows \(String(format: "%.1f%%", res.shadowCrushPercent)), highlights \(String(format: "%.1f%%", res.highlightClipPercent))) & ~\(res.estimatedKelvin)K WB for \(imageFile.filename)."),
                actionLabel: String(localized: "Color Cast & Clipping QC"),
                systemImage: "scope",
                textOutput: res.reportText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .runCustomFFmpeg(request):
            let saved = try await StudioAdvancedEngines.runCustomFFmpegPipeline(files, request: request, onSubProgress: onSubProgress)
            let extLabel = request.outputExtension.uppercased()
            var specParts: [String] = [extLabel]
            if let vc = request.videoCodec, !vc.isEmpty {
                let shortVC = vc.replacingOccurrences(of: "_videotoolbox", with: "").uppercased()
                if let prof = request.videoProfile, !prof.isEmpty {
                    specParts.append("\(shortVC) \(prof.uppercased())")
                } else {
                    specParts.append(shortVC)
                }
            }
            if let vb = request.videoBitrateKbps { specParts.append("\(vb)k") }
            if let q = request.quality { specParts.append("Q\(q)") }
            if let fps = request.frameRate { specParts.append("\(String(format: "%.3g", fps))fps") }
            if let ac = request.audioCodec, !ac.isEmpty { specParts.append(ac.uppercased()) }
            if let ab = request.audioBitrateKbps { specParts.append("\(ab)k") }
            if let sr = request.sampleRateHz { specParts.append("\(sr / 1000)kHz") }
            if request.toneMapHDRToSDR { specParts.append("HDR→SDR") }
            if let subLang = request.subtitleLanguage, !subLang.isEmpty { specParts.append("+Sub(\(subLang))") }
            if let aDelay = request.audioDelaySeconds, abs(aDelay) >= 0.01 {
                specParts.append(String(format: "Audio %+.2fs", aDelay))
            }
            if request.attachCoverArt { specParts.append("Cover Art") }
            if request.stripMetadata { specParts.append("No Meta") }
            let specSummary = specParts.prefix(5).joined(separator: " · ")
            return StudioExecutionResult(
                summary: String(localized: "Converted \(saved.count) file(s) (\(specSummary))."),
                actionLabel: "FFmpeg · \(extLabel)",
                systemImage: "terminal.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )
        }
    }

    nonisolated static func isImageFile(_ file: IntentFile) -> Bool {
        if let url = file.fileURL {
            return ContentViewModelSupport.isImageInputURL(url)
        }
        if let type = file.type, type.conforms(to: .image) && !type.conforms(to: .gif) {
            return true
        }
        let ext = URL(filePath: file.filename).pathExtension.lowercased()
        return ["png", "jpg", "jpeg", "webp", "heic", "heif", "heics", "avif", "tiff", "tif", "bmp", "svg", "gif", "apng", "dng", "cr2", "cr3", "nef", "nrw", "arw", "srf", "sr2", "raf", "orf", "rw2", "pef", "srw"].contains(ext)
    }

    nonisolated static func isVideoFile(_ file: IntentFile) -> Bool {
        if let url = file.fileURL {
            return ContentViewModelSupport.isVideoInputURL(url)
        }
        if let type = file.type, type.conforms(to: .movie) || type.conforms(to: .video) || type.conforms(to: .audiovisualContent) {
            return true
        }
        let ext = URL(filePath: file.filename).pathExtension.lowercased()
        return ["mp4", "mov", "m4v", "mkv", "webm", "avi", "ts", "m2ts", "flv", "wmv", "mxf", "3gp", "mpg", "mpeg", "ogv"].contains(ext)
    }

    nonisolated static func isPureAudioURL(_ url: URL) -> Bool {
        ContentViewModelSupport.isAudioInputURL(url) && !ContentViewModelSupport.isVideoInputURL(url)
    }

    nonisolated static func isAudioFile(_ file: IntentFile) -> Bool {
        if let url = file.fileURL {
            return isPureAudioURL(url)
        }
        if isVideoFile(file) {
            return false
        }
        if let type = file.type, type.conforms(to: .audio) {
            return true
        }
        let ext = URL(filePath: file.filename).pathExtension.lowercased()
        return ["mp3", "m4a", "m4r", "wav", "flac", "aac", "ogg", "opus", "aiff", "aif", "caf", "ac3", "mid", "midi", "wma"].contains(ext)
    }

    /// Prefers pure audio files when present so chained pipelines (e.g. extract audio from video
    /// followed by loudness normalization or silence trimming) do not redundantly re-process
    /// the preserved original video track.
    private nonisolated static func preferredAudioOrVideoFiles(_ files: [IntentFile]) -> [IntentFile] {
        let pureAudio = files.filter { isAudioFile($0) }
        if !pureAudio.isEmpty { return pureAudio }
        let videoFiles = files.filter { isVideoFile($0) }
        if !videoFiles.isEmpty { return videoFiles }
        return files
    }

    nonisolated static func isPDFFile(_ file: IntentFile) -> Bool {
        if let url = file.fileURL, url.pathExtension.lowercased() == "pdf" {
            return true
        }
        if let type = file.type, type.conforms(to: .pdf) {
            return true
        }
        return URL(filePath: file.filename).pathExtension.lowercased() == "pdf"
    }

    private nonisolated static let supportedTextExtensions: Set<String> = [
        "txt", "md", "markdown", "srt", "vtt", "ass", "ssa", "json", "csv", "tsv", "xml", "log",
        "yaml", "yml", "html", "htm", "css", "js", "jsx", "ts", "tsx", "swift", "py", "sh", "sql", "ini", "toml",
        "go", "rs", "java", "kt", "c", "cpp", "h", "hpp", "cs", "rb", "gpx", "geojson", "kml", "lrc",
        "diff", "patch", "plist", "xcstrings", "mmd", "mermaid", "excalidraw",
        "docx", "xlsx", "pptx", "epub", "rtf", "sqlite", "sqlite3", "db",
        "cube", "ahap", "ics", "vcf", "tex", "bib", "opml", "har", "eml", "ipynb",
        "http", "rest", "proto", "graphql", "gql", "dxf", "gcode", "mtlx", "metal", "lottie",
        "pem", "cer", "crt", "der", "cho", "chordpro", "rss", "atom", "apkg", "pkpass"
    ]

    nonisolated static func isTextDocumentURL(_ url: URL) -> Bool {
        supportedTextExtensions.contains(url.pathExtension.lowercased())
    }

    nonisolated static func isTextDocumentFile(_ file: IntentFile) -> Bool {
        if let url = file.fileURL, isTextDocumentURL(url) {
            return true
        }
        if let type = file.type, type.conforms(to: .plainText) || type.conforms(to: .json) || type.conforms(to: .commaSeparatedText) {
            return true
        }
        let ext = URL(filePath: file.filename).pathExtension.lowercased()
        return supportedTextExtensions.contains(ext)
    }

    nonisolated static func isZIPURL(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "zip"
    }

    nonisolated static func isZIPFile(_ file: IntentFile) -> Bool {
        if let url = file.fileURL, isZIPURL(url) {
            return true
        }
        if let type = file.type, type.conforms(to: .zip) {
            return true
        }
        return URL(filePath: file.filename).pathExtension.lowercased() == "zip"
    }

    nonisolated static func donate<I: AppIntent>(_ intent: I) {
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

enum StudioNativeMediaOperations {
    nonisolated static func muteVideos(
        _ files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [StudioOutputFile] {
        let outputDir = URL.temporaryDirectory.appending(path: "StudioOutputs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true, attributes: nil)

        var outputs: [StudioOutputFile] = []
        for (index, file) in files.enumerated() {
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
            onSubProgress?(Double(index + 1) / Double(max(1, files.count)))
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
        to files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [StudioOutputFile] {
        let outputDir = URL.temporaryDirectory.appending(path: "StudioOutputs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true, attributes: nil)

        let ciContext = CIContext()
        var outputs: [StudioOutputFile] = []

        for (index, file) in files.enumerated() {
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
            onSubProgress?(Double(index + 1) / Double(max(1, files.count)))
        }

        if outputs.isEmpty { throw StudioNativeError.imageProcessingFailed }
        return outputs
    }

    nonisolated static func rotateOrFlipImages(
        _ files: [IntentFile],
        clockwiseDegrees: Int,
        flipHorizontal: Bool,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [StudioOutputFile] {
        let outputDir = URL.temporaryDirectory.appending(path: "StudioOutputs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true, attributes: nil)

        let ciContext = CIContext()
        var outputs: [StudioOutputFile] = []

        for (index, file) in files.enumerated() {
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
            onSubProgress?(Double(index + 1) / Double(max(1, files.count)))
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

