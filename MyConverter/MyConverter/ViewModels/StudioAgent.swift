import AppIntents
import Foundation
import UniformTypeIdentifiers
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Multi-Turn Conversational Memory

nonisolated struct StudioAgentTurnMemory: Sendable {
    let userPrompt: String
    let actionLabel: String
    let summary: String
    let outputFilenames: [String]
    let textSnippet: String?
}

// MARK: - Studio Agent Context (Shared Across Autonomous Tool Calls)

/// Thread-safe execution context shared by all `FoundationModels.Tool` invocations within
/// a single Studio request. Each tool operates on `currentFiles`, records its step result,
/// and automatically feeds newly produced files forward so Apple Intelligence can chain
/// arbitrary multi-step pipelines (2, 3, or more steps) — including combining native
/// media/PDF/Vision/Speech tools with on-device language reasoning (summarize, translate,
/// meeting notes, Q&A, captioning, and saving as Markdown/Text/ZIP).
actor StudioAgentContext {
    private(set) var currentFiles: [IntentFile]
    let originalPrompt: String
    private(set) var steps: [StudioExecutionResult] = []
    private(set) var stepTrace: [StudioLiveStep] = []
    private let startedAt = Date()
    private let onProgress: @Sendable (String) -> Void
    private let onStepCompleted: @Sendable (StudioLiveStep) -> Void

    init(
        initialFiles: [IntentFile],
        originalPrompt: String,
        onProgress: @escaping @Sendable (String) -> Void,
        onStepCompleted: @escaping @Sendable (StudioLiveStep) -> Void = { _ in }
    ) {
        self.currentFiles = initialFiles
        self.originalPrompt = originalPrompt
        self.onProgress = onProgress
        self.onStepCompleted = onStepCompleted
    }

    func executeAction(_ action: StudioResolvedAction) async throws -> String {
        try Task.checkCancellation()
        onProgress(action.progressLabel)
        let stepStart = Date()

        let result = try await StudioWorkspaceModel.execute(
            action: action,
            files: currentFiles,
            originalPrompt: originalPrompt
        )
        let elapsed = max(0.05, Date().timeIntervalSince(stepStart))
        let liveStep = StudioLiveStep(
            label: result.actionLabel,
            detail: result.summary,
            systemImage: result.systemImage,
            durationSeconds: elapsed,
            outputCount: result.outputFiles.count
        )
        steps.append(result)
        stepTrace.append(liveStep)
        onStepCompleted(liveStep)

        // Feed newly generated files forward so the next tool call in a multi-step
        // chain operates on the transformed outputs, while preserving complementary
        // media types (e.g., an attached audio track when only images were edited).
        if !result.outputFiles.isEmpty {
            let nextFiles = result.outputFiles.map { out in
                let ext = out.url.pathExtension
                let type = UTType(filenameExtension: ext) ?? .item
                return IntentFile(fileURL: out.url, filename: out.filename, type: type)
            }
            let producedHasImages = nextFiles.contains { StudioWorkspaceModel.isImageFile($0) }
            let producedHasVideos = nextFiles.contains { StudioWorkspaceModel.isVideoFile($0) }
            let producedHasAudio = nextFiles.contains { StudioWorkspaceModel.isAudioFile($0) }
            let producedHasPDFs = nextFiles.contains { StudioWorkspaceModel.isPDFFile($0) }
            let producedHasArchiveOrDoc = nextFiles.contains {
                let ext = URL(filePath: $0.filename).pathExtension.lowercased()
                return ["zip", "md", "txt"].contains(ext)
            }

            if producedHasArchiveOrDoc {
                // Keep generated archive/doc as primary output without discarding media if needed later
                currentFiles = nextFiles
            } else {
                let preservedComplementary = currentFiles.filter { existing in
                    if producedHasImages && StudioWorkspaceModel.isImageFile(existing) { return false }
                    if producedHasVideos && StudioWorkspaceModel.isVideoFile(existing) { return false }
                    if producedHasAudio && StudioWorkspaceModel.isAudioFile(existing) { return false }
                    if producedHasPDFs && StudioWorkspaceModel.isPDFFile(existing) { return false }
                    if producedHasPDFs && StudioWorkspaceModel.isImageFile(existing) { return false }
                    if producedHasVideos && StudioWorkspaceModel.isImageFile(existing) { return false }
                    if producedHasImages && StudioWorkspaceModel.isPDFFile(existing) { return false }
                    return true
                }
                currentFiles = nextFiles + preservedComplementary
            }
        }

        var report = "Completed \(result.actionLabel): \(result.summary)"
        if !result.outputFiles.isEmpty {
            let names = result.outputFiles.prefix(5).map(\.filename).joined(separator: ", ")
            report += " Produced \(result.outputFiles.count) file(s): \(names)."
        }
        if let text = result.textOutput, !text.isEmpty {
            // Give the on-device LLM enough extracted text to summarize, translate,
            // extract action items, or answer user questions accurately.
            let budget = 2_400
            let snippet = text.count > budget ? String(text.prefix(budget)) + "\n…[truncated]" : text
            report += "\nExtracted text:\n\(snippet)"
        }
        return report
    }

    func recordTextIntelligence(
        title: String,
        content: String,
        saveAsFile: Bool,
        fileExtension: String
    ) async throws -> String {
        try Task.checkCancellation()
        let stepStart = Date()
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = cleanTitle.isEmpty ? String(localized: "Apple Intelligence") : cleanTitle
        onProgress(String(localized: "Preparing \(label)…"))

        var savedFiles: [StudioOutputFile] = []
        if saveAsFile {
            let extLower = fileExtension.lowercased()
            if extLower == "pdf" {
                let saved = try StudioAdvancedEngines.createTextPDF(title: label, content: content)
                savedFiles = [saved]
            } else if extLower == "html" {
                let saved = try StudioAdvancedEngines.createStyledHTMLDocument(title: label, content: content)
                savedFiles = [saved]
            } else {
                let saved = try StudioAdvancedEngines.saveTextDocument(
                    title: label,
                    content: content,
                    fileExtension: fileExtension
                )
                savedFiles = [saved]
            }
        }

        let summaryText = saveAsFile
            ? String(localized: "Generated \(label) and saved as \(savedFiles.first?.filename ?? "note").")
            : String(localized: "Generated \(label) with Apple Intelligence.")

        let result = StudioExecutionResult(
            summary: summaryText,
            actionLabel: label,
            systemImage: "sparkles",
            textOutput: content,
            outputFiles: savedFiles,
            completedAt: .now,
            executedSteps: [label]
        )
        if let savedSub = savedFiles.first, ["srt", "vtt"].contains(fileExtension.lowercased()) {
            let type = UTType(filenameExtension: savedSub.url.pathExtension) ?? .plainText
            let subIntentFile = IntentFile(fileURL: savedSub.url, filename: savedSub.filename, type: type)
            let preserved = currentFiles.filter { !StudioWorkspaceModel.isTextDocumentFile($0) }
            currentFiles = [subIntentFile] + preserved
        }

        let elapsed = max(0.05, Date().timeIntervalSince(stepStart))
        let liveStep = StudioLiveStep(
            label: label,
            detail: summaryText,
            systemImage: "sparkles",
            durationSeconds: elapsed,
            outputCount: savedFiles.count
        )
        steps.append(result)
        stepTrace.append(liveStep)
        onStepCompleted(liveStep)
        return "Delivered text result '\(label)' (\(content.count) chars)\(saveAsFile ? " and saved file." : ".")"
    }

    func buildFinalResult(agentSummary: String?) -> StudioExecutionResult? {
        guard let lastStep = steps.last else { return nil }

        // If the final step was Apple Intelligence text delivery (e.g. summary/translation),
        // prefer its polished text over raw intermediate OCR/transcript text.
        let combinedText: String?
        if let lastText = lastStep.textOutput, !lastText.isEmpty, steps.count > 1, lastStep.systemImage == "sparkles" {
            combinedText = lastText
        } else {
            let allTextOutputs = steps.compactMap { step -> String? in
                guard let text = step.textOutput, !text.isEmpty else { return nil }
                return text
            }
            combinedText = allTextOutputs.isEmpty ? nil : allTextOutputs.joined(separator: "\n\n")
        }

        // Prefer the latest step that produced files (even if followed by an inspect or summary step).
        let finalFiles = steps.last(where: { !$0.outputFiles.isEmpty })?.outputFiles ?? []
        let stepNames = steps.map(\.actionLabel)

        let actionLabel: String
        if steps.count == 1 {
            actionLabel = lastStep.actionLabel
        } else if steps.count == 2 {
            actionLabel = "\(steps[0].actionLabel) → \(steps[1].actionLabel)"
        } else {
            actionLabel = String(localized: "\(steps.count)-Step Workflow")
        }

        let cleanAgentSummary = agentSummary?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedSummary: String
        if let cleanAgentSummary, !cleanAgentSummary.isEmpty, cleanAgentSummary.count <= 240 {
            resolvedSummary = cleanAgentSummary
        } else if steps.count > 1 {
            resolvedSummary = steps.map(\.summary).joined(separator: " ")
        } else {
            resolvedSummary = lastStep.summary
        }

        return StudioExecutionResult(
            summary: resolvedSummary,
            actionLabel: actionLabel,
            systemImage: steps.count > 1 ? "sparkles" : lastStep.systemImage,
            textOutput: combinedText,
            outputFiles: finalFiles,
            completedAt: .now,
            executedSteps: stepNames,
            stepTrace: stepTrace,
            totalDurationSeconds: max(0.05, Date().timeIntervalSince(startedAt))
        )
    }
}

// MARK: - Studio Autonomous Agent Runner (FoundationModels Tool-Calling)

enum StudioAgentRunner {
    /// Runs the on-device `FoundationModels` autonomous tool-calling agent.
    /// Returns `nil` only if Apple Intelligence is unavailable or the session fails
    /// without invoking any tool — allowing a minimal safety fallback on unsupported devices.
    nonisolated static func run(
        prompt: String,
        files: [IntentFile],
        hasVideos: Bool,
        hasImages: Bool,
        hasAudio: Bool,
        hasPDFs: Bool,
        hasTextDocuments: Bool = false,
        recentTurns: [StudioAgentTurnMemory] = [],
        onProgress: @escaping @Sendable (String) -> Void,
        onStepCompleted: @escaping @Sendable (StudioLiveStep) -> Void = { _ in }
    ) async throws -> StudioExecutionResult? {
        #if canImport(FoundationModels)
        guard case .available = SystemLanguageModel.default.availability else {
            return nil
        }

        let context = StudioAgentContext(
            initialFiles: files,
            originalPrompt: prompt,
            onProgress: onProgress,
            onStepCompleted: onStepCompleted
        )

        let tools = selectTools(
            context: context,
            fileCount: files.count,
            hasVideos: hasVideos,
            hasImages: hasImages,
            hasAudio: hasAudio,
            hasPDFs: hasPDFs,
            hasTextDocuments: hasTextDocuments
        )

        let fileSummary = files.prefix(6).map { file -> String in
            if let url = file.fileURL,
               let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
               size > 0 {
                let formatted = ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
                return "\(file.filename) (\(formatted))"
            }
            return file.filename
        }.joined(separator: ", ")
        let memoryBlock: String
        if recentTurns.isEmpty {
            memoryBlock = ""
        } else {
            let lines = recentTurns.suffix(2).map { turn -> String in
                var line = "- Previous request: \"\(turn.userPrompt)\" -> \(turn.actionLabel): \(turn.summary)"
                if !turn.outputFilenames.isEmpty {
                    line += " [files: \(turn.outputFilenames.prefix(3).joined(separator: ", "))]"
                }
                if let snippet = turn.textSnippet, !snippet.isEmpty {
                    line += "\n  Previous text snippet: \(snippet)"
                }
                return line
            }
            memoryBlock = "\nRecent workspace context:\n" + lines.joined(separator: "\n") + "\n"
        }

        let instructions = """
        You are the autonomous Apple Intelligence agent inside MyConverter Studio.
        Attached files (\(files.count)): \(fileSummary)
        Media flags: videos=\(hasVideos), images=\(hasImages), audio=\(hasAudio), pdfs=\(hasPDFs).\(memoryBlock)

        Rules:
        1. ALWAYS use the provided tools to fulfill the user's request — never pretend to process files without calling a tool.
        2. Freely chain multiple tools in order whenever a request needs more than one step (e.g., remove background -> black & white -> combine into PDF; or PDF to PNG -> bundle as ZIP; or extract PDF/OCR/speech text -> reason over it -> deliverTextResult).
        3. For language intelligence tasks on attached files (summarize, translate, meeting notes, action items, rewrite, captions, or Q&A): first extract the text with `processPDF(extractPDFText)` or `extractTextOrSpeech`, then write the polished result in the user's requested language via `deliverTextResult` (set `saveAsFile=true` if the user wants a file saved).
        4. For follow-up questions about previous text already shown in Recent workspace context, you may directly call `deliverTextResult`.
        5. After all tool calls complete, reply with one crisp sentence in the same language as the user's prompt.
        """

        let session = LanguageModelSession(
            tools: tools,
            instructions: instructions
        )

        do {
            let response = try await session.respond(
                to: prompt,
                options: GenerationOptions(samplingMode: .greedy)
            )
            try Task.checkCancellation()

            if let built = await context.buildFinalResult(agentSummary: response.content) {
                return built
            }

            // If the model answered directly in text without invoking a tool (e.g. a file-free
            // question, brainstorming, or follow-up Q&A on recent context), surface its answer cleanly.
            let directText = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
            if !directText.isEmpty && (files.isEmpty || !recentTurns.isEmpty) {
                return StudioExecutionResult(
                    summary: String(localized: "Answered with Apple Intelligence."),
                    actionLabel: String(localized: "Apple Intelligence"),
                    systemImage: "sparkles",
                    textOutput: directText,
                    outputFiles: [],
                    completedAt: .now,
                    executedSteps: [String(localized: "Apple Intelligence")]
                )
            }
            return nil
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if let partial = await context.buildFinalResult(agentSummary: nil) {
                return partial
            }
            // Context-window recovery: retry once with a compact memory-free session & minimal core tools
            let leanTools = selectTools(
                context: context,
                fileCount: files.count,
                hasVideos: hasVideos,
                hasImages: hasImages,
                hasAudio: hasAudio,
                hasPDFs: hasPDFs,
                hasTextDocuments: hasTextDocuments
            ).prefix(6).map { $0 }
            let compactInstructions = """
            You are the autonomous Apple Intelligence agent in MyConverter Studio.
            Attached files (\(files.count)): \(fileSummary)
            Call the appropriate tool(s) to fulfill the user's request, then reply with one brief sentence in the user's language.
            """
            let retrySession = LanguageModelSession(tools: leanTools, instructions: compactInstructions)
            if let retryResponse = try? await retrySession.respond(
                to: prompt,
                options: GenerationOptions(samplingMode: .greedy)
            ), let built = await context.buildFinalResult(agentSummary: retryResponse.content) {
                return built
            }
            return nil
        }
        #else
        return nil
        #endif
    }

    /// Prewarms the on-device `FoundationModels` session in the background so the first
    /// Studio prompt starts responding with minimal latency.
    nonisolated static func prewarmSession() {
        #if canImport(FoundationModels)
        guard case .available = SystemLanguageModel.default.availability else { return }
        Task.detached(priority: .utility) {
            let session = LanguageModelSession()
            session.prewarm()
        }
        #endif
    }

    #if canImport(FoundationModels)
    /// Dynamically scopes registered tools to the currently attached file types so the
    /// on-device model stays fast and well within its context window.
    private nonisolated static func selectTools(
        context: StudioAgentContext,
        fileCount: Int,
        hasVideos: Bool,
        hasImages: Bool,
        hasAudio: Bool,
        hasPDFs: Bool,
        hasTextDocuments: Bool
    ) -> [any Tool] {
        var tools: [any Tool] = []

        if hasImages {
            tools.append(StudioImageEditTool(context: context))
        }
        if hasImages || hasPDFs {
            tools.append(StudioImageComposeTool(context: context))
        }
        if hasVideos {
            tools.append(StudioVideoEditTool(context: context))
            tools.append(StudioVideoVisualTool(context: context))
        }
        if hasAudio || hasVideos {
            tools.append(StudioAudioEditTool(context: context))
        }
        if hasImages || hasVideos || hasAudio {
            tools.append(StudioSpeechAndOCRTool(context: context))
        }
        if hasPDFs {
            tools.append(StudioPDFDocumentTool(context: context))
        }
        if hasTextDocuments {
            tools.append(StudioTextFileReadTool(context: context))
        }
        if fileCount >= 1 {
            tools.append(StudioArchiveTool(context: context))
        }

        // Always available: AI text intelligence output (Markdown/TXT/PDF), voiceover TTS, data chart renderer,
        // poster card creator, QR generator, and (when files are attached) batch rename, inspection, and conversion.
        tools.append(StudioTextIntelligenceTool(context: context))
        tools.append(StudioVoiceoverTTSTool(context: context))
        tools.append(StudioDataChartTool(context: context))
        tools.append(StudioPosterCreatorTool(context: context))
        tools.append(StudioQRCodeTool(context: context))
        tools.append(StudioCalendarEventTool(context: context))
        tools.append(StudioContactCardTool(context: context))
        tools.append(StudioSlideDeckTool(context: context))
        tools.append(StudioInvoiceTool(context: context))
        tools.append(StudioChecklistTool(context: context))
        tools.append(StudioFlashcardsTool(context: context))
        tools.append(StudioResumeProfileTool(context: context))
        tools.append(StudioSocialCarouselTool(context: context))
        tools.append(StudioCertificateTool(context: context))
        tools.append(StudioTimelineTool(context: context))
        tools.append(StudioComparisonMatrixTool(context: context))
        tools.append(StudioQuoteCardTool(context: context))
        tools.append(StudioMindMapTool(context: context))
        if fileCount > 0 {
            tools.append(StudioBatchRenameTool(context: context))
            tools.append(StudioMediaInspectTool(context: context))
            tools.append(StudioMediaConvertTool(context: context))
        }

        return tools
    }
    #endif
}

// MARK: - FoundationModels Cohesive Domain Tools

#if canImport(FoundationModels)

// 1. Image Editing Tool
private nonisolated struct StudioImageEditTool: Tool {
    let name = "editImages"
    let description = "Edit or analyze attached images: remove background (transparent PNG cutout), blur only the background while keeping the subject sharp for portrait bokeh depth (blurBackground), extract a handwritten signature or paper sketch as a crisp transparent PNG (extractSignature), convert a photo into a black-and-white pencil sketch or coloring-book line art PNG (coloringPage), apply editorial duotone artwork color grading (duotone: sunset/ocean/emerald/midnight/rose), convert a photo into retro 8-bit pixel art PNG (pixelArt), apply a 35mm vintage analog film look with warm tones, vignette, and film grain (vintageFilm), convert a photo into a pop-art comic-book illustration PNG (comicArt), apply a tilt-shift miniature toy-camera depth-of-field blur keeping the center band razor sharp (tiltShift), create a white-bordered die-cut messaging sticker PNG (createSticker), replace background with a solid color (white/ID-blue/black/#HEX), arrange a printable 4x6-inch 6-up ID/passport photo sheet (idPhotoSheet), auto-scan & perspective-straighten a receipt/document/whiteboard photo with Vision (scanDocument), redact/black-out sensitive text like emails, phone numbers, IDs, or specific keywords (redactText), adjust brightness/contrast/saturation (adjustColor), design a YouTube/Reels cover thumbnail with bold title & dark gradient scrim (createTitleThumbnail), add a uniform gallery mat border frame (addBorderFrame), crop into a circular transparent profile avatar PNG (createCircularAvatar), clip rounded corners with alpha transparency (roundedCorners), wrap screenshot in a gradient presentation mockup frame (createMockupFrame), frame as a Polaroid gallery print with optional caption (polaroidFrame), encode image as a Base64 Data URI (base64DataURI), generate a multi-size App Icon & Favicon PNG set ZIP (1024..16px), split an image into Instagram carousel/grid tiles (splitGrid: e.g. 3x1 panorama carousel or 3x3 profile grid), classify image scene/objects with Vision (use before writing captions, hashtags, or alt-text), blur/mosaic faces for privacy, extract dominant HEX color palette swatch card, apply filters (mono/vivid/warm/sepia/autoEnhance/blur/sharpen), smart crop around subject, aspect-fit pad without cropping (white/black/blur frame), rotate or flip, resize/optimize, strip EXIF/GPS metadata, add corner text watermark (watermark), stamp an attached PNG brand logo onto a photo corner (overlayLogo), or tile a diagonal proof watermark across the entire image (tiledWatermark)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Image editing or analysis operation to perform.", .anyOf([
            "removeBackground", "blurBackground", "extractSignature", "coloringPage", "duotone", "pixelArt", "vintageFilm", "comicArt", "tiltShift", "createSticker", "replaceBackgroundColor", "idPhotoSheet", "scanDocument", "redactText", "adjustColor", "createTitleThumbnail", "addBorderFrame", "createCircularAvatar", "roundedCorners", "createMockupFrame", "polaroidFrame", "base64DataURI", "createIconSet", "splitGrid", "classifyScene", "blurFaces", "extractColorPalette", "applyFilter", "smartCrop", "padToAspectRatio",
            "rotateOrFlip", "resize", "stripMetadata", "watermark", "overlayLogo", "tiledWatermark"
        ]))
        var operation: String

        @Guide(description: "For adjustColor: brightness shift from -0.5 (darker) to 0.5 (brighter), default 0.0.")
        var brightness: Double?

        @Guide(description: "For adjustColor: contrast multiplier from 0.4 to 2.0, default 1.0.")
        var contrast: Double?

        @Guide(description: "For adjustColor: saturation multiplier from 0.0 (grayscale) to 2.0 (vivid), default 1.0.")
        var saturation: Double?

        @Guide(description: "For redactText: optional list of specific words/names to black out (leave empty to auto-redact emails, phone numbers, card/account/ID numbers).")
        var redactionKeywords: [String]?

        @Guide(description: "For splitGrid: number of horizontal columns (1 to 4, default 3).")
        var gridColumns: Int?

        @Guide(description: "For splitGrid: number of vertical rows (1 to 4, default 1 for carousel or 3 for 3x3 grid).")
        var gridRows: Int?

        @Guide(description: "For roundedCorners: corner radius percentage from 2 to 50 (default 18).")
        var cornerRadiusPercent: Double?

        @Guide(description: "For polaroidFrame: optional caption printed along the bottom matte border.")
        var polaroidCaption: String?

        @Guide(description: "For createMockupFrame: gradient backdrop theme.", .anyOf(["sunset", "ocean", "midnight", "emerald", "minimalLight"]))
        var mockupTheme: String?

        @Guide(description: "For replaceBackgroundColor: solid background color name or HEX (e.g. white, blue, black, #FFFFFF, #4A90E2).")
        var backgroundColorHex: String?

        @Guide(description: "For blurFaces: true for mosaic pixellation, false for soft Gaussian blur.")
        var mosaicStyle: Bool?

        @Guide(description: "For removeBackground: true to crop tightly around the subject.")
        var cropToSubject: Bool?

        @Guide(description: "For applyFilter: filter style.", .anyOf([
            "mono", "vivid", "warm", "sepia", "autoEnhance", "blur", "sharpen"
        ]))
        var filterStyle: String?

        @Guide(description: "For smartCrop or padToAspectRatio: target aspect ratio.", .anyOf([
            "1:1", "16:9", "9:16", "4:3", "4:5"
        ]))
        var aspectRatio: String?

        @Guide(description: "For padToAspectRatio: background fill style.", .anyOf([
            "white", "black", "blur"
        ]))
        var backgroundStyle: String?

        @Guide(description: "For rotateOrFlip: clockwise degrees (90, 180, or 270).")
        var rotationDegrees: Int?

        @Guide(description: "For rotateOrFlip: true to flip horizontally.")
        var flipHorizontal: Bool?

        @Guide(description: "For resize: target resolution (480p, 720p, 1080p, 1440p, 4K).")
        var resolution: String?

        @Guide(description: "For resize: output format.", .anyOf(["webp", "png", "jpeg", "heic", "avif"]))
        var outputFormat: String?

        @Guide(description: "For watermark: text to stamp onto images.")
        var watermarkText: String?
    }

    func call(arguments: Arguments) async throws -> String {
        let action: StudioResolvedAction
        switch arguments.operation {
        case "removeBackground":
            action = .removeBackground(cropToSubject: arguments.cropToSubject ?? false)
        case "createSticker":
            action = .createDieCutStickers(borderWidth: 18)
        case "replaceBackgroundColor":
            let color = arguments.backgroundColorHex?.trimmingCharacters(in: .whitespacesAndNewlines)
            action = .replaceImageBackgroundColor(hexColor: (color?.isEmpty == false) ? color! : "white")
        case "scanDocument":
            action = .scanDocumentPerspective(enhanceContrast: true)
        case "redactText":
            action = .redactSensitiveText(keywords: arguments.redactionKeywords ?? [])
        case "adjustColor":
            action = .adjustImageColor(
                brightness: arguments.brightness ?? 0.0,
                contrast: arguments.contrast ?? 1.0,
                saturation: arguments.saturation ?? 1.0
            )
        case "createCircularAvatar":
            action = .createCircularAvatar(size: 1024)
        case "roundedCorners":
            action = .applyImageRoundedCorners(cornerRadiusPercent: arguments.cornerRadiusPercent ?? 18.0)
        case "createMockupFrame":
            action = .createScreenshotMockup(theme: arguments.mockupTheme ?? "sunset")
        case "polaroidFrame":
            action = .createPolaroidFrame(caption: arguments.polaroidCaption)
        case "base64DataURI":
            action = .convertImageToBase64DataURI
        case "createIconSet":
            action = .createAppIconSet
        case "splitGrid":
            action = .splitImageIntoGrid(columns: arguments.gridColumns ?? 3, rows: arguments.gridRows ?? 1)
        case "classifyScene":
            action = .classifyImages
        case "applyFilter":
            let style = StudioImageFilterStyle(rawValue: arguments.filterStyle ?? "") ?? .autoEnhance
            action = .applyImageFilter(style: style)
        case "smartCrop":
            let ratio: SmartCropAspectRatioChoice = switch arguments.aspectRatio {
            case "16:9": .landscape16x9
            case "9:16": .portrait9x16
            case "4:3": .classic4x3
            case "4:5": .social4x5
            default: .square1x1
            }
            action = .smartCrop(aspectRatio: ratio, format: .jpeg)
        case "padToAspectRatio":
            action = .padImagesToAspectRatio(
                aspectRatio: arguments.aspectRatio ?? "1:1",
                backgroundStyle: arguments.backgroundStyle ?? "white"
            )
        case "rotateOrFlip":
            action = .rotateOrFlipImages(
                degrees: arguments.rotationDegrees ?? 90,
                flipHorizontal: arguments.flipHorizontal ?? false
            )
        case "resize":
            let res = StudioAgentParsing.resolution(from: arguments.resolution) ?? .fhd1080p
            let fmt = ImageOutputFormatChoice(rawValue: arguments.outputFormat?.lowercased() ?? "") ?? .webp
            action = .resizeImages(resolution: res, format: fmt, quality: .high)
        case "stripMetadata":
            action = .stripMetadata(format: .jpeg)
        case "blurFaces":
            action = .blurFacesInImages(mosaic: arguments.mosaicStyle ?? true)
        case "extractColorPalette":
            action = .extractColorPalette(colorCount: 5)
        case "watermark":
            let text = arguments.watermarkText?.trimmingCharacters(in: .whitespacesAndNewlines)
            action = .watermarkImages(text: (text?.isEmpty == false) ? text! : "MyConverter Studio")
        case "overlayLogo":
            action = .overlayLogoOnImages(corner: "bottomRight")
        case "tiledWatermark":
            let text = arguments.watermarkText?.trimmingCharacters(in: .whitespacesAndNewlines)
            action = .watermarkImagesTiled(text: (text?.isEmpty == false) ? text! : "SAMPLE")
        case "createTitleThumbnail":
            let headline = arguments.watermarkText ?? arguments.polaroidCaption ?? "Cover"
            action = .createTitleThumbnail(title: headline, subtitle: nil)
        case "addBorderFrame":
            action = .createImageBorderFrame(
                borderPercent: arguments.cornerRadiusPercent ?? 6.0,
                colorHex: arguments.backgroundColorHex ?? "white"
            )
        case "idPhotoSheet":
            action = .createPassportIDPhotoSheet
        case "extractSignature":
            action = .extractSignaturePNG
        case "blurBackground":
            action = .blurImageBackground(blurRadius: 22.0)
        case "coloringPage":
            action = .createColoringPageLineArt
        case "duotone":
            action = .applyImageDuotone(theme: arguments.mockupTheme ?? "sunset")
        case "pixelArt":
            action = .applyImagePixelArt
        case "vintageFilm":
            action = .applyImageVintageFilm
        case "comicArt":
            action = .applyImageComicArt
        case "tiltShift":
            action = .applyImageTiltShift
        default:
            action = .smartConvert
        }
        return try await context.executeAction(action)
    }
}

// 2. Image Composition Tool (PDF, Contact-Sheet PDF, Collage, Side-by-Side Comparison, Vertical Stitch, Animated GIF, Slideshow Video)
private nonisolated struct StudioImageComposeTool: Tool {
    let name = "composeImages"
    let description = "Combine attached images into a multi-page PDF document (1 per page), a multi-up grid contact-sheet PDF (2x2 or 3x3 photos per page), a grid photo collage, a before/after side-by-side comparison image (2 images), a long vertical stitched screenshot strip, a horizontal panorama/filmstrip (stitchHorizontally), an animated GIF sequence (createAnimatedGIF), or a 1080p MP4 slideshow video (automatically muxing attached audio if present)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Composition operation.", .anyOf([
            "combineToPDF", "contactSheetPDF", "createCollage", "sideBySideComparison", "stitchVertically", "stitchHorizontally", "createAnimatedGIF", "createSlideshowVideo"
        ]))
        var operation: String

        @Guide(description: "For contactSheetPDF: grid columns per page (2 for 2x2, 3 for 3x3).")
        var gridColumns: Int?

        @Guide(description: "For createCollage, sideBySideComparison, stitchVertically, or stitchHorizontally: output image format.", .anyOf(["jpeg", "png"]))
        var collageFormat: String?

        @Guide(description: "For createSlideshowVideo or createAnimatedGIF: seconds per photo/frame (0.1 to 15.0).")
        var secondsPerPhoto: Double?

        @Guide(description: "For combineToPDF: optional custom PDF document name.")
        var documentName: String?
    }

    func call(arguments: Arguments) async throws -> String {
        let action: StudioResolvedAction
        switch arguments.operation {
        case "combineToPDF":
            action = .combineImagesToPDF(documentName: arguments.documentName)
        case "contactSheetPDF":
            action = .createImageContactSheetPDF(columns: max(2, min(arguments.gridColumns ?? 2, 3)))
        case "createCollage":
            let fmt: ThumbnailImageFormatChoice = arguments.collageFormat?.lowercased() == "png" ? .png : .jpeg
            action = .createImageCollage(format: fmt)
        case "sideBySideComparison":
            let fmt: ThumbnailImageFormatChoice = arguments.collageFormat?.lowercased() == "png" ? .png : .jpeg
            action = .createSideBySideComparison(format: fmt)
        case "stitchVertically":
            let fmt: ThumbnailImageFormatChoice = arguments.collageFormat?.lowercased() == "jpeg" ? .jpeg : .png
            action = .stitchImagesVertically(format: fmt)
        case "stitchHorizontally":
            let fmt: ThumbnailImageFormatChoice = arguments.collageFormat?.lowercased() == "jpeg" ? .jpeg : .png
            action = .stitchImagesHorizontally(format: fmt)
        case "createAnimatedGIF":
            let delay = max(0.08, min(arguments.secondsPerPhoto ?? 0.45, 3.0))
            action = .createAnimatedGIFFromImages(frameDelaySeconds: delay)
        case "createSlideshowVideo":
            let secs = max(0.5, min(arguments.secondsPerPhoto ?? 2.5, 15.0))
            action = .createSlideshowVideo(secondsPerPhoto: secs)
        default:
            action = .combineImagesToPDF(documentName: nil)
        }
        return try await context.executeAction(action)
    }
}

// 3. Video Editing Tool
private nonisolated struct StudioVideoEditTool: Tool {
    let name = "editVideo"
    let description = "Edit attached video(s): compress under a target MB size, trim time range, split into 2-6 equal-length clips (splitEqualClips), change playback speed, loop seamlessly 2-10 times, reverse video playback backwards (reverseVideo), create a forward-and-reverse Boomerang loop video (createBoomerang), apply GPU color/visual filters (applyFilter: mono/vivid/warm/sepia/autoEnhance/blur/sharpen), add cinematic GPU video+audio fade-in/fade-out (fadeInOut), add a GPU text overlay/title/watermark (top/center/bottom), burn time-synced .srt/.vtt subtitles directly onto the video on GPU (burnSubtitles — attach an SRT/VTT file or chain right after generateSubtitlesSRT / translated SRT), overlay an attached PNG/image logo watermark in a corner (overlayLogo), mute audio, rotate 90/180/270 degrees, flip/mirror horizontally (flipHorizontal), reframe aspect ratio with blur/black/white background (reframeAspectRatio), center-crop video to fill 9:16/1:1/4:5/16:9 with zero borders (cropAspectRatio), losslessly remux container, create animated GIF, merge multiple clips sequentially (mergeClips), combine 2 videos side-by-side in split-screen (splitScreenCompare), overlay a 2nd video as Picture-in-Picture (pictureInPicture), replace video audio with attached audio track (muxWithAudio), or layer attached background music while keeping original video audio (mixBackgroundMusic)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Video editing operation.", .anyOf([
            "compressToTargetMB", "trim", "splitEqualClips", "changeSpeed", "loopVideo", "reverseVideo", "createBoomerang", "applyFilter", "fadeInOut", "addTextOverlay", "burnSubtitles", "overlayLogo", "mute",
            "rotate", "flipHorizontal", "reframeAspectRatio", "cropAspectRatio", "remux", "createGIF", "mergeClips", "splitScreenCompare", "pictureInPicture", "muxWithAudio", "mixBackgroundMusic"
        ]))
        var operation: String

        @Guide(description: "For fadeInOut: fade-in duration in seconds (default 1.0).")
        var fadeInSeconds: Double?

        @Guide(description: "For fadeInOut: fade-out duration in seconds (default 1.5).")
        var fadeOutSeconds: Double?

        @Guide(description: "For pictureInPicture: corner where the overlay video is placed.", .anyOf([
            "bottomRight", "bottomLeft", "topRight", "topLeft"
        ]))
        var pipCorner: String?

        @Guide(description: "For applyFilter: GPU video filter style.", .anyOf([
            "mono", "vivid", "warm", "sepia", "autoEnhance", "blur", "sharpen"
        ]))
        var filterStyle: String?

        @Guide(description: "For splitEqualClips: number of equal clips to split the video into (2 to 6).")
        var segmentCount: Int?

        @Guide(description: "For addTextOverlay: caption, title, or watermark text to burn onto the video.")
        var overlayText: String?

        @Guide(description: "For addTextOverlay: vertical placement on the video.", .anyOf(["top", "center", "bottom"]))
        var overlayPosition: String?

        @Guide(description: "For loopVideo: number of times to repeat the clip (2 to 10, default 3).")
        var loopCount: Int?

        @Guide(description: "For mixBackgroundMusic: background music volume from 0.05 to 1.0 (default 0.22).")
        var musicVolume: Double?

        @Guide(description: "For compressToTargetMB: target file size in MB (e.g. 10, 25).")
        var targetSizeMB: Double?

        @Guide(description: "For trim: start time in seconds.")
        var startSeconds: Double?

        @Guide(description: "For trim: end time in seconds.")
        var endSeconds: Double?

        @Guide(description: "For changeSpeed: speed multiplier (0.25 to 4.0).")
        var speedMultiplier: Double?

        @Guide(description: "For rotate: clockwise degrees (90, 180, or 270).")
        var rotationDegrees: Int?

        @Guide(description: "For reframeAspectRatio: target aspect ratio.", .anyOf(["9:16", "1:1", "4:5", "16:9"]))
        var aspectRatio: String?

        @Guide(description: "For reframeAspectRatio: background fill style.", .anyOf(["blur", "black", "white"]))
        var backgroundStyle: String?

        @Guide(description: "For remux: target container.", .anyOf(["mp4", "mov", "mkv"]))
        var containerFormat: String?
    }

    func call(arguments: Arguments) async throws -> String {
        let action: StudioResolvedAction
        switch arguments.operation {
        case "compressToTargetMB":
            action = .compressVideoToTargetSize(targetMB: max(1.0, min(arguments.targetSizeMB ?? 10.0, 4096.0)))
        case "trim":
            let start = max(0, arguments.startSeconds ?? 0)
            let end = max(start + 1.0, arguments.endSeconds ?? (start + 10.0))
            action = .trimVideo(startSeconds: start, endSeconds: end)
        case "splitEqualClips":
            action = .splitVideoIntoEqualClips(segmentCount: max(2, min(arguments.segmentCount ?? 2, 6)))
        case "changeSpeed":
            let speed = StudioAgentParsing.nearestVideoSpeed(arguments.speedMultiplier ?? 2.0)
            action = .changeVideoSpeed(speed: speed)
        case "loopVideo":
            action = .loopVideo(repeatCount: max(2, min(arguments.loopCount ?? 3, 10)))
        case "reverseVideo":
            action = .reverseVideo
        case "createBoomerang":
            action = .createBoomerangVideo
        case "applyFilter":
            let style = StudioImageFilterStyle(rawValue: arguments.filterStyle ?? "") ?? .autoEnhance
            action = .applyVideoFilter(style: style)
        case "fadeInOut":
            action = .addVideoFadeInOut(
                fadeInSeconds: max(0, arguments.fadeInSeconds ?? 1.0),
                fadeOutSeconds: max(0, arguments.fadeOutSeconds ?? 1.5)
            )
        case "addTextOverlay":
            let text = arguments.overlayText?.trimmingCharacters(in: .whitespacesAndNewlines)
            action = .addVideoTextOverlay(
                text: (text?.isEmpty == false) ? text! : "MyConverter Studio",
                position: arguments.overlayPosition ?? "bottom"
            )
        case "burnSubtitles":
            action = .burnSubtitlesOnVideo
        case "overlayLogo":
            action = .overlayLogoOnVideo(corner: arguments.pipCorner ?? "bottomRight")
        case "mute":
            action = .muteVideo
        case "rotate":
            action = .rotateVideo(degrees: arguments.rotationDegrees ?? 90)
        case "flipHorizontal":
            action = .flipVideoHorizontally
        case "reframeAspectRatio":
            action = .reframeVideo(
                aspectRatio: arguments.aspectRatio ?? "9:16",
                backgroundStyle: arguments.backgroundStyle ?? "blur"
            )
        case "cropAspectRatio":
            action = .cropVideoToAspectRatio(aspectRatio: arguments.aspectRatio ?? "9:16")
        case "remux":
            let container: RemuxContainerChoice = switch arguments.containerFormat?.lowercased() {
            case "mov": .mov
            case "mkv": .mkv
            default: .mp4
            }
            action = .remuxVideo(container: container)
        case "createGIF":
            action = .createGIF(resolution: .hd720p, fps: .fps15, speed: .x1_5)
        case "mergeClips":
            action = .mergeVideoClips
        case "splitScreenCompare":
            action = .createSplitScreenVideo
        case "pictureInPicture":
            action = .createPictureInPictureVideo(corner: arguments.pipCorner ?? "bottomRight")
        case "muxWithAudio":
            action = .muxVideoAndAudio
        case "mixBackgroundMusic":
            action = .mixBackgroundMusic(musicVolume: Float(arguments.musicVolume ?? 0.22))
        default:
            action = .smartConvert
        }
        return try await context.executeAction(action)
    }
}

// 4. Video Visuals Tool (Best Thumbnail & Frame Extraction)
private nonisolated struct StudioVideoVisualTool: Tool {
    let name = "extractVideoVisuals"
    let description = "Extract the sharpest AI-scored best thumbnail, automatically extract the highest-scoring AI highlight video clip centered around the best visual moment (extractHighlightClip), design a YouTube/Reels cover thumbnail with bold title overlay (createTitleThumbnail), capture a frame at a specific timestamp in seconds, extract multiple evenly spaced frames, or build a single storyboard contact-sheet grid from a video."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Visual extraction operation.", .anyOf([
            "pickBestThumbnail", "extractHighlightClip", "createTitleThumbnail", "captureFrameAtTimestamp", "extractMultipleFrames", "createStoryboard"
        ]))
        var operation: String

        @Guide(description: "For extractHighlightClip: target highlight clip duration in seconds (3 to 30, default 10).")
        var clipDurationSeconds: Double?

        @Guide(description: "For createTitleThumbnail: bold headline text to overlay on the video cover.")
        var coverTitle: String?

        @Guide(description: "For createTitleThumbnail: optional smaller subtitle below the headline.")
        var coverSubtitle: String?

        @Guide(description: "For captureFrameAtTimestamp: target timestamp in seconds.")
        var timestampSeconds: Double?

        @Guide(description: "For extractMultipleFrames or createStoryboard: number of frames (2 to 12).")
        var frameCount: Int?

        @Guide(description: "Output image format.", .anyOf(["png", "jpeg"]))
        var format: String?
    }

    func call(arguments: Arguments) async throws -> String {
        let fmt: ThumbnailImageFormatChoice = arguments.format?.lowercased() == "jpeg" ? .jpeg : .png
        let action: StudioResolvedAction
        switch arguments.operation {
        case "extractHighlightClip":
            action = .extractVideoHighlightClip(clipDurationSeconds: arguments.clipDurationSeconds ?? 10.0)
        case "createTitleThumbnail":
            action = .createTitleThumbnail(title: arguments.coverTitle ?? "Cover", subtitle: arguments.coverSubtitle)
        case "captureFrameAtTimestamp":
            action = .captureVideoFrameAt(timestampSeconds: max(0, arguments.timestampSeconds ?? 0), format: fmt)
        case "extractMultipleFrames":
            action = .extractMultipleFrames(count: max(2, min(arguments.frameCount ?? 4, 12)), format: fmt)
        case "createStoryboard":
            action = .createVideoStoryboard(frameCount: max(4, min(arguments.frameCount ?? 6, 12)), format: fmt)
        default:
            action = .pickBestThumbnail(format: fmt)
        }
        return try await context.executeAction(action)
    }
}

// 5. Audio Editing Tool
private nonisolated struct StudioAudioEditTool: Tool {
    let name = "editAudio"
    let description = "Extract audio from video or convert audio format (MP3/M4A/FLAC/WAV/Opus), create an iPhone ringtone (.m4r, max 30s with fade), adjust audio playback speed (0.5x to 2.0x), loop an audio clip seamlessly 2-10 times (loopAudio), split a long audio/podcast into 2-6 equal-length parts (splitEqualClips), auto-normalize and boost quiet audio loudness cleanly (normalizeLoudness), auto-trim leading and trailing silence (trimSilence), merge multiple audio clips end-to-end (mergeAudio) or with smooth DJ crossfade transitions (crossfadeMergeAudio), trim an audio clip, adjust volume or add fade-in/fade-out, render a standalone high-res audio waveform image PNG (renderWaveformPNG), turn an audio file into a 1080p waveform poster MP4 video (createWaveformVideo), or apply podcast voice optimization."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Audio operation.", .anyOf([
            "extractAudio", "createRingtoneM4R", "changeAudioSpeed", "loopAudio", "splitEqualClips", "normalizeLoudness", "trimSilence", "mergeAudio", "crossfadeMergeAudio", "trimAudio", "adjustVolumeOrFade", "renderWaveformPNG", "createWaveformVideo", "podcastPreset"
        ]))
        var operation: String

        @Guide(description: "For loopAudio (2-10 repeats) or splitEqualClips (2-6 equal parts).")
        var loopCount: Int?

        @Guide(description: "For crossfadeMergeAudio: crossfade overlap duration in seconds (0.5 to 8.0, default 2.5).")
        var crossfadeSeconds: Double?

        @Guide(description: "For changeAudioSpeed: playback speed multiplier from 0.5 to 2.0 (e.g. 1.25, 1.5, 0.75).")
        var speedMultiplier: Double?

        @Guide(description: "For extractAudio: target audio format.", .anyOf([
            "mp3", "m4a", "flac", "wav", "opus"
        ]))
        var audioFormat: String?

        @Guide(description: "For trimAudio or createRingtoneM4R: start time in seconds.")
        var startSeconds: Double?

        @Guide(description: "For trimAudio or createRingtoneM4R: end time in seconds (ringtones are capped at 30s duration).")
        var endSeconds: Double?

        @Guide(description: "For adjustVolumeOrFade: volume multiplier (0.2 to 2.0, default 1.0).")
        var volumeMultiplier: Double?

        @Guide(description: "For adjustVolumeOrFade: fade-in duration in seconds (default 0).")
        var fadeInSeconds: Double?

        @Guide(description: "For adjustVolumeOrFade: fade-out duration in seconds (default 0).")
        var fadeOutSeconds: Double?

        @Guide(description: "For createWaveformVideo or renderWaveformPNG: optional title shown on the waveform.")
        var videoTitle: String?
    }

    func call(arguments: Arguments) async throws -> String {
        let action: StudioResolvedAction
        switch arguments.operation {
        case "createRingtoneM4R":
            let start = max(0, arguments.startSeconds ?? 0)
            let dur = arguments.endSeconds.map { max(1.0, min($0 - start, 30.0)) } ?? 30.0
            action = .createRingtoneM4R(startSeconds: start, durationSeconds: dur)
        case "changeAudioSpeed":
            action = .changeAudioSpeed(speedMultiplier: arguments.speedMultiplier ?? 1.5)
        case "normalizeLoudness":
            action = .normalizeAudioLoudness
        case "trimSilence":
            action = .trimAudioSilence
        case "mergeAudio":
            action = .mergeAudioClips
        case "loopAudio":
            action = .loopAudio(repeatCount: max(2, min(arguments.loopCount ?? 3, 10)))
        case "splitEqualClips":
            action = .splitAudioIntoEqualClips(segmentCount: max(2, min(arguments.loopCount ?? 2, 6)))
        case "crossfadeMergeAudio":
            action = .crossfadeAudioClips(crossfadeSeconds: arguments.crossfadeSeconds ?? 2.5)
        case "trimAudio":
            let start = max(0, arguments.startSeconds ?? 0)
            let end = max(start + 1.0, arguments.endSeconds ?? (start + 15.0))
            action = .trimAudio(startSeconds: start, endSeconds: end)
        case "adjustVolumeOrFade":
            action = .adjustAudioVolume(
                volumeMultiplier: Float(arguments.volumeMultiplier ?? 1.0),
                fadeInSeconds: max(0, arguments.fadeInSeconds ?? 0),
                fadeOutSeconds: max(0, arguments.fadeOutSeconds ?? 0)
            )
        case "renderWaveformPNG":
            action = .renderAudioWaveformPNG(title: arguments.videoTitle)
        case "createWaveformVideo":
            action = .createWaveformVideo(title: arguments.videoTitle)
        case "podcastPreset":
            action = .applyPreset(preset: .podcastVoice)
        default:
            let fmt = AudioOutputFormatChoice(rawValue: arguments.audioFormat?.lowercased() ?? "") ?? .m4a
            action = .extractAudio(format: fmt)
        }
        return try await context.executeAction(action)
    }
}

// 6. Speech & Vision OCR Tool
private nonisolated struct StudioSpeechAndOCRTool: Tool {
    let name = "extractTextOrSpeech"
    let description = "Extract visible text from an image or video frame using Vision OCR, scan QR codes or barcodes from images, transcribe spoken speech from audio/video to text, or generate timestamped SRT subtitles."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Extraction operation.", .anyOf([
            "ocrText", "scanBarcodes", "transcribeSpeech", "generateSubtitlesSRT"
        ]))
        var operation: String

        @Guide(description: "Optional BCP-47 language code (e.g. ko-KR, en-US, ja-JP).")
        var languageCode: String?

        @Guide(description: "For ocrText on a video: optional timestamp in seconds.")
        var timestampSeconds: Double?
    }

    func call(arguments: Arguments) async throws -> String {
        let action: StudioResolvedAction
        switch arguments.operation {
        case "ocrText":
            action = .extractTextOCR(timestampSeconds: arguments.timestampSeconds)
        case "scanBarcodes":
            action = .scanBarcodes
        case "generateSubtitlesSRT":
            action = .generateSubtitlesSRT(languageCode: arguments.languageCode)
        default:
            action = .transcribeSpeech(languageCode: arguments.languageCode)
        }
        return try await context.executeAction(action)
    }
}

// 7. PDF Document Tool
private nonisolated struct StudioPDFDocumentTool: Tool {
    let name = "processPDF"
    let description = "Process attached PDF document(s): inspect page count, metadata, and embedded table of contents/bookmarks (inspectStructure), render every PDF page to PNG/JPEG images, merge 2+ PDFs, extract a page range, split every page into separate PDFs, reverse page order, rotate all pages 90/180/270 degrees, delete a specific page, stamp a diagonal text watermark on every page, stamp custom top header and/or bottom footer text across every page (addHeaderFooter), prepend a styled gradient vector cover page to the front of the PDF (prependCoverPage: pass cover title in headerText and optional subtitle in footerText), stamp an attached handwritten signature PNG onto a PDF page (signPDF), stamp page numbers ('1 / N') on every page (addPageNumbers), combine 2 pages per landscape sheet for compact handout printing (twoUpHandout), convert to eye-friendly Dark Mode PDF (darkModePDF), scrub/remove hidden author & creator metadata (stripPDFMetadata), password-protect/encrypt with AES-256 (encryptPDF), unlock/decrypt a password-protected PDF (decryptPDF), extract text (with Vision OCR fallback), or compress PDF size."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "PDF operation.", .anyOf([
            "inspectStructure", "pdfToImages", "mergePDFs", "extractPages", "splitPages", "reversePages", "rotatePDF", "removePage", "watermarkPDF", "addHeaderFooter", "prependCoverPage", "signPDF", "addPageNumbers", "twoUpHandout", "darkModePDF", "stripPDFMetadata", "encryptPDF", "decryptPDF", "extractPDFText", "compressPDF"
        ]))
        var operation: String

        @Guide(description: "For pdfToImages: image format.", .anyOf(["png", "jpeg"]))
        var imageFormat: String?

        @Guide(description: "For extractPages, removePage, or signPDF: 1-based starting or target page number (omit for signPDF to sign the last page).")
        var startPage: Int?

        @Guide(description: "For extractPages: 1-based ending page number.")
        var endPage: Int?

        @Guide(description: "For rotatePDF: clockwise rotation degrees (90, 180, or 270).")
        var rotationDegrees: Int?

        @Guide(description: "For watermarkPDF: text to stamp diagonally across each page.")
        var watermarkText: String?

        @Guide(description: "For addHeaderFooter: optional top header text to stamp on every page.")
        var headerText: String?

        @Guide(description: "For addHeaderFooter: optional bottom footer text to stamp on every page.")
        var footerText: String?

        @Guide(description: "For signPDF: signature placement along the bottom edge.", .anyOf(["bottomRight", "bottomLeft", "bottomCenter"]))
        var corner: String?

        @Guide(description: "For encryptPDF or decryptPDF: password to lock or unlock the PDF.")
        var password: String?
    }

    func call(arguments: Arguments) async throws -> String {
        let action: StudioResolvedAction
        switch arguments.operation {
        case "pdfToImages":
            let fmt: ThumbnailImageFormatChoice = arguments.imageFormat?.lowercased() == "jpeg" ? .jpeg : .png
            action = .renderPDFToImages(format: fmt, startPage: arguments.startPage, endPage: arguments.endPage)
        case "mergePDFs":
            action = .mergePDFs
        case "extractPages":
            action = .extractPDFPages(startPage: arguments.startPage, endPage: arguments.endPage, splitIndividually: false)
        case "splitPages":
            action = .extractPDFPages(startPage: arguments.startPage, endPage: arguments.endPage, splitIndividually: true)
        case "reversePages":
            action = .modifyPDFPages(reverseOrder: true, removePageNumber: nil)
        case "rotatePDF":
            action = .rotatePDFPages(degrees: arguments.rotationDegrees ?? 90)
        case "removePage":
            action = .modifyPDFPages(reverseOrder: false, removePageNumber: arguments.startPage ?? 1)
        case "watermarkPDF":
            action = .watermarkPDF(text: arguments.watermarkText ?? "CONFIDENTIAL")
        case "addHeaderFooter":
            action = .addPDFHeaderFooter(headerText: arguments.headerText, footerText: arguments.footerText)
        case "inspectStructure":
            action = .inspectPDFStructure
        case "prependCoverPage":
            action = .prependPDFCoverPage(
                title: arguments.headerText ?? arguments.watermarkText ?? "Report",
                subtitle: arguments.footerText,
                theme: "midnight"
            )
        case "signPDF":
            action = .signPDFWithImage(pageNumber: arguments.startPage, corner: arguments.corner ?? "bottomRight")
        case "addPageNumbers":
            action = .addPDFPageNumbers
        case "twoUpHandout":
            action = .createPDFTwoUpHandout
        case "darkModePDF":
            action = .createDarkModePDF
        case "stripPDFMetadata":
            action = .stripPDFMetadata
        case "encryptPDF":
            action = .encryptPDF(password: arguments.password ?? "1234")
        case "decryptPDF":
            action = .decryptPDF(password: arguments.password ?? "")
        case "extractPDFText":
            action = .extractPDFText
        case "compressPDF":
            action = .compressPDF
        default:
            action = .extractPDFText
        }
        return try await context.executeAction(action)
    }
}

// 7b. Attached Text/Subtitle/Data File Reader, Merger & JSON<->CSV Converter Tool
private nonisolated struct StudioTextFileReadTool: Tool {
    let name = "readAttachedTextFile"
    let description = "Reads an attached .txt/.md/.srt/.vtt/.json/.csv file (readText), compares 2 attached text/code/config files line-by-line with exact +/- diff (compareTextFiles), strips SRT/VTT subtitle timestamps into a clean plain-text script (stripSubtitleTimestamps), merges 2+ attached text/Markdown files into one document (mergeTextFiles), or deterministically converts between JSON and CSV / pretty-prints JSON."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Operation on the attached text/data file(s).", .anyOf([
            "readText", "compareTextFiles", "stripSubtitleTimestamps", "mergeTextFiles", "convertToJSON", "convertToCSV"
        ]))
        var operation: String?

        @Guide(description: "Reason for reading, comparing, stripping, merging, or converting the file(s).")
        var purpose: String
    }

    func call(arguments: Arguments) async throws -> String {
        switch arguments.operation {
        case "compareTextFiles":
            return try await context.executeAction(.compareTextDocuments)
        case "stripSubtitleTimestamps":
            return try await context.executeAction(.stripSubtitleTimestamps)
        case "mergeTextFiles":
            return try await context.executeAction(.mergeTextDocuments)
        case "convertToJSON":
            return try await context.executeAction(.convertStructuredData(targetFormat: "json"))
        case "convertToCSV":
            return try await context.executeAction(.convertStructuredData(targetFormat: "csv"))
        default:
            return try await context.executeAction(.readTextDocument)
        }
    }
}

// 7c. QR Code, Wi-Fi Guest Card & Barcode Generator Tool (QR / Wi-Fi Card / Code 128 / PDF417 / Aztec)
private nonisolated struct StudioQRCodeTool: Tool {
    let name = "generateQRCode"
    let description = "Generates a crisp high-resolution PNG QR code, printable Wi-Fi auto-join guest card (wifiCard), printable multi-QR link-in-bio/menu card with 2-4 labeled QR codes side-by-side (multiQRCard), or 1D/2D barcode (code128, pdf417, aztec) encoding any URL, Wi-Fi credentials, tracking number, or text."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Exact URL, code, text payload, Wi-Fi SSID (for wifiCard), or main card title (for multiQRCard).")
        var content: String

        @Guide(description: "Code type to generate (default qr).", .anyOf(["qr", "wifiCard", "multiQRCard", "code128", "pdf417", "aztec"]))
        var symbology: String?

        @Guide(description: "For wifiCard: optional Wi-Fi password. For multiQRCard: optional card subtitle.")
        var wifiPassword: String?

        @Guide(description: "For multiQRCard: 2 to 4 short labels shown under each QR code (e.g. Instagram, YouTube, Website).")
        var multiLabels: [String]?

        @Guide(description: "For multiQRCard: 2 to 4 URLs matching each label in order.")
        var multiURLs: [String]?
    }

    func call(arguments: Arguments) async throws -> String {
        let sym = arguments.symbology?.lowercased() ?? "qr"
        if sym == "multiqrcard" || (arguments.multiURLs?.count ?? 0) >= 2 {
            let urls = arguments.multiURLs ?? [arguments.content]
            let labels = arguments.multiLabels ?? urls.indices.map { "Link \($0 + 1)" }
            return try await context.executeAction(
                .createMultiQRLinkCard(
                    title: arguments.content,
                    subtitle: arguments.wifiPassword,
                    labels: labels,
                    urls: urls,
                    theme: "minimalLight"
                )
            )
        }
        if sym == "wificard" {
            return try await context.executeAction(
                .createWiFiQRCodeCard(ssid: arguments.content, password: arguments.wifiPassword, security: "WPA")
            )
        }
        if sym == "qr" {
            return try await context.executeAction(.generateQRCode(content: arguments.content))
        }
        return try await context.executeAction(.generateBarcode(content: arguments.content, symbology: sym))
    }
}

// 7d. Apple Calendar Event (.ics) Generator Tool (Works Standalone or Chained after OCR/PDF/Speech)
private nonisolated struct StudioCalendarEventTool: Tool {
    let name = "createCalendarInvite"
    let description = "Generates a standards-compliant Apple Calendar (.ics) event file from a title, ISO-8601 start/end date-time, optional location, and notes (chain after OCR, PDF extraction, or speech transcription to turn posters, tickets, or meeting audio into calendar invites)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Event title or summary.")
        var title: String

        @Guide(description: "Event start date-time in ISO-8601 format (e.g. 2026-12-10T15:00:00Z or 2026-12-10T15:00).")
        var startISO: String

        @Guide(description: "Optional event end date-time in ISO-8601 format (defaults to 1 hour after start).")
        var endISO: String?

        @Guide(description: "Optional event venue or address.")
        var location: String?

        @Guide(description: "Optional event notes or description.")
        var notes: String?
    }

    func call(arguments: Arguments) async throws -> String {
        try await context.executeAction(
            .createCalendarICS(
                title: arguments.title,
                startISO: arguments.startISO,
                endISO: arguments.endISO,
                location: arguments.location,
                notes: arguments.notes
            )
        )
    }
}

// 7e. Apple Contacts vCard (.vcf) Generator Tool (Works Standalone or Chained after OCR/PDF)
private nonisolated struct StudioContactCardTool: Tool {
    let name = "createContactCard"
    let description = "Generates either a standards-compliant Apple Contacts (.vcf) vCard file OR a printable 300-DPI visual business card PNG with an embedded scannable vCard QR code (set outputAsVisualCardPNG=true; chain after Vision OCR on a business card photo or use standalone)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Full name of the person or business.")
        var fullName: String

        @Guide(description: "Optional company or organization name.")
        var organization: String?

        @Guide(description: "Optional job title or role.")
        var title: String?

        @Guide(description: "Optional phone number.")
        var phone: String?

        @Guide(description: "Optional email address.")
        var email: String?

        @Guide(description: "Optional website URL.")
        var website: String?

        @Guide(description: "Optional address or extra notes.")
        var notes: String?

        @Guide(description: "True to render a printable visual QR business card PNG instead of a .vcf file.")
        var outputAsVisualCardPNG: Bool?

        @Guide(description: "For outputAsVisualCardPNG=true: card theme.", .anyOf(["midnight", "minimalLight"]))
        var theme: String?
    }

    func call(arguments: Arguments) async throws -> String {
        if arguments.outputAsVisualCardPNG == true {
            return try await context.executeAction(
                .createVisualBusinessCardPNG(
                    fullName: arguments.fullName,
                    title: arguments.title,
                    organization: arguments.organization,
                    phone: arguments.phone,
                    email: arguments.email,
                    website: arguments.website,
                    theme: arguments.theme ?? "midnight"
                )
            )
        }
        return try await context.executeAction(
            .createContactVCard(
                fullName: arguments.fullName,
                organization: arguments.organization,
                title: arguments.title,
                phone: arguments.phone,
                email: arguments.email,
                website: arguments.website,
                notes: arguments.notes
            )
        )
    }
}

// 7f. 16:9 Widescreen Presentation Slide Deck PDF Creator Tool (Standalone or Chained after PDF/Speech/Text)
private nonisolated struct StudioSlideDeckTool: Tool {
    let name = "createSlideDeck"
    let description = "Creates a styled 16:9 widescreen presentation slide deck PDF (cover slide + numbered content slides) from any topic, PDF summary, lecture transcript, or meeting notes."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Main cover title of the presentation deck.")
        var deckTitle: String

        @Guide(description: "Optional subtitle on the cover slide.")
        var subtitle: String?

        @Guide(description: "Ordered list of 2 to 10 content slide titles.")
        var slideTitles: [String]

        @Guide(description: "Ordered list of bullet-point bodies matching each slide title (separate bullets with newlines).")
        var slideBullets: [String]

        @Guide(description: "Visual slide theme.", .anyOf(["midnight", "ocean", "sunset", "emerald", "minimalLight"]))
        var theme: String?
    }

    func call(arguments: Arguments) async throws -> String {
        try await context.executeAction(
            .createPresentationSlidesPDF(
                deckTitle: arguments.deckTitle,
                subtitle: arguments.subtitle,
                slideTitles: arguments.slideTitles,
                slideBullets: arguments.slideBullets,
                theme: arguments.theme ?? "midnight"
            )
        )
    }
}

// 7g. Clean Vector Invoice / Quote / Estimate PDF Generator Tool (Standalone or Chained)
private nonisolated struct StudioInvoiceTool: Tool {
    let name = "createInvoicePDF"
    let description = "Generates a crisp A4 vector Invoice, Quote, or Estimate PDF with issuer, client, itemized line table, automatic total, and notes (works standalone or chained after reading a CSV/note/OCR)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Document title (e.g. INVOICE, QUOTE, 견적서).")
        var invoiceTitle: String

        @Guide(description: "Optional sender/issuer name or company.")
        var issuer: String?

        @Guide(description: "Optional client/recipient name or company.")
        var client: String?

        @Guide(description: "List of itemized service or product descriptions.")
        var itemNames: [String]

        @Guide(description: "Numeric amounts matching each item in order.")
        var itemAmounts: [Double]

        @Guide(description: "Currency code (e.g. KRW, USD, EUR, JPY).")
        var currency: String?

        @Guide(description: "Optional payment terms or footer note.")
        var notes: String?
    }

    func call(arguments: Arguments) async throws -> String {
        try await context.executeAction(
            .createInvoicePDF(
                title: arguments.invoiceTitle,
                issuer: arguments.issuer,
                client: arguments.client,
                itemNames: arguments.itemNames,
                itemAmounts: arguments.itemAmounts,
                currency: arguments.currency ?? "KRW",
                notes: arguments.notes
            )
        )
    }
}

// 7h. Printable Styled Vector Checklist & Blank Note Paper Template PDF Generator Tool
private nonisolated struct StudioChecklistTool: Tool {
    let name = "createChecklistPDF"
    let description = "Generates either a printable A4 vector checklist PDF with rounded checkboxes, a printable A4 landscape weekly planner PDF (notesTemplateStyle=weeklyPlanner), OR printable blank vector note paper templates (notesTemplateStyle=lined, grid, dotGrid, or cornell for Cornell study sheets, 1-10 pages)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Checklist, planner, or note paper title shown at the top.")
        var title: String

        @Guide(description: "Ordered list of actionable checklist items (leave empty when generating a blank note paper template or weekly planner).")
        var items: [String]?

        @Guide(description: "Optional short subtitle or date/context line for checklists.")
        var subtitle: String?

        @Guide(description: "Set to generate printable blank vector note paper or a weekly planner instead of a checklist.", .anyOf(["lined", "grid", "dotGrid", "cornell", "weeklyPlanner"]))
        var notesTemplateStyle: String?

        @Guide(description: "For notesTemplateStyle: number of printable pages (1 to 10, default 1).")
        var pageCount: Int?
    }

    func call(arguments: Arguments) async throws -> String {
        if let style = arguments.notesTemplateStyle, !style.isEmpty {
            if style.lowercased() == "weeklyplanner" {
                return try await context.executeAction(
                    .createWeeklyPlannerPDF(weekTitle: arguments.title, theme: "minimalLight")
                )
            }
            return try await context.executeAction(
                .createNotesTemplatePDF(
                    title: arguments.title,
                    style: style,
                    pageCount: arguments.pageCount ?? 1
                )
            )
        }
        return try await context.executeAction(
            .createChecklistPDF(
                title: arguments.title,
                items: arguments.items ?? [],
                subtitle: arguments.subtitle
            )
        )
    }
}

// 7i. Printable Cut-Out Study Flashcards PDF Generator Tool (Standalone or Chained)
private nonisolated struct StudioFlashcardsTool: Tool {
    let name = "createFlashcardsPDF"
    let description = "Generates a printable A4 study flashcards PDF (2x4 cut-out Q&A cards per page with dashed trim guides) from any topic or by extracting key concepts from an attached PDF, lecture audio, or note."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Flashcard set title shown at the top of each page.")
        var title: String

        @Guide(description: "Ordered list of study questions or vocabulary prompts.")
        var questions: [String]

        @Guide(description: "Ordered list of concise answers matching each question.")
        var answers: [String]
    }

    func call(arguments: Arguments) async throws -> String {
        try await context.executeAction(
            .createFlashcardsPDF(
                title: arguments.title,
                questions: arguments.questions,
                answers: arguments.answers
            )
        )
    }
}

// 7j. Clean Vector Resume / Bio / One-Pager Profile PDF Generator Tool (Standalone or Chained)
private nonisolated struct StudioResumeProfileTool: Tool {
    let name = "createResumeProfilePDF"
    let description = "Generates a styled A4 vector resume, bio, or one-pager profile PDF with dark header band, headline, contact bar, summary, and structured sections (works standalone or chained after reading notes/PDF/voice memo)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Full name or project/brand title.")
        var fullName: String

        @Guide(description: "Optional role headline or tagline.")
        var headline: String?

        @Guide(description: "Optional single contact info line (email · phone · website · city).")
        var contactLine: String?

        @Guide(description: "Optional 2-3 sentence executive summary.")
        var summary: String?

        @Guide(description: "Ordered list of section titles (e.g. Experience, Skills, Education).")
        var sectionTitles: [String]

        @Guide(description: "Ordered list of section bodies matching each title.")
        var sectionBodies: [String]
    }

    func call(arguments: Arguments) async throws -> String {
        try await context.executeAction(
            .createResumeProfilePDF(
                fullName: arguments.fullName,
                headline: arguments.headline,
                contactLine: arguments.contactLine,
                summary: arguments.summary,
                sectionTitles: arguments.sectionTitles,
                sectionBodies: arguments.sectionBodies
            )
        )
    }
}

// 7k. Instagram / LinkedIn 4:5 Social Carousel PNG Slide Creator Tool (Standalone or Chained)
private nonisolated struct StudioSocialCarouselTool: Tool {
    let name = "createSocialCarousel"
    let description = "Designs a set of 2 to 10 crisp 4:5 (1080x1350) Instagram/LinkedIn/Threads carousel slide PNGs with page numbers, bold headlines, and body copy (works standalone or chained after summarizing a PDF, article, or recording)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Ordered list of 2 to 10 concise slide headlines.")
        var slideHeadlines: [String]

        @Guide(description: "Ordered list of concise body copy matching each slide headline.")
        var slideBodies: [String]

        @Guide(description: "Visual gradient theme.", .anyOf(["midnight", "sunset", "ocean", "emerald", "minimalLight"]))
        var theme: String?
    }

    func call(arguments: Arguments) async throws -> String {
        try await context.executeAction(
            .createSocialCarouselPNGs(
                slideHeadlines: arguments.slideHeadlines,
                slideBodies: arguments.slideBodies,
                theme: arguments.theme ?? "midnight"
            )
        )
    }
}

// 7l. Printable A4 Landscape Vector Certificate / Award PDF Generator Tool
private nonisolated struct StudioCertificateTool: Tool {
    let name = "createCertificatePDF"
    let description = "Generates a printable A4 landscape vector Certificate of Achievement / Completion / Appreciation Award PDF with ornamental double gold border, recipient name, description, issuer, and date."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Full name of the award or certificate recipient.")
        var recipientName: String

        @Guide(description: "Certificate headline (e.g. Certificate of Completion, Appreciation Award, 수료증).")
        var awardTitle: String

        @Guide(description: "Optional description of the course, achievement, or reason for the award.")
        var descriptionText: String?

        @Guide(description: "Optional issuing organization or presenter name.")
        var issuer: String?

        @Guide(description: "Optional date string (defaults to today).")
        var dateText: String?
    }

    func call(arguments: Arguments) async throws -> String {
        try await context.executeAction(
            .createCertificateAwardPDF(
                recipientName: arguments.recipientName,
                awardTitle: arguments.awardTitle,
                descriptionText: arguments.descriptionText,
                issuer: arguments.issuer,
                dateText: arguments.dateText
            )
        )
    }
}

// 7m. Visual Roadmap / Timeline Infographic PNG Generator Tool (Standalone or Chained)
private nonisolated struct StudioTimelineTool: Tool {
    let name = "createTimelineInfographic"
    let description = "Renders a crisp 1600x1000 horizontal visual roadmap/timeline infographic PNG with 2 to 6 dated milestones (works standalone or chained after extracting key milestones from a PDF, note, or meeting recording)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Roadmap or timeline headline shown at the top.")
        var title: String

        @Guide(description: "Ordered list of 2 to 6 milestone dates or phases (e.g. Q1 2026, Week 1, Step 1).")
        var dates: [String]

        @Guide(description: "Ordered list of concise milestone descriptions matching each date.")
        var events: [String]

        @Guide(description: "Visual theme.", .anyOf(["midnight", "minimalLight"]))
        var theme: String?
    }

    func call(arguments: Arguments) async throws -> String {
        try await context.executeAction(
            .createTimelineInfographic(
                title: arguments.title,
                dates: arguments.dates,
                events: arguments.events,
                theme: arguments.theme ?? "midnight"
            )
        )
    }
}

// 7n. Visual Side-by-Side Comparison Matrix PNG Generator Tool (Standalone or Chained)
private nonisolated struct StudioComparisonMatrixTool: Tool {
    let name = "createComparisonMatrix"
    let description = "Renders a crisp 1600x1000 visual side-by-side comparison table PNG comparing 2 to 4 products, plans, or options across up to 6 criteria (works standalone or chained after reading PDFs, notes, or CSVs)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Comparison matrix headline shown at the top.")
        var title: String

        @Guide(description: "2 to 4 option or product names shown as column header badges.")
        var optionNames: [String]

        @Guide(description: "Up to 6 comparison criteria shown in the left column (e.g. Price, Battery, Weight).")
        var criteria: [String]

        @Guide(description: "One pipe-separated string per criterion matching optionNames order (e.g. '$999 | $1299 | $1599').")
        var rows: [String]

        @Guide(description: "Visual theme.", .anyOf(["midnight", "minimalLight"]))
        var theme: String?
    }

    func call(arguments: Arguments) async throws -> String {
        try await context.executeAction(
            .createComparisonMatrix(
                title: arguments.title,
                optionNames: arguments.optionNames,
                criteria: arguments.criteria,
                rows: arguments.rows,
                theme: arguments.theme ?? "midnight"
            )
        )
    }
}

// 7o. Editorial Social Quote Card PNG Generator Tool (Standalone or Chained)
private nonisolated struct StudioQuoteCardTool: Tool {
    let name = "createQuoteCard"
    let description = "Designs a refined editorial social quote card PNG (1:1, 4:5, or 9:16) with oversized quotation mark, centered quote typography, and author attribution (works standalone or chained after extracting a standout quote from a PDF, book, podcast, or interview audio)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "The exact quote or highlight sentence to display prominently.")
        var quote: String

        @Guide(description: "Optional author, speaker, or source attribution.")
        var author: String?

        @Guide(description: "Target social aspect ratio.", .anyOf(["1:1", "4:5", "9:16"]))
        var aspectRatio: String?

        @Guide(description: "Visual theme.", .anyOf(["midnight", "sunset", "ocean", "emerald", "minimalLight"]))
        var theme: String?
    }

    func call(arguments: Arguments) async throws -> String {
        try await context.executeAction(
            .createQuoteCardPNG(
                quote: arguments.quote,
                author: arguments.author,
                aspectRatio: arguments.aspectRatio ?? "1:1",
                theme: arguments.theme ?? "midnight"
            )
        )
    }
}

// 7p. Visual Radial Mind Map Diagram PNG Generator Tool (Standalone or Chained)
private nonisolated struct StudioMindMapTool: Tool {
    let name = "createMindMap"
    let description = "Renders a crisp 1600x1000 radial visual mind map PNG with a central topic hub and 2 to 8 color-coded curved branches (format each branch as 'Heading: brief sub-points'; works standalone or chained after reading a PDF, recording, or note)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Central topic shown inside the main hub node.")
        var centralTopic: String

        @Guide(description: "2 to 8 branch strings formatted as 'Branch Title: brief sub-points'.")
        var branches: [String]

        @Guide(description: "Visual theme.", .anyOf(["midnight", "minimalLight"]))
        var theme: String?
    }

    func call(arguments: Arguments) async throws -> String {
        try await context.executeAction(
            .createMindMapDiagram(
                centralTopic: arguments.centralTopic,
                branches: arguments.branches,
                theme: arguments.theme ?? "midnight"
            )
        )
    }
}

// 8. ZIP Archive, Extract & Inspect Tool
private nonisolated struct StudioArchiveTool: Tool {
    let name = "bundleFilesAsZIP"
    let description = "Create a downloadable ZIP archive from workspace/generated files (createZIP), extract all files from an attached .zip archive (extractZIP), or list file names and sizes inside a .zip without extracting (inspectZIP)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Archive operation.", .anyOf(["createZIP", "extractZIP", "inspectZIP"]))
        var operation: String?

        @Guide(description: "For createZIP: optional archive filename without extension (e.g. PhotosBundle).")
        var archiveName: String?
    }

    func call(arguments: Arguments) async throws -> String {
        if arguments.operation == "extractZIP" {
            return try await context.executeAction(.extractZIPArchive)
        }
        if arguments.operation == "inspectZIP" {
            return try await context.executeAction(.inspectZIPContents)
        }
        return try await context.executeAction(.createZIPArchive(archiveName: arguments.archiveName))
    }
}

// 8b. Batch Smart File Renamer Tool
private nonisolated struct StudioBatchRenameTool: Tool {
    let name = "renameFiles"
    let description = "Cleanly batch-rename all attached or generated files with a sequential prefix, optional suffix, starting number, or lowercase-hyphen slug (preserving file extensions)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Optional filename prefix (e.g. Project_2026, Receipt, Photo).")
        var prefix: String?

        @Guide(description: "Optional filename suffix (e.g. final, v2).")
        var suffix: String?

        @Guide(description: "Starting sequence number (default 1).")
        var startNumber: Int?

        @Guide(description: "True to convert filenames to lowercase hyphenated slugs (e.g. my-photo-01.jpg).")
        var lowercaseSlug: Bool?
    }

    func call(arguments: Arguments) async throws -> String {
        try await context.executeAction(
            .batchRenameFiles(
                prefix: arguments.prefix,
                suffix: arguments.suffix,
                startNumber: arguments.startNumber ?? 1,
                lowercaseSlug: arguments.lowercaseSlug ?? false
            )
        )
    }
}

// 9. Apple Intelligence Text Reasoning & Export Tool (Markdown / TXT / PDF / HTML / SRT / JSON / CSV)
private nonisolated struct StudioTextIntelligenceTool: Tool {
    let name = "deliverTextResult"
    let description = "Present AI-generated text (summary, translation, meeting notes, action items, Instagram captions/hashtags, alt-text, rewrite, or Q&A answer) in the Studio result card, optionally saving it as a downloadable Markdown (.md), plain text (.txt), paginated PDF report (.pdf), responsive dark/light HTML webpage (.html), SRT, JSON, or CSV file."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Short title for the result badge and saved file (e.g. Summary, Korean Translation, Meeting Notes).")
        var title: String

        @Guide(description: "The complete AI-generated text to present to the user.")
        var content: String

        @Guide(description: "True if the user wants the generated text saved as a downloadable file, PDF report, or HTML webpage.")
        var saveAsFile: Bool?

        @Guide(description: "File extension when saveAsFile is true.", .anyOf(["md", "txt", "pdf", "html", "srt", "json", "csv"]))
        var fileExtension: String?
    }

    func call(arguments: Arguments) async throws -> String {
        try await context.recordTextIntelligence(
            title: arguments.title,
            content: arguments.content,
            saveAsFile: arguments.saveAsFile ?? false,
            fileExtension: arguments.fileExtension ?? "md"
        )
    }
}

// 9b. Gradient Typography Poster Card PNG & Intro Title Video MP4 Creator Tool
private nonisolated struct StudioPosterCreatorTool: Tool {
    let name = "createPosterCard"
    let description = "Creates a crisp gradient typography poster/cover PNG OR a faded 1080p intro/announcement MP4 video (automatically muxing attached audio if present; works with or without attached files)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Main headline text to display prominently.")
        var title: String

        @Guide(description: "Optional smaller subtitle or caption below the headline.")
        var subtitle: String?

        @Guide(description: "Target aspect ratio.", .anyOf(["1:1", "16:9", "9:16", "4:5"]))
        var aspectRatio: String?

        @Guide(description: "Visual gradient theme.", .anyOf(["sunset", "ocean", "midnight", "emerald", "minimalLight"]))
        var theme: String?

        @Guide(description: "True to render as an MP4 intro/announcement video with smooth fade-in/out instead of a static PNG.")
        var outputAsVideo: Bool?

        @Guide(description: "For outputAsVideo=true: video duration in seconds (1.5 to 20.0, default 5.0).")
        var durationSeconds: Double?
    }

    func call(arguments: Arguments) async throws -> String {
        if arguments.outputAsVideo == true {
            return try await context.executeAction(
                .createIntroTitleVideo(
                    title: arguments.title,
                    subtitle: arguments.subtitle,
                    aspectRatio: arguments.aspectRatio ?? "16:9",
                    theme: arguments.theme ?? "sunset",
                    durationSeconds: arguments.durationSeconds ?? 5.0
                )
            )
        }
        return try await context.executeAction(
            .createGradientPoster(
                title: arguments.title,
                subtitle: arguments.subtitle,
                aspectRatio: arguments.aspectRatio ?? "1:1",
                theme: arguments.theme ?? "sunset"
            )
        )
    }
}

// 9c. On-Device Spoken Voiceover / Audiobook TTS Generator Tool
private nonisolated struct StudioVoiceoverTTSTool: Tool {
    let name = "generateVoiceoverAudio"
    let description = "Synthesizes natural on-device spoken voiceover or audiobook narration M4A audio from any text, summary, translation, or script (can be chained with video muxing or used standalone)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Exact text script to synthesize into spoken audio.")
        var text: String

        @Guide(description: "Optional BCP-47 language code (e.g. ko-KR, en-US, ja-JP).")
        var languageCode: String?
    }

    func call(arguments: Arguments) async throws -> String {
        try await context.executeAction(
            .synthesizeSpeechAudio(text: arguments.text, languageCode: arguments.languageCode)
        )
    }
}

// 9d. High-Resolution Data Bar & Pie/Donut Chart PNG Generator Tool
private nonisolated struct StudioDataChartTool: Tool {
    let name = "createDataChart"
    let description = "Renders a crisp, high-resolution vertical bar chart, horizontal bar chart, donut/pie chart with legend, or smooth trend line/area chart PNG from labels and numeric values (works standalone or chained after reading a CSV, JSON, or PDF file)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Chart title displayed at the top.")
        var title: String

        @Guide(description: "Category or time-series labels for each bar, slice, or point (2 to 20 items).")
        var labels: [String]

        @Guide(description: "Numeric values matching each label in order.")
        var values: [Double]

        @Guide(description: "Chart style: bar (vertical), horizontalBar, pie (donut/pie with legend), or line (trend line + area).", .anyOf(["bar", "horizontalBar", "pie", "line"]))
        var chartType: String?

        @Guide(description: "Legacy flag: true for horizontal bar chart.")
        var horizontal: Bool?
    }

    func call(arguments: Arguments) async throws -> String {
        let style = arguments.chartType?.lowercased()
        if style == "pie" {
            return try await context.executeAction(
                .generatePieChart(title: arguments.title, labels: arguments.labels, values: arguments.values)
            )
        }
        if style == "line" {
            return try await context.executeAction(
                .generateLineChart(title: arguments.title, labels: arguments.labels, values: arguments.values)
            )
        }
        let isHorizontal = style == "horizontalbar" || (arguments.horizontal ?? false)
        return try await context.executeAction(
            .generateDataChart(
                title: arguments.title,
                labels: arguments.labels,
                values: arguments.values,
                horizontal: isHorizontal
            )
        )
    }
}

// 10. Media Inspection, Comparison & SHA-256 Checksum Tool
private nonisolated struct StudioMediaInspectTool: Tool {
    let name = "inspectOrCompareMedia"
    let description = "Inspect codecs, resolution, HDR, duration, and total file size without converting; compare 2 attached media files side-by-side; check format conversion compatibility; or compute SHA-256 cryptographic checksums and detect identical duplicates (computeChecksums)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Inspection operation.", .anyOf([
            "inspectBatch", "compareFiles", "checkCompatibility", "computeChecksums"
        ]))
        var operation: String

        @Guide(description: "For checkCompatibility: target format extension (e.g. mp4, webp, flac).")
        var targetFormat: String?
    }

    func call(arguments: Arguments) async throws -> String {
        let action: StudioResolvedAction
        switch arguments.operation {
        case "compareFiles":
            action = .compareFiles
        case "checkCompatibility":
            action = .checkCompatibility(targetFormat: arguments.targetFormat ?? "mp4")
        case "computeChecksums":
            action = .computeFileChecksums
        default:
            action = .inspectBatch
        }
        return try await context.executeAction(action)
    }
}

// 11. General Conversion & Presets Tool
private nonisolated struct StudioMediaConvertTool: Tool {
    let name = "convertMedia"
    let description = "Convert attached media files using Smart Convert, apply a named use-case preset (Discord, YouTube, Apple HEVC, WebP, Podcast, Lossless), or convert a mixed batch of videos, images, and audio together."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Conversion operation.", .anyOf([
            "smartConvert", "applyPreset", "convertMixedBatch"
        ]))
        var operation: String

        @Guide(description: "For applyPreset: preset identifier.", .anyOf([
            "discordCompact", "youtubeHighQuality", "appleHEVC", "smoothGIF",
            "webImageWebP", "transparentPNG", "podcastVoice", "losslessAudio"
        ]))
        var preset: String?

        @Guide(description: "For convertMixedBatch: target video format (mp4, mov, mkv).")
        var videoFormat: String?

        @Guide(description: "For convertMixedBatch: target image format (webp, png, jpeg, heic, avif).")
        var imageFormat: String?

        @Guide(description: "For convertMixedBatch: target audio format (m4a, mp3, flac, wav, opus).")
        var audioFormat: String?
    }

    func call(arguments: Arguments) async throws -> String {
        let action: StudioResolvedAction
        switch arguments.operation {
        case "applyPreset":
            let preset = ConversionUseCasePreset(rawValue: arguments.preset ?? "") ?? .discordCompact
            action = .applyPreset(preset: preset)
        case "convertMixedBatch":
            let vFmt = VideoOutputFormatChoice(rawValue: arguments.videoFormat?.lowercased() ?? "") ?? .mp4
            let iFmt = ImageOutputFormatChoice(rawValue: arguments.imageFormat?.lowercased() ?? "") ?? .webp
            let aFmt = AudioOutputFormatChoice(rawValue: arguments.audioFormat?.lowercased() ?? "") ?? .m4a
            action = .convertMixedBatch(videoFormat: vFmt, imageFormat: iFmt, audioFormat: aFmt)
        default:
            action = .smartConvert
        }
        return try await context.executeAction(action)
    }
}

// MARK: - Shared Agent Parsing Helpers

private enum StudioAgentParsing {
    nonisolated static func resolution(from raw: String?) -> MediaResolutionChoice? {
        guard let raw = raw?.lowercased() else { return nil }
        if raw.contains("4k") || raw.contains("2160") { return .uhd4K }
        if raw.contains("1440") { return .qhd1440p }
        if raw.contains("1080") { return .fhd1080p }
        if raw.contains("720") { return .hd720p }
        if raw.contains("480") { return .sd480p }
        return nil
    }

    nonisolated static func nearestVideoSpeed(_ value: Double) -> VideoPlaybackSpeedChoice {
        VideoPlaybackSpeedChoice.allCases.min(by: { abs($0.multiplier - value) < abs($1.multiplier - value) }) ?? .x2_0
    }
}

// MARK: - On-Device Apple Intelligence Dynamic Follow-Up Prompt Generator

@Generable(description: "Three concise, practical natural-language follow-up prompts tailored to the completed Studio task.")
private struct GenerableStudioFollowUps {
    @Guide(description: "2 or 3 short natural-language follow-up commands in the exact same language as the user's original prompt.")
    var prompts: [String]
}

extension StudioAgentRunner {
    /// Uses on-device Apple Intelligence (`FoundationModels`) to generate 2–3 natural-language
    /// follow-up prompts in the exact same language as the user's request, tailored to the
    /// result just produced.
    nonisolated static func suggestFollowUpPrompts(
        originalPrompt: String,
        result: StudioExecutionResult
    ) async -> [String] {
        guard case .available = SystemLanguageModel.default.availability else { return [] }
        let fileList = result.outputFiles.prefix(4).map(\.filename).joined(separator: ", ")
        let hasText = (result.textOutput?.isEmpty == false)
        let instructions = """
        You suggest 2 or 3 concise, immediately actionable natural-language follow-up commands for MyConverter Studio.
        Rules:
        - Write every suggestion in the EXACT same language as the user's original prompt (Korean if Korean, English if English).
        - Keep each suggestion to one short natural sentence (under 50 characters if Korean, under 10 words if English), with no icons, bullets, or numbering.
        - Suggest only real Studio capabilities (summarize, translate, save as Markdown/SRT, compress, watermark, blur faces, reframe 9:16, extract color palette, combine into PDF, bundle as ZIP, create slideshow/collage/QR code).
        """
        let contextPrompt = """
        Original user request: "\(originalPrompt)"
        Completed action: \(result.actionLabel)
        Summary: \(result.summary)
        Output files: \(fileList.isEmpty ? "none" : fileList)
        Has text output: \(hasText)
        """
        guard let response = try? await LanguageModelSession(instructions: instructions).respond(
            to: contextPrompt,
            generating: GenerableStudioFollowUps.self,
            options: GenerationOptions(samplingMode: .greedy)
        ) else {
            return []
        }
        return response.content.prompts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .prefix(3)
            .map { $0 }
    }

    /// Uses on-device Apple Intelligence (`FoundationModels`) to dynamically recommend 4
    /// tailored, creative natural-language Studio workflows for the exact files attached.
    nonisolated static func suggestInitialPrompts(
        filenames: [String],
        hasVideos: Bool,
        hasImages: Bool,
        hasAudio: Bool,
        hasPDFs: Bool,
        hasTextDocuments: Bool
    ) async -> [String] {
        guard !filenames.isEmpty, case .available = SystemLanguageModel.default.availability else { return [] }
        let preferredLang = Locale.preferredLanguages.first ?? "en"
        let sampleNames = filenames.prefix(6).joined(separator: ", ")
        let instructions = """
        You suggest 4 concise, high-value natural-language workflow commands for MyConverter Studio based on the user's attached files.
        Rules:
        - Write every suggestion in the user's preferred locale language (\(preferredLang)).
        - Keep each suggestion to one natural sentence (under 50 characters if Korean, under 10 words if English), with NO icons, bullets, or numbering.
        - Tailor suggestions to the exact filenames and file types attached, including smart multi-step Apple Intelligence workflows (e.g., transcribe + summarize as PDF, remove background + solid color, reframe 9:16 + compress, screenshot mockup frame, app icon set, PDF encrypt/watermark/summarize, M4R ringtone).
        """
        let prompt = """
        Attached files (\(filenames.count)): \(sampleNames)
        Types: videos=\(hasVideos), images=\(hasImages), audio=\(hasAudio), pdfs=\(hasPDFs), textDocs=\(hasTextDocuments)
        """
        guard let response = try? await LanguageModelSession(instructions: instructions).respond(
            to: prompt,
            generating: GenerableStudioFollowUps.self,
            options: GenerationOptions(samplingMode: .greedy)
        ) else {
            return []
        }
        return response.content.prompts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .prefix(4)
            .map { $0 }
    }
}

#endif
