import AppIntents
import CoreSpotlight
import CoreTransferable
import Foundation
import SwiftUI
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
        "Runs any natural-language media, PDF, image, video, audio, or text workflow using MyConverter Studio's on-device AI autonomous agent (supports multi-step chaining, Vision AI, SpeechAnalyzer, PDF tools, custom FFmpeg pipelines, QR codes, ZIP archiving, and AI summaries/translations).",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "ai", "agent", "natural language", "pdf", "summarize", "translate", "ocr", "transcribe", "subtitles", "blur faces", "remove background", "reframe", "collage", "slideshow", "watermark", "qr", "zip", "ffmpeg"]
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
        description: "Natural-language description of what Studio should do (e.g. 'Remove background and combine into a PDF', 'Summarize this PDF as a PDF report', 'Generate a QR code for https://example.com', or 'Create a 1:1 sunset poster card')."
    )
    var request: String

    static var parameterSummary: some ParameterSummary {
        Summary("Run Studio on \(\.$inputFiles) with \(\.$request)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 5
        progress.localizedDescription = String(localized: "Planning Studio workflow…")
        let intentProgress = progress
        let outcome = try await Self.executeDetailed(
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
        let badges = StudioResultSnippetIntent.makeBadges(
            files: outcome.files,
            stepCount: outcome.stepCount
        )
        return .result(
            value: outcome.files,
            dialog: IntentDialog(stringLiteral: outcome.dialog),
            snippetIntent: StudioResultSnippetIntent(
                headline: outcome.actionLabel,
                detail: outcome.dialog,
                badges: badges,
                outputFileCount: outcome.files.count
            )
        )
    }

    static func execute(
        inputFiles: [IntentFile]?,
        request: String,
        onProgress: (@Sendable (String) -> Void)? = nil
    ) async throws -> (files: [IntentFile], dialog: String) {
        let detailed = try await executeDetailed(inputFiles: inputFiles, request: request, onProgress: onProgress)
        return (detailed.files, detailed.dialog)
    }

    static func executeDetailed(
        inputFiles: [IntentFile]?,
        request: String,
        onProgress: (@Sendable (String) -> Void)? = nil
    ) async throws -> (files: [IntentFile], dialog: String, actionLabel: String, stepCount: Int) {
        let trimmed = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return ([], "Tell MyConverter Studio what you want to do.", String(localized: "MyConverter Studio"), 0)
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
                return ([], "Could not complete the requested Studio action.", String(localized: "MyConverter Studio"), 0)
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
            return ([], "Apple Intelligence is unavailable on this device. Attach a file to run on-device media tasks.", String(localized: "MyConverter Studio"), 0)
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

        let stepCount = max(1, result.executedSteps.count)
        return (outputIntentFiles, spokenText, result.actionLabel, stepCount)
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
        "Runs a natural-language AI instruction directly on the files currently attached in the open MyConverter Studio workspace.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "workspace", "run", "command", "current files"]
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
        "Returns the most recently generated files and AI summary from the active MyConverter Studio workspace.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "latest", "result", "output", "files", "summary"]
    )
    static let openAppWhenRun: Bool = false

    static var parameterSummary: some ParameterSummary {
        Summary("Get latest MyConverter Studio result")
    }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog & ShowsSnippetIntent {
        guard let result = ActiveConverterSessionRegistry.shared.activeSession?.viewModel.studioModel.latestResult else {
            let msg = String(localized: "There is no completed Studio result yet.")
            return .result(
                value: [],
                dialog: IntentDialog(stringLiteral: msg),
                snippetIntent: StudioResultSnippetIntent(
                    headline: String(localized: "MyConverter Studio"),
                    detail: msg,
                    badges: [],
                    outputFileCount: 0
                )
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

        let badges = StudioResultSnippetIntent.makeBadges(
            files: files,
            stepCount: max(1, result.executedSteps.count)
        )
        return .result(
            value: files,
            dialog: IntentDialog(stringLiteral: spoken),
            snippetIntent: StudioResultSnippetIntent(
                headline: result.actionLabel,
                detail: spoken,
                badges: badges,
                outputFileCount: files.count
            )
        )
    }
}

// MARK: - 4. Siri & Shortcuts Attach Files to Open Studio (With Optional Auto-Run)

/// Imports files straight into the live MyConverter Studio workspace and optionally starts
/// an Apple Intelligence natural-language workflow immediately on screen.
struct AttachFilesToStudioIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Files in MyConverter Studio"
    static let description = IntentDescription(
        "Attaches one or more files directly into the MyConverter Studio tab and optionally runs a natural-language AI instruction immediately.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "open", "attach", "import"]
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
        "Uses on-device AI to suggest the most useful MyConverter Studio workflows for the provided files.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "suggest", "recommend", "ideas"]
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

        let probeURLs = inputFiles.compactMap(\.fileURL)
        let probedSignals = probeURLs.isEmpty ? nil : await StudioAttachmentSignalProber.probe(urls: probeURLs)
        let richContext = probedSignals?.richContextSummary

        let suggestions = await StudioAgentRunner.suggestInitialPrompts(
            filenames: filenames,
            hasVideos: hasVideos,
            hasImages: hasImages,
            hasAudio: hasAudio,
            hasPDFs: hasPDFs,
            hasTextDocuments: hasTextDocs,
            richFileContext: (richContext?.isEmpty == false) ? richContext : nil,
            recentPrompts: StudioWorkspaceModel.savedRecentPrompts()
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
        searchKeywords: ["studio", "clear", "reset", "empty", "workspace"]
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
        "Reads a PDF, screenshot, audio/video recording, or text file on-device and speaks a crisp AI summary aloud.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "summarize", "read aloud", "voice", "pdf", "audio"]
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
/// Shortcuts, and Spotlight `IndexedEntity` items so they can be discovered and run by name or voice.
struct StudioRecipeEntity: IndexedEntity, Sendable, Hashable {
    nonisolated static let typeDisplayRepresentation = TypeDisplayRepresentation(
        name: "Studio Recipe",
        numericFormat: "\(placeholder: .int) Studio recipes"
    )
    nonisolated static let defaultQuery = StudioRecipeEntityQuery()

    let id: String
    let prompt: String

    nonisolated var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(prompt)",
            subtitle: "Saved MyConverter Studio Recipe",
            image: .init(systemName: "sparkles")
        )
    }

    nonisolated var attributeSet: CSSearchableItemAttributeSet {
        let attributes = defaultAttributeSet
        attributes.title = prompt
        attributes.contentDescription = "Saved MyConverter Studio AI Workflow Recipe"
        attributes.keywords = [prompt, "Studio", "Recipe", "MyConverter", "Apple Intelligence"]
        return attributes
    }
}

nonisolated struct StudioRecipeEntityQuery: EnumerableEntityQuery, EntityStringQuery, Sendable {
    func entities(for identifiers: [String]) async throws -> [StudioRecipeEntity] {
        let all = try await allEntities()
        let wanted = Set(identifiers)
        return all.filter { wanted.contains($0.id) }
    }

    func entities(matching string: String) async throws -> [StudioRecipeEntity] {
        let query = string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let all = try await allEntities()
        guard !query.isEmpty else { return all }
        return all.filter { $0.prompt.lowercased().contains(query) }
    }

    func allEntities() async throws -> [StudioRecipeEntity] {
        StudioWorkspaceModel.savedPinnedPrompts().map { prompt in
            StudioRecipeEntity(id: prompt, prompt: prompt)
        }
    }

    func suggestedEntities() async throws -> [StudioRecipeEntity] {
        try await allEntities()
    }
}

/// Syncs pinned Studio recipes with CoreSpotlight so Siri & Spotlight can surface them directly.
@MainActor
enum StudioSpotlightRecipeIndexer {
    private static var lastIndexedIDs: Set<String> = []

    static func syncPinnedRecipes(_ prompts: [String]) {
        let entities = prompts.map { StudioRecipeEntity(id: $0, prompt: $0) }
        let currentIDs = Set(entities.map(\.id))
        let removedIDs = Array(lastIndexedIDs.subtracting(currentIDs))
        lastIndexedIDs = currentIDs

        Task.detached(priority: .utility) {
            let index = CSSearchableIndex.default()
            if !removedIDs.isEmpty {
                try? await index.deleteAppEntities(
                    identifiedBy: removedIDs,
                    ofType: StudioRecipeEntity.self
                )
            }
            if !entities.isEmpty {
                try? await index.indexAppEntities(entities)
            }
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
        searchKeywords: ["studio", "recipe", "saved", "pinned", "favorite", "workflow"]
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
        "Asks MyConverter Studio's on-device AI assistant any question or runs a file-free creation task (QR codes, poster cards, bar charts, voiceovers, or Markdown/PDF documents).",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "ask", "assistant", "qr", "poster", "chart", "codec"]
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

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog & ShowsSnippetIntent {
        let outcome = try await RunStudioAgentIntent.executeDetailed(inputFiles: nil, request: prompt)
        let badges = StudioResultSnippetIntent.makeBadges(
            files: outcome.files,
            stepCount: outcome.stepCount
        )
        return .result(
            value: outcome.files,
            dialog: IntentDialog(stringLiteral: outcome.dialog),
            snippetIntent: StudioResultSnippetIntent(
                headline: outcome.actionLabel,
                detail: outcome.dialog,
                badges: badges,
                outputFileCount: outcome.files.count
            )
        )
    }
}

// MARK: - 10. Siri & Shortcuts Clipboard-Powered Studio Agent Intent

/// Reads the current system clipboard (copied files, screenshots/images, or text/URLs) and runs
/// MyConverter Studio's full on-device Apple Intelligence autonomous agent directly on it.
struct RunStudioOnClipboardIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Run Studio on Clipboard"
    static let description = IntentDescription(
        "Reads the current clipboard (copied file, screenshot/image, or text/URL) and executes any natural-language AI workflow in MyConverter Studio.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "clipboard", "paste", "screenshot", "summarize", "qr"]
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
        "Translates any PDF, screenshot, audio/video recording, or text file into a target language using on-device Vision, SpeechAnalyzer, and on-device AI, optionally saving as a PDF.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "translate", "pdf", "ocr", "audio", "subtitle", "korean", "english", "japanese"]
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
        "Transcribes an audio/video recording or reads a document on-device and uses on-device AI to produce structured meeting notes with key decisions and action items.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "meeting notes", "minutes", "action items", "transcribe", "voice memo", "summary"]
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
        "Turns a PDF, lecture recording, whiteboard photo, or note into a structured AI study guide with key concepts and review Q&A flashcards.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "study guide", "quiz", "flashcards", "lecture", "pdf", "notes"]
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
        "Reads a poster photo, flight/ticket PDF, screenshot, or audio clip on-device and creates an import-ready Calendar (.ics) invite using on-device AI.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "calendar", "ics", "event", "invite", "schedule", "poster", "ticket"]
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
        "Scans a business card photo or contact screenshot on-device using Vision OCR and on-device AI, returning an import-ready Contacts (.vcf) card.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "business card", "contact", "vcard", "vcf", "scan", "ocr"]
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
        "Reads one or more receipt photos or invoice PDFs on-device using Vision OCR and on-device AI, exporting a structured expense CSV spreadsheet.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "receipt", "invoice", "expense", "csv", "accounting", "ocr"]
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
        "Creates a styled 16:9 widescreen presentation slide deck PDF from any topic or attached PDF, recording, or note using on-device AI.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "slides", "presentation", "deck", "keynote", "powerpoint", "pdf"]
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
        searchKeywords: ["studio", "signature", "sign", "transparent", "png", "contract", "pdf"]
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
        searchKeywords: ["studio", "sign", "signature", "pdf", "contract", "form", "stamp"]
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
        searchKeywords: ["studio", "subtitles", "captions", "srt", "burn", "hardcode", "video", "speech"]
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
        "Creates a printable A4 vector checklist PDF with checkboxes from any topic or by extracting action items from an attached recording, PDF, or note using on-device AI.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "checklist", "todo", "tasks", "packing list", "pdf", "action items"]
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
        "Creates a printable A4 cut-out Q&A study flashcards PDF from any topic or attached PDF, lecture recording, or note using on-device AI.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "flashcards", "study", "quiz", "vocabulary", "exam", "pdf"]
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
        searchKeywords: ["studio", "highlight", "clip", "best moment", "reels", "shorts", "video", "vision"]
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
        "Creates a set of 4:5 Instagram/LinkedIn carousel slide PNGs from any topic or attached PDF, note, or recording using on-device AI.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "carousel", "instagram", "linkedin", "card news", "slides", "social"]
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
        searchKeywords: ["studio", "certificate", "award", "diploma", "completion", "pdf"]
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
        "Creates a crisp 1600x1000 visual roadmap/timeline infographic PNG from any topic or attached PDF, note, or recording using on-device AI.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "timeline", "roadmap", "milestones", "schedule", "infographic", "png"]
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
        "Creates a crisp 1600x1000 visual side-by-side comparison table PNG comparing 2 to 4 options across key criteria from any topic or attached files using on-device AI.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "comparison", "matrix", "table", "vs", "pros and cons", "infographic", "png"]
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
        "Creates a styled editorial quote card PNG (1:1, 4:5, or 9:16) from a quote or by extracting the standout quote from an attached PDF, audio/video recording, or note using on-device AI.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "quote", "quote card", "instagram", "typography", "highlight", "png"]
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
        "Creates a crisp 1600x1000 radial visual mind map diagram PNG from any topic or attached PDF, recording, or note using on-device AI.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "mind map", "diagram", "brainstorm", "concept map", "visual", "png"]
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
        "Computes exact statistics (sum, mean, median, min, max, duplicates, and group-by aggregations) on a CSV, TSV, or JSON file and summarizes key insights with on-device AI.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "csv", "json", "data", "analyze", "statistics", "chart", "sum", "average"]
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

// MARK: - 31. Interactive Siri & Spotlight Studio Result SnippetIntent (iOS 26 / macOS 26)

struct SnippetRevealLatestStudioOutputIntent: AppIntent {
    static let title: LocalizedStringResource = "Reveal Latest Studio Output"
    static let isDiscoverable: Bool = false
    static let openAppWhenRun: Bool = false

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        #if os(macOS)
        if let urls = ActiveConverterSessionRegistry.shared.activeSession?.viewModel.studioModel.latestResult?.outputFiles.map(\.url),
           !urls.isEmpty {
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        }
        #endif
        return .result()
    }
}

struct SnippetCopyStudioSummaryIntent: AppIntent {
    static let title: LocalizedStringResource = "Copy Studio Summary"
    static let isDiscoverable: Bool = false
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Text")
    var text: String

    init() {
        self.text = ""
    }

    init(text: String) {
        self.text = text
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .result() }
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(trimmed, forType: .string)
        #elseif os(iOS)
        UIPasteboard.general.string = trimmed
        #endif
        return .result()
    }
}

struct StudioResultSnippetIntent: SnippetIntent {
    static let title: LocalizedStringResource = "Studio Result Snippet"

    @Parameter(title: "Headline")
    var headline: String

    @Parameter(title: "Detail")
    var detail: String

    @Parameter(title: "Badges")
    var badges: [String]

    @Parameter(title: "Output File Count")
    var outputFileCount: Int

    init() {
        self.headline = String(localized: "MyConverter Studio")
        self.detail = ""
        self.badges = []
        self.outputFileCount = 0
    }

    init(
        headline: String,
        detail: String,
        badges: [String],
        outputFileCount: Int
    ) {
        self.headline = headline
        self.detail = detail
        self.badges = badges
        self.outputFileCount = outputFileCount
    }

    nonisolated static func makeBadges(files: [IntentFile], stepCount: Int) -> [String] {
        var result: [String] = ["Apple Intelligence"]
        if stepCount > 1 {
            result.append("\(stepCount) steps")
        }
        if !files.isEmpty {
            let exts = Set(files.map { URL(filePath: $0.filename).pathExtension.uppercased() }.filter { !$0.isEmpty })
            if files.count == 1, let onlyExt = exts.first {
                result.append(onlyExt)
            } else {
                result.append("\(files.count) files")
            }
        }
        return Array(result.prefix(4))
    }

    @MainActor
    func perform() async throws -> some IntentResult & ShowsSnippetView {
        let hasOpenStudioOutputs = (ActiveConverterSessionRegistry.shared.activeSession?.viewModel.studioModel.latestResult?.outputFiles.isEmpty == false)
        return .result(
            view: SiriStudioResultSnippetView(
                headline: headline.isEmpty ? String(localized: "MyConverter Studio") : headline,
                detail: detail,
                badges: badges,
                canRevealInFinder: hasOpenStudioOutputs || outputFileCount > 0
            )
        )
    }
}

struct SiriStudioResultSnippetView: View {
    let headline: String
    let detail: String
    let badges: [String]
    let canRevealInFinder: Bool

    private var formatStyle: (symbol: String, tint: Color) {
        let upperBadges = Set(badges.map { $0.uppercased() })
        if !upperBadges.isDisjoint(with: ["PNG", "JPG", "JPEG", "WEBP", "HEIC", "AVIF", "GIF", "TIFF"]) {
            return ("photo.fill", Color(red: 0.16, green: 0.56, blue: 0.96))
        }
        if !upperBadges.isDisjoint(with: ["MP4", "MOV", "M4V", "MKV", "WEBM"]) {
            return ("film.fill", Color(red: 0.92, green: 0.40, blue: 0.22))
        }
        if !upperBadges.isDisjoint(with: ["MP3", "M4A", "WAV", "FLAC", "M4R", "OPUS", "AAC"]) {
            return ("waveform", Color(red: 0.90, green: 0.27, blue: 0.52))
        }
        if upperBadges.contains("PDF") {
            return ("doc.richtext.fill", Color(red: 0.88, green: 0.26, blue: 0.26))
        }
        if upperBadges.contains("ZIP") {
            return ("doc.zipper", Color(red: 0.84, green: 0.56, blue: 0.14))
        }
        if upperBadges.contains("ICS") {
            return ("calendar", Color(red: 0.94, green: 0.32, blue: 0.26))
        }
        if upperBadges.contains("VCF") {
            return ("person.crop.circle.fill", Color(red: 0.18, green: 0.68, blue: 0.54))
        }
        if !upperBadges.isDisjoint(with: ["CSV", "JSON", "SRT", "VTT", "MD", "TXT"]) {
            return ("doc.text.fill", Color(red: 0.44, green: 0.40, blue: 0.90))
        }
        return ("sparkles", Color(red: 0.95, green: 0.42, blue: 0.24))
    }

    var body: some View {
        let style = formatStyle
        VStack(alignment: .leading, spacing: 12) {
            SiriConversionSnippetView(
                title: headline,
                subtitle: detail,
                systemImage: style.symbol,
                tint: style.tint,
                badges: badges
            )

            HStack(spacing: 8) {
                Button(intent: OpenStudioTabIntent()) {
                    Label("Open Studio", systemImage: "wand.and.sparkles")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(style.tint)

                if !detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button(intent: SnippetCopyStudioSummaryIntent(text: detail)) {
                        Label("Copy", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.bordered)
                }

                #if os(macOS)
                if canRevealInFinder {
                    Button(intent: SnippetRevealLatestStudioOutputIntent()) {
                        Label("Reveal", systemImage: "folder.fill")
                    }
                    .buttonStyle(.bordered)
                }
                #endif
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 12)
        }
    }
}

/// Chains a natural-language follow-up transformation directly onto the latest Studio output
/// from Siri or Shortcuts without manually re-attaching files.
struct ChainStudioFollowUpIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Chain Follow-Up on Latest Studio Output"
    static let description = IntentDescription(
        "Feeds the latest generated MyConverter Studio output directly into a new natural-language AI workflow.",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "chain", "follow up", "next step", "continue", "후속", "이어서"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Follow-Up Instruction",
        description: "What to do next with the latest Studio output (e.g. 'Compress under 10 MB' or 'Convert to WebP')."
    )
    var request: String

    static var parameterSummary: some ParameterSummary {
        Summary("Continue latest Studio output with \(\.$request)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog & ShowsSnippetIntent {
        let latestOutputs: [IntentFile] = await MainActor.run {
            guard let files = ActiveConverterSessionRegistry.shared.activeSession?.viewModel.studioModel.latestResult?.outputFiles else {
                return []
            }
            return files.map { out in
                let ext = out.url.pathExtension
                let type = UTType(filenameExtension: ext) ?? .item
                return IntentFile(fileURL: out.url, filename: out.filename, type: type)
            }
        }
        guard !latestOutputs.isEmpty else {
            let msg = String(localized: "There is no recent Studio output file to continue from.")
            return .result(
                value: [],
                dialog: IntentDialog(stringLiteral: msg),
                snippetIntent: StudioResultSnippetIntent(
                    headline: String(localized: "MyConverter Studio"),
                    detail: msg,
                    badges: [],
                    outputFileCount: 0
                )
            )
        }
        progress.totalUnitCount = 100
        progress.completedUnitCount = 10
        let intentProgress = progress
        let outcome = try await RunStudioAgentIntent.executeDetailed(
            inputFiles: latestOutputs,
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
        let badges = StudioResultSnippetIntent.makeBadges(files: outcome.files, stepCount: outcome.stepCount)
        return .result(
            value: outcome.files,
            dialog: IntentDialog(stringLiteral: outcome.dialog),
            snippetIntent: StudioResultSnippetIntent(
                headline: outcome.actionLabel,
                detail: outcome.dialog,
                badges: badges,
                outputFileCount: outcome.files.count
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension ChainStudioFollowUpIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension ChainStudioFollowUpIntent: LongRunningIntent {}

// MARK: - 32. Studio Onscreen Awareness Entity (IndexedEntity + Transferable + Siri Targeting)

/// Exposes files attached in (or generated by) the open Studio tab as first-class Siri Onscreen
/// Awareness, Spotlight `IndexedEntity`, and `Transferable` entities so Siri can act on "this file"
/// directly while Studio is open.
struct StudioWorkspaceFileEntity: IndexedEntity, Transferable, Sendable, Hashable {
    nonisolated static let typeDisplayRepresentation = TypeDisplayRepresentation(
        name: "Studio File",
        numericFormat: "\(placeholder: .int) Studio files"
    )
    nonisolated static let defaultQuery = StudioWorkspaceFileQuery()

    let id: String
    let fileURL: URL
    let isGeneratedOutput: Bool

    @Property(title: "File Name")
    var fileName: String

    @Property(title: "File Type")
    var fileExtension: String

    @DeferredProperty(title: "File Size")
    var fileSize: String? {
        get async {
            let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
            guard let size, size > 0 else { return nil }
            return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
        }
    }

    init(url: URL, isGeneratedOutput: Bool) {
        let path = url.standardizedFileURL.path(percentEncoded: false)
        self.id = "\(isGeneratedOutput ? "out" : "in")::\(path)"
        self.fileURL = url
        self.isGeneratedOutput = isGeneratedOutput
        self.fileName = url.lastPathComponent
        let ext = url.pathExtension.uppercased()
        self.fileExtension = ext.isEmpty ? "FILE" : ext
    }

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && lhs.fileURL == rhs.fileURL && lhs.isGeneratedOutput == rhs.isGeneratedOutput
    }

    nonisolated func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(fileURL)
        hasher.combine(isGeneratedOutput)
    }

    nonisolated var displayRepresentation: DisplayRepresentation {
        let subtitle: LocalizedStringResource = isGeneratedOutput
            ? "\(fileExtension) · Studio Output"
            : "\(fileExtension) · Attached in Studio"
        let symbol: String = {
            let ext = fileURL.pathExtension.lowercased()
            if ext == "pdf" { return "doc.richtext" }
            if ext == "zip" { return "doc.zipper" }
            if StudioWorkspaceModel.isTextDocumentURL(fileURL) { return "doc.plaintext" }
            if ContentViewModelSupport.isImageInputURL(fileURL) { return "photo" }
            if StudioWorkspaceModel.isPureAudioURL(fileURL) { return "waveform" }
            return "film"
        }()
        return DisplayRepresentation(
            title: "\(fileName)",
            subtitle: subtitle,
            image: .init(systemName: symbol)
        )
    }

    nonisolated var attributeSet: CSSearchableItemAttributeSet {
        let attributes = defaultAttributeSet
        attributes.title = fileName
        attributes.contentDescription = isGeneratedOutput
            ? "Generated by MyConverter Studio (\(fileExtension))"
            : "Open in MyConverter Studio (\(fileExtension))"
        attributes.keywords = [fileName, fileExtension, "Studio", "MyConverter", "Apple Intelligence"]
        return attributes
    }

    nonisolated static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .item) { entity in
            SentTransferredFile(entity.fileURL)
        }
        ProxyRepresentation(exporting: \.fileName)
    }
}

nonisolated struct StudioWorkspaceFileQuery: EnumerableEntityQuery, EntityStringQuery, Sendable {
    func entities(for identifiers: [String]) async throws -> [StudioWorkspaceFileEntity] {
        let wanted = Set(identifiers)
        return try await allEntities().filter { wanted.contains($0.id) }
    }

    func entities(matching string: String) async throws -> [StudioWorkspaceFileEntity] {
        let query = string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let all = try await allEntities()
        guard !query.isEmpty else { return all }
        return all.filter {
            $0.fileName.lowercased().contains(query) || $0.fileExtension.lowercased().contains(query)
        }
    }

    func allEntities() async throws -> [StudioWorkspaceFileEntity] {
        await MainActor.run { Self.collectEntities() }
    }

    func suggestedEntities() async throws -> [StudioWorkspaceFileEntity] {
        try await allEntities()
    }

    @MainActor
    static func collectEntities() -> [StudioWorkspaceFileEntity] {
        guard let studio = ActiveConverterSessionRegistry.shared.activeSession?.viewModel.studioModel else {
            return []
        }
        var entities: [StudioWorkspaceFileEntity] = []
        if let latestOutputs = studio.latestResult?.outputFiles {
            for out in latestOutputs {
                entities.append(StudioWorkspaceFileEntity(url: out.url, isGeneratedOutput: true))
            }
        }
        for url in studio.attachedURLs {
            entities.append(StudioWorkspaceFileEntity(url: url, isGeneratedOutput: false))
        }
        return entities
    }
}

@MainActor
enum StudioSpotlightFileIndexer {
    static let onscreenActivityType = "com.deferare.MyConverter.ViewingStudioFile"
    private static var lastIndexedIDs: Set<String> = []

    static func syncStudioFiles(attachedURLs: [URL], outputURLs: [URL]) {
        let entities = outputURLs.map { StudioWorkspaceFileEntity(url: $0, isGeneratedOutput: true) }
            + attachedURLs.map { StudioWorkspaceFileEntity(url: $0, isGeneratedOutput: false) }
        let currentIDs = Set(entities.map(\.id))
        let removedIDs = Array(lastIndexedIDs.subtracting(currentIDs))
        lastIndexedIDs = currentIDs

        Task.detached(priority: .utility) {
            let index = CSSearchableIndex.default()
            if !removedIDs.isEmpty {
                try? await index.deleteAppEntities(
                    identifiedBy: removedIDs,
                    ofType: StudioWorkspaceFileEntity.self
                )
            }
            if !entities.isEmpty {
                try? await index.indexAppEntities(entities)
            }
        }
    }
}

/// Runs any natural-language Apple Intelligence workflow directly on a specific onscreen or
/// Spotlight-indexed `StudioWorkspaceFileEntity`.
struct RunStudioOnFileEntityIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Run Studio on Active Studio File"
    static let description = IntentDescription(
        "Runs any natural-language AI workflow directly on a file currently open or generated in MyConverter Studio (supports Onscreen Awareness).",
        categoryName: "Studio AI",
        searchKeywords: ["studio", "onscreen", "this file", "summarize", "edit", "convert"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Studio File",
        description: "The attached or generated file in MyConverter Studio."
    )
    var file: StudioWorkspaceFileEntity

    @Parameter(
        title: "Instruction",
        description: "What MyConverter Studio should do with this file."
    )
    var request: String

    static var parameterSummary: some ParameterSummary {
        Summary("Run Studio on \(\.$file) with \(\.$request)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog & ShowsSnippetIntent {
        let ext = file.fileURL.pathExtension
        let type = UTType(filenameExtension: ext) ?? .item
        let intentFile = IntentFile(fileURL: file.fileURL, filename: file.fileName, type: type)

        progress.totalUnitCount = 100
        progress.completedUnitCount = 5
        let intentProgress = progress
        let outcome = try await RunStudioAgentIntent.executeDetailed(
            inputFiles: [intentFile],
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
        let badges = StudioResultSnippetIntent.makeBadges(
            files: outcome.files,
            stepCount: outcome.stepCount
        )
        return .result(
            value: outcome.files,
            dialog: IntentDialog(stringLiteral: outcome.dialog),
            snippetIntent: StudioResultSnippetIntent(
                headline: outcome.actionLabel,
                detail: outcome.dialog,
                badges: badges,
                outputFileCount: outcome.files.count
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension RunStudioOnFileEntityIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension RunStudioOnFileEntityIntent: LongRunningIntent {}

// MARK: - Pick Best Photos Intent (Vision Aesthetics + Face Capture Quality)

struct PickBestPhotosWithStudioIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Pick Best Photos with Studio"
    static let description = IntentDescription(
        "Scores a batch of photos on-device using Vision Image Aesthetics and Face Capture Quality, returning the top-ranked shots and score breakdown.",
        categoryName: "Studio AI",
        searchKeywords: ["best photo", "pick best", "aesthetics", "rank photos", "photo score", "select best shots", "베스트 샷", "잘 나온 사진", "사진 선별", "미학 점수"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Photos",
        description: "The batch of photos to score and rank on-device.",
        supportedContentTypes: [.image]
    )
    var photos: [IntentFile]

    @Parameter(
        title: "Top Count",
        description: "How many top-ranked photos to return (default 3).",
        default: 3,
        inclusiveRange: (1, 10)
    )
    var topCount: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Pick top \(\.$topCount) best photos from \(\.$photos)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog & ShowsSnippetIntent {
        guard !photos.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile("photos")
        }
        progress.totalUnitCount = 100
        progress.completedUnitCount = 15
        progress.localizedDescription = String(localized: "Scoring photos with Vision Aesthetics…")

        let res = try await StudioAdvancedEngines.pickBestPhotos(photos, topCount: topCount)
        let intentFiles = res.outputs.map { file in
            let ext = file.url.pathExtension
            let type = UTType(filenameExtension: ext) ?? .image
            return IntentFile(fileURL: file.url, filename: file.filename, type: type)
        }
        progress.completedUnitCount = 100
        let dialogText = String(localized: "Selected the top \(intentFiles.count) photo(s) from \(photos.count) using Vision Aesthetics.")
        let badges = StudioResultSnippetIntent.makeBadges(files: intentFiles, stepCount: 1)
        return .result(
            value: intentFiles,
            dialog: IntentDialog(stringLiteral: dialogText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Best Photos Selected"),
                detail: res.reportText,
                badges: badges,
                outputFileCount: intentFiles.count
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension PickBestPhotosWithStudioIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension PickBestPhotosWithStudioIntent: LongRunningIntent {}

// MARK: - Highlight PDF Keywords Intent (PDFKit Search + Highlight Annotations)

struct HighlightPDFKeywordsWithStudioIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Highlight Keywords in PDF"
    static let description = IntentDescription(
        "Searches a PDF document for one or more keywords and adds yellow PDF highlight annotations across every matching page.",
        categoryName: "Studio AI",
        searchKeywords: ["highlight pdf", "pdf keyword", "mark pdf", "annotate pdf", "pdf 형광펜", "pdf 하이라이트", "키워드 표시"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "PDF Document",
        description: "The PDF document to search and highlight.",
        supportedContentTypes: [.pdf]
    )
    var pdfFile: IntentFile

    @Parameter(
        title: "Keywords",
        description: "Comma-separated keywords or phrases to highlight in yellow."
    )
    var keywords: String

    static var parameterSummary: some ParameterSummary {
        Summary("Highlight \(\.$keywords) in \(\.$pdfFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        let terms = keywords
            .split(separator: ",")
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !terms.isEmpty else {
            throw StudioAdvancedEngineError.invalidPDF
        }

        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Highlighting keywords in PDF…")

        let res = try await StudioAdvancedEngines.highlightPDFKeywords(pdfFile, keywords: terms)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .pdf)
        progress.completedUnitCount = 100

        let detail = res.matchedPages.isEmpty
            ? String(localized: "No occurrences of \(terms.joined(separator: ", ")) were found.")
            : String(localized: "Highlighted \(res.matchCount) match(es) across page(s) \(res.matchedPages.map(String.init).joined(separator: ", ")).")
        let badges = StudioResultSnippetIntent.makeBadges(files: [outFile], stepCount: 1)

        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "PDF Highlighted"),
                detail: detail,
                badges: badges,
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension HighlightPDFKeywordsWithStudioIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension HighlightPDFKeywordsWithStudioIntent: LongRunningIntent {}

// MARK: - Find Similar / Duplicate Photos Intent (Vision FeaturePrint + Aesthetics)

struct FindSimilarPhotosWithStudioIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Find Similar Photos with Studio"
    static let description = IntentDescription(
        "Clusters near-duplicate or burst photos on-device using Vision FeaturePrint visual similarity and returns the best keeper photo from each group.",
        categoryName: "Studio AI",
        searchKeywords: ["similar photos", "duplicate photos", "burst cleanup", "deduplicate photos", "vision feature print", "비슷한 사진", "중복 사진", "연사 정리", "사진 정리"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Photos",
        description: "The batch of photos to compare for visual similarity.",
        supportedContentTypes: [.image]
    )
    var photos: [IntentFile]

    static var parameterSummary: some ParameterSummary {
        Summary("Find similar photos and keep best shots from \(\.$photos)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog & ShowsSnippetIntent {
        guard photos.count >= 2 else {
            throw StudioAdvancedEngineError.needsAtLeastTwoImages
        }
        progress.totalUnitCount = 100
        progress.completedUnitCount = 15
        progress.localizedDescription = String(localized: "Clustering similar photos with Vision FeaturePrint…")

        let res = try await StudioAdvancedEngines.findSimilarPhotos(photos, maxDistance: 0.65)
        let intentFiles = res.outputs.map { file in
            let ext = file.url.pathExtension
            let type = UTType(filenameExtension: ext) ?? .image
            return IntentFile(fileURL: file.url, filename: file.filename, type: type)
        }
        progress.completedUnitCount = 100
        let dialogText = res.duplicateGroupsCount == 0
            ? String(localized: "All \(intentFiles.count) photos are visually unique.")
            : String(localized: "Found \(res.duplicateGroupsCount) similar photo group(s) and kept \(intentFiles.count) best unique shot(s).")
        let badges = StudioResultSnippetIntent.makeBadges(files: intentFiles, stepCount: 1)
        return .result(
            value: intentFiles,
            dialog: IntentDialog(stringLiteral: dialogText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Similar Photos Clustered"),
                detail: res.reportText,
                badges: badges,
                outputFileCount: intentFiles.count
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension FindSimilarPhotosWithStudioIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension FindSimilarPhotosWithStudioIntent: LongRunningIntent {}

// MARK: - Classify Audio Sounds Intent (Apple SoundAnalysis On-Device Classifier)

struct ClassifyAudioSoundsWithStudioIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Classify Audio Sounds with Studio"
    static let description = IntentDescription(
        "Detects and timestamps 300+ on-device sound events (speech, music, applause, laughter, instruments, nature, etc.) in an audio or video file using on-device SoundAnalysis.",
        categoryName: "Studio AI",
        searchKeywords: ["sound analysis", "classify sounds", "detect sounds", "audio events", "applause", "music detection", "소리 분석", "효과음 찾기", "음향 분류", "오디오 분석"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Audio or Video File",
        description: "The audio or video file to analyze for sound events.",
        supportedContentTypes: [.audio, .movie, .video]
    )
    var mediaFile: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("Classify sounds in \(\.$mediaFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Classifying sound events with Apple SoundAnalysis…")

        let report = try await StudioAdvancedEngines.classifyAudioSounds(mediaFile)
        progress.completedUnitCount = 100

        let dialogText = String(localized: "Finished classifying sound events in \(mediaFile.filename).")
        return .result(
            value: report,
            dialog: IntentDialog(stringLiteral: dialogText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "SoundAnalysis Report"),
                detail: report,
                badges: ["SoundAnalysis", "On-Device"],
                outputFileCount: 0
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension ClassifyAudioSoundsWithStudioIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension ClassifyAudioSoundsWithStudioIntent: LongRunningIntent {}

// MARK: - Detect Video Scenes / Slide Transitions Intent (Vision FeaturePrint)

struct DetectVideoScenesWithStudioIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Detect Video Scenes with Studio"
    static let description = IntentDescription(
        "Detects visual scene cuts or lecture slide transitions in a video on-device using Vision FeaturePrint, returning timestamped chapter keyframes.",
        categoryName: "Studio AI",
        searchKeywords: ["video scenes", "scene detection", "slide transitions", "video chapters", "keyframes", "장면 전환", "슬라이드 캡처", "영상 챕터", "장면 감지"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Video",
        description: "The video file to analyze for scene cuts or slide transitions.",
        supportedContentTypes: [.movie, .video]
    )
    var videoFile: IntentFile

    @Parameter(
        title: "Export Keyframes",
        description: "Whether to export a PNG keyframe for every detected scene or slide.",
        default: true
    )
    var exportKeyframes: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Detect scenes in \(\.$videoFile)") {
            \.$exportKeyframes
        }
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 15
        progress.localizedDescription = String(localized: "Detecting video scenes with Vision FeaturePrint…")

        let res = try await StudioAdvancedEngines.detectVideoScenes(
            videoFile,
            sensitivity: 0.65,
            exportKeyframes: exportKeyframes
        )
        let intentFiles = res.outputs.map { file in
            IntentFile(fileURL: file.url, filename: file.filename, type: .png)
        }
        progress.completedUnitCount = 100
        let dialogText = String(localized: "Detected \(res.sceneCount) scene or slide transition(s) in \(videoFile.filename).")
        let badges = StudioResultSnippetIntent.makeBadges(files: intentFiles, stepCount: 1)
        return .result(
            value: intentFiles,
            dialog: IntentDialog(stringLiteral: dialogText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Video Scenes Detected"),
                detail: res.reportText,
                badges: badges,
                outputFileCount: intentFiles.count
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension DetectVideoScenesWithStudioIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension DetectVideoScenesWithStudioIntent: LongRunningIntent {}

// MARK: - Extract Table to CSV Intent (Vision Spatial OCR)

struct ExtractTableToCSVWithStudioIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Extract Table to CSV with Studio"
    static let description = IntentDescription(
        "Reads a table from one or more photos, screenshots, or scanned PDFs using Vision spatial OCR and saves it as a structured CSV spreadsheet.",
        categoryName: "Studio AI",
        searchKeywords: ["extract table", "image to csv", "ocr table", "spreadsheet from photo", "table ocr", "표 추출", "표 csv", "이미지 엑셀", "스캔 표"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Images or PDF",
        description: "Photos, screenshots, or scanned PDFs containing a table.",
        supportedContentTypes: [.image, .pdf]
    )
    var inputFiles: [IntentFile]

    static var parameterSummary: some ParameterSummary {
        Summary("Extract table to CSV from \(\.$inputFiles)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        guard !inputFiles.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile("an image or PDF containing a table")
        }
        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Extracting table rows with Vision OCR…")

        let res = try await StudioAdvancedEngines.extractTableToCSV(inputFiles)
        let csvFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .commaSeparatedText)
        progress.completedUnitCount = 100

        let dialogText = String(localized: "Extracted \(res.rowCount) table row(s) into \(res.output.filename).")
        let badges = StudioResultSnippetIntent.makeBadges(files: [csvFile], stepCount: 1)
        return .result(
            value: csvFile,
            dialog: IntentDialog(stringLiteral: dialogText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Table Extracted to CSV"),
                detail: res.markdownPreview,
                badges: badges,
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension ExtractTableToCSVWithStudioIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension ExtractTableToCSVWithStudioIntent: LongRunningIntent {}

// MARK: - Make Scanned PDF Searchable Intent (Vision OCR + Invisible CoreGraphics Layer)

struct MakeSearchablePDFWithStudioIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Make Scanned PDF Searchable with Studio"
    static let description = IntentDescription(
        "Runs on-device Vision OCR on a scanned PDF and embeds an invisible searchable & selectable text layer on every page.",
        categoryName: "Studio AI",
        searchKeywords: ["searchable pdf", "ocr pdf", "scanned pdf", "selectable text pdf", "vision ocr", "검색 가능한 pdf", "스캔 pdf ocr", "텍스트 레이어"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "PDF Document",
        description: "The scanned or image-based PDF to make text-searchable.",
        supportedContentTypes: [.pdf]
    )
    var pdfFile: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("Make \(\.$pdfFile) searchable with Vision OCR")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Adding Vision OCR searchable text layer…")

        let res = try await StudioAdvancedEngines.createSearchablePDF(pdfFile)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .pdf)
        progress.completedUnitCount = 100

        let detail = res.ocrPageCount > 0
            ? String(localized: "Embedded searchable OCR text across \(res.ocrPageCount) page(s) (\(res.totalBlocks) text blocks).")
            : String(localized: "This PDF already contains selectable digital text.")
        let badges = StudioResultSnippetIntent.makeBadges(files: [outFile], stepCount: 1)
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Searchable OCR PDF"),
                detail: detail,
                badges: badges,
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension MakeSearchablePDFWithStudioIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension MakeSearchablePDFWithStudioIntent: LongRunningIntent {}

// MARK: - Upscale & Denoise Images Intent (CoreImage Metal GPU)

struct UpscaleImagesWithStudioIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Upscale & Denoise Images with Studio"
    static let description = IntentDescription(
        "Upscales low-resolution photos and screenshots by 2x to 4x while reducing noise and sharpening details on-device with CoreImage.",
        categoryName: "Studio AI",
        searchKeywords: ["upscale", "super resolution", "denoise", "enhance image", "2x", "4x", "sharpen", "업스케일", "화질 개선", "고화질", "노이즈 제거"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Images",
        description: "One or more images to upscale and enhance.",
        supportedContentTypes: [.image]
    )
    var images: [IntentFile]

    @Parameter(
        title: "Scale Factor",
        description: "Upscale multiplier (2.0 or 4.0).",
        default: 2.0,
        inclusiveRange: (1.5, 4.0)
    )
    var scaleFactor: Double

    static var parameterSummary: some ParameterSummary {
        Summary("Upscale \(\.$images) by \(\.$scaleFactor)×")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog & ShowsSnippetIntent {
        guard !images.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile("at least one image")
        }
        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Upscaling & denoising images on GPU…")

        let saved = try await StudioAdvancedEngines.upscaleAndEnhanceImages(images, scaleFactor: scaleFactor, denoise: true)
        let intentFiles = saved.map { file in
            let ext = file.url.pathExtension
            let type = UTType(filenameExtension: ext) ?? .png
            return IntentFile(fileURL: file.url, filename: file.filename, type: type)
        }
        progress.completedUnitCount = 100
        let detail = String(localized: "Upscaled and denoised \(intentFiles.count) image(s) by \(String(format: "%.1fx", scaleFactor)).")
        let badges = StudioResultSnippetIntent.makeBadges(files: intentFiles, stepCount: 1)
        return .result(
            value: intentFiles,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Upscaled Images"),
                detail: detail,
                badges: badges,
                outputFileCount: intentFiles.count
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension UpscaleImagesWithStudioIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension UpscaleImagesWithStudioIntent: LongRunningIntent {}

// MARK: - Remove Video Silence (Auto Jump-Cut) Intent

struct RemoveVideoSilenceWithStudioIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Remove Silent Pauses from Video"
    static let description = IntentDescription(
        "Automatically detects silent dead-air pauses in a video on-device and creates a tight jump-cut MP4 keeping active speech.",
        categoryName: "Studio AI",
        searchKeywords: ["jump cut", "remove silence", "dead air", "auto edit", "cut pauses", "무음 제거", "점프컷", "말 없는 구간", "자동 컷편집"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Video",
        description: "The video to remove silent pauses from.",
        supportedContentTypes: [.movie, .video]
    )
    var videoFile: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("Remove silent pauses from \(\.$videoFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Detecting & cutting silent pauses…")

        let res = try await StudioAdvancedEngines.removeVideoSilence(videoFile)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .mpeg4Movie)
        progress.completedUnitCount = 100

        let detail = String(localized: "Removed \(String(format: "%.1fs", res.removedSeconds)) of silence across \(res.keptSegments) speech segment(s).")
        let badges = StudioResultSnippetIntent.makeBadges(files: [outFile], stepCount: 1)
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Jump-Cut Video"),
                detail: detail,
                badges: badges,
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension RemoveVideoSilenceWithStudioIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension RemoveVideoSilenceWithStudioIntent: LongRunningIntent {}

// MARK: - Inspect Photo EXIF, Camera & GPS Metadata Intent (ImageIO)

struct InspectPhotoEXIFWithStudioIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Inspect Photo EXIF & GPS with Studio"
    static let description = IntentDescription(
        "Reads camera model, lens, focal length, aperture, shutter speed, ISO, color profile, capture timestamp, and GPS coordinates from photos on-device using ImageIO.",
        categoryName: "Studio AI",
        searchKeywords: ["exif", "camera", "lens", "gps", "metadata", "photo info", "iso", "aperture", "카메라", "촬영정보", "메타데이터", "위치정보"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Photos",
        description: "One or more photos to inspect EXIF & GPS metadata from.",
        supportedContentTypes: [.image]
    )
    var photos: [IntentFile]

    static var parameterSummary: some ParameterSummary {
        Summary("Inspect EXIF & GPS metadata for \(\.$photos)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog & ShowsSnippetIntent {
        guard !photos.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile("at least one photo")
        }
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Inspecting photo EXIF & GPS metadata…")

        let report = try await StudioAdvancedEngines.inspectPhotoEXIFMetadata(photos)
        progress.completedUnitCount = 100
        let dialogText = String(localized: "Inspected EXIF metadata for \(photos.count) photo(s).")
        return .result(
            value: report,
            dialog: IntentDialog(stringLiteral: dialogText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Photo EXIF Details"),
                detail: report,
                badges: ["ImageIO", "EXIF"],
                outputFileCount: 0
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension InspectPhotoEXIFWithStudioIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension InspectPhotoEXIFWithStudioIntent: LongRunningIntent {}

// MARK: - 1-Click Privacy Shield Photo Intent (Vision Faces + Sensitive Text + EXIF Scrub)

struct CreatePrivacySafePhotoWithStudioIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Make Photos Privacy-Safe with Studio"
    static let description = IntentDescription(
        "Protects photos before sharing by automatically mosaicking faces, redacting emails/phone numbers/IDs with Vision AI, and stripping all GPS & EXIF metadata on-device.",
        categoryName: "Studio AI",
        searchKeywords: ["privacy", "safe photo", "blur faces", "redact", "strip gps", "exif", "share safely", "개인정보", "모자이크", "프라이버시", "위치제거", "안전공유"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Photos",
        description: "One or more photos to anonymize and scrub before sharing.",
        supportedContentTypes: [.image]
    )
    var photos: [IntentFile]

    @Parameter(
        title: "Use Mosaic Pixellation",
        description: "True for mosaic pixellation on faces, false for soft Gaussian blur.",
        default: true
    )
    var mosaicFaces: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Make \(\.$photos) privacy-safe") {
            \.$mosaicFaces
        }
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog & ShowsSnippetIntent {
        guard !photos.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile("at least one photo")
        }
        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Applying Privacy Shield to photos…")

        let res = try await StudioAdvancedEngines.createPrivacySafeImages(photos, mosaicFaces: mosaicFaces)
        let intentFiles = res.outputs.map { file in
            let ext = file.url.pathExtension
            let type = UTType(filenameExtension: ext) ?? .jpeg
            return IntentFile(fileURL: file.url, filename: file.filename, type: type)
        }
        progress.completedUnitCount = 100
        let detail = String(localized: "Protected \(intentFiles.count) photo(s): anonymized \(res.facesDetected) face(s), redacted \(res.redactedTextRegions) sensitive text region(s), and scrubbed all GPS/EXIF metadata.")
        let badges = StudioResultSnippetIntent.makeBadges(files: intentFiles, stepCount: 3)
        return .result(
            value: intentFiles,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Privacy Shield Ready"),
                detail: detail,
                badges: badges,
                outputFileCount: intentFiles.count
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension CreatePrivacySafePhotoWithStudioIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension CreatePrivacySafePhotoWithStudioIntent: LongRunningIntent {}

// MARK: - Pro Auto-Enhance & Horizon Level Photo Intent (Vision + CoreImage Metal GPU)

struct ProAutoEnhancePhotoWithStudioIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Pro Auto-Enhance & Level Photos with Studio"
    static let description = IntentDescription(
        "Automatically levels tilted horizons with Vision and enhances exposure, white balance, vibrance, and clarity on GPU with CoreImage.",
        categoryName: "Studio AI",
        searchKeywords: ["auto enhance", "pro enhance", "level horizon", "straighten", "color grade", "photo fix", "자동보정", "프로보정", "수평맞추기", "색감보정", "사진보정"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Photos",
        description: "One or more photos to auto-level and enhance.",
        supportedContentTypes: [.image]
    )
    var photos: [IntentFile]

    static var parameterSummary: some ParameterSummary {
        Summary("Auto-level and enhance \(\.$photos)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog & ShowsSnippetIntent {
        guard !photos.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile("at least one photo")
        }
        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Auto-leveling and enhancing photos on GPU…")

        let res = try await StudioAdvancedEngines.proAutoEnhanceImages(photos)
        let intentFiles = res.outputs.map { file in
            let ext = file.url.pathExtension
            let type = UTType(filenameExtension: ext) ?? .jpeg
            return IntentFile(fileURL: file.url, filename: file.filename, type: type)
        }
        progress.completedUnitCount = 100
        let detail = res.leveledCount > 0
            ? String(localized: "Auto-leveled \(res.leveledCount) photo(s) and enhanced color & clarity for \(intentFiles.count) photo(s).")
            : String(localized: "Enhanced exposure, color balance, and clarity for \(intentFiles.count) photo(s).")
        let badges = StudioResultSnippetIntent.makeBadges(files: intentFiles, stepCount: 2)
        return .result(
            value: intentFiles,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Pro Auto-Enhanced"),
                detail: detail,
                badges: badges,
                outputFileCount: intentFiles.count
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension ProAutoEnhancePhotoWithStudioIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension ProAutoEnhancePhotoWithStudioIntent: LongRunningIntent {}

// MARK: - Smart Content & Date Auto-Rename Intent (Vision + ImageIO EXIF + PDFKit)

struct SmartAutoRenameFilesWithStudioIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Smart Auto-Rename Files with Studio"
    static let description = IntentDescription(
        "Automatically renames photos, videos, and PDFs on-device using EXIF capture dates, Vision AI visual subjects, and document titles.",
        categoryName: "Studio AI",
        searchKeywords: ["smart rename", "auto rename", "organize files", "exif date rename", "vision rename", "파일 이름 정리", "스마트 이름 변경", "촬영일 이름", "자동 정리"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Files",
        description: "One or more photos, videos, or PDFs to rename intelligently.",
        supportedContentTypes: [.image, .movie, .video, .pdf, .item]
    )
    var inputFiles: [IntentFile]

    static var parameterSummary: some ParameterSummary {
        Summary("Smart-rename \(\.$inputFiles) by date & content")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog & ShowsSnippetIntent {
        guard !inputFiles.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile("at least one file")
        }
        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Analyzing content & dates for smart rename…")

        let renamed = try await StudioAdvancedEngines.smartAutoRenameFiles(inputFiles)
        let intentFiles = renamed.map { file in
            let ext = file.url.pathExtension
            let type = UTType(filenameExtension: ext) ?? .item
            return IntentFile(fileURL: file.url, filename: file.filename, type: type)
        }
        progress.completedUnitCount = 100
        let detail = String(localized: "Smart-renamed \(intentFiles.count) file(s) using capture date and on-device Vision AI content.")
        let badges = StudioResultSnippetIntent.makeBadges(files: intentFiles, stepCount: 1)
        return .result(
            value: intentFiles,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Smart Auto-Rename"),
                detail: detail,
                badges: badges,
                outputFileCount: intentFiles.count
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension SmartAutoRenameFilesWithStudioIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension SmartAutoRenameFilesWithStudioIntent: LongRunningIntent {}

// MARK: - Animated Image Frame Extractor (ImageIO)

struct ExtractAnimatedFramesWithStudioIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Extract Animated Image Frames in Studio"
    static let description = IntentDescription(
        "Extracts evenly spaced PNG frames from an animated GIF, WebP, or APNG using native ImageIO.",
        categoryName: "Studio",
        searchKeywords: ["gif", "animated", "frames", "extract", "png", "움짤", "프레임"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Animated Image", description: "Animated GIF, WebP, or APNG image.")
    var inputFile: IntentFile

    @Parameter(title: "Maximum Frames", default: 12)
    var maxFrames: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Extract up to \(\.$maxFrames) PNG frames from \(\.$inputFile)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Extracting animated image frames…")

        let res = try await StudioAdvancedEngines.extractAnimatedImageFrames(inputFile, maxFrames: maxFrames)
        let intentFiles = res.outputs.map { file in
            IntentFile(fileURL: file.url, filename: file.filename, type: .png)
        }
        progress.completedUnitCount = 100
        let detail = String(localized: "Extracted \(intentFiles.count) PNG frame(s) from \(inputFile.filename) (\(res.totalFrames) total frames).")
        let badges = StudioResultSnippetIntent.makeBadges(files: intentFiles, stepCount: 1)
        return .result(
            value: intentFiles,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Animated Frames"),
                detail: detail,
                badges: badges,
                outputFileCount: intentFiles.count
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension ExtractAnimatedFramesWithStudioIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension ExtractAnimatedFramesWithStudioIntent: LongRunningIntent {}

// MARK: - Document Sensitive Data Redactor (NSDataDetector)

struct RedactSensitiveDocumentWithStudioIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Redact Sensitive Info in Documents with Studio"
    static let description = IntentDescription(
        "Anonymizes emails, phone numbers, card numbers, and IDs across text, Markdown, CSV, JSON, or subtitle files on-device.",
        categoryName: "Studio",
        searchKeywords: ["redact", "privacy", "anonymize", "pii", "email", "phone", "개인정보", "마스킹"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Documents", description: "One or more text, Markdown, CSV, JSON, or subtitle files.")
    var inputFiles: [IntentFile]

    static var parameterSummary: some ParameterSummary {
        Summary("Redact sensitive personal info in \(\.$inputFiles)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog & ShowsSnippetIntent {
        guard !inputFiles.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile("at least one document")
        }
        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Redacting sensitive personal info…")

        let res = try await StudioAdvancedEngines.redactSensitiveTextInDocuments(inputFiles)
        let intentFiles = res.outputs.map { file in
            let ext = file.url.pathExtension
            let type = UTType(filenameExtension: ext) ?? .plainText
            return IntentFile(fileURL: file.url, filename: file.filename, type: type)
        }
        progress.completedUnitCount = 100
        let detail = String(localized: "Redacted \(res.totalRedactions) sensitive item(s) across \(intentFiles.count) document(s).")
        let badges = StudioResultSnippetIntent.makeBadges(files: intentFiles, stepCount: 1)
        return .result(
            value: intentFiles,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Document Privacy Redact"),
                detail: detail,
                badges: badges,
                outputFileCount: intentFiles.count
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension RedactSensitiveDocumentWithStudioIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension RedactSensitiveDocumentWithStudioIntent: LongRunningIntent {}

// MARK: - On-Device Document Text Analytics (NaturalLanguage)

struct AnalyzeDocumentMetricsWithStudioIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Analyze Document Metrics with Studio"
    static let description = IntentDescription(
        "Computes word count, reading time, language, named entities, and top keywords on-device using NaturalLanguage.",
        categoryName: "Studio",
        searchKeywords: ["word count", "reading time", "keywords", "entities", "analytics", "글자수", "문서분석"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Documents", description: "One or more PDF, text, Markdown, CSV, or subtitle files.")
    var inputFiles: [IntentFile]

    static var parameterSummary: some ParameterSummary {
        Summary("Analyze text metrics and entities in \(\.$inputFiles)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog & ShowsSnippetIntent {
        guard !inputFiles.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile("at least one document")
        }
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Analyzing document text metrics with NaturalLanguage…")

        let report = try await StudioAdvancedEngines.analyzeDocumentTextMetrics(inputFiles)
        progress.completedUnitCount = 100
        let detail = String(localized: "Analyzed word count, reading time, named entities, and keywords with Apple NaturalLanguage.")
        return .result(
            value: report,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Document Analytics"),
                detail: detail,
                badges: ["NaturalLanguage", "\(inputFiles.count) file(s)"],
                outputFileCount: 0
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension AnalyzeDocumentMetricsWithStudioIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension AnalyzeDocumentMetricsWithStudioIntent: LongRunningIntent {}

// MARK: - Retro 35mm Film Date Stamp (ImageIO + CoreGraphics)

struct StampPhotoDateWithStudioIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Stamp Retro Film Date on Photos in Studio"
    static let description = IntentDescription(
        "Stamps each photo with its EXIF capture date in classic warm-amber 35mm film camera LED typography.",
        categoryName: "Studio",
        searchKeywords: ["date", "stamp", "film", "retro", "exif", "photo", "날짜", "스탬프", "필름"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Photos", description: "One or more photos to date-stamp.")
    var inputFiles: [IntentFile]

    static var parameterSummary: some ParameterSummary {
        Summary("Stamp retro film capture date on \(\.$inputFiles)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog & ShowsSnippetIntent {
        guard !inputFiles.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile("at least one image")
        }
        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Stamping retro film capture date…")

        let stamped = try await StudioAdvancedEngines.stampPhotoDateOverlay(inputFiles)
        let intentFiles = stamped.map { file in
            IntentFile(fileURL: file.url, filename: file.filename, type: .jpeg)
        }
        progress.completedUnitCount = 100
        let detail = String(localized: "Stamped retro 35mm film date on \(intentFiles.count) photo(s).")
        let badges = StudioResultSnippetIntent.makeBadges(files: intentFiles, stepCount: 1)
        return .result(
            value: intentFiles,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Film Date Stamp"),
                detail: detail,
                badges: badges,
                outputFileCount: intentFiles.count
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension StampPhotoDateWithStudioIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension StampPhotoDateWithStudioIntent: LongRunningIntent {}

// MARK: - On-Device Document Sentiment & Tone Analyzer (NaturalLanguage)

struct AnalyzeDocumentSentimentWithStudioIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Analyze Document Sentiment & Tone with Studio"
    static let description = IntentDescription(
        "Scores overall and paragraph-level sentiment and emotional tone on-device using NaturalLanguage.",
        categoryName: "Studio",
        searchKeywords: ["sentiment", "tone", "mood", "review", "feedback", "감성", "감정", "어조"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Documents", description: "One or more PDF, text, Markdown, CSV, or subtitle files.")
    var inputFiles: [IntentFile]

    static var parameterSummary: some ParameterSummary {
        Summary("Analyze sentiment and tone of \(\.$inputFiles)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog & ShowsSnippetIntent {
        guard !inputFiles.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile("at least one document")
        }
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Analyzing document sentiment & tone…")

        let report = try await StudioAdvancedEngines.analyzeDocumentSentiment(inputFiles)
        progress.completedUnitCount = 100
        let detail = String(localized: "Analyzed overall tone and paragraph sentiment with Apple NaturalLanguage.")
        return .result(
            value: report,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Sentiment & Tone"),
                detail: detail,
                badges: ["NaturalLanguage", "\(inputFiles.count) file(s)"],
                outputFileCount: 0
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension AnalyzeDocumentSentimentWithStudioIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension AnalyzeDocumentSentimentWithStudioIntent: LongRunningIntent {}

// MARK: - On-Device Privacy & Metadata Exposure Audit Intent (Vision + ImageIO + NSDataDetector)

struct AuditPrivacyWithStudioIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Audit Files for Privacy & Metadata Risks in Studio"
    static let description = IntentDescription(
        "Scans photos, PDFs, and text documents completely on-device using Vision, ImageIO, and NSDataDetector to detect embedded GPS coordinates, visible faces, camera EXIF, or personal contact info.",
        categoryName: "Studio",
        searchKeywords: ["privacy", "audit", "gps", "exif", "faces", "pii", "security", "개인정보", "보안", "위치", "점검", "감사"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Files", description: "One or more photos, PDFs, or text documents to audit.")
    var inputFiles: [IntentFile]

    static var parameterSummary: some ParameterSummary {
        Summary("Audit \(\.$inputFiles) for privacy & metadata risks")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog & ShowsSnippetIntent {
        guard !inputFiles.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile("at least one file")
        }
        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Auditing files on-device for privacy risks…")

        let urls = inputFiles.compactMap(\.fileURL)
        guard !urls.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile("at least one local file")
        }

        let (report, riskCount) = await StudioAttachmentSignalProber.auditPrivacyExposure(for: urls)
        progress.completedUnitCount = 100

        let detail = riskCount == 0
            ? String(localized: "Privacy audit complete: no obvious GPS, face, or personal contact risks found.")
            : String(localized: "Privacy audit found \(riskCount) potential exposure item(s).")
        let badges = [
            riskCount == 0 ? String(localized: "Clean") : String(localized: "\(riskCount) finding(s)"),
            "\(urls.count) file(s)"
        ]
        return .result(
            value: report,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Privacy Audit"),
                detail: report,
                badges: badges,
                outputFileCount: 0
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension AuditPrivacyWithStudioIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension AuditPrivacyWithStudioIntent: LongRunningIntent {}

// MARK: - Smart Content Auto-Rename & ZIP Archive Intent (Vision + ImageIO + PDFKit + Compression)

struct SmartOrganizeAndBundleWithStudioIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Smart Auto-Rename & Bundle Files as ZIP in Studio"
    static let description = IntentDescription(
        "Automatically renames files using EXIF capture dates, Vision AI subjects, and PDF titles, then bundles all organized files into a single clean ZIP archive.",
        categoryName: "Studio",
        searchKeywords: ["organize", "rename", "zip", "bundle", "archive", "vision", "정리", "자동이름", "압축", "묶기"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Files", description: "Files to smart-rename and archive.")
    var inputFiles: [IntentFile]

    @Parameter(title: "Archive Name", description: "Optional ZIP archive filename.", default: "OrganizedBundle")
    var archiveName: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Smart-rename \(\.$inputFiles) and bundle as ZIP") {
            \.$archiveName
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        guard !inputFiles.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile("at least one file")
        }
        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Analyzing content and auto-renaming files…")

        let renamed = try await StudioAdvancedEngines.smartAutoRenameFiles(inputFiles)
        progress.completedUnitCount = 65
        progress.localizedDescription = String(localized: "Creating ZIP archive…")

        let renamedIntents = renamed.map { file in
            let type = UTType(filenameExtension: file.url.pathExtension) ?? .item
            return IntentFile(fileURL: file.url, filename: file.filename, type: type)
        }
        let zipOut = try await StudioAdvancedEngines.createZIPArchive(
            renamedIntents,
            archiveName: archiveName ?? "OrganizedBundle"
        )
        let zipIntentFile = IntentFile(fileURL: zipOut.url, filename: zipOut.filename, type: .zip)
        progress.completedUnitCount = 100

        let detail = String(localized: "Auto-renamed \(renamed.count) file(s) and bundled them into \(zipOut.filename).")
        let badges = StudioResultSnippetIntent.makeBadges(files: [zipIntentFile], stepCount: 2)
        return .result(
            value: zipIntentFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Organized ZIP"),
                detail: detail,
                badges: badges,
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension SmartOrganizeAndBundleWithStudioIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension SmartOrganizeAndBundleWithStudioIntent: LongRunningIntent {}

// MARK: - On-Device Voice Clarity & Broadcast Enhancer Intent

struct EnhanceVoiceClarityWithStudioIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Enhance Voice Clarity with Studio"
    static let description = IntentDescription(
        "Filters low-frequency rumble, boosts spoken vocal presence, and normalizes loudness on-device for podcasts, voice memos, and videos.",
        categoryName: "Studio",
        searchKeywords: ["voice", "clarity", "clean", "audio", "podcast", "speech", "enhance", "음성", "목소리", "선명", "잡음", "보정"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Audio or Video", description: "Audio or video file whose spoken voice should be enhanced.")
    var inputFile: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("Enhance voice clarity in \(\.$inputFile)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Enhancing voice clarity on-device…")

        let res = try await StudioAdvancedEngines.enhanceVoiceClarity(inputFile)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .mpeg4Audio)
        progress.completedUnitCount = 100

        let detail = String(localized: "Enhanced voice clarity and normalized loudness (\(String(format: "%+.1f dB", res.appliedGainDB))) to \(res.output.filename).")
        let badges = StudioResultSnippetIntent.makeBadges(files: [outFile], stepCount: 1)
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Voice Enhanced"),
                detail: detail,
                badges: badges,
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension EnhanceVoiceClarityWithStudioIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension EnhanceVoiceClarityWithStudioIntent: LongRunningIntent {}

// MARK: - Smart Auto-Trim Image Margins Intent

struct TrimImageMarginsWithStudioIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Auto-Trim Image Margins with Studio"
    static let description = IntentDescription(
        "Automatically trims uniform white, black, or transparent outer borders from screenshots, logos, or scanned documents.",
        categoryName: "Studio",
        searchKeywords: ["trim", "crop", "margin", "margins", "whitespace", "border", "screenshot", "여백", "테두리", "자동자르기", "스크린샷"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Images", description: "Images to trim outer margins from.")
    var inputFiles: [IntentFile]

    static var parameterSummary: some ParameterSummary {
        Summary("Auto-trim outer margins from \(\.$inputFiles)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog & ShowsSnippetIntent {
        guard !inputFiles.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile("at least one image")
        }
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Auto-trimming outer image margins…")

        let res = try await StudioAdvancedEngines.trimWhitespaceMargins(inputFiles)
        let outFiles = res.outputs.map { IntentFile(fileURL: $0.url, filename: $0.filename, type: .png) }
        progress.completedUnitCount = 100

        let detail = String(localized: "Auto-trimmed margins on \(res.trimmedCount) of \(outFiles.count) image(s).")
        let badges = StudioResultSnippetIntent.makeBadges(files: outFiles, stepCount: 1)
        return .result(
            value: outFiles,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Trimmed Margins"),
                detail: detail,
                badges: badges,
                outputFileCount: outFiles.count
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension TrimImageMarginsWithStudioIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension TrimImageMarginsWithStudioIntent: LongRunningIntent {}

// MARK: - On-Device Vision Photo Quality & Aesthetics Inspector Intent

struct AnalyzePhotoQualityWithStudioIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Analyze Photo Quality with Vision"
    static let description = IntentDescription(
        "Scores photo aesthetics (0-100), face capture quality, horizon tilt, and resolution on-device using Vision.",
        categoryName: "Studio",
        searchKeywords: ["quality", "aesthetics", "score", "vision", "photo", "analyze", "inspect", "사진품질", "미적점수", "구도", "분석"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Photos", description: "Photos to evaluate with Vision.")
    var inputFiles: [IntentFile]

    static var parameterSummary: some ParameterSummary {
        Summary("Analyze Vision quality of \(\.$inputFiles)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog & ShowsSnippetIntent {
        guard !inputFiles.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile("at least one image")
        }
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Scoring photo aesthetics and composition with Vision…")

        let report = try await StudioAdvancedEngines.analyzePhotoQualityWithVision(inputFiles)
        progress.completedUnitCount = 100

        let detail = String(localized: "Evaluated \(inputFiles.count) photo(s) with Apple Vision Aesthetics & Horizon analysis.")
        return .result(
            value: report,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Photo Quality Report"),
                detail: report,
                badges: ["Vision AI", "\(inputFiles.count) photo(s)"],
                outputFileCount: 0
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension AnalyzePhotoQualityWithStudioIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension AnalyzePhotoQualityWithStudioIntent: LongRunningIntent {}

// MARK: - Vision Multi-Subject Instance Separator Intent

struct SeparateImageSubjectsWithStudioIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Separate Photo Subjects into PNGs"
    static let description = IntentDescription(
        "Detects multiple foreground subjects in a photo using Apple Vision Instance Mask and exports each subject as its own transparent PNG cutout.",
        categoryName: "Studio",
        searchKeywords: ["separate", "subjects", "cutout", "instance", "mask", "vision", "png", "transparent", "피사체", "개별분리", "누끼", "투명"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Images", description: "Photos containing one or more foreground subjects.")
    var inputFiles: [IntentFile]

    static var parameterSummary: some ParameterSummary {
        Summary("Separate foreground subjects from \(\.$inputFiles)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog & ShowsSnippetIntent {
        guard !inputFiles.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile("at least one image")
        }
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Separating foreground subjects with Vision…")

        let result = try await StudioAdvancedEngines.separateForegroundSubjects(inputFiles)
        let outFiles = result.outputs.map { IntentFile(fileURL: $0.url, filename: $0.filename, type: .png) }
        progress.completedUnitCount = 100

        let detail = String(localized: "Separated \(result.subjectCount) subject(s) into \(outFiles.count) transparent PNG file(s).")
        return .result(
            value: outFiles,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Subjects Separated"),
                detail: detail,
                badges: ["Vision AI", "\(outFiles.count) PNG(s)"],
                outputFileCount: outFiles.count
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension SeparateImageSubjectsWithStudioIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension SeparateImageSubjectsWithStudioIntent: LongRunningIntent {}

// MARK: - Accelerate (vDSP) Audio Loudness & Frequency Spectrum Diagnostics Intent

struct AnalyzeAudioLoudnessWithStudioIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Analyze Audio Loudness & Spectrum"
    static let description = IntentDescription(
        "Measures estimated LUFS loudness, True Peak dBFS, dynamic range, clipping, and 3-band vDSP FFT frequency balance on-device.",
        categoryName: "Studio",
        searchKeywords: ["loudness", "lufs", "spectrum", "peak", "audio", "mastering", "fft", "vdsp", "라우드니스", "음량분석", "스펙트럼", "주파수"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Audio or Video", description: "Audio or video files to analyze with Accelerate vDSP.")
    var inputFiles: [IntentFile]

    static var parameterSummary: some ParameterSummary {
        Summary("Analyze loudness and spectrum of \(\.$inputFiles)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog & ShowsSnippetIntent {
        guard !inputFiles.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile("at least one audio or video file")
        }
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Analyzing audio loudness & frequency spectrum with Accelerate…")

        let report = try await StudioAdvancedEngines.analyzeAudioLoudnessAndSpectrum(inputFiles)
        progress.completedUnitCount = 100

        let detail = String(localized: "Analyzed loudness, peak headroom, and 3-band spectrum for \(inputFiles.count) file(s).")
        return .result(
            value: report,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Audio Loudness & Spectrum"),
                detail: report,
                badges: ["Accelerate vDSP", "\(inputFiles.count) file(s)"],
                outputFileCount: 0
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension AnalyzeAudioLoudnessWithStudioIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension AnalyzeAudioLoudnessWithStudioIntent: LongRunningIntent {}

// MARK: - Vision Structured Document -> Markdown Intent (RecognizeDocumentsRequest)

struct ConvertDocumentToMarkdownWithStudioIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Convert Document to Structured Markdown"
    static let description = IntentDescription(
        "Uses Apple Vision Document Recognition to reconstruct headings, tables, lists, and paragraphs from photos or scanned PDFs into a clean Markdown file.",
        categoryName: "Studio",
        searchKeywords: ["markdown", "document", "table", "ocr", "vision", "scan", "pdf", "마크다운", "문서구조", "표추출", "스캔"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Documents or Photos",
        description: "Photos of documents, receipts, screenshots, or scanned PDFs to convert to Markdown.",
        supportedContentTypes: [.image, .pdf, .item]
    )
    var inputFiles: [IntentFile]

    static var parameterSummary: some ParameterSummary {
        Summary("Convert \(\.$inputFiles) to structured Markdown")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        guard !inputFiles.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile("at least one image or PDF")
        }
        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Parsing document layout & tables with Vision…")

        let res = try await StudioModernAppleEngines.convertDocumentToMarkdown(inputFiles)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .plainText)
        progress.completedUnitCount = 100

        let detail = String(localized: "Reconstructed structured Markdown document (\(res.tableCount) table(s), \(res.listCount) list(s)).")
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Structured Document → Markdown"),
                detail: detail,
                badges: ["Vision AI", "MD", res.tableCount > 0 ? "\(res.tableCount) table(s)" : "Document"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension ConvertDocumentToMarkdownWithStudioIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension ConvertDocumentToMarkdownWithStudioIntent: LongRunningIntent {}

// MARK: - On-Device Apple Translation Subtitle & Document Translator Intent (Bilingual SRT Supported)

struct TranslateSubtitlesOrDocOnDeviceIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Translate Subtitles or Document On-Device"
    static let description = IntentDescription(
        "Translates SRT/VTT subtitles (including dual-language bilingual SRT), Markdown, text, or PDF files on-device using Apple Translation.",
        categoryName: "Studio",
        searchKeywords: ["translate", "subtitles", "srt", "bilingual", "dual", "translation", "번역", "자막번역", "이중자막", "한영자막"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "File",
        description: "SRT/VTT subtitle, Markdown, text, PDF, audio, or video file to translate.",
        supportedContentTypes: [.plainText, .pdf, .movie, .video, .audio, .image, .item]
    )
    var inputFile: IntentFile

    @Parameter(title: "Target Language", description: "Target language name or code (e.g. Korean, English, Japanese, ko, en, ja).", default: "English")
    var targetLanguage: String

    @Parameter(title: "Bilingual Subtitles", description: "Keep both original and translated lines together in SRT subtitles.", default: false)
    var bilingualSubtitles: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Translate \(\.$inputFile) into \(\.$targetLanguage)") {
            \.$bilingualSubtitles
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 10
        progress.localizedDescription = String(localized: "Translating on-device with Apple Translation…")
        let intentProgress = progress

        let res = try await StudioModernAppleEngines.translateFileOnDevice(
            [inputFile],
            targetLanguageCode: targetLanguage,
            bilingualSubtitles: bilingualSubtitles,
            onSubProgress: { frac in
                Task { @MainActor in
                    intentProgress.completedUnitCount = max(10, min(95, Int64((frac * 90.0).rounded())))
                }
            }
        )
        let outType = UTType(filenameExtension: res.output.url.pathExtension) ?? .plainText
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: outType)
        progress.completedUnitCount = 100

        let engineName = res.usedAppleTranslation ? "Apple Translation" : "Apple Intelligence"
        let detail = bilingualSubtitles
            ? String(localized: "Created bilingual subtitles (\(res.segmentCount) cues) with \(engineName).")
            : String(localized: "Translated \(res.segmentCount) segment(s) with \(engineName).")
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: bilingualSubtitles ? String(localized: "Bilingual Subtitles (.srt)") : String(localized: "On-Device Translation"),
                detail: detail,
                badges: [engineName, res.output.fileExtension],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension TranslateSubtitlesOrDocOnDeviceIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension TranslateSubtitlesOrDocOnDeviceIntent: LongRunningIntent {}

// MARK: - Apple Intelligence Image Playground Generator & Photo Style Remix Intent

enum StudioImagePlaygroundStyleChoice: String, AppEnum {
    case illustration
    case animation
    case sketch

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Image Playground Style")
    static let caseDisplayRepresentations: [StudioImagePlaygroundStyleChoice: DisplayRepresentation] = [
        .illustration: "Illustration",
        .animation: "3D Animation",
        .sketch: "Sketch"
    ]
}

struct GenerateImagePlaygroundArtWithStudioIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Create Artwork with Image Playground"
    static let description = IntentDescription(
        "Generates on-device artwork or remixes a reference photo in Illustration, Animation, or Sketch style using Apple Intelligence Image Playground.",
        categoryName: "Studio",
        searchKeywords: ["image playground", "artwork", "illustration", "animation", "sketch", "generate image", "일러스트", "그림생성", "이미지생성"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Concept", description: "Visual description of the artwork to create.")
    var concept: String

    @Parameter(title: "Style", default: .illustration)
    var style: StudioImagePlaygroundStyleChoice

    @Parameter(title: "Reference Photo", description: "Optional photo to remix into the selected art style.", supportedContentTypes: [.image])
    var referencePhoto: IntentFile?

    static var parameterSummary: some ParameterSummary {
        Summary("Generate \(\.$style) artwork of \(\.$concept)") {
            \.$referencePhoto
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Creating artwork with Image Playground…")

        let out = try await StudioModernAppleEngines.generateImagePlaygroundArt(
            prompt: concept,
            style: style.rawValue,
            referenceImageFile: referencePhoto
        )
        let outFile = IntentFile(fileURL: out.url, filename: out.filename, type: .png)
        progress.completedUnitCount = 100

        let detail = referencePhoto != nil
            ? String(localized: "Remixed photo in \(style.rawValue) style with Image Playground.")
            : String(localized: "Generated \(style.rawValue) artwork with Image Playground.")
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Image Playground"),
                detail: detail,
                badges: ["Image Playground", "PNG"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension GenerateImagePlaygroundArtWithStudioIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension GenerateImagePlaygroundArtWithStudioIntent: LongRunningIntent {}

// MARK: - Apple Intelligence Content Tagging Intent (`SystemLanguageModel(useCase: .contentTagging)`)

struct TagContentWithStudioIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Extract Topics & Tags with Apple Intelligence"
    static let description = IntentDescription(
        "Uses Apple Intelligence's specialized Content Tagging Foundation Model to classify files and extract semantic topics and search keywords on-device.",
        categoryName: "Studio",
        searchKeywords: ["tags", "topics", "keywords", "classify", "content tagging", "spotlight", "태그", "키워드", "주제분류"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Files",
        description: "Documents, PDFs, images, audio, or video files to classify and tag.",
        supportedContentTypes: [.pdf, .image, .plainText, .audio, .movie, .video, .item]
    )
    var inputFiles: [IntentFile]

    static var parameterSummary: some ParameterSummary {
        Summary("Extract topics and tags from \(\.$inputFiles)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[String]> & ProvidesDialog & ShowsSnippetIntent {
        guard !inputFiles.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile("at least one file")
        }
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Extracting semantic topics & tags with Apple Intelligence…")

        let res = try await StudioModernAppleEngines.tagContentWithAppleIntelligence(inputFiles)
        progress.completedUnitCount = 100

        return .result(
            value: res.tags,
            dialog: IntentDialog(stringLiteral: res.report),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Semantic Content Tagging"),
                detail: res.report,
                badges: ["Content Tagging", "\(res.tags.count) tags"],
                outputFileCount: 0
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension TagContentWithStudioIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension TagContentWithStudioIntent: LongRunningIntent {}

// MARK: - Vision 26 + Apple Intelligence Structured Document -> JSON Extractor Intent

struct ExtractStructuredDocumentJSONIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Extract Structured Data (JSON) with Studio"
    static let description = IntentDescription(
        "Uses Apple Vision 26 Document Recognition and on-device Apple Intelligence to extract receipts, invoices, forms, or tickets into clean structured JSON.",
        categoryName: "Studio",
        searchKeywords: ["json", "receipt", "invoice", "form", "extract", "structured data", "vision", "영수증", "구조화", "데이터 추출"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Documents or Photos",
        description: "Receipt photos, invoices, forms, screenshots, or PDFs to parse into JSON.",
        supportedContentTypes: [.image, .pdf, .plainText, .item]
    )
    var inputFiles: [IntentFile]

    static var parameterSummary: some ParameterSummary {
        Summary("Extract structured JSON data from \(\.$inputFiles)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        guard !inputFiles.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile("at least one document or photo")
        }
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Extracting structured JSON with Vision & Apple Intelligence…")

        let res = try await StudioModernAppleEngines.extractStructuredDocumentJSON(inputFiles)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .json)
        progress.completedUnitCount = 100

        let detail = String(localized: "Extracted \(res.fieldCount) structured field(s) into \(res.output.filename).")
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Structured Data (JSON)"),
                detail: res.report,
                badges: ["Vision 26", "JSON", "\(res.fieldCount) fields"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension ExtractStructuredDocumentJSONIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension ExtractStructuredDocumentJSONIntent: LongRunningIntent {}

// MARK: - Speech + Apple Intelligence Timestamped Media Chapters & Brief Intent

struct GenerateMediaChaptersIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Generate Media Chapters & Brief with Studio"
    static let description = IntentDescription(
        "Transcribes spoken audio or video and uses on-device Apple Intelligence to create YouTube/podcast-ready timestamped chapters and key takeaways.",
        categoryName: "Studio",
        searchKeywords: ["chapters", "timestamps", "youtube", "podcast", "summary", "brief", "챕터", "타임스탬프", "요약"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Audio, Video, or Subtitle File",
        description: "Video, audio recording, or SRT/VTT file to organize into timestamped chapters.",
        supportedContentTypes: [.movie, .video, .audio, .plainText, .item]
    )
    var inputFile: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("Generate timestamped chapters from \(\.$inputFile)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 15
        progress.localizedDescription = String(localized: "Generating timestamped chapters with Apple Intelligence…")

        let res = try await StudioModernAppleEngines.generateMediaChaptersAndBrief([inputFile])
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .plainText)
        progress.completedUnitCount = 100

        let detail = String(localized: "Generated \(res.chapterCount) timestamped chapter(s) and brief in \(res.output.filename).")
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Chapters & Brief"),
                detail: detail,
                badges: ["Apple Intelligence", "\(res.chapterCount) chapters", "MD"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension GenerateMediaChaptersIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension GenerateMediaChaptersIntent: LongRunningIntent {}

// MARK: - Vision Instance Mask + CoreImage Studio Lighting Backdrop Intent

enum StudioBackdropStyleChoice: String, AppEnum {
    case studioGray
    case warmSunset
    case midnight
    case oceanMist
    case cleanWhite

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Studio Backdrop Style")
    static let caseDisplayRepresentations: [StudioBackdropStyleChoice: DisplayRepresentation] = [
        .studioGray: "Studio Neutral Gray",
        .warmSunset: "Warm Sunset Glow",
        .midnight: "Midnight Editorial",
        .oceanMist: "Ocean Mist",
        .cleanWhite: "Clean Studio White"
    ]
}

struct ApplyStudioPortraitBackdropIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Apply Studio Lighting Backdrop"
    static let description = IntentDescription(
        "Separates foreground subjects using Apple Vision Instance Mask and composites them onto a radial studio-lit gradient backdrop with soft depth shadow.",
        categoryName: "Studio",
        searchKeywords: ["studio", "backdrop", "portrait", "lighting", "background", "vision", "스튜디오 배경", "조명 배경", "프로필"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Photos",
        description: "Portrait or product photos to composite onto a studio-lit backdrop.",
        supportedContentTypes: [.image]
    )
    var inputFiles: [IntentFile]

    @Parameter(title: "Backdrop Style", default: .studioGray)
    var style: StudioBackdropStyleChoice

    static var parameterSummary: some ParameterSummary {
        Summary("Apply \(\.$style) studio backdrop to \(\.$inputFiles)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog & ShowsSnippetIntent {
        guard !inputFiles.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile("at least one photo")
        }
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Compositing studio lighting backdrop with Vision…")

        let outputs = try await StudioModernAppleEngines.applyStudioPortraitBackdrop(inputFiles, style: style.rawValue)
        let intentOutputs = outputs.map { IntentFile(fileURL: $0.url, filename: $0.filename, type: .jpeg) }
        progress.completedUnitCount = 100

        let detail = String(localized: "Applied studio lighting backdrop to \(outputs.count) photo(s).")
        return .result(
            value: intentOutputs,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Studio Lighting Backdrop"),
                detail: detail,
                badges: ["Vision Mask", "CoreImage", "\(outputs.count) JPG"],
                outputFileCount: outputs.count
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension ApplyStudioPortraitBackdropIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension ApplyStudioPortraitBackdropIntent: LongRunningIntent {}

// MARK: - Vision 26 + Apple Intelligence Multi-Document Comparison & Diff Intent

struct CompareDocumentsWithAIIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Compare Documents with Studio AI"
    static let description = IntentDescription(
        "Reads 2 or more PDFs, document photos, or text files with Vision 26 and generates a structured comparison and differences report using on-device Apple Intelligence.",
        categoryName: "Studio",
        searchKeywords: ["compare", "diff", "documents", "pdf", "contract", "비교", "차이점", "문서 비교"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Documents or Photos",
        description: "Two or more PDFs, document photos, or text files to compare.",
        supportedContentTypes: [.pdf, .image, .plainText, .item]
    )
    var inputFiles: [IntentFile]

    static var parameterSummary: some ParameterSummary {
        Summary("Compare \(\.$inputFiles) with Studio AI")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        guard inputFiles.count >= 2 else {
            throw StudioAdvancedEngineError.missingRequiredFile("at least two documents to compare")
        }
        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Comparing documents with Vision & Apple Intelligence…")

        let res = try await StudioModernAppleEngines.compareDocumentsWithAI(inputFiles)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .plainText)
        progress.completedUnitCount = 100

        let detail = String(localized: "Compared \(inputFiles.count) documents and found \(res.diffCount) key difference(s) in \(res.output.filename).")
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "AI Document Comparison"),
                detail: detail,
                badges: ["Apple Intelligence", "\(res.diffCount) diffs", "MD"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension CompareDocumentsWithAIIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension CompareDocumentsWithAIIntent: LongRunningIntent {}

// MARK: - Vision Instance Mask + CoreImage Selective Color Pop Intent

struct ApplySelectiveColorPopIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Apply Selective Color Pop to Photos"
    static let description = IntentDescription(
        "Keeps foreground subjects in vivid full color while turning the background into crisp monochrome noir using Apple Vision Instance Mask and Metal CoreImage.",
        categoryName: "Studio",
        searchKeywords: ["color pop", "selective color", "monochrome background", "portrait", "컬러 팝", "배경 흑백", "피사체 강조"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Photos",
        description: "Photos to keep the subject in color with a monochrome background.",
        supportedContentTypes: [.image]
    )
    var inputFiles: [IntentFile]

    static var parameterSummary: some ParameterSummary {
        Summary("Apply selective color pop to \(\.$inputFiles)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog & ShowsSnippetIntent {
        guard !inputFiles.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile("at least one photo")
        }
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Applying selective color pop with Vision…")

        let outputs = try await StudioModernAppleEngines.applySelectiveColorPop(inputFiles)
        let intentOutputs = outputs.map { IntentFile(fileURL: $0.url, filename: $0.filename, type: .jpeg) }
        progress.completedUnitCount = 100

        let detail = String(localized: "Applied selective color pop to \(outputs.count) photo(s).")
        return .result(
            value: intentOutputs,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Selective Color Pop"),
                detail: detail,
                badges: ["Vision Mask", "CoreImage", "\(outputs.count) JPG"],
                outputFileCount: outputs.count
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension ApplySelectiveColorPopIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension ApplySelectiveColorPopIntent: LongRunningIntent {}

// MARK: - Vision 26 + Apple Intelligence Document Risk Audit & Action Plan Intent

struct AuditDocumentRisksIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Audit Document Risks & Action Items"
    static let description = IntentDescription(
        "Audits contracts, proposals, or policies on-device using Vision 26 and Apple Intelligence to highlight key risks, deadlines, terms, and concrete action items.",
        categoryName: "Studio",
        searchKeywords: ["audit", "risk", "contract", "review", "action items", "deadlines", "리스크", "계약서 검토", "주의사항"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Document or Photo",
        description: "PDF, document photo, or text file to audit for risks and action items.",
        supportedContentTypes: [.pdf, .image, .plainText, .item]
    )
    var inputFiles: [IntentFile]

    static var parameterSummary: some ParameterSummary {
        Summary("Audit \(\.$inputFiles) for risks and action items")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        guard !inputFiles.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile("at least one document")
        }
        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Auditing document risks and obligations with Apple Intelligence…")

        let res = try await StudioModernAppleEngines.auditDocumentRisksAndActions(inputFiles)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .plainText)
        progress.completedUnitCount = 100

        let detail = String(localized: "Audited document: \(res.riskCount) risk(s) and \(res.actionCount) action item(s) saved to \(res.output.filename).")
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Document Risk Audit"),
                detail: detail,
                badges: ["Apple Intelligence", "\(res.riskCount) risks", "\(res.actionCount) actions"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension AuditDocumentRisksIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension AuditDocumentRisksIntent: LongRunningIntent {}

// MARK: - Vision Saliency & Face-Aware Multi-Aspect Social Crop Pack Intent

struct GenerateSocialCropPackIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Create Social Media Crop Pack"
    static let description = IntentDescription(
        "Uses Apple Vision face detection and attention saliency with Metal CoreImage to generate a 4-aspect social crop pack (1:1, 4:5, 9:16, 16:9) from a single photo.",
        categoryName: "Studio",
        searchKeywords: ["social pack", "instagram", "crop", "aspect ratio", "1:1", "4:5", "9:16", "16:9", "소셜 팩", "비율별 크롭", "인스타"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Photos",
        description: "One or more photos to crop into 1:1, 4:5, 9:16, and 16:9 social formats.",
        supportedContentTypes: [.image]
    )
    var inputFiles: [IntentFile]

    static var parameterSummary: some ParameterSummary {
        Summary("Create 1:1, 4:5, 9:16, and 16:9 social crop pack from \(\.$inputFiles)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog & ShowsSnippetIntent {
        guard !inputFiles.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile("at least one photo")
        }
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Framing social crop pack with Vision Saliency…")

        let outputs = try await StudioModernAppleEngines.generateSocialCropPack(inputFiles)
        let intentOutputs = outputs.map { IntentFile(fileURL: $0.url, filename: $0.filename, type: .jpeg) }
        progress.completedUnitCount = 100

        let detail = String(localized: "Generated \(outputs.count) smart-framed social crop(s) (1:1, 4:5, 9:16, 16:9).")
        return .result(
            value: intentOutputs,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Social Crop Pack"),
                detail: detail,
                badges: ["Vision Saliency", "4 Ratios", "\(outputs.count) JPG"],
                outputFileCount: outputs.count
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension GenerateSocialCropPackIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension GenerateSocialCropPackIntent: LongRunningIntent {}

// MARK: - Vision 26 + Apple Intelligence Smart Share / Email Draft Intent

struct DraftShareMessageIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Draft Share Email or Message from File"
    static let description = IntentDescription(
        "Reads a PDF, document photo, audio/video recording, or text file on-device and drafts a ready-to-send email or share message using Apple Intelligence.",
        categoryName: "Studio",
        searchKeywords: ["email", "draft", "message", "share", "reply", "이메일 초안", "공유 메시지", "메일 작성"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Files",
        description: "PDF, document photo, recording, or text file to summarize into a shareable email draft.",
        supportedContentTypes: [.pdf, .image, .audio, .movie, .plainText, .item]
    )
    var inputFiles: [IntentFile]

    @Parameter(title: "Tone Hint", description: "Optional tone such as polite, concise, or casual.")
    var toneHint: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Draft share email from \(\.$inputFiles)") {
            \.$toneHint
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        guard !inputFiles.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile("at least one file")
        }
        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Drafting ready-to-send message with Apple Intelligence…")

        let res = try await StudioModernAppleEngines.draftReplyOrShareMessage(inputFiles, toneHint: toneHint)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .plainText)
        progress.completedUnitCount = 100

        let detail = String(localized: "Drafted ready-to-send message: \(res.subject)")
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "AI Share Draft"),
                detail: detail,
                badges: ["Apple Intelligence", "MD"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension DraftShareMessageIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension DraftShareMessageIntent: LongRunningIntent {}

// MARK: - Vision Document Segmentation + CoreImage Clean Scan Enhancer Intent

struct EnhanceDocumentScanIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Enhance Clean Document Scan"
    static let description = IntentDescription(
        "Detects document boundaries with Apple Vision, rectifies perspective, removes shadows, and sharpens text into a print-ready clean scan.",
        categoryName: "Studio",
        searchKeywords: ["scan", "document", "receipt", "whiteboard", "clean scan", "binarize", "문서 스캔", "영수증 보정", "그림자 제거"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Document Photos",
        description: "Photos of receipts, contracts, whiteboards, or book pages to turn into crisp scans.",
        supportedContentTypes: [.image]
    )
    var inputFiles: [IntentFile]

    @Parameter(title: "High-Contrast Black & White", default: false)
    var monochrome: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Enhance clean document scan of \(\.$inputFiles)") {
            \.$monochrome
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog & ShowsSnippetIntent {
        guard !inputFiles.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile("at least one document photo")
        }
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Rectifying and enhancing document scan with Vision…")

        let res = try await StudioModernAppleEngines.enhanceCleanDocumentScan(inputFiles, monochrome: monochrome)
        let intentOutputs = res.outputs.map { IntentFile(fileURL: $0.url, filename: $0.filename, type: .jpeg) }
        progress.completedUnitCount = 100

        let detail = String(localized: "Enhanced \(res.outputs.count) clean document scan(s) (\(res.rectifiedCount) perspective-rectified).")
        return .result(
            value: intentOutputs,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Clean Document Scan"),
                detail: detail,
                badges: ["Vision Scan", "CoreImage", "\(res.outputs.count) JPG"],
                outputFileCount: res.outputs.count
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension EnhanceDocumentScanIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension EnhanceDocumentScanIntent: LongRunningIntent {}

// MARK: - 158. Extract Calendar Event (.ics) from Poster, Ticket, PDF, or Voice Note

struct ExtractSmartCalendarEventIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Extract Smart Calendar Event with Apple Intelligence"
    static let description = IntentDescription(
        "Reads an invitation poster, ticket screenshot, PDF itinerary, email, or voice note on-device with Vision and Apple Intelligence and creates a ready-to-import Apple Calendar (.ics) event.",
        categoryName: "Studio AI"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Files",
        description: "Invitation image, ticket screenshot, PDF, text document, or audio/video note.",
        supportedContentTypes: [.image, .pdf, .plainText, .text, .audio, .movie]
    )
    var inputFiles: [IntentFile]

    static var parameterSummary: some ParameterSummary {
        Summary("Extract smart calendar event from \(\.$inputFiles)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        guard !inputFiles.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile("at least one file")
        }
        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Extracting calendar event with Apple Intelligence…")

        let res = try await StudioModernAppleEngines.extractCalendarEventFromContent(inputFiles)
        let intentOutput = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .calendarEvent)
        progress.completedUnitCount = 100

        return .result(
            value: intentOutput,
            dialog: IntentDialog(stringLiteral: res.summary),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Calendar Event"),
                detail: res.summary,
                badges: ["Apple Intelligence", "ICS"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension ExtractSmartCalendarEventIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension ExtractSmartCalendarEventIntent: LongRunningIntent {}

// MARK: - 159. Smart Video Thumbnail Pack (Top 3 Vision-Scored Hero Frames)

struct GenerateSmartVideoThumbnailPackIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Generate Smart Video Thumbnail Pack"
    static let description = IntentDescription(
        "Scores video frames on-device using Apple Vision face detection, attention saliency, and edge sharpness to export the top 3 hero thumbnails.",
        categoryName: "Studio AI"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Video",
        description: "Video file to extract top AI-scored hero thumbnails from.",
        supportedContentTypes: [.movie, .mpeg4Movie, .quickTimeMovie]
    )
    var inputFile: IntentFile

    @Parameter(title: "Thumbnail Count", default: 3)
    var count: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Generate \(\.$count) smart thumbnails from \(\.$inputFile)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 15
        progress.localizedDescription = String(localized: "Scoring sharpest video hero frames with Vision AI…")

        let outputs = try await StudioModernAppleEngines.generateSmartVideoThumbnailPack(inputFile, count: count)
        let intentOutputs = outputs.map { IntentFile(fileURL: $0.url, filename: $0.filename, type: .jpeg) }
        progress.completedUnitCount = 100

        let detail = String(localized: "Selected \(outputs.count) sharpest hero thumbnail(s) using Vision AI.")
        return .result(
            value: intentOutputs,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Smart Thumbnail Pack"),
                detail: detail,
                badges: ["Vision AI", "\(outputs.count) JPG"],
                outputFileCount: outputs.count
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension GenerateSmartVideoThumbnailPackIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension GenerateSmartVideoThumbnailPackIntent: LongRunningIntent {}

// MARK: - 160. Interactive Study Sheet & Quiz (.html)

struct GenerateInteractiveStudySheetIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Create Interactive Study Sheet & Quiz"
    static let description = IntentDescription(
        "Turns lecture PDFs, note photos, or recordings into an interactive HTML study guide with flip flashcards and clickable self-check quizzes using Apple Intelligence.",
        categoryName: "Studio AI"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Study Material",
        description: "Lecture PDF, note photo, text document, or audio/video recording.",
        supportedContentTypes: [.pdf, .image, .plainText, .text, .audio, .movie]
    )
    var inputFiles: [IntentFile]

    static var parameterSummary: some ParameterSummary {
        Summary("Create interactive study sheet from \(\.$inputFiles)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        guard !inputFiles.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile("at least one study file")
        }
        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Building interactive flashcards & quiz with Apple Intelligence…")

        let res = try await StudioModernAppleEngines.generateInteractiveStudySheetHTML(inputFiles)
        let intentOutput = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .html)
        progress.completedUnitCount = 100

        let detail = String(localized: "Built interactive study guide '\(res.title)' with \(res.cardCount) flashcards and \(res.quizCount) quiz questions.")
        return .result(
            value: intentOutput,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Interactive Study Guide"),
                detail: detail,
                badges: ["Apple Intelligence", "HTML"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension GenerateInteractiveStudySheetIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension GenerateInteractiveStudySheetIntent: LongRunningIntent {}

// MARK: - 161. Cinematic Depth Bokeh Portrait

struct ApplyCinematicDepthFocusIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Apply Cinematic Depth Bokeh"
    static let description = IntentDescription(
        "Isolates the foreground subject with Apple Vision Instance Mask and applies optical shallow-depth-of-field bokeh blur to the background.",
        categoryName: "Studio AI"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Photos",
        description: "Photos to apply cinematic portrait bokeh depth focus to.",
        supportedContentTypes: [.image]
    )
    var inputFiles: [IntentFile]

    @Parameter(title: "Bokeh Blur Radius", default: 18.0)
    var blurRadius: Double

    static var parameterSummary: some ParameterSummary {
        Summary("Apply cinematic depth bokeh to \(\.$inputFiles)") {
            \.$blurRadius
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog & ShowsSnippetIntent {
        guard !inputFiles.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile("at least one photo")
        }
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Rendering optical depth bokeh with Vision AI…")

        let outputs = try await StudioModernAppleEngines.applyCinematicDepthFocus(inputFiles, blurRadius: blurRadius)
        let intentOutputs = outputs.map { IntentFile(fileURL: $0.url, filename: $0.filename, type: .jpeg) }
        progress.completedUnitCount = 100

        let detail = String(localized: "Applied cinematic depth bokeh to \(outputs.count) photo(s).")
        return .result(
            value: intentOutputs,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Cinematic Depth Focus"),
                detail: detail,
                badges: ["Vision Mask", "CoreImage", "\(outputs.count) JPG"],
                outputFileCount: outputs.count
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension ApplyCinematicDepthFocusIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension ApplyCinematicDepthFocusIntent: LongRunningIntent {}

// MARK: - Create Depth-Layered Magazine Cover Poster Intent (Vision Mask + CoreText + FoundationModels)

struct CreateDepthCoverPosterIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Create Depth-Layered Magazine Cover Poster"
    static let description = IntentDescription(
        "Creates an Apple Lock Screen / News+ style depth-layered cover poster with bold editorial typography placed behind the foreground subject using Vision Instance Mask and Apple Intelligence.",
        categoryName: "Studio AI",
        searchKeywords: ["magazine cover", "depth poster", "editorial poster", "lock screen depth", "매거진 커버", "깊이 포스터", "잡지 표지"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Photos",
        description: "Photos to transform into depth-layered editorial cover posters.",
        supportedContentTypes: [.image]
    )
    var inputFiles: [IntentFile]

    @Parameter(title: "Headline")
    var headline: String?

    @Parameter(title: "Subtitle")
    var subtitle: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Create depth-layered cover poster from \(\.$inputFiles)") {
            \.$headline
            \.$subtitle
        }
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog & ShowsSnippetIntent {
        guard !inputFiles.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile("at least one photo")
        }
        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Composing depth-layered magazine cover with Vision AI…")

        let outputs = try await StudioModernAppleEngines.generateDepthCoverPoster(
            inputFiles,
            customHeadline: headline,
            customSubtitle: subtitle
        )
        let intentOutputs = outputs.map { IntentFile(fileURL: $0.url, filename: $0.filename, type: .jpeg) }
        progress.completedUnitCount = 100

        let detail = String(localized: "Created \(outputs.count) depth-layered editorial cover poster(s).")
        return .result(
            value: intentOutputs,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Depth-Layered Cover Poster"),
                detail: detail,
                badges: ["Vision Mask", "Apple Intelligence", "\(outputs.count) JPG"],
                outputFileCount: outputs.count
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension CreateDepthCoverPosterIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension CreateDepthCoverPosterIntent: LongRunningIntent {}

// MARK: - Create Interactive Executive Briefing Micro-Site Intent (Vision 26 / Speech + FoundationModels)

struct CreateInteractiveBriefingIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Create Interactive Executive Briefing Webpage"
    static let description = IntentDescription(
        "Transforms any PDF, meeting recording, video, or document into a self-contained offline Liquid Glass interactive briefing webpage (.html) with KPI cards, collapsible findings, and a live action checklist.",
        categoryName: "Studio AI",
        searchKeywords: ["executive briefing", "interactive report", "briefing html", "dashboard", "브리핑 웹페이지", "인터랙티브 리포트", "요약 웹페이지"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Source Files",
        description: "PDF, document, audio, video, or image to turn into an interactive briefing webpage.",
        supportedContentTypes: [.pdf, .image, .audio, .movie, .plainText, .commaSeparatedText, .json]
    )
    var inputFiles: [IntentFile]

    static var parameterSummary: some ParameterSummary {
        Summary("Create interactive executive briefing from \(\.$inputFiles)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        guard !inputFiles.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile("a document, PDF, audio, or video")
        }
        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Building interactive executive briefing webpage with Apple Intelligence…")

        let res = try await StudioModernAppleEngines.generateInteractiveBriefingHTML(inputFiles)
        let htmlFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .html)
        progress.completedUnitCount = 100

        let detail = String(localized: "Created interactive briefing '\(res.title)' with \(res.metricCount) KPIs and \(res.actionCount) action items.")
        return .result(
            value: htmlFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Interactive Executive Briefing"),
                detail: detail,
                badges: ["Apple Intelligence", "HTML", "\(res.metricCount) KPIs"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension CreateInteractiveBriefingIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension CreateInteractiveBriefingIntent: LongRunningIntent {}

// MARK: - Create Product Studio Packshot Intent (Vision Foreground Mask + Grounded Contact Shadow)

struct CreateProductStudioShotIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Create Product Studio Packshot"
    static let description = IntentDescription(
        "Cuts out a product from a casual photo via Vision Instance Mask and places it onto a clean studio sweep backdrop with a grounded elliptical contact shadow.",
        categoryName: "Studio AI",
        searchKeywords: ["product shot", "packshot", "ecommerce photo", "studio product", "제품 사진", "상품 촬영", "스튜디오 컷"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Product Photos",
        description: "Photos of products or objects to turn into studio packshots.",
        supportedContentTypes: [.image]
    )
    var inputFiles: [IntentFile]

    @Parameter(title: "Backdrop Style", default: "clean")
    var style: String

    static var parameterSummary: some ParameterSummary {
        Summary("Create product studio packshot from \(\.$inputFiles)") {
            \.$style
        }
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog & ShowsSnippetIntent {
        guard !inputFiles.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile("at least one product photo")
        }
        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Rendering product studio packshot with Vision AI…")

        let outputs = try await StudioModernAppleEngines.generateProductStudioPackshot(inputFiles, style: style)
        let intentOutputs = outputs.map { IntentFile(fileURL: $0.url, filename: $0.filename, type: .jpeg) }
        progress.completedUnitCount = 100

        let detail = String(localized: "Rendered \(outputs.count) product studio packshot(s) with grounded shadow.")
        return .result(
            value: intentOutputs,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Product Studio Packshot"),
                detail: detail,
                badges: ["Vision Mask", "Studio Sweep", "\(outputs.count) JPG"],
                outputFileCount: outputs.count
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension CreateProductStudioShotIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension CreateProductStudioShotIntent: LongRunningIntent {}

// MARK: - Extract Batch Expense Ledger CSV Intent (Vision 26 + FoundationModels)

struct ExtractExpenseLedgerIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Extract Expense Ledger CSV"
    static let description = IntentDescription(
        "Extracts dates, merchants, categories, and totals from one or more receipt or invoice photos and PDFs into an import-ready expense ledger CSV.",
        categoryName: "Studio AI",
        searchKeywords: ["expense ledger", "receipt csv", "invoice tracker", "지출 장부", "영수증 정산", "경비 CSV"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Receipts or Invoices",
        description: "Receipt photos, PDFs, or text documents to extract into an expense ledger CSV.",
        supportedContentTypes: [.image, .pdf, .plainText]
    )
    var inputFiles: [IntentFile]

    static var parameterSummary: some ParameterSummary {
        Summary("Extract expense ledger CSV from \(\.$inputFiles)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        guard !inputFiles.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile("at least one receipt or invoice")
        }
        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Extracting receipts & invoices into expense ledger CSV…")

        let res = try await StudioModernAppleEngines.extractExpenseLedgerCSV(inputFiles)
        let csvFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .commaSeparatedText)
        progress.completedUnitCount = 100

        let detail = String(localized: "Extracted \(res.entryCount) receipt/invoice entry(s) into an expense ledger CSV.")
        return .result(
            value: csvFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Expense Ledger CSV"),
                detail: detail,
                badges: ["Vision 26", "Apple Intelligence", "\(res.entryCount) rows"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension ExtractExpenseLedgerIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension ExtractExpenseLedgerIntent: LongRunningIntent {}

// MARK: - Create Animated Audiogram Quote Video Intent (Speech + FoundationModels + AVAssetWriter)

struct CreateAudiogramQuoteVideoIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Create Audiogram Quote Video"
    static let description = IntentDescription(
        "Transcribes audio or video on-device, picks the standout quote with Apple Intelligence, and renders a 1080x1080 Liquid Glass animated audiogram MP4 with reactive waveform.",
        categoryName: "Studio AI",
        searchKeywords: ["audiogram", "podcast clip", "quote video", "waveform video", "오디오그램", "명언 영상", "팟캐스트 클립"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Audio or Video File",
        description: "Voice memo, podcast recording, or video clip to turn into an audiogram quote video.",
        supportedContentTypes: [.audio, .movie]
    )
    var inputFile: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("Create audiogram quote video from \(\.$inputFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Rendering animated audiogram quote video with Apple Intelligence…")

        let res = try await StudioModernAppleEngines.createAudiogramQuoteVideo([inputFile])
        let mp4File = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .mpeg4Movie)
        progress.completedUnitCount = 100

        let detail = String(localized: "Rendered animated audiogram quote video '\(res.headline)'.")
        return .result(
            value: mp4File,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Audiogram Quote Video"),
                detail: detail,
                badges: ["Speech", "Apple Intelligence", "1080p MP4"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension CreateAudiogramQuoteVideoIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension CreateAudiogramQuoteVideoIntent: LongRunningIntent {}

// MARK: - Create Interactive Data Dashboard Webpage Intent (Data Profiler + FoundationModels)

struct CreateInteractiveDataDashboardIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Create Interactive Data Dashboard"
    static let description = IntentDescription(
        "Profiles CSV, JSON, or table images deterministically and builds a self-contained offline Liquid Glass interactive HTML data dashboard with KPIs, charts, and searchable table.",
        categoryName: "Studio AI",
        searchKeywords: ["data dashboard", "csv dashboard", "interactive chart", "데이터 대시보드", "인터랙티브 대시보드", "CSV 시각화"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Dataset Files",
        description: "CSV, TSV, JSON, or table image file to transform into an interactive data dashboard.",
        supportedContentTypes: [.commaSeparatedText, .json, .plainText, .image]
    )
    var inputFiles: [IntentFile]

    static var parameterSummary: some ParameterSummary {
        Summary("Create interactive data dashboard from \(\.$inputFiles)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        guard !inputFiles.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile("a CSV, JSON, or table image")
        }
        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Building interactive Liquid Glass data dashboard…")

        let res = try await StudioModernAppleEngines.generateInteractiveDataDashboardHTML(inputFiles)
        let htmlFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .html)
        progress.completedUnitCount = 100

        let detail = String(localized: "Built interactive data dashboard '\(res.title)' (\(res.rowCount) rows · \(res.colCount) cols).")
        return .result(
            value: htmlFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Interactive Data Dashboard"),
                detail: detail,
                badges: ["Apple Intelligence", "HTML", "\(res.rowCount) rows"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension CreateInteractiveDataDashboardIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension CreateInteractiveDataDashboardIntent: LongRunningIntent {}

// MARK: - Create Travel Photo Geo-Journal Webpage Intent (ImageIO EXIF/GPS + Vision + FoundationModels)

struct CreateTravelPhotoJournalIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Create Travel Photo Journal"
    static let description = IntentDescription(
        "Reads EXIF dates, camera metadata, GPS coordinates, and Vision scene tags from photos to build a self-contained offline Liquid Glass travel journal webpage with an interactive SVG route map.",
        categoryName: "Studio AI",
        searchKeywords: ["travel journal", "photo map", "gps journal", "여행 저널", "여행 지도", "포토 저널"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Photos",
        description: "One or more travel or outing photos to turn into an interactive geo-journal webpage.",
        supportedContentTypes: [.image]
    )
    var inputFiles: [IntentFile]

    static var parameterSummary: some ParameterSummary {
        Summary("Create travel photo journal from \(\.$inputFiles)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        guard !inputFiles.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile("one or more photos")
        }
        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Mapping GPS & EXIF moments into an interactive travel photo journal…")

        let res = try await StudioModernAppleEngines.generateTravelPhotoJournalHTML(inputFiles)
        let htmlFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .html)
        progress.completedUnitCount = 100

        let detail = String(localized: "Built travel photo journal '\(res.title)' (\(res.photoCount) photos · \(res.gpsStopCount) GPS stops).")
        return .result(
            value: htmlFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Travel Photo Journal"),
                detail: detail,
                badges: ["Vision", "EXIF/GPS", "HTML"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension CreateTravelPhotoJournalIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension CreateTravelPhotoJournalIntent: LongRunningIntent {}

// MARK: - Create Brand Color System Style Guide Intent (Vision + WCAG + FoundationModels)

struct CreateBrandColorSystemIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Create Brand Color System"
    static let description = IntentDescription(
        "Extracts a 5-color perceptual palette from an image with WCAG 2.1 contrast ratios and one-click HEX, SwiftUI, and CSS design tokens in an interactive Liquid Glass style guide webpage.",
        categoryName: "Studio AI",
        searchKeywords: ["brand color system", "color palette", "style guide", "wcag", "브랜드 컬러", "컬러 시스템", "스타일 가이드"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Reference Image",
        description: "Photo, logo, or design screenshot to extract a brand color system from.",
        supportedContentTypes: [.image]
    )
    var inputFile: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("Create brand color system from \(\.$inputFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Extracting WCAG brand color system & design tokens…")

        let res = try await StudioModernAppleEngines.generateBrandColorSystemHTML([inputFile])
        let htmlFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .html)
        progress.completedUnitCount = 100

        let detail = String(localized: "Built brand color system '\(res.paletteName)' (\(res.hexCodes.joined(separator: " · "))).")
        return .result(
            value: htmlFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Brand Color System"),
                detail: detail,
                badges: ["WCAG", "SwiftUI/CSS", "HTML"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension CreateBrandColorSystemIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension CreateBrandColorSystemIntent: LongRunningIntent {}

// MARK: - Create Interactive Podcast Show Notes Intent (Speech + FoundationModels)

struct CreatePodcastShowNotesIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Create Podcast Show Notes"
    static let description = IntentDescription(
        "Transcribes audio or video on-device and builds an interactive Liquid Glass show notes webpage with timestamped chapters, standout quotes, key takeaways, and live transcript search.",
        categoryName: "Studio AI",
        searchKeywords: ["podcast show notes", "show notes", "transcript webpage", "팟캐스트 쇼노트", "쇼노트", "방송 노트"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Audio or Video",
        description: "Audio or video recording to turn into interactive podcast show notes.",
        supportedContentTypes: [.audio, .movie, .audiovisualContent]
    )
    var inputFile: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("Create podcast show notes from \(\.$inputFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Building interactive podcast show notes & searchable transcript…")

        let res = try await StudioModernAppleEngines.generateInteractivePodcastShowNotesHTML([inputFile])
        let htmlFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .html)
        progress.completedUnitCount = 100

        let detail = String(localized: "Built interactive show notes '\(res.title)' (\(res.chapterCount) chapters).")
        return .result(
            value: htmlFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Podcast Show Notes"),
                detail: detail,
                badges: ["Speech", "Apple Intelligence", "\(res.chapterCount) chapters"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension CreatePodcastShowNotesIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension CreatePodcastShowNotesIntent: LongRunningIntent {}

// MARK: - Create Interactive Video Scene Storyboard Intent (Vision FeaturePrint + FoundationModels)

struct CreateInteractiveVideoStoryboardIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Create Interactive Video Storyboard"
    static let description = IntentDescription(
        "Detects visual scene transitions in a video with Vision FeaturePrint and generates an interactive Liquid Glass storyboard webpage with keyframes, timecodes, color dots, and AI shot notes.",
        categoryName: "Studio AI",
        searchKeywords: ["video storyboard", "scene breakdown", "shot list", "비디오 스토리보드", "장면 스토리보드", "씬 분석"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Video",
        description: "Video file to analyze into an interactive scene storyboard.",
        supportedContentTypes: [.movie, .video, .audiovisualContent]
    )
    var inputFile: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("Create interactive storyboard from \(\.$inputFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 18
        progress.localizedDescription = String(localized: "Detecting video scenes with Vision & building interactive storyboard…")

        let res = try await StudioModernAppleEngines.generateInteractiveVideoStoryboardHTML([inputFile])
        let htmlFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .html)
        progress.completedUnitCount = 100

        let detail = String(localized: "Built interactive storyboard '\(res.title)' across \(res.sceneCount) scenes.")
        return .result(
            value: htmlFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Vision Video Storyboard"),
                detail: detail,
                badges: ["Vision", "Apple Intelligence", "\(res.sceneCount) scenes"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension CreateInteractiveVideoStoryboardIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension CreateInteractiveVideoStoryboardIntent: LongRunningIntent {}

// MARK: - Audit UI Design & WCAG Accessibility Screenshot Intent (Vision + WCAG 2.1 + FoundationModels)

struct AuditUIDesignScreenshotIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Audit UI Design Screenshot"
    static let description = IntentDescription(
        "Analyzes an app or web UI screenshot on-device with Vision OCR, WCAG 2.1 contrast math, and Apple Intelligence to produce an interactive design audit spec sheet with copyable SwiftUI tokens.",
        categoryName: "Studio AI",
        searchKeywords: ["ui audit", "ux audit", "wcag contrast", "design spec", "UI 디자인 감사", "접근성 감사", "스펙 시트"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Screenshot",
        description: "App or website screenshot image to audit.",
        supportedContentTypes: [.image]
    )
    var inputFile: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("Audit UI design of \(\.$inputFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Auditing UI hierarchy & WCAG contrast tokens with Vision…")

        let res = try await StudioModernAppleEngines.generateUIDesignAuditHTML([inputFile])
        let htmlFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .html)
        progress.completedUnitCount = 100

        let detail = String(localized: "Audited '\(res.title)' (\(res.aaPassCount)/\(res.tokenCount) WCAG AA+ color tokens).")
        return .result(
            value: htmlFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "UI Design Audit"),
                detail: detail,
                badges: ["Vision", "WCAG 2.1", "\(res.aaPassCount)/\(res.tokenCount) AA+"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension AuditUIDesignScreenshotIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension AuditUIDesignScreenshotIntent: LongRunningIntent {}

// MARK: - Extract Sound Event Highlight Clip Intent (SoundAnalysis + AVFoundation)

struct ExtractSoundEventHighlightIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Extract Sound Event Highlight"
    static let description = IntentDescription(
        "Analyzes audio or video on-device with Apple SoundAnalysis to detect peak acoustic events (applause, laughter, music, speech) and automatically exports the highlight clip.",
        categoryName: "Studio AI",
        searchKeywords: ["sound highlight", "soundanalysis", "audio highlight", "사운드 하이라이트", "음향 하이라이트", "박수 구간"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Audio or Video",
        description: "Audio or video file to scan for acoustic highlight moments.",
        supportedContentTypes: [.audio, .movie, .audiovisualContent]
    )
    var inputFile: IntentFile

    @Parameter(
        title: "Target Sound (Optional)",
        description: "Optional sound keyword to prioritize such as applause, laughter, music, or speech."
    )
    var targetSound: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Extract sound highlight from \(\.$inputFile)") {
            \.$targetSound
        }
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 18
        progress.localizedDescription = String(localized: "Analyzing sound events with SoundAnalysis & extracting highlight clip…")

        let res = try await StudioModernAppleEngines.extractSoundEventHighlightClip([inputFile], targetSoundHint: targetSound)
        let outType: UTType = res.output.url.pathExtension.lowercased() == "mp4" ? .mpeg4Movie : .mpeg4Audio
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: outType)
        progress.completedUnitCount = 100

        let detail = String(localized: "Extracted peak '\(res.topEvent)' highlight clip starting at \(String(format: "%.1fs", res.startSeconds)).")
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Sound Event Highlight"),
                detail: detail,
                badges: ["SoundAnalysis", res.topEvent],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension ExtractSoundEventHighlightIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension ExtractSoundEventHighlightIntent: LongRunningIntent {}

// MARK: - Create 3D Spatial Depth Parallax Card Intent (Vision Foreground Mask + CoreImage + FoundationModels)

struct CreateSpatialParallaxCardIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Create 3D Spatial Photo Card"
    static let description = IntentDescription(
        "Separates the foreground subject on-device with Apple Vision and builds an interactive 3D spatial depth parallax Liquid Glass card (.html).",
        categoryName: "Studio AI",
        searchKeywords: ["3d photo", "spatial card", "parallax", "depth card", "공간 사진", "3d 카드", "입체 카드", "시차 카드"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Photo",
        description: "Image to turn into an interactive 3D spatial depth parallax card.",
        supportedContentTypes: [.image]
    )
    var inputFile: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("Create 3D spatial card from \(\.$inputFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 18
        progress.localizedDescription = String(localized: "Separating foreground subject & crafting 3D spatial parallax card…")

        let res = try await StudioModernAppleEngines.generateSpatialParallaxCardHTML([inputFile])
        let htmlFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .html)
        progress.completedUnitCount = 100

        let detail = String(localized: "Created interactive 3D spatial depth card '\(res.title)'.")
        return .result(
            value: htmlFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "3D Spatial Photo Card"),
                detail: detail,
                badges: ["Vision", "CoreImage", res.hasSeparatedSubject ? "3D Depth" : "3D Tilt"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension CreateSpatialParallaxCardIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension CreateSpatialParallaxCardIntent: LongRunningIntent {}

// MARK: - Create Interactive Knowledge Graph Intent (Vision / NaturalLanguage + FoundationModels)

struct CreateKnowledgeGraphIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Create Interactive Knowledge Graph"
    static let description = IntentDescription(
        "Extracts key concepts and relationships from a PDF, document, image, or recording using Vision, NaturalLanguage, and FoundationModels into an interactive SVG Knowledge Graph (.html).",
        categoryName: "Studio AI",
        searchKeywords: ["knowledge graph", "concept map", "mind map", "지식 그래프", "개념도", "개념 맵"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "File",
        description: "PDF, text document, image, or audio/video file to map into a knowledge graph.",
        supportedContentTypes: [.pdf, .plainText, .image, .audio, .movie, .item]
    )
    var inputFile: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("Create interactive knowledge graph from \(\.$inputFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 18
        progress.localizedDescription = String(localized: "Mapping entities & relationships into an interactive knowledge graph…")

        let res = try await StudioModernAppleEngines.generateInteractiveKnowledgeGraphHTML([inputFile])
        let htmlFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .html)
        progress.completedUnitCount = 100

        let detail = String(localized: "Mapped '\(res.title)' with \(res.nodeCount) concepts and \(res.edgeCount) links.")
        return .result(
            value: htmlFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Interactive Knowledge Graph"),
                detail: detail,
                badges: ["FoundationModels", "\(res.nodeCount) nodes", "\(res.edgeCount) links"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension CreateKnowledgeGraphIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension CreateKnowledgeGraphIntent: LongRunningIntent {}

// MARK: - Create AI Audio Briefing Intent (Vision / Speech + FoundationModels + AVSpeechSynthesizer)

struct CreateAudioBriefingIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Create AI Audio Briefing"
    static let description = IntentDescription(
        "Turns any PDF, document, image, or transcript into a natural spoken-word AI executive audio briefing (.m4a) synthesized on-device.",
        categoryName: "Studio AI",
        searchKeywords: ["audio briefing", "podcast summary", "spoken briefing", "오디오 브리핑", "음성 브리핑", "문서 듣기"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Document or Media",
        description: "PDF, text file, document photo, or recording to turn into a spoken audio briefing.",
        supportedContentTypes: [.pdf, .plainText, .image, .audio, .movie, .item]
    )
    var inputFile: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("Create AI audio briefing from \(\.$inputFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 18
        progress.localizedDescription = String(localized: "Writing briefing script & synthesizing spoken audio (.m4a)…")

        let res = try await StudioModernAppleEngines.generateSpokenAudioBriefing([inputFile])
        let audioFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .mpeg4Audio)
        progress.completedUnitCount = 100

        let detail = String(localized: "Created playable AI audio briefing '\(res.title)'.")
        return .result(
            value: audioFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "AI Audio Briefing"),
                detail: detail,
                badges: ["FoundationModels", "M4A Audio"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension CreateAudioBriefingIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension CreateAudioBriefingIntent: LongRunningIntent {}

// MARK: - Create 3D AR Spatial Diorama Intent (.usdz) (Vision + CoreImage + SceneKit + FoundationModels)

struct Create3DSpatialUSDZIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Create 3D AR Spatial Model (.usdz)"
    static let description = IntentDescription(
        "Separates the foreground subject on-device with Apple Vision and sculpts a physically-based 3D AR spatial diorama (.usdz) ready for Quick Look AR on iPhone, iPad, and Mac.",
        categoryName: "Studio AI",
        searchKeywords: ["3d model", "usdz", "ar", "spatial diorama", "3d 모델", "ar 모델", "공간 모델", "3dモデル", "3d模型"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Photo",
        description: "Photo to sculpt into a 3D AR spatial diorama (.usdz).",
        supportedContentTypes: [.image]
    )
    var inputFile: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("Create 3D AR model (.usdz) from \(\.$inputFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 18
        progress.localizedDescription = String(localized: "Sculpting 3D AR spatial diorama (.usdz) with Vision & SceneKit…")

        let res = try await StudioNextGenAppleEngines.generateSpatial3DUSDZ([inputFile])
        let usdzType = UTType(filenameExtension: "usdz") ?? .item
        let usdzFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: usdzType)
        progress.completedUnitCount = 100

        let detail = String(localized: "Crafted interactive 3D AR spatial model '\(res.title)' (.usdz).")
        return .result(
            value: usdzFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "3D AR Spatial Model"),
                detail: detail,
                badges: ["Vision", "SceneKit", "USDZ AR"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension Create3DSpatialUSDZIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension Create3DSpatialUSDZIntent: LongRunningIntent {}

// MARK: - Create Two-Host AI Podcast Dialogue Intent (.m4a) (Vision / PDFKit / Speech + FoundationModels + Dual-Voice AVFoundation)

struct CreateTwoHostPodcastIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Create Two-Host AI Podcast (.m4a)"
    static let description = IntentDescription(
        "Turns any PDF, document, image, or recording into a natural two-host conversational AI podcast (.m4a) with contrasting neural voices and a timestamped transcript.",
        categoryName: "Studio AI",
        searchKeywords: ["two-host podcast", "ai podcast", "dialogue", "대화형 팟캐스트", "두 명 팟캐스트", "対談ポッドキャスト", "双人播客"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Document or Media",
        description: "PDF, text document, photo, or recording to turn into a two-host AI podcast.",
        supportedContentTypes: [.pdf, .plainText, .image, .audio, .movie, .item]
    )
    var inputFile: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("Create two-host AI podcast from \(\.$inputFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 16
        progress.localizedDescription = String(localized: "Scripting & recording two-host AI podcast dialogue (.m4a)…")

        let res = try await StudioNextGenAppleEngines.generateTwoHostAIPodcast([inputFile])
        let audioFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .mpeg4Audio)
        progress.completedUnitCount = 100

        let detail = String(localized: "Produced two-host AI podcast '\(res.title)' (\(res.turnCount) dialogue turns).")
        return .result(
            value: audioFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Two-Host AI Podcast"),
                detail: detail,
                badges: ["FoundationModels", "2 Hosts", "M4A"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension CreateTwoHostPodcastIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension CreateTwoHostPodcastIntent: LongRunningIntent {}

// MARK: - Create Geospatial GPS Photo Route Intent (.gpx) (ImageIO EXIF + QuickTime GPS + Vision + FoundationModels)

struct CreateGeoRouteGPXIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Create GPS Route Map (.gpx)"
    static let description = IntentDescription(
        "Extracts EXIF and QuickTime GPS coordinates from photos or videos into a standards-compliant .gpx route file with distance, elevation, and AI stop titles.",
        categoryName: "Studio AI",
        searchKeywords: ["gpx", "gps route", "travel map", "photo map", "gps 경로", "경로 지도", "ルートマップ", "gps路线"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Geotagged Photos or Videos",
        description: "One or more photos or videos containing GPS metadata.",
        supportedContentTypes: [.image, .movie, .video, .audiovisualContent]
    )
    var inputFiles: [IntentFile]

    static var parameterSummary: some ParameterSummary {
        Summary("Create GPS route map (.gpx) from \(\.$inputFiles)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 18
        progress.localizedDescription = String(localized: "Extracting GPS coordinates & plotting Apple Maps route (.gpx)…")

        let res = try await StudioNextGenAppleEngines.generateGeospatialRouteGPX(inputFiles)
        let gpxType = UTType(filenameExtension: "gpx") ?? .xml
        let gpxFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: gpxType)
        progress.completedUnitCount = 100

        let detail = String(localized: "Mapped '\(res.title)' across \(res.stopCount) GPS stop(s) (\(String(format: "%.1f", res.totalDistanceKM)) km).")
        return .result(
            value: gpxFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "GPS Route Atlas"),
                detail: detail,
                badges: ["MapKit", "\(res.stopCount) stops", "GPX"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension CreateGeoRouteGPXIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension CreateGeoRouteGPXIntent: LongRunningIntent {}

// MARK: - Create Code Architecture Blueprint Intent (.html) (AST-Lite Parser + FoundationModels)

struct CreateCodeArchitectureMapIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Create Code Architecture Blueprint"
    static let description = IntentDescription(
        "Parses source code symbols, imports, and dependencies on-device with Apple Intelligence into an interactive Liquid Glass architecture blueprint webpage (.html).",
        categoryName: "Studio AI",
        searchKeywords: ["code architecture", "blueprint", "mermaid", "코드 아키텍처", "코드 구조도", "アーキテクチャ図", "代码架构"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Source Code File(s)",
        description: "One or more source code files (Swift, Python, TypeScript, JS, Go, Rust, SQL, etc.).",
        supportedContentTypes: [.plainText, .sourceCode, .item]
    )
    var inputFiles: [IntentFile]

    static var parameterSummary: some ParameterSummary {
        Summary("Map code architecture from \(\.$inputFiles)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Mapping code symbols & building interactive architecture blueprint…")

        let res = try await StudioNextGenAppleEngines.generateCodeArchitectureBlueprintHTML(inputFiles)
        let htmlFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .html)
        progress.completedUnitCount = 100

        let detail = String(localized: "Mapped '\(res.title)' (\(res.symbolCount) symbols, \(res.importCount) imports).")
        return .result(
            value: htmlFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Code Architecture Blueprint"),
                detail: detail,
                badges: ["FoundationModels", "\(res.symbolCount) symbols", "HTML"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension CreateCodeArchitectureMapIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension CreateCodeArchitectureMapIntent: LongRunningIntent {}

// MARK: - Vectorize Image to Scalable SVG Intent (.svg) (Vision Contours + Multi-Tone Color Layers + FoundationModels)

struct VectorizeImageToSVGIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Vectorize Image to Scalable SVG (.svg)"
    static let description = IntentDescription(
        "Traces multi-tone color layers on-device with Apple Vision Contours and fits smooth Bézier curves into an infinitely scalable .svg vector file.",
        categoryName: "Studio AI",
        searchKeywords: ["svg", "vectorize", "vector", "logo", "bezier", "벡터", "벡터화", "ベクター", "矢量", "向量"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Image",
        description: "Logo, icon, sketch, or photo to vectorize into scalable SVG.",
        supportedContentTypes: [.image]
    )
    var inputFile: IntentFile

    @Parameter(
        title: "Color Layers",
        description: "Number of quantized color layers (3 to 7, default 5).",
        default: 5,
        controlStyle: .stepper,
        inclusiveRange: (3, 7)
    )
    var colorLayers: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Vectorize \(\.$inputFile) to scalable SVG (.svg)") {
            \.$colorLayers
        }
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 16
        progress.localizedDescription = String(localized: "Tracing Vision contours & fitting smooth SVG Bézier curves…")

        let res = try await StudioUltraAppleEngines.vectorizeImageToSVG([inputFile], colorLayers: colorLayers)
        let svgFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .svg)
        progress.completedUnitCount = 100

        let detail = String(localized: "Vectorized '\(res.title)' into crisp scalable SVG (\(res.pathCount) Bézier paths across \(res.layerCount) color layers).")
        return .result(
            value: svgFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Scalable SVG Vector"),
                detail: detail,
                badges: ["Vision Contours", "\(res.pathCount) paths", "SVG"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension VectorizeImageToSVGIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension VectorizeImageToSVGIntent: LongRunningIntent {}

// MARK: - Publish Apple Books eBook Intent (.epub) (Vision / PDFKit + FoundationModels + EPUB 3.3 Packager)

struct PublishEBookEPUBIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Publish Apple Books eBook (.epub)"
    static let description = IntentDescription(
        "Transforms any PDF, Markdown note, or scanned document on-device into a reflowable EPUB 3.3 eBook with an AI-designed cover and chapters ready for Apple Books.",
        categoryName: "Studio AI",
        searchKeywords: ["epub", "ebook", "apple books", "publish", "전자책", "이북", "電子書籍", "电子书"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Document",
        description: "PDF, text, Markdown, or document image to publish as an EPUB 3.3 eBook.",
        supportedContentTypes: [.pdf, .plainText, .image, .item]
    )
    var inputFile: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("Publish \(\.$inputFile) as an Apple Books eBook (.epub)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 18
        progress.localizedDescription = String(localized: "Designing editorial cover & packaging Apple Books eBook (.epub)…")

        let res = try await StudioUltraAppleEngines.publishEBookEPUB([inputFile])
        let epubType = UTType(filenameExtension: "epub") ?? .epub
        let epubFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: epubType)
        progress.completedUnitCount = 100

        let detail = String(localized: "Published Apple Books eBook '\(res.title)' (\(res.chapterCount) chapters · \(res.wordCount) words).")
        return .result(
            value: epubFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Apple Books eBook"),
                detail: detail,
                badges: ["Apple Books", "\(res.chapterCount) chapters", "EPUB 3.3"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension PublishEBookEPUBIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension PublishEBookEPUBIntent: LongRunningIntent {}

// MARK: - Extract Cinematic 3D Film Color LUT Intent (.cube) (Accelerate + CoreImage + FoundationModels)

struct ExtractCinematicLUTIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Extract 3D Film Color LUT (.cube)"
    static let description = IntentDescription(
        "Analyzes shadows, midtones, highlights, and dynamic contrast on-device to synthesize a 17×17×17 3D .cube LUT compatible with Final Cut Pro, DaVinci Resolve, and Lightroom.",
        categoryName: "Studio AI",
        searchKeywords: ["lut", "cube", "3d lut", "color grade", "film look", "색감", "컬러 그레이딩", "カラーグレーディング", "调色"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Reference Photo or Video",
        description: "Photo or video whose cinematic color DNA should be extracted as a 3D .cube LUT.",
        supportedContentTypes: [.image, .movie, .video, .audiovisualContent]
    )
    var inputFile: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("Extract 3D film color LUT (.cube) from \(\.$inputFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Analyzing color zones & synthesizing 17×17×17 3D LUT (.cube)…")

        let res = try await StudioUltraAppleEngines.extractCinematicLUT([inputFile])
        let cubeType = UTType(filenameExtension: "cube") ?? .plainText
        let lutFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: cubeType)
        progress.completedUnitCount = 100

        let detail = String(localized: "Synthesized 17×17×17 3D film LUT '\(res.lookName)' (.cube).")
        return .result(
            value: lutFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "3D Film Color LUT"),
                detail: detail,
                badges: ["17³ Lattice", "CoreImage", "CUBE"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension ExtractCinematicLUTIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension ExtractCinematicLUTIntent: LongRunningIntent {}

// MARK: - Apply 3D Color LUT Intent (Metal CIColorCubeWithColorSpace)

struct ApplyColorLUTIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Apply 3D Color LUT to Photo"
    static let description = IntentDescription(
        "Applies a 3D .cube color LUT (or transfers the color look from a second reference photo) onto a photo on Metal GPU.",
        categoryName: "Studio AI",
        searchKeywords: ["apply lut", "color transfer", "color grade", "색감 적용", "색감 이식", "仿色"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Target Photo",
        description: "Photo to color grade.",
        supportedContentTypes: [.image]
    )
    var targetPhoto: IntentFile

    @Parameter(
        title: "3D LUT (.cube) or Reference Photo",
        description: "A .cube 3D LUT file or a second photo whose color look will be transferred.",
        supportedContentTypes: [.image, .plainText, .item]
    )
    var lutOrReference: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("Grade \(\.$targetPhoto) using \(\.$lutOrReference)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 24
        progress.localizedDescription = String(localized: "Applying 3D color LUT via Metal CoreImage…")

        let res = try await StudioUltraAppleEngines.applyColorLUT([targetPhoto, lutOrReference], intensity: 0.90)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .jpeg)
        progress.completedUnitCount = 100

        let detail = String(localized: "Graded photo with 3D color LUT '\(res.lookName)' on Metal GPU.")
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "3D LUT Color Grade"),
                detail: detail,
                badges: ["Metal CIColorCube", "JPEG"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension ApplyColorLUTIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension ApplyColorLUTIntent: LongRunningIntent {}

// MARK: - Create Accelerate FFT Beat-Synced Visualizer Video Intent (.mp4)

struct CreateBeatVisualizerVideoIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Create Beat-Synced FFT Visualizer Video"
    static let description = IntentDescription(
        "Computes a 32-band Accelerate vDSP FFT spectrum and BPM beat pulse from audio to render a Liquid Glass kinetic visualizer video (.mp4).",
        categoryName: "Studio AI",
        searchKeywords: ["beat visualizer", "spectrum video", "bpm", "fft", "비트 비주얼라이저", "스펙트럼 영상", "ビートビジュアライザー"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Audio or Video",
        description: "Music track or audio recording to visualize.",
        supportedContentTypes: [.audio, .movie, .video, .audiovisualContent]
    )
    var inputFile: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("Create beat-synced FFT visualizer from \(\.$inputFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 16
        progress.localizedDescription = String(localized: "Computing 32-band Accelerate FFT spectrum & rendering beat visualizer…")

        let res = try await StudioUltraAppleEngines.createBeatSyncedVisualizerVideo([inputFile])
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .mpeg4Movie)
        progress.completedUnitCount = 100

        let bpmBadge = res.bpm > 0 ? " (\(res.bpm) BPM)" : ""
        let detail = String(localized: "Rendered 32-band Accelerate FFT visualizer '\(res.headline)'\(bpmBadge).")
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Beat Spectrum Visualizer"),
                detail: detail,
                badges: ["Accelerate FFT", res.bpm > 0 ? "\(res.bpm) BPM" : "32-Band", "MP4"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension CreateBeatVisualizerVideoIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension CreateBeatVisualizerVideoIntent: LongRunningIntent {}

// MARK: - Create Interactive Kanban Action Board Intent (.html)

struct CreateKanbanActionBoardIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Create Interactive Kanban Action Board"
    static let description = IntentDescription(
        "Distills meeting transcripts, PDFs, notes, or recordings into an interactive Liquid Glass Kanban action & decision board (.html) with Apple Intelligence.",
        categoryName: "Studio AI",
        searchKeywords: ["kanban", "action board", "sprint board", "meeting tasks", "칸반", "액션 보드", "カンバン", "看板"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Document or Recording",
        description: "Meeting notes, PDF, transcript, screenshot, or audio recording.",
        supportedContentTypes: [.pdf, .plainText, .image, .audio, .movie, .item]
    )
    var inputFile: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("Create interactive Kanban board from \(\.$inputFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 18
        progress.localizedDescription = String(localized: "Structuring action items & decisions into an interactive Kanban board…")

        let res = try await StudioUltraAppleEngines.generateInteractiveKanbanHTML([inputFile])
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .html)
        progress.completedUnitCount = 100

        let detail = String(localized: "Created interactive Kanban board '\(res.title)' (\(res.cardCount) actionable cards).")
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Interactive Kanban Board"),
                detail: detail,
                badges: ["FoundationModels", "\(res.cardCount) cards", "HTML"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension CreateKanbanActionBoardIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension CreateKanbanActionBoardIntent: LongRunningIntent {}

// MARK: - Transcribe Audio to Editable MIDI Score Intent (.mid)

struct TranscribeAudioToMIDIIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Transcribe Audio to MIDI Score"
    static let description = IntentDescription(
        "Analyzes harmonic pitch, tempo, and chord progression via Accelerate vDSP FFT to transcribe audio into an editable Standard MIDI score (.mid).",
        categoryName: "Studio AI",
        searchKeywords: ["midi", "audio to midi", "melody", "chords", "미디", "악보", "楽譜", "扒谱"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Audio or Video",
        description: "Music recording, instrument riff, or vocal humming to transcribe into MIDI.",
        supportedContentTypes: [.audio, .movie, .video, .audiovisualContent]
    )
    var inputFile: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("Transcribe \(\.$inputFile) into editable MIDI (.mid)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 18
        progress.localizedDescription = String(localized: "Analyzing harmonic pitch & chords via Accelerate FFT into MIDI (.mid)…")

        let res = try await StudioQuantumAppleEngines.transcribeAudioToMIDI([inputFile])
        let midiType = UTType(filenameExtension: "mid") ?? .data
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: midiType)
        progress.completedUnitCount = 100

        let detail = String(localized: "Transcribed \(res.noteCount) MIDI notes in \(res.keyName) (~ \(res.bpm) BPM).")
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Audio to MIDI Score"),
                detail: detail,
                badges: [res.keyName, "\(res.bpm) BPM", "MID"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension TranscribeAudioToMIDIIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension TranscribeAudioToMIDIIntent: LongRunningIntent {}

// MARK: - Render MIDI Score to Studio Audio Intent (.m4a)

struct RenderMIDIToAudioIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Render MIDI Score to Studio Audio"
    static let description = IntentDescription(
        "Synthesizes a Standard MIDI (.mid) score into warm stereo felt-piano, electric Rhodes, or synth studio audio (.m4a) on-device.",
        categoryName: "Studio AI",
        searchKeywords: ["midi to audio", "render midi", "piano synth", "미디 오디오", "MIDI変換"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "MIDI File",
        description: "Standard MIDI (.mid) file to synthesize.",
        supportedContentTypes: [.midi, .data, .item]
    )
    var inputFile: IntentFile

    @Parameter(
        title: "Timbre",
        description: "Instrument timbre: piano, electric, or synth.",
        default: "piano"
    )
    var timbre: String

    static var parameterSummary: some ParameterSummary {
        Summary("Render \(\.$inputFile) to \(\.$timbre) studio audio (.m4a)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Synthesizing stereo studio piano audio (.m4a) from MIDI score…")

        let res = try await StudioQuantumAppleEngines.renderMIDIToAudio([inputFile], timbre: timbre)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .mpeg4Audio)
        progress.completedUnitCount = 100

        let detail = String(localized: "Synthesized studio audio (\(res.noteCount) notes, \(String(format: "%.1fs", res.durationSeconds))).")
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "MIDI Studio Audio"),
                detail: detail,
                badges: ["Accelerate Synth", "\(res.noteCount) notes", "M4A"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension RenderMIDIToAudioIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension RenderMIDIToAudioIntent: LongRunningIntent {}

// MARK: - Separate Vocal & Karaoke Instrumental Stems Intent (.m4a)

struct SeparateAudioStemsIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Separate Vocal and Instrumental Stems"
    static let description = IntentDescription(
        "Runs Accelerate vDSP STFT Mid/Side spectral separation on-device to split audio into phase-locked Vocals and Karaoke Instrumental stems (.m4a).",
        categoryName: "Studio AI",
        searchKeywords: ["stems", "karaoke", "vocal remover", "acapella", "보컬 분리", "보컬 제거", "반주", "カラオケ", "人声分离"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Audio or Video",
        description: "Music track or video to separate into Vocals and Instrumental stems.",
        supportedContentTypes: [.audio, .movie, .video, .audiovisualContent]
    )
    var inputFile: IntentFile

    @Parameter(
        title: "Stem Mode",
        description: "Output stems: both, vocals, or instrumental.",
        default: "both"
    )
    var mode: String

    static var parameterSummary: some ParameterSummary {
        Summary("Separate \(\.$mode) stems from \(\.$inputFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 18
        progress.localizedDescription = String(localized: "Separating vocal & instrumental stems via Accelerate STFT…")

        let res = try await StudioQuantumAppleEngines.separateAudioStems([inputFile], mode: mode)
        let outFiles = res.outputs.map { IntentFile(fileURL: $0.url, filename: $0.filename, type: .mpeg4Audio) }
        progress.completedUnitCount = 100

        let detail = String(localized: "Separated \(res.modeLabel) via Accelerate vDSP STFT (\(res.outputs.count) stem track(s)).")
        return .result(
            value: outFiles,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Vocal & Instrumental Stems"),
                detail: detail,
                badges: ["Accelerate STFT", res.modeLabel, "M4A"],
                outputFileCount: outFiles.count
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension SeparateAudioStemsIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension SeparateAudioStemsIntent: LongRunningIntent {}

// MARK: - Render 3D Spatial / 8D Binaural Audio Intent (.m4a)

struct RenderSpatial3DAudioIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Render 3D Spatial 8D Binaural Audio"
    static let description = IntentDescription(
        "Spatializes audio offline using Apple AVAudioEngine and AVAudioEnvironmentNode HQ HRTF binaural acoustics (.m4a).",
        categoryName: "Studio AI",
        searchKeywords: ["8d audio", "spatial audio", "binaural", "hrtf", "공간음향", "입체음향", "立体音響", "空间音频"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Audio or Video",
        description: "Audio track or video clip to spatialize into 3D binaural audio.",
        supportedContentTypes: [.audio, .movie, .video, .audiovisualContent]
    )
    var inputFile: IntentFile

    @Parameter(
        title: "Acoustic Space",
        description: "Spatial preset: orbit8d, concertHall, or studio.",
        default: "orbit8d"
    )
    var preset: String

    static var parameterSummary: some ParameterSummary {
        Summary("Render \(\.$preset) 3D spatial audio from \(\.$inputFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Rendering 3D HRTF binaural spatial audio via AVAudioEnvironmentNode…")

        let res = try await StudioQuantumAppleEngines.renderSpatial3DAudio([inputFile], preset: preset)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .mpeg4Audio)
        progress.completedUnitCount = 100

        let detail = String(localized: "Rendered immersive '\(res.presetTitle)' HRTF binaural spatial audio (.m4a).")
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Spatial 3D Audio"),
                detail: detail,
                badges: ["HRTF HQ", res.presetTitle, "M4A"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension RenderSpatial3DAudioIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension RenderSpatial3DAudioIntent: LongRunningIntent {}

// MARK: - Create 2.5D Neural Depth-Parallax Video Intent (.mp4)

struct CreateDepthParallaxVideoIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Create 2.5D Depth-Parallax Video"
    static let description = IntentDescription(
        "Lifts foreground subjects via Apple Vision and renders a smooth 2.5D neural depth-parallax cinema video (or Before/After wipe reveal from 2 photos) on Metal GPU (.mp4).",
        categoryName: "Studio AI",
        searchKeywords: ["depth parallax", "2.5d video", "animate photo", "wipe reveal", "입체 영상", "움직이는 사진", "立体動画", "视差视频"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Photo(s)",
        description: "One photo for 2.5D depth-parallax motion, or two photos for a Vision-aligned Before/After wipe reveal.",
        supportedContentTypes: [.image]
    )
    var inputFiles: [IntentFile]

    @Parameter(
        title: "Motion Style",
        description: "Camera motion style: orbit, dollyZoom, or beforeAfterWipe.",
        default: "orbit"
    )
    var motionStyle: String

    static var parameterSummary: some ParameterSummary {
        Summary("Animate \(\.$inputFiles) as 2.5D \(\.$motionStyle) video (.mp4)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 18
        progress.localizedDescription = String(localized: "Lifting Vision depth layers & rendering 2.5D motion video (.mp4)…")

        let res = try await StudioQuantumAppleEngines.createDepthParallaxVideo(inputFiles, motionStyle: motionStyle)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .mpeg4Movie)
        progress.completedUnitCount = 100

        let detail = res.isBeforeAfterWipe
            ? String(localized: "Rendered Vision-aligned Before & After liquid wipe reveal video (.mp4).")
            : String(localized: "Rendered 2.5D neural depth-parallax motion video (.mp4) with Vision subject separation.")
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: res.isBeforeAfterWipe ? String(localized: "Before/After Wipe Video") : String(localized: "2.5D Depth-Parallax Video"),
                detail: detail,
                badges: ["Vision Mask", "Metal GPU", "MP4"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension CreateDepthParallaxVideoIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension CreateDepthParallaxVideoIntent: LongRunningIntent {}

// MARK: - CoreText Interactive Font Specimen Intent (.html)

struct CreateFontSpecimenIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Create CoreText Font Specimen"
    static let description = IntentDescription(
        "Inspects any .ttf/.otf font file with Apple CoreText and generates an interactive Liquid Glass Type Specimen with live playground, metrics, glyph map, and CSS/SwiftUI tokens (.html).",
        categoryName: "Studio AI",
        searchKeywords: ["font specimen", "typeface", "coretext", "glyphs", "폰트 시편", "서체 견본", "フォント見本", "字体样本"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Font File",
        description: "TrueType (.ttf) or OpenType (.otf) typeface file.",
        supportedContentTypes: [.font, .data, .item]
    )
    var inputFile: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("Create interactive CoreText type specimen from \(\.$inputFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 22
        progress.localizedDescription = String(localized: "Inspecting CoreText metrics & building interactive Type Specimen…")

        let res = try await StudioQuantumAppleEngines.generateFontSpecimenStudio([inputFile])
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .html)
        progress.completedUnitCount = 100

        let detail = String(localized: "Built interactive CoreText Type Specimen for '\(res.familyName)' (\(res.glyphCount) glyphs).")
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "CoreText Type Specimen"),
                detail: detail,
                badges: ["CoreText", "\(res.glyphCount) glyphs", "HTML"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension CreateFontSpecimenIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension CreateFontSpecimenIntent: LongRunningIntent {}

// MARK: - Multi-Document Cited Research Matrix Intent (.html)

struct SynthesizeResearchMatrixIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Synthesize Cited Research Matrix"
    static let description = IntentDescription(
        "Cross-references multiple PDFs, documents, notes, or scans on-device with Apple NaturalLanguage embeddings and FoundationModels to map consensus, contradictions, and cited comparisons (.html).",
        categoryName: "Studio AI",
        searchKeywords: ["research matrix", "cross-check", "citations", "conflicts", "교차 검증", "리서치 매트릭스", "クロスチェック", "交叉验证"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Documents",
        description: "Two or more PDFs, notes, text files, or scanned document images to cross-check.",
        supportedContentTypes: [.pdf, .plainText, .image, .item]
    )
    var inputFiles: [IntentFile]

    @Parameter(
        title: "Research Focus",
        description: "Optional question or topic to focus the cross-document synthesis."
    )
    var focusPrompt: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Cross-check \(\.$inputFiles) into a cited Research Matrix")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 18
        progress.localizedDescription = String(localized: "Cross-referencing documents with NLEmbedding & FoundationModels…")

        let res = try await StudioQuantumAppleEngines.synthesizeMultiDocumentResearchMatrix(inputFiles, userPrompt: focusPrompt)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .html)
        progress.completedUnitCount = 100

        let detail = String(localized: "Cross-checked \(res.documentCount) documents with \(res.findingCount) cited findings.")
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Cited Research Matrix"),
                detail: detail,
                badges: ["NLEmbedding", "\(res.documentCount) docs", "HTML"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension SynthesizeResearchMatrixIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension SynthesizeResearchMatrixIntent: LongRunningIntent {}

// MARK: - Prism Apple Framework Studio App Intents

struct GenerateHapticPatternIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Generate CoreHaptics Pattern (.ahap)"
    static let description = IntentDescription(
        "Analyzes audio spectral flux and sub-bass transients on-device with Accelerate vDSP to generate an Apple CoreHaptics tactile vibration pattern (.ahap).",
        categoryName: "Studio AI",
        searchKeywords: ["haptic", "ahap", "tactile", "vibration", "corehaptics", "햅틱", "진동 패턴", "触覚", "触感"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Audio or Video", supportedContentTypes: [.audio, .movie, .item])
    var inputFile: IntentFile

    @Parameter(title: "Haptic Preset", description: "balanced, bassDrop, crispUI, or cinema.", default: "balanced")
    var preset: String

    static var parameterSummary: some ParameterSummary {
        Summary("Generate \(\.$preset) CoreHaptics pattern from \(\.$inputFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 15
        progress.localizedDescription = String(localized: "Analyzing spectral flux into CoreHaptics (.ahap)…")

        let res = try await StudioPrismAppleEngines.generateHapticPatternAHAP(inputFile, preset: preset)
        let ut = UTType(filenameExtension: "ahap") ?? .json
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: ut)
        progress.completedUnitCount = 100

        let detail = String(localized: "Generated \(res.presetLabel) CoreHaptics pattern with \(res.transientCount) hits and \(res.continuousCount) swells.")
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "CoreHaptics Pattern"),
                detail: detail,
                badges: ["CoreHaptics", "\(res.transientCount) hits", "AHAP"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension GenerateHapticPatternIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension GenerateHapticPatternIntent: LongRunningIntent {}

struct CreateDynamicWallpaperIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Create Dynamic Light/Dark Wallpaper (.heic)"
    static let description = IntentDescription(
        "Combines a Light & Dark photo pair — or synthesizes a twilight Dark variant from a single photo — into a native macOS appearance-switching dynamic wallpaper (.heic).",
        categoryName: "Studio AI",
        searchKeywords: ["dynamic wallpaper", "heic", "light dark", "다이나믹 배경화면", "ダイナミック壁紙", "动态壁纸"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Photo(s)", supportedContentTypes: [.image])
    var inputFiles: [IntentFile]

    static var parameterSummary: some ParameterSummary {
        Summary("Create dynamic Light/Dark HEIC wallpaper from \(\.$inputFiles)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Packaging dynamic Light/Dark HEIC wallpaper…")

        let res = try await StudioPrismAppleEngines.createDynamicAppearanceWallpaperHEIC(inputFiles)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .heic)
        progress.completedUnitCount = 100

        let detail = String(localized: "Created dynamic Light/Dark wallpaper (\(res.width)×\(res.height), .heic).")
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Dynamic Wallpaper"),
                detail: detail,
                badges: ["Light/Dark", "\(res.width)×\(res.height)", "HEIC"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension CreateDynamicWallpaperIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension CreateDynamicWallpaperIntent: LongRunningIntent {}

struct AnalyzeBodyPoseHUDIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Analyze Body Pose & Joint Angles"
    static let description = IntentDescription(
        "Detects 19-joint human body pose on-device with Apple Vision and renders a biomechanical angle & symmetry HUD overlay onto a photo (.png) or video (.mp4).",
        categoryName: "Studio AI",
        searchKeywords: ["pose", "skeleton", "biomechanics", "joint angle", "자세 분석", "스켈레톤", "姿勢分析", "姿态分析"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Photo or Video", supportedContentTypes: [.image, .movie])
    var inputFile: IntentFile

    @Parameter(title: "HUD Style", description: "neon, clinical, or minimal.", default: "neon")
    var style: String

    static var parameterSummary: some ParameterSummary {
        Summary("Analyze body pose in \(\.$inputFile) with \(\.$style) HUD")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 18
        progress.localizedDescription = String(localized: "Detecting Vision body pose & rendering HUD…")

        let res = try await StudioPrismAppleEngines.analyzeBodyPoseBiomechanics(inputFile, style: style)
        let outType: UTType = res.isVideo ? .mpeg4Movie : .png
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: outType)
        progress.completedUnitCount = 100

        let detail = String(localized: "Detected \(res.summary.jointCount) joints (\(res.summary.symmetryScore)% symmetry).")
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Body Pose HUD"),
                detail: detail,
                badges: ["Vision Pose", "\(res.summary.symmetryScore)% sym", res.isVideo ? "MP4" : "PNG"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension AnalyzeBodyPoseHUDIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension AnalyzeBodyPoseHUDIntent: LongRunningIntent {}

struct CreateSyncedLyricVideoIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Create Synced Lyric Video (.mp4)"
    static let description = IntentDescription(
        "Renders an Apple Music-inspired Liquid Glass kinetic lyric video (.mp4) from audio and .lrc/.srt/.vtt lyrics (with automatic on-device speech transcription fallback).",
        categoryName: "Studio AI",
        searchKeywords: ["lyric video", "lrc", "karaoke", "가사 영상", "리릭 비디오", "歌詞動画", "歌词视频"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Audio, Lyrics & Optional Cover", supportedContentTypes: [.audio, .movie, .plainText, .image, .item])
    var inputFiles: [IntentFile]

    @Parameter(title: "Aspect Ratio", description: "portrait (9:16) or landscape (16:9).", default: "portrait")
    var aspect: String

    static var parameterSummary: some ParameterSummary {
        Summary("Render \(\.$aspect) synced lyric video from \(\.$inputFiles)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 15
        progress.localizedDescription = String(localized: "Rendering Liquid Glass synced lyric video…")

        let res = try await StudioPrismAppleEngines.createSyncedLyricVideo(inputFiles, aspect: aspect)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .mpeg4Movie)
        progress.completedUnitCount = 100

        let detail = String(localized: "Rendered lyric video with \(res.lineCount) timed verses (\(Int(res.durationSeconds.rounded()))s).")
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Synced Lyric Video"),
                detail: detail,
                badges: ["CoreText", "\(res.lineCount) lines", "MP4"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension CreateSyncedLyricVideoIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension CreateSyncedLyricVideoIntent: LongRunningIntent {}

struct MasterOrStyleAudioIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Master or Style Audio (.m4a)"
    static let description = IntentDescription(
        "Processes audio offline through AVAudioEngine 5-band parametric EQ, reverb, pitch/rate DSP, and true-peak limiter for Studio Mastering, Lo-Fi Vinyl, Slowed+Reverb, Nightcore, or Broadcast Radio.",
        categoryName: "Studio AI",
        searchKeywords: ["master", "lofi", "slowed", "nightcore", "lufs", "마스터링", "로파이", "슬로우", "マスタリング", "母带"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Audio File", supportedContentTypes: [.audio, .movie])
    var inputFile: IntentFile

    @Parameter(title: "DSP Preset", description: "master, lofi, slowed, nightcore, or broadcast.", default: "master")
    var preset: String

    @Parameter(title: "Target LUFS", default: -14.0)
    var targetLUFS: Double

    static var parameterSummary: some ParameterSummary {
        Summary("Process \(\.$inputFile) with \(\.$preset) preset at \(\.$targetLUFS) LUFS")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 15
        progress.localizedDescription = String(localized: "Mastering audio through AVAudioEngine DSP…")

        let res = try await StudioPrismAppleEngines.masterOrStyleAudio(inputFile, preset: preset, targetLUFS: targetLUFS)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .mpeg4Audio)
        progress.completedUnitCount = 100

        let detail = String(localized: "Processed '\(res.metrics.presetName)' to \(String(format: "%.1f", res.metrics.outputLUFS)) LUFS.")
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: res.metrics.presetName,
                detail: detail,
                badges: ["AVAudioEngine", "\(String(format: "%.1f", res.metrics.outputLUFS)) LUFS", "M4A"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension MasterOrStyleAudioIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension MasterOrStyleAudioIntent: LongRunningIntent {}

struct ExploreSQLiteDatabaseIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Explore or Export SQLite Database"
    static let description = IntentDescription(
        "Inspects any .sqlite/.db file read-only on-device with native SQLite3 and FoundationModels to export an interactive HTML Explorer, CSV table, or structured JSON.",
        categoryName: "Studio AI",
        searchKeywords: ["sqlite", "database", "db", "schema", "csv", "json", "데이터베이스", "스키마", "データベース", "数据库"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "SQLite Database", supportedContentTypes: [.data, .item])
    var inputFile: IntentFile

    @Parameter(title: "Output Format", description: "html, csv, or json.", default: "html")
    var outputFormat: String

    @Parameter(title: "Table Filter")
    var tableName: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Export \(\.$inputFile) as \(\.$outputFormat)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Inspecting SQLite3 schema & rows…")

        let res = try await StudioPrismAppleEngines.exportSQLiteStudioReport(inputFile, outputFormat: outputFormat, tableNameFilter: tableName)
        let fmt = outputFormat.lowercased()
        let ut: UTType = fmt == "csv" ? .commaSeparatedText : (fmt == "json" ? .json : .html)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: ut)
        progress.completedUnitCount = 100

        let detail = String(localized: "Exported \(res.tableCount) SQLite tables (\(res.totalRows) rows).")
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "SQLite Explorer"),
                detail: detail,
                badges: ["SQLite3", "\(res.tableCount) tables", fmt.uppercased()],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension ExploreSQLiteDatabaseIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension ExploreSQLiteDatabaseIntent: LongRunningIntent {}

struct ExtractColorSwatchASEIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Extract Adobe Swatch Palette (.ase)"
    static let description = IntentDescription(
        "Clusters dominant colors from an image on-device, names them with FoundationModels, and exports a binary Adobe Swatch Exchange (.ase) palette file.",
        categoryName: "Studio AI",
        searchKeywords: ["ase", "swatch", "palette", "color", "adobe", "스와치", "팔레트", "スウォッチ", "色板"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Image", supportedContentTypes: [.image])
    var inputFile: IntentFile

    @Parameter(title: "Swatch Count", default: 8)
    var swatchCount: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Extract \(\.$swatchCount) color swatches (.ase) from \(\.$inputFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Extracting color swatches into binary .ase…")

        let res = try await StudioPrismAppleEngines.extractColorSwatchASE(inputFile, swatchCount: swatchCount)
        let ut = UTType(filenameExtension: "ase") ?? .data
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: ut)
        progress.completedUnitCount = 100

        let detail = String(localized: "Extracted \(res.swatches.count)-color Adobe Swatch palette '\(res.paletteTitle)'.")
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Adobe Swatch Palette"),
                detail: detail,
                badges: ["\(res.swatches.count) swatches", "ASE"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension ExtractColorSwatchASEIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension ExtractColorSwatchASEIntent: LongRunningIntent {}

struct DevelopCameraRAWIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Develop Camera RAW Photo"
    static let description = IntentDescription(
        "Develops a Camera RAW sensor photo (.dng, .cr3, .nef, .arw, .raf) through Apple Core Image CIRAWFilter into Display P3 with optional EV exposure adjustment and film presets.",
        categoryName: "Studio AI",
        searchKeywords: ["raw", "dng", "cr3", "nef", "arw", "develop", "ciraw", "p3", "hdr", "현상", "로우", "現像"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "RAW Image", supportedContentTypes: [.image])
    var inputFile: IntentFile

    @Parameter(title: "Preset", default: "natural")
    var preset: String

    @Parameter(title: "Exposure (EV)", default: 0.0)
    var exposureEV: Double

    @Parameter(title: "Output Format", default: "heic")
    var outputFormat: String

    static var parameterSummary: some ParameterSummary {
        Summary("Develop \(\.$inputFile) RAW with \(\.$preset) preset at \(\.$exposureEV) EV")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 15
        progress.localizedDescription = String(localized: "Developing Camera RAW photo through CIRAWFilter…")

        let res = try await StudioAuroraAppleEngines.developCameraRAW(
            inputFile,
            preset: preset,
            exposureEV: exposureEV,
            outputFormat: outputFormat
        )
        let ut = UTType(filenameExtension: res.output.fileExtension) ?? .heic
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: ut)
        progress.completedUnitCount = 100

        let detail = String(localized: "Developed \(res.cameraModel) RAW with \(res.presetLabel) (\(res.dimensions) Display P3).")
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Camera RAW Lab"),
                detail: detail,
                badges: [res.presetLabel, res.output.fileExtension.uppercased(), "P3"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension DevelopCameraRAWIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension DevelopCameraRAWIntent: LongRunningIntent {}

struct CreateWalletPassIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Create Apple Wallet Pass (.pkpass)"
    static let description = IntentDescription(
        "Extracts ticket, boarding pass, coupon, or calendar event details and barcodes on-device using Vision and FoundationModels into a PassKit (.pkpass) bundle with SHA-1 manifest.",
        categoryName: "Studio AI",
        searchKeywords: ["pkpass", "wallet", "pass", "ticket", "boarding", "coupon", "월렛", "티켓", "탑승권", "ウォレット"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Ticket or Event Files", supportedContentTypes: [.item])
    var inputFiles: [IntentFile]

    @Parameter(title: "Pass Style", default: "")
    var styleHint: String

    @Parameter(title: "Title", default: "")
    var titleHint: String

    static var parameterSummary: some ParameterSummary {
        Summary("Create Apple Wallet pass (.pkpass) from \(\.$inputFiles)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Assembling Apple Wallet pass (.pkpass)…")

        let res = try await StudioAuroraAppleEngines.createWalletPassPKPass(
            inputFiles,
            styleHint: styleHint.isEmpty ? nil : styleHint,
            titleHint: titleHint.isEmpty ? nil : titleHint
        )
        let ut = UTType(filenameExtension: "pkpass") ?? .data
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: ut)
        progress.completedUnitCount = 100

        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Apple Wallet Pass"),
                detail: res.summaryText,
                badges: [res.parsed.style.displayLabel, "PKPASS"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension CreateWalletPassIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension CreateWalletPassIntent: LongRunningIntent {}

struct TranscribeMusicXMLScoreIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Transcribe MusicXML Sheet Music (.musicxml)"
    static let description = IntentDescription(
        "Transcribes an audio melody or converts a Standard MIDI (.mid) file on-device into an engraved W3C MusicXML 4.0 digital sheet score (.musicxml) with automatic key signature estimation and optional transposition.",
        categoryName: "Studio AI",
        searchKeywords: ["musicxml", "mxl", "sheet music", "score", "midi", "transpose", "악보", "오선지", "楽譜", "乐谱"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Audio, MIDI, or MusicXML", supportedContentTypes: [.item])
    var inputFile: IntentFile

    @Parameter(title: "Transpose (Semitones)", default: 0)
    var transposeSemitones: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Engrave MusicXML score from \(\.$inputFile) (transpose \(\.$transposeSemitones))")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 15
        progress.localizedDescription = String(localized: "Engraving MusicXML 4.0 digital sheet score…")

        let res = try await StudioAuroraAppleEngines.generateMusicXMLScore(
            [inputFile],
            transposeSemitones: transposeSemitones
        )
        let ut = UTType(filenameExtension: "musicxml") ?? .xml
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: ut)
        progress.completedUnitCount = 100

        let detail = String(localized: "Engraved '\(res.score.title)' (\(res.score.measureCount) measures, \(res.score.keyName), \(res.score.tempoBPM) BPM).")
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "MusicXML Sheet Score"),
                detail: detail,
                badges: [res.score.keyName, "\(res.score.measureCount) bars", "MusicXML"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension TranscribeMusicXMLScoreIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension TranscribeMusicXMLScoreIntent: LongRunningIntent {}

struct BuildAnkiFlashcardDeckIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Build Anki Flashcard Deck (.apkg)"
    static let description = IntentDescription(
        "Synthesizes active-recall Q&A flashcards from PDFs, photos, notes, CSV tables, or a study topic on-device using FoundationModels and compiles a ready-to-import Anki (.apkg) SQLite deck.",
        categoryName: "Studio AI",
        searchKeywords: ["anki", "apkg", "flashcard", "deck", "study", "srs", "안키", "암기카드", "暗記", "闪卡"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Study Files", supportedContentTypes: [.item])
    var inputFiles: [IntentFile]

    @Parameter(title: "Deck Title", default: "")
    var deckTitle: String

    @Parameter(title: "Card Count", default: 12)
    var cardCount: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Build \(\.$cardCount)-card Anki deck (.apkg) from \(\.$inputFiles)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 15
        progress.localizedDescription = String(localized: "Compiling Anki spaced-repetition deck (.apkg)…")

        let res = try await StudioAuroraAppleEngines.generateAnkiFlashcardDeck(
            inputFiles,
            deckTitle: deckTitle.isEmpty ? nil : deckTitle,
            cardCount: cardCount
        )
        let ut = UTType(filenameExtension: "apkg") ?? .data
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: ut)
        progress.completedUnitCount = 100

        let detail = String(localized: "Compiled '\(res.deck.deckName)' with \(res.deck.cards.count) Anki flashcards (.apkg).")
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Anki Flashcard Deck"),
                detail: detail,
                badges: ["\(res.deck.cards.count) cards", "APKG"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension BuildAnkiFlashcardDeckIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension BuildAnkiFlashcardDeckIntent: LongRunningIntent {}

struct CreateLongExposurePhotoIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Create Long-Exposure or Chrono Photo"
    static let description = IntentDescription(
        "Aligns video frames or burst photos using Apple Vision image registration and blends them via Accelerate vDSP into a silky ND long exposure, glowing neon light trails, or a stroboscopic action chrono-sequence (.png).",
        categoryName: "Studio AI",
        searchKeywords: ["long exposure", "light trails", "chrono", "stroboscopic", "nd filter", "장노출", "빛궤적", "잔상", "長時間露光"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Video or Photo Burst", supportedContentTypes: [.movie, .image])
    var inputFiles: [IntentFile]

    @Parameter(title: "Blend Mode", default: "silky")
    var mode: String

    @Parameter(title: "Frame Count", default: 18)
    var frameCount: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Blend \(\.$frameCount) \(\.$mode) frames from \(\.$inputFiles)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 10
        progress.localizedDescription = String(localized: "Aligning frames & blending via Accelerate vDSP…")

        let res = try await StudioAuroraAppleEngines.createComputationalLongExposure(
            inputFiles,
            mode: mode,
            frameCount: frameCount,
            stabilize: true
        )
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .png)
        progress.completedUnitCount = 100

        let detail = String(localized: "Blended \(res.usedFrames) aligned frames into \(res.modeLabel).")
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: detail),
            snippetIntent: StudioResultSnippetIntent(
                headline: res.modeLabel,
                detail: detail,
                badges: ["\(res.usedFrames) frames", "PNG"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension CreateLongExposurePhotoIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension CreateLongExposurePhotoIntent: LongRunningIntent {}

struct GenerateUnifiedDiffPatchIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Generate Unified Diff Patch (.diff)"
    static let description = IntentDescription(
        "Compares two text, source code, or configuration files on-device and exports a standard POSIX/Git unified diff patch (.diff).",
        categoryName: "Studio AI",
        searchKeywords: ["diff", "patch", "unified", "git", "compare", "디프", "패치", "差分"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Original File", supportedContentTypes: [.item])
    var firstFile: IntentFile

    @Parameter(title: "Updated File", supportedContentTypes: [.item])
    var secondFile: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("Generate unified diff between \(\.$firstFile) and \(\.$secondFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 30
        progress.localizedDescription = String(localized: "Computing POSIX unified diff patch…")

        let res = try StudioAuroraAppleEngines.generateUnifiedDiffPatch(firstFile, secondFile, contextLines: 3)
        let ut = UTType(filenameExtension: "diff") ?? .plainText
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: ut)
        progress.completedUnitCount = 100

        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Unified Diff Patch"),
                detail: res.summaryText,
                badges: ["+\(res.additions)", "-\(res.deletions)", "DIFF"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension GenerateUnifiedDiffPatchIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension GenerateUnifiedDiffPatchIntent: LongRunningIntent {}

struct AuditPlistOrStringCatalogIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Convert Plist or Audit String Catalog"
    static let description = IntentDescription(
        "Decodes Apple Binary/XML .plist property lists to XML, Binary, or JSON, or audits Xcode .xcstrings localization catalogs for coverage, missing translations, and format-specifier mismatches.",
        categoryName: "Studio AI",
        searchKeywords: ["plist", "bplist", "xcstrings", "localization", "audit", "json", "xml", "로컬라이징", "번역누락"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Plist or String Catalog", supportedContentTypes: [.item])
    var inputFile: IntentFile

    @Parameter(title: "Output Format", default: "inspect")
    var targetFormat: String

    static var parameterSummary: some ParameterSummary {
        Summary("Process \(\.$inputFile) as \(\.$targetFormat)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Inspecting property list / localization catalog…")

        let res = try await StudioAuroraAppleEngines.convertOrAuditPlistOrCatalog(inputFile, targetFormat: targetFormat)
        let ut = UTType(filenameExtension: res.output.fileExtension) ?? .data
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: ut)
        progress.completedUnitCount = 100

        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Plist & Catalog Studio"),
                detail: res.summaryText,
                badges: [res.badge, res.output.fileExtension.uppercased()],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension AuditPlistOrStringCatalogIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension AuditPlistOrStringCatalogIntent: LongRunningIntent {}

// MARK: - Nebula Studio App Intents

struct BuildOrConvertExcelXLSXIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Build or Convert Excel Workbook"
    static let description = IntentDescription(
        "Creates a styled Microsoft Excel (.xlsx) workbook from CSV, JSON, SQLite tables, scanned receipt images, or a topic — or exports an existing .xlsx to CSV or JSON.",
        categoryName: "Studio AI",
        searchKeywords: ["excel", "xlsx", "spreadsheet", "workbook", "csv", "json", "sqlite", "엑셀", "エクセル"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Input Files", supportedContentTypes: [.item])
    var files: [IntentFile]?

    @Parameter(title: "Target Format", default: "xlsx")
    var targetFormat: String

    @Parameter(title: "Topic or Title")
    var topic: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Convert \(\.$files) as Excel \(\.$targetFormat)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Building or converting Excel (.xlsx) workbook…")

        let res = try await StudioNebulaAppleEngines.createOrConvertExcelXLSX(
            files ?? [],
            targetFormat: targetFormat,
            titleHint: topic,
            promptTopic: topic
        )
        let ut = UTType(filenameExtension: res.output.fileExtension) ?? .spreadsheet
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: ut)
        progress.completedUnitCount = 100

        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Excel Workbook Studio"),
                detail: res.summaryText,
                badges: ["\(res.sheetCount) SHEETS", "\(res.rowCount) ROWS", res.output.fileExtension.uppercased()],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension BuildOrConvertExcelXLSXIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension BuildOrConvertExcelXLSXIntent: LongRunningIntent {}

struct BuildOrConvertWordDOCXIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Build or Convert Word Document"
    static let description = IntentDescription(
        "Creates a styled Microsoft Word (.docx) document from Markdown, PDF, scanned photos, or a topic — or converts an existing .docx to PDF or Markdown.",
        categoryName: "Studio AI",
        searchKeywords: ["word", "docx", "document", "pages", "pdf", "markdown", "워드", "ワード"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Input Files", supportedContentTypes: [.item])
    var files: [IntentFile]?

    @Parameter(title: "Target Format", default: "docx")
    var targetFormat: String

    @Parameter(title: "Topic or Title")
    var topic: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Convert \(\.$files) as Word \(\.$targetFormat)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Building or converting Word (.docx) document…")

        let res = try await StudioNebulaAppleEngines.createOrConvertWordDOCX(
            files ?? [],
            targetFormat: targetFormat,
            titleHint: topic,
            promptTopic: topic
        )
        let ut = UTType(filenameExtension: res.output.fileExtension) ?? .data
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: ut)
        progress.completedUnitCount = 100

        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Word Document Studio"),
                detail: res.summaryText,
                badges: ["\(res.wordCount) WORDS", res.output.fileExtension.uppercased()],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension BuildOrConvertWordDOCXIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension BuildOrConvertWordDOCXIntent: LongRunningIntent {}

struct StudioAES256VaultIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Encrypt or Unlock AES-256 Vault"
    static let description = IntentDescription(
        "Seals files on-device inside a zero-knowledge CryptoKit AES-256-GCM encrypted .myvault container (PBKDF2-HMAC-SHA256, 200k rounds), or unlocks an existing .myvault.",
        categoryName: "Studio AI",
        searchKeywords: ["vault", "myvault", "aes", "encrypt", "decrypt", "unlock", "password", "암호화", "볼트", "暗号化", "加密"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Files", supportedContentTypes: [.item])
    var files: [IntentFile]

    @Parameter(title: "Mode", default: "auto")
    var mode: String

    @Parameter(title: "Passphrase")
    var passphrase: String?

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$mode) AES-256 vault for \(\.$files)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Running PBKDF2-SHA256 & AES-256-GCM vault cipher…")

        let res = try await StudioNebulaAppleEngines.encryptOrDecryptVault(
            files,
            mode: mode,
            passphrase: passphrase
        )
        let intentFiles = res.outputs.map { out in
            IntentFile(fileURL: out.url, filename: out.filename, type: UTType(filenameExtension: out.fileExtension) ?? .data)
        }
        progress.completedUnitCount = 100
        let dialogText = res.generatedPassphrase.map { "\(res.summaryText) Passphrase: \($0)" } ?? res.summaryText
        return .result(
            value: intentFiles,
            dialog: IntentDialog(stringLiteral: dialogText),
            snippetIntent: StudioResultSnippetIntent(
                headline: res.isEncrypted ? String(localized: "AES-256 Studio Vault") : String(localized: "Vault Unlocked"),
                detail: res.summaryText,
                badges: ["AES-256-GCM", res.isEncrypted ? "LOCKED" : "UNLOCKED"],
                outputFileCount: intentFiles.count
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension StudioAES256VaultIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension StudioAES256VaultIntent: LongRunningIntent {}

struct InvisibleImageProvenanceSealIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Embed or Verify Invisible Image Seal"
    static let description = IntentDescription(
        "Embeds or verifies a visually lossless, SHA-256 hashed 3x majority-voted LSB copyright provenance watermark inside a PNG image.",
        categoryName: "Studio AI",
        searchKeywords: ["watermark", "seal", "invisible", "steganography", "copyright", "provenance", "비가시", "워터마크"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Image", supportedContentTypes: [.image])
    var image: IntentFile

    @Parameter(title: "Mode", default: "embed")
    var mode: String

    @Parameter(title: "Message")
    var message: String?

    @Parameter(title: "Author")
    var author: String?

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$mode) invisible provenance seal on \(\.$image)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile?> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 30
        progress.localizedDescription = String(localized: "Processing invisible PNG provenance seal…")

        let res = try StudioNebulaAppleEngines.applyOrInspectInvisibleImageSeal(
            image,
            mode: mode,
            message: message,
            author: author
        )
        let outFile = res.output.map { IntentFile(fileURL: $0.url, filename: $0.filename, type: .png) }
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Invisible Provenance Seal"),
                detail: res.summaryText,
                badges: [res.seal.verified ? "VERIFIED" : "CHECK", "PNG"],
                outputFileCount: outFile == nil ? 0 : 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension InvisibleImageProvenanceSealIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension InvisibleImageProvenanceSealIntent: LongRunningIntent {}

struct AuditX509CertificateIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Audit or Convert X.509 Certificate"
    static let description = IntentDescription(
        "Inspects SSL/TLS X.509 certificates (.pem, .cer, .crt, .der) via Apple Security for expiry countdown, SANs, key size, and SHA-256 fingerprint, or converts PEM ↔ DER.",
        categoryName: "Studio AI",
        searchKeywords: ["x509", "ssl", "tls", "certificate", "pem", "der", "expiry", "인증서", "証明書", "证书"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Certificate File", supportedContentTypes: [.item])
    var certificate: IntentFile

    @Parameter(title: "Target Format", default: "inspect")
    var targetFormat: String

    static var parameterSummary: some ParameterSummary {
        Summary("Audit \(\.$certificate) as \(\.$targetFormat)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 30
        progress.localizedDescription = String(localized: "Auditing X.509 SSL/TLS certificate…")

        let res = try StudioNebulaAppleEngines.inspectOrConvertCertificate(certificate, targetFormat: targetFormat)
        let ut = UTType(filenameExtension: res.output.fileExtension) ?? .x509Certificate
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: ut)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "X.509 Certificate Lab"),
                detail: res.summaryText,
                badges: [res.cert.status.rawValue.uppercased(), "\(res.cert.keyAlgorithm) \(res.cert.keyBitSize)"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension AuditX509CertificateIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension AuditX509CertificateIntent: LongRunningIntent {}

struct JupyterNotebookLabIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Process or Build Jupyter Notebook"
    static let description = IntentDescription(
        "Exports Jupyter Notebooks (.ipynb) to Python scripts, Markdown, or PDF — or generates a tailored Python 3 EDA .ipynb from an attached CSV dataset.",
        categoryName: "Studio AI",
        searchKeywords: ["jupyter", "ipynb", "notebook", "python", "eda", "pandas", "주피터", "노트북"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Input Files", supportedContentTypes: [.item])
    var files: [IntentFile]

    @Parameter(title: "Target Format", default: "py")
    var targetFormat: String

    static var parameterSummary: some ParameterSummary {
        Summary("Export \(\.$files) as \(\.$targetFormat) via Jupyter Lab")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Processing Jupyter Notebook (.ipynb)…")

        let res = try await StudioNebulaAppleEngines.processOrCreateJupyterNotebook(files, targetFormat: targetFormat)
        let ut = UTType(filenameExtension: res.output.fileExtension) ?? .plainText
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: ut)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Jupyter Notebook Lab"),
                detail: res.summaryText,
                badges: ["\(res.cellCount) CELLS", res.output.fileExtension.uppercased()],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension JupyterNotebookLabIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension JupyterNotebookLabIntent: LongRunningIntent {}

struct ProcessEmailEMLIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Inspect or Archive Email (.eml)"
    static let description = IntentDescription(
        "Decodes RFC 5322 MIME .eml messages on-device, checks SPF/DKIM/DMARC headers, extracts attachments, archives to PDF, or drafts an AI reply.",
        categoryName: "Studio AI",
        searchKeywords: ["eml", "email", "mime", "spf", "dkim", "attachments", "이메일", "메일"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Email (.eml)", supportedContentTypes: [.item])
    var emailFile: IntentFile

    @Parameter(title: "Mode", default: "inspect")
    var mode: String

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$mode) email \(\.$emailFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Decoding RFC 5322 email (.eml)…")

        let res = try await StudioNebulaAppleEngines.processEmailEML(emailFile, mode: mode)
        let outFiles = res.outputs.map {
            IntentFile(fileURL: $0.url, filename: $0.filename, type: UTType(filenameExtension: $0.fileExtension) ?? .data)
        }
        progress.completedUnitCount = 100
        return .result(
            value: outFiles,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Email Archive Studio"),
                detail: res.summaryText,
                badges: ["EML", "\(res.email.attachments.count) ATTACH"],
                outputFileCount: outFiles.count
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension ProcessEmailEMLIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension ProcessEmailEMLIntent: LongRunningIntent {}

struct ForensicAudioSpectrogramIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Analyze Forensic Audio Spectrogram"
    static let description = IntentDescription(
        "Runs an Accelerate vDSP FFT spectrogram on audio/video, detects lossy brickwall cutoffs (fake FLAC check), measures peak/crest/clipping, and renders a high-DPI PNG.",
        categoryName: "Studio AI",
        searchKeywords: ["spectrogram", "fft", "lossless", "flac", "cutoff", "audio", "스펙트로그램", "スペクトログラム", "频谱图"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Audio or Video File", supportedContentTypes: [.audio, .movie])
    var mediaFile: IntentFile

    @Parameter(title: "Color Map", default: "magma")
    var colorMap: String

    @Parameter(title: "Frequency Scale", default: "log")
    var scale: String

    static var parameterSummary: some ParameterSummary {
        Summary("Render \(\.$colorMap) spectrogram for \(\.$mediaFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Computing Accelerate vDSP FFT spectrogram…")

        let res = try await StudioNebulaAppleEngines.analyzeAudioSpectrogram(mediaFile, colorMap: colorMap, scale: scale)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .png)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Forensic Spectrogram"),
                detail: res.summaryText,
                badges: [String(format: "%.1f kHz", res.report.estimatedCutoffHz / 1000.0), "PNG"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension ForensicAudioSpectrogramIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension ForensicAudioSpectrogramIntent: LongRunningIntent {}

struct PublishComicCBZIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Publish Comic or Manga Archive (.cbz)"
    static let description = IntentDescription(
        "Compiles images or PDF pages into a sorted .cbz comic archive with ComicInfo.xml metadata (including optional RTL Manga reading direction).",
        categoryName: "Studio AI",
        searchKeywords: ["cbz", "comic", "manga", "rtl", "archive", "만화", "코믹", "漫画"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Pages (Images or PDF)", supportedContentTypes: [.image, .pdf, .item])
    var files: [IntentFile]

    @Parameter(title: "Right-to-Left Manga Mode", default: false)
    var isMangaRTL: Bool

    @Parameter(title: "Title")
    var title: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Build .cbz archive from \(\.$files)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 20
        progress.localizedDescription = String(localized: "Assembling .cbz comic archive…")

        let res = try await StudioNebulaAppleEngines.createOrInspectComicCBZ(files, titleHint: title, isMangaRTL: isMangaRTL)
        let ut = UTType(filenameExtension: "cbz") ?? .zip
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: ut)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Comic Archive Studio"),
                detail: res.summaryText,
                badges: ["\(res.pageCount) PAGES", res.isMangaRTL ? "RTL MANGA" : "CBZ"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension PublishComicCBZIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension PublishComicCBZIntent: LongRunningIntent {}

struct GenerateMermaidDiagramIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Generate Mermaid Diagram (.mmd)"
    static let description = IntentDescription(
        "Synthesizes an offline-renderable Mermaid flowchart, sequence, or state diagram (.mmd) from code, documents, or a natural-language topic via FoundationModels.",
        categoryName: "Studio AI",
        searchKeywords: ["mermaid", "mmd", "flowchart", "sequence", "diagram", "architecture", "머메이드", "플로우차트", "순서도"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Source Files", supportedContentTypes: [.item])
    var files: [IntentFile]?

    @Parameter(title: "Diagram Type", default: "flowchart")
    var diagramType: String

    @Parameter(title: "Topic")
    var topic: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Generate Mermaid \(\.$diagramType) diagram for \(\.$topic)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Synthesizing Mermaid diagram (.mmd)…")

        let res = try await StudioNebulaAppleEngines.createOrInspectMermaidDiagram(files ?? [], diagramType: diagramType, promptTopic: topic)
        let ut = UTType(filenameExtension: "mmd") ?? .plainText
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: ut)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Mermaid Diagram Studio"),
                detail: res.summaryText,
                badges: ["\(res.diagram.nodes.count) NODES", "MMD"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension GenerateMermaidDiagramIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension GenerateMermaidDiagramIntent: LongRunningIntent {}

struct TranscodeStructuredConfigIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Convert YAML, TOML, or JSON Config"
    static let description = IntentDescription(
        "Transcodes structured configuration files deterministically offline between YAML (.yaml), TOML (.toml), and JSON (.json).",
        categoryName: "Studio AI",
        searchKeywords: ["yaml", "yml", "toml", "json", "config", "convert", "설정", "변환"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Config File", supportedContentTypes: [.item])
    var configFile: IntentFile

    @Parameter(title: "Target Format", default: "json")
    var targetFormat: String

    static var parameterSummary: some ParameterSummary {
        Summary("Convert \(\.$configFile) to \(\.$targetFormat)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 30
        progress.localizedDescription = String(localized: "Transcoding structured configuration…")

        let res = try StudioNebulaAppleEngines.convertStructuredConfig(configFile, targetFormat: targetFormat)
        let ut = UTType(filenameExtension: res.output.fileExtension) ?? .plainText
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: ut)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Config Transcoder"),
                detail: res.summaryText,
                badges: ["\(res.sourceFormat) → \(res.targetFormat)"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension TranscodeStructuredConfigIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension TranscodeStructuredConfigIntent: LongRunningIntent {}

// MARK: - Celestia Studio App Intents

struct BuildOrConvertPowerPointPPTXIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Build or Convert PowerPoint Presentation (.pptx)"
    static let description = IntentDescription(
        "Creates a styled 16:9 OpenXML PowerPoint (.pptx) deck with adaptive themes, embedded images, and AI speaker notes — or exports an existing .pptx to PDF or Markdown.",
        categoryName: "Studio AI",
        searchKeywords: ["pptx", "powerpoint", "keynote", "slides", "deck", "presentation", "파워포인트", "프레젠테이션", "슬라이드"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Source Files", supportedContentTypes: [.item])
    var files: [IntentFile]?

    @Parameter(title: "Topic or Title")
    var topic: String?

    @Parameter(title: "Theme", default: "midnight")
    var theme: String

    @Parameter(title: "Slide Count", default: 6)
    var slideCount: Int

    @Parameter(title: "Target Format", default: "pptx")
    var targetFormat: String

    static var parameterSummary: some ParameterSummary {
        Summary("Build or convert \(\.$targetFormat) presentation for \(\.$topic)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Compiling 16:9 OpenXML PowerPoint deck (.pptx)…")

        let res = try await StudioCelestiaAppleEngines.createOrConvertPresentationPPTX(
            files ?? [],
            targetFormat: targetFormat,
            theme: theme,
            slideCount: max(3, min(slideCount, 14)),
            titleHint: topic,
            promptTopic: topic
        )
        let ut = UTType(filenameExtension: res.output.fileExtension) ?? .data
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: ut)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "PowerPoint Studio"),
                detail: res.summaryText,
                badges: ["\(res.deck.slides.count) SLIDES", res.output.fileExtension.uppercased()],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension BuildOrConvertPowerPointPPTXIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension BuildOrConvertPowerPointPPTXIntent: LongRunningIntent {}

struct GenerateOrConvertChordProIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Create or Transpose ChordPro Lead Sheet (.cho)"
    static let description = IntentDescription(
        "Detects chords from audio via Accelerate vDSP or harmonizes lyrics into a playable ChordPro (.cho) sheet, transposes keys, or prints a PDF songbook with guitar fretboard diagrams.",
        categoryName: "Studio AI",
        searchKeywords: ["chordpro", "cho", "guitar", "chords", "lead sheet", "songbook", "fretboard", "transpose", "코드 악보", "기타 코드"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Audio, Lyrics, or .cho File", supportedContentTypes: [.item])
    var files: [IntentFile]?

    @Parameter(title: "Song Title or Topic")
    var topic: String?

    @Parameter(title: "Transpose Semitones", default: 0)
    var transposeSemitones: Int

    @Parameter(title: "Target Format", default: "cho")
    var targetFormat: String

    static var parameterSummary: some ParameterSummary {
        Summary("Generate \(\.$targetFormat) ChordPro lead sheet for \(\.$topic)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Analyzing chords & building playable ChordPro sheet (.cho)…")

        let res = try await StudioCelestiaAppleEngines.generateOrConvertChordPro(
            files ?? [],
            targetFormat: targetFormat,
            transposeSemitones: max(-6, min(transposeSemitones, 6)),
            titleHint: topic,
            promptTopic: topic
        )
        let ut = UTType(filenameExtension: res.output.fileExtension) ?? .plainText
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: ut)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "ChordPro Lead Sheet"),
                detail: res.summaryText,
                badges: [res.sheet.key, "\(res.sheet.uniqueChords.count) CHORDS"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension GenerateOrConvertChordProIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension GenerateOrConvertChordProIntent: LongRunningIntent {}

struct BuildOrConvertMindMapOPMLIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Build or Convert OPML Mind Map (.opml)"
    static let description = IntentDescription(
        "Synthesizes an OPML 2.0 hierarchical mind map compatible with MindNode & XMind from documents or a topic, or converts .opml to Markdown or Mermaid.",
        categoryName: "Studio AI",
        searchKeywords: ["opml", "mindmap", "mind map", "outline", "mindnode", "xmind", "마인드맵", "개요"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Source Files", supportedContentTypes: [.item])
    var files: [IntentFile]?

    @Parameter(title: "Topic or Title")
    var topic: String?

    @Parameter(title: "Target Format", default: "opml")
    var targetFormat: String

    static var parameterSummary: some ParameterSummary {
        Summary("Build \(\.$targetFormat) mind map for \(\.$topic)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Synthesizing hierarchical OPML 2.0 mind map (.opml)…")

        let res = try await StudioCelestiaAppleEngines.createOrConvertMindMapOPML(
            files ?? [],
            targetFormat: targetFormat,
            titleHint: topic,
            promptTopic: topic
        )
        let ut = UTType(filenameExtension: res.output.fileExtension) ?? .xml
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: ut)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "OPML Mind Map"),
                detail: res.summaryText,
                badges: ["\(res.map.totalNodeCount) NODES", res.output.fileExtension.uppercased()],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension BuildOrConvertMindMapOPMLIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension BuildOrConvertMindMapOPMLIntent: LongRunningIntent {}

struct ExtractOrFormatBibliographyIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Extract or Format BibTeX / RIS Citations"
    static let description = IntentDescription(
        "Extracts academic bibliographic metadata from research PDFs, screenshots, or text into deduplicated BibTeX (.bib) or RIS (.ris), and formats APA, MLA, IEEE, or Chicago lists.",
        categoryName: "Studio AI",
        searchKeywords: ["bibtex", "bib", "ris", "citation", "bibliography", "apa", "mla", "ieee", "doi", "참고문헌", "논문", "인용"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Papers or Citation Files", supportedContentTypes: [.item])
    var files: [IntentFile]?

    @Parameter(title: "Target Format", default: "bib")
    var targetFormat: String

    @Parameter(title: "Citation Style", default: "apa")
    var citationStyle: String

    static var parameterSummary: some ParameterSummary {
        Summary("Extract \(\.$targetFormat) citations in \(\.$citationStyle) style")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Extracting & formatting academic references (.bib / .ris)…")

        let res = try await StudioCelestiaAppleEngines.extractOrConvertBibliography(
            files ?? [],
            targetFormat: targetFormat,
            citationStyle: citationStyle
        )
        let ut = UTType(filenameExtension: res.output.fileExtension) ?? .plainText
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: ut)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Citation Studio"),
                detail: res.summaryText,
                badges: ["\(res.bibliography.entries.count) REFS", res.output.fileExtension.uppercased()],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension ExtractOrFormatBibliographyIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension ExtractOrFormatBibliographyIntent: LongRunningIntent {}

struct AuditOrSanitizeHARTraceIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Audit or Sanitize HAR Network Trace (.har)"
    static let description = IntentDescription(
        "Audits HTTP Archive (.har) latency waterfalls and redacts sensitive cookies, Bearer tokens, auth headers, and API keys offline — or exports safe cURL replay scripts.",
        categoryName: "Studio AI",
        searchKeywords: ["har", "http", "network", "sanitize", "redact", "cookie", "token", "curl", "waterfall", "네트워크", "트레이스"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "HAR Trace File", supportedContentTypes: [.item])
    var harFile: IntentFile

    @Parameter(title: "Mode", default: "sanitize")
    var mode: String

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$mode) HAR trace \(\.$harFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 30
        progress.localizedDescription = String(localized: "Auditing & sanitizing HTTP Archive network trace (.har)…")

        let res = try await StudioCelestiaAppleEngines.auditOrSanitizeHARTrace(harFile, mode: mode)
        let ut = UTType(filenameExtension: res.output.fileExtension) ?? .json
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: ut)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "HAR Network Lab"),
                detail: res.summaryText,
                badges: ["\(res.trace.entries.count) REQ", res.redactedCount > 0 ? "\(res.redactedCount) REDACTED" : "\(res.trace.errorCount) ERR"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension AuditOrSanitizeHARTraceIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension AuditOrSanitizeHARTraceIntent: LongRunningIntent {}

struct InspectOrConvertICCProfileIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Inspect or Convert ICC Color Profile (.icc)"
    static let description = IntentDescription(
        "Extracts embedded ICC color profiles, plots CIE 1931 gamut coverage against sRGB & Display P3, generates Apple reference profiles, or converts image color spaces.",
        categoryName: "Studio AI",
        searchKeywords: ["icc", "icm", "colorsync", "gamut", "display p3", "srgb", "adobe rgb", "cie", "색역", "컬러 프로파일"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Image or ICC File", supportedContentTypes: [.item])
    var files: [IntentFile]?

    @Parameter(title: "Mode", default: "extract")
    var mode: String

    @Parameter(title: "Target Profile", default: "displayP3")
    var targetProfile: String

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$mode) ICC color profile (\(\.$targetProfile))")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 35
        progress.localizedDescription = String(localized: "Inspecting ICC color profile & CIE 1931 gamut…")

        let res = try StudioCelestiaAppleEngines.inspectOrConvertICCProfile(files ?? [], mode: mode, targetProfileName: targetProfile)
        let ut = UTType(filenameExtension: res.output.fileExtension) ?? .data
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: ut)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "ICC Gamut Lab"),
                detail: res.summaryText,
                badges: [res.profile.colorSpace, res.profile.version],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension InspectOrConvertICCProfileIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension InspectOrConvertICCProfileIntent: LongRunningIntent {}

struct GenerateOrConvertLaTeXIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Generate or Typeset LaTeX Document (.tex)"
    static let description = IntentDescription(
        "Creates clean, compile-ready LaTeX (.tex) math and scientific papers from OCR photos, PDFs, Markdown, or a topic — or typesets existing .tex offline to PDF or Markdown.",
        categoryName: "Studio AI",
        searchKeywords: ["latex", "tex", "math", "equation", "formula", "paper", "pdf", "레이텍", "수식"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Source Files", supportedContentTypes: [.item])
    var files: [IntentFile]?

    @Parameter(title: "Title or Topic")
    var topic: String?

    @Parameter(title: "Target Format", default: "tex")
    var targetFormat: String

    static var parameterSummary: some ParameterSummary {
        Summary("Compile \(\.$targetFormat) LaTeX paper for \(\.$topic)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Compiling scientific LaTeX document (.tex)…")

        let res = try await StudioCelestiaAppleEngines.generateOrConvertLaTeX(files ?? [], targetFormat: targetFormat, titleHint: topic, promptTopic: topic)
        let ut = UTType(filenameExtension: res.output.fileExtension) ?? .plainText
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: ut)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "LaTeX Paper Studio"),
                detail: res.summaryText,
                badges: ["\(res.doc.equations.count) EQ", res.output.fileExtension.uppercased()],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension GenerateOrConvertLaTeXIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension GenerateOrConvertLaTeXIntent: LongRunningIntent {}

struct BuildOrParseRSSFeedIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Build or Parse RSS / Atom Feed (.rss)"
    static let description = IntentDescription(
        "Builds an Apple Podcasts–compliant RSS 2.0 feed from audio/video episodes with exact AVFoundation durations, or converts .rss/.atom feeds to Markdown, OPML, or JSON Feed.",
        categoryName: "Studio AI",
        searchKeywords: ["rss", "atom", "podcast", "feed", "json feed", "itunes", "팟캐스트", "피드"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Episodes or Feed Files", supportedContentTypes: [.item])
    var files: [IntentFile]?

    @Parameter(title: "Feed Title")
    var title: String?

    @Parameter(title: "Target Format", default: "rss")
    var targetFormat: String

    static var parameterSummary: some ParameterSummary {
        Summary("Build or convert \(\.$targetFormat) feed \(\.$title)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Building / parsing RSS 2.0 & Atom feed…")

        let res = try await StudioCelestiaAppleEngines.buildOrParseRSSFeed(files ?? [], targetFormat: targetFormat, titleHint: title, promptTopic: title)
        let ut = UTType(filenameExtension: res.output.fileExtension) ?? .xml
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: ut)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "RSS Feed Studio"),
                detail: res.summaryText,
                badges: ["\(res.feed.items.count) ITEMS", res.output.fileExtension.uppercased()],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension BuildOrParseRSSFeedIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension BuildOrParseRSSFeedIntent: LongRunningIntent {}

struct SculptImageTo3DSTLIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Sculpt 3D-Printable STL Relief or Lithophane"
    static let description = IntentDescription(
        "Sculpts any photo into a watertight binary .stl 3D relief or inverted lithophane mesh with solid baseplate, optional Vision subject isolation, and filament volume estimate.",
        categoryName: "Studio AI",
        searchKeywords: ["stl", "3d print", "lithophane", "relief", "mesh", "heightmap", "리소페인", "3d 프린팅", "부조"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Image File", supportedContentTypes: [.image])
    var imageFile: IntentFile

    @Parameter(title: "Mode (relief or lithophane)", default: "relief")
    var mode: String

    @Parameter(title: "Width (mm)", default: 80.0)
    var widthMM: Double

    @Parameter(title: "Isolate Foreground Subject", default: false)
    var isolateSubject: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Sculpt \(\.$imageFile) as \(\.$mode) 3D STL (\(\.$widthMM) mm)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 30
        progress.localizedDescription = String(localized: "Sculpting watertight 3D-printable STL relief mesh…")

        let res = try await StudioCelestiaAppleEngines.sculptImageTo3DSTL(
            imageFile,
            mode: mode,
            widthMM: widthMM,
            maxDepthMM: 4.2,
            isolateSubject: isolateSubject
        )
        let ut = UTType(filenameExtension: "stl") ?? .data
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: ut)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "3D STL Sculptor"),
                detail: res.summaryText,
                badges: [String(format: "%.0f×%.0fmm", res.stats.widthMM, res.stats.heightMM), "STL"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension SculptImageTo3DSTLIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension SculptImageTo3DSTLIntent: LongRunningIntent {}

// MARK: - Studio Aether Siri App Intents

struct Create3DParallaxCardIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Create 3D Spatial Parallax Card"
    static let description = IntentDescription(
        "Uses Apple Vision subject segmentation and CoreImage depth bokeh to turn any photo or prompt into an interactive 3D Liquid Glass parallax card (.parallax.json).",
        categoryName: "Studio AI",
        searchKeywords: ["parallax", "3d card", "vision", "depth", "spatial", "패럴랙스", "입체 카드", "3d 카드"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Photo File", supportedContentTypes: [.image])
    var photoFile: IntentFile?

    @Parameter(title: "Theme or Title")
    var topic: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Create 3D spatial parallax card from \(\.$photoFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Separating Vision subject & 3D parallax depth…")

        let urls = [photoFile?.fileURL].compactMap { $0 }
        let res = try await StudioAetherAppleEngines.createOrInspectParallaxCard(urls, promptTopic: topic)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .json)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "3D Parallax Card"),
                detail: res.summaryText,
                badges: ["VISION 3D", "PARALLAX"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension Create3DParallaxCardIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension Create3DParallaxCardIntent: LongRunningIntent {}

struct ExtractSmartReceiptSplitterIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Scan Receipt into Smart Bill Splitter"
    static let description = IntentDescription(
        "Uses on-device Apple Vision OCR and Foundation Models to extract receipt line items, tax, and per-person split calculations into a .receipt.json ledger.",
        categoryName: "Studio AI",
        searchKeywords: ["receipt", "split bill", "ocr", "expense", "영수증", "더치페이", "정산"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Receipt Image or PDF", supportedContentTypes: [.image, .pdf, .plainText])
    var receiptFile: IntentFile?

    @Parameter(title: "Expense Notes")
    var notes: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Extract smart receipt splitter from \(\.$receiptFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Extracting line items with Apple Vision OCR…")

        let urls = [receiptFile?.fileURL].compactMap { $0 }
        let res = try await StudioAetherAppleEngines.createOrInspectReceiptLedger(urls, promptTopic: notes)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .json)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Smart Receipt Splitter"),
                detail: res.summaryText,
                badges: ["VISION OCR", "SPLIT"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension ExtractSmartReceiptSplitterIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension ExtractSmartReceiptSplitterIntent: LongRunningIntent {}

struct AnalyzeAudioBeatGridIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Analyze Audio BPM & Beat Grid"
    static let description = IntentDescription(
        "Uses AVFoundation and Accelerate vDSP onset analysis to detect tempo (BPM) and synthesize an interactive 16-step beat grid (.beatgrid.json).",
        categoryName: "Studio AI",
        searchKeywords: ["bpm", "beat", "drum", "sequencer", "tempo", "비트", "시퀀서", "드럼 패턴"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Audio or Video File", supportedContentTypes: [.audio, .movie])
    var mediaFile: IntentFile?

    @Parameter(title: "Genre or BPM Prompt")
    var stylePrompt: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Analyze BPM and create beat grid from \(\.$mediaFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Analyzing audio tempo & synthesizing beat grid…")

        let urls = [mediaFile?.fileURL].compactMap { $0 }
        let res = try await StudioAetherAppleEngines.createOrInspectBeatGrid(urls, promptTopic: stylePrompt)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .json)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Beat Grid Studio"),
                detail: res.summaryText,
                badges: ["vDSP BPM", "16-STEP"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension AnalyzeAudioBeatGridIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension AnalyzeAudioBeatGridIntent: LongRunningIntent {}

struct DesignSQLSchemaIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Design SQL ER Schema & SwiftData Model"
    static let description = IntentDescription(
        "Synthesizes or infers relational SQL DDL tables with primary/foreign keys and SwiftData @Model generation (.sql).",
        categoryName: "Studio AI",
        searchKeywords: ["sql", "schema", "erd", "database", "swiftdata", "데이터베이스", "스키마"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Source Data or SQL File", supportedContentTypes: [.commaSeparatedText, .json, .plainText])
    var sourceFile: IntentFile?

    @Parameter(title: "Schema Requirements")
    var requirements: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Design SQL ER schema for \(\.$requirements)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Designing relational SQL tables & SwiftData models…")

        let urls = [sourceFile?.fileURL].compactMap { $0 }
        let res = try await StudioAetherAppleEngines.createOrInspectSQLSchema(urls, promptTopic: requirements)
        let ut = UTType(filenameExtension: "sql") ?? .plainText
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: ut)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "SQL ER Schema Studio"),
                detail: res.summaryText,
                badges: ["SQL DDL", "SWIFTDATA"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension DesignSQLSchemaIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension DesignSQLSchemaIntent: LongRunningIntent {}

struct AuditWCAGContrastLabIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Audit WCAG Color Contrast & Accessibility"
    static let description = IntentDescription(
        "Samples colors from an image or brand HEX codes to compute WCAG 2.1 contrast ratios (AA/AAA) and colorblindness simulations (.a11y.json).",
        categoryName: "Studio AI",
        searchKeywords: ["wcag", "contrast", "accessibility", "colorblind", "명암비", "색약", "접근성"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "UI Screenshot or Brand Image", supportedContentTypes: [.image])
    var imageFile: IntentFile?

    @Parameter(title: "Brand HEX Colors")
    var colorPrompt: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Audit WCAG color contrast for \(\.$imageFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Computing WCAG 2.1 contrast & color vision audit…")

        let urls = [imageFile?.fileURL].compactMap { $0 }
        let res = try await StudioAetherAppleEngines.createOrInspectContrastLab(urls, promptTopic: colorPrompt)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .json)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "WCAG Contrast Lab"),
                detail: res.summaryText,
                badges: ["WCAG 2.1", "A11Y"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension AuditWCAGContrastLabIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension AuditWCAGContrastLabIntent: LongRunningIntent {}

// MARK: - Studio Nova App Intents (Soundscape, App Icon Kit, Timeline, Clause X-Ray, Kinetic Poster)

struct CreateAmbientSoundscapeIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Create Ambient Soundscape"
    static let description = IntentDescription(
        "Synthesizes an interactive 4-layer procedural ambient focus soundscape (.soundscape.json) from a photo or mood prompt using CoreImage and AVAudioEngine.",
        categoryName: "Studio AI",
        searchKeywords: ["soundscape", "ambient", "focus", "rain", "사운드스케이프", "백색소음", "빗소리"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Scene Photo", supportedContentTypes: [.image])
    var imageFile: IntentFile?

    @Parameter(title: "Mood or Scene Prompt")
    var moodPrompt: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Synthesize ambient soundscape from \(\.$imageFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Synthesizing 4-layer procedural ambient soundscape…")

        let urls = [imageFile?.fileURL].compactMap { $0 }
        let res = try await StudioNovaAppleEngines.createOrInspectSoundscape(urls, promptTopic: moodPrompt)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .json)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Ambient Soundscape"),
                detail: res.summaryText,
                badges: ["AVAudioEngine", "4-Layer"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension CreateAmbientSoundscapeIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension CreateAmbientSoundscapeIntent: LongRunningIntent {}

struct CreateAppIconKitIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Create Liquid Glass App Icon Kit"
    static let description = IntentDescription(
        "Crafts an adaptive Light, Dark, Tinted, and Liquid Glass app icon & brand kit (.iconkit.json) using Apple Vision foreground cutout and CoreImage.",
        categoryName: "Studio AI",
        searchKeywords: ["app icon", "brand kit", "liquid glass", "앱 아이콘", "아이콘 키트"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Logo or Photo", supportedContentTypes: [.image])
    var imageFile: IntentFile?

    @Parameter(title: "App Name or Concept")
    var appConcept: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Create Liquid Glass app icon kit from \(\.$imageFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Crafting adaptive Liquid Glass app icon & brand kit…")

        let urls = [imageFile?.fileURL].compactMap { $0 }
        let res = try await StudioNovaAppleEngines.createOrInspectAppIconKit(urls, promptTopic: appConcept)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .json)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Liquid Glass Icon Kit"),
                detail: res.summaryText,
                badges: ["Vision", "Icon Kit"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension CreateAppIconKitIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension CreateAppIconKitIntent: LongRunningIntent {}

struct CreateInteractiveTimelineIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Create Interactive Timeline"
    static let description = IntentDescription(
        "Extracts chronological milestones and dates from any PDF, photo, note, or topic into an interactive timeline scrubber (.timeline.json) using NaturalLanguage and Apple Intelligence.",
        categoryName: "Studio AI",
        searchKeywords: ["timeline", "roadmap", "gantt", "타임라인", "연대기", "로드맵"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Source Document or Image", supportedContentTypes: [.pdf, .plainText, .image])
    var sourceFile: IntentFile?

    @Parameter(title: "Roadmap Topic")
    var topic: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Build interactive timeline from \(\.$sourceFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Extracting chronological milestones with NaturalLanguage…")

        let urls = [sourceFile?.fileURL].compactMap { $0 }
        let res = try await StudioNovaAppleEngines.createOrInspectTimeline(urls, promptTopic: topic)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .json)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Interactive Timeline"),
                detail: res.summaryText,
                badges: ["NaturalLanguage", "Gantt"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension CreateInteractiveTimelineIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension CreateInteractiveTimelineIntent: LongRunningIntent {}

struct RunClauseXRayIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Run Contract Clause X-Ray"
    static let description = IntentDescription(
        "Performs an on-device informational clause-by-clause review of contracts or terms (.xray.json) using PDFKit, Apple Vision OCR, and Foundation Models.",
        categoryName: "Studio AI",
        searchKeywords: ["contract", "clause", "xray", "terms", "계약서", "약관", "독소 조항"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Contract PDF or Photo", supportedContentTypes: [.pdf, .plainText, .image])
    var documentFile: IntentFile?

    @Parameter(title: "Clauses or Context")
    var clauseText: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Run clause risk X-Ray on \(\.$documentFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Running on-device contract clause risk X-Ray…")

        let urls = [documentFile?.fileURL].compactMap { $0 }
        let res = try await StudioNovaAppleEngines.createOrInspectClauseXRay(urls, promptTopic: clauseText)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .json)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Clause Risk X-Ray"),
                detail: res.summaryText,
                badges: ["On-Device AI", "X-Ray"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension RunClauseXRayIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension RunClauseXRayIntent: LongRunningIntent {}

struct CreateKineticPosterIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Create Kinetic Typography Poster"
    static let description = IntentDescription(
        "Choreographs a live kinetic typography motion poster (.kinetic.json) with real-time SwiftUI animation styles and color palette extraction.",
        categoryName: "Studio AI",
        searchKeywords: ["kinetic", "typography", "poster", "motion", "키네틱", "모션 포스터", "타이포그래피"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Reference Image", supportedContentTypes: [.image])
    var imageFile: IntentFile?

    @Parameter(title: "Headline or Quote")
    var quotePrompt: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Create kinetic typography poster from \(\.$quotePrompt)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Choreographing live kinetic typography motion poster…")

        let urls = [imageFile?.fileURL].compactMap { $0 }
        let res = try await StudioNovaAppleEngines.createOrInspectKineticPoster(urls, promptTopic: quotePrompt)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .json)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Kinetic Motion Poster"),
                detail: res.summaryText,
                badges: ["SwiftUI", "Kinetic"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension CreateKineticPosterIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension CreateKineticPosterIntent: LongRunningIntent {}

// MARK: - Studio Orion App Intents (Photo Coach, Vocal IQ, Style Lab, Decision Matrix, Action Hub)

struct RunPhotoCompositionCoachIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Run Photo Composition Coach"
    static let description = IntentDescription(
        "Scores photo aesthetics, Vision attention saliency, horizon tilt, and builds an Apple Photos edit recipe (.photocoach.json) on-device.",
        categoryName: "Studio AI",
        searchKeywords: ["photo coach", "composition", "aesthetics", "saliency", "사진 구도", "사진 코치", "미학 점수"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Photo", supportedContentTypes: [.image])
    var imageFile: IntentFile?

    @Parameter(title: "Coaching Focus")
    var focusPrompt: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Critique photo composition & aesthetics for \(\.$imageFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Scoring photo aesthetics, Vision saliency & horizon…")

        let urls = [imageFile?.fileURL].compactMap { $0 }
        let res = try await StudioOrionAppleEngines.createOrInspectPhotoCoach(urls, promptTopic: focusPrompt)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .json)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Photo Composition Coach"),
                detail: res.summaryText,
                badges: ["Vision", "Aesthetics"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension RunPhotoCompositionCoachIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension RunPhotoCompositionCoachIntent: LongRunningIntent {}

struct ProfileVocalIQMasteringIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Profile Audio Mastering & Vocal IQ"
    static let description = IntentDescription(
        "Measures LUFS loudness, peak headroom, dynamics, and builds an adaptive 5-band Vocal EQ profile (.vocaliq.json) using Accelerate vDSP.",
        categoryName: "Studio AI",
        searchKeywords: ["vocal iq", "mastering", "lufs", "eq", "podcast", "보컬 eq", "음향 프로파일", "팟캐스트"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Audio or Video File", supportedContentTypes: [.audio, .movie])
    var mediaFile: IntentFile?

    @Parameter(title: "Mastering Goal")
    var goalPrompt: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Profile audio loudness & 5-band Vocal EQ for \(\.$mediaFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Measuring audio LUFS & 5-band vDSP EQ spectrum…")

        let urls = [mediaFile?.fileURL].compactMap { $0 }
        let res = try await StudioOrionAppleEngines.createOrInspectVocalIQ(urls, promptTopic: goalPrompt)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .json)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Vocal IQ Mastering"),
                detail: res.summaryText,
                badges: ["vDSP", "5-Band EQ"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension ProfileVocalIQMasteringIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension ProfileVocalIQMasteringIntent: LongRunningIntent {}

struct AnalyzeWritingStyleLabIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Open Writing Tone & Readability Lab"
    static let description = IntentDescription(
        "Analyzes readability, sentiment, and lexical richness with NaturalLanguage and generates 4 live tone rewrites (.stylelab.json).",
        categoryName: "Studio AI",
        searchKeywords: ["style lab", "writing tone", "readability", "문체 분석", "가독성", "어조 변환"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Document", supportedContentTypes: [.pdf, .plainText, .image])
    var documentFile: IntentFile?

    @Parameter(title: "Text to Analyze")
    var textPrompt: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Analyze writing tone & morph across 4 styles for \(\.$documentFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Analyzing NaturalLanguage cadence & morphing tones…")

        let urls = [documentFile?.fileURL].compactMap { $0 }
        let res = try await StudioOrionAppleEngines.createOrInspectStyleLab(urls, promptTopic: textPrompt)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .json)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Writing Style Lab"),
                detail: res.summaryText,
                badges: ["NaturalLanguage", "4 Tones"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension AnalyzeWritingStyleLabIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension AnalyzeWritingStyleLabIntent: LongRunningIntent {}

struct CreateDecisionMatrixIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Create Weighted Decision Matrix"
    static let description = IntentDescription(
        "Synthesizes an interactive weighted trade-off decision matrix (.matrix.json) with live re-ranking using Apple Intelligence.",
        categoryName: "Studio AI",
        searchKeywords: ["decision matrix", "trade-off", "compare", "의사결정 매트릭스", "가중치 비교"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Source Document", supportedContentTypes: [.pdf, .plainText, .image])
    var documentFile: IntentFile?

    @Parameter(title: "Decision Topic")
    var topicPrompt: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Build weighted decision matrix from \(\.$documentFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Synthesizing weighted trade-off decision matrix…")

        let urls = [documentFile?.fileURL].compactMap { $0 }
        let res = try await StudioOrionAppleEngines.createOrInspectDecisionMatrix(urls, promptTopic: topicPrompt)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .json)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Decision Matrix"),
                detail: res.summaryText,
                badges: ["Apple Intelligence", "Weighted"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension CreateDecisionMatrixIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension CreateDecisionMatrixIntent: LongRunningIntent {}

struct CreateMeetingActionHubIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Create Meeting Action Hub"
    static let description = IntentDescription(
        "Extracts structured action items, owners, decisions, and a follow-up email (.actionhub.json) using NaturalLanguage and Apple Intelligence.",
        categoryName: "Studio AI",
        searchKeywords: ["meeting", "action hub", "action items", "미팅 액션", "회의록", "액션 아이템"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Meeting Notes", supportedContentTypes: [.pdf, .plainText, .image])
    var notesFile: IntentFile?

    @Parameter(title: "Notes or Transcript")
    var notesPrompt: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Turn meeting notes into interactive action hub from \(\.$notesFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Extracting meeting decisions, owners & follow-ups…")

        let urls = [notesFile?.fileURL].compactMap { $0 }
        let res = try await StudioOrionAppleEngines.createOrInspectActionHub(urls, promptTopic: notesPrompt)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .json)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Meeting Action Hub"),
                detail: res.summaryText,
                badges: ["NaturalLanguage", "Checklist"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension CreateMeetingActionHubIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension CreateMeetingActionHubIntent: LongRunningIntent {}

// MARK: - Studio Vega Apple AI Intents

struct CurateBestShotBurstIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Rank Best-Shot Burst Photos"
    static let description = IntentDescription(
        "Scores aesthetics, vDSP sharpness, face capture quality, Vision 26 lens smudge, and duplicate similarity (.bestshot.json).",
        categoryName: "Studio AI",
        searchKeywords: ["best shot", "burst", "lens smudge", "베스트 샷", "연사 선별", "렌즈 얼룩"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Photos", supportedContentTypes: [.image])
    var photos: [IntentFile]?

    @Parameter(title: "Notes")
    var promptNote: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Rank best shots and check lens smudge for \(\.$photos)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Scoring burst sharpness, faces & Vision 26 lens smudge…")

        let urls = (photos ?? []).compactMap(\.fileURL)
        let res = try await StudioVegaAppleEngines.createOrInspectBestShot(urls, promptTopic: promptNote)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .json)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Best-Shot Curator"),
                detail: res.summaryText,
                badges: ["Vision 26", "Lens Doctor"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension CurateBestShotBurstIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension CurateBestShotBurstIntent: LongRunningIntent {}

struct CreateSoundEventRadarIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Create Sound Event Radar"
    static let description = IntentDescription(
        "Classifies 300+ acoustic sound events onto an interactive timeline (.soundradar.json) using Apple SoundAnalysis.",
        categoryName: "Studio AI",
        searchKeywords: ["sound radar", "sound analysis", "audio events", "사운드 레이더", "소리 타임라인", "음향 이벤트"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Audio or Video", supportedContentTypes: [.audio, .movie])
    var mediaFile: IntentFile?

    @Parameter(title: "Notes")
    var promptNote: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Map sound events in \(\.$mediaFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Classifying 300+ sound events with SoundAnalysis…")

        let urls = [mediaFile?.fileURL].compactMap { $0 }
        let res = try await StudioVegaAppleEngines.createOrInspectSoundRadar(urls, promptTopic: promptNote)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .json)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Sound Event Radar"),
                detail: res.summaryText,
                badges: ["SoundAnalysis", "Timeline"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension CreateSoundEventRadarIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension CreateSoundEventRadarIntent: LongRunningIntent {}

struct RunPrivacyShieldAuditIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Run Privacy Shield Audit"
    static let description = IntentDescription(
        "Scans files for hidden GPS coordinates, EXIF serials, faces, barcodes, and PII (.privacyshield.json) on-device.",
        categoryName: "Studio AI",
        searchKeywords: ["privacy shield", "exif", "gps", "pii", "프라이버시 쉴드", "개인정보 스캔", "메타데이터 감사"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "File", supportedContentTypes: [.item])
    var targetFile: IntentFile?

    @Parameter(title: "Notes")
    var promptNote: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Audit privacy metadata and PII in \(\.$targetFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Auditing EXIF GPS, PII & metadata forensics…")

        let urls = [targetFile?.fileURL].compactMap { $0 }
        let res = try await StudioVegaAppleEngines.createOrInspectPrivacyShield(urls, promptTopic: promptNote)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .json)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Privacy Shield"),
                detail: res.summaryText,
                badges: ["ImageIO", "CryptoKit"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension RunPrivacyShieldAuditIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension RunPrivacyShieldAuditIntent: LongRunningIntent {}

struct AnalyzeVideoHookPacingIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Analyze Video Hook & Pacing"
    static let description = IntentDescription(
        "Audits first-3-second hook strength, scene cuts, audio energy, and best cover frame (.pacedirector.json).",
        categoryName: "Studio AI",
        searchKeywords: ["video hook", "pacing", "shorts", "reels", "영상 훅", "페이싱 분석", "편집 리듬"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Video", supportedContentTypes: [.movie])
    var videoFile: IntentFile?

    @Parameter(title: "Notes")
    var promptNote: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Analyze hook and pacing rhythm of \(\.$videoFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Analyzing video 3s hook, cuts & pacing rhythm…")

        let urls = [videoFile?.fileURL].compactMap { $0 }
        let res = try await StudioVegaAppleEngines.createOrInspectPaceDirector(urls, promptTopic: promptNote)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .json)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Pace Director"),
                detail: res.summaryText,
                badges: ["AVFoundation", "Vision"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension AnalyzeVideoHookPacingIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension AnalyzeVideoHookPacingIntent: LongRunningIntent {}

struct BuildSemanticDocAtlasIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Build Semantic Document Atlas"
    static let description = IntentDescription(
        "Maps documents into an interactive NLEmbedding similarity constellation and cluster digest (.semanticatlas.json).",
        categoryName: "Studio AI",
        searchKeywords: ["semantic atlas", "embeddings", "cluster", "시맨틱 아틀라스", "문서 유사도", "의미 지도"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Documents", supportedContentTypes: [.pdf, .plainText, .image])
    var documents: [IntentFile]?

    @Parameter(title: "Topic")
    var topicNote: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Map semantic similarity across \(\.$documents)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Computing NLEmbedding semantic document similarity…")

        let urls = (documents ?? []).compactMap(\.fileURL)
        let res = try await StudioVegaAppleEngines.createOrInspectSemanticAtlas(urls, promptTopic: topicNote)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .json)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Semantic Atlas"),
                detail: res.summaryText,
                badges: ["NLEmbedding", "Clusters"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension BuildSemanticDocAtlasIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension BuildSemanticDocAtlasIntent: LongRunningIntent {}

// MARK: - Studio Sirius Apple AI Intents

struct RunStudioCodeForgeIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Run Code Forge Sandbox"
    static let description = IntentDescription(
        "Synthesizes and executes an offline JavaScriptCore ES6 data transform with self-repair (.codelab.json).",
        categoryName: "Studio AI",
        searchKeywords: ["code forge", "javascript", "sandbox", "data transform", "코드 포지", "자바스크립트", "샌드박스"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Files", supportedContentTypes: [.text, .commaSeparatedText, .json, .pdf, .data])
    var files: [IntentFile]?

    @Parameter(title: "Transform Prompt")
    var promptNote: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Transform \(\.$files) in Code Forge sandbox")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Executing sandboxed JavaScriptCore transform…")

        let urls = (files ?? []).compactMap(\.fileURL)
        let res = try await StudioSiriusAppleEngines.createOrInspectCodeForge(urls, promptTopic: promptNote)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .json)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Code Forge"),
                detail: res.summaryText,
                badges: ["JavaScriptCore", "Offline Sandbox"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension RunStudioCodeForgeIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension RunStudioCodeForgeIntent: LongRunningIntent {}

struct ProfileDatasetDataScopeIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Profile Dataset with DataScope"
    static let description = IntentDescription(
        "Profiles distributions, Pearson correlations, and Z-score/IQR outliers using Apple TabularData (.datascope.json).",
        categoryName: "Studio AI",
        searchKeywords: ["datascope", "tabulardata", "dataframe", "correlation", "outliers", "데이터스코프", "상관관계", "이상치"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Dataset", supportedContentTypes: [.commaSeparatedText, .tabSeparatedText, .json, .plainText])
    var datasetFile: IntentFile?

    @Parameter(title: "Focus Notes")
    var promptNote: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Profile \(\.$datasetFile) with TabularData DataScope")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Profiling DataFrame correlations & outliers with TabularData…")

        let urls = [datasetFile?.fileURL].compactMap { $0 }
        let res = try await StudioSiriusAppleEngines.createOrInspectDataScope(urls, promptTopic: promptNote)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .json)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "DataScope"),
                detail: res.summaryText,
                badges: ["TabularData", "vDSP"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension ProfileDatasetDataScopeIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension ProfileDatasetDataScopeIntent: LongRunningIntent {}

struct GroupFaceCastIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Group Faces & People Cast"
    static let description = IntentDescription(
        "Clusters recurring faces across photos or video frames using MediaIntelligence 27 and Vision (.facecast.json).",
        categoryName: "Studio AI",
        searchKeywords: ["face cast", "group faces", "people", "mediaintelligence", "페이스 캐스트", "인물 그룹", "얼굴 분류"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Photos or Video", supportedContentTypes: [.image, .movie])
    var mediaFiles: [IntentFile]?

    @Parameter(title: "Notes")
    var promptNote: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Group faces across \(\.$mediaFiles)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Grouping faces with MediaIntelligence & Vision…")

        let urls = (mediaFiles ?? []).compactMap(\.fileURL)
        let res = try await StudioSiriusAppleEngines.createOrInspectFaceCast(urls, promptTopic: promptNote)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .json)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Face Cast"),
                detail: res.summaryText,
                badges: ["MediaIntelligence 27", "Vision"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension GroupFaceCastIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension GroupFaceCastIntent: LongRunningIntent {}

struct ExtractVideoHighlightsIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Extract Neural Video Highlights"
    static let description = IntentDescription(
        "Finds neural highlight clips, excitement energy curve, and hero KeyFrame with MediaIntelligence 27 (.highlights.json).",
        categoryName: "Studio AI",
        searchKeywords: ["highlight reel", "keyframe", "video highlights", "mediaintelligence", "하이라이트 릴", "대표 키프레임"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Video", supportedContentTypes: [.movie])
    var videoFile: IntentFile?

    @Parameter(title: "Notes")
    var promptNote: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Extract highlights and KeyFrame from \(\.$videoFile)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Analyzing video highlights & KeyFrame with MediaIntelligence…")

        let urls = [videoFile?.fileURL].compactMap { $0 }
        let res = try await StudioSiriusAppleEngines.createOrInspectVideoHighlights(urls, promptTopic: promptNote)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .json)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Highlight Reel"),
                detail: res.summaryText,
                badges: ["MediaIntelligence 27", "KeyFrame"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension ExtractVideoHighlightsIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension ExtractVideoHighlightsIntent: LongRunningIntent {}

struct FingerprintAudioShazamKitIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Fingerprint Audio with ShazamKit"
    static let description = IntentDescription(
        "Creates ShazamKit acoustic signatures, checks cross-track matches & repeated loops (.audioid.json).",
        categoryName: "Studio AI",
        searchKeywords: ["shazam", "audio id", "fingerprint", "duplicate audio", "음향 지문", "어쿠스틱 ID", "중복 오디오"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Audio or Video Files", supportedContentTypes: [.audio, .movie])
    var mediaFiles: [IntentFile]?

    @Parameter(title: "Notes")
    var promptNote: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Fingerprint and cross-match \(\.$mediaFiles) with ShazamKit")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Fingerprinting audio tracks with ShazamKit & vDSP…")

        let urls = (mediaFiles ?? []).compactMap(\.fileURL)
        let res = try await StudioSiriusAppleEngines.createOrInspectAudioID(urls, promptTopic: promptNote)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .json)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Audio ID"),
                detail: res.summaryText,
                badges: ["ShazamKit", "vDSP"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension FingerprintAudioShazamKitIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension FingerprintAudioShazamKitIntent: LongRunningIntent {}

// MARK: - Studio Polaris Apple AI Intents

struct ExtractTableForgeIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Extract Live Table with Vision"
    static let description = IntentDescription(
        "Extracts structured, editable spreadsheet tables from images, PDFs, or CSVs using Apple Vision (.tableforge.json).",
        categoryName: "Studio AI",
        searchKeywords: ["table", "spreadsheet", "ocr", "csv", "표 추출", "엑셀 표", "테이블 포지"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Document or Image Files", supportedContentTypes: [.image, .pdf, .commaSeparatedText, .plainText])
    var mediaFiles: [IntentFile]?

    @Parameter(title: "Notes")
    var promptNote: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Extract live editable table from \(\.$mediaFiles)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Extracting live editable table with Vision OCR…")

        let urls = (mediaFiles ?? []).compactMap(\.fileURL)
        let res = try await StudioPolarisAppleEngines.createOrInspectTableForge(urls, promptTopic: promptNote)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .json)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Table Forge"),
                detail: res.summaryText,
                badges: ["Vision OCR", "CSV"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension ExtractTableForgeIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension ExtractTableForgeIntent: LongRunningIntent {}

struct DiarizeSpeechTranscriptIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Diarize Speakers & Transcript"
    static let description = IntentDescription(
        "Separates speakers with Speech + vDSP acoustic clustering into a clickable transcript lab (.diarize.json).",
        categoryName: "Studio AI",
        searchKeywords: ["diarize", "speakers", "transcript", "srt", "화자 분리", "회의 대본"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Audio or Video Files", supportedContentTypes: [.audio, .movie])
    var mediaFiles: [IntentFile]?

    @Parameter(title: "Notes")
    var promptNote: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Diarize speakers in \(\.$mediaFiles)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Diarizing speakers with Speech & vDSP…")

        let urls = (mediaFiles ?? []).compactMap(\.fileURL)
        let res = try await StudioPolarisAppleEngines.createOrInspectSpeechDiarize(urls, promptTopic: promptNote)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .json)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Speech Diarize"),
                detail: res.summaryText,
                badges: ["Speech", "vDSP"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension DiarizeSpeechTranscriptIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension DiarizeSpeechTranscriptIntent: LongRunningIntent {}

struct OpenRelightStudioIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Create Neural Photo Relight Studio"
    static let description = IntentDescription(
        "Separates foreground subject with Vision and builds an interactive 3D CoreImage Relight & Depth Bokeh Studio (.relight.json).",
        categoryName: "Studio AI",
        searchKeywords: ["relight", "bokeh", "lighting", "portrait", "리라이트", "조명 스튜디오"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Photo File", supportedContentTypes: [.image])
    var mediaFiles: [IntentFile]?

    @Parameter(title: "Notes")
    var promptNote: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Create 3D Relight Studio for \(\.$mediaFiles)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Sculpting 3D light stage with Vision & CoreImage…")

        let urls = (mediaFiles ?? []).compactMap(\.fileURL)
        let res = try await StudioPolarisAppleEngines.createOrInspectRelightStudio(urls, promptTopic: promptNote)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .json)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "Relight Studio"),
                detail: res.summaryText,
                badges: ["Vision", "CoreImage"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension OpenRelightStudioIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension OpenRelightStudioIntent: LongRunningIntent {}

struct InspectExifForensicsIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Inspect Camera EXIF & Privacy Forensics"
    static let description = IntentDescription(
        "Audits optical EXIF telemetry, HDR gain maps, SHA-256 fingerprint, and privacy leaks with one-tap metadata scrubbing (.exiflab.json).",
        categoryName: "Studio AI",
        searchKeywords: ["exif", "forensics", "privacy", "gps", "메타데이터", "포렌식 랩"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Media File", supportedContentTypes: [.image, .movie, .audio, .item])
    var mediaFiles: [IntentFile]?

    @Parameter(title: "Notes")
    var promptNote: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Inspect EXIF telemetry & privacy for \(\.$mediaFiles)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Inspecting camera EXIF telemetry & privacy…")

        let urls = (mediaFiles ?? []).compactMap(\.fileURL)
        let res = try await StudioPolarisAppleEngines.createOrInspectExifForensics(urls, promptTopic: promptNote)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .json)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "EXIF Forensics"),
                detail: res.summaryText,
                badges: ["ImageIO", "CryptoKit"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension InspectExifForensicsIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension InspectExifForensicsIntent: LongRunningIntent {}

struct BuildSpatialSoundstageIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Build 3D Spatial Audio Soundstage"
    static let description = IntentDescription(
        "Places audio tracks onto an interactive AVAudioEnvironmentNode 3D HRTF soundstage with binaural M4A bounce (.spatialstage.json).",
        categoryName: "Studio AI",
        searchKeywords: ["spatial audio", "hrtf", "binaural", "3d audio", "공간 음향", "사운드스테이지"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Audio Files", supportedContentTypes: [.audio])
    var mediaFiles: [IntentFile]?

    @Parameter(title: "Notes")
    var promptNote: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Build 3D spatial soundstage from \(\.$mediaFiles)")
    }

    init() {}

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetIntent {
        progress.totalUnitCount = 100
        progress.completedUnitCount = 25
        progress.localizedDescription = String(localized: "Building 3D HRTF spatial soundstage…")

        let urls = (mediaFiles ?? []).compactMap(\.fileURL)
        let res = try await StudioPolarisAppleEngines.createOrInspectSpatialSoundstage(urls, promptTopic: promptNote)
        let outFile = IntentFile(fileURL: res.output.url, filename: res.output.filename, type: .json)
        progress.completedUnitCount = 100
        return .result(
            value: outFile,
            dialog: IntentDialog(stringLiteral: res.summaryText),
            snippetIntent: StudioResultSnippetIntent(
                headline: String(localized: "3D Soundstage"),
                detail: res.summaryText,
                badges: ["AVAudio", "HRTF 3D"],
                outputFileCount: 1
            )
        )
    }
}

@available(iOS 26.4, macOS 26.4, *)
extension BuildSpatialSoundstageIntent: CancellableIntent {}
@available(iOS 27.0, macOS 27.0, *)
extension BuildSpatialSoundstageIntent: LongRunningIntent {}














