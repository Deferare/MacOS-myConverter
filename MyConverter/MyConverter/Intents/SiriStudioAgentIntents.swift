import AppIntents
import Foundation
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

// MARK: - 1. Universal Siri & Shortcuts Studio Agent Intent

/// Exposes MyConverter Studio's full on-device Apple Intelligence (`FoundationModels` Tool-Calling)
/// autonomous agent directly to Siri, Shortcuts, Spotlight, and Action Button.
struct RunStudioAgentIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Run MyConverter Studio Task"
    static let description = IntentDescription(
        "Runs any natural-language media, PDF, image, video, audio, or text workflow using MyConverter Studio's on-device Apple Intelligence autonomous agent (supports multi-step chaining, Vision AI, SpeechAnalyzer, PDF tools, custom FFmpeg pipelines, QR codes, ZIP archiving, and AI summaries/translations).",
        categoryName: "Studio AI",
        searchKeywords: [
            "studio", "ai", "apple intelligence", "agent", "natural language", "siri",
            "pdf", "summarize", "translate", "ocr", "transcribe", "subtitles", "blur faces",
            "remove background", "reframe", "collage", "slideshow", "watermark", "qr", "zip", "ffmpeg"
        ]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Files",
        description: "Optional media, PDF, or text files to process in Studio. Leave empty for file-free tasks like generating a QR code, designing a poster card, or creating an AI Markdown/PDF document.",
        supportedContentTypes: [
            .movie, .video, .audiovisualContent, .image, .audio, .pdf,
            .plainText, .json, .commaSeparatedText, .zip, .item
        ]
    )
    var inputFiles: [IntentFile]?

    @Parameter(
        title: "Instruction",
        description: "Natural-language description of what Studio should do (e.g. 'Remove background and combine into a PDF', 'Summarize this PDF as a PDF report', 'Generate a QR code for https://apple.com', or 'Create a 1:1 sunset poster card')."
    )
    var request: String

    static var parameterSummary: some ParameterSummary {
        Summary("Run Studio on \(\.$inputFiles) with \(\.$request)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 5
        progress.localizedDescription = String(localized: "Planning Studio workflow…")
        let intentProgress = progress
        let outcome = try await Self.execute(
            inputFiles: inputFiles,
            request: request,
            onProgress: { message in
                Task { @MainActor in
                    intentProgress.localizedDescription = message
                    if intentProgress.completedUnitCount < 85 {
                        intentProgress.completedUnitCount += 15
                    }
                }
            }
        )
        progress.completedUnitCount = 100
        return .result(
            value: outcome.files,
            dialog: IntentDialog(stringLiteral: outcome.dialog)
        )
    }

    static func execute(
        inputFiles: [IntentFile]?,
        request: String,
        onProgress: (@Sendable (String) -> Void)? = nil
    ) async throws -> (files: [IntentFile], dialog: String) {
        let trimmed = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return ([], "Tell MyConverter Studio what you want to do.")
        }

        let files = inputFiles ?? []
        let hasVideos = files.contains { StudioWorkspaceModel.isVideoFile($0) }
        let hasImages = files.contains { StudioWorkspaceModel.isImageFile($0) }
        let hasAudio = files.contains { StudioWorkspaceModel.isAudioFile($0) }
        let hasPDFs = files.contains { StudioWorkspaceModel.isPDFFile($0) }
        let hasTextDocs = files.contains { StudioWorkspaceModel.isTextDocumentFile($0) }
        let hasZIPs = files.contains { StudioWorkspaceModel.isZIPFile($0) }

        let result: StudioExecutionResult
        if let agentResult = try await StudioAgentRunner.run(
            prompt: trimmed,
            files: files,
            hasVideos: hasVideos,
            hasImages: hasImages,
            hasAudio: hasAudio,
            hasPDFs: hasPDFs,
            hasTextDocuments: hasTextDocs,
            onProgress: { message in
                onProgress?(message)
            }
        ) {
            result = agentResult
        } else if !files.isEmpty {
            // Multi-step deterministic fallback when Apple Intelligence is unavailable on the device
            let actions = StudioNaturalLanguageRouter.routePipeline(
                prompt: trimmed,
                fileCount: files.count,
                hasVideos: hasVideos,
                hasImages: hasImages,
                hasAudio: hasAudio,
                hasPDFs: hasPDFs,
                hasZIPs: hasZIPs
            )
            var currentFiles = files
            var finalStepResult: StudioExecutionResult?
            for (idx, action) in actions.enumerated() {
                try Task.checkCancellation()
                onProgress?(action.progressLabel)
                let stepResult = try await StudioWorkspaceModel.execute(
                    action: action,
                    files: currentFiles,
                    originalPrompt: trimmed
                )
                finalStepResult = stepResult
                if idx + 1 < actions.count, !stepResult.outputFiles.isEmpty {
                    currentFiles = stepResult.outputFiles.map { out in
                        let ext = out.url.pathExtension
                        let type = UTType(filenameExtension: ext) ?? .item
                        return IntentFile(fileURL: out.url, filename: out.filename, type: type)
                    }
                }
            }
            guard let finalStepResult else {
                return ([], "Could not complete the requested Studio action.")
            }
            result = finalStepResult
        } else if let fileFreeAction = StudioNaturalLanguageRouter.routeFileFreeFallback(prompt: trimmed) {
            onProgress?(fileFreeAction.progressLabel)
            result = try await StudioWorkspaceModel.execute(
                action: fileFreeAction,
                files: [],
                originalPrompt: trimmed
            )
        } else {
            return ([], "Apple Intelligence is unavailable on this device. Attach a file to run on-device media tasks.")
        }

        let outputIntentFiles: [IntentFile] = result.outputFiles.map { out in
            let ext = out.url.pathExtension
            let type = UTType(filenameExtension: ext) ?? .item
            return IntentFile(fileURL: out.url, filename: out.filename, type: type)
        }

        let spokenText: String
        if let text = result.textOutput, !text.isEmpty, outputIntentFiles.isEmpty {
            let preview = text.count > 260 ? String(text.prefix(260)) + "…" : text
            spokenText = "\(result.summary)\n\n\(preview)"
        } else {
            spokenText = result.summary
        }

        return (outputIntentFiles, spokenText)
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension RunStudioAgentIntent: CancellableIntent {}

@available(iOS 27.0, macOS 27.0, *)
extension RunStudioAgentIntent: LongRunningIntent {}

// MARK: - 2. Siri Live In-App Studio Workspace Command Intent

/// Allows Siri to run any natural-language instruction directly against the files
/// currently attached in the open MyConverter Studio tab.
struct RunStudioOnActiveWorkspaceIntent: AppIntent {
    static let title: LocalizedStringResource = "Run Command in Open Studio"
    static let description = IntentDescription(
        "Runs a natural-language Apple Intelligence instruction directly on the files currently attached in the open MyConverter Studio workspace.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "workspace", "siri", "run", "command", "current files", "apple intelligence"]
    )
    static let openAppWhenRun: Bool = true

    @Parameter(
        title: "Instruction",
        description: "What to do with the files currently loaded in Studio."
    )
    var request: String

    static var parameterSummary: some ParameterSummary {
        Summary("In MyConverter Studio, run \(\.$request)")
    }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let trimmed = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .result(dialog: IntentDialog("Tell Studio what you would like to do."))
        }

        ActiveConverterSessionRegistry.shared.requestTabSelection(.studio)

        guard let studio = ActiveConverterSessionRegistry.shared.activeSession?.viewModel.studioModel else {
            return .result(dialog: IntentDialog("Opened MyConverter Studio. Attach files to get started."))
        }
        guard !studio.isRunning else {
            return .result(dialog: IntentDialog("MyConverter Studio is already running another task. Wait for it to finish or cancel it first."))
        }
        guard !studio.attachedURLs.isEmpty || SmartPresetAssistant.availability == .available else {
            studio.promptText = trimmed
            return .result(dialog: IntentDialog("Studio is ready, but no files are attached yet. Drop or add files to run your request."))
        }

        studio.promptText = trimmed
        studio.runPrompt()
        return .result(dialog: IntentDialog("Running your request in MyConverter Studio now."))
    }
}

// MARK: - 3. Siri & Shortcuts Latest Studio Result Reader Intent

/// Retrieves the most recent Studio output files and AI text summary from the active
/// MyConverter workspace so Siri or Shortcuts can share, save, or speak them without re-running.
struct GetLatestStudioResultIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Latest Studio Result"
    static let description = IntentDescription(
        "Returns the most recently generated files and Apple Intelligence summary from the active MyConverter Studio workspace.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "latest", "result", "output", "files", "summary", "siri"]
    )
    static let openAppWhenRun: Bool = false

    static var parameterSummary: some ParameterSummary {
        Summary("Get latest MyConverter Studio result")
    }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog {
        guard let result = ActiveConverterSessionRegistry.shared.activeSession?.viewModel.studioModel.latestResult else {
            return .result(
                value: [],
                dialog: IntentDialog("There is no completed Studio result yet.")
            )
        }

        let files: [IntentFile] = result.outputFiles.map { out in
            let ext = out.url.pathExtension
            let type = UTType(filenameExtension: ext) ?? .item
            return IntentFile(fileURL: out.url, filename: out.filename, type: type)
        }

        let spoken: String
        if let text = result.textOutput, !text.isEmpty, files.isEmpty {
            let preview = text.count > 260 ? String(text.prefix(260)) + "…" : text
            spoken = "\(result.summary)\n\n\(preview)"
        } else {
            spoken = result.summary
        }

        return .result(
            value: files,
            dialog: IntentDialog(stringLiteral: spoken)
        )
    }
}

// MARK: - 4. Siri & Shortcuts Attach Files to Open Studio (With Optional Auto-Run)

/// Imports files straight into the live MyConverter Studio workspace and optionally starts
/// an Apple Intelligence natural-language workflow immediately on screen.
struct AttachFilesToStudioIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Files in MyConverter Studio"
    static let description = IntentDescription(
        "Attaches one or more files directly into the MyConverter Studio tab and optionally runs a natural-language Apple Intelligence instruction immediately.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "open", "attach", "import", "siri", "apple intelligence"]
    )
    static let openAppWhenRun: Bool = true

    @Parameter(
        title: "Files",
        description: "Files to load into the live Studio workspace.",
        supportedContentTypes: [
            .movie, .video, .audiovisualContent, .image, .audio, .pdf,
            .plainText, .json, .commaSeparatedText, .item
        ]
    )
    var inputFiles: [IntentFile]

    @Parameter(
        title: "Optional Instruction",
        description: "Optional natural-language task to run immediately once the files are loaded in Studio."
    )
    var request: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Open \(\.$inputFiles) in MyConverter Studio") {
            \.$request
        }
    }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        ActiveConverterSessionRegistry.shared.requestTabSelection(.studio)
        guard let studio = ActiveConverterSessionRegistry.shared.activeSession?.viewModel.studioModel else {
            return .result(dialog: IntentDialog("Opened MyConverter Studio."))
        }

        let stagingDir = URL.temporaryDirectory.appending(path: "StudioSiriImports", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true, attributes: nil)

        var resolvedURLs: [URL] = []
        for file in inputFiles {
            if let existingURL = file.fileURL {
                resolvedURLs.append(existingURL)
            } else {
                let ext = URL(filePath: file.filename).pathExtension.isEmpty
                    ? (file.type?.preferredFilenameExtension ?? "dat")
                    : URL(filePath: file.filename).pathExtension
                let stem = URL(filePath: file.filename).deletingPathExtension().lastPathComponent
                let safeStem = stem.isEmpty ? "Imported" : stem
                let dest = stagingDir.appending(
                    path: "\(safeStem)_\(UUID().uuidString.prefix(5)).\(ext)",
                    directoryHint: .notDirectory
                )
                if (try? file.data.write(to: dest, options: .atomic)) != nil {
                    resolvedURLs.append(dest)
                }
            }
        }

        if !resolvedURLs.isEmpty {
            studio.addFiles(resolvedURLs)
        }

        let trimmed = request?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmed.isEmpty {
            guard !studio.isRunning else {
                return .result(dialog: IntentDialog("Loaded \(resolvedURLs.count) file(s) into Studio, but another task is currently running."))
            }
            studio.promptText = trimmed
            studio.runPrompt()
            return .result(dialog: IntentDialog("Loaded \(resolvedURLs.count) file(s) into Studio and started your request."))
        }

        return .result(dialog: IntentDialog("Loaded \(resolvedURLs.count) file(s) into MyConverter Studio."))
    }
}

// MARK: - 5. Siri & Shortcuts Apple Intelligence Workflow Recommender Intent

/// Inspects attached files and uses on-device Apple Intelligence to recommend 3–4 tailored
/// natural-language Studio workflows for Siri or Shortcuts.
struct SuggestStudioWorkflowsIntent: AppIntent {
    static let title: LocalizedStringResource = "Suggest Studio Workflows for Files"
    static let description = IntentDescription(
        "Uses on-device Apple Intelligence to suggest the most useful MyConverter Studio workflows for the provided files.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "suggest", "recommend", "ideas", "apple intelligence", "siri"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Files",
        description: "Files to analyze for Studio workflow recommendations.",
        supportedContentTypes: [
            .movie, .video, .audiovisualContent, .image, .audio, .pdf,
            .plainText, .json, .commaSeparatedText, .item
        ]
    )
    var inputFiles: [IntentFile]

    static var parameterSummary: some ParameterSummary {
        Summary("Suggest Studio workflows for \(\.$inputFiles)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<[String]> & ProvidesDialog {
        guard !inputFiles.isEmpty else {
            return .result(
                value: [],
                dialog: IntentDialog("Attach one or more files to get Studio workflow suggestions.")
            )
        }

        let filenames = inputFiles.map(\.filename)
        let hasVideos = inputFiles.contains { StudioWorkspaceModel.isVideoFile($0) }
        let hasImages = inputFiles.contains { StudioWorkspaceModel.isImageFile($0) }
        let hasAudio = inputFiles.contains { StudioWorkspaceModel.isAudioFile($0) }
        let hasPDFs = inputFiles.contains { StudioWorkspaceModel.isPDFFile($0) }
        let hasTextDocs = inputFiles.contains { StudioWorkspaceModel.isTextDocumentFile($0) }

        let suggestions = await StudioAgentRunner.suggestInitialPrompts(
            filenames: filenames,
            hasVideos: hasVideos,
            hasImages: hasImages,
            hasAudio: hasAudio,
            hasPDFs: hasPDFs,
            hasTextDocuments: hasTextDocs
        )

        if suggestions.isEmpty {
            return .result(
                value: [],
                dialog: IntentDialog("You can convert, compress, extract text, or summarize these files in MyConverter Studio.")
            )
        }

        let spoken = suggestions.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        return .result(
            value: suggestions,
            dialog: IntentDialog(stringLiteral: spoken)
        )
    }
}

// MARK: - 6. Siri & Shortcuts Clear / Reset Active Studio Workspace Intent

/// Clears attached files, prompt text, and recent history in the active MyConverter Studio tab.
struct ClearStudioWorkspaceIntent: AppIntent {
    static let title: LocalizedStringResource = "Clear MyConverter Studio"
    static let description = IntentDescription(
        "Clears all attached files, prompt text, and results in the active MyConverter Studio workspace.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "clear", "reset", "empty", "workspace", "siri"]
    )
    static let openAppWhenRun: Bool = false

    static var parameterSummary: some ParameterSummary {
        Summary("Clear MyConverter Studio workspace")
    }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let studio = ActiveConverterSessionRegistry.shared.activeSession?.viewModel.studioModel else {
            return .result(dialog: IntentDialog("MyConverter Studio is not currently open."))
        }
        guard !studio.isRunning else {
            return .result(dialog: IntentDialog("Studio is currently running a task. Cancel it first before clearing."))
        }
        studio.clearFiles()
        return .result(dialog: IntentDialog("Cleared the MyConverter Studio workspace."))
    }
}

// MARK: - 7. Siri Hands-Free Voice Summary Intent (PDF / Audio / Video / Image / Text)

/// Extracts content from any file (PDF, OCR image, speech audio/video, or text document) and
/// speaks a concise 2–3 sentence Apple Intelligence summary optimized for Siri voice playback.
struct SpeakStudioSummaryIntent: AppIntent {
    static let title: LocalizedStringResource = "Summarize File with Studio Voice"
    static let description = IntentDescription(
        "Reads a PDF, screenshot, audio/video recording, or text file on-device and speaks a crisp Apple Intelligence summary through Siri.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "summarize", "read aloud", "siri", "voice", "pdf", "audio", "apple intelligence"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "File",
        description: "The PDF, image, audio, video, or text file to summarize.",
        supportedContentTypes: [
            .pdf, .image, .audio, .movie, .video, .audiovisualContent,
            .plainText, .json, .commaSeparatedText, .item
        ]
    )
    var inputFile: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("Summarize \(\.$inputFile) with MyConverter Studio")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let files = [inputFile]
        let hasVideos = StudioWorkspaceModel.isVideoFile(inputFile)
        let hasImages = StudioWorkspaceModel.isImageFile(inputFile)
        let hasAudio = StudioWorkspaceModel.isAudioFile(inputFile)
        let hasPDFs = StudioWorkspaceModel.isPDFFile(inputFile)
        let hasTextDocs = StudioWorkspaceModel.isTextDocumentFile(inputFile)

        let preferredLang = Locale.preferredLanguages.first ?? "en"
        let voicePrompt = "Extract the content of this file and deliver a clear, spoken-friendly 3-sentence summary in \(preferredLang) via deliverTextResult."

        if let result = try await StudioAgentRunner.run(
            prompt: voicePrompt,
            files: files,
            hasVideos: hasVideos,
            hasImages: hasImages,
            hasAudio: hasAudio,
            hasPDFs: hasPDFs,
            hasTextDocuments: hasTextDocs,
            onProgress: { _ in }
        ) {
            let answer = (result.textOutput?.isEmpty == false) ? result.textOutput! : result.summary
            return .result(value: answer, dialog: IntentDialog(stringLiteral: answer))
        }

        return .result(
            value: "",
            dialog: IntentDialog("Apple Intelligence is unavailable on this device to summarize this file.")
        )
    }
}

// MARK: - 8. Siri & Shortcuts Saved Studio Prompt Recipe Entity & Runner Intent

/// Exposes the user's pinned Studio natural-language prompt recipes as first-class Siri,
/// Shortcuts, and Spotlight entities so they can be chosen by name or voice.
struct StudioRecipeEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Studio Recipe")
    static let defaultQuery = StudioRecipeEntityQuery()

    let id: String
    let prompt: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(prompt)",
            subtitle: "Saved MyConverter Studio Recipe",
            image: .init(systemName: "sparkles")
        )
    }
}

struct StudioRecipeEntityQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [StudioRecipeEntity] {
        let all = allEntities()
        let wanted = Set(identifiers)
        return all.filter { wanted.contains($0.id) }
    }

    func entities(matching string: String) async throws -> [StudioRecipeEntity] {
        let query = string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let all = allEntities()
        guard !query.isEmpty else { return all }
        return all.filter { $0.prompt.lowercased().contains(query) }
    }

    func suggestedEntities() async throws -> [StudioRecipeEntity] {
        allEntities()
    }

    private func allEntities() -> [StudioRecipeEntity] {
        StudioWorkspaceModel.savedPinnedPrompts().map { prompt in
            StudioRecipeEntity(id: prompt, prompt: prompt)
        }
    }
}

/// Runs one of the user's pinned Studio natural-language prompt recipes on provided files
/// (or standalone without files) via Siri or Shortcuts.
struct RunSavedStudioRecipeIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Run Saved Studio Recipe"
    static let description = IntentDescription(
        "Runs a pinned natural-language workflow recipe saved in MyConverter Studio on the provided files.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "recipe", "saved", "pinned", "favorite", "workflow", "siri"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Recipe",
        description: "Choose a saved Studio recipe by name (defaults to your first pinned recipe if omitted)."
    )
    var recipe: StudioRecipeEntity?

    @Parameter(
        title: "Files",
        description: "Optional files to run the saved recipe on.",
        supportedContentTypes: [
            .movie, .video, .audiovisualContent, .image, .audio, .pdf,
            .plainText, .json, .commaSeparatedText, .zip, .item
        ]
    )
    var inputFiles: [IntentFile]?

    static var parameterSummary: some ParameterSummary {
        Summary("Run Studio recipe \(\.$recipe) on \(\.$inputFiles)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog {
        let recipePrompt: String
        if let selected = recipe?.prompt, !selected.isEmpty {
            recipePrompt = selected
        } else if let first = StudioWorkspaceModel.savedPinnedPrompts().first {
            recipePrompt = first
        } else {
            return .result(
                value: [],
                dialog: IntentDialog("You have no pinned Studio recipes yet. Tap the bookmark icon on any Studio result to save one.")
            )
        }

        progress.totalUnitCount = 100
        progress.completedUnitCount = 5
        let intentProgress = progress
        let outcome = try await RunStudioAgentIntent.execute(
            inputFiles: inputFiles,
            request: recipePrompt,
            onProgress: { message in
                Task { @MainActor in
                    intentProgress.localizedDescription = message
                    if intentProgress.completedUnitCount < 85 {
                        intentProgress.completedUnitCount += 15
                    }
                }
            }
        )
        progress.completedUnitCount = 100
        return .result(
            value: outcome.files,
            dialog: IntentDialog(stringLiteral: outcome.dialog)
        )
    }
}

// MARK: - 9. Siri File-Free Apple Intelligence Studio Assistant Intent

/// Dedicated Siri voice intent for file-free Studio requests (Q&A, codec/bitrate advice,
/// QR code generation, gradient poster cards, voiceover synthesis, or Markdown/PDF drafts).
struct AskStudioAssistantIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask MyConverter Studio"
    static let description = IntentDescription(
        "Asks MyConverter Studio's on-device Apple Intelligence assistant any question or runs a file-free creation task (QR codes, poster cards, bar charts, voiceovers, or Markdown/PDF documents).",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "ask", "assistant", "apple intelligence", "siri", "qr", "poster", "chart", "codec"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Request",
        description: "Any question or file-free creation instruction for MyConverter Studio."
    )
    var prompt: String

    static var parameterSummary: some ParameterSummary {
        Summary("Ask MyConverter Studio \(\.$prompt)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog {
        let outcome = try await RunStudioAgentIntent.execute(inputFiles: nil, request: prompt)
        return .result(
            value: outcome.files,
            dialog: IntentDialog(stringLiteral: outcome.dialog)
        )
    }
}

// MARK: - 10. Siri & Shortcuts Clipboard-Powered Studio Agent Intent

/// Reads the current system clipboard (copied files, screenshots/images, or text/URLs) and runs
/// MyConverter Studio's full on-device Apple Intelligence autonomous agent directly on it.
struct RunStudioOnClipboardIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Run Studio on Clipboard"
    static let description = IntentDescription(
        "Reads the current clipboard (copied file, screenshot/image, or text/URL) and executes any natural-language Apple Intelligence workflow in MyConverter Studio.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "clipboard", "paste", "screenshot", "siri", "apple intelligence", "summarize", "qr"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Instruction",
        description: "What MyConverter Studio should do with your clipboard content (e.g. 'Remove background', 'Summarize this', or 'Make a QR code')."
    )
    var request: String

    static var parameterSummary: some ParameterSummary {
        Summary("Run Studio on clipboard with \(\.$request)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog {
        let clipboardFiles = await Self.captureClipboardAsIntentFiles()
        guard !clipboardFiles.isEmpty else {
            return .result(
                value: [],
                dialog: IntentDialog("Your clipboard is empty. Copy a file, image, or text first, then run this Studio action.")
            )
        }

        progress.totalUnitCount = 100
        progress.completedUnitCount = 5
        let intentProgress = progress
        let outcome = try await RunStudioAgentIntent.execute(
            inputFiles: clipboardFiles,
            request: request,
            onProgress: { message in
                Task { @MainActor in
                    intentProgress.localizedDescription = message
                    if intentProgress.completedUnitCount < 85 {
                        intentProgress.completedUnitCount += 15
                    }
                }
            }
        )
        progress.completedUnitCount = 100
        return .result(
            value: outcome.files,
            dialog: IntentDialog(stringLiteral: outcome.dialog)
        )
    }

    @MainActor
    private static func captureClipboardAsIntentFiles() -> [IntentFile] {
        let clipDir = URL.temporaryDirectory.appending(path: "StudioSiriClipboard", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: clipDir, withIntermediateDirectories: true, attributes: nil)

        #if os(macOS)
        let pb = NSPasteboard.general
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            return urls.map { url in
                let ext = url.pathExtension
                let type = UTType(filenameExtension: ext) ?? .item
                return IntentFile(fileURL: url, filename: url.lastPathComponent, type: type)
            }
        }
        if let image = NSImage(pasteboard: pb),
           let tiff = image.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let pngData = rep.representation(using: .png, properties: [:]) {
            let dest = clipDir.appending(path: "Clipboard_\(UUID().uuidString.prefix(6)).png", directoryHint: .notDirectory)
            if (try? pngData.write(to: dest, options: .atomic)) != nil {
                return [IntentFile(fileURL: dest, filename: "Clipboard.png", type: .png)]
            }
        }
        if let text = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            let dest = clipDir.appending(path: "Clipboard_\(UUID().uuidString.prefix(6)).txt", directoryHint: .notDirectory)
            if (try? text.write(to: dest, atomically: true, encoding: .utf8)) != nil {
                return [IntentFile(fileURL: dest, filename: "Clipboard.txt", type: .plainText)]
            }
        }
        #elseif os(iOS)
        let pb = UIPasteboard.general
        if let image = pb.image, let pngData = image.pngData() {
            let dest = clipDir.appending(path: "Clipboard_\(UUID().uuidString.prefix(6)).png", directoryHint: .notDirectory)
            if (try? pngData.write(to: dest, options: .atomic)) != nil {
                return [IntentFile(fileURL: dest, filename: "Clipboard.png", type: .png)]
            }
        }
        if let text = pb.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            let dest = clipDir.appending(path: "Clipboard_\(UUID().uuidString.prefix(6)).txt", directoryHint: .notDirectory)
            if (try? text.write(to: dest, atomically: true, encoding: .utf8)) != nil {
                return [IntentFile(fileURL: dest, filename: "Clipboard.txt", type: .plainText)]
            }
        }
        #endif
        return []
    }
}

// MARK: - 11. Siri & Shortcuts Universal File Translator Intent (PDF / Image / Audio / Video / Text)

/// Extracts text from any attached file (PDF, Vision OCR screenshot, SpeechAnalyzer audio/video,
/// or text document) and translates it naturally using on-device Apple Intelligence, optionally
/// exporting the translated result as a paginated PDF document.
struct TranslateFileWithStudioIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Translate File with Studio"
    static let description = IntentDescription(
        "Translates any PDF, screenshot, audio/video recording, or text file into a target language using on-device Vision, SpeechAnalyzer, and Apple Intelligence, optionally saving as a PDF.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "translate", "pdf", "ocr", "audio", "subtitle", "korean", "english", "japanese", "siri", "apple intelligence"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "File",
        description: "The PDF, image, audio, video, or text file to translate.",
        supportedContentTypes: [
            .pdf, .image, .audio, .movie, .video, .audiovisualContent,
            .plainText, .json, .commaSeparatedText, .item
        ]
    )
    var inputFile: IntentFile

    @Parameter(
        title: "Target Language",
        description: "Language to translate into (e.g. Korean, English, Japanese, Spanish).",
        default: "Korean"
    )
    var targetLanguage: String

    @Parameter(
        title: "Save as PDF",
        description: "True to also export the translated document as a clean paginated PDF file.",
        default: false
    )
    var saveAsPDF: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Translate \(\.$inputFile) to \(\.$targetLanguage)") {
            \.$saveAsPDF
        }
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog {
        let lang = targetLanguage.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedLang = lang.isEmpty ? "Korean" : lang
        let exportClause = saveAsPDF
            ? "and save it as a PDF via deliverTextResult(saveAsFile: true, fileExtension: \"pdf\")"
            : "and present it via deliverTextResult(saveAsFile: false)"
        let prompt = "Extract all text or speech from this file, translate it naturally and accurately into \(resolvedLang), \(exportClause)."

        progress.totalUnitCount = 100
        progress.completedUnitCount = 5
        let intentProgress = progress
        let outcome = try await RunStudioAgentIntent.execute(
            inputFiles: [inputFile],
            request: prompt,
            onProgress: { message in
                Task { @MainActor in
                    intentProgress.localizedDescription = message
                    if intentProgress.completedUnitCount < 85 {
                        intentProgress.completedUnitCount += 15
                    }
                }
            }
        )
        progress.completedUnitCount = 100
        return .result(
            value: outcome.files,
            dialog: IntentDialog(stringLiteral: outcome.dialog)
        )
    }
}

// MARK: - 12. Siri & Shortcuts Meeting Notes & Action Items Generator Intent

/// Transcribes an audio/video recording (or reads a PDF/text transcript) on-device and uses
/// Apple Intelligence to generate structured meeting notes (summary, key decisions, action items),
/// optionally saving them as a downloadable Markdown or PDF document.
struct CreateMeetingNotesWithStudioIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Create Meeting Notes with Studio"
    static let description = IntentDescription(
        "Transcribes an audio/video recording or reads a document on-device and uses Apple Intelligence to produce structured meeting notes with key decisions and action items.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "meeting notes", "minutes", "action items", "transcribe", "voice memo", "summary", "siri", "apple intelligence"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Recording or Document",
        description: "Voice memo, audio/video recording, PDF, or text transcript to turn into meeting notes.",
        supportedContentTypes: [
            .audio, .movie, .video, .audiovisualContent, .pdf,
            .plainText, .json, .item
        ]
    )
    var inputFile: IntentFile

    @Parameter(
        title: "Save as PDF",
        description: "True to export the meeting notes as a clean paginated PDF report (false saves Markdown).",
        default: true
    )
    var saveAsPDF: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Create meeting notes from \(\.$inputFile)") {
            \.$saveAsPDF
        }
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog {
        let preferredLang = Locale.preferredLanguages.first ?? "en"
        let ext = saveAsPDF ? "pdf" : "md"
        let prompt = "Transcribe or extract all content from this file, then organize it into clear structured Meeting Notes (1. Summary, 2. Key Decisions, 3. Action Items) in \(preferredLang) and save via deliverTextResult(title: \"Meeting Notes\", saveAsFile: true, fileExtension: \"\(ext)\")."

        progress.totalUnitCount = 100
        progress.completedUnitCount = 5
        let intentProgress = progress
        let outcome = try await RunStudioAgentIntent.execute(
            inputFiles: [inputFile],
            request: prompt,
            onProgress: { message in
                Task { @MainActor in
                    intentProgress.localizedDescription = message
                    if intentProgress.completedUnitCount < 85 {
                        intentProgress.completedUnitCount += 15
                    }
                }
            }
        )
        progress.completedUnitCount = 100
        return .result(
            value: outcome.files,
            dialog: IntentDialog(stringLiteral: outcome.dialog)
        )
    }
}

// MARK: - 13. Siri & Shortcuts Study Guide & Review Quiz Generator Intent

/// Extracts content from a PDF, lecture audio/video, whiteboard photo, or text file on-device and
/// uses Apple Intelligence to generate a structured Study Guide (Key Concepts, Summary, and 5 Q&A
/// review flashcards), saving it as a styled responsive HTML webpage or paginated PDF.
struct CreateStudyGuideWithStudioIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Create Study Guide with Studio"
    static let description = IntentDescription(
        "Turns a PDF, lecture recording, whiteboard photo, or note into a structured Apple Intelligence study guide with key concepts and review Q&A flashcards.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "study guide", "quiz", "flashcards", "lecture", "pdf", "notes", "siri", "apple intelligence"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Material",
        description: "PDF, lecture audio/video, photo of notes/whiteboard, or text file.",
        supportedContentTypes: [
            .pdf, .audio, .movie, .video, .audiovisualContent, .image,
            .plainText, .item
        ]
    )
    var inputFile: IntentFile

    @Parameter(
        title: "Save as Webpage (HTML)",
        description: "True to export as a dark/light responsive HTML study card (false exports a paginated PDF).",
        default: true
    )
    var saveAsHTML: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Create study guide from \(\.$inputFile)") {
            \.$saveAsHTML
        }
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog {
        let preferredLang = Locale.preferredLanguages.first ?? "en"
        let ext = saveAsHTML ? "html" : "pdf"
        let prompt = "Extract all text or speech from this file, then create a concise, high-clarity Study Guide in \(preferredLang) with: 1) Core Summary, 2) Key Concepts, and 3) 5 Review Q&A Flashcards. Save via deliverTextResult(title: \"Study Guide\", saveAsFile: true, fileExtension: \"\(ext)\")."

        progress.totalUnitCount = 100
        progress.completedUnitCount = 5
        let intentProgress = progress
        let outcome = try await RunStudioAgentIntent.execute(
            inputFiles: [inputFile],
            request: prompt,
            onProgress: { message in
                Task { @MainActor in
                    intentProgress.localizedDescription = message
                    if intentProgress.completedUnitCount < 85 {
                        intentProgress.completedUnitCount += 15
                    }
                }
            }
        )
        progress.completedUnitCount = 100
        return .result(
            value: outcome.files,
            dialog: IntentDialog(stringLiteral: outcome.dialog)
        )
    }
}

// MARK: - 14. Siri & Shortcuts Calendar Event (.ics) Extractor Intent

/// Extracts date, time, title, and location from a poster image, ticket PDF, invitation screenshot,
/// or voice recording using Vision OCR / PDFKit / SpeechAnalyzer + Apple Intelligence, returning an
/// import-ready Apple Calendar `.ics` file.
struct ExtractCalendarEventWithStudioIntent: AppIntent {
    static let title: LocalizedStringResource = "Extract Calendar Event with Studio"
    static let description = IntentDescription(
        "Reads a poster photo, flight/ticket PDF, screenshot, or audio clip on-device and creates an import-ready Apple Calendar (.ics) invite using Apple Intelligence.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "calendar", "ics", "event", "invite", "schedule", "poster", "ticket", "siri", "apple intelligence"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "File",
        description: "Poster photo, ticket PDF, invitation screenshot, audio recording, or text note.",
        supportedContentTypes: [
            .image, .pdf, .audio, .movie, .video, .audiovisualContent,
            .plainText, .item
        ]
    )
    var inputFile: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("Extract calendar event from \(\.$inputFile) with Studio")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog {
        let prompt = "Extract all visible text or speech from this file, identify the event title, date, start time, end time, location, and key details, and generate an Apple Calendar invite via createCalendarInvite."
        let outcome = try await RunStudioAgentIntent.execute(inputFiles: [inputFile], request: prompt)
        return .result(
            value: outcome.files,
            dialog: IntentDialog(stringLiteral: outcome.dialog)
        )
    }
}

// MARK: - 15. Siri & Shortcuts Business Card Scanner to Apple Contacts (.vcf) Intent

/// Scans a business card photo or email signature screenshot via Vision OCR + Apple Intelligence
/// and returns an import-ready Apple Contacts `.vcf` vCard file.
struct ScanBusinessCardToContactIntent: AppIntent {
    static let title: LocalizedStringResource = "Scan Business Card with Studio"
    static let description = IntentDescription(
        "Scans a business card photo or contact screenshot on-device using Vision OCR and Apple Intelligence, returning an import-ready Apple Contacts (.vcf) card.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "business card", "contact", "vcard", "vcf", "scan", "ocr", "siri", "apple intelligence"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Business Card Image",
        description: "Photo of a business card, contact sheet, or email signature screenshot.",
        supportedContentTypes: [.image, .pdf, .item]
    )
    var inputFile: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("Scan business card \(\.$inputFile) into a contact")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog {
        let prompt = "Extract all text from this business card using Vision OCR or PDF extraction, parse the person's full name, company/organization, job title, phone number, email, website, and notes, and generate an Apple Contacts card via createContactCard."
        let outcome = try await RunStudioAgentIntent.execute(inputFiles: [inputFile], request: prompt)
        return .result(
            value: outcome.files,
            dialog: IntentDialog(stringLiteral: outcome.dialog)
        )
    }
}

// MARK: - 16. Siri & Shortcuts Receipt / Invoice to Expense CSV Scanner Intent

/// Scans one or more receipt photos or invoice PDFs via Vision OCR / PDFKit + Apple Intelligence
/// and exports a clean expense spreadsheet (`.csv`) with Date, Merchant, Category, Total, and Currency.
struct ScanReceiptToExpenseCSVIntent: AppIntent {
    static let title: LocalizedStringResource = "Scan Receipts to Expense CSV"
    static let description = IntentDescription(
        "Reads one or more receipt photos or invoice PDFs on-device using Vision OCR and Apple Intelligence, exporting a structured expense CSV spreadsheet.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "receipt", "invoice", "expense", "csv", "accounting", "ocr", "siri", "apple intelligence"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Receipts or Invoices",
        description: "One or more receipt photos or invoice PDF files.",
        supportedContentTypes: [.image, .pdf, .item]
    )
    var inputFiles: [IntentFile]

    static var parameterSummary: some ParameterSummary {
        Summary("Scan \(\.$inputFiles) into an expense CSV")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog {
        let prompt = "Extract all text from these receipt/invoice files using Vision OCR or PDF text extraction, parse each entry into clean CSV columns (Date,Merchant,Category,Total,Currency), and save via deliverTextResult(title: \"Expenses\", saveAsFile: true, fileExtension: \"csv\")."
        let outcome = try await RunStudioAgentIntent.execute(inputFiles: inputFiles, request: prompt)
        return .result(
            value: outcome.files,
            dialog: IntentDialog(stringLiteral: outcome.dialog)
        )
    }
}

// MARK: - 17. Siri & Shortcuts AI Presentation Slide Deck Generator Intent

/// Generates a styled 16:9 widescreen presentation slide deck PDF directly from a topic prompt
/// or an attached PDF, audio/video recording, or note using on-device Apple Intelligence.
struct CreatePresentationDeckWithStudioIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Create Slide Deck with Studio"
    static let description = IntentDescription(
        "Creates a styled 16:9 widescreen presentation slide deck PDF from any topic or attached PDF, recording, or note using on-device Apple Intelligence.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "slides", "presentation", "deck", "keynote", "powerpoint", "pdf", "siri", "apple intelligence"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Topic or Instruction",
        description: "Topic or focus for the slide deck (e.g. '5-slide executive summary of this report' or 'AI trends in 2026')."
    )
    var topic: String

    @Parameter(
        title: "Optional Source File",
        description: "Optional PDF, audio/video recording, image, or text document to turn into slides.",
        supportedContentTypes: [
            .pdf, .audio, .movie, .video, .audiovisualContent, .image,
            .plainText, .item
        ]
    )
    var inputFile: IntentFile?

    static var parameterSummary: some ParameterSummary {
        Summary("Create slide deck about \(\.$topic)") {
            \.$inputFile
        }
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog {
        let preferredLang = Locale.preferredLanguages.first ?? "en"
        let files = inputFile.map { [$0] }
        let sourceClause = inputFile != nil ? "First extract the content from the attached file, then " : ""
        let prompt = "\(sourceClause)design a crisp 5-slide 16:9 presentation deck about \"\(topic)\" in \(preferredLang) using createSlideDeck with concise titles and bullet points."
        progress.totalUnitCount = 100
        progress.completedUnitCount = 5
        let intentProgress = progress
        let outcome = try await RunStudioAgentIntent.execute(
            inputFiles: files,
            request: prompt,
            onProgress: { message in
                Task { @MainActor in
                    intentProgress.localizedDescription = message
                    if intentProgress.completedUnitCount < 85 {
                        intentProgress.completedUnitCount += 15
                    }
                }
            }
        )
        progress.completedUnitCount = 100
        return .result(
            value: outcome.files,
            dialog: IntentDialog(stringLiteral: outcome.dialog)
        )
    }
}

// MARK: - 18. Siri & Shortcuts Handwritten Signature Extractor Intent

/// Converts a photo of a handwritten signature on paper into a crisp, tightly cropped transparent PNG
/// ready to place on PDF contracts, forms, and documents.
struct CreateSignatureFromPhotoIntent: AppIntent {
    static let title: LocalizedStringResource = "Extract Transparent Signature with Studio"
    static let description = IntentDescription(
        "Extracts a handwritten signature or ink sketch from a paper photo as a crisp, tightly cropped transparent PNG using MyConverter Studio.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "signature", "sign", "transparent", "png", "contract", "pdf", "siri"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Signature Photo",
        description: "Photo of a handwritten signature or drawing on paper.",
        supportedContentTypes: [.image, .item]
    )
    var inputFile: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("Extract transparent signature from \(\.$inputFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog {
        let result = try await StudioWorkspaceModel.execute(
            action: .extractSignaturePNG,
            files: [inputFile],
            originalPrompt: "Extract transparent signature PNG"
        )
        let files = result.outputFiles.map { out in
            IntentFile(fileURL: out.url, filename: out.filename, type: .png)
        }
        return .result(
            value: files,
            dialog: IntentDialog(stringLiteral: result.summary)
        )
    }
}

// MARK: - 19. Siri & Shortcuts Sign PDF with Handwritten Signature Photo Intent

/// Automatically extracts a transparent handwritten signature from a photo (if needed) and stamps
/// it cleanly onto the target page (defaulting to the last page) of a PDF contract or form.
struct SignPDFWithStudioIntent: AppIntent {
    static let title: LocalizedStringResource = "Sign PDF with Studio"
    static let description = IntentDescription(
        "Stamps a handwritten signature image (automatically removing paper background if needed) onto a PDF document page using MyConverter Studio.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "sign", "signature", "pdf", "contract", "form", "stamp", "siri"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "PDF Document",
        description: "The PDF contract or form to sign.",
        supportedContentTypes: [.pdf, .item]
    )
    var pdfFile: IntentFile

    @Parameter(
        title: "Signature Image",
        description: "Transparent signature PNG or a photo of a handwritten signature on paper.",
        supportedContentTypes: [.image, .item]
    )
    var signatureImage: IntentFile

    @Parameter(
        title: "Page Number",
        description: "Optional 1-based page number to stamp (defaults to the last page)."
    )
    var pageNumber: Int?

    @Parameter(
        title: "Auto-Remove Paper Background",
        description: "True to automatically extract the signature as a transparent PNG before stamping.",
        default: true
    )
    var extractTransparency: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Sign \(\.$pdfFile) with \(\.$signatureImage)") {
            \.$pageNumber
            \.$extractTransparency
        }
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog {
        var resolvedSignature = signatureImage
        let ext = URL(filePath: signatureImage.filename).pathExtension.lowercased()
        if extractTransparency && ext != "png" {
            let extracted = try await StudioWorkspaceModel.execute(
                action: .extractSignaturePNG,
                files: [signatureImage],
                originalPrompt: "Extract transparent signature PNG"
            )
            if let sigOut = extracted.outputFiles.first {
                resolvedSignature = IntentFile(fileURL: sigOut.url, filename: sigOut.filename, type: .png)
            }
        }

        let result = try await StudioWorkspaceModel.execute(
            action: .signPDFWithImage(pageNumber: pageNumber, corner: "bottomRight"),
            files: [pdfFile, resolvedSignature],
            originalPrompt: "Sign PDF with signature image"
        )
        let files = result.outputFiles.map { out in
            IntentFile(fileURL: out.url, filename: out.filename, type: .pdf)
        }
        return .result(
            value: files,
            dialog: IntentDialog(stringLiteral: result.summary)
        )
    }
}

// MARK: - 20. Siri & Shortcuts Burn Synchronized Subtitles Onto Video Intent

/// Burns an attached `.srt`/`.vtt` subtitle file onto a video on GPU — or automatically transcribes
/// the video's speech on-device with Apple `SpeechAnalyzer` first when no subtitle file is provided.
struct BurnSubtitlesToVideoIntent: AppIntent {
    static let title: LocalizedStringResource = "Burn Subtitles into Video with Studio"
    static let description = IntentDescription(
        "Burns synchronized SRT/VTT subtitles directly onto a video on GPU (automatically generating on-device speech subtitles first if no subtitle file is provided).",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "subtitles", "captions", "srt", "burn", "hardcode", "video", "speech", "siri"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Video",
        description: "The video to add burned-in subtitles to.",
        supportedContentTypes: [.movie, .video, .audiovisualContent, .item]
    )
    var videoFile: IntentFile

    @Parameter(
        title: "Optional Subtitle File (.srt / .vtt)",
        description: "Optional SRT or VTT subtitle file. Leave empty to auto-generate subtitles from speech on-device.",
        supportedContentTypes: [.plainText, .item]
    )
    var subtitleFile: IntentFile?

    @Parameter(
        title: "Optional Speech Language",
        description: "Optional BCP-47 language code (e.g. ko-KR, en-US) when auto-generating subtitles."
    )
    var languageCode: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Burn subtitles into \(\.$videoFile)") {
            \.$subtitleFile
            \.$languageCode
        }
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog {
        let resolvedSub: IntentFile
        if let subtitleFile {
            resolvedSub = subtitleFile
        } else {
            let gen = try await StudioWorkspaceModel.execute(
                action: .generateSubtitlesSRT(languageCode: languageCode),
                files: [videoFile],
                originalPrompt: "Generate SRT subtitles"
            )
            guard let srtOut = gen.outputFiles.first else {
                return .result(value: [], dialog: IntentDialog("No spoken speech was detected in this video to generate subtitles."))
            }
            resolvedSub = IntentFile(fileURL: srtOut.url, filename: srtOut.filename, type: .plainText)
        }

        let result = try await StudioWorkspaceModel.execute(
            action: .burnSubtitlesOnVideo,
            files: [videoFile, resolvedSub],
            originalPrompt: "Burn subtitles onto video"
        )
        let files = result.outputFiles.map { out in
            IntentFile(fileURL: out.url, filename: out.filename, type: .mpeg4Movie)
        }
        return .result(
            value: files,
            dialog: IntentDialog(stringLiteral: result.summary)
        )
    }
}

// MARK: - 21. Siri & Shortcuts Printable Checklist PDF Generator Intent

/// Generates a printable A4 vector checklist PDF with checkboxes from any topic prompt
/// or by extracting action items from an attached meeting recording, PDF, or note.
struct CreateChecklistWithStudioIntent: AppIntent {
    static let title: LocalizedStringResource = "Create Checklist PDF with Studio"
    static let description = IntentDescription(
        "Creates a printable A4 vector checklist PDF with checkboxes from any topic or by extracting action items from an attached recording, PDF, or note using Apple Intelligence.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "checklist", "todo", "tasks", "packing list", "pdf", "action items", "siri", "apple intelligence"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Topic or Instruction",
        description: "Checklist topic (e.g. '3-day Jeju packing list' or 'Extract action items from this meeting')."
    )
    var topic: String

    @Parameter(
        title: "Optional Source File",
        description: "Optional PDF, meeting audio/video, image, or text note to extract checklist items from.",
        supportedContentTypes: [
            .pdf, .audio, .movie, .video, .audiovisualContent, .image,
            .plainText, .item
        ]
    )
    var inputFile: IntentFile?

    static var parameterSummary: some ParameterSummary {
        Summary("Create checklist PDF for \(\.$topic)") {
            \.$inputFile
        }
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog {
        let preferredLang = Locale.preferredLanguages.first ?? "en"
        let files = inputFile.map { [$0] }
        let sourceClause = inputFile != nil ? "First extract the content from the attached file, then " : ""
        let prompt = "\(sourceClause)create a clear, practical printable checklist PDF about \"\(topic)\" in \(preferredLang) using createChecklistPDF."
        let outcome = try await RunStudioAgentIntent.execute(inputFiles: files, request: prompt)
        return .result(
            value: outcome.files,
            dialog: IntentDialog(stringLiteral: outcome.dialog)
        )
    }
}

// MARK: - 22. Siri & Shortcuts Printable Study Flashcards PDF Generator Intent

/// Generates a printable A4 cut-out study flashcards PDF (8 Q&A cards per page) from any topic
/// or by extracting key concepts from an attached PDF, lecture recording, or note.
struct CreateFlashcardsWithStudioIntent: AppIntent {
    static let title: LocalizedStringResource = "Create Study Flashcards PDF with Studio"
    static let description = IntentDescription(
        "Creates a printable A4 cut-out Q&A study flashcards PDF from any topic or attached PDF, lecture recording, or note using Apple Intelligence.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "flashcards", "study", "quiz", "vocabulary", "exam", "pdf", "siri", "apple intelligence"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Topic or Instruction",
        description: "Study topic (e.g. '12 essential Japanese travel phrases' or 'Key exam flashcards from this lecture')."
    )
    var topic: String

    @Parameter(
        title: "Optional Source File",
        description: "Optional PDF, lecture audio/video, whiteboard photo, or text note.",
        supportedContentTypes: [
            .pdf, .audio, .movie, .video, .audiovisualContent, .image,
            .plainText, .item
        ]
    )
    var inputFile: IntentFile?

    static var parameterSummary: some ParameterSummary {
        Summary("Create flashcards PDF for \(\.$topic)") {
            \.$inputFile
        }
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog {
        let preferredLang = Locale.preferredLanguages.first ?? "en"
        let files = inputFile.map { [$0] }
        let sourceClause = inputFile != nil ? "First extract the content from the attached file, then " : ""
        let prompt = "\(sourceClause)create 8 clear, exam-ready Q&A study flashcards about \"\(topic)\" in \(preferredLang) using createFlashcardsPDF."
        let outcome = try await RunStudioAgentIntent.execute(inputFiles: files, request: prompt)
        return .result(
            value: outcome.files,
            dialog: IntentDialog(stringLiteral: outcome.dialog)
        )
    }
}

// MARK: - 23. Siri & Shortcuts AI Video Highlight Clip Extractor Intent

/// Uses on-device Vision Image Aesthetics to locate the strongest visual moment in a video and
/// exports a clean highlight clip (default 10s) ready for sharing or Reels/Shorts.
struct ExtractVideoHighlightWithStudioIntent: AppIntent {
    static let title: LocalizedStringResource = "Extract AI Video Highlight with Studio"
    static let description = IntentDescription(
        "Scores video frames on-device using Vision Image Aesthetics to find the sharpest visual moment and exports a trimmed highlight MP4 clip.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "highlight", "clip", "best moment", "reels", "shorts", "video", "vision", "siri"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Video",
        description: "The video to extract a highlight clip from.",
        supportedContentTypes: [.movie, .video, .audiovisualContent, .item]
    )
    var videoFile: IntentFile

    @Parameter(
        title: "Clip Duration (Seconds)",
        description: "Length of the highlight clip in seconds (3 to 30, default 10).",
        default: 10.0
    )
    var durationSeconds: Double

    static var parameterSummary: some ParameterSummary {
        Summary("Extract \(\.$durationSeconds)s highlight clip from \(\.$videoFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog {
        let result = try await StudioWorkspaceModel.execute(
            action: .extractVideoHighlightClip(clipDurationSeconds: durationSeconds),
            files: [videoFile],
            originalPrompt: "Extract AI video highlight clip"
        )
        let files = result.outputFiles.map { out in
            IntentFile(fileURL: out.url, filename: out.filename, type: .mpeg4Movie)
        }
        return .result(
            value: files,
            dialog: IntentDialog(stringLiteral: result.summary)
        )
    }
}

// MARK: - 24. Siri & Shortcuts 4:5 Social Carousel Slide Generator Intent

/// Turns any topic prompt or attached PDF, article, note, or recording into a set of crisp
/// 4:5 (1080×1350) Instagram/LinkedIn carousel slide PNGs using on-device Apple Intelligence.
struct CreateSocialCarouselWithStudioIntent: AppIntent {
    static let title: LocalizedStringResource = "Create Social Carousel with Studio"
    static let description = IntentDescription(
        "Creates a set of 4:5 Instagram/LinkedIn carousel slide PNGs from any topic or attached PDF, note, or recording using on-device Apple Intelligence.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "carousel", "instagram", "linkedin", "card news", "slides", "social", "siri", "apple intelligence"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Topic or Instruction",
        description: "Carousel topic (e.g. '5 productivity tips for developers' or 'Turn this PDF into a 5-slide Instagram carousel')."
    )
    var topic: String

    @Parameter(
        title: "Optional Source File",
        description: "Optional PDF, audio/video recording, image, or text note to distill into carousel slides.",
        supportedContentTypes: [
            .pdf, .audio, .movie, .video, .audiovisualContent, .image,
            .plainText, .item
        ]
    )
    var inputFile: IntentFile?

    static var parameterSummary: some ParameterSummary {
        Summary("Create social carousel for \(\.$topic)") {
            \.$inputFile
        }
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog {
        let preferredLang = Locale.preferredLanguages.first ?? "en"
        let files = inputFile.map { [$0] }
        let sourceClause = inputFile != nil ? "First extract the content from the attached file, then " : ""
        let prompt = "\(sourceClause)design a punchy 5-slide 4:5 social media carousel about \"\(topic)\" in \(preferredLang) using createSocialCarousel."
        let outcome = try await RunStudioAgentIntent.execute(inputFiles: files, request: prompt)
        return .result(
            value: outcome.files,
            dialog: IntentDialog(stringLiteral: outcome.dialog)
        )
    }
}

// MARK: - 25. Siri & Shortcuts Printable Certificate / Award PDF Generator Intent

/// Generates a printable A4 landscape vector Certificate / Appreciation Award PDF with gold border
/// directly from Siri or Shortcuts.
struct CreateCertificateWithStudioIntent: AppIntent {
    static let title: LocalizedStringResource = "Create Certificate PDF with Studio"
    static let description = IntentDescription(
        "Creates a printable A4 landscape vector certificate or appreciation award PDF with recipient name, title, description, and issuer using MyConverter Studio.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "certificate", "award", "diploma", "completion", "pdf", "siri"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Recipient Name",
        description: "Full name of the person receiving the certificate."
    )
    var recipientName: String

    @Parameter(
        title: "Certificate Title",
        description: "Title of the certificate (e.g. Certificate of Completion, Appreciation Award).",
        default: "Certificate of Achievement"
    )
    var awardTitle: String

    @Parameter(
        title: "Description",
        description: "Optional reason or course completed for this certificate."
    )
    var descriptionText: String?

    @Parameter(
        title: "Issuer",
        description: "Optional issuing organization or presenter name."
    )
    var issuer: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Create \(\.$awardTitle) certificate for \(\.$recipientName)") {
            \.$descriptionText
            \.$issuer
        }
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog {
        let result = try await StudioWorkspaceModel.execute(
            action: .createCertificateAwardPDF(
                recipientName: recipientName,
                awardTitle: awardTitle,
                descriptionText: descriptionText,
                issuer: issuer,
                dateText: nil
            ),
            files: [],
            originalPrompt: "Create certificate PDF"
        )
        let files = result.outputFiles.map { out in
            IntentFile(fileURL: out.url, filename: out.filename, type: .pdf)
        }
        return .result(
            value: files,
            dialog: IntentDialog(stringLiteral: result.summary)
        )
    }
}

// MARK: - 26. Siri & Shortcuts Visual Roadmap / Timeline Infographic Generator Intent

/// Distills any topic prompt or attached project PDF, meeting recording, or note into a crisp
/// 1600×1000 visual timeline/roadmap infographic PNG using on-device Apple Intelligence.
struct CreateTimelineWithStudioIntent: AppIntent {
    static let title: LocalizedStringResource = "Create Timeline Roadmap with Studio"
    static let description = IntentDescription(
        "Creates a crisp 1600x1000 visual roadmap/timeline infographic PNG from any topic or attached PDF, note, or recording using on-device Apple Intelligence.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "timeline", "roadmap", "milestones", "schedule", "infographic", "png", "siri", "apple intelligence"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Topic or Instruction",
        description: "Timeline topic (e.g. '2026 product launch roadmap' or 'Extract project milestones from this PDF')."
    )
    var topic: String

    @Parameter(
        title: "Optional Source File",
        description: "Optional PDF, meeting audio/video, image, or text note to extract milestones from.",
        supportedContentTypes: [
            .pdf, .audio, .movie, .video, .audiovisualContent, .image,
            .plainText, .item
        ]
    )
    var inputFile: IntentFile?

    static var parameterSummary: some ParameterSummary {
        Summary("Create timeline roadmap for \(\.$topic)") {
            \.$inputFile
        }
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog {
        let preferredLang = Locale.preferredLanguages.first ?? "en"
        let files = inputFile.map { [$0] }
        let sourceClause = inputFile != nil ? "First extract the content from the attached file, then " : ""
        let prompt = "\(sourceClause)create a clean 4-milestone visual timeline roadmap about \"\(topic)\" in \(preferredLang) using createTimelineInfographic."
        let outcome = try await RunStudioAgentIntent.execute(inputFiles: files, request: prompt)
        return .result(
            value: outcome.files,
            dialog: IntentDialog(stringLiteral: outcome.dialog)
        )
    }
}

// MARK: - 27. Siri & Shortcuts Visual Side-by-Side Comparison Matrix PNG Generator Intent

/// Compares 2–4 products, plans, or documents visually as a crisp 1600×1000 comparison matrix PNG
/// using on-device Apple Intelligence.
struct CreateComparisonMatrixWithStudioIntent: AppIntent {
    static let title: LocalizedStringResource = "Create Comparison Matrix with Studio"
    static let description = IntentDescription(
        "Creates a crisp 1600x1000 visual side-by-side comparison table PNG comparing 2 to 4 options across key criteria from any topic or attached files using Apple Intelligence.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "comparison", "matrix", "table", "vs", "pros and cons", "infographic", "png", "siri", "apple intelligence"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Comparison Topic",
        description: "What to compare (e.g. 'MacBook Air vs MacBook Pro' or 'Compare these two vendor quotes')."
    )
    var topic: String

    @Parameter(
        title: "Optional Source Files",
        description: "Optional PDFs, notes, CSVs, or screenshots to compare.",
        supportedContentTypes: [
            .pdf, .image, .plainText, .commaSeparatedText, .json, .item
        ]
    )
    var inputFiles: [IntentFile]?

    static var parameterSummary: some ParameterSummary {
        Summary("Create comparison matrix for \(\.$topic)") {
            \.$inputFiles
        }
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog {
        let preferredLang = Locale.preferredLanguages.first ?? "en"
        let hasFiles = (inputFiles?.isEmpty == false)
        let sourceClause = hasFiles ? "First extract the content from the attached file(s), then " : ""
        let prompt = "\(sourceClause)build a crisp visual side-by-side comparison matrix for \"\(topic)\" in \(preferredLang) using createComparisonMatrix with clear options, criteria, and pipe-separated cell values."
        let outcome = try await RunStudioAgentIntent.execute(inputFiles: inputFiles, request: prompt)
        return .result(
            value: outcome.files,
            dialog: IntentDialog(stringLiteral: outcome.dialog)
        )
    }
}

// MARK: - 28. Siri & Shortcuts Editorial Social Quote Card PNG Generator Intent

/// Creates a refined editorial social quote card PNG (1:1 / 4:5 / 9:16) directly from a quote prompt
/// or by extracting the most memorable line from an attached PDF, recording, or note.
struct CreateQuoteCardWithStudioIntent: AppIntent {
    static let title: LocalizedStringResource = "Create Quote Card with Studio"
    static let description = IntentDescription(
        "Creates a styled editorial quote card PNG (1:1, 4:5, or 9:16) from a quote or by extracting the standout quote from an attached PDF, audio/video recording, or note using Apple Intelligence.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "quote", "quote card", "instagram", "typography", "highlight", "png", "siri", "apple intelligence"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Quote or Instruction",
        description: "Quote text or instruction (e.g. 'Stay hungry, stay foolish — Steve Jobs' or 'Pick the best quote from this interview')."
    )
    var prompt: String

    @Parameter(
        title: "Optional Source File",
        description: "Optional PDF, podcast/interview audio or video, or text note to extract a quote from.",
        supportedContentTypes: [
            .pdf, .audio, .movie, .video, .audiovisualContent, .image,
            .plainText, .item
        ]
    )
    var inputFile: IntentFile?

    static var parameterSummary: some ParameterSummary {
        Summary("Create quote card for \(\.$prompt)") {
            \.$inputFile
        }
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog {
        let preferredLang = Locale.preferredLanguages.first ?? "en"
        let files = inputFile.map { [$0] }
        let sourceClause = inputFile != nil ? "First extract the content from the attached file and pick the single most impactful quote, then " : ""
        let instruction = "\(sourceClause)design an editorial quote card PNG for \"\(prompt)\" in \(preferredLang) using createQuoteCard."
        let outcome = try await RunStudioAgentIntent.execute(inputFiles: files, request: instruction)
        return .result(
            value: outcome.files,
            dialog: IntentDialog(stringLiteral: outcome.dialog)
        )
    }
}

// MARK: - 29. Siri & Shortcuts Visual Radial Mind Map Diagram PNG Generator Intent

/// Generates a crisp 1600×1000 radial visual mind map PNG from any topic prompt or attached PDF,
/// meeting recording, or note using on-device Apple Intelligence.
struct CreateMindMapWithStudioIntent: AppIntent {
    static let title: LocalizedStringResource = "Create Mind Map with Studio"
    static let description = IntentDescription(
        "Creates a crisp 1600x1000 radial visual mind map diagram PNG from any topic or attached PDF, recording, or note using on-device Apple Intelligence.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "mind map", "diagram", "brainstorm", "concept map", "visual", "png", "siri", "apple intelligence"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Topic or Instruction",
        description: "Central topic or instruction (e.g. 'Product launch plan' or 'Visualize the key concepts in this PDF as a mind map')."
    )
    var topic: String

    @Parameter(
        title: "Optional Source File",
        description: "Optional PDF, audio/video recording, image, or text note to map out.",
        supportedContentTypes: [
            .pdf, .audio, .movie, .video, .audiovisualContent, .image,
            .plainText, .item
        ]
    )
    var inputFile: IntentFile?

    static var parameterSummary: some ParameterSummary {
        Summary("Create mind map for \(\.$topic)") {
            \.$inputFile
        }
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog {
        let preferredLang = Locale.preferredLanguages.first ?? "en"
        let files = inputFile.map { [$0] }
        let sourceClause = inputFile != nil ? "First extract the content from the attached file, then " : ""
        let prompt = "\(sourceClause)create a clear 6-branch radial visual mind map about \"\(topic)\" in \(preferredLang) using createMindMap."
        let outcome = try await RunStudioAgentIntent.execute(inputFiles: files, request: prompt)
        return .result(
            value: outcome.files,
            dialog: IntentDialog(stringLiteral: outcome.dialog)
        )
    }
}

// MARK: - Modern App Intents Lifecycle Conformances (Cancellation & Long-Running Background Execution)

@available(iOS 26.4, macOS 26.4, *)
extension RunSavedStudioRecipeIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension RunSavedStudioRecipeIntent: LongRunningIntent {}

@available(iOS 26.4, macOS 26.4, *)
extension RunStudioOnClipboardIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension RunStudioOnClipboardIntent: LongRunningIntent {}

@available(iOS 26.4, macOS 26.4, *)
extension TranslateFileWithStudioIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension TranslateFileWithStudioIntent: LongRunningIntent {}

@available(iOS 26.4, macOS 26.4, *)
extension CreateMeetingNotesWithStudioIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension CreateMeetingNotesWithStudioIntent: LongRunningIntent {}

@available(iOS 26.4, macOS 26.4, *)
extension CreateStudyGuideWithStudioIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension CreateStudyGuideWithStudioIntent: LongRunningIntent {}

@available(iOS 26.4, macOS 26.4, *)
extension CreatePresentationDeckWithStudioIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension CreatePresentationDeckWithStudioIntent: LongRunningIntent {}

@available(iOS 26.4, macOS 26.4, *)
extension BurnSubtitlesToVideoIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension BurnSubtitlesToVideoIntent: LongRunningIntent {}

@available(iOS 26.4, macOS 26.4, *)
extension ExtractVideoHighlightWithStudioIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension ExtractVideoHighlightWithStudioIntent: LongRunningIntent {}

@available(iOS 26.4, macOS 26.4, *)
extension AskStudioAssistantIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension AskStudioAssistantIntent: LongRunningIntent {}

@available(iOS 26.4, macOS 26.4, *)
extension CreateSocialCarouselWithStudioIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension CreateSocialCarouselWithStudioIntent: LongRunningIntent {}

// MARK: - 30. Siri & Shortcuts Deterministic CSV / JSON Dataset Profiler & Chart Intent

/// Runs exact on-device statistical profiling on a CSV, TSV, or JSON dataset and uses Apple
/// Intelligence to summarize insights (optionally rendering a high-resolution chart PNG).
struct AnalyzeDataWithStudioIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Analyze CSV or JSON Data with Studio"
    static let description = IntentDescription(
        "Computes exact statistics (sum, mean, median, min, max, duplicates, and group-by aggregations) on a CSV, TSV, or JSON file and summarizes key insights with Apple Intelligence.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "csv", "json", "data", "analyze", "statistics", "chart", "sum", "average", "siri", "apple intelligence"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Data File (.csv / .tsv / .json)",
        description: "The CSV, TSV, or JSON dataset file to analyze.",
        supportedContentTypes: [.commaSeparatedText, .json, .plainText, .item]
    )
    var inputFile: IntentFile

    @Parameter(
        title: "Optional Question or Focus",
        description: "Optional analysis focus (e.g. 'Sum revenue by category and render a bar chart')."
    )
    var focus: String?

    @Parameter(
        title: "Generate Chart PNG",
        description: "True to also render a high-resolution chart PNG from the key findings.",
        default: false
    )
    var includeChart: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Analyze \(\.$inputFile) with Studio") {
            \.$focus
            \.$includeChart
        }
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog {
        let preferredLang = Locale.preferredLanguages.first ?? "en"
        let focusClause = (focus?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? " Focus on: \"\(focus!)\"."
            : ""
        let chartClause = includeChart
            ? " Then visualize the top aggregated metric as a clean chart PNG using createDataChart."
            : " Then present concise, accurate insights in \(preferredLang) via deliverTextResult."
        let prompt = "Run readAttachedTextFile(operation: \"analyzeData\") to compute exact statistics for this dataset.\(focusClause)\(chartClause)"

        progress.totalUnitCount = 100
        progress.completedUnitCount = 5
        let intentProgress = progress
        let outcome = try await RunStudioAgentIntent.execute(
            inputFiles: [inputFile],
            request: prompt,
            onProgress: { message in
                Task { @MainActor in
                    intentProgress.localizedDescription = message
                    if intentProgress.completedUnitCount < 85 {
                        intentProgress.completedUnitCount += 15
                    }
                }
            }
        )
        progress.completedUnitCount = 100
        return .result(
            value: outcome.files,
            dialog: IntentDialog(stringLiteral: outcome.dialog)
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension AnalyzeDataWithStudioIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension AnalyzeDataWithStudioIntent: LongRunningIntent {}
