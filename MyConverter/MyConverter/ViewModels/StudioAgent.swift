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
    private(set) var recoverableToolFailureCount: Int = 0
    private(set) var fullExtractedText: String = ""
    private(set) var pendingClarification: StudioClarificationRequest? = nil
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



    private func totalBytes(of files: [IntentFile]) -> Int64 {
        files.reduce(0) { sum, file in
            guard let url = file.fileURL,
                  let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) else {
                return sum
            }
            return sum + Int64(bytes)
        }
    }

    /// Probes newly generated output files on disk (exact size, delta vs input, resolution,
    /// duration, codecs, alpha, GPS, PDF pages, text schema) and flags 0-byte/missing anomalies
    /// so Apple Intelligence can self-verify user constraints before finishing.
    private func verifyProducedOutputs(_ outputs: [StudioOutputFile], inputBytes: Int64) async -> String {
        guard !outputs.isEmpty else { return "" }
        let fm = FileManager.default
        var warnings: [String] = []
        var totalOutBytes: Int64 = 0
        var intentOutputs: [IntentFile] = []

        for out in outputs {
            let path = out.url.path(percentEncoded: false)
            let attrs = try? fm.attributesOfItem(atPath: path)
            let diskBytes = (attrs?[.size] as? NSNumber)?.int64Value ?? out.sizeBytes ?? 0
            if !fm.fileExists(atPath: path) {
                warnings.append("WARNING: \(out.filename) is missing on disk.")
            } else if diskBytes == 0 {
                warnings.append("WARNING: \(out.filename) is empty (0 bytes).")
            } else {
                totalOutBytes += diskBytes
            }
            let ext = out.url.pathExtension
            let type = UTType(filenameExtension: ext) ?? .item
            intentOutputs.append(IntentFile(fileURL: out.url, filename: out.filename, type: type))
        }

        let probed = await StudioFileContextProber.buildRichContext(for: intentOutputs)
        var lines: [String] = [probed]
        if totalOutBytes > 0 {
            let sizeText = ByteCountFormatter.string(fromByteCount: totalOutBytes, countStyle: .file)
            if inputBytes > 0 {
                let pct = Int(((Double(totalOutBytes) - Double(inputBytes)) / Double(inputBytes) * 100).rounded())
                let sign = pct > 0 ? "+" : ""
                lines.append("Total output: \(sizeText) (\(sign)\(pct)% vs input)")
            } else {
                lines.append("Total output: \(sizeText)")
            }
        }
        lines.append(contentsOf: warnings)
        return lines.joined(separator: "\n")
    }

    func executeAction(
        _ action: StudioResolvedAction,
        allowGeneralRecovery: Bool = true
    ) async throws -> String {
        try Task.checkCancellation()
        let inputBytesBeforeStep = totalBytes(of: currentFiles)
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
        let liveDetail: String = {
            guard !result.outputFiles.isEmpty else { return result.summary }
            let outBytes: Int64 = result.outputFiles.reduce(0) { sum, out in
                let disk = (try? FileManager.default.attributesOfItem(atPath: out.url.path(percentEncoded: false))[.size] as? NSNumber)?.int64Value
                return sum + (disk ?? out.sizeBytes ?? 0)
            }
            guard outBytes > 0 else { return result.summary }
            let outStr = ByteCountFormatter.string(fromByteCount: outBytes, countStyle: .file)
            if inputBytesBeforeStep > 0 {
                let inStr = ByteCountFormatter.string(fromByteCount: inputBytesBeforeStep, countStyle: .file)
                let pct = Int(((Double(outBytes - inputBytesBeforeStep) / Double(inputBytesBeforeStep)) * 100).rounded())
                let sign = pct >= 0 ? "+" : ""
                return "\(result.summary) · \(inStr) → \(outStr) (\(sign)\(pct)%)"
            }
            return "\(result.summary) · \(outStr)"
        }()
        let liveStep = StudioLiveStep(
            label: result.actionLabel,
            detail: liveDetail,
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
            let verified = await verifyProducedOutputs(result.outputFiles, inputBytes: inputBytesBeforeStep)
            report += " Produced \(result.outputFiles.count) file(s).\nVerified outputs:\n\(verified)"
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
        if !savedFiles.isEmpty {
            let verified = await verifyProducedOutputs(savedFiles, inputBytes: 0)
            return "Delivered text result '\(label)' (\(content.count) chars) and saved file.\nVerified outputs:\n\(verified)"
        }
        return "Delivered text result '\(label)' (\(content.count) chars)."
    }

    func recordClarification(question: String, options: [String]) -> String {
        let cleanQuestion = question.trimmingCharacters(in: .whitespacesAndNewlines)
        var seen = Set<String>()
        let cleanOptions = options
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
            .prefix(4)
        let finalQuestion = cleanQuestion.isEmpty
            ? String(localized: "Could you clarify how you would like to proceed?")
            : cleanQuestion
        let request = StudioClarificationRequest(
            question: finalQuestion,
            options: Array(cleanOptions),
            originalPrompt: originalPrompt
        )
        pendingClarification = request
        let result = StudioExecutionResult(
            summary: finalQuestion,
            actionLabel: String(localized: "Needs Clarification"),
            systemImage: "questionmark.bubble.fill",
            textOutput: nil,
            outputFiles: [],
            completedAt: .now,
            executedSteps: [String(localized: "Needs Clarification")],
            clarification: request
        )
        let liveStep = StudioLiveStep(
            label: String(localized: "Needs Clarification"),
            detail: finalQuestion,
            systemImage: "questionmark.bubble.fill",
            durationSeconds: 0.05,
            outputCount: 0
        )
        steps.append(result)
        stepTrace.append(liveStep)
        onStepCompleted(liveStep)
        return "Clarification question shown to user with \(request.options.count) option(s). Stop calling tools now and reply with one short sentence asking them to pick an option."
    }

    func buildFinalResult(agentSummary: String?) -> StudioExecutionResult? {
        if let clarification = pendingClarification {
            return StudioExecutionResult(
                summary: clarification.question,
                actionLabel: String(localized: "Needs Clarification"),
                systemImage: "questionmark.bubble.fill",
                textOutput: nil,
                outputFiles: [],
                completedAt: .now,
                executedSteps: [String(localized: "Needs Clarification")],
                stepTrace: stepTrace,
                totalDurationSeconds: max(0.05, Date().timeIntervalSince(startedAt)),
                clarification: clarification
            )
        }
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
            return true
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

// Single-session FoundationModels tool runner (no extra Stage-1 planner round-trip)

enum StudioAgentError: LocalizedError, Sendable {
    case unsupportedOS
    case deviceNotEligible
    case appleIntelligenceNotEnabled
    case modelNotReady
    case modelUnavailable(String)
    case generationFailed(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedOS:
            return String(localized: "MyConverter Studio requires OS 27 or later.")
        case .deviceNotEligible:
            return String(localized: "This device does not support Apple Intelligence.")
        case .appleIntelligenceNotEnabled:
            return String(localized: "Apple Intelligence is turned off. Enable it in System Settings to use Studio.")
        case .modelNotReady:
            return String(localized: "Apple Intelligence on-device model is still downloading or preparing. Try again shortly.")
        case .modelUnavailable(let reason):
            return String(localized: "Apple Intelligence is currently unavailable (\(reason)).")
        case .generationFailed(let detail):
            return String(localized: "Apple Intelligence could not complete this request: \(detail)")
        }
    }
}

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
        guard #available(iOS 27.0, macOS 27.0, *) else {
            throw StudioAgentError.unsupportedOS
        }
        switch SystemLanguageModel.default.availability {
        case .available:
            break
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible:
                throw StudioAgentError.deviceNotEligible
            case .appleIntelligenceNotEnabled:
                throw StudioAgentError.appleIntelligenceNotEnabled
            case .modelNotReady:
                throw StudioAgentError.modelNotReady
            @unknown default:
                throw StudioAgentError.modelUnavailable(String(describing: reason))
            }
        }

        let workingFiles = files
        let effVideos = hasVideos
        let effImages = hasImages
        let effAudio = hasAudio
        let effPDFs = hasPDFs
        let effTextDocs = hasTextDocuments
        let effZIPs = workingFiles.contains { StudioWorkspaceModel.isZIPFile($0) }

        if !workingFiles.isEmpty {
            onPhaseChanged(.inspecting)
            onProgress(String(localized: "Inspecting attached files…"))
        }
        let richFileContext = await StudioFileContextProber.buildRichContext(for: workingFiles)
        try Task.checkCancellation()

        let context = StudioAgentContext(
            initialFiles: files,
            previousOutputFiles: previousOutputFiles,
            usePreviousOutputsInitially: false,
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
        let dynamicMaxTools = contextWindowTokens >= 8_192 ? 9 : 7
        var tools = selectTools(
            context: context,
            fileCount: workingFiles.count,
            hasVideos: effVideos,
            hasImages: effImages,
            hasAudio: effAudio,
            hasPDFs: effPDFs,
            hasTextDocuments: effTextDocs,
            hasZIPs: effZIPs,
            hasPreviousOutputs: !previousOutputFiles.isEmpty,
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
                return line
            }
            memoryBlock = "\nRecent turns:\n" + lines.joined(separator: "\n") + "\n"
        }

        let planHint = previousOutputFiles.isEmpty
            ? ""
            : "\nPrevious outputs available (\(previousOutputFiles.count)): call `manageWorkspaceFiles(operation: \"usePreviousOutputs\")` if the user refers to the previous turn's output."
        let todayFormatter = DateFormatter()
        todayFormatter.locale = Locale(identifier: "en_US_POSIX")
        todayFormatter.dateFormat = "yyyy-MM-dd (EEE)"
        let currentDateLine = todayFormatter.string(from: .now)

        let instructions = """
        You are the Apple Intelligence media conversion assistant in MyConverter Studio.
        Current date: \(currentDateLine)
        Workspace files (\(workingFiles.count)):
        \(richFileContext)\(planHint)\(memoryBlock)

        Rules:
        1. ALWAYS call the provided tools to convert, extract, compress, inspect, or process attached media files — never claim a file was converted without calling a tool.
        2. Chain multiple tools in order whenever needed (each tool automatically feeds its output files forward to the next tool while preserving complementary file types).
        3. When multiple files are attached and the user targets specific files or different actions per file, use `manageWorkspaceFiles` to select, reorder, or restore files between steps.
        4. Tool routing:
           - For format conversion or audio extraction (MP3/M4A/WAV/FLAC/Opus/MKV/WebM/MP4/MOV/AVI/GIF/APNG/etc.), use `runCustomFFmpeg` or `editAudio(operation: "extractAudio", audioFormat: ...)` — leave unmentioned options nil for Auto.
           - For multi-input `-filter_complex`, `-map` track selection, soft subtitle muxing, `-itsoffset` sync delay, ProRes/H.264 profiles, HDR-to-SDR, metadata tags, or cover art, use `runAdvancedFFmpeg` (call `inspectOrCompareMedia(operation: "inspectStreams")` first when picking a specific audio/subtitle track or language).
           - Use `editVideo`, `editAudio`, `editImages`, or `convertMedia(operation: "applyPreset")` for dedicated editing or presets.
        5. Self-verify `Verified outputs:` returned after every step against the user's requested format/extension, size, resolution, duration, and codec. If the output extension does not match what the user asked for, immediately run a corrective step with `editAudio` or `runCustomFFmpeg` before finishing.
        6. Only when a critical conversion parameter or target file is genuinely ambiguous, call `askUserClarification` with 1 short question and 2-4 clickable options in the user's language instead of guessing.
        7. After all tool calls finish, reply with one crisp sentence in the same language as the user's prompt.
        """

        // Fast streaming path for file-free format/codec Q&A
        if workingFiles.isEmpty {
            let chatInstructions = """
            You are Apple Intelligence in MyConverter Studio, a media & file conversion assistant. Current date: \(currentDateLine).\(memoryBlock)
            Answer the user's question about formats, codecs, conversion settings, or MyConverter clearly and concisely in the same language as their prompt.
            """
            let chatSession = LanguageModelSession(instructions: chatInstructions)
            let chatOptions = GenerationOptions(samplingMode: .greedy, toolCallingMode: .disallowed)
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
                // Fall through to tool-calling session
            }
        }

        let visualAttachment: (image: CGImage, filename: String)? = (effImages && SystemLanguageModel.default.capabilities.contains(.vision))
            ? loadDownscaledVisionAttachment(from: workingFiles)
            : nil

        // Pre-flight exact on-device token budget verification
        tools = await trimToolsToFitContextBudget(
            tools: tools,
            instructions: instructions,
            prompt: prompt,
            contextSize: contextWindowTokens
        )

        let requireInitialToolCall = !tools.isEmpty && !workingFiles.isEmpty
        let reasoningLevel = selectCodexReasoningLevel(
            fileCount: workingFiles.count,
            promptLength: prompt.count
        )
        let codexProfile = StudioCodexDynamicProfile(
            instructionsText: instructions,
            tools: tools,
            requireInitialToolCall: requireInitialToolCall,
            maxToolCalls: 6,
            reasoningLevel: reasoningLevel,
            onReasoningWhisper: onReasoningWhisper
        )
        let session = LanguageModelSession(profile: codexProfile)
        let agentOptions = GenerationOptions(samplingMode: .greedy)

        do {
            let response: LanguageModelSession.Response<String>
            if let visual = visualAttachment {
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

            if let whisper = extractLatestReasoningWhisper(from: session.transcript) {
                onReasoningWhisper(whisper)
            }

            if let built = await context.buildFinalResult(agentSummary: response.content) {
                return built
            }

            let directText = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
            if !directText.isEmpty {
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
            throw StudioAgentError.generationFailed(String(localized: "The on-device model returned an empty response."))
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            let primaryError = error
            if let partial = await context.buildFinalResult(agentSummary: nil) {
                if partial.outputFiles.isEmpty,
                   let rawExtracted = partial.textOutput,
                   !rawExtracted.isEmpty,
                   partial.systemImage != "sparkles" {
                    let clipped = rawExtracted.count > 3_800
                        ? String(rawExtracted.prefix(3_800)) + "\n…[truncated]"
                        : rawExtracted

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
                        let synthOptions = GenerationOptions(samplingMode: .greedy, toolCallingMode: .disallowed)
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
                        _ = try? await context.recordTextIntelligence(
                            title: String(localized: "Apple Intelligence"),
                            content: polished,
                            saveAsFile: false,
                            fileExtension: "md"
                        )
                        if let upgraded = await context.buildFinalResult(agentSummary: nil) {
                            return upgraded
                        }
                    }
                }
                return partial
            }

            // Standard LanguageModelSession recovery: bypasses DynamicProfile / .required / reasoningLevel
            // with a compact toolset (<= 3 tools) so beta DynamicProfile or context-window issues recover cleanly.
            var leanTools = selectTools(
                context: context,
                fileCount: workingFiles.count,
                hasVideos: effVideos,
                hasImages: effImages,
                hasAudio: effAudio,
                hasPDFs: effPDFs,
                hasTextDocuments: effTextDocs,
                hasZIPs: effZIPs,
                hasPreviousOutputs: !previousOutputFiles.isEmpty,
                maxTools: 3
            )
            let shortNames = workingFiles.prefix(4).map(\.filename).joined(separator: ", ")
            let compactInstructions = """
            You are MyConverter Studio AI. Files (\(workingFiles.count)): \(shortNames).
            Call the needed tool(s) to complete the request, then reply with one short sentence in the user's language.
            """
            leanTools = await trimToolsToFitContextBudget(
                tools: leanTools,
                instructions: compactInstructions,
                prompt: prompt,
                contextSize: contextWindowTokens
            )
            let retrySession = LanguageModelSession(
                tools: leanTools,
                instructions: compactInstructions
            )
            do {
                let retryResponse: LanguageModelSession.Response<String>
                if let visual = visualAttachment {
                    let multimodalPrompt = Prompt {
                        prompt
                        Attachment(visual.image).label(visual.filename)
                    }
                    do {
                        retryResponse = try await retrySession.respond(
                            to: multimodalPrompt,
                            options: GenerationOptions(samplingMode: .greedy)
                        )
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        retryResponse = try await retrySession.respond(
                            to: prompt,
                            options: GenerationOptions(samplingMode: .greedy)
                        )
                    }
                } else {
                    retryResponse = try await retrySession.respond(
                        to: prompt,
                        options: GenerationOptions(samplingMode: .greedy)
                    )
                }
                try Task.checkCancellation()
                if let built = await context.buildFinalResult(agentSummary: retryResponse.content) {
                    return built
                }
                let retryText = retryResponse.content.trimmingCharacters(in: .whitespacesAndNewlines)
                if !retryText.isEmpty {
                    return StudioExecutionResult(
                        summary: String(localized: "Answered with Apple Intelligence."),
                        actionLabel: String(localized: "Apple Intelligence"),
                        systemImage: "sparkles",
                        textOutput: retryText,
                        outputFiles: [],
                        completedAt: .now,
                        executedSteps: [String(localized: "Apple Intelligence")]
                    )
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw StudioAgentError.generationFailed(primaryError.localizedDescription)
            }
            throw StudioAgentError.generationFailed(primaryError.localizedDescription)
        }
        #else
        throw StudioAgentError.unsupportedOS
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
    /// Builds a focused, token-budgeted conversion tool list directly from attached media types
    /// without needing an extra Stage-1 planner LLM round-trip.
    private nonisolated static func selectTools(
        context: StudioAgentContext,
        fileCount: Int,
        hasVideos: Bool,
        hasImages: Bool,
        hasAudio: Bool,
        hasPDFs: Bool,
        hasTextDocuments: Bool,
        hasZIPs: Bool = false,
        hasPreviousOutputs: Bool = false,
        maxTools: Int = 8
    ) -> [any Tool] {
        var tools: [any Tool] = []
        var seenNames = Set<String>()

        func appendTool(_ tool: any Tool) {
            guard tools.count < maxTools, !seenNames.contains(tool.name) else { return }
            seenNames.insert(tool.name)
            tools.append(tool)
        }

        guard fileCount > 0 else { return tools }

        // Core conversion tools ordered by priority so context trimming preserves essentials
        if hasVideos || hasAudio || hasImages {
            appendTool(StudioCustomFFmpegTool(context: context))
        }
        if hasAudio || hasVideos {
            appendTool(StudioAudioEditTool(context: context))
        }
        if hasVideos {
            appendTool(StudioVideoEditTool(context: context))
        }
        if hasImages {
            appendTool(StudioImageEditTool(context: context))
        }
        if hasVideos || hasAudio || hasImages {
            appendTool(StudioAdvancedFFmpegTool(context: context))
        }
        appendTool(StudioMediaInspectTool(context: context))
        appendTool(StudioClarificationTool(context: context))
        if hasZIPs {
            appendTool(StudioArchiveTool(context: context))
        }
        if hasImages || hasPDFs {
            appendTool(StudioImageComposeTool(context: context))
        }
        if hasVideos {
            appendTool(StudioVideoVisualTool(context: context))
        }
        if fileCount >= 2 || hasPreviousOutputs {
            appendTool(StudioWorkspaceFilesTool(context: context))
        }
        appendTool(StudioMediaConvertTool(context: context))
        if fileCount >= 2 {
            appendTool(StudioArchiveTool(context: context))
            appendTool(StudioBatchRenameTool(context: context))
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

    /// Selects an adaptive OS 27 `ContextOptions.ReasoningLevel` from file count and prompt length.
    @available(iOS 27.0, macOS 27.0, *)
    private nonisolated static func selectCodexReasoningLevel(
        fileCount: Int,
        promptLength: Int
    ) -> ContextOptions.ReasoningLevel {
        if fileCount >= 4 || promptLength >= 160 {
            return .deep
        }
        if fileCount >= 2 || promptLength >= 65 {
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

// 1. Image Conversion & Core Editing Tool (Lean Schema)
private nonisolated struct StudioImageEditTool: Tool {
    let name = "editImages"
    let description = "Core image conversion & editing: resize/convert format (WebP/PNG/JPEG/HEIC/AVIF), smart crop or aspect-fit pad, rotate/flip, filters (mono/vivid/warm/sepia/autoEnhance/blur/sharpen), auto-enhance, 2x/4x Metal upscale, trim margins, straighten horizon, strip EXIF/GPS metadata, remove background to transparent PNG, add text/logo watermark, create App Icon set ZIP, or extract animated GIF/APNG frames."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Core image operation.", .anyOf([
            "resize", "smartCrop", "padToAspectRatio", "rotateOrFlip", "applyFilter",
            "proAutoEnhance", "upscaleEnhance", "trimMargins", "straightenHorizon",
            "stripMetadata", "removeBackground", "watermark", "overlayLogo",
            "createIconSet", "extractAnimatedFrames"
        ]))
        var operation: String

        @Guide(description: "For resize: output format.", .anyOf(["webp", "png", "jpeg", "heic", "avif"]))
        var outputFormat: String?

        @Guide(description: "For resize: target resolution (480p, 720p, 1080p, 1440p, 4K).")
        var resolution: String?

        @Guide(description: "For smartCrop or padToAspectRatio: aspect ratio.", .anyOf(["1:1", "16:9", "9:16", "4:3", "4:5"]))
        var aspectRatio: String?

        @Guide(description: "For padToAspectRatio: fill style.", .anyOf(["white", "black", "blur"]))
        var backgroundStyle: String?

        @Guide(description: "For rotateOrFlip: clockwise degrees (90, 180, 270).")
        var rotationDegrees: Int?

        @Guide(description: "For rotateOrFlip: true to flip horizontally.")
        var flipHorizontal: Bool?

        @Guide(description: "For applyFilter: filter style.", .anyOf(["mono", "vivid", "warm", "sepia", "autoEnhance", "blur", "sharpen"]))
        var filterStyle: String?

        @Guide(description: "For watermark: text to stamp.")
        var overlayText: String?

        @Guide(description: "For upscaleEnhance: scale factor (2 or 4).")
        var scaleFactor: Int?
    }

    func call(arguments: Arguments) async throws -> String {
        let action: StudioResolvedAction
        switch arguments.operation {
        case "createIconSet":
            action = .createAppIconSet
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
        case "stripMetadata":
            action = .stripMetadata(format: .jpeg)
        case "proAutoEnhance":
            action = .proAutoEnhanceImages
        case "extractAnimatedFrames":
            action = .extractAnimatedImageFrames(maxFrames: 12)
        case "watermark":
            let text = arguments.overlayText?.trimmingCharacters(in: .whitespacesAndNewlines)
            action = .watermarkImages(text: (text?.isEmpty == false) ? text! : "MyConverter Studio")
        case "overlayLogo":
            action = .overlayLogoOnImages(corner: "bottomRight")
        case "upscaleEnhance":
            let factor = Double(arguments.scaleFactor ?? 2)
            action = .upscaleImages(scaleFactor: max(1.5, min(factor, 4.0)), denoise: true)
        case "trimMargins":
            action = .trimImageMargins
        case "straightenHorizon":
            action = .straightenHorizon
        case "removeBackground":
            action = .removeBackground(cropToSubject: false)
        default:
            let res = StudioAgentParsing.resolution(from: arguments.resolution) ?? .fhd1080p
            let fmt = ImageOutputFormatChoice(rawValue: arguments.outputFormat?.lowercased() ?? "") ?? .webp
            action = .resizeImages(resolution: res, format: fmt, quality: .high)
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

// 3. Video Editing Tool (Core Editing, Framing, Overlays & Audio Mixing)
private nonisolated struct StudioVideoEditTool: Tool {
    let name = "editVideo"
    let description = "Core video editing: auto-crop black letterbox bars (autoCropBlackBars), lossless keyframe split every N seconds (losslessSegmentSplit), jump-cut silent pauses (removeSilence), compress under target MB, trim, splitEqualClips, speed, loop, reverse, boomerang, filters, fade, text/subtitle burn, logo overlay, mute, rotate/flip, reframe/crop 9:16/1:1/4:5/16:9, lossless remux, GIF, merge, split-screen, PiP, muxWithAudio, or mixBackgroundMusic."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Core video editing operation.", .anyOf([
            "autoCropBlackBars", "losslessSegmentSplit", "removeSilence", "compressToTargetMB",
            "trim", "splitEqualClips", "changeSpeed", "loopVideo", "reverseVideo", "createBoomerang",
            "applyFilter", "fadeInOut", "addTextOverlay", "burnSubtitles", "overlayLogo", "mute",
            "rotate", "flipHorizontal", "reframeAspectRatio", "cropAspectRatio", "remux", "createGIF",
            "mergeClips", "splitScreenCompare", "pictureInPicture", "muxWithAudio", "mixBackgroundMusic"
        ]))
        var operation: String

        @Guide(description: "For fadeInOut: fade-in duration in seconds (default 1.0).")
        var fadeInSeconds: Double?

        @Guide(description: "For fadeInOut: fade-out duration in seconds (default 1.5).")
        var fadeOutSeconds: Double?

        @Guide(description: "For pictureInPicture or overlayLogo: corner placement.", .anyOf([
            "bottomRight", "bottomLeft", "topRight", "topLeft"
        ]))
        var pipCorner: String?

        @Guide(description: "For applyFilter: GPU video filter style.", .anyOf([
            "mono", "vivid", "warm", "sepia", "autoEnhance", "blur", "sharpen"
        ]))
        var filterStyle: String?

        @Guide(description: "For splitEqualClips: clip count (2-6). For losslessSegmentSplit: segment duration in seconds (e.g. 30, 60).")
        var segmentCount: Int?

        @Guide(description: "For addTextOverlay: caption, title, or watermark text.")
        var overlayText: String?

        @Guide(description: "For addTextOverlay: vertical placement.", .anyOf(["top", "center", "bottom"]))
        var overlayPosition: String?

        @Guide(description: "For loopVideo: repeat count (2 to 10, default 3).")
        var loopCount: Int?

        @Guide(description: "For mixBackgroundMusic: background music volume (0.05 to 1.0, default 0.22).")
        var musicVolume: Double?

        @Guide(description: "For compressToTargetMB: target size in MB (e.g. 10, 25).")
        var targetSizeMB: Double?

        @Guide(description: "For trim: start time in seconds.")
        var startSeconds: Double?

        @Guide(description: "For trim: end time in seconds.")
        var endSeconds: Double?

        @Guide(description: "For changeSpeed: speed multiplier (0.25 to 4.0).")
        var speedMultiplier: Double?

        @Guide(description: "For rotate: clockwise degrees (90, 180, or 270).")
        var rotationDegrees: Int?

        @Guide(description: "For reframeAspectRatio or cropAspectRatio: target aspect ratio.", .anyOf(["9:16", "1:1", "4:5", "16:9"]))
        var aspectRatio: String?

        @Guide(description: "For reframeAspectRatio: background fill style.", .anyOf(["blur", "black", "white"]))
        var backgroundStyle: String?

        @Guide(description: "For remux: target container.", .anyOf(["mp4", "mov", "mkv"]))
        var containerFormat: String?
    }

    func call(arguments: Arguments) async throws -> String {
        let action: StudioResolvedAction
        switch arguments.operation {
        case "autoCropBlackBars":
            action = .autoCropBlackBars
        case "losslessSegmentSplit":
            action = .losslessSegmentSplit(segmentSeconds: max(2, min(arguments.segmentCount ?? 30, 3600)))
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

// 5. Audio Editing Tool (Core Audio Editing, Format Conversion & Analysis)
private nonisolated struct StudioAudioEditTool: Tool {
    let name = "editAudio"
    let description = "Core audio editing & analysis: extract or convert audio (MP3/M4A/FLAC/WAV/Opus), create iPhone ringtone (.m4r, max 30s), trim clip, adjust playback speed (0.5x-2.0x), loop 2-10x, split into 2-6 equal parts, normalize loudness, auto-trim silence, merge clips end-to-end or with DJ crossfade, adjust volume/fade-in/fade-out, enhance spoken voice clarity, analyze loudness/LUFS & 3-band FFT spectrum (analyzeAudioSpectrum), classify sound events with Apple SoundAnalysis (classifyAudioSounds) or extract sound highlight (extractSoundHighlight), render waveform PNG or 1080p waveform MP4 video, or apply podcast voice preset."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Core audio operation.", .anyOf([
            "extractAudio", "createRingtoneM4R", "trimAudio", "changeAudioSpeed", "loopAudio",
            "splitEqualClips", "normalizeLoudness", "trimSilence", "mergeAudio", "crossfadeMergeAudio",
            "adjustVolumeOrFade", "enhanceVoice", "analyzeAudioSpectrum", "classifyAudioSounds",
            "extractSoundHighlight", "renderWaveformPNG", "createWaveformVideo", "podcastPreset"
        ]))
        var operation: String

        @Guide(description: "For extractAudio: target audio format.", .anyOf(["mp3", "m4a", "flac", "wav", "opus"]))
        var audioFormat: String?

        @Guide(description: "For trimAudio or createRingtoneM4R: start time in seconds.")
        var startSeconds: Double?

        @Guide(description: "For trimAudio or createRingtoneM4R: end time in seconds (ringtones cap at 30s).")
        var endSeconds: Double?

        @Guide(description: "For changeAudioSpeed: playback speed multiplier (0.5 to 2.0).")
        var speedMultiplier: Double?

        @Guide(description: "For loopAudio (2-10 repeats) or splitEqualClips (2-6 parts).")
        var repeatOrSegmentCount: Int?

        @Guide(description: "For crossfadeMergeAudio: crossfade overlap in seconds (0.5 to 8.0, default 2.5).")
        var crossfadeSeconds: Double?

        @Guide(description: "For adjustVolumeOrFade: volume multiplier (0.2 to 2.0, default 1.0).")
        var volumeMultiplier: Double?

        @Guide(description: "For adjustVolumeOrFade: fade-in seconds (default 0).")
        var fadeInSeconds: Double?

        @Guide(description: "For adjustVolumeOrFade: fade-out seconds (default 0).")
        var fadeOutSeconds: Double?

        @Guide(description: "For renderWaveformPNG / createWaveformVideo: title. For extractSoundHighlight: target sound hint.")
        var titleOrSoundHint: String?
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
            action = .loopAudio(repeatCount: max(2, min(arguments.repeatOrSegmentCount ?? 3, 10)))
        case "splitEqualClips":
            action = .splitAudioIntoEqualClips(segmentCount: max(2, min(arguments.repeatOrSegmentCount ?? 2, 6)))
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
            action = .renderAudioWaveformPNG(title: arguments.titleOrSoundHint)
        case "createWaveformVideo":
            action = .createWaveformVideo(title: arguments.titleOrSoundHint)
        case "classifyAudioSounds":
            action = .classifyAudioSounds
        case "extractSoundHighlight":
            action = .extractSoundEventHighlightClip(targetSoundHint: arguments.titleOrSoundHint)
        case "podcastPreset":
            action = .applyPreset(preset: .podcastVoice)
        default:
            let fmt = AudioOutputFormatChoice(rawValue: arguments.audioFormat?.lowercased() ?? "") ?? .m4a
            action = .extractAudio(format: fmt)
        }
        return try await context.executeAction(action)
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

// 10. Media Inspection, Comparison, Photo EXIF & SHA-256 Checksum Tool
private nonisolated struct StudioMediaInspectTool: Tool {
    let name = "inspectOrCompareMedia"
    let description = "Inspect codecs/resolution/HDR/duration (inspectBatch); inspect exact FFmpeg stream indices (0:v:0, 0:a:0, 0:s:0), language tags, metadata, and chapters before -map (inspectStreams); measure objective SSIM/PSNR video quality between 2 videos (compareQualitySSIM); inspect photo EXIF/GPS (inspectPhotoEXIF); extract semantic tags (tagContent); compare 2 files side-by-side (compareFiles); check format compatibility (checkCompatibility); or compute SHA-256 checksums (computeChecksums)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Inspection operation.", .anyOf([
            "inspectBatch", "inspectStreams", "compareQualitySSIM", "inspectPhotoEXIF", "tagContent", "compareFiles", "checkCompatibility", "computeChecksums"
        ]))
        var operation: String

        @Guide(description: "For checkCompatibility: target format extension (e.g. mp4, webp, flac).")
        var targetFormat: String?
    }

    func call(arguments: Arguments) async throws -> String {
        let action: StudioResolvedAction
        switch arguments.operation {
        case "inspectStreams":
            action = .inspectStreams
        case "compareQualitySSIM":
            action = .compareVideoQualitySSIM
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
    let description = "Apply a named use-case preset (Discord, YouTube, Apple HEVC, WebP, Podcast, Lossless) or convert a mixed batch of videos, images, and audio together. For specific format conversions or extracting MP3/WAV/FLAC audio from video, use runCustomFFmpeg or editAudio instead."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Preset or mixed-batch operation.", .anyOf([
            "applyPreset", "convertMixedBatch"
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
        case "convertMixedBatch":
            let vFmt = VideoOutputFormatChoice(rawValue: arguments.videoFormat?.lowercased() ?? "") ?? .mp4
            let iFmt = ImageOutputFormatChoice(rawValue: arguments.imageFormat?.lowercased() ?? "") ?? .webp
            let aFmt = AudioOutputFormatChoice(rawValue: arguments.audioFormat?.lowercased() ?? "") ?? .m4a
            action = .convertMixedBatch(videoFormat: vFmt, imageFormat: iFmt, audioFormat: aFmt)
        default:
            let preset = ConversionUseCasePreset(rawValue: arguments.preset ?? "") ?? .discordCompact
            action = .applyPreset(preset: preset)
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
    let description = "Fast, lean FFmpeg converter for any video/audio/image format (mp4, mov, mkv, webm, avi, flv, wmv, mxf, 3gp, ts, gif, apng, mp3, m4a, m4r, wav, flac, opus, ogg, aiff, caf, ac3, png, jpg, webp): codec, quality (1-100), bitrate, FPS, sample rate, channels, trim, and -vf/-af filters. Leave unmentioned options nil for Auto."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Output extension without dot (mp4, mov, mkv, webm, avi, flv, wmv, mxf, 3gp, ts, gif, apng, mp3, m4a, m4r, wav, flac, opus, ogg, aiff, caf, ac3, png, jpg, webp).")
        var outputExtension: String

        @Guide(description: "Optional video codec (h264_videotoolbox, hevc_videotoolbox, prores_videotoolbox, libvpx-vp9, libsvtav1, copy).")
        var videoCodec: String?

        @Guide(description: "Optional audio codec (aac, libmp3lame, flac, libopus, alac, ac3, pcm_s16le, copy).")
        var audioCodec: String?

        @Guide(description: "Optional quality 1-100 (higher = better).")
        var quality: Int?

        @Guide(description: "Optional video bitrate in kbps.")
        var videoBitrateKbps: Int?

        @Guide(description: "Optional audio bitrate in kbps (e.g. 128, 192, 320).")
        var audioBitrateKbps: Int?

        @Guide(description: "Optional output FPS (e.g. 24, 30, 60).")
        var frameRate: Double?

        @Guide(description: "Optional audio sample rate Hz (44100, 48000, 16000).")
        var sampleRateHz: Int?

        @Guide(description: "Optional audio channels (1 mono, 2 stereo).")
        var audioChannels: Int?

        @Guide(description: "Optional start offset in seconds (-ss).")
        var startSeconds: Double?

        @Guide(description: "Optional clip duration in seconds (-t).")
        var durationSeconds: Double?

        @Guide(description: "Optional FFmpeg -vf video filter (e.g. 'scale=1280:-2', 'bwdif', 'hflip').")
        var videoFilter: String?

        @Guide(description: "Optional FFmpeg -af audio filter (e.g. 'loudnorm', 'volume=1.5').")
        var audioFilter: String?

        @Guide(description: "True to strip audio (-an).")
        var disableAudio: Bool?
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
            quality: arguments.quality,
            sampleRateHz: arguments.sampleRateHz,
            audioChannels: arguments.audioChannels,
            frameRate: arguments.frameRate,
            startSeconds: arguments.startSeconds,
            durationSeconds: arguments.durationSeconds,
            disableAudio: arguments.disableAudio ?? false
        )
        return try await context.executeCustomFFmpegWithRecovery(request)
    }
}

private nonisolated struct StudioAdvancedFFmpegTool: Tool {
    let name = "runAdvancedFFmpeg"
    let description = "Advanced FFmpeg pipeline for multi-input -filter_complex compositing, explicit stream -map track selection, embedded subtitle extraction (.srt/.vtt/.ass), soft subtitle muxing with language tags, audio/subtitle sync delay (-itsoffset), ProRes/H.264 profiles, HDR-to-SDR tone-mapping, metadata editing/stripping, and album cover art embedding."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Output extension without dot (mp4, mov, mkv, webm, mp3, m4a, flac, srt, vtt, ass, etc.).")
        var outputExtension: String

        @Guide(description: "Optional multi-input -filter_complex graph (e.g. '[0:v][1:v]overlay=20:20[outv]').")
        var filterComplex: String?

        @Guide(description: "Optional -map stream selectors (e.g. ['0:v:0', '0:a:1'] or ['0:s:0']).")
        var mapStreams: [String]?

        @Guide(description: "Optional video codec (h264_videotoolbox, hevc_videotoolbox, prores_videotoolbox, copy).")
        var videoCodec: String?

        @Guide(description: "Optional encoder profile: ProRes (proxy, lt, 422, hq, 4444) or H.264/HEVC (baseline, main, high, main10).")
        var videoProfile: String?

        @Guide(description: "Optional audio codec (aac, libmp3lame, flac, libopus, alac, ac3, copy).")
        var audioCodec: String?

        @Guide(description: "Optional soft subtitle codec (mov_text, srt, ass, webvtt, copy).")
        var subtitleCodec: String?

        @Guide(description: "Optional 3-letter ISO subtitle language (kor, eng, jpn).")
        var subtitleLanguage: String?

        @Guide(description: "Optional audio sync offset seconds (-itsoffset; + delays, - advances).")
        var audioDelaySeconds: Double?

        @Guide(description: "Optional subtitle sync offset seconds (-itsoffset).")
        var subtitleDelaySeconds: Double?

        @Guide(description: "Optional pixel format (e.g. yuv420p).")
        var pixelFormat: String?

        @Guide(description: "True to tone-map HDR video to SDR (BT.709 yuv420p).")
        var toneMapHDRToSDR: Bool?

        @Guide(description: "True to strip all container metadata (-map_metadata -1).")
        var stripMetadata: Bool?

        @Guide(description: "Optional metadata tags separated by ';' (e.g. 'title=Song; artist=IU; album=Palette; date=2017').")
        var metadataTags: String?

        @Guide(description: "True to attach accompanying image file as album cover art (attached_pic).")
        var attachCoverArt: Bool?

        @Guide(description: "True to strip embedded subtitle streams (-sn).")
        var disableSubtitles: Bool?
    }

    func call(arguments: Arguments) async throws -> String {
        let request = StudioCustomFFmpegRequest(
            outputExtension: arguments.outputExtension,
            filterComplex: arguments.filterComplex,
            mapStreams: arguments.mapStreams,
            videoCodec: arguments.videoCodec,
            videoProfile: arguments.videoProfile,
            audioCodec: arguments.audioCodec,
            subtitleCodec: arguments.subtitleCodec,
            subtitleLanguage: arguments.subtitleLanguage,
            audioDelaySeconds: arguments.audioDelaySeconds,
            subtitleDelaySeconds: arguments.subtitleDelaySeconds,
            pixelFormat: arguments.pixelFormat,
            toneMapHDRToSDR: arguments.toneMapHDRToSDR ?? false,
            stripMetadata: arguments.stripMetadata ?? false,
            metadataTags: arguments.metadataTags,
            attachCoverArt: arguments.attachCoverArt ?? false,
            disableSubtitles: arguments.disableSubtitles ?? false
        )
        return try await context.executeCustomFFmpegWithRecovery(request)
    }
}

/// Interactive clarification tool allowing the on-device agent to ask 1 brief question with
/// 2-4 clickable options when a critical detail (target file, format, ratio, language) is ambiguous.
private nonisolated struct StudioClarificationTool: Tool {
    let name = "askUserClarification"
    let description = "Ask the user 1 brief clarifying question with 2 to 4 concrete clickable options ONLY when a critical detail is genuinely ambiguous (such as which attached file to process, target format, aspect ratio, or language) and cannot be safely inferred. Do NOT call for clear requests."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "One short, clear clarifying question in the exact same language as the user's prompt.")
        var question: String

        @Guide(description: "2 to 4 concise, ready-to-pick answer options in the user's language.")
        var options: [String]
    }

    func call(arguments: Arguments) async throws -> String {
        await context.recordClarification(
            question: arguments.question,
            options: arguments.options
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
    /// Single source of truth describing ONLY the media conversion & FFmpeg capabilities
    /// actually implemented in Studio's current tools, preventing hallucinated suggestions
    /// (such as speech-to-text subtitle generation, translation, OCR, or summarization).
    private nonisolated static func supportedCapabilitiesSummary(
        hasVideos: Bool,
        hasImages: Bool,
        hasAudio: Bool
    ) -> String {
        var lines: [String] = []
        if hasVideos {
            lines.append("Video & FFmpeg: convert/remux container (MP4, MOV, MKV, WebM, AVI, FLV, WMV, MXF, TS, GIF, APNG), choose codec/profile (H.264, HEVC, ProRes Proxy/LT/422/HQ/4444, VP9, AV1), compress under target MB, adjust resolution/FPS/bitrate/quality, HDR-to-SDR tone-mapping, extract audio (MP3, M4A, WAV, FLAC, Opus, M4R ringtone), trim, lossless keyframe split every N seconds, remove silent pauses, auto-crop black letterbox bars, speed/reverse/loop/boomerang, reframe/crop 9:16 or 1:1, rotate/flip, mute, fade in/out, extract embedded subtitles (.srt/.vtt/.ass) or mux attached subtitle files, adjust audio sync delay, inspect streams/tracks/chapters, compare SSIM/PSNR quality (2 videos), extract thumbnails/storyboard.")
        }
        if hasAudio {
            lines.append("Audio & FFmpeg: convert format (MP3, M4A, M4R ringtone, WAV, FLAC, Opus, OGG, AIFF, CAF, AC3), adjust bitrate/sample-rate/mono/stereo, trim, split, merge/crossfade, normalize loudness, trim silence, enhance voice, speed/loop, edit metadata tags or strip metadata, attach cover art image, render waveform PNG/video, inspect streams/codecs.")
        }
        if hasImages {
            lines.append("Image: convert/resize format (WebP, PNG, JPEG, HEIC, AVIF), smart crop or aspect-fit pad (1:1, 16:9, 9:16, 4:5), rotate/flip, remove background to transparent PNG, 2x/4x upscale, auto-enhance/filters, trim margins, straighten horizon, strip EXIF/GPS metadata, inspect EXIF/GPS, add watermark, combine into PDF/GIF/collage/slideshow, create App Icon set ZIP.")
        }
        if lines.isEmpty {
            lines.append("General: convert media formats (MP4, MKV, WebM, MOV, GIF, MP3, M4A, FLAC, WAV, Opus, WebP, PNG, JPEG, HEIC, AVIF), inspect codecs/streams/EXIF/checksums, ZIP archive/extract, batch rename.")
        }
        lines.append("STRICTLY FORBIDDEN (never suggest): speech-to-text or generating/creating new subtitles from speech, translating text/subtitles, summarizing documents/videos, OCR text extraction, AI voiceover/podcast/slides/Kanban/3D.")
        return lines.joined(separator: "\n")
    }

    @Generable(description: "3 distinct, format-aware follow-up Studio commands spanning 3 different directions.")
    fileprivate struct GenerableCategorizedFollowUps {
        @Guide(description: "Direction 1 — Convert to another media format/codec, extract audio, or compress smaller.")
        var optimizeOrConvert: String

        @Guide(description: "Direction 2 — Edit, trim, crop/reframe, adjust speed/FPS/loudness, or inspect streams/EXIF.")
        var enhanceOrTransform: String

        @Guide(description: "Direction 3 — Strip metadata/GPS, apply watermark, bundle as ZIP, or optimize for sharing.")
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
        let outHasVideo = result.outputFiles.contains { ["mp4", "mov", "mkv", "webm", "avi", "flv", "wmv", "mxf", "ts", "gif"].contains($0.fileExtension.lowercased()) }
        let outHasAudio = result.outputFiles.contains { ["mp3", "m4a", "m4r", "wav", "flac", "opus", "ogg", "aac", "aiff", "caf", "ac3"].contains($0.fileExtension.lowercased()) }
        let outHasImage = result.outputFiles.contains { ["png", "jpg", "jpeg", "webp", "heic", "avif", "tiff", "bmp"].contains($0.fileExtension.lowercased()) }
        let caps = supportedCapabilitiesSummary(hasVideos: outHasVideo, hasImages: outHasImage, hasAudio: outHasAudio)
        let instructions = """
        You suggest 3 genuinely diverse, immediately executable natural-language follow-up commands for MyConverter Studio.
        Rules:
        - ALWAYS write every suggestion strictly in \(appLanguage), matching the user's active workflow language seamlessly.
        - Keep each suggestion to one short, natural sentence (under 45 characters for CJK/Korean, under 9 words for European languages), with no icons, bullets, or numbering.
        - NEVER include raw filenames.
        - Make all 3 suggestions meaningfully DIFFERENT from each other and from the original prompt.
        - Suggest ONLY capabilities listed below:
        \(caps)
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

    @Generable(description: "4 diverse Studio media conversion & FFmpeg workflow suggestions spanning 4 distinct categories.")
    fileprivate struct GenerableCategorizedInitialPrompts {
        @Guide(description: "Category 1 — Format/codec conversion or compression (e.g. convert to MKV/WebM/HEVC/WebP, compress under 10MB, extract MP3/FLAC).")
        var optimizationOrConversion: String

        @Guide(description: "Category 2 — Stream/track/codec inspection, EXIF/GPS inspection, or quality/file comparison.")
        var intelligenceOrLanguage: String

        @Guide(description: "Category 3 — FFmpeg/media edit (9:16 reframe, auto-crop black bars, trim/split, GIF, HDR-to-SDR, normalize loudness, remove background, 2x upscale).")
        var creativeOrVisual: String

        @Guide(description: "Category 4 — Practical 2-step conversion/FFmpeg workflow or metadata cleanup (e.g. strip metadata + convert, cut silence + compress, remove bg + resize WebP).")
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
        let caps = supportedCapabilitiesSummary(hasVideos: hasVideos, hasImages: hasImages, hasAudio: hasAudio)
        let instructions = """
        You suggest 4 diverse, immediately executable natural-language media conversion & FFmpeg commands for MyConverter Studio tailored to the attached file metadata.
        Rules:
        - ALWAYS write every suggestion strictly in \(appLanguage). Never copy English phrases from these instructions.
        - Keep each suggestion to one crisp, single-line natural sentence (under 46 characters for CJK/Korean, under 10 words for European languages), with NO icons, bullets, or numbering.
        - NEVER include raw filenames.
        - NEVER suggest converting a single file to the exact same format it already has.
        - Suggest ONLY real capabilities listed below (every suggestion must be 100% executable by Studio tools):
        \(caps)\(avoidBlock)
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
        let caps = supportedCapabilitiesSummary(hasVideos: hasVideos, hasImages: hasImages, hasAudio: hasAudio)
        let instructions = """
        You generate 3 complementary, immediately executable natural-language Studio conversion/FFmpeg commands from the user's partial input:
        1) directCompletion: completes the user's exact conversion/edit intent crisply.
        2) chainedWorkflowExpansion: elevates the user's intent into a practical 2-step conversion/FFmpeg workflow.
        3) creativeAlternative: offers a distinct format, compression, or metadata-safe alternative.
        Rules:
        - ALWAYS write ALL 3 suggestions strictly in \(appLanguage), matching the user's natural typing language.
        - Keep each to one natural sentence (under 50 chars for CJK/Korean, under 11 words for European languages), with NO icons, bullets, numbering, or quotes.
        - NEVER include raw filenames. Suggest ONLY capabilities listed below (never suggest unsupported features like generating subtitles from speech, translating, summarizing, or OCR):
        \(caps)\(avoidBlock)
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
        let caps = supportedCapabilitiesSummary(hasVideos: hasVideos, hasImages: hasImages, hasAudio: hasAudio)
        let instructions = """
        You refine a brief or vague user command into one crisp, specific, immediately executable natural-language media conversion/FFmpeg prompt for MyConverter Studio.
        Rules:
        - ALWAYS reply strictly in \(appLanguage), matching the user's active writing language organically.
        - Keep it to 1 natural sentence (under 75 chars for CJK/Korean, under 18 words for European languages), with no quotes, prefixes, or explanations.
        - Use ONLY real capabilities listed below (never add unsupported features like generating subtitles from speech, translating, summarizing, or OCR):
        \(caps)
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
