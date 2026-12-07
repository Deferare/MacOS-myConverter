import AppIntents
import CoreGraphics
import Foundation
import ImageIO
import NaturalLanguage
import UniformTypeIdentifiers
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - On-Device NaturalLanguage Detector

enum StudioLanguageDetector {
    nonisolated static func bcp47LanguageCode(for text: String) -> String {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(text.prefix(1_000)))
        switch recognizer.dominantLanguage {
        case .korean: return "ko-KR"
        case .english: return "en-US"
        case .japanese: return "ja-JP"
        case .simplifiedChinese: return "zh-CN"
        case .traditionalChinese: return "zh-TW"
        case .spanish: return "es-ES"
        case .french: return "fr-FR"
        case .german: return "de-DE"
        case .italian: return "it-IT"
        case .portuguese: return "pt-BR"
        default:
            return Locale.preferredLanguages.first ?? "en-US"
        }
    }
}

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
    private let initialFiles: [IntentFile]
    private let previousOutputFiles: [IntentFile]
    let originalPrompt: String
    private(set) var steps: [StudioExecutionResult] = []
    private(set) var stepTrace: [StudioLiveStep] = []
    private(set) var branchCollectedOutputs: [StudioOutputFile] = []
    private(set) var didSwitchFileBranch: Bool = false
    private(set) var customFFmpegFailureCount: Int = 0
    private(set) var codeSandboxFailureCount: Int = 0
    private(set) var recoverableToolFailureCount: Int = 0
    private(set) var fullExtractedText: String = ""
    private let startedAt = Date()
    private let onProgress: @Sendable (String) -> Void
    private let onPhaseChanged: @Sendable (StudioExecutionPhase) -> Void
    private let onStepStarted: @Sendable (String, String) -> Void
    private let onSubProgress: @Sendable (Double) -> Void
    private let onStepCompleted: @Sendable (StudioLiveStep) -> Void
    private let onStreamingText: @Sendable (String) -> Void

    init(
        initialFiles: [IntentFile],
        previousOutputFiles: [IntentFile] = [],
        usePreviousOutputsInitially: Bool = false,
        originalPrompt: String,
        onProgress: @escaping @Sendable (String) -> Void,
        onPhaseChanged: @escaping @Sendable (StudioExecutionPhase) -> Void = { _ in },
        onStepStarted: @escaping @Sendable (String, String) -> Void = { _, _ in },
        onSubProgress: @escaping @Sendable (Double) -> Void = { _ in },
        onStepCompleted: @escaping @Sendable (StudioLiveStep) -> Void = { _ in },
        onStreamingText: @escaping @Sendable (String) -> Void = { _ in }
    ) {
        self.initialFiles = initialFiles
        self.previousOutputFiles = previousOutputFiles
        self.currentFiles = (usePreviousOutputsInitially && !previousOutputFiles.isEmpty) ? previousOutputFiles : initialFiles
        self.originalPrompt = originalPrompt
        self.onProgress = onProgress
        self.onPhaseChanged = onPhaseChanged
        self.onStepStarted = onStepStarted
        self.onSubProgress = onSubProgress
        self.onStepCompleted = onStepCompleted
        self.onStreamingText = onStreamingText
    }

    func readFullExtractedText() -> String {
        fullExtractedText
    }

    func reportProgress(_ message: String) {
        onProgress(message)
    }

    func reportSubProgress(_ fraction: Double) {
        onSubProgress(fraction)
    }

    func reportStreamingText(_ text: String) {
        onStreamingText(text)
    }

    /// Codex-style workspace file selector: focuses on specific files by name or 1-based index,
    /// reorders files, restores all original files, or switches to previous turn outputs.
    func manageWorkspaceFiles(
        operation: String,
        filenames: [String]?,
        indices: [Int]?
    ) -> String {
        // Snapshot the current branch's latest outputs before switching to a new file subset
        if let latestWithFiles = steps.last(where: { !$0.outputFiles.isEmpty }) {
            var seen = Set(branchCollectedOutputs.map { $0.url.standardizedFileURL })
            for out in latestWithFiles.outputFiles {
                if seen.insert(out.url.standardizedFileURL).inserted {
                    branchCollectedOutputs.append(out)
                }
            }
            didSwitchFileBranch = true
        }

        let op = operation.trimmingCharacters(in: .whitespacesAndNewlines)
        let pool = initialFiles.isEmpty ? currentFiles : initialFiles

        switch op {
        case "selectByNames":
            let queries = (filenames ?? [])
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty }
            var matched: [IntentFile] = []
            var seen = Set<String>()
            for q in queries {
                if let exact = pool.first(where: { $0.filename.lowercased() == q })
                    ?? pool.first(where: { $0.filename.lowercased().contains(q) })
                    ?? currentFiles.first(where: { $0.filename.lowercased().contains(q) }) {
                    let key = exact.fileURL?.standardizedFileURL.path(percentEncoded: false) ?? exact.filename
                    if seen.insert(key).inserted {
                        matched.append(exact)
                    }
                }
            }
            guard !matched.isEmpty else {
                let available = pool.map(\.filename).joined(separator: ", ")
                return "No files matched \(queries). Available files: \(available)"
            }
            currentFiles = matched
        case "selectByIndices":
            let picks = (indices ?? []).compactMap { idx -> IntentFile? in
                let zero = idx - 1
                guard zero >= 0 && zero < pool.count else { return nil }
                return pool[zero]
            }
            guard !picks.isEmpty else {
                return "Invalid 1-based file indices. Valid range is 1...\(pool.count)."
            }
            currentFiles = picks
        case "usePreviousOutputs":
            guard !previousOutputFiles.isEmpty else {
                return "No previous turn output files are available; keeping current files."
            }
            currentFiles = previousOutputFiles
        default: // restoreOriginalFiles
            if !initialFiles.isEmpty {
                currentFiles = initialFiles
            }
        }

        let names = currentFiles.map(\.filename).joined(separator: ", ")
        return "Active working files (\(currentFiles.count)): \(names)"
    }

    /// Executes a custom FFmpeg pipeline with Codex-style self-healing error feedback:
    /// up to 2 failures return concise FFmpeg diagnostics to the on-device LLM so it can
    /// fix filter syntax, codec, or parameters and retry automatically.
    func executeCustomFFmpegWithRecovery(_ request: StudioCustomFFmpegRequest) async throws -> String {
        do {
            return try await executeAction(.runCustomFFmpeg(request: request), allowGeneralRecovery: false)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as ConversionError {
            if case let .ffmpegFailed(_, detail) = error, customFFmpegFailureCount < 2 {
                customFFmpegFailureCount += 1
                let clipped = detail
                    .split(whereSeparator: \.isNewline)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .suffix(2)
                    .joined(separator: " | ")
                let reason = clipped.isEmpty ? error.localizedDescription : String(clipped.prefix(220))
                return "FFmpeg attempt \(customFFmpegFailureCount)/2 failed: \(reason). Adjust videoFilter/audioFilter syntax, codec (use h264_videotoolbox/hevc_videotoolbox/aac/libmp3lame), pixelFormat, or outputExtension and retry runCustomFFmpeg, or use a native Studio tool."
            }
            throw error
        }
    }

    /// Executes a sandboxed offline ES6 JavaScript transform via Apple's `JavaScriptCore`
    /// with Codex-style self-healing diagnostics (up to 2 automatic retries on JS error).
    func executeSandboxedJSWithRecovery(
        script: String,
        outputFilename: String,
        title: String
    ) async throws -> String {
        try Task.checkCancellation()
        let stepLabel = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? String(localized: "Code Forge Sandbox")
            : title
        onStepStarted(String(localized: "Running JavaScriptCore sandbox…"), "chevron.left.forwardslash.chevron.right")
        let stepStart = Date()

        let fileInputs: [StudioCodeForgeFileInput] = currentFiles.compactMap(\.fileURL).prefix(6).enumerated().compactMap { idx, url in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
            let slice = data.count > 1_000_000 ? data.prefix(1_000_000) : data
            guard let text = String(data: slice, encoding: .utf8) ?? String(data: slice, encoding: .isoLatin1) else {
                return nil
            }
            let maxChars = 200_000
            let truncated = text.count > maxChars
            return StudioCodeForgeFileInput(
                id: "f\(idx)",
                filename: url.lastPathComponent,
                fileExtension: url.pathExtension.lowercased(),
                byteCount: data.count,
                content: truncated ? String(text.prefix(maxChars)) : text,
                wasTruncated: truncated
            )
        }

        let runResult = await StudioSiriusAppleEngines.executeSandboxedJavaScript(
            script: script,
            files: fileInputs,
            timeoutSeconds: 2.8
        )

        if !runResult.succeeded {
            let reason = runResult.errorMessage ?? "JavaScript execution failed"
            if codeSandboxFailureCount < 2 {
                codeSandboxFailureCount += 1
                return "JavaScriptCore attempt \(codeSandboxFailureCount)/2 failed: \(String(reason.prefix(240))). Fix `function transform(files)` syntax/logic (remember: offline ES6 only, use `Studio.parseCSV`/`Studio.toCSV`/`Studio.parseJSON`/`Studio.groupBy`/`Studio.stats`) and retry `runDataScript`."
            }
            throw StudioSiriusEngineError.codeForgeFailed(reason)
        }

        let cleanName = outputFilename.trimmingCharacters(in: .whitespacesAndNewlines)
        let extFromName = URL(fileURLWithPath: cleanName).pathExtension.lowercased()
        let finalExt = !extFromName.isEmpty ? extFromName : {
            switch runResult.outputFormat {
            case "json": return "json"
            case "csv": return "csv"
            case "markdown": return "md"
            case "svg": return "svg"
            default: return "txt"
            }
        }()
        let finalName = cleanName.isEmpty
            ? "transformed.\(finalExt)"
            : (extFromName.isEmpty ? "\(cleanName).\(finalExt)" : cleanName)

        let outURL = try StudioSiriusAppleEngines.writeCodeForgeTransformedArtifact(
            outputText: runResult.outputText,
            suggestedFilename: finalName,
            suggestedExtension: finalExt
        )
        let size = (try? FileManager.default.attributesOfItem(atPath: outURL.path)[.size] as? NSNumber)?.int64Value
        let outFile = StudioOutputFile(
            url: outURL,
            filename: finalName,
            sizeBytes: size,
            fileExtension: finalExt
        )

        let summary = String(
            localized: "Transformed in \(String(format: "%.1f", runResult.elapsedMilliseconds))ms · \(runResult.outputLineCount) lines (\(finalName))"
        )
        let execResult = StudioExecutionResult(
            summary: summary,
            actionLabel: stepLabel,
            systemImage: "chevron.left.forwardslash.chevron.right",
            textOutput: nil,
            outputFiles: [outFile],
            completedAt: .now
        )
        let elapsed = max(0.05, Date().timeIntervalSince(stepStart))
        let liveStep = StudioLiveStep(
            label: stepLabel,
            detail: summary,
            systemImage: "chevron.left.forwardslash.chevron.right",
            durationSeconds: elapsed,
            outputCount: 1,
            outputURLs: [outURL]
        )
        steps.append(execResult)
        stepTrace.append(liveStep)
        onStepCompleted(liveStep)

        let utType = UTType(filenameExtension: finalExt) ?? .plainText
        let nextIntent = IntentFile(fileURL: outURL, filename: finalName, type: utType)
        let preserved = currentFiles.filter { !StudioWorkspaceModel.isTextDocumentFile($0) }
        currentFiles = [nextIntent] + preserved

        let preview = String(runResult.outputText.prefix(420))
        let logSnippet = runResult.consoleLogs.isEmpty ? "" : "\nLogs: \(runResult.consoleLogs.prefix(4).joined(separator: " | "))"
        return "Success: created \(finalName) (\(runResult.outputBytes) bytes, \(runResult.outputLineCount) lines) in \(String(format: "%.1f", runResult.elapsedMilliseconds))ms.\(logSnippet)\nPreview:\n\(preview)"
    }

    func executeAction(
        _ action: StudioResolvedAction,
        allowGeneralRecovery: Bool = true
    ) async throws -> String {
        try Task.checkCancellation()
        onStepStarted(action.progressLabel, action.stepSymbol)
        let stepStart = Date()

        let result: StudioExecutionResult
        do {
            result = try await StudioWorkspaceModel.execute(
                action: action,
                files: currentFiles,
                originalPrompt: originalPrompt,
                onSubProgress: onSubProgress
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if allowGeneralRecovery && recoverableToolFailureCount < 2 {
                recoverableToolFailureCount += 1
                let detail = String(error.localizedDescription.prefix(220))
                return "Tool step failed (\(recoverableToolFailureCount)/2): \(detail). Inspect the error, adjust parameters or switch to a more suitable tool (or `runCustomFFmpeg` for custom media transforms), and retry."
            }
            throw error
        }
        let elapsed = max(0.05, Date().timeIntervalSince(stepStart))
        let liveStep = StudioLiveStep(
            label: result.actionLabel,
            detail: result.summary,
            systemImage: result.systemImage,
            durationSeconds: elapsed,
            outputCount: result.outputFiles.count,
            outputURLs: result.outputFiles.map(\.url)
        )
        steps.append(result)
        stepTrace.append(liveStep)
        onStepCompleted(liveStep)

        // Action-aware output chaining: feed newly generated files forward while preserving
        // complementary media types (e.g., extractSignature keeps contract.pdf for signPDF,
        // trimVideo keeps logo.png for overlayLogo, generateSubtitlesSRT keeps video for burnSubtitles).
        if !result.outputFiles.isEmpty {
            let nextFiles = result.outputFiles.map { out in
                let ext = out.url.pathExtension
                let type = UTType(filenameExtension: ext) ?? .item
                return IntentFile(fileURL: out.url, filename: out.filename, type: type)
            }
            switch action {
            case .createZIPArchive:
                currentFiles = nextFiles
            case .extractZIPArchive:
                let preservedNonZIP = currentFiles.filter { !StudioWorkspaceModel.isZIPFile($0) }
                currentFiles = nextFiles + preservedNonZIP
            case .combineImagesToPDF, .createImageContactSheetPDF:
                let preserved = currentFiles.filter {
                    !StudioWorkspaceModel.isImageFile($0) && !StudioWorkspaceModel.isPDFFile($0)
                }
                currentFiles = nextFiles + preserved
            case .createSlideshowVideo, .createAnimatedGIFFromImages:
                let preserved = currentFiles.filter {
                    !StudioWorkspaceModel.isImageFile($0) && !StudioWorkspaceModel.isVideoFile($0)
                }
                currentFiles = nextFiles + preserved
            case .renderPDFToImages:
                let preserved = currentFiles.filter {
                    !StudioWorkspaceModel.isPDFFile($0) && !StudioWorkspaceModel.isImageFile($0)
                }
                currentFiles = nextFiles + preserved
            case .generateSubtitlesSRT:
                let preserved = currentFiles.filter { !StudioWorkspaceModel.isTextDocumentFile($0) }
                currentFiles = nextFiles + preserved
            default:
                let producedHasImages = nextFiles.contains { StudioWorkspaceModel.isImageFile($0) }
                let producedHasVideos = nextFiles.contains { StudioWorkspaceModel.isVideoFile($0) }
                let producedHasAudio = nextFiles.contains { StudioWorkspaceModel.isAudioFile($0) }
                let producedHasPDFs = nextFiles.contains { StudioWorkspaceModel.isPDFFile($0) }
                let producedHasText = nextFiles.contains { StudioWorkspaceModel.isTextDocumentFile($0) }
                let producedHasZIP = nextFiles.contains { StudioWorkspaceModel.isZIPFile($0) }

                let preservedComplementary = currentFiles.filter { existing in
                    if producedHasImages && StudioWorkspaceModel.isImageFile(existing) { return false }
                    if producedHasVideos && StudioWorkspaceModel.isVideoFile(existing) { return false }
                    if producedHasAudio && StudioWorkspaceModel.isAudioFile(existing) { return false }
                    if producedHasPDFs && StudioWorkspaceModel.isPDFFile(existing) { return false }
                    if producedHasText && StudioWorkspaceModel.isTextDocumentFile(existing) { return false }
                    if producedHasZIP && StudioWorkspaceModel.isZIPFile(existing) { return false }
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
            let maxStored = 60_000
            if fullExtractedText.count < maxStored {
                let remaining = maxStored - fullExtractedText.count
                let addition = text.count > remaining ? String(text.prefix(remaining)) : text
                fullExtractedText = fullExtractedText.isEmpty ? addition : (fullExtractedText + "\n\n" + addition)
            }
            // Give the on-device LLM enough extracted text to summarize, translate,
            // extract action items, or answer user questions accurately — scaling cleanly
            // with the device's actual FoundationModels contextSize (4,096 on OS 26, larger on OS 27+).
            let budget: Int = {
                #if canImport(FoundationModels)
                let ctxTokens = SystemLanguageModel.default.contextSize
                if ctxTokens >= 8_192 { return 5_200 }
                if ctxTokens >= 6_144 { return 3_600 }
                #endif
                return 2_400
            }()
            let snippet = text.count > budget
                ? String(text.prefix(budget)) + "\n…[truncated: showing first \(budget) of \(text.count) chars. Call `analyzeFullDocument` to run on-device Map-Reduce across all \(text.count) chars without losing later sections, or use processPDF/readAttachedTextFile for specific pages/lines.]"
                : text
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
        onPhaseChanged(.synthesizing)
        onStepStarted(String(localized: "Preparing \(label)…"), "sparkles")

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
            outputCount: savedFiles.count,
            outputURLs: savedFiles.map(\.url)
        )
        steps.append(result)
        stepTrace.append(liveStep)
        onStepCompleted(liveStep)
        return "Delivered text result '\(label)' (\(content.count) chars)\(saveAsFile ? " and saved file." : ".")"
    }

    func buildFinalResult(agentSummary: String?) -> StudioExecutionResult? {
        guard let lastStep = steps.last else { return nil }

        // Prefer the latest step that produced files, or merge all branch deliverables when
        // manageWorkspaceFiles branched across multiple distinct file subsets.
        let latestStepFiles = steps.last(where: { !$0.outputFiles.isEmpty })?.outputFiles ?? []
        let finalFiles: [StudioOutputFile]
        if didSwitchFileBranch && !branchCollectedOutputs.isEmpty {
            var merged = branchCollectedOutputs
            var seen = Set(merged.map { $0.url.standardizedFileURL })
            for out in latestStepFiles {
                if seen.insert(out.url.standardizedFileURL).inserted {
                    merged.append(out)
                }
            }
            finalFiles = merged
        } else {
            finalFiles = latestStepFiles
        }

        let cleanAgentSummary = agentSummary?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let isRawJSONSummary = cleanAgentSummary.map { $0.hasPrefix("{") || $0.hasPrefix("[") } ?? false

        // If the model answered directly in response.content after a raw text extraction step
        // (instead of calling deliverTextResult), preserve its polished answer instead of
        // discarding it and showing the raw extracted dump.
        let useDirectAgentAnswer: Bool = {
            guard let answer = cleanAgentSummary, !answer.isEmpty, !isRawJSONSummary else { return false }
            guard finalFiles.isEmpty, lastStep.systemImage != "sparkles", answer.count >= 60 else { return false }
            guard let rawText = lastStep.textOutput, !rawText.isEmpty else { return false }
            let lower = originalPrompt.lowercased()
            let wantsRawOnly = (lower.contains("텍스트만") || lower.contains("글자만") || lower.contains("원문만") || lower.contains("ocr only") || lower.contains("raw text"))
                && !lower.contains("요약") && !lower.contains("번역") && !lower.contains("정리") && !lower.contains("summar") && !lower.contains("translat")
            return !wantsRawOnly
        }()

        // If the final step was Apple Intelligence text delivery (e.g. summary/translation),
        // prefer its polished text over raw intermediate OCR/transcript text.
        let combinedText: String?
        if useDirectAgentAnswer, let answer = cleanAgentSummary {
            combinedText = answer
        } else if let lastText = lastStep.textOutput, !lastText.isEmpty, steps.count > 1, lastStep.systemImage == "sparkles" {
            combinedText = lastText
        } else {
            let allTextOutputs = steps.compactMap { step -> String? in
                guard let text = step.textOutput, !text.isEmpty else { return nil }
                return text
            }
            combinedText = allTextOutputs.isEmpty ? nil : allTextOutputs.joined(separator: "\n\n")
        }

        let stepNames = steps.map(\.actionLabel)

        let actionLabel: String
        if useDirectAgentAnswer {
            actionLabel = "\(lastStep.actionLabel) → \(String(localized: "Apple Intelligence"))"
        } else if steps.count == 1 {
            actionLabel = lastStep.actionLabel
        } else if steps.count == 2 {
            actionLabel = "\(steps[0].actionLabel) → \(steps[1].actionLabel)"
        } else {
            actionLabel = String(localized: "\(steps.count)-Step Workflow")
        }

        let resolvedSummary: String
        if useDirectAgentAnswer {
            resolvedSummary = String(localized: "Analyzed with Apple Intelligence.")
        } else if let cleanAgentSummary, !cleanAgentSummary.isEmpty, !isRawJSONSummary, cleanAgentSummary.count <= 240 {
            resolvedSummary = cleanAgentSummary
        } else if steps.count > 1 {
            resolvedSummary = steps.map(\.summary).joined(separator: " ")
        } else {
            resolvedSummary = lastStep.summary
        }

        return StudioExecutionResult(
            summary: resolvedSummary,
            actionLabel: actionLabel,
            systemImage: (steps.count > 1 || useDirectAgentAnswer) ? "sparkles" : lastStep.systemImage,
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

#if canImport(FoundationModels)
private nonisolated enum StudioToolDomain: String, CaseIterable, Hashable, Sendable {
    case imageEdit
    case imageCompose
    case videoEdit
    case videoVisuals
    case audioEdit
    case speechAndOCR
    case pdf
    case textData
    case creativeDocs
    case visualDesign
    case archiveAndFiles
    case inspectAndConvert
    case customFFmpeg
    case textOutput
}

@Generable(description: "Compact routing plan selecting the 1-3 Studio tool domains needed for a user request.")
private struct GenerableStudioCapabilityPlan {
    @Guide(description: "Primary tool domain needed.", .anyOf([
        "imageEdit", "imageCompose", "videoEdit", "videoVisuals", "audioEdit",
        "speechAndOCR", "pdf", "textData", "creativeDocs", "visualDesign",
        "archiveAndFiles", "inspectAndConvert", "customFFmpeg", "textOutput"
    ]))
    var primaryDomain: String

    @Guide(description: "Optional second tool domain for multi-step workflows.", .anyOf([
        "imageEdit", "imageCompose", "videoEdit", "videoVisuals", "audioEdit",
        "speechAndOCR", "pdf", "textData", "creativeDocs", "visualDesign",
        "archiveAndFiles", "inspectAndConvert", "customFFmpeg", "textOutput"
    ]))
    var secondaryDomain: String?

    @Guide(description: "Optional third tool domain if chaining 3+ steps.", .anyOf([
        "imageEdit", "imageCompose", "videoEdit", "videoVisuals", "audioEdit",
        "speechAndOCR", "pdf", "textData", "creativeDocs", "visualDesign",
        "archiveAndFiles", "inspectAndConvert", "customFFmpeg", "textOutput"
    ]))
    var tertiaryDomain: String?

    @Guide(description: "True only if the user explicitly refers to the previous turn's generated output file(s) instead of the original attached files.")
    var usePreviousOutputs: Bool

    @Guide(description: "Very short 1-line plan (under 15 words).")
    var briefPlan: String

    @Guide(description: "2 to 4 concise step labels (3-6 words each) in the user's language outlining the planned workflow.")
    var plannedSteps: [String]
}
#endif

enum StudioAgentRunner {
    /// Runs the two-stage Codex-grade on-device `FoundationModels` autonomous agent:
    /// Stage 1 classifies needed capability domains and probes deep file metadata/schema,
    /// then Stage 2 runs a focused `LanguageModelSession` capped to <= 8 tools so it stays
    /// fast and well inside Apple's 4,096-token on-device context window.
    nonisolated static func run(
        prompt: String,
        files: [IntentFile],
        hasVideos: Bool,
        hasImages: Bool,
        hasAudio: Bool,
        hasPDFs: Bool,
        hasTextDocuments: Bool = false,
        recentTurns: [StudioAgentTurnMemory] = [],
        previousOutputFiles: [IntentFile] = [],
        onProgress: @escaping @Sendable (String) -> Void,
        onPhaseChanged: @escaping @Sendable (StudioExecutionPhase) -> Void = { _ in },
        onStepStarted: @escaping @Sendable (String, String) -> Void = { _, _ in },
        onSubProgress: @escaping @Sendable (Double) -> Void = { _ in },
        onStepCompleted: @escaping @Sendable (StudioLiveStep) -> Void = { _ in },
        onPlanReady: @escaping @Sendable (String) -> Void = { _ in },
        onPlannedSteps: @escaping @Sendable ([String]) -> Void = { _ in },
        onStreamingText: @escaping @Sendable (String) -> Void = { _ in },
        onReasoningWhisper: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> StudioExecutionResult? {
        #if canImport(FoundationModels)
        guard case .available = SystemLanguageModel.default.availability else {
            return nil
        }

        onPhaseChanged(.planning)
        onProgress(String(localized: "Planning workflow with Apple Intelligence…"))

        // Stage 1: Lightweight structured domain planner + deterministic hints
        let plan = await planCapabilities(
            prompt: prompt,
            files: files,
            hasVideos: hasVideos,
            hasImages: hasImages,
            hasAudio: hasAudio,
            hasPDFs: hasPDFs,
            hasTextDocuments: hasTextDocuments,
            recentTurns: recentTurns,
            previousOutputFiles: previousOutputFiles
        )
        try Task.checkCancellation()

        if let brief = plan?.briefPlan.trimmingCharacters(in: .whitespacesAndNewlines), !brief.isEmpty {
            onPlanReady(brief)
            onProgress(brief)
        }
        if let steps = plan?.plannedSteps {
            let cleaned = steps
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if !cleaned.isEmpty {
                onPlannedSteps(Array(cleaned.prefix(4)))
            }
        }

        let wantsPreviousOutputs = !previousOutputFiles.isEmpty
            && (plan?.usePreviousOutputs == true || referencesPreviousOutput(in: prompt))
        let workingFiles = wantsPreviousOutputs ? previousOutputFiles : files

        let effVideos = wantsPreviousOutputs ? workingFiles.contains { StudioWorkspaceModel.isVideoFile($0) } : hasVideos
        let effImages = wantsPreviousOutputs ? workingFiles.contains { StudioWorkspaceModel.isImageFile($0) } : hasImages
        let effAudio = wantsPreviousOutputs ? workingFiles.contains { StudioWorkspaceModel.isAudioFile($0) } : hasAudio
        let effPDFs = wantsPreviousOutputs ? workingFiles.contains { StudioWorkspaceModel.isPDFFile($0) } : hasPDFs
        let effTextDocs = wantsPreviousOutputs ? workingFiles.contains { StudioWorkspaceModel.isTextDocumentFile($0) } : hasTextDocuments
        let effZIPs = workingFiles.contains { StudioWorkspaceModel.isZIPFile($0) }

        // Deep parallel file metadata/schema probe (dimensions, duration, FPS, codecs, HDR, PDF pages, CSV/JSON headers)
        if !workingFiles.isEmpty {
            onPhaseChanged(.inspecting)
        }
        let richFileContext = await StudioFileContextProber.buildRichContext(for: workingFiles)
        try Task.checkCancellation()

        var selectedDomains = deterministicDomainHints(
            prompt: prompt,
            fileCount: workingFiles.count,
            hasVideos: effVideos,
            hasImages: effImages,
            hasAudio: effAudio,
            hasPDFs: effPDFs,
            hasTextDocuments: effTextDocs,
            hasZIPs: effZIPs
        )
        if let plan {
            for raw in [plan.primaryDomain, plan.secondaryDomain, plan.tertiaryDomain].compactMap({ $0 }) {
                if let domain = StudioToolDomain(rawValue: raw) {
                    selectedDomains.insert(domain)
                }
            }
        }

        let context = StudioAgentContext(
            initialFiles: files,
            previousOutputFiles: previousOutputFiles,
            usePreviousOutputsInitially: wantsPreviousOutputs,
            originalPrompt: prompt,
            onProgress: onProgress,
            onPhaseChanged: onPhaseChanged,
            onStepStarted: onStepStarted,
            onSubProgress: onSubProgress,
            onStepCompleted: onStepCompleted,
            onStreamingText: onStreamingText
        )
        onPhaseChanged(.executing)

        let contextWindowTokens = SystemLanguageModel.default.contextSize
        let dynamicMaxTools = contextWindowTokens >= 8_192 ? 10 : 8
        var tools = selectTools(
            for: selectedDomains,
            prompt: prompt,
            context: context,
            fileCount: workingFiles.count,
            hasVideos: effVideos,
            hasImages: effImages,
            hasAudio: effAudio,
            hasPDFs: effPDFs,
            hasTextDocuments: effTextDocs,
            hasZIPs: effZIPs,
            maxTools: dynamicMaxTools
        )

        let memoryBlock: String
        if recentTurns.isEmpty {
            memoryBlock = ""
        } else {
            let lines = recentTurns.suffix(2).map { turn -> String in
                var line = "- Previous: \"\(turn.userPrompt)\" -> \(turn.actionLabel): \(turn.summary)"
                if !turn.outputFilenames.isEmpty {
                    line += " [outputs: \(turn.outputFilenames.prefix(3).joined(separator: ", "))]"
                }
                if let snippet = turn.textSnippet, !snippet.isEmpty {
                    let clipped = snippet.count > 800 ? String(snippet.prefix(800)) + "…" : snippet
                    line += "\n  Text: \(clipped)"
                }
                return line
            }
            memoryBlock = "\nRecent turns:\n" + lines.joined(separator: "\n") + "\n"
        }

        let planHint = plan.map { "\nPlan hint: \($0.briefPlan)" } ?? ""
        let sourceNote = wantsPreviousOutputs ? " (operating on previous turn's output files)" : ""
        let todayFormatter = DateFormatter()
        todayFormatter.locale = Locale(identifier: "en_US_POSIX")
        todayFormatter.dateFormat = "yyyy-MM-dd (EEE)"
        let currentDateLine = todayFormatter.string(from: .now)

        let instructions = """
        You are the autonomous Apple Intelligence agent in MyConverter Studio.
        Current date: \(currentDateLine)
        Workspace files (\(workingFiles.count))\(sourceNote):
        \(richFileContext)\(planHint)\(memoryBlock)

        Rules:
        1. ALWAYS call the provided tools to fulfill the request — never claim files were processed without calling a tool.
        2. Chain multiple tools in order whenever needed (each tool automatically feeds its output files forward to the next tool while preserving complementary file types).
        3. When multiple files are attached and the user targets specific files or different actions per file, use `manageWorkspaceFiles` to select, reorder, or restore files between steps.
        4. Prefer dedicated native tools first. For custom media requests not covered by native tools (exact FPS, bitrate, resolution/scaling, sample rate, mono/stereo, custom video/audio filters, advanced formats), use `runCustomFFmpeg`. For arbitrary data/text/CSV/JSON/log filtering, grouping, reshaping, math, regex transforms, or SVG generation not covered by dedicated tools, use `runDataScript` (offline JavaScriptCore sandbox). If any tool reports an error, diagnose it, adjust arguments or switch tools, and retry.
        5. For language tasks on files (summarize, translate, meeting notes, action items, Q&A, rewrite), extract content first (`processPDF(extractPDFText)`, `extractTextOrSpeech`, or `readAttachedTextFile`). If the extracted text was truncated (long document/transcript), call `analyzeFullDocument` to run on-device Map-Reduce across the full text; otherwise present the result via `deliverTextResult` in the user's language.
        6. After all tool calls finish, reply with one crisp sentence in the same language as the user's prompt.
        """

        // Fast streaming path for pure file-free conversational Q&A (no creation tools requested)
        if workingFiles.isEmpty && selectedDomains == [.textOutput] {
            let chatInstructions = """
            You are Apple Intelligence in MyConverter Studio. Current date: \(currentDateLine).\(memoryBlock)
            Answer the user's question clearly, concisely, and helpfully in the same language as their prompt.
            """
            let chatSession = LanguageModelSession(instructions: chatInstructions)
            let chatOptions: GenerationOptions = {
                if #available(iOS 27.0, macOS 27.0, *) {
                    return GenerationOptions(samplingMode: .greedy, toolCallingMode: .disallowed)
                }
                return GenerationOptions(samplingMode: .greedy)
            }()
            var streamed = ""
            do {
                for try await snapshot in chatSession.streamResponse(
                    to: prompt,
                    options: chatOptions
                ) {
                    try Task.checkCancellation()
                    streamed = snapshot.content
                    onStreamingText(streamed)
                }
                let cleaned = streamed.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty {
                    return StudioExecutionResult(
                        summary: String(localized: "Answered with Apple Intelligence."),
                        actionLabel: String(localized: "Apple Intelligence"),
                        systemImage: "sparkles",
                        textOutput: cleaned,
                        outputFiles: [],
                        completedAt: .now,
                        executedSteps: [String(localized: "Apple Intelligence")]
                    )
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Fall through to full tool-calling session
            }
        }

        // Pre-flight exact on-device token budget verification (iOS 26.4 / macOS 26.4+)
        // trims trailing lower-priority fallback tools cleanly before launching the session
        // so Apple Intelligence never overflows the active context window on complex multi-file prompts.
        if #available(iOS 26.4, macOS 26.4, *) {
            tools = await trimToolsToFitContextBudget(
                tools: tools,
                instructions: instructions,
                prompt: prompt,
                contextSize: contextWindowTokens
            )
        }

        // Enforce ToolCallingMode.required on the initial turn whenever files are attached or
        // concrete creation/processing tools are selected (prevents hallucinated completions),
        // then dynamically relax to .allowed for multi-step Codex chaining via OS 27 DynamicProfile.
        let requireInitialToolCall = !tools.isEmpty && (!workingFiles.isEmpty || selectedDomains != [.textOutput])

        let session: LanguageModelSession
        if #available(iOS 27.0, macOS 27.0, *) {
            let reasoningLevel = selectCodexReasoningLevel(
                prompt: prompt,
                fileCount: workingFiles.count,
                domainCount: selectedDomains.count,
                plannedStepCount: plan?.plannedSteps.count ?? 1
            )
            let codexProfile = StudioCodexDynamicProfile(
                instructionsText: instructions,
                tools: tools,
                requireInitialToolCall: requireInitialToolCall,
                maxToolCalls: 6,
                reasoningLevel: reasoningLevel,
                onReasoningWhisper: onReasoningWhisper
            )
            session = LanguageModelSession(profile: codexProfile)
        } else {
            session = LanguageModelSession(
                tools: tools,
                instructions: instructions
            )
        }

        let agentOptions = GenerationOptions(samplingMode: .greedy)

        do {
            let response: LanguageModelSession.Response<String>
            if #available(iOS 27.0, macOS 27.0, *),
               effImages,
               SystemLanguageModel.default.capabilities.contains(.vision),
               let visual = loadDownscaledVisionAttachment(from: workingFiles) {
                onReasoningWhisper(String(localized: "Vision 27 · Inspecting \(visual.filename)"))
                do {
                    let multimodalPrompt = Prompt {
                        prompt
                        Attachment(visual.image).label(visual.filename)
                    }
                    response = try await session.respond(
                        to: multimodalPrompt,
                        options: agentOptions
                    )
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    // Seamless fallback to text-only prompt if vision attachment exceeds context or is unsupported
                    response = try await session.respond(
                        to: prompt,
                        options: agentOptions
                    )
                }
            } else {
                response = try await session.respond(
                    to: prompt,
                    options: agentOptions
                )
            }
            try Task.checkCancellation()

            if #available(iOS 27.0, macOS 27.0, *) {
                if let whisper = extractLatestReasoningWhisper(from: session.transcript) {
                    onReasoningWhisper(whisper)
                }
            }

            if let built = await context.buildFinalResult(agentSummary: response.content) {
                return built
            }

            let directText = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
            if !directText.isEmpty && (workingFiles.isEmpty || !recentTurns.isEmpty) {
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
                // If the session overflowed context right after a raw text extraction step
                // (e.g. long PDF/OCR/transcript), continue cleanly in a fresh lean session:
                // 1) If the user asked for a structured file artifact (slides, flashcards, checklist,
                //    mind map, timeline, calendar .ics, vCard, invoice, carousel, quote, chart),
                //    run a 1-tool continuation session so multi-step read->create pipelines still finish!
                // 2) Otherwise, run a 0-tool synthesis session to deliver the polished answer.
                if partial.outputFiles.isEmpty,
                   let rawExtracted = partial.textOutput,
                   !rawExtracted.isEmpty,
                   partial.systemImage != "sparkles" {
                    let clipped = rawExtracted.count > 3_800
                        ? String(rawExtracted.prefix(3_800)) + "\n…[truncated]"
                        : rawExtracted

                    if let continuationTool = pickSingleContinuationTool(for: prompt, context: context) {
                        let contInstructions = """
                        You are Apple Intelligence in MyConverter Studio. Current date: \(currentDateLine).
                        Call `\(continuationTool.name)` once using the extracted content below to fulfill the user's request in their language.
                        """
                        let contQuery = """
                        User request: "\(prompt)"

                        Extracted content:
                        \(clipped)
                        """
                        let contSession: LanguageModelSession
                        if #available(iOS 27.0, macOS 27.0, *) {
                            contSession = LanguageModelSession(
                                profile: StudioCodexDynamicProfile(
                                    instructionsText: contInstructions,
                                    tools: [continuationTool],
                                    requireInitialToolCall: true,
                                    maxToolCalls: 2,
                                    reasoningLevel: .light,
                                    onReasoningWhisper: onReasoningWhisper
                                )
                            )
                        } else {
                            contSession = LanguageModelSession(tools: [continuationTool], instructions: contInstructions)
                        }
                        if let contResp = try? await contSession.respond(
                            to: contQuery,
                            options: GenerationOptions(samplingMode: .greedy)
                        ), let upgraded = await context.buildFinalResult(agentSummary: contResp.content),
                           !upgraded.outputFiles.isEmpty {
                            return upgraded
                        }
                    }

                    let fullText = await context.readFullExtractedText()
                    let sourceText = fullText.count > rawExtracted.count ? fullText : rawExtracted
                    let polished: String?
                    if sourceText.count > 3_200 {
                        onPhaseChanged(.synthesizing)
                        polished = try? await StudioMapReduceIntelligence.analyze(
                            fullText: sourceText,
                            instruction: prompt,
                            currentDateLine: currentDateLine,
                            onProgress: onProgress,
                            onSubProgress: onSubProgress,
                            onStreamingText: onStreamingText
                        )
                    } else {
                        let synthesisInstructions = """
                        You are Apple Intelligence in MyConverter Studio. Current date: \(currentDateLine).
                        Fulfill the user's request directly using the extracted document content below.
                        Reply clearly and concisely in the same language as the user's request.
                        """
                        let synthesisQuery = """
                        User request: "\(prompt)"

                        Extracted content:
                        \(clipped)
                        """
                        let synthSession = LanguageModelSession(instructions: synthesisInstructions)
                        let synthOptions: GenerationOptions = {
                            if #available(iOS 27.0, macOS 27.0, *) {
                                return GenerationOptions(samplingMode: .greedy, toolCallingMode: .disallowed)
                            }
                            return GenerationOptions(samplingMode: .greedy)
                        }()
                        var streamedSynth = ""
                        do {
                            for try await snapshot in synthSession.streamResponse(
                                to: synthesisQuery,
                                options: synthOptions
                            ) {
                                try Task.checkCancellation()
                                streamedSynth = snapshot.content
                                onStreamingText(streamedSynth)
                            }
                            polished = streamedSynth.trimmingCharacters(in: .whitespacesAndNewlines)
                        } catch {
                            polished = nil
                        }
                    }

                    if let polished, !polished.isEmpty {
                        let lowerPrompt = prompt.lowercased()
                        let wantsPDF = lowerPrompt.contains("pdf") && (lowerPrompt.contains("저장") || lowerPrompt.contains("만들") || lowerPrompt.contains("save") || lowerPrompt.contains("export"))
                        let wantsHTML = lowerPrompt.contains("html")
                        let wantsMD = lowerPrompt.contains("markdown") || lowerPrompt.contains(".md") || lowerPrompt.contains("마크다운")
                        let saveFile = wantsPDF || wantsHTML || wantsMD
                        let ext = wantsPDF ? "pdf" : (wantsHTML ? "html" : "md")
                        _ = try? await context.recordTextIntelligence(
                            title: String(localized: "Apple Intelligence"),
                            content: polished,
                            saveAsFile: saveFile,
                            fileExtension: ext
                        )
                        if let upgraded = await context.buildFinalResult(agentSummary: nil) {
                            return upgraded
                        }
                    }
                }
                return partial
            }

            // Targeted context-window recovery: retry once with at most 4 domain-focused tools & compact prompt
            let leanTools = selectTools(
                for: selectedDomains,
                prompt: prompt,
                context: context,
                fileCount: workingFiles.count,
                hasVideos: effVideos,
                hasImages: effImages,
                hasAudio: effAudio,
                hasPDFs: effPDFs,
                hasTextDocuments: effTextDocs,
                hasZIPs: effZIPs,
                maxTools: 4
            )
            let shortNames = workingFiles.prefix(4).map(\.filename).joined(separator: ", ")
            let compactInstructions = """
            You are MyConverter Studio AI. Files (\(workingFiles.count)): \(shortNames).
            Call the needed tool(s) to complete the request, then reply with one short sentence in the user's language.
            """
            let retrySession: LanguageModelSession
            if #available(iOS 27.0, macOS 27.0, *) {
                retrySession = LanguageModelSession(
                    profile: StudioCodexDynamicProfile(
                        instructionsText: compactInstructions,
                        tools: leanTools,
                        requireInitialToolCall: requireInitialToolCall,
                        maxToolCalls: 4,
                        reasoningLevel: .light,
                        onReasoningWhisper: onReasoningWhisper
                    )
                )
            } else {
                retrySession = LanguageModelSession(tools: leanTools, instructions: compactInstructions)
            }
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

    /// Prewarms and retains an on-device `FoundationModels` session so the first
    /// Studio prompt starts responding with minimal latency.
    nonisolated static func prewarmSession() {
        #if canImport(FoundationModels)
        guard case .available = SystemLanguageModel.default.availability else { return }
        Task {
            await StudioSessionPrewarmer.shared.prewarmIfNeeded()
        }
        #endif
    }

    #if canImport(FoundationModels)
    private nonisolated static func planCapabilities(
        prompt: String,
        files: [IntentFile],
        hasVideos: Bool,
        hasImages: Bool,
        hasAudio: Bool,
        hasPDFs: Bool,
        hasTextDocuments: Bool,
        recentTurns: [StudioAgentTurnMemory],
        previousOutputFiles: [IntentFile]
    ) async -> GenerableStudioCapabilityPlan? {
        let names = files.prefix(5).map(\.filename).joined(separator: ", ")
        let prevNames = previousOutputFiles.prefix(3).map(\.filename).joined(separator: ", ")
        let lastTurn = recentTurns.last.map { "Last turn: \($0.actionLabel) -> [\($0.outputFilenames.prefix(3).joined(separator: ", "))]" } ?? "None"

        let instructions = """
        Route the user's Studio request to 1-3 tool domains:
        - imageEdit: single/batch image edits, bg removal, blur/filters/crop/resize/watermark/OCR-redact/icons/mockups/stickers
        - imageCompose: images to PDF, collage, stitch, contact sheet, slideshow video, animated GIF from images
        - videoEdit: trim, compress MB, speed, mute, mux audio, rotate/flip, reframe/crop 9:16, merge, split, burn subtitles, filters, fade, boomerang
        - videoVisuals: best thumbnail, highlight clip, cover thumbnail, capture frame, storyboard
        - audioEdit: extract/convert audio, ringtone m4r, trim/merge/crossfade, speed, normalize, trim silence, waveform
        - speechAndOCR: OCR text, scan QR/barcodes, speech transcription, generate SRT subtitles
        - pdf: PDF to images, merge/split/extract/rotate/watermark/compress/encrypt/decrypt/sign/dark-mode/extract text
        - textData: read/diff/merge txt/md/srt/json/csv, strip subtitle timestamps, JSON<->CSV
        - creativeDocs: slide deck, invoice, checklist, planner, flashcards, resume, certificate, calendar .ics, contact .vcf
        - visualDesign: poster/intro video, QR/Wi-Fi/barcode, data chart (bar/pie/line), social carousel, timeline, comparison matrix, quote card, mind map, voiceover TTS
        - archiveAndFiles: ZIP create/extract/inspect, batch rename
        - inspectAndConvert: inspect metadata/compare/checksums, smart convert, presets, mixed batch
        - customFFmpeg: custom FFmpeg filtergraph, exact FPS/bitrate/sample-rate/codec/scaling/mono/stereo/advanced transcode
        - textOutput: summarize, translate, meeting notes, Q&A, rewrite, save MD/TXT/PDF/HTML/SRT/JSON/CSV
        """
        let hasZIPs = files.contains { StudioWorkspaceModel.isZIPFile($0) }
        let query = """
        Request: "\(prompt)"
        Files (\(files.count)): \(names.isEmpty ? "none" : names)
        Flags: video=\(hasVideos), image=\(hasImages), audio=\(hasAudio), pdf=\(hasPDFs), text=\(hasTextDocuments), zip=\(hasZIPs)
        Previous outputs: \(prevNames.isEmpty ? "none" : prevNames)
        \(lastTurn)
        """
        let session = LanguageModelSession(instructions: instructions)
        return try? await session.respond(
            to: query,
            generating: GenerableStudioCapabilityPlan.self,
            options: GenerationOptions(samplingMode: .greedy)
        ).content
    }

    private nonisolated static func referencesPreviousOutput(in prompt: String) -> Bool {
        let lower = prompt.lowercased()
        let tokens = [
            "방금", "이전 결과", "결과물", "만든 거", "만든거", "생성된", "출력 파일", "이거 다시", "그거 ", "그걸 ",
            "previous output", "last output", "just created", "just made", "that output", "generated file", "now compress it", "now convert it"
        ]
        return tokens.contains { lower.contains($0) }
    }

    private nonisolated static func deterministicDomainHints(
        prompt: String,
        fileCount: Int,
        hasVideos: Bool,
        hasImages: Bool,
        hasAudio: Bool,
        hasPDFs: Bool,
        hasTextDocuments: Bool,
        hasZIPs: Bool = false
    ) -> Set<StudioToolDomain> {
        let lower = prompt.lowercased()
        var domains: Set<StudioToolDomain> = []

        if hasZIPs {
            domains.insert(.archiveAndFiles)
        }

        if lower.contains("ffmpeg") || lower.contains("fps") || lower.contains("bitrate") || lower.contains("비트레이트")
            || lower.contains("kbps") || lower.contains("khz") || lower.contains("48000") || lower.contains("44100")
            || lower.contains("헤르츠") || lower.contains("코덱") || lower.contains("codec") || lower.contains("scale=")
            || lower.contains("필터그래프") || lower.contains("mono") || lower.contains("모노") || lower.contains("스테레오")
            || lower.contains("vp9") || lower.contains("prores") || lower.contains("webm") || lower.contains("opus") {
            domains.insert(.customFFmpeg)
        }
        if lower.contains("요약") || lower.contains("번역") || lower.contains("정리") || lower.contains("회의록")
            || lower.contains("summar") || lower.contains("translat") || lower.contains("meeting") || lower.contains("rewrite")
            || lower.contains("caption") || lower.contains("캡션") || lower.contains("해시태그") || lower.contains("질문") || lower.contains("markdown") || lower.contains("html") {
            domains.insert(.textOutput)
            if hasPDFs { domains.insert(.pdf) }
            if hasTextDocuments { domains.insert(.textData) }
            if hasAudio || hasVideos || hasImages { domains.insert(.speechAndOCR) }
        }
        if lower.contains("zip") || lower.contains("압축파일") || lower.contains("압축 풀") || lower.contains("묶어") || lower.contains("rename") || lower.contains("이름 변경") || lower.contains("일괄 이름") {
            domains.insert(.archiveAndFiles)
        }
        if lower.contains("qr") || lower.contains("바코드") || lower.contains("barcode") || lower.contains("포스터") || lower.contains("poster")
            || lower.contains("차트") || lower.contains("chart") || lower.contains("그래프") || lower.contains("인포그래픽")
            || lower.contains("타임라인") || lower.contains("timeline") || lower.contains("마인드맵") || lower.contains("mind map")
            || lower.contains("카드뉴스") || lower.contains("carousel") || lower.contains("명언") || lower.contains("quote")
            || lower.contains("비교표") || lower.contains("matrix") || lower.contains("음성 합성") || lower.contains("tts") || lower.contains("나레이션") || lower.contains("voiceover")
            || lower.contains("image playground") || lower.contains("이미지 플레이그라운드") || lower.contains("일러스트") || lower.contains("illustration") || lower.contains("그려") || lower.contains("artwork") || lower.contains("재창작") {
            domains.insert(.visualDesign)
            if hasPDFs { domains.insert(.pdf) }
            if hasTextDocuments { domains.insert(.textData) }
            if hasImages || hasVideos || hasAudio { domains.insert(.speechAndOCR) }
        }
        if lower.contains("슬라이드") || lower.contains("slide") || lower.contains("발표") || lower.contains("견적") || lower.contains("invoice")
            || lower.contains("체크리스트") || lower.contains("checklist") || lower.contains("플래너") || lower.contains("planner")
            || lower.contains("플래시카드") || lower.contains("flashcard") || lower.contains("이력서") || lower.contains("resume")
            || lower.contains("수료증") || lower.contains("상장") || lower.contains("certificate") || lower.contains("캘린더") || lower.contains("일정") || lower.contains("ics")
            || lower.contains("명함") || lower.contains("연락처") || lower.contains("vcard") || lower.contains("vcf") {
            domains.insert(.creativeDocs)
            if hasPDFs { domains.insert(.pdf) }
            if hasTextDocuments { domains.insert(.textData) }
            if hasImages || hasVideos || hasAudio { domains.insert(.speechAndOCR) }
        }
        if lower.contains("서명") || lower.contains("sign") || lower.contains("암호") || lower.contains("비밀번호") || lower.contains("encrypt") || lower.contains("decrypt") || lower.contains("잠금") {
            if hasPDFs { domains.insert(.pdf) }
            if hasImages { domains.insert(.imageEdit) }
        }
        if lower.contains("usdz") || lower.contains("3d ar") || lower.contains("ar model") || lower.contains("3d 모델") || lower.contains("ar 모델") || lower.contains("3dモデル") || lower.contains("3d模型") {
            if hasImages { domains.insert(.imageEdit) }
        }
        if lower.contains("gpx") || lower.contains("gps route") || lower.contains("경로 지도") || lower.contains("gps 경로") || lower.contains("ルートマップ") {
            if hasImages { domains.insert(.imageEdit) }
            if hasVideos { domains.insert(.videoEdit) }
        }
        if lower.contains("two-host") || lower.contains("2-host") || lower.contains("podcast discussion") || lower.contains("대화형 팟캐스트") || lower.contains("두 명") || lower.contains("対談ポッドキャスト") || lower.contains("双人播客") {
            if hasPDFs { domains.insert(.pdf) }
            if hasTextDocuments { domains.insert(.textData) }
            if hasAudio { domains.insert(.audioEdit) }
            if hasImages { domains.insert(.imageEdit) }
        }
        if lower.contains("architecture blueprint") || lower.contains("code architecture") || lower.contains("코드 아키텍처") || lower.contains("코드 구조도") || lower.contains("アーキテクチャ図") || lower.contains("代码架构") {
            if hasTextDocuments { domains.insert(.textData) }
            if hasPDFs { domains.insert(.pdf) }
        }
        if lower.contains("svg") || lower.contains("vector") || lower.contains("벡터") || lower.contains("ベクター") || lower.contains("矢量") || lower.contains("向量") {
            if hasImages { domains.insert(.imageEdit) }
        }
        if lower.contains("epub") || lower.contains("ebook") || lower.contains("apple books") || lower.contains("전자책") || lower.contains("이북") || lower.contains("電子書籍") || lower.contains("电子书") {
            if hasPDFs { domains.insert(.pdf) }
            if hasTextDocuments { domains.insert(.textData) }
            if hasImages { domains.insert(.imageEdit) }
        }
        if lower.contains("lut") || lower.contains(".cube") || lower.contains("color dna") || lower.contains("색감") || lower.contains("컬러 그레이딩") || lower.contains("调色") {
            if hasImages { domains.insert(.imageEdit) }
            if hasVideos { domains.insert(.videoEdit) }
        }
        if lower.contains("beat-synced") || lower.contains("bpm") || lower.contains("fft") || lower.contains("visualizer") || lower.contains("비트") || lower.contains("비주얼라이저") {
            if hasAudio { domains.insert(.audioEdit) }
            if hasVideos { domains.insert(.videoEdit) }
        }
        if lower.contains("kanban") || lower.contains("sprint board") || lower.contains("action board") || lower.contains("칸반") || lower.contains("액션 보드") || lower.contains("カンバン") || lower.contains("看板") {
            if hasPDFs { domains.insert(.pdf) }
            if hasTextDocuments { domains.insert(.textData) }
            if hasAudio { domains.insert(.audioEdit) }
            if hasImages { domains.insert(.imageEdit) }
        }
        if lower.contains("midi") || lower.contains(".mid") || lower.contains("미디") || lower.contains("악보") || lower.contains("stem") || lower.contains("karaoke") || lower.contains("보컬") || lower.contains("반주") || lower.contains("8d") || lower.contains("spatial audio") || lower.contains("binaural") || lower.contains("공간음향") || lower.contains("입체음향") || lower.contains("カラオケ") || lower.contains("立体音響") {
            domains.insert(.audioEdit)
            if hasVideos { domains.insert(.videoEdit) }
        }
        if lower.contains("depth-parallax") || lower.contains("parallax video") || lower.contains("2.5d") || lower.contains("wipe") || lower.contains("움직이는 사진") || lower.contains("입체 영상") || lower.contains("와이프") {
            if hasImages { domains.insert(.imageEdit) }
        }
        if lower.contains("font") || lower.contains("specimen") || lower.contains("typeface") || lower.contains("폰트") || lower.contains("서체") || lower.contains("フォント") || lower.contains("字体") {
            domains.insert(.textData)
        }
        if lower.contains("research matrix") || lower.contains("citation") || lower.contains("cross-check") || lower.contains("교차 검증") || lower.contains("교차 분석") || lower.contains("모순") {
            if hasPDFs { domains.insert(.pdf) }
            if hasTextDocuments { domains.insert(.textData) }
            if hasImages { domains.insert(.imageEdit) }
        }
        if lower.contains("haptic") || lower.contains("ahap") || lower.contains("진동") || lower.contains("햅틱") || lower.contains("lofi") || lower.contains("lo-fi") || lower.contains("slowed") || lower.contains("nightcore") || lower.contains("master") || lower.contains("로파이") || lower.contains("마스터링") || lower.contains("lyric") || lower.contains("lrc") || lower.contains("가사") {
            domains.insert(.audioEdit)
            if hasVideos { domains.insert(.videoEdit) }
            if hasTextDocuments { domains.insert(.textData) }
        }
        if lower.contains("wallpaper") || lower.contains("배경화면") || lower.contains("swatch") || lower.contains(".ase") || lower.contains("스와치") {
            if hasImages { domains.insert(.imageEdit) }
        }
        if lower.contains("pose") || lower.contains("skeleton") || lower.contains("biomechanic") || lower.contains("자세") || lower.contains("스켈레톤") || lower.contains("관절") {
            if hasImages { domains.insert(.imageEdit) }
            if hasVideos { domains.insert(.videoEdit) }
        }
        if lower.contains("sqlite") || lower.contains(".db") || lower.contains("schema") || lower.contains("데이터베이스") || lower.contains("스키마") {
            domains.insert(.textData)
        }
        if lower.contains("raw") || lower.contains("dng") || lower.contains("현상") || lower.contains("現像") || lower.contains("long exposure") || lower.contains("light trail") || lower.contains("chrono") || lower.contains("장노출") || lower.contains("궤적") || lower.contains("잔상") {
            if hasImages { domains.insert(.imageEdit) }
            if hasVideos { domains.insert(.videoEdit) }
        }
        if lower.contains("pkpass") || lower.contains("wallet") || lower.contains("boarding") || lower.contains("월렛") || lower.contains("탑승권") || lower.contains("anki") || lower.contains("apkg") || lower.contains("안키") || lower.contains("암기") || lower.contains("plist") || lower.contains("xcstrings") || lower.contains(".diff") || lower.contains(".patch") || lower.contains("패치") || lower.contains("로컬라이징") {
            domains.insert(.textData)
            if hasImages { domains.insert(.imageEdit) }
            if hasPDFs { domains.insert(.pdf) }
        }
        if lower.contains("musicxml") || lower.contains(".mxl") || lower.contains("sheet music") || lower.contains("악보") || lower.contains("楽譜") || lower.contains("乐谱") || lower.contains("transpose") || lower.contains("이조") {
            domains.insert(.audioEdit)
            domains.insert(.textData)
        }
        if lower.contains("xlsx") || lower.contains("excel") || lower.contains("docx") || lower.contains("word doc") || lower.contains("myvault") || lower.contains("aes-256") || lower.contains("vault") || lower.contains("x509") || lower.contains("x.509") || lower.contains(".pem") || lower.contains(".cer") || lower.contains(".crt") || lower.contains(".der") || lower.contains("ipynb") || lower.contains("jupyter") || lower.contains(".eml") || lower.contains("mermaid") || lower.contains(".mmd") || lower.contains("yaml") || lower.contains("toml") || lower.contains("엑셀") || lower.contains("워드") || lower.contains("볼트") || lower.contains("암호화") || lower.contains("인증서") || lower.contains("주피터") || lower.contains("머메이드") || lower.contains("플로우차트") {
            domains.insert(.textData)
            if hasImages { domains.insert(.imageEdit) }
            if hasPDFs { domains.insert(.pdf) }
        }
        if lower.contains("spectrogram") || lower.contains("fake flac") || lower.contains("brickwall") || lower.contains("스펙트로그램") || lower.contains("무손실 검증") || lower.contains("スペクトログラム") || lower.contains("频谱图") {
            domains.insert(.audioEdit)
        }
        if lower.contains(".cbz") || lower.contains("comic") || lower.contains("manga") || lower.contains("만화") || lower.contains("invisible") && (lower.contains("seal") || lower.contains("watermark")) || lower.contains("비가시") {
            if hasImages { domains.insert(.imageEdit) }
            if hasPDFs { domains.insert(.pdf) }
            domains.insert(.textData)
        }
        if lower.contains("pptx") || lower.contains("powerpoint") || lower.contains("opml") || lower.contains("bibtex") || lower.contains(".bib") || lower.contains(".ris") || lower.contains(".har") || lower.contains("latex") || lower.contains(".tex") || lower.contains(".rss") || lower.contains(".atom") || lower.contains("파워포인트") || lower.contains("마인드맵") || lower.contains("참고문헌") || lower.contains("레이텍") || lower.contains("피드") {
            domains.insert(.textData)
            if hasImages { domains.insert(.imageEdit) }
            if hasPDFs { domains.insert(.pdf) }
            if hasAudio { domains.insert(.audioEdit) }
        }
        if lower.contains("chordpro") || lower.contains(".cho") || lower.contains("guitar chord") || lower.contains("lead sheet") || lower.contains("코드 악보") || lower.contains("기타 코드") {
            domains.insert(.audioEdit)
            domains.insert(.textData)
        }
        if lower.contains(".stl") || lower.contains("lithophane") || lower.contains("3d relief") || lower.contains(".icc") || lower.contains(".icm") || lower.contains("colorsync") || lower.contains("리소페인") || lower.contains("색역") || lower.contains("프로파일") {
            if hasImages { domains.insert(.imageEdit) }
            domains.insert(.textData)
        }
        if lower.contains("배경") || lower.contains("누끼") || lower.contains("모자이크") || lower.contains("얼굴") || lower.contains("blur") || lower.contains("워터마크") || lower.contains("watermark") {
            if hasImages { domains.insert(.imageEdit) }
            if hasPDFs { domains.insert(.pdf) }
            if hasVideos { domains.insert(.videoEdit) }
        }
        if lower.contains("자막") || lower.contains("srt") || lower.contains("ocr") || lower.contains("전사") || lower.contains("받아쓰") || lower.contains("transcrib") || lower.contains("글자") {
            domains.insert(.speechAndOCR)
            if hasVideos && (lower.contains("번인") || lower.contains("입혀") || lower.contains("입히") || lower.contains("burn") || lower.contains("넣")) {
                domains.insert(.videoEdit)
            }
        }
        if hasVideos && (lower.contains("gif") || lower.contains("배속") || lower.contains("속도") || lower.contains("자르")
            || lower.contains("트림") || lower.contains("trim") || lower.contains("구간") || lower.contains("음소거")
            || lower.contains("mute") || lower.contains("소리 빼") || lower.contains("리프레임") || lower.contains("reframe")
            || lower.contains("9:16") || lower.contains("세로") || lower.contains("mb") || lower.contains("압축")
            || lower.contains("합쳐") || lower.contains("병합") || lower.contains("merge") || lower.contains("분할")
            || lower.contains("역재생") || lower.contains("reverse") || lower.contains("부메랑") || lower.contains("boomerang")
            || lower.contains("bgm") || lower.contains("배경음악") || lower.contains("pip") || lower.contains("화면 분할")) {
            domains.insert(.videoEdit)
        }
        if (hasAudio || hasVideos) && (lower.contains("벨소리") || lower.contains("ringtone") || lower.contains("m4r")
            || lower.contains("무음") || lower.contains("silence") || lower.contains("정규화") || lower.contains("normalize")
            || lower.contains("볼륨") || lower.contains("volume") || lower.contains("파형") || lower.contains("waveform")
            || lower.contains("크로스페이드") || lower.contains("crossfade") || lower.contains("오디오 추출") || lower.contains("mp3")) {
            domains.insert(.audioEdit)
        }
        if lower.contains("썸네일") || lower.contains("thumbnail") || lower.contains("하이라이트") || lower.contains("highlight") || lower.contains("스토리보드") || lower.contains("storyboard") || lower.contains("프레임") {
            if hasVideos { domains.insert(.videoVisuals) }
        }
        if lower.contains("콜라주") || lower.contains("collage") || lower.contains("슬라이드쇼") || lower.contains("slideshow") || lower.contains("이어붙") || lower.contains("stitch") || (hasImages && lower.contains("pdf")) {
            domains.insert(.imageCompose)
        }
        if hasTextDocuments && (lower.contains("통계") || lower.contains("평균") || lower.contains("합계") || lower.contains("집계") || lower.contains("분석") || lower.contains("치환") || lower.contains("바꿔") || lower.contains("싱크") || lower.contains("밀어") || lower.contains("당겨") || lower.contains("stats") || lower.contains("sum") || lower.contains("average") || lower.contains("group by") || lower.contains("replace") || lower.contains("sync") || lower.contains("shift")) {
            domains.insert(.textData)
        }
        if lower.contains("분석") || lower.contains("비교") || lower.contains("체크섬") || lower.contains("sha") || lower.contains("inspect") || lower.contains("호환") || lower.contains("변환") || lower.contains("convert") || lower.contains("태그") || lower.contains("tag") || lower.contains("분류") || lower.contains("이중 자막") || lower.contains("bilingual") {
            domains.insert(.inspectAndConvert)
            if hasVideos || hasAudio { domains.insert(.speechAndOCR) }
            if hasTextDocuments { domains.insert(.textData) }
        }

        if domains.isEmpty {
            if hasVideos { domains.insert(.videoEdit) }
            if hasImages { domains.insert(.imageEdit) }
            if hasAudio { domains.insert(.audioEdit) }
            if hasPDFs { domains.insert(.pdf) }
            if hasTextDocuments { domains.insert(.textData) }
            if hasZIPs { domains.insert(.archiveAndFiles) }
            if fileCount == 0 { domains.insert(.textOutput) }
        }
        return domains
    }

    /// Builds a focused, token-budgeted tool list (capped to `maxTools`) for Stage 2 execution
    /// so Apple's on-device 4,096-token context window never overflows.
    private nonisolated static func selectTools(
        for domains: Set<StudioToolDomain>,
        prompt: String,
        context: StudioAgentContext,
        fileCount: Int,
        hasVideos: Bool,
        hasImages: Bool,
        hasAudio: Bool,
        hasPDFs: Bool,
        hasTextDocuments: Bool,
        hasZIPs: Bool = false,
        maxTools: Int = 8
    ) -> [any Tool] {
        var tools: [any Tool] = []
        var seenNames = Set<String>()
        let lower = prompt.lowercased()

        func appendTool(_ tool: any Tool) {
            guard tools.count < maxTools, !seenNames.contains(tool.name) else { return }
            seenNames.insert(tool.name)
            tools.append(tool)
        }

        // 1. Primary file-attached domain tools
        if domains.contains(.videoEdit) && hasVideos {
            appendTool(StudioVideoEditTool(context: context))
        }
        if domains.contains(.videoVisuals) && hasVideos {
            appendTool(StudioVideoVisualTool(context: context))
        }
        if domains.contains(.imageEdit) && hasImages {
            appendTool(StudioImageEditTool(context: context))
        }
        if domains.contains(.imageCompose) && (hasImages || hasPDFs) {
            appendTool(StudioImageComposeTool(context: context))
        }
        if domains.contains(.audioEdit) && (hasAudio || hasVideos) {
            appendTool(StudioAudioEditTool(context: context))
        }
        if domains.contains(.pdf) && hasPDFs {
            appendTool(StudioPDFDocumentTool(context: context))
        }
        if domains.contains(.textData) && hasTextDocuments {
            appendTool(StudioTextFileReadTool(context: context))
        }
        if domains.contains(.speechAndOCR) && (hasImages || hasVideos || hasAudio) {
            appendTool(StudioSpeechAndOCRTool(context: context))
        }
        if domains.contains(.customFFmpeg) && fileCount > 0 && (hasVideos || hasAudio || hasImages) {
            appendTool(StudioCustomFFmpegTool(context: context))
        }

        // 2. Targeted visual design & creative document tools (pick only matching tools to stay lean)
        if domains.contains(.visualDesign) {
            let beforeVisual = tools.count
            if lower.contains("qr") || lower.contains("바코드") || lower.contains("barcode") || lower.contains("와이파이") || lower.contains("wifi") || lower.contains("링크") {
                appendTool(StudioQRCodeTool(context: context))
            }
            if lower.contains("차트") || lower.contains("chart") || lower.contains("그래프") || lower.contains("파이") || lower.contains("라인") || lower.contains("시각화") {
                appendTool(StudioDataChartTool(context: context))
            }
            if lower.contains("포스터") || lower.contains("poster") || lower.contains("인트로") || lower.contains("intro") || lower.contains("타이틀") || lower.contains("배너") {
                appendTool(StudioPosterCreatorTool(context: context))
            }
            if lower.contains("카드뉴스") || lower.contains("carousel") || lower.contains("캐러셀") {
                appendTool(StudioSocialCarouselTool(context: context))
            }
            if lower.contains("타임라인") || lower.contains("timeline") || lower.contains("로드맵") || lower.contains("roadmap") {
                appendTool(StudioTimelineTool(context: context))
            }
            if lower.contains("비교표") || lower.contains("matrix") || lower.contains("비교 매트릭스") {
                appendTool(StudioComparisonMatrixTool(context: context))
            }
            if lower.contains("명언") || lower.contains("quote") || lower.contains("인용") {
                appendTool(StudioQuoteCardTool(context: context))
            }
            if lower.contains("마인드맵") || lower.contains("mind map") || lower.contains("mindmap") {
                appendTool(StudioMindMapTool(context: context))
            }
            if lower.contains("나레이션") || lower.contains("음성 합성") || lower.contains("tts") || lower.contains("voiceover") || lower.contains("읽어") {
                appendTool(StudioVoiceoverTTSTool(context: context))
            }
            if lower.contains("image playground") || lower.contains("이미지 플레이그라운드") || lower.contains("일러스트") || lower.contains("illustration") || lower.contains("그려") || lower.contains("artwork") || lower.contains("애니메이션 스타일") || lower.contains("재창작") {
                appendTool(StudioImagePlaygroundTool(context: context))
            }
            if tools.count == beforeVisual {
                appendTool(StudioPosterCreatorTool(context: context))
                appendTool(StudioQRCodeTool(context: context))
                appendTool(StudioDataChartTool(context: context))
            }
        }

        if domains.contains(.creativeDocs) {
            let beforeCreative = tools.count
            if lower.contains("슬라이드") || lower.contains("slide") || lower.contains("발표") || lower.contains("deck") {
                appendTool(StudioSlideDeckTool(context: context))
            }
            if lower.contains("견적") || lower.contains("인보이스") || lower.contains("invoice") || lower.contains("영수증") {
                appendTool(StudioInvoiceTool(context: context))
            }
            if lower.contains("체크리스트") || lower.contains("checklist") || lower.contains("할 일") || lower.contains("플래너") || lower.contains("planner") || lower.contains("노트") || lower.contains("속지") {
                appendTool(StudioChecklistTool(context: context))
            }
            if lower.contains("플래시카드") || lower.contains("flashcard") || lower.contains("암기") || lower.contains("퀴즈") {
                appendTool(StudioFlashcardsTool(context: context))
            }
            if lower.contains("이력서") || lower.contains("resume") || lower.contains("프로필") || lower.contains("바이오") {
                appendTool(StudioResumeProfileTool(context: context))
            }
            if lower.contains("수료증") || lower.contains("상장") || lower.contains("인증서") || lower.contains("certificate") {
                appendTool(StudioCertificateTool(context: context))
            }
            if lower.contains("캘린더") || lower.contains("일정") || lower.contains("calendar") || lower.contains("ics") {
                appendTool(StudioCalendarEventTool(context: context))
                if fileCount > 0 { appendTool(StudioEntityExtractorTool(context: context)) }
            }
            if lower.contains("명함") || lower.contains("연락처") || lower.contains("contact") || lower.contains("vcard") || lower.contains("vcf") {
                appendTool(StudioContactCardTool(context: context))
                if fileCount > 0 { appendTool(StudioEntityExtractorTool(context: context)) }
            }
            if tools.count == beforeCreative {
                appendTool(StudioSlideDeckTool(context: context))
                appendTool(StudioChecklistTool(context: context))
            }
        }

        if domains.contains(.archiveAndFiles) && fileCount > 0 {
            appendTool(StudioArchiveTool(context: context))
            appendTool(StudioBatchRenameTool(context: context))
        }

        if domains.contains(.inspectAndConvert) && fileCount > 0 {
            appendTool(StudioMediaConvertTool(context: context))
            appendTool(StudioMediaInspectTool(context: context))
        }

        // 3. Always ensure text delivery, long-document Map-Reduce & universal fallbacks fit within the budget
        if fileCount >= 2 {
            appendTool(StudioWorkspaceFilesTool(context: context))
        }
        if domains.contains(.textOutput) && (hasPDFs || hasTextDocuments || hasAudio || hasVideos || hasImages) {
            appendTool(StudioLongDocumentAnalyzerTool(context: context))
        }
        if domains.contains(.textOutput) || fileCount == 0 || tools.count < maxTools - 2 {
            appendTool(StudioTextIntelligenceTool(context: context))
        }
        if fileCount > 0 {
            if hasZIPs { appendTool(StudioArchiveTool(context: context)) }
            if hasVideos || hasAudio || hasImages {
                appendTool(StudioCustomFFmpegTool(context: context))
            }
            if hasTextDocuments || lower.contains("javascript") || lower.contains("script") || lower.contains("filter") || lower.contains("pivot") || lower.contains("regex") || lower.contains("계산") || lower.contains("스크립트") || lower.contains("필터") || lower.contains("피벗") {
                appendTool(StudioCodeSandboxTool(context: context))
            }
            appendTool(StudioMediaConvertTool(context: context))
            appendTool(StudioMediaInspectTool(context: context))
            if hasImages { appendTool(StudioImageEditTool(context: context)) }
            if hasVideos { appendTool(StudioVideoEditTool(context: context)) }
            if hasAudio { appendTool(StudioAudioEditTool(context: context)) }
            if hasPDFs { appendTool(StudioPDFDocumentTool(context: context)) }
            if hasTextDocuments { appendTool(StudioTextFileReadTool(context: context)) }
        } else if lower.contains("javascript") || lower.contains("script") || lower.contains("compute") || lower.contains("calculate") || lower.contains("코드 실행") || lower.contains("스크립트") || lower.contains("샌드박스") {
            appendTool(StudioCodeSandboxTool(context: context))
        }

        return tools
    }

    /// Loads a compact downscaled `CGImage` from the first attached image file for
    /// native `FoundationModels` 27 multimodal `Attachment` grounding.
    private nonisolated static func loadDownscaledVisionAttachment(
        from files: [IntentFile]
    ) -> (image: CGImage, filename: String)? {
        guard let target = files.first(where: { StudioWorkspaceModel.isImageFile($0) }),
              let url = target.fileURL else {
            return nil
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 768,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return (cgImage, target.filename)
    }

    @available(iOS 27.0, macOS 27.0, *)
    private nonisolated static func extractLatestReasoningWhisper(from transcript: Transcript) -> String? {
        for entry in transcript.reversed() {
            if case .reasoning(let reasoning) = entry {
                if let snippet = extractReasoningSnippet(from: reasoning) {
                    return snippet
                }
            }
        }
        return nil
    }

    @available(iOS 27.0, macOS 27.0, *)
    fileprivate nonisolated static func extractReasoningSnippet(from reasoning: Transcript.Reasoning) -> String? {
        let text = reasoning.segments.compactMap { seg -> String? in
            if case .text(let t) = seg { return t.content }
            return nil
        }.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let firstLine = text.components(separatedBy: .newlines).first ?? text
        return String(firstLine.prefix(120))
    }

    /// Selects an adaptive OS 27 `ContextOptions.ReasoningLevel` so simple single-step
    /// conversions stay lightning-fast while multi-step Codex chains and deep analyses
    /// receive deeper on-device reasoning.
    @available(iOS 27.0, macOS 27.0, *)
    private nonisolated static func selectCodexReasoningLevel(
        prompt: String,
        fileCount: Int,
        domainCount: Int,
        plannedStepCount: Int
    ) -> ContextOptions.ReasoningLevel {
        let lower = prompt.lowercased()
        let deepKeywords = [
            "분석", "비교", "감사", "수식", "증명", "풀어", "스크립트", "코드", "챕터",
            "포렌식", "x-ray", "xray", "analyze", "compare", "audit", "solve", "derive",
            "formula", "equation", "script", "chapter", "forensic", "pipeline"
        ]
        if plannedStepCount >= 3 || domainCount >= 3 || fileCount >= 4 || deepKeywords.contains(where: { lower.contains($0) }) {
            return .deep
        }
        if plannedStepCount == 2 || domainCount == 2 || fileCount >= 2 {
            return .moderate
        }
        return .light
    }

    /// Compacts older verbose tool outputs in an OS 27 `Transcript` history while keeping
    /// instructions, user prompts, and the 2 most recent tool outputs verbatim so multi-step
    /// Codex tool chains stay well inside the on-device context window.
    @available(iOS 27.0, macOS 27.0, *)
    fileprivate nonisolated static func compactTranscriptEntries(
        _ entries: [Transcript.Entry],
        maxOlderToolOutputChars: Int = 420
    ) -> [Transcript.Entry] {
        let toolOutputIndices = entries.indices.filter { idx in
            if case .toolOutput = entries[idx] { return true }
            return false
        }
        guard toolOutputIndices.count > 2 else { return entries }
        let protectedIndices = Set(toolOutputIndices.suffix(2))

        return entries.enumerated().map { idx, entry in
            guard !protectedIndices.contains(idx),
                  case .toolOutput(let output) = entry else {
                return entry
            }
            let rawText = output.segments.compactMap { seg -> String? in
                if case .text(let t) = seg { return t.content }
                return nil
            }.joined(separator: "\n")
            guard rawText.count > maxOlderToolOutputChars else { return entry }
            let trimmed = String(rawText.prefix(maxOlderToolOutputChars)) + " …[compacted]"
            return .toolOutput(
                Transcript.ToolOutput(
                    id: output.id,
                    toolName: output.toolName,
                    segments: [.text(Transcript.TextSegment(content: trimmed))]
                )
            )
        }
    }

    /// Selects a single targeted creation tool for Stage-2 context-overflow continuation
    /// when a multi-step read->create workflow (e.g. PDF->Slides, Audio->Flashcards,
    /// Poster->Calendar .ics, Business Card->vCard) filled the initial session window.
    private nonisolated static func pickSingleContinuationTool(
        for prompt: String,
        context: StudioAgentContext
    ) -> (any Tool)? {
        let lower = prompt.lowercased()
        if lower.contains("슬라이드") || lower.contains("slide") || lower.contains("발표") || lower.contains("deck") {
            return StudioSlideDeckTool(context: context)
        }
        if lower.contains("플래시카드") || lower.contains("flashcard") || lower.contains("암기") {
            return StudioFlashcardsTool(context: context)
        }
        if lower.contains("체크리스트") || lower.contains("checklist") || lower.contains("할 일") {
            return StudioChecklistTool(context: context)
        }
        if lower.contains("마인드맵") || lower.contains("mind map") || lower.contains("mindmap") {
            return StudioMindMapTool(context: context)
        }
        if lower.contains("타임라인") || lower.contains("timeline") || lower.contains("로드맵") || lower.contains("roadmap") {
            return StudioTimelineTool(context: context)
        }
        if lower.contains("캘린더") || lower.contains("일정") || lower.contains("calendar") || lower.contains(".ics") {
            return StudioCalendarEventTool(context: context)
        }
        if lower.contains("명함") || lower.contains("연락처") || lower.contains("vcard") || lower.contains(".vcf") || lower.contains("contact") {
            return StudioContactCardTool(context: context)
        }
        if lower.contains("견적") || lower.contains("인보이스") || lower.contains("invoice") {
            return StudioInvoiceTool(context: context)
        }
        if lower.contains("카드뉴스") || lower.contains("carousel") || lower.contains("캐러셀") {
            return StudioSocialCarouselTool(context: context)
        }
        if lower.contains("명언") || lower.contains("quote") {
            return StudioQuoteCardTool(context: context)
        }
        if lower.contains("비교표") || lower.contains("matrix") {
            return StudioComparisonMatrixTool(context: context)
        }
        if lower.contains("차트") || lower.contains("chart") || lower.contains("그래프") {
            return StudioDataChartTool(context: context)
        }
        if lower.contains("이력서") || lower.contains("resume") || lower.contains("프로필") {
            return StudioResumeProfileTool(context: context)
        }
        if lower.contains("image playground") || lower.contains("일러스트") || lower.contains("illustration") || lower.contains("그려") || lower.contains("artwork") {
            return StudioImagePlaygroundTool(context: context)
        }
        return nil
    }

    /// Uses Apple FoundationModels' exact `tokenCount(for:)` API (OS 26.4+) to keep
    /// instructions + tools + prompt comfortably inside the model's context window
    /// while leaving generous headroom for multi-step tool outputs and replies.
    @available(iOS 26.4, macOS 26.4, *)
    private nonisolated static func trimToolsToFitContextBudget(
        tools: [any Tool],
        instructions: String,
        prompt: String,
        contextSize: Int
    ) async -> [any Tool] {
        guard tools.count > 2 else { return tools }
        let model = SystemLanguageModel.default
        let maxInputBudget = max(1_800, Int(Double(contextSize) * 0.68))
        let baseInstructions = (try? await model.tokenCount(for: Instructions(instructions))) ?? 420
        let promptTokens = (try? await model.tokenCount(for: prompt)) ?? 120
        var candidate = tools
        while candidate.count > 2 {
            let toolTokens = (try? await model.tokenCount(for: candidate)) ?? (candidate.count * 240)
            if baseInstructions + promptTokens + toolTokens <= maxInputBudget {
                break
            }
            candidate.removeLast()
        }
        return candidate
    }
    #endif
}

// MARK: - OS 27 Codex DynamicProfile (ToolCallingMode + Adaptive Reasoning + Live Telemetry)

#if canImport(FoundationModels)
@available(iOS 27.0, macOS 27.0, *)
private nonisolated struct StudioToolCallCountKey: SessionPropertyKey {
    static let defaultValue: Int = 0
}

@available(iOS 27.0, macOS 27.0, *)
private extension SessionPropertyValues {
    nonisolated var studioToolCallCount: Int {
        get { self[StudioToolCallCountKey.self] }
        set { self[StudioToolCallCountKey.self] = newValue }
    }
}

/// Declarative OS 27 `LanguageModelSession.DynamicProfile` powering MyConverter Studio's
/// Codex-style autonomous loop:
/// 1. Enforces `ToolCallingMode.required` on turn 0 whenever files/actions demand tool execution
///    (eliminating hallucinated "done" replies without calling a tool).
/// 2. Transitions to `ToolCallingMode.allowed` after the first tool completes so the agent can
///    autonomously chain multi-step pipelines or finish with a crisp summary.
/// 3. Transitions to `ToolCallingMode.disallowed` at `maxToolCalls` to guarantee clean termination.
/// 4. Streams live `Transcript.Reasoning` and `Transcript.ToolCall` whispers into the Progress View,
///    compacts older verbose tool outputs via `historyTransform`, and preserves partial transcripts.
@available(iOS 27.0, macOS 27.0, *)
private nonisolated struct StudioCodexDynamicProfile: LanguageModelSession.DynamicProfile {
    let instructionsText: String
    let tools: [any Tool]
    let requireInitialToolCall: Bool
    let maxToolCalls: Int
    let reasoningLevel: ContextOptions.ReasoningLevel
    let onReasoningWhisper: @Sendable (String) -> Void

    private let toolCallCount = SessionProperty(\.studioToolCallCount)

    private var activeToolCallingMode: GenerationOptions.ToolCallingMode {
        let count = toolCallCount.wrappedValue
        if count >= maxToolCalls {
            return .disallowed
        }
        if count == 0 && requireInitialToolCall {
            return .required
        }
        return .allowed
    }

    var body: some LanguageModelSession.DynamicProfile {
        Profile {
            Instructions(instructionsText)
            tools
        }
        .samplingMode(.greedy)
        .reasoningLevel(reasoningLevel)
        .toolCallingMode(activeToolCallingMode)
        .transcriptErrorHandlingPolicy(.preserveTranscript)
        .historyTransform { entries in
            StudioAgentRunner.compactTranscriptEntries(entries, maxOlderToolOutputChars: 420)
        }
        .onReasoning { reasoning in
            if let snippet = StudioAgentRunner.extractReasoningSnippet(from: reasoning) {
                onReasoningWhisper(snippet)
            }
        }
        .onToolCall { toolCall in
            let count = toolCallCount.wrappedValue
            let modeLabel = count == 0 && requireInitialToolCall
                ? "Tool Required"
                : "Step \(count + 1)"
            onReasoningWhisper("\(modeLabel) · \(toolCall.toolName)")
        }
        .onToolOutput { _, _ in
            toolCallCount.wrappedValue += 1
        }
    }
}
#endif

// MARK: - FoundationModels Cohesive Domain Tools

#if canImport(FoundationModels)

// 1. Image Editing Tool
private nonisolated struct StudioImageEditTool: Tool {
    let name = "editImages"
    let description = "Edit or analyze attached images: separate multiple foreground subjects in a photo into individual cropped transparent PNG cutouts using Vision Instance Mask (separateSubjects), auto-trim uniform white/black/transparent outer margins on screenshots, logos, or scans (trimMargins), inspect photo quality, aesthetics score (0-100), face capture quality, and horizon tilt with Vision AI (analyzePhotoQuality), upscale 2x/4x & denoise low-res photos with Metal CoreImage (upscaleEnhance), cluster near-duplicate/burst photos with Vision FeaturePrint & keep the sharpest best shot from each group (findSimilarPhotos), rank & pick the top N best photos using Vision Aesthetics and Face Capture Quality (pickBestPhotos), auto-detect & straighten tilted horizons with zero black corners using Vision (straightenHorizon), remove background (transparent PNG cutout), blur only the background while keeping the subject sharp for portrait bokeh depth (blurBackground), extract a handwritten signature or paper sketch as a crisp transparent PNG (extractSignature), convert a photo into a black-and-white pencil sketch or coloring-book line art PNG (coloringPage), apply editorial duotone artwork color grading (duotone: sunset/ocean/emerald/midnight/rose), convert a photo into retro 8-bit pixel art PNG (pixelArt), apply a 35mm vintage analog film look with warm tones, vignette, and film grain (vintageFilm), convert a photo into a pop-art comic-book illustration PNG (comicArt), apply a tilt-shift miniature toy-camera depth-of-field blur keeping the center band razor sharp (tiltShift), create a white-bordered die-cut messaging sticker PNG (createSticker), replace background with a solid color (white/ID-blue/black/#HEX), arrange a printable 4x6-inch 6-up ID/passport photo sheet (idPhotoSheet), auto-scan & perspective-straighten a receipt/document/whiteboard photo with Vision (scanDocument), redact/black-out sensitive text like emails, phone numbers, IDs, or specific keywords (redactText), adjust brightness/contrast/saturation (adjustColor), design a YouTube/Reels cover thumbnail with bold title & dark gradient scrim (createTitleThumbnail), add a uniform gallery mat border frame (addBorderFrame), crop into a circular transparent profile avatar PNG (createCircularAvatar), clip rounded corners with alpha transparency (roundedCorners), wrap screenshot in a gradient presentation mockup frame (createMockupFrame), frame as a Polaroid gallery print with optional caption (polaroidFrame), encode image as a Base64 Data URI (base64DataURI), generate a multi-size App Icon & Favicon PNG set ZIP (1024..16px), split an image into Instagram carousel/grid tiles (splitGrid: e.g. 3x1 panorama carousel or 3x3 profile grid), classify image scene/objects with Vision (use before writing captions, hashtags, or alt-text), blur/mosaic faces for privacy, extract dominant HEX color palette swatch card, apply filters (mono/vivid/warm/sepia/autoEnhance/blur/sharpen), smart crop around subject, aspect-fit pad without cropping (white/black/blur frame), rotate or flip, resize/optimize, strip EXIF/GPS metadata, add corner text watermark (watermark), stamp an attached PNG brand logo onto a photo corner (overlayLogo), or tile a diagonal proof watermark across the entire image (tiledWatermark)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Image editing or analysis operation to perform.", .anyOf([
            "separateSubjects", "studioBackdrop", "colorPop", "cinematicDepthFocus", "depthCoverPoster", "productStudioShot", "socialCropPack", "cleanDocumentScan", "extractCalendarEvent", "interactiveStudySheet", "interactiveBriefing", "expenseLedgerCSV", "interactiveDataDashboard", "travelPhotoJournal", "brandColorSystem", "uiDesignAudit", "spatialParallaxCard", "spatial3DUSDZ", "geoRouteGPX", "knowledgeGraph", "audioBriefing", "twoHostPodcast", "vectorizeSVG", "extractColorLUT", "applyColorLUT", "publishEPUB", "kanbanBoard", "depthParallaxVideo", "beforeAfterWipeVideo", "researchMatrix", "dynamicWallpaper", "bodyPoseHUD", "colorSwatchASE", "developCameraRAW", "createWalletPass", "longExposureStack", "invisibleProvenanceSeal", "publishComicCBZ", "encryptVault", "sculptSTLRelief", "iccColorProfileLab", "presentationPPTXStudio", "trimMargins", "analyzePhotoQuality", "upscaleEnhance", "proAutoEnhance", "extractAnimatedFrames", "stampDateOverlay", "findSimilarPhotos", "pickBestPhotos", "straightenHorizon", "removeBackground", "blurBackground", "extractSignature", "coloringPage", "duotone", "pixelArt", "vintageFilm", "comicArt", "tiltShift", "createSticker", "replaceBackgroundColor", "idPhotoSheet", "scanDocument", "redactText", "privacySafePhoto", "adjustColor", "createTitleThumbnail", "addBorderFrame", "createCircularAvatar", "roundedCorners", "createMockupFrame", "polaroidFrame", "base64DataURI", "createIconSet", "splitGrid", "classifyScene", "blurFaces", "extractColorPalette", "applyFilter", "smartCrop", "padToAspectRatio",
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

        @Guide(description: "For pickBestPhotos: number of top-ranked photos to select (default 3).")
        var topCount: Int?
    }

    func call(arguments: Arguments) async throws -> String {
        let action: StudioResolvedAction
        switch arguments.operation {
        case "separateSubjects":
            action = .separateImageSubjects
        case "studioBackdrop":
            action = .applyStudioPortraitBackdrop(style: arguments.mockupTheme ?? arguments.backgroundColorHex ?? "studioGray")
        case "colorPop":
            action = .applySelectiveColorPop
        case "cinematicDepthFocus":
            action = .applyCinematicDepthFocus(blurRadius: 18.0)
        case "depthCoverPoster":
            action = .generateDepthCoverPoster(headline: arguments.watermarkText, subtitle: arguments.polaroidCaption)
        case "productStudioShot":
            action = .generateProductStudioPackshot(style: arguments.mockupTheme ?? "clean")
        case "socialCropPack":
            action = .generateSocialCropPack
        case "cleanDocumentScan":
            action = .enhanceCleanDocumentScan(monochrome: arguments.filterStyle == "mono")
        case "extractCalendarEvent":
            action = .extractCalendarEventFromContent
        case "interactiveStudySheet":
            action = .generateInteractiveStudySheetHTML
        case "interactiveBriefing":
            action = .generateInteractiveBriefingHTML
        case "expenseLedgerCSV":
            action = .extractExpenseLedgerCSV
        case "interactiveDataDashboard":
            action = .generateInteractiveDataDashboardHTML
        case "travelPhotoJournal":
            action = .generateTravelPhotoJournalHTML
        case "brandColorSystem":
            action = .generateBrandColorSystemHTML
        case "uiDesignAudit":
            action = .generateUIDesignAuditHTML
        case "spatialParallaxCard":
            action = .generateSpatialParallaxCardHTML
        case "spatial3DUSDZ":
            action = .generateSpatial3DUSDZ
        case "geoRouteGPX":
            action = .generateGeospatialRouteGPX
        case "knowledgeGraph":
            action = .generateInteractiveKnowledgeGraphHTML
        case "audioBriefing":
            action = .generateSpokenAudioBriefing
        case "twoHostPodcast":
            action = .generateTwoHostAIPodcast
        case "vectorizeSVG":
            action = .vectorizeImageToSVG(colorLayers: 5)
        case "extractColorLUT":
            action = .extractCinematicLUT
        case "applyColorLUT":
            action = .applyColorLUT(intensity: 0.90)
        case "publishEPUB":
            action = .publishEBookEPUB
        case "kanbanBoard":
            action = .generateInteractiveKanbanHTML
        case "depthParallaxVideo":
            action = .createDepthParallaxVideo(motionStyle: arguments.mockupTheme ?? "orbit")
        case "beforeAfterWipeVideo":
            action = .createDepthParallaxVideo(motionStyle: "beforeAfterWipe")
        case "researchMatrix":
            action = .synthesizeMultiDocumentResearchMatrix
        case "dynamicWallpaper":
            action = .createDynamicAppearanceWallpaperHEIC
        case "bodyPoseHUD":
            action = .analyzeBodyPoseBiomechanics(style: arguments.mockupTheme ?? "neon")
        case "colorSwatchASE":
            action = .extractColorSwatchASE(swatchCount: max(4, min(arguments.topCount ?? 8, 16)))
        case "developCameraRAW":
            let preset = arguments.filterStyle ?? arguments.mockupTheme ?? "natural"
            let ev = min(max((arguments.brightness ?? 0) * 4.0, -3.0), 3.0)
            action = .developCameraRAW(preset: preset, exposureEV: ev, outputFormat: "heic")
        case "createWalletPass":
            action = .createWalletPassPKPass(styleHint: arguments.mockupTheme, titleHint: arguments.polaroidCaption, promptContext: arguments.polaroidCaption)
        case "longExposureStack":
            let mode = arguments.mockupTheme ?? arguments.filterStyle ?? "silky"
            action = .createComputationalLongExposure(mode: mode, frameCount: max(4, min(arguments.topCount ?? 16, 28)), stabilize: true)
        case "invisibleProvenanceSeal":
            let mode = (arguments.filterStyle?.lowercased().contains("verif") == true) ? "verify" : "embed"
            action = .applyOrInspectInvisibleImageSeal(mode: mode, message: arguments.polaroidCaption, author: arguments.mockupTheme)
        case "publishComicCBZ":
            let isRTL = arguments.filterStyle?.lowercased().contains("rtl") == true || arguments.mockupTheme?.lowercased().contains("manga") == true
            action = .createOrInspectComicCBZ(titleHint: arguments.polaroidCaption, isMangaRTL: isRTL)
        case "encryptVault":
            action = .encryptOrDecryptVault(mode: "auto", passphrase: arguments.polaroidCaption, hint: arguments.mockupTheme)
        case "sculptSTLRelief":
            let mode = (arguments.filterStyle?.lowercased().contains("litho") == true) ? "lithophane" : "relief"
            action = .sculptImageTo3DSTL(mode: mode, widthMM: 80.0, maxDepthMM: 4.2, isolateSubject: arguments.cropToSubject ?? false)
        case "iccColorProfileLab":
            let mode = (arguments.filterStyle?.lowercased().contains("convert") == true) ? "convert" : "extract"
            action = .inspectOrConvertICCProfile(mode: mode, targetProfileName: arguments.mockupTheme ?? "displayP3")
        case "presentationPPTXStudio":
            action = .createOrConvertPresentationPPTX(targetFormat: "pptx", theme: arguments.mockupTheme ?? "midnight", slideCount: max(3, min(arguments.topCount ?? 6, 12)), titleHint: arguments.polaroidCaption, promptTopic: arguments.polaroidCaption)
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
        case "privacySafePhoto":
            action = .createPrivacySafeImages(mosaicFaces: arguments.mosaicStyle ?? true)
        case "proAutoEnhance":
            action = .proAutoEnhanceImages
        case "extractAnimatedFrames":
            action = .extractAnimatedImageFrames(maxFrames: 12)
        case "stampDateOverlay":
            action = .stampPhotoDateOverlay(customDateText: arguments.watermarkText)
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
        case "findSimilarPhotos":
            action = .findSimilarPhotos(maxDistance: 0.65)
        case "upscaleEnhance":
            let factor = Double(arguments.topCount ?? 2)
            action = .upscaleImages(scaleFactor: max(1.5, min(factor, 4.0)), denoise: true)
        case "trimMargins":
            action = .trimImageMargins
        case "analyzePhotoQuality":
            action = .analyzePhotoQuality
        case "pickBestPhotos":
            action = .pickBestPhotos(topCount: arguments.topCount ?? 3)
        case "straightenHorizon":
            action = .straightenHorizon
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
    let description = "Edit attached video(s): automatically detect & cut silent dead-air pauses for tight jump-cut editing (removeSilence), compress under a target MB size, trim time range, split into 2-6 equal-length clips (splitEqualClips), change playback speed, loop seamlessly 2-10 times, reverse video playback backwards (reverseVideo), create a forward-and-reverse Boomerang loop video (createBoomerang), apply GPU color/visual filters (applyFilter: mono/vivid/warm/sepia/autoEnhance/blur/sharpen), add cinematic GPU video+audio fade-in/fade-out (fadeInOut), add a GPU text overlay/title/watermark (top/center/bottom), burn time-synced .srt/.vtt subtitles directly onto the video on GPU (burnSubtitles — attach an SRT/VTT file or chain right after generateSubtitlesSRT / translated SRT), overlay an attached PNG/image logo watermark in a corner (overlayLogo), mute audio, rotate 90/180/270 degrees, flip/mirror horizontally (flipHorizontal), reframe aspect ratio with blur/black/white background (reframeAspectRatio), center-crop video to fill 9:16/1:1/4:5/16:9 with zero borders (cropAspectRatio), losslessly remux container, create animated GIF, merge multiple clips sequentially (mergeClips), combine 2 videos side-by-side in split-screen (splitScreenCompare), overlay a 2nd video as Picture-in-Picture (pictureInPicture), replace video audio with attached audio track (muxWithAudio), or layer attached background music while keeping original video audio (mixBackgroundMusic)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Video editing operation.", .anyOf([
            "removeSilence", "compressToTargetMB", "trim", "splitEqualClips", "changeSpeed", "loopVideo", "reverseVideo", "createBoomerang", "applyFilter", "fadeInOut", "addTextOverlay", "burnSubtitles", "overlayLogo", "mute",
            "rotate", "flipHorizontal", "reframeAspectRatio", "cropAspectRatio", "remux", "createGIF", "mergeClips", "splitScreenCompare", "pictureInPicture", "muxWithAudio", "mixBackgroundMusic", "geoRouteGPX", "extractColorLUT", "beatVisualizer", "bodyPoseHUD", "generateHapticsAHAP", "longExposureSilky", "lightTrailsNeon", "chronoActionSequence"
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
        case "removeSilence":
            action = .removeVideoSilence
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
        case "geoRouteGPX":
            action = .generateGeospatialRouteGPX
        case "extractColorLUT":
            action = .extractCinematicLUT
        case "beatVisualizer":
            action = .createBeatSyncedVisualizerVideo
        case "bodyPoseHUD":
            action = .analyzeBodyPoseBiomechanics(style: arguments.filterStyle ?? "neon")
        case "generateHapticsAHAP":
            action = .generateHapticPatternAHAP(preset: "balanced")
        case "longExposureSilky":
            action = .createComputationalLongExposure(mode: "silky", frameCount: 18, stabilize: true)
        case "lightTrailsNeon":
            action = .createComputationalLongExposure(mode: "lightTrails", frameCount: 18, stabilize: true)
        case "chronoActionSequence":
            action = .createComputationalLongExposure(mode: "chrono", frameCount: 8, stabilize: true)
        default:
            action = .smartConvert
        }
        return try await context.executeAction(action)
    }
}

// 4. Video Visuals Tool (Best Thumbnail & Frame Extraction)
private nonisolated struct StudioVideoVisualTool: Tool {
    let name = "extractVideoVisuals"
    let description = "Detect visual scene cuts or lecture slide transitions with Vision FeaturePrint and export timestamped chapter keyframes (detectScenes), extract the sharpest AI-scored best thumbnail, automatically extract the highest-scoring AI highlight video clip centered around the best visual moment (extractHighlightClip), design a YouTube/Reels cover thumbnail with bold title overlay (createTitleThumbnail), capture a frame at a specific timestamp in seconds, extract multiple evenly spaced frames, or build a single storyboard contact-sheet grid from a video."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Visual extraction operation.", .anyOf([
            "detectScenes", "interactiveStoryboard", "smartThumbnailPack", "pickBestThumbnail", "extractHighlightClip", "createTitleThumbnail", "captureFrameAtTimestamp", "extractMultipleFrames", "createStoryboard"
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
        case "detectScenes":
            action = .detectVideoScenes(sensitivity: 0.65, exportKeyframes: true)
        case "interactiveStoryboard":
            action = .generateInteractiveVideoStoryboardHTML
        case "smartThumbnailPack":
            action = .generateSmartVideoThumbnailPack(count: max(1, min(arguments.frameCount ?? 3, 4)))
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
    let description = "Analyze audio loudness (estimated LUFS), True Peak dBFS, crest factor, clipping, and 3-band vDSP FFT frequency spectrum balance for YouTube/podcast mastering (analyzeAudioSpectrum), enhance spoken voice clarity by filtering low-frequency rumble, boosting vocal presence, and normalizing loudness on-device (enhanceVoice), classify on-device sound events (speech, music, applause, laughter, instruments, nature, traffic, etc. with timestamps) in audio or video using Apple SoundAnalysis (classifyAudioSounds), extract audio from video or convert audio format (MP3/M4A/FLAC/WAV/Opus), create an iPhone ringtone (.m4r, max 30s with fade), adjust audio playback speed (0.5x to 2.0x), loop an audio clip seamlessly 2-10 times (loopAudio), split a long audio/podcast into 2-6 equal-length parts (splitEqualClips), auto-normalize and boost quiet audio loudness cleanly (normalizeLoudness), auto-trim leading and trailing silence (trimSilence), merge multiple audio clips end-to-end (mergeAudio) or with smooth DJ crossfade transitions (crossfadeMergeAudio), trim an audio clip, adjust volume or add fade-in/fade-out, render a standalone high-res audio waveform image PNG (renderWaveformPNG), turn an audio file into a 1080p waveform poster MP4 video (createWaveformVideo), or apply podcast voice optimization."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Audio operation.", .anyOf([
            "analyzeAudioSpectrum", "enhanceVoice", "classifyAudioSounds", "extractSoundHighlight", "extractAudio", "createRingtoneM4R", "changeAudioSpeed", "loopAudio", "splitEqualClips", "normalizeLoudness", "trimSilence", "mergeAudio", "crossfadeMergeAudio", "trimAudio", "adjustVolumeOrFade", "renderWaveformPNG", "createWaveformVideo", "createAudiogramQuoteVideo", "createBeatVisualizerVideo", "transcribeAudioToMIDI", "renderMIDIToAudio", "separateAudioStems", "renderSpatial3DAudio", "generateHapticsAHAP", "createSyncedLyricVideo", "convertToLRC", "masterOrStyleAudio", "generateMusicXML", "forensicSpectrogram", "chordProLeadSheet", "rssPodcastFeed", "podcastShowNotes", "twoHostPodcast", "kanbanBoard", "podcastPreset"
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
        case "analyzeAudioSpectrum":
            action = .analyzeAudioSpectrum
        case "enhanceVoice":
            action = .enhanceVoiceClarity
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
        case "createAudiogramQuoteVideo":
            action = .createAudiogramQuoteVideo
        case "createBeatVisualizerVideo":
            action = .createBeatSyncedVisualizerVideo
        case "transcribeAudioToMIDI":
            action = .transcribeAudioToMIDI
        case "renderMIDIToAudio":
            action = .renderMIDIToAudio(timbre: arguments.videoTitle ?? "piano")
        case "separateAudioStems":
            action = .separateAudioStems(mode: arguments.videoTitle ?? "both")
        case "renderSpatial3DAudio":
            action = .renderSpatial3DAudio(preset: arguments.videoTitle ?? "orbit8d")
        case "generateHapticsAHAP":
            action = .generateHapticPatternAHAP(preset: arguments.videoTitle ?? "balanced")
        case "createSyncedLyricVideo":
            action = .createSyncedLyricVideo(aspect: arguments.videoTitle ?? "portrait")
        case "convertToLRC":
            action = .convertToLRCLyrics
        case "masterOrStyleAudio":
            action = .masterOrStyleAudio(preset: arguments.videoTitle ?? "master", targetLUFS: -14.0)
        case "generateMusicXML":
            let semi = max(-12, min(12, arguments.loopCount ?? 0))
            action = .generateMusicXMLScore(titleHint: arguments.videoTitle, transposeSemitones: semi)
        case "forensicSpectrogram":
            let cmap = arguments.videoTitle ?? "magma"
            action = .analyzeAudioSpectrogram(colorMap: cmap, scale: "log")
        case "chordProLeadSheet":
            let semi = max(-6, min(6, arguments.loopCount ?? 0))
            action = .generateOrConvertChordPro(targetFormat: "cho", transposeSemitones: semi, titleHint: arguments.videoTitle, promptTopic: arguments.videoTitle)
        case "rssPodcastFeed":
            action = .buildOrParseRSSFeed(targetFormat: "rss", titleHint: arguments.videoTitle, authorHint: nil, promptTopic: arguments.videoTitle)
        case "podcastShowNotes":
            action = .generateInteractivePodcastShowNotesHTML
        case "twoHostPodcast":
            action = .generateTwoHostAIPodcast
        case "kanbanBoard":
            action = .generateInteractiveKanbanHTML
        case "classifyAudioSounds":
            action = .classifyAudioSounds
        case "extractSoundHighlight":
            action = .extractSoundEventHighlightClip(targetSoundHint: arguments.videoTitle)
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
    let description = "Extract visible text from an image or video frame using Vision OCR (ocrText), parse a document photo/screenshot/scanned PDF into structured Markdown preserving titles, lists, and tables with Vision RecognizeDocumentsRequest (convertToMarkdown), extract receipts, invoices, forms, or tickets into clean structured JSON using Vision 26 + Apple Intelligence (extractStructuredJSON), extract a structured table directly into a CSV spreadsheet (extractTableToCSV), scan QR codes or barcodes from images (scanBarcodes), transcribe spoken speech from audio/video to text (transcribeSpeech), generate YouTube/podcast-ready timestamped chapter markers & executive brief Markdown from audio/video/SRT (generateMediaChapters), generate timestamped SRT subtitles (generateSubtitlesSRT), or generate dual-language bilingual SRT subtitles using SpeechAnalyzer + Apple Translation (createBilingualSubtitles)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Extraction operation.", .anyOf([
            "ocrText", "convertToMarkdown", "extractStructuredJSON", "extractTableToCSV", "scanBarcodes", "transcribeSpeech", "generateMediaChapters", "generateSubtitlesSRT", "createBilingualSubtitles"
        ]))
        var operation: String

        @Guide(description: "Optional BCP-47 language code for transcription or target translation language (e.g. ko, en, ja, zh-Hans, es, fr, de).")
        var languageCode: String?

        @Guide(description: "For ocrText on a video: optional timestamp in seconds.")
        var timestampSeconds: Double?
    }

    func call(arguments: Arguments) async throws -> String {
        let action: StudioResolvedAction
        switch arguments.operation {
        case "ocrText":
            action = .extractTextOCR(timestampSeconds: arguments.timestampSeconds)
        case "convertToMarkdown":
            action = .convertDocumentToMarkdown
        case "extractStructuredJSON":
            action = .extractStructuredDocumentJSON
        case "extractTableToCSV":
            action = .extractTableToCSV
        case "scanBarcodes":
            action = .scanBarcodes
        case "generateMediaChapters":
            action = .generateMediaChaptersAndBrief
        case "generateSubtitlesSRT":
            action = .generateSubtitlesSRT(languageCode: arguments.languageCode)
        case "createBilingualSubtitles":
            action = .translateFileWithAppleTranslation(
                targetLanguage: arguments.languageCode ?? "ko",
                bilingualSubtitles: true
            )
        default:
            action = .transcribeSpeech(languageCode: arguments.languageCode)
        }
        return try await context.executeAction(action)
    }
}

// 7. PDF Document Tool
private nonisolated struct StudioPDFDocumentTool: Tool {
    let name = "processPDF"
    let description = "Process attached PDF document(s): parse layout, headings, lists, and tables into clean structured Markdown using Vision RecognizeDocumentsRequest (convertToMarkdown), translate the full PDF on-device using Apple Translation batch engine (translateDocument: pass target language in watermarkText e.g. 'en', 'ko', 'ja'), convert a scanned PDF into a fully text-searchable & selectable OCR PDF using Apple Vision (makeSearchablePDF), inspect page count, metadata, and embedded table of contents/bookmarks (inspectStructure), highlight all occurrences of specific keywords in yellow across every page (highlightKeywords), render every PDF page to PNG/JPEG images, merge 2+ PDFs, extract a page range, split every page into separate PDFs, reverse page order, rotate all pages 90/180/270 degrees, delete a specific page, stamp a diagonal text watermark on every page, stamp custom top header and/or bottom footer text across every page (addHeaderFooter), prepend a styled gradient vector cover page to the front of the PDF (prependCoverPage: pass cover title in headerText and optional subtitle in footerText), stamp an attached handwritten signature PNG onto a PDF page (signPDF), stamp page numbers ('1 / N') on every page (addPageNumbers), combine 2 pages per landscape sheet for compact handout printing (twoUpHandout), convert to eye-friendly Dark Mode PDF (darkModePDF), scrub/remove hidden author & creator metadata (stripPDFMetadata), password-protect/encrypt with AES-256 (encryptPDF), unlock/decrypt a password-protected PDF (decryptPDF), extract text (with Vision OCR fallback), or compress PDF size."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "PDF operation.", .anyOf([
            "convertToMarkdown", "extractStructuredJSON", "expenseLedgerCSV", "compareDocuments", "auditDocument", "draftShareMessage", "extractCalendarEvent", "interactiveStudySheet", "interactiveBriefing", "knowledgeGraph", "audioBriefing", "twoHostPodcast", "codeArchitecture", "publishEPUB", "kanbanBoard", "researchMatrix", "interactiveDataDashboard", "translateDocument", "makeSearchablePDF", "inspectStructure", "highlightKeywords", "pdfToImages", "mergePDFs", "extractPages", "splitPages", "reversePages", "rotatePDF", "removePage", "watermarkPDF", "addHeaderFooter", "prependCoverPage", "signPDF", "addPageNumbers", "twoUpHandout", "darkModePDF", "stripPDFMetadata", "encryptPDF", "decryptPDF", "extractPDFText", "compressPDF"
        ]))
        var operation: String

        @Guide(description: "For pdfToImages: image format.", .anyOf(["png", "jpeg"]))
        var imageFormat: String?

        @Guide(description: "For extractPages, extractPDFText, removePage, or signPDF: 1-based starting or target page number (omit for signPDF to sign the last page, or omit for extractPDFText to read all pages).")
        var startPage: Int?

        @Guide(description: "For extractPages or extractPDFText: 1-based ending page number.")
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

        @Guide(description: "For highlightKeywords: list of words or phrases to highlight in yellow across the PDF.")
        var highlightKeywords: [String]?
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
        case "convertToMarkdown":
            action = .convertDocumentToMarkdown
        case "extractStructuredJSON":
            action = .extractStructuredDocumentJSON
        case "compareDocuments":
            action = .compareDocumentsWithAI
        case "auditDocument":
            action = .auditDocumentRisksAndActions
        case "draftShareMessage":
            action = .draftShareMessage(toneHint: arguments.watermarkText)
        case "extractCalendarEvent":
            action = .extractCalendarEventFromContent
        case "interactiveStudySheet":
            action = .generateInteractiveStudySheetHTML
        case "interactiveBriefing":
            action = .generateInteractiveBriefingHTML
        case "knowledgeGraph":
            action = .generateInteractiveKnowledgeGraphHTML
        case "audioBriefing":
            action = .generateSpokenAudioBriefing
        case "twoHostPodcast":
            action = .generateTwoHostAIPodcast
        case "codeArchitecture":
            action = .generateCodeArchitectureBlueprintHTML
        case "publishEPUB":
            action = .publishEBookEPUB
        case "kanbanBoard":
            action = .generateInteractiveKanbanHTML
        case "researchMatrix":
            action = .synthesizeMultiDocumentResearchMatrix
        case "expenseLedgerCSV":
            action = .extractExpenseLedgerCSV
        case "interactiveDataDashboard":
            action = .generateInteractiveDataDashboardHTML
        case "translateDocument":
            action = .translateFileWithAppleTranslation(
                targetLanguage: arguments.watermarkText ?? "ko",
                bilingualSubtitles: false
            )
        case "makeSearchablePDF":
            action = .makeSearchablePDF
        case "highlightKeywords":
            let terms = (arguments.highlightKeywords ?? []).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            action = .highlightPDFKeywords(keywords: terms.isEmpty ? ["important"] : terms)
        case "extractPDFText":
            action = .extractPDFText(startPage: arguments.startPage, endPage: arguments.endPage)
        case "compressPDF":
            action = .compressPDF
        default:
            action = .extractPDFText(startPage: arguments.startPage, endPage: arguments.endPage)
        }
        return try await context.executeAction(action)
    }
}

// 7b. Attached Text/Subtitle/Data File Reader, Searcher, Merger & JSON<->CSV Converter Tool
private nonisolated struct StudioTextFileReadTool: Tool {
    let name = "readAttachedTextFile"
    let description = "Reads, searches (searchQuery), or paginates (startLine/lineCount) any attached text/code/config/subtitle/CSV/JSON file (readText), translates an entire subtitle (.srt/.vtt) or text/Markdown document on-device with Apple Translation preserving 100% of timestamps (translateDocument: put target language in searchQuery e.g. 'en'/'ko'/'ja'), creates dual-language bilingual .srt subtitles (createBilingualSubtitles: put target language in searchQuery), extracts semantic topics & Finder/Spotlight tags using Apple Intelligence Content Tagging (tagContent), computes exact deterministic statistics & group-by sums/averages/counts across entire CSV/TSV/JSON datasets (analyzeData — ideal before createDataChart), analyzes word/sentence counts, reading time, language, named entities, and top keywords using Apple NaturalLanguage (analyzeTextMetrics), redacts emails, phone numbers, card numbers, and IDs for safe sharing (redactSensitiveData), performs full-file find-and-replace (replaceText), shifts SRT/VTT subtitle timestamps by +/- seconds (shiftSubtitleTiming), compares 2 text/code files line-by-line (compareTextFiles), strips subtitle timestamps (stripSubtitleTimestamps), merges 2+ text files (mergeTextFiles), or converts between JSON and CSV."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Operation on the attached text/data file(s).", .anyOf([
            "readText", "translateDocument", "createBilingualSubtitles", "tagContent", "compareDocuments", "auditDocument", "draftShareMessage", "extractCalendarEvent", "interactiveStudySheet", "interactiveBriefing", "knowledgeGraph", "audioBriefing", "twoHostPodcast", "codeArchitecture", "publishEPUB", "kanbanBoard", "fontSpecimen", "researchMatrix", "sqliteExplorer", "convertToLRC", "createSyncedLyricVideo", "createWalletPass", "generateMusicXML", "generateAnkiDeck", "generateUnifiedDiff", "plistOrCatalogStudio", "excelXLSXStudio", "wordDOCXStudio", "studioAESVault", "x509CertificateLab", "jupyterNotebookLab", "emailEMLStudio", "publishComicCBZ", "mermaidDiagramStudio", "transcodeConfig", "presentationPPTXStudio", "chordProLeadSheet", "mindMapOPMLStudio", "bibliographyCitationStudio", "harNetworkTraceLab", "iccColorProfileLab", "latexPaperStudio", "rssFeedStudio", "subtitleSDHOrBilingualStudio", "excalidrawSketchStudio", "openAPIOrConfigSanitizeStudio", "gcodeToolpathLab", "designTokensStudio", "lottieMotionStudio", "materialXPBRStudio", "cadDXFBlueprintLab", "graphqlSchemaStudio", "metalShaderStudio", "meshGradientStudio", "httpRequestStudio", "regexPatternLab", "cronScheduleLab", "protobufSchemaStudio", "parallaxCardStudio", "receiptSplitterStudio", "beatGridStudio", "sqlSchemaStudio", "wcagContrastLab", "soundscapeStudio", "appIconKitStudio", "timelineStudio", "clauseXRayStudio", "kineticPosterStudio", "photoCoachStudio", "vocalIQStudio", "styleLabStudio", "decisionMatrixStudio", "actionHubStudio", "bestShotStudio", "soundRadarStudio", "privacyShieldStudio", "paceDirectorStudio", "semanticAtlasStudio", "codeForgeStudio", "dataScopeStudio", "faceCastStudio", "videoHighlightsStudio", "audioIDStudio", "tableForgeStudio", "speechDiarizeStudio", "relightStudio", "exifForensicsStudio", "spatialSoundstageStudio", "mathLabStudio", "smartChaptersStudio", "harmonyLabStudio", "fileXRayStudio", "interactiveDataDashboard", "expenseLedgerCSV", "analyzeData", "analyzeTextMetrics", "analyzeSentiment", "redactSensitiveData", "replaceText", "shiftSubtitleTiming", "compareTextFiles", "stripSubtitleTimestamps", "mergeTextFiles", "convertToJSON", "convertToCSV"
        ]))
        var operation: String?

        @Guide(description: "Reason for this text or data operation.")
        var purpose: String

        @Guide(description: "For readText: case-insensitive search/grep keyword. For analyzeData: optional groupByColumn name. For replaceText: exact text to find.")
        var searchQuery: String?

        @Guide(description: "For analyzeData: optional numeric valueColumn name to sum/average. For replaceText: replacement text.")
        var replaceOrValueColumn: String?

        @Guide(description: "For readText: optional 1-based starting line number for reading a slice of a large file.")
        var startLine: Int?

        @Guide(description: "For readText: optional number of lines to read starting at startLine (default 80, max 200).")
        var lineCount: Int?

        @Guide(description: "For shiftSubtitleTiming: positive or negative seconds to shift every subtitle cue (e.g. 1.5 or -0.75).")
        var offsetSeconds: Double?
    }

    func call(arguments: Arguments) async throws -> String {
        switch arguments.operation {
        case "translateDocument":
            return try await context.executeAction(
                .translateFileWithAppleTranslation(
                    targetLanguage: arguments.searchQuery ?? "ko",
                    bilingualSubtitles: false
                )
            )
        case "createBilingualSubtitles":
            return try await context.executeAction(
                .translateFileWithAppleTranslation(
                    targetLanguage: arguments.searchQuery ?? "ko",
                    bilingualSubtitles: true
                )
            )
        case "tagContent":
            return try await context.executeAction(.tagContentWithAppleIntelligence)
        case "compareDocuments":
            return try await context.executeAction(.compareDocumentsWithAI)
        case "auditDocument":
            return try await context.executeAction(.auditDocumentRisksAndActions)
        case "draftShareMessage":
            return try await context.executeAction(.draftShareMessage(toneHint: arguments.searchQuery))
        case "extractCalendarEvent":
            return try await context.executeAction(.extractCalendarEventFromContent)
        case "interactiveStudySheet":
            return try await context.executeAction(.generateInteractiveStudySheetHTML)
        case "interactiveBriefing":
            return try await context.executeAction(.generateInteractiveBriefingHTML)
        case "knowledgeGraph":
            return try await context.executeAction(.generateInteractiveKnowledgeGraphHTML)
        case "audioBriefing":
            return try await context.executeAction(.generateSpokenAudioBriefing)
        case "twoHostPodcast":
            return try await context.executeAction(.generateTwoHostAIPodcast)
        case "codeArchitecture":
            return try await context.executeAction(.generateCodeArchitectureBlueprintHTML)
        case "publishEPUB":
            return try await context.executeAction(.publishEBookEPUB)
        case "kanbanBoard":
            return try await context.executeAction(.generateInteractiveKanbanHTML)
        case "fontSpecimen":
            return try await context.executeAction(.generateFontSpecimenStudio)
        case "researchMatrix":
            return try await context.executeAction(.synthesizeMultiDocumentResearchMatrix)
        case "sqliteExplorer":
            let fmt = arguments.replaceOrValueColumn?.lowercased() ?? "html"
            return try await context.executeAction(.exportSQLiteStudioReport(format: fmt, tableFilter: arguments.searchQuery))
        case "convertToLRC":
            return try await context.executeAction(.convertToLRCLyrics)
        case "createSyncedLyricVideo":
            return try await context.executeAction(.createSyncedLyricVideo(aspect: arguments.searchQuery ?? "portrait"))
        case "createWalletPass":
            return try await context.executeAction(.createWalletPassPKPass(styleHint: arguments.replaceOrValueColumn, titleHint: arguments.searchQuery, promptContext: arguments.purpose))
        case "generateMusicXML":
            let semi = max(-12, min(12, Int((arguments.offsetSeconds ?? 0).rounded())))
            return try await context.executeAction(.generateMusicXMLScore(titleHint: arguments.searchQuery, transposeSemitones: semi))
        case "generateAnkiDeck":
            let count = max(3, min(40, arguments.lineCount ?? 12))
            return try await context.executeAction(.generateAnkiFlashcardDeck(deckTitle: arguments.searchQuery, cardCount: count, promptTopic: arguments.purpose))
        case "generateUnifiedDiff":
            return try await context.executeAction(.generateUnifiedDiffPatch(contextLines: 3))
        case "plistOrCatalogStudio":
            return try await context.executeAction(.convertOrAuditPlistOrCatalog(targetFormat: arguments.replaceOrValueColumn ?? "inspect"))
        case "excelXLSXStudio":
            return try await context.executeAction(.createOrConvertExcelXLSX(targetFormat: arguments.replaceOrValueColumn ?? "xlsx", titleHint: arguments.searchQuery, promptTopic: arguments.purpose))
        case "wordDOCXStudio":
            return try await context.executeAction(.createOrConvertWordDOCX(targetFormat: arguments.replaceOrValueColumn ?? "docx", titleHint: arguments.searchQuery, promptTopic: arguments.purpose))
        case "studioAESVault":
            return try await context.executeAction(.encryptOrDecryptVault(mode: arguments.replaceOrValueColumn ?? "auto", passphrase: arguments.searchQuery, hint: arguments.purpose))
        case "x509CertificateLab":
            return try await context.executeAction(.inspectOrConvertCertificate(targetFormat: arguments.replaceOrValueColumn ?? "inspect"))
        case "jupyterNotebookLab":
            return try await context.executeAction(.processOrCreateJupyterNotebook(targetFormat: arguments.replaceOrValueColumn ?? "ipynb", promptTopic: arguments.purpose))
        case "emailEMLStudio":
            return try await context.executeAction(.processEmailEML(mode: arguments.replaceOrValueColumn ?? "inspect"))
        case "publishComicCBZ":
            let isRTL = arguments.replaceOrValueColumn?.lowercased().contains("rtl") == true || arguments.replaceOrValueColumn?.lowercased().contains("manga") == true
            return try await context.executeAction(.createOrInspectComicCBZ(titleHint: arguments.searchQuery, isMangaRTL: isRTL))
        case "mermaidDiagramStudio":
            return try await context.executeAction(.createOrInspectMermaidDiagram(diagramType: arguments.replaceOrValueColumn ?? "flowchart", promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "transcodeConfig":
            return try await context.executeAction(.convertStructuredConfig(targetFormat: arguments.replaceOrValueColumn ?? "json"))
        case "presentationPPTXStudio":
            return try await context.executeAction(.createOrConvertPresentationPPTX(targetFormat: arguments.replaceOrValueColumn ?? "pptx", theme: "midnight", slideCount: 6, titleHint: arguments.searchQuery, promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "chordProLeadSheet":
            return try await context.executeAction(.generateOrConvertChordPro(targetFormat: arguments.replaceOrValueColumn ?? "cho", transposeSemitones: 0, titleHint: arguments.searchQuery, promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "mindMapOPMLStudio":
            return try await context.executeAction(.createOrConvertMindMapOPML(targetFormat: arguments.replaceOrValueColumn ?? "opml", titleHint: arguments.searchQuery, promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "bibliographyCitationStudio":
            return try await context.executeAction(.extractOrConvertBibliography(targetFormat: arguments.replaceOrValueColumn ?? "bib", citationStyle: "apa", promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "harNetworkTraceLab":
            return try await context.executeAction(.auditOrSanitizeHARTrace(mode: arguments.replaceOrValueColumn ?? "inspect"))
        case "iccColorProfileLab":
            return try await context.executeAction(.inspectOrConvertICCProfile(mode: arguments.replaceOrValueColumn ?? "extract", targetProfileName: arguments.searchQuery ?? "displayP3"))
        case "latexPaperStudio":
            return try await context.executeAction(.generateOrConvertLaTeX(targetFormat: arguments.replaceOrValueColumn ?? "tex", titleHint: arguments.searchQuery, promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "rssFeedStudio":
            return try await context.executeAction(.buildOrParseRSSFeed(targetFormat: arguments.replaceOrValueColumn ?? "rss", titleHint: arguments.searchQuery, authorHint: nil, promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "subtitleSDHOrBilingualStudio":
            return try await context.executeAction(.createOrEnhanceSubtitles(mode: arguments.replaceOrValueColumn ?? "bilingual", targetFormat: "srt", targetLanguage: arguments.searchQuery, shiftSeconds: 0, promptTopic: arguments.purpose))
        case "excalidrawSketchStudio":
            return try await context.executeAction(.createOrConvertExcalidrawDiagram(targetFormat: arguments.replaceOrValueColumn ?? "excalidraw", promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "openAPIOrConfigSanitizeStudio":
            return try await context.executeAction(.createOrInspectConfigSpec(mode: arguments.replaceOrValueColumn ?? "openapi", targetFormat: "yaml", promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "gcodeToolpathLab":
            return try await context.executeAction(.analyzeOrGenerateGCode(promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "designTokensStudio":
            return try await context.executeAction(.extractOrGenerateDesignTokens(targetFormat: arguments.replaceOrValueColumn ?? "tokens", promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "lottieMotionStudio":
            return try await context.executeAction(.createOrCustomizeLottieAnimation(preset: arguments.replaceOrValueColumn, fps: 60, primaryHex: arguments.searchQuery, promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "materialXPBRStudio":
            return try await context.executeAction(.synthesizeOrInspectMaterialX(finishHint: arguments.replaceOrValueColumn, promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "cadDXFBlueprintLab":
            return try await context.executeAction(.createOrInspectDXFBlueprint(targetFormat: arguments.replaceOrValueColumn ?? "dxf", promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "graphqlSchemaStudio":
            return try await context.executeAction(.generateOrInspectGraphQLSchema(promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "metalShaderStudio":
            return try await context.executeAction(.generateOrInspectMetalShader(styleHint: arguments.replaceOrValueColumn, promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "meshGradientStudio":
            return try await context.executeAction(.createOrInspectMeshGradient(moodHint: arguments.replaceOrValueColumn, promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "httpRequestStudio":
            return try await context.executeAction(.createOrInspectHTTPCollection(promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "regexPatternLab":
            return try await context.executeAction(.createOrInspectRegexLab(promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "cronScheduleLab":
            return try await context.executeAction(.createOrInspectCronSchedule(promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "protobufSchemaStudio":
            return try await context.executeAction(.createOrInspectProtobufSchema(promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "parallaxCardStudio":
            return try await context.executeAction(.createOrInspectParallaxCard(promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "receiptSplitterStudio":
            return try await context.executeAction(.createOrInspectReceiptLedger(promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "beatGridStudio":
            return try await context.executeAction(.createOrInspectBeatGrid(promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "sqlSchemaStudio":
            return try await context.executeAction(.createOrInspectSQLSchema(promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "wcagContrastLab":
            return try await context.executeAction(.createOrInspectContrastLab(promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "soundscapeStudio":
            return try await context.executeAction(.createOrInspectSoundscape(promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "appIconKitStudio":
            return try await context.executeAction(.createOrInspectAppIconKit(promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "timelineStudio":
            return try await context.executeAction(.createOrInspectTimeline(promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "clauseXRayStudio":
            return try await context.executeAction(.createOrInspectClauseXRay(promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "kineticPosterStudio":
            return try await context.executeAction(.createOrInspectKineticPoster(promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "photoCoachStudio":
            return try await context.executeAction(.createOrInspectPhotoCoach(promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "vocalIQStudio":
            return try await context.executeAction(.createOrInspectVocalIQ(promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "styleLabStudio":
            return try await context.executeAction(.createOrInspectStyleLab(promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "decisionMatrixStudio":
            return try await context.executeAction(.createOrInspectDecisionMatrix(promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "actionHubStudio":
            return try await context.executeAction(.createOrInspectActionHub(promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "bestShotStudio":
            return try await context.executeAction(.createOrInspectBestShot(promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "soundRadarStudio":
            return try await context.executeAction(.createOrInspectSoundRadar(promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "privacyShieldStudio":
            return try await context.executeAction(.createOrInspectPrivacyShield(promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "paceDirectorStudio":
            return try await context.executeAction(.createOrInspectPaceDirector(promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "semanticAtlasStudio":
            return try await context.executeAction(.createOrInspectSemanticAtlas(promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "codeForgeStudio":
            return try await context.executeAction(.createOrInspectCodeForge(promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "dataScopeStudio":
            return try await context.executeAction(.createOrInspectDataScope(promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "faceCastStudio":
            return try await context.executeAction(.createOrInspectFaceCast(promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "videoHighlightsStudio":
            return try await context.executeAction(.createOrInspectVideoHighlights(promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "audioIDStudio":
            return try await context.executeAction(.createOrInspectAudioID(promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "tableForgeStudio":
            return try await context.executeAction(.createOrInspectTableForge(promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "speechDiarizeStudio":
            return try await context.executeAction(.createOrInspectSpeechDiarize(promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "relightStudio":
            return try await context.executeAction(.createOrInspectRelightStudio(promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "exifForensicsStudio":
            return try await context.executeAction(.createOrInspectExifForensics(promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "spatialSoundstageStudio":
            return try await context.executeAction(.createOrInspectSpatialSoundstage(promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "mathLabStudio":
            return try await context.executeAction(.createOrInspectMathLab(promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "smartChaptersStudio":
            return try await context.executeAction(.createOrInspectSmartChapters(promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "harmonyLabStudio":
            return try await context.executeAction(.createOrInspectHarmonyLab(promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "fileXRayStudio":
            return try await context.executeAction(.createOrInspectFileXRay(promptTopic: arguments.purpose.isEmpty ? arguments.searchQuery : arguments.purpose))
        case "interactiveDataDashboard":
            return try await context.executeAction(.generateInteractiveDataDashboardHTML)
        case "expenseLedgerCSV":
            return try await context.executeAction(.extractExpenseLedgerCSV)
        case "analyzeData":
            return try await context.executeAction(
                .analyzeStructuredData(
                    groupByColumn: arguments.searchQuery,
                    valueColumn: arguments.replaceOrValueColumn
                )
            )
        case "analyzeTextMetrics":
            return try await context.executeAction(.analyzeDocumentTextMetrics)
        case "analyzeSentiment":
            return try await context.executeAction(.analyzeDocumentSentiment)
        case "redactSensitiveData":
            return try await context.executeAction(.redactSensitiveDocument)
        case "replaceText":
            let find = arguments.searchQuery ?? ""
            let replacement = arguments.replaceOrValueColumn ?? ""
            return try await context.executeAction(
                .replaceTextInDocument(find: find, replaceWith: replacement, caseSensitive: true)
            )
        case "shiftSubtitleTiming":
            return try await context.executeAction(
                .shiftSubtitleTiming(offsetSeconds: arguments.offsetSeconds ?? 0)
            )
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
            return try await context.executeAction(
                .readTextDocument(
                    searchQuery: arguments.searchQuery,
                    startLine: arguments.startLine,
                    lineCount: arguments.lineCount
                )
            )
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
    let description = "Cleanly batch-rename all attached or generated files either with a sequential prefix/suffix/slug, or automatically by EXIF capture date and on-device Vision AI visual content / PDF title (set smartContentRename: true)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "True to auto-name files using EXIF capture date + Vision AI visual subject (for photos), PDF title, or video resolution (e.g. 2026-08-14_sunset_01.jpg).")
        var smartContentRename: Bool?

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
        if arguments.smartContentRename == true {
            return try await context.executeAction(.smartAutoRenameFiles)
        }
        return try await context.executeAction(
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

        @Guide(description: "File extension when saveAsFile is true.", .anyOf(["md", "txt", "pdf", "html", "srt", "vtt", "json", "csv", "svg"]))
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

// 9a. Unlimited-Length On-Device Map-Reduce Document Analyzer Tool (Breaks 4,096-Token Limit)
private nonisolated struct StudioLongDocumentAnalyzerTool: Tool {
    let name = "analyzeFullDocument"
    let description = "Analyzes the ENTIRE untruncated text extracted from long PDFs, lecture/meeting transcripts, or large text files using on-device Apple Intelligence Map-Reduce chunking (handles 10x longer documents than a single context window) and saves or presents the synthesized result."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Exact analysis instruction in the user's language (e.g. summarize all sections, extract all action items, translate faithfully, answer a specific question).")
        var instruction: String

        @Guide(description: "Short title for the result card and saved file (e.g. Full Document Summary, Meeting Notes).")
        var title: String

        @Guide(description: "True if the user asked to save the analysis as a downloadable file (md, txt, pdf, html).")
        var saveAsFile: Bool?

        @Guide(description: "File extension when saveAsFile is true.", .anyOf(["md", "txt", "pdf", "html"]))
        var fileExtension: String?
    }

    func call(arguments: Arguments) async throws -> String {
        let fullText = await context.readFullExtractedText()
        guard !fullText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "No extracted text is available yet. Call processPDF(extractPDFText), extractTextOrSpeech, or readAttachedTextFile first."
        }
        let todayFormatter = DateFormatter()
        todayFormatter.locale = Locale(identifier: "en_US_POSIX")
        todayFormatter.dateFormat = "yyyy-MM-dd (EEE)"
        let currentDateLine = todayFormatter.string(from: .now)

        let synthesized = try await StudioMapReduceIntelligence.analyze(
            fullText: fullText,
            instruction: arguments.instruction,
            currentDateLine: currentDateLine,
            onProgress: { message in
                Task { await context.reportProgress(message) }
            },
            onSubProgress: { fraction in
                Task { await context.reportSubProgress(fraction) }
            },
            onStreamingText: { partial in
                Task { await context.reportStreamingText(partial) }
            }
        )
        return try await context.recordTextIntelligence(
            title: arguments.title,
            content: synthesized,
            saveAsFile: arguments.saveAsFile ?? false,
            fileExtension: arguments.fileExtension ?? "md"
        )
    }
}

// 9a2. Deterministic NaturalLanguage + NSDataDetector Entity Extractor Tool
private nonisolated struct StudioEntityExtractorTool: Tool {
    let name = "extractStructuredEntities"
    let description = "Deterministically extracts exact people, organizations, places, dates, phone numbers, email addresses, URLs, and street addresses — AND optionally computes on-device paragraph-by-paragraph sentiment scores (-1.0 to +1.0) — from extracted text using Apple's NaturalLanguage.NLTagger and NSDataDetector (zero hallucination)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Optional inline text to parse. Leave empty to parse the full text already extracted from attached files.")
        var textOverride: String?

        @Guide(description: "Set true to also compute on-device NaturalLanguage sentiment scores (-1.0 to +1.0) across paragraphs (ideal for reviews, feedback, or meeting tone analysis).")
        var includeSentiment: Bool?
    }

    func call(arguments: Arguments) async throws -> String {
        let overrideText = arguments.textOverride?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let source = overrideText.isEmpty ? await context.readFullExtractedText() : overrideText
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "No text available yet. Extract text from the file first via OCR, PDF extraction, or transcription."
        }
        let bounded = source.count > 12_000 ? String(source.prefix(12_000)) : source

        var people: [String] = []
        var organizations: [String] = []
        var places: [String] = []
        var seenNames = Set<String>()

        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = bounded
        let options: NLTagger.Options = [.omitPunctuation, .omitWhitespace, .joinNames]
        tagger.enumerateTags(in: bounded.startIndex..<bounded.endIndex, unit: .word, scheme: .nameType, options: options) { tag, range in
            guard let tag else { return true }
            let token = String(bounded[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard token.count >= 2, seenNames.insert("\(tag.rawValue)::\(token)").inserted else { return true }
            switch tag {
            case .personalName: if people.count < 12 { people.append(token) }
            case .organizationName: if organizations.count < 12 { organizations.append(token) }
            case .placeName: if places.count < 12 { places.append(token) }
            default: break
            }
            return true
        }

        var dates: [String] = []
        var links: [String] = []
        var phones: [String] = []
        var addresses: [String] = []
        let types: NSTextCheckingResult.CheckingType = [.date, .link, .phoneNumber, .address]
        if let detector = try? NSDataDetector(types: types.rawValue) {
            let nsRange = NSRange(bounded.startIndex..<bounded.endIndex, in: bounded)
            let isoFormatter = ISO8601DateFormatter()
            isoFormatter.formatOptions = [.withInternetDateTime]
            for match in detector.matches(in: bounded, options: [], range: nsRange) {
                if let date = match.date, dates.count < 10 {
                    let iso = isoFormatter.string(from: date)
                    if !dates.contains(iso) { dates.append(iso) }
                }
                if let url = match.url, links.count < 10 {
                    let str = url.absoluteString
                    if !links.contains(str) { links.append(str) }
                }
                if let phone = match.phoneNumber, phones.count < 10 {
                    if !phones.contains(phone) { phones.append(phone) }
                }
                if let components = match.addressComponents, addresses.count < 6 {
                    let joined = [components[.street], components[.city], components[.state], components[.country]]
                        .compactMap { $0 }.joined(separator: ", ")
                    if !joined.isEmpty, !addresses.contains(joined) { addresses.append(joined) }
                }
            }
        }

        var sections: [String] = []
        if !people.isEmpty { sections.append("People: " + people.joined(separator: ", ")) }
        if !organizations.isEmpty { sections.append("Organizations: " + organizations.joined(separator: ", ")) }
        if !places.isEmpty { sections.append("Places: " + places.joined(separator: ", ")) }
        if !dates.isEmpty { sections.append("Dates (ISO-8601): " + dates.joined(separator: ", ")) }
        if !phones.isEmpty { sections.append("Phones: " + phones.joined(separator: ", ")) }
        if !links.isEmpty { sections.append("Links/Emails: " + links.joined(separator: ", ")) }
        if !addresses.isEmpty { sections.append("Addresses: " + addresses.joined(separator: " | ")) }

        if arguments.includeSentiment == true {
            let sentimentTagger = NLTagger(tagSchemes: [.sentimentScore])
            let paragraphs = bounded
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { $0.count >= 8 }
            var scores: [(text: String, score: Double)] = []
            for para in paragraphs.prefix(60) {
                sentimentTagger.string = para
                let (tag, _) = sentimentTagger.tag(at: para.startIndex, unit: .paragraph, scheme: .sentimentScore)
                if let raw = tag?.rawValue, let val = Double(raw) {
                    scores.append((para, val))
                }
            }
            if !scores.isEmpty {
                let avg = scores.reduce(0.0) { $0 + $1.score } / Double(scores.count)
                let posCount = scores.filter { $0.score > 0.15 }.count
                let negCount = scores.filter { $0.score < -0.15 }.count
                let neuCount = scores.count - posCount - negCount
                let mood = avg > 0.15 ? "Positive" : (avg < -0.15 ? "Negative" : "Neutral")
                var sentLines = [
                    String(format: "Sentiment (NLTagger): %@ (avg %+.2f across %d segments · %d positive, %d neutral, %d negative)", mood, avg, scores.count, posCount, neuCount, negCount)
                ]
                if let best = scores.max(by: { $0.score < $1.score }), best.score > 0.15 {
                    sentLines.append(String(format: "Most positive (%+.2f): %@", best.score, String(best.text.prefix(120))))
                }
                if let worst = scores.min(by: { $0.score < $1.score }), worst.score < -0.15 {
                    sentLines.append(String(format: "Most negative (%+.2f): %@", worst.score, String(worst.text.prefix(120))))
                }
                sections.append(sentLines.joined(separator: "\n"))
            }
        }

        return sections.isEmpty ? "No structured entities detected." : sections.joined(separator: "\n")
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

// 9.5. Apple Intelligence Image Playground Generator & Photo Style Remix Tool
private nonisolated struct StudioImagePlaygroundTool: Tool {
    let name = "createImagePlaygroundArt"
    let description = "Generates original on-device artwork (illustration, 3D animation, or sketch style) from a text concept OR remixes an attached photo into a stylized Image Playground creation using Apple's native ImagePlayground framework."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Short visual concept prompt describing what to generate or how to remix the photo (e.g. 'Cozy sunlit coffee shop in autumn', 'Minimalist glass trophy icon').")
        var concept: String

        @Guide(description: "Visual art style.", .anyOf(["illustration", "animation", "sketch"]))
        var style: String?
    }

    func call(arguments: Arguments) async throws -> String {
        try await context.executeAction(
            .generateImagePlaygroundArt(
                concept: arguments.concept,
                style: arguments.style ?? "illustration"
            )
        )
    }
}

// 10. Media Inspection, Comparison, Photo EXIF & SHA-256 Checksum Tool
private nonisolated struct StudioMediaInspectTool: Tool {
    let name = "inspectOrCompareMedia"
    let description = "Inspect codecs, resolution, HDR, duration, and total file size without converting; inspect detailed camera EXIF, lens, exposure, capture time, and GPS coordinates of photos (inspectPhotoEXIF); extract semantic topics, category, and Finder/Spotlight tags using Apple Intelligence Content Tagging (tagContent); compare 2 attached media files side-by-side; check format conversion compatibility; or compute SHA-256 cryptographic checksums and detect identical duplicates (computeChecksums)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Inspection operation.", .anyOf([
            "inspectBatch", "inspectPhotoEXIF", "tagContent", "compareFiles", "checkCompatibility", "computeChecksums"
        ]))
        var operation: String

        @Guide(description: "For checkCompatibility: target format extension (e.g. mp4, webp, flac).")
        var targetFormat: String?
    }

    func call(arguments: Arguments) async throws -> String {
        let action: StudioResolvedAction
        switch arguments.operation {
        case "inspectPhotoEXIF":
            action = .inspectPhotoEXIF
        case "tagContent":
            action = .tagContentWithAppleIntelligence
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

// 12. Universal Sandboxed Custom FFmpeg Pipeline Tool (Codex-Style Escape Hatch)
// 10.5. Codex-Style Multi-File Workspace Selector Tool
private nonisolated struct StudioWorkspaceFilesTool: Tool {
    let name = "manageWorkspaceFiles"
    let description = "Selects a subset of attached workspace files by filename or 1-based index, reorders them, restores all originally attached files, or switches to the previous turn's output files. Use when the user targets only specific files or requests different operations on different attached files."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Workspace file operation.", .anyOf([
            "selectByNames", "selectByIndices", "restoreOriginalFiles", "usePreviousOutputs"
        ]))
        var operation: String

        @Guide(description: "For selectByNames: exact or partial filenames in the desired order.")
        var filenames: [String]?

        @Guide(description: "For selectByIndices: 1-based file positions in the desired order (e.g. [2] for the second file).")
        var indices: [Int]?
    }

    func call(arguments: Arguments) async throws -> String {
        await context.manageWorkspaceFiles(
            operation: arguments.operation,
            filenames: arguments.filenames,
            indices: arguments.indices
        )
    }
}

private nonisolated struct StudioCustomFFmpegTool: Tool {
    let name = "runCustomFFmpeg"
    let description = "Universal LGPL-compliant FFmpeg pipeline for custom media tasks not covered by dedicated tools: exact FPS, resolution/scaling (vf='scale=1280:-2'), bitrate, sample rate, mono/stereo channels, audio filters (af='loudnorm', 'atempo=1.25'), time slicing, codec conversion (h264_videotoolbox/hevc_videotoolbox/vp9/prores/aac/libmp3lame/flac/libopus), or stripping video/audio."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Target output file extension without dot (e.g. mp4, mov, mkv, webm, gif, mp3, m4a, wav, flac, opus, png, jpg, webp).")
        var outputExtension: String

        @Guide(description: "Optional FFmpeg -vf video filtergraph (e.g. 'scale=1280:-2', 'eq=brightness=0.08:contrast=1.15', 'hflip').")
        var videoFilter: String?

        @Guide(description: "Optional FFmpeg -af audio filtergraph (e.g. 'loudnorm', 'volume=1.5', 'highpass=f=80').")
        var audioFilter: String?

        @Guide(description: "Optional video codec (h264_videotoolbox, hevc_videotoolbox, copy, libvpx-vp9, prores_ks).")
        var videoCodec: String?

        @Guide(description: "Optional audio codec (aac, libmp3lame, flac, libopus, pcm_s16le, copy).")
        var audioCodec: String?

        @Guide(description: "Optional target video bitrate in kbps (e.g. 2500, 5000).")
        var videoBitrateKbps: Int?

        @Guide(description: "Optional target audio bitrate in kbps (e.g. 128, 192, 320).")
        var audioBitrateKbps: Int?

        @Guide(description: "Optional audio sample rate in Hz (e.g. 44100, 48000, 16000).")
        var sampleRateHz: Int?

        @Guide(description: "Optional audio channel count (1 for mono, 2 for stereo).")
        var audioChannels: Int?

        @Guide(description: "Optional output frame rate (e.g. 24, 30, 60).")
        var frameRate: Double?

        @Guide(description: "Optional start offset in seconds (-ss).")
        var startSeconds: Double?

        @Guide(description: "Optional clip duration in seconds (-t).")
        var durationSeconds: Double?

        @Guide(description: "Optional pixel format (e.g. yuv420p, rgb24).")
        var pixelFormat: String?

        @Guide(description: "True to strip audio (-an).")
        var disableAudio: Bool?

        @Guide(description: "True to strip video (-vn) for audio-only export.")
        var disableVideo: Bool?
    }

    func call(arguments: Arguments) async throws -> String {
        let request = StudioCustomFFmpegRequest(
            outputExtension: arguments.outputExtension,
            videoFilter: arguments.videoFilter,
            audioFilter: arguments.audioFilter,
            videoCodec: arguments.videoCodec,
            audioCodec: arguments.audioCodec,
            videoBitrateKbps: arguments.videoBitrateKbps,
            audioBitrateKbps: arguments.audioBitrateKbps,
            sampleRateHz: arguments.sampleRateHz,
            audioChannels: arguments.audioChannels,
            frameRate: arguments.frameRate,
            startSeconds: arguments.startSeconds,
            durationSeconds: arguments.durationSeconds,
            pixelFormat: arguments.pixelFormat,
            disableAudio: arguments.disableAudio ?? false,
            disableVideo: arguments.disableVideo ?? false
        )
        return try await context.executeCustomFFmpegWithRecovery(request)
    }
}

/// Codex-style offline `JavaScriptCore` sandbox tool allowing the on-device agent to run
/// arbitrary deterministic data, text, CSV/TSV, JSON/JSONL, log, regex, math, or SVG transforms
/// on attached files and feed the generated output file directly into downstream steps.
private nonisolated struct StudioCodeSandboxTool: Tool {
    let name = "runDataScript"
    let description = "Offline sandboxed JavaScriptCore engine for arbitrary data/text transforms not covered by built-in tools: complex CSV/JSON filtering, grouping, pivots, deduplication, nested JSON flattening, log/regex extraction, calculations, or generating clean CSV/JSON/Markdown/SVG output files. Preloaded `Studio` helpers: parseCSV, toCSV, parseTSV, parseJSON, parseJSONL, toJSON, groupBy, sortBy, unique, countBy, stats, flatten, slugify."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Short step label describing this transform (e.g. 'Filter Paid Orders').")
        var title: String

        @Guide(description: "Output filename with extension (e.g. 'filtered.csv', 'summary.json', 'report.md', 'chart.svg').")
        var outputFilename: String

        @Guide(description: "Pure synchronous ES6 JavaScript defining `function transform(files) { ... }` reading `files[0].content`. Return a string, array, or object. No import/require/fetch/eval.")
        var script: String
    }

    func call(arguments: Arguments) async throws -> String {
        try await context.executeSandboxedJSWithRecovery(
            script: arguments.script,
            outputFilename: arguments.outputFilename,
            title: arguments.title
        )
    }
}

// MARK: - Retained On-Device Session Prewarmer & Map-Reduce Long-Document Intelligence

private actor StudioSessionPrewarmer {
    static let shared = StudioSessionPrewarmer()
    private var warmSession: LanguageModelSession?

    func prewarmIfNeeded() {
        guard case .available = SystemLanguageModel.default.availability else { return }
        if warmSession == nil {
            warmSession = LanguageModelSession(
                instructions: "You are the autonomous Apple Intelligence agent in MyConverter Studio."
            )
        }
        warmSession?.prewarm()
    }
}

enum StudioMapReduceIntelligence {
    /// Splits arbitrarily long extracted text along natural paragraph boundaries using
    /// Apple's `NaturalLanguage.NLTokenizer`, extracts relevant notes per chunk with lean
    /// on-device `FoundationModels` sessions, and streams the final synthesized result.
    nonisolated static func analyze(
        fullText: String,
        instruction: String,
        currentDateLine: String,
        onProgress: @escaping @Sendable (String) -> Void,
        onSubProgress: @escaping @Sendable (Double) -> Void = { _ in },
        onStreamingText: @escaping @Sendable (String) -> Void
    ) async throws -> String {
        let targetChunkChars = SystemLanguageModel.default.contextSize >= 8_192 ? 4_200 : 2_200
        let chunks = semanticChunks(from: fullText, targetChunkSize: targetChunkChars, maxChunks: 10)
        if chunks.count <= 1 {
            onProgress(String(localized: "Synthesizing with Apple Intelligence…"))
            onSubProgress(0.35)
            return try await streamSingleSynthesis(
                text: chunks.first ?? fullText,
                instruction: instruction,
                currentDateLine: currentDateLine,
                onStreamingText: onStreamingText
            )
        }

        var sectionNotes: [String] = []
        let mapInstructions = """
        You are Apple Intelligence in MyConverter Studio. Current date: \(currentDateLine).
        Extract only the essential facts, decisions, numbers, or details from this document section that help fulfill the user's instruction.
        Keep your notes concise (under 180 words) in the same language as the user's instruction.
        """

        for (index, chunk) in chunks.enumerated() {
            try Task.checkCancellation()
            onProgress(String(localized: "Analyzing section \(index + 1) of \(chunks.count) with Apple Intelligence…"))
            let mapSession = LanguageModelSession(instructions: mapInstructions)
            let query = """
            User instruction: "\(instruction)"
            Section \(index + 1)/\(chunks.count):
            \(chunk)
            """
            if let resp = try? await mapSession.respond(
                to: query,
                options: GenerationOptions(samplingMode: .greedy)
            ) {
                let note = resp.content.trimmingCharacters(in: .whitespacesAndNewlines)
                if !note.isEmpty {
                    sectionNotes.append("[Section \(index + 1)]\n\(note)")
                }
            }
            onSubProgress(Double(index + 1) / Double(chunks.count + 1))
        }

        try Task.checkCancellation()
        onProgress(String(localized: "Synthesizing final result across \(chunks.count) sections…"))
        onSubProgress(0.88)
        let mergedNotes = sectionNotes.joined(separator: "\n\n")
        let boundedNotes = mergedNotes.count > 4_800 ? String(mergedNotes.prefix(4_800)) : mergedNotes
        return try await streamSingleSynthesis(
            text: boundedNotes,
            instruction: instruction,
            currentDateLine: currentDateLine,
            onStreamingText: onStreamingText
        )
    }

    private nonisolated static func streamSingleSynthesis(
        text: String,
        instruction: String,
        currentDateLine: String,
        onStreamingText: @escaping @Sendable (String) -> Void
    ) async throws -> String {
        let reduceInstructions = """
        You are Apple Intelligence in MyConverter Studio. Current date: \(currentDateLine).
        Synthesize a clear, well-structured, complete final response that directly fulfills the user's instruction based on the provided notes.
        Respond in the exact same language as the user's instruction.
        """
        let query = """
        User instruction: "\(instruction)"

        Content:
        \(text)
        """
        let reduceSession = LanguageModelSession(instructions: reduceInstructions)
        var latest = ""
        for try await snapshot in reduceSession.streamResponse(
            to: query,
            options: GenerationOptions(samplingMode: .greedy)
        ) {
            try Task.checkCancellation()
            latest = snapshot.content
            onStreamingText(latest)
        }
        return latest.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    nonisolated static func semanticChunks(
        from text: String,
        targetChunkSize: Int = 2_200,
        maxChunks: Int = 10
    ) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > targetChunkSize else { return [trimmed] }

        let tokenizer = NLTokenizer(unit: .paragraph)
        tokenizer.string = trimmed
        var paragraphs: [String] = []
        tokenizer.enumerateTokens(in: trimmed.startIndex..<trimmed.endIndex) { range, _ in
            let p = String(trimmed[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !p.isEmpty { paragraphs.append(p) }
            return true
        }
        if paragraphs.isEmpty {
            paragraphs = [trimmed]
        }

        var chunks: [String] = []
        var current = ""
        for para in paragraphs {
            if para.count > targetChunkSize {
                if !current.isEmpty {
                    chunks.append(current)
                    current = ""
                }
                var start = para.startIndex
                while start < para.endIndex && chunks.count < maxChunks {
                    let end = para.index(start, offsetBy: targetChunkSize, limitedBy: para.endIndex) ?? para.endIndex
                    chunks.append(String(para[start..<end]))
                    start = end
                }
            } else if current.count + para.count + 2 > targetChunkSize {
                if !current.isEmpty { chunks.append(current) }
                current = para
            } else {
                current = current.isEmpty ? para : (current + "\n\n" + para)
            }
            if chunks.count >= maxChunks { break }
        }
        if !current.isEmpty && chunks.count < maxChunks {
            chunks.append(current)
        }
        return chunks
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
    @Generable(description: "3 distinct, format-aware follow-up Studio commands spanning 3 different directions.")
    fileprivate struct GenerableCategorizedFollowUps {
        @Guide(description: "Direction 1 — Optimize, compress, or convert the generated result into another useful format.")
        var optimizeOrConvert: String

        @Guide(description: "Direction 2 — Enhance, analyze, summarize, translate, or add creative polish to the result.")
        var enhanceOrTransform: String

        @Guide(description: "Direction 3 — Prepare for sharing, privacy protection, presentation, or packaging (e.g. ZIP, PDF, watermark, scrub GPS).")
        var shareOrPackage: String
    }

    /// Resolves the app's active UI localization (respecting per-app language settings on macOS/iOS/iPadOS)
    /// so initial AI suggestions match the app's configured language.
    private nonisolated static func activeAppLanguageCode() -> String {
        Bundle.main.preferredLocalizations.first
            ?? Locale.preferredLanguages.first
            ?? "en"
    }

    /// Detects the user's active typing language via `NaturalLanguage.NLLanguageRecognizer` for
    /// multilingual organic flow (e.g. typing Korean on an English macOS or English on a Korean macOS),
    /// while cleanly falling back to the app's UI language for short/format-only tokens like `mp4` or `9:16`.
    private nonisolated static func resolvedOutputLanguageCode(forUserText text: String? = nil) -> String {
        let appCode = activeAppLanguageCode()
        guard let raw = text?.trimmingCharacters(in: .whitespacesAndNewlines), raw.count >= 2 else {
            return appCode
        }
        // Fast script detection for CJK / Hangul so even 2-character queries switch organically
        if raw.unicodeScalars.contains(where: { (0xAC00...0xD7A3).contains($0.value) || (0x3131...0x318E).contains($0.value) }) {
            return "ko"
        }
        if raw.unicodeScalars.contains(where: { (0x3040...0x30FF).contains($0.value) }) {
            return "ja"
        }
        if raw.unicodeScalars.contains(where: { (0x4E00...0x9FFF).contains($0.value) }) {
            return appCode.lowercased().hasPrefix("zh-hant") ? "zh-Hant" : "zh-Hans"
        }
        // For Latin-script queries, only override app locale when multi-word or clearly non-format prose
        let words = raw.split(whereSeparator: \.isWhitespace)
        guard words.count >= 2 || raw.count >= 8 else {
            return appCode
        }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(raw.prefix(240)))
        let hypotheses = recognizer.languageHypotheses(withMaximum: 1)
        if let (lang, conf) = hypotheses.first, conf >= 0.78 {
            switch lang {
            case .korean: return "ko"
            case .english: return "en"
            case .japanese: return "ja"
            case .simplifiedChinese: return "zh-Hans"
            case .traditionalChinese: return "zh-Hant"
            case .german: return "de"
            case .spanish: return "es"
            case .french: return "fr"
            case .italian: return "it"
            case .portuguese: return "pt-BR"
            default: break
            }
        }
        return appCode
    }

    private nonisolated static func activeAppLanguageDescriptor(forCode overrideCode: String? = nil) -> String {
        let code = overrideCode ?? activeAppLanguageCode()
        let displayName = Locale(identifier: "en").localizedString(forIdentifier: code) ?? code
        return "\(displayName) (\(code))"
    }

    /// Native-language output enforcement line appended directly to the prompt so small on-device
    /// Foundation Models reliably stay in the target language instead of copying English examples.
    private nonisolated static func nativeOutputLanguageDirective(forCode overrideCode: String? = nil) -> String {
        let code = (overrideCode ?? activeAppLanguageCode()).lowercased()
        if code.hasPrefix("ko") { return "출력 언어: 반드시 자연스러운 한국어로만 작성하세요. 영어 문장을 절대 출력하지 마세요." }
        if code.hasPrefix("ja") { return "出力言語: 必ず自然な日本語のみで書いてください。英語の文は絶対に出力しないでください。" }
        if code.hasPrefix("zh-hant") || code.hasPrefix("zh-tw") || code.hasPrefix("zh-hk") {
            return "輸出語言：請務必僅使用自然的繁體中文撰寫，切勿輸出英文句子。"
        }
        if code.hasPrefix("zh") { return "输出语言：请务必仅使用自然的简体中文撰写，切勿输出英文句子。" }
        if code.hasPrefix("de") { return "Ausgabesprache: Schreibe ausschließlich auf natürlichem Deutsch, niemals auf Englisch." }
        if code.hasPrefix("es") { return "Idioma de salida: Escribe exclusivamente en español natural, nunca en inglés." }
        if code.hasPrefix("fr") { return "Langue de sortie : Rédige uniquement en français naturel, jamais en anglais." }
        if code.hasPrefix("it") { return "Lingua di output: Scrivi esclusivamente in italiano naturale, mai in inglese." }
        if code.hasPrefix("pt") { return "Idioma de saída: Escreva exclusivamente em português natural, nunca em inglês." }
        return "Output language: Write strictly in natural English."
    }

    /// Uses on-device Apple Intelligence (`FoundationModels`) with a 3-slot `@Generable` schema
    /// to generate 3 genuinely diverse, format-aware follow-up prompts in the active app language.
    nonisolated static func suggestFollowUpPrompts(
        originalPrompt: String,
        result: StudioExecutionResult
    ) async -> [String] {
        guard case .available = SystemLanguageModel.default.availability else { return [] }
        let targetLangCode = resolvedOutputLanguageCode(forUserText: originalPrompt)
        let appLanguage = activeAppLanguageDescriptor(forCode: targetLangCode)
        let nativeDirective = nativeOutputLanguageDirective(forCode: targetLangCode)
        let hasText = (result.textOutput?.isEmpty == false)
        let outputExts = Array(Set(result.outputFiles.map { $0.fileExtension.uppercased() }.filter { !$0.isEmpty })).sorted().joined(separator: ", ")
        let instructions = """
        You suggest 3 genuinely diverse, immediately actionable natural-language follow-up commands for MyConverter Studio.
        Rules:
        - ALWAYS write every suggestion strictly in \(appLanguage), matching the user's active workflow language seamlessly.
        - Keep each suggestion to one short, natural sentence (under 45 characters for CJK/Korean, under 9 words for European languages), with no icons, bullets, or numbering.
        - NEVER include raw filenames or file extensions.
        - Make all 3 suggestions meaningfully DIFFERENT from each other and from the original prompt.
        - Suggest only real Studio capabilities (summarize, translate, save as Markdown/PDF/EPUB/SRT, vectorize to SVG, extract or apply 3D .cube LUT, beat-synced FFT visualizer, Kanban action board, 3D AR .usdz, two-host AI podcast, compress, watermark, blur faces, privacy shield, pro auto-enhance, reframe 9:16, extract color palette, combine into PDF, bundle as ZIP, create slideshow/collage/slides/voiceover/chart).
        """
        let contextPrompt = """
        \(nativeDirective)
        Original user request: "\(originalPrompt)"
        Completed action: \(result.actionLabel)
        Summary: \(result.summary)
        Output file count: \(result.outputFiles.count)
        Output formats: \(outputExts.isEmpty ? "text only" : outputExts)
        Has text output: \(hasText)
        """
        guard let response = try? await LanguageModelSession(instructions: instructions).respond(
            to: contextPrompt,
            generating: GenerableCategorizedFollowUps.self,
            options: GenerationOptions(samplingMode: .greedy)
        ) else {
            return []
        }
        let raw = [
            response.content.optimizeOrConvert,
            response.content.enhanceOrTransform,
            response.content.shareOrPackage
        ]
        var seen = Set<String>()
        return raw
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    @Generable(description: "4 diverse Studio workflow suggestions spanning 4 distinct categories.")
    fileprivate struct GenerableCategorizedInitialPrompts {
        @Guide(description: "Category 1 — Smart conversion, compression, 1080p/WebP optimization, jump-cut, or 2x upscale prompt.")
        var optimizationOrConversion: String

        @Guide(description: "Category 2 — AI Vision/Speech/OCR analysis, summary, translation, EXIF inspection, or table extraction prompt.")
        var intelligenceOrLanguage: String

        @Guide(description: "Category 3 — Creative visual/audio transformation (9:16 reframe, portrait bokeh, pro auto-enhance, slides, carousel, mockup, waveform, Dark Mode PDF).")
        var creativeOrVisual: String

        @Guide(description: "Category 4 — Practical 2-step chained workflow or privacy shield (e.g. cut silence + burn subtitles, remove bg + 1:1 white product card, mosaic faces + scrub GPS).")
        var chainedOrPrivacyWorkflow: String
    }

    @Generable(description: "3 complementary live completions while the user is typing a Studio command.")
    fileprivate struct GenerableLiveCompletions {
        @Guide(description: "Direct, concise, immediately executable completion of the user's partial input.")
        var directCompletion: String

        @Guide(description: "Richer 2-step chained Studio workflow expanding on the user's intent.")
        var chainedWorkflowExpansion: String

        @Guide(description: "Practical alternative or privacy/format-optimized angle related to the user's partial input.")
        var creativeAlternative: String
    }

    /// Uses on-device Apple Intelligence (`FoundationModels`) with a 4-category `@Generable`
    /// streaming schema (`streamResponse(to:generating:)`) so the first tailored prompts arrive
    /// progressively instead of waiting for all 4 slots to finish.
    nonisolated static func suggestInitialPrompts(
        filenames: [String],
        hasVideos: Bool,
        hasImages: Bool,
        hasAudio: Bool,
        hasPDFs: Bool,
        hasTextDocuments: Bool,
        richFileContext: String? = nil,
        recentPrompts: [String] = [],
        onPartial: (@Sendable ([String]) -> Void)? = nil
    ) async -> [String] {
        guard !filenames.isEmpty, case .available = SystemLanguageModel.default.availability else { return [] }
        let appLanguage = activeAppLanguageDescriptor()
        let nativeDirective = nativeOutputLanguageDirective()
        let avoidBlock = recentPrompts.isEmpty
            ? ""
            : "\nAvoid repeating these recent prompts: " + recentPrompts.prefix(4).joined(separator: " | ")
        let instructions = """
        You suggest 4 diverse, high-value natural-language workflow commands for MyConverter Studio tailored to the attached file metadata, Vision signals, audio acoustics, document topics, and video specs.
        Rules:
        - ALWAYS write every suggestion strictly in \(appLanguage). Never copy English phrases from these instructions.
        - Keep each suggestion to one crisp, single-line natural sentence (under 46 characters for CJK/Korean, under 10 words for European languages), with NO icons, bullets, or numbering.
        - NEVER include raw filenames or file extensions.
        - NEVER suggest converting a single file to the exact same format listed in 'current formats'.
        - Respect the probed Signals strictly (e.g. if silent video, never suggest transcribing or muting; if versioned document pair, prioritize AI diff comparison; if low-light photo, prioritize relighting/enhancement; match suggestions to actual media type and metadata).\(avoidBlock)
        """
        let metadataBlock = (richFileContext?.isEmpty == false) ? "\nMetadata:\n\(richFileContext!)" : ""
        let prompt = """
        \(nativeDirective)
        Attached file count: \(filenames.count)
        Types: videos=\(hasVideos), images=\(hasImages), audio=\(hasAudio), pdfs=\(hasPDFs), textDocs=\(hasTextDocuments)\(metadataBlock)
        """

        let session = LanguageModelSession(instructions: instructions)
        var lastEmittedCount = 0
        var finalItems: [String] = []
        do {
            for try await snapshot in session.streamResponse(
                to: prompt,
                generating: GenerableCategorizedInitialPrompts.self,
                options: GenerationOptions(temperature: 0.6)
            ) {
                try Task.checkCancellation()
                let c = snapshot.content
                // Only surface slots that are known-complete (once the subsequent field has started arriving)
                var completedNow: [String] = []
                if let s1 = c.optimizationOrConversion?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !s1.isEmpty,
                   c.intelligenceOrLanguage != nil {
                    completedNow.append(s1)
                }
                if let s2 = c.intelligenceOrLanguage?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !s2.isEmpty,
                   c.creativeOrVisual != nil {
                    completedNow.append(s2)
                }
                if let s3 = c.creativeOrVisual?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !s3.isEmpty,
                   c.chainedOrPrivacyWorkflow != nil {
                    completedNow.append(s3)
                }
                if completedNow.count > lastEmittedCount {
                    lastEmittedCount = completedNow.count
                    onPartial?(completedNow)
                }
                var allSeen = Set<String>()
                finalItems = [c.intelligenceOrLanguage, c.optimizationOrConversion, c.creativeOrVisual, c.chainedOrPrivacyWorkflow]
                    .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty && allSeen.insert($0.lowercased()).inserted }
            }
        } catch {
            if !finalItems.isEmpty { return finalItems }
            return []
        }
        return finalItems
    }

    /// Uses on-device Apple Intelligence (`FoundationModels`) with a 3-slot `@Generable` streaming
    /// schema (`streamResponse(to:generating:)`) while the user is typing so the first direct completion
    /// appears progressively with minimal latency.
    nonisolated static func suggestLiveCompletions(
        partialQuery: String,
        layoutCorrectedQuery: String? = nil,
        fileCount: Int,
        hasVideos: Bool,
        hasImages: Bool,
        hasAudio: Bool,
        hasPDFs: Bool,
        hasTextDocuments: Bool,
        richFileContext: String? = nil,
        latestResultContext: String? = nil,
        typingFlowHint: String? = nil,
        recentPrompts: [String] = [],
        onPartial: (@Sendable ([String]) -> Void)? = nil
    ) async -> [String] {
        let trimmed = partialQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2, case .available = SystemLanguageModel.default.availability else { return [] }
        let effectiveInput = (layoutCorrectedQuery?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? trimmed
        let targetLangCode = resolvedOutputLanguageCode(forUserText: effectiveInput)
        let appLanguage = activeAppLanguageDescriptor(forCode: targetLangCode)
        let nativeDirective = nativeOutputLanguageDirective(forCode: targetLangCode)
        let avoidBlock = recentPrompts.isEmpty
            ? ""
            : "\nRecent prompts (avoid exact repeats): " + recentPrompts.prefix(3).joined(separator: " | ")
        let resultBlock = (latestResultContext?.isEmpty == false)
            ? "\nLatest completed output (user may be chaining a follow-up): \(latestResultContext!)"
            : ""
        let flowBlock = (typingFlowHint?.isEmpty == false)
            ? "\nDetected typing flow & destination intent: \(typingFlowHint!)"
            : ""
        let instructions = """
        You generate 3 complementary, immediately executable natural-language Studio commands from the user's partial input:
        1) directCompletion: completes the user's exact intent crisply.
        2) chainedWorkflowExpansion: elevates the user's intent into a high-value 2-step chained workflow.
        3) creativeAlternative: offers a distinct, practical optimization, visual polish, or privacy-safe angle.
        Rules:
        - ALWAYS write ALL 3 suggestions strictly in \(appLanguage), matching the user's natural typing language.
        - Keep each to one natural sentence (under 50 chars for CJK/Korean, under 11 words for European languages), with NO icons, bullets, numbering, or quotes.
        - NEVER include raw filenames. Use only real MyConverter Studio capabilities matching the attached file types, latest output, and metadata signals.\(avoidBlock)
        """
        let metadataBlock = (richFileContext?.isEmpty == false) ? "\nMetadata:\n\(richFileContext!)" : ""
        let query = """
        \(nativeDirective)
        Partial input: "\(effectiveInput)"
        Attached files: count=\(fileCount), video=\(hasVideos), image=\(hasImages), audio=\(hasAudio), pdf=\(hasPDFs), text=\(hasTextDocuments)\(resultBlock)\(flowBlock)\(metadataBlock)
        """
        let lowerInput = trimmed.lowercased()
        let session = LanguageModelSession(instructions: instructions)
        var lastEmittedCount = 0
        var finalItems: [String] = []
        do {
            for try await snapshot in session.streamResponse(
                to: query,
                generating: GenerableLiveCompletions.self,
                options: GenerationOptions(temperature: 0.35)
            ) {
                try Task.checkCancellation()
                let c = snapshot.content
                var completedNow: [String] = []
                if let d = c.directCompletion?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !d.isEmpty, d.lowercased() != lowerInput,
                   c.chainedWorkflowExpansion != nil {
                    completedNow.append(d)
                }
                if let ch = c.chainedWorkflowExpansion?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !ch.isEmpty, ch.lowercased() != lowerInput,
                   c.creativeAlternative != nil {
                    completedNow.append(ch)
                }
                if completedNow.count > lastEmittedCount {
                    lastEmittedCount = completedNow.count
                    onPartial?(completedNow)
                }
                var seen = Set<String>()
                finalItems = [c.directCompletion, c.chainedWorkflowExpansion, c.creativeAlternative]
                    .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty && $0.lowercased() != lowerInput && seen.insert($0.lowercased()).inserted }
            }
        } catch {
            if !finalItems.isEmpty { return finalItems }
            return []
        }
        return finalItems
    }

    @Generable(description: "A single enhanced, concrete natural-language Studio workflow prompt.")
    fileprivate struct GenerableEnhancedPrompt {
        @Guide(description: "Clear, actionable, single-sentence natural-language Studio command in the exact same language as the user's draft.")
        var enhancedPrompt: String
    }

    /// Uses on-device Apple Intelligence (`FoundationModels`) to expand a brief or vague user
    /// draft (e.g. '인스타용', '회의 정리') into a concrete, multi-step Studio prompt tailored to
    /// the currently attached files and their probed metadata.
    nonisolated static func enhancePrompt(
        draft: String,
        fileCount: Int,
        hasVideos: Bool,
        hasImages: Bool,
        hasAudio: Bool,
        hasPDFs: Bool,
        hasTextDocuments: Bool,
        richFileContext: String? = nil
    ) async -> String? {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, case .available = SystemLanguageModel.default.availability else { return nil }
        let targetLangCode = resolvedOutputLanguageCode(forUserText: trimmed)
        let appLanguage = activeAppLanguageDescriptor(forCode: targetLangCode)
        let nativeDirective = nativeOutputLanguageDirective(forCode: targetLangCode)
        let instructions = """
        You refine a brief or vague user command into one crisp, specific, immediately executable natural-language prompt for MyConverter Studio.
        Rules:
        - ALWAYS reply strictly in \(appLanguage), matching the user's active writing language organically.
        - Keep it to 1 natural sentence (under 75 chars for CJK/Korean, under 18 words for European languages), with no quotes, prefixes, or explanations.
        - Tailor it to the attached file types and metadata using real Studio capabilities.
        """
        let metadataBlock = (richFileContext?.isEmpty == false) ? "\nMetadata:\n\(richFileContext!)" : ""
        let query = """
        \(nativeDirective)
        User draft: "\(trimmed)"
        Attached files: count=\(fileCount), video=\(hasVideos), image=\(hasImages), audio=\(hasAudio), pdf=\(hasPDFs), text=\(hasTextDocuments)\(metadataBlock)
        """
        guard let response = try? await LanguageModelSession(instructions: instructions).respond(
            to: query,
            generating: GenerableEnhancedPrompt.self,
            options: GenerationOptions(samplingMode: .greedy)
        ) else {
            return nil
        }
        let refined = response.content.enhancedPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        return refined.isEmpty ? nil : refined
    }
}
#else
extension StudioAgentRunner {
    nonisolated static func suggestFollowUpPrompts(
        originalPrompt: String,
        result: StudioExecutionResult
    ) async -> [String] {
        []
    }

    nonisolated static func suggestInitialPrompts(
        filenames: [String],
        hasVideos: Bool,
        hasImages: Bool,
        hasAudio: Bool,
        hasPDFs: Bool,
        hasTextDocuments: Bool,
        richFileContext: String? = nil,
        recentPrompts: [String] = [],
        onPartial: (@Sendable ([String]) -> Void)? = nil
    ) async -> [String] {
        []
    }

    nonisolated static func suggestLiveCompletions(
        partialQuery: String,
        layoutCorrectedQuery: String? = nil,
        fileCount: Int,
        hasVideos: Bool,
        hasImages: Bool,
        hasAudio: Bool,
        hasPDFs: Bool,
        hasTextDocuments: Bool,
        richFileContext: String? = nil,
        latestResultContext: String? = nil,
        typingFlowHint: String? = nil,
        recentPrompts: [String] = [],
        onPartial: (@Sendable ([String]) -> Void)? = nil
    ) async -> [String] {
        []
    }

    nonisolated static func enhancePrompt(
        draft: String,
        fileCount: Int,
        hasVideos: Bool,
        hasImages: Bool,
        hasAudio: Bool,
        hasPDFs: Bool,
        hasTextDocuments: Bool,
        richFileContext: String? = nil
    ) async -> String? {
        nil
    }
}
#endif
