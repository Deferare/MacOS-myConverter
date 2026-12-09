import AppIntents
import AVFoundation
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

// MARK: - On-Device LanguageModel Provider (100% Local, Zero Cloud / Zero PCC)

/// On-device Apple Intelligence availability state for Studio UI & App Intents
/// (100% local `SystemLanguageModel.default`, zero cloud / zero Private Cloud Compute).
nonisolated enum StudioOnDeviceModelAvailability: Equatable, Sendable {
    case available
    case appleIntelligenceNotEnabled
    case modelNotReady
    case deviceNotEligible
    case unavailable
}

#if canImport(FoundationModels)
/// Local-only model provider built on Apple's `LanguageModel` protocol.
/// Defaults to Apple's on-device `SystemLanguageModel.default` with zero network or
/// Private Cloud Compute usage, while providing a clean protocol seam for future local
/// on-device `LanguageModel` backends (e.g. `MLXLanguageModel` or `CoreAILanguageModel`).
enum StudioOnDeviceModelProvider {
    nonisolated static var primaryModel: SystemLanguageModel {
        SystemLanguageModel.default
    }

    /// On-device model configured with `.permissiveContentTransformations` guardrails
    /// for summarizing, translating, or transforming user-supplied media transcripts,
    /// OCR text, and documents without false-positive refusals. Still 100% local.
    nonisolated static var permissiveContentModel: SystemLanguageModel {
        let permissive = SystemLanguageModel(
            useCase: .general,
            guardrails: .permissiveContentTransformations
        )
        if case .available = permissive.availability {
            return permissive
        }
        return SystemLanguageModel.default
    }

    @available(iOS 27.0, macOS 27.0, *)
    nonisolated static var localLanguageModel: any LanguageModel {
        SystemLanguageModel.default
    }

    @available(iOS 27.0, macOS 27.0, *)
    nonisolated static var permissiveLocalLanguageModel: any LanguageModel {
        permissiveContentModel
    }

    nonisolated static var contextSizeTokens: Int {
        primaryModel.contextSize
    }

    @available(iOS 27.0, macOS 27.0, *)
    nonisolated static var supportsVisionInput: Bool {
        localLanguageModel.capabilities.contains(.vision)
    }

    @available(iOS 27.0, macOS 27.0, *)
    nonisolated static var supportsReasoning: Bool {
        localLanguageModel.capabilities.contains(.reasoning)
    }

    @available(iOS 27.0, macOS 27.0, *)
    nonisolated static var supportsToolCalling: Bool {
        localLanguageModel.capabilities.contains(.toolCalling)
    }

    @available(iOS 27.0, macOS 27.0, *)
    nonisolated static var supportsGuidedGeneration: Bool {
        localLanguageModel.capabilities.contains(.guidedGeneration)
    }

    @available(iOS 27.0, macOS 27.0, *)
    nonisolated static var isAdvancedOnDeviceVariant: Bool {
        primaryModel.variant == .coreAdvanced3
    }

    nonisolated static func verifyAvailability() throws {
        switch primaryModel.availability {
        case .available:
            return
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
    }

    nonisolated static func makeSession(
        model: SystemLanguageModel = .default,
        instructions: String
    ) -> LanguageModelSession {
        LanguageModelSession(model: model, instructions: instructions)
    }

    @available(iOS 27.0, macOS 27.0, *)
    nonisolated static func makeSession<M: LanguageModel>(
        model: M,
        instructions: String
    ) -> LanguageModelSession {
        LanguageModelSession(model: model, dynamicInstructions: Instructions(instructions))
    }

    /// Creates a 100% on-device session routed through `localLanguageModel` (`any LanguageModel`)
    /// on OS 27+ (zero cloud / zero Private Cloud Compute) for recommendations, autocomplete,
    /// follow-ups, and prompt enhancement.
    nonisolated static func makeLocalSession(
        instructions: String
    ) -> LanguageModelSession {
        if #available(iOS 27.0, macOS 27.0, *) {
            return makeSession(model: localLanguageModel, instructions: instructions)
        }
        return makeSession(model: primaryModel, instructions: instructions)
    }

    /// Current local on-device Apple Intelligence availability status for Studio.
    nonisolated static var availability: StudioOnDeviceModelAvailability {
        switch primaryModel.availability {
        case .available:
            return .available
        case .unavailable(let reason):
            switch reason {
            case .appleIntelligenceNotEnabled:
                return .appleIntelligenceNotEnabled
            case .modelNotReady:
                return .modelNotReady
            case .deviceNotEligible:
                return .deviceNotEligible
            @unknown default:
                return .unavailable
            }
        }
    }

    /// True when the local on-device Apple Intelligence model is ready for Studio inference.
    nonisolated static var isAvailable: Bool {
        availability == .available
    }

    /// Creates a 100% on-device session routed through `permissiveLocalLanguageModel` (`any LanguageModel`)
    /// on OS 27+ for summarizing, translating, or transforming user-supplied transcripts and documents.
    nonisolated static func makePermissiveLocalSession(
        instructions: String = ""
    ) -> LanguageModelSession {
        if #available(iOS 27.0, macOS 27.0, *) {
            return makeSession(model: permissiveLocalLanguageModel, instructions: instructions)
        }
        return makeSession(model: permissiveContentModel, instructions: instructions)
    }

    /// Creates a 100% on-device session using Apple's specialized `.contentTagging` adapter
    /// when available (falling back to `permissiveLocalLanguageModel` when `allowGeneralFallback` is true).
    nonisolated static func makeContentTaggingSession(
        instructions: String,
        allowGeneralFallback: Bool = true
    ) -> LanguageModelSession? {
        let taggingModel = SystemLanguageModel(useCase: .contentTagging)
        if case .available = taggingModel.availability {
            if #available(iOS 27.0, macOS 27.0, *) {
                return makeSession(model: taggingModel, instructions: instructions)
            }
            return makeSession(model: taggingModel, instructions: instructions)
        }
        guard allowGeneralFallback, isAvailable else { return nil }
        return makePermissiveLocalSession(instructions: instructions)
    }

    @available(iOS 26.4, macOS 26.4, *)
    nonisolated static func tokenCount(for instructions: Instructions) async -> Int? {
        try? await primaryModel.tokenCount(for: instructions)
    }

    @available(iOS 26.4, macOS 26.4, *)
    nonisolated static func tokenCount(for prompt: String) async -> Int? {
        try? await primaryModel.tokenCount(for: prompt)
    }

    @available(iOS 26.4, macOS 26.4, *)
    nonisolated static func tokenCount(for tools: [any Tool]) async -> Int? {
        try? await primaryModel.tokenCount(for: tools)
    }

    @available(iOS 27.0, macOS 27.0, *)
    nonisolated static func makeDynamicSession<P: LanguageModelSession.DynamicProfile>(
        profile: sending P
    ) -> LanguageModelSession {
        LanguageModelSession(profile: profile)
    }
}
#endif


// MARK: - Studio Autonomous Agent Runner (100% On-Device FoundationModels + 2-Tier DynamicProfile)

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
    /// Current 100% on-device FoundationModels availability for Studio UI, ViewModel & App Intents.
    nonisolated static var onDeviceModelAvailability: StudioOnDeviceModelAvailability {
        #if canImport(FoundationModels)
        StudioOnDeviceModelProvider.availability
        #else
        .unavailable
        #endif
    }

    /// True when the 100% on-device FoundationModels backend is available for Studio.
    nonisolated static var isOnDeviceModelAvailable: Bool {
        onDeviceModelAvailability == .available
    }

    /// Shared KV-cache instruction prefix used by both `StudioSessionPrewarmer` and `StudioAgentRunner.run`
    /// so on-device Apple Silicon prewarming reuses cached prefix tokens on the first prompt.
    fileprivate nonisolated static let sharedAgentSystemHeader = "You are the on-device Apple Intelligence all-purpose file studio agent in MyConverter Studio."

    /// Runs the 100% on-device `FoundationModels` autonomous agent with a 2-Tier
    /// `LanguageModelSession.DynamicProfile`:
    /// - Tier 1 starts lean with core conversion/inspection tools + `activateMediaToolkit`.
    /// - Tier 2 dynamically mounts any Apple native media domain (`videoEdit`, `videoVisual`,
    ///   `imageEdit`, `proColorAndRAW`, `visionMedia`, `audioEdit`, `proAudioDSP`, `mediaCompose`,
    ///   `archiveAndRename`, `presetsAndBatch`) solely from the model's autonomous tool decision.
    /// Zero keyword-hardcoded routing; zero cloud / zero Private Cloud Compute.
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
        usePreviousOutputsInitially: Bool = false,
        precomputedRichFileContext: String? = nil,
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
        try StudioOnDeviceModelProvider.verifyAvailability()

        let startWithPreviousOutputs = usePreviousOutputsInitially && !previousOutputFiles.isEmpty
        let workingFiles = startWithPreviousOutputs ? previousOutputFiles : files
        let effVideos = startWithPreviousOutputs ? workingFiles.contains { StudioWorkspaceModel.isVideoFile($0) } : hasVideos
        let effImages = startWithPreviousOutputs ? workingFiles.contains { StudioWorkspaceModel.isImageFile($0) } : hasImages
        let effAudio = startWithPreviousOutputs ? workingFiles.contains { StudioWorkspaceModel.isAudioFile($0) } : hasAudio
        let effPDFs = startWithPreviousOutputs ? workingFiles.contains { StudioWorkspaceModel.isPDFFile($0) } : hasPDFs
        let effZIPs = workingFiles.contains { StudioWorkspaceModel.isZIPFile($0) }
        let effTextDocs = startWithPreviousOutputs ? workingFiles.contains { StudioWorkspaceModel.isTextDocumentFile($0) } : hasTextDocuments

        var attachedKinds = Set<StudioMediaKind>()
        if effVideos { attachedKinds.insert(.video) }
        if effImages { attachedKinds.insert(.image) }
        if effAudio { attachedKinds.insert(.audio) }
        if effPDFs { attachedKinds.insert(.pdf) }
        if effZIPs { attachedKinds.insert(.zip) }
        if effTextDocs { attachedKinds.insert(.text) }

        let trimmedPrecomputed = startWithPreviousOutputs ? nil : precomputedRichFileContext?.trimmingCharacters(in: .whitespacesAndNewlines)
        let richFileContext: String
        if let trimmedPrecomputed, !trimmedPrecomputed.isEmpty, !workingFiles.isEmpty {
            richFileContext = trimmedPrecomputed
        } else {
            if !workingFiles.isEmpty {
                onPhaseChanged(.inspecting)
                onProgress(String(localized: "Inspecting attached files…"))
            }
            richFileContext = await StudioFileContextProber.buildRichContext(for: workingFiles)
        }
        try Task.checkCancellation()

        let context = StudioAgentContext(
            initialFiles: files,
            previousOutputFiles: previousOutputFiles,
            usePreviousOutputsInitially: startWithPreviousOutputs,
            originalPrompt: prompt,
            onProgress: onProgress,
            onPhaseChanged: onPhaseChanged,
            onStepStarted: onStepStarted,
            onSubProgress: onSubProgress,
            onStepCompleted: onStepCompleted,
            onStreamingText: onStreamingText
        )
        onPhaseChanged(.executing)

        let contextWindowTokens = StudioOnDeviceModelProvider.contextSizeTokens
        let todayFormatter = DateFormatter()
        todayFormatter.locale = Locale(identifier: "en_US_POSIX")
        todayFormatter.dateFormat = "yyyy-MM-dd (EEE)"
        let currentDateLine = todayFormatter.string(from: .now)

        let memoryBlock: String
        if recentTurns.isEmpty {
            memoryBlock = ""
        } else {
            let lines = recentTurns.suffix(2).map { turn -> String in
                let clippedPrompt = turn.userPrompt.count > 100 ? String(turn.userPrompt.prefix(100)) + "…" : turn.userPrompt
                let clippedSummary = turn.summary.count > 140 ? String(turn.summary.prefix(140)) + "…" : turn.summary
                var line = "- Previous: \"\(clippedPrompt)\" -> \(turn.actionLabel): \(clippedSummary)"
                if !turn.outputFilenames.isEmpty {
                    line += " [outputs: \(turn.outputFilenames.prefix(3).joined(separator: ", "))]"
                }
                return line
            }
            memoryBlock = "\nRecent turns:\n" + lines.joined(separator: "\n") + "\n"
        }

        let planHint: String
        if startWithPreviousOutputs {
            if files.isEmpty {
                planHint = "\nActive workspace files are already loaded from the previous turn's outputs (\(workingFiles.count))."
            } else {
                planHint = "\nActive workspace files are already loaded from the previous turn's outputs (\(workingFiles.count)). Original attached files (\(files.count)) are also in the workspace pool — call `manageWorkspaceFiles(operation: \"restoreOriginalFiles\")` if the user refers to the original attachment(s)."
            }
        } else if !previousOutputFiles.isEmpty {
            planHint = "\nPrevious outputs available (\(previousOutputFiles.count)): call `manageWorkspaceFiles(operation: \"usePreviousOutputs\")` if the user refers to the previous turn's output."
        } else {
            planHint = ""
        }

        let budget = StudioOnDeviceBudget(contextTokens: contextWindowTokens)
        let maxTier2Tools = budget.maxTier2Tools
        let maxActiveDomains = budget.maxActiveDomains
        let maxTier2ToolSchemaTokens = budget.maxTier2ToolSchemaTokens

        let domainMenu = StudioCapabilityRegistry.domainCatalogForAgent(
            attachedKinds: attachedKinds,
            fileCount: workingFiles.count
        )
        let coreSystemPrompt: String
        if workingFiles.isEmpty {
            coreSystemPrompt = """
            \(Self.sharedAgentSystemHeader)
            Current date: \(currentDateLine)
            Workspace files: none attached.\(planHint)\(memoryBlock)

            Rules:
            1. For questions about media formats, codecs, FFmpeg, Apple media frameworks, or MyConverter, answer clearly and thoroughly in the user's language without calling tools.
            2. When the user asks to CREATE or GENERATE something file-free using any toolkit listed below, call `activateMediaToolkit(domains: [...])` to mount the appropriate toolkit, execute the tool, verify `Verified outputs:`, and reply clearly in the user's language (concisely for simple creations, or structured detail when helpful).
            3. If previous turn outputs are available and the user asks to convert, edit, or inspect them, call `manageWorkspaceFiles(operation: "usePreviousOutputs")` first to load them into the active workspace.
            4. Whenever a critical parameter is genuinely ambiguous, call `askUserClarification` with 1 short question and 2-4 clickable options.
            """
        } else {
            coreSystemPrompt = """
            \(Self.sharedAgentSystemHeader)
            Current date: \(currentDateLine)
            Workspace files (\(workingFiles.count)):
            \(richFileContext)\(planHint)\(memoryBlock)

            Rules:
            1. IMMEDIATELY call `activateMediaToolkit(domains: [...])` for ANY request to process, convert, compress, package, edit, extract, export, or generate files — NEVER ask for permission or confirmation in plain text (such as "Would you like to proceed?"), and never claim a file task was completed without calling a tool. Answer directly without calling tools ONLY for pure questions answerable from the attached visual preview, already-provided metadata, or general media knowledge.
            2. Workspace file metadata (names, formats, codecs, dimensions, durations, sizes) is already provided above — do NOT call inspection tools unless the user explicitly asks to inspect/analyze/compare metadata or pick a specific stream index. Execute ONLY the exact steps requested by the user; never add unrequested side-steps and never repeat an already-completed step.
            3. Select the best-fitting toolkit domain(s) strictly from the on-demand domain menu below via `activateMediaToolkit(domains: [...])`, and leave unmentioned optional tool parameters nil for Auto. For multi-step requests spanning multiple domains, activate up to \(maxActiveDomains) domains together in order via `activateMediaToolkit(domains: [stage1, stage2])`, or switch stages with `replaceExisting: true`. Tool outputs are added to the workspace pool WITHOUT changing active files — before running a next step on a newly produced output, call `manageWorkspaceFiles(operation: "useLatestOutputs")` FIRST (or `selectByIndices`, `selectByNames`, `useAllProducedOutputs`, `restoreOriginalFiles` to branch or combine).
            4. Self-verify `Verified outputs:` after every step against EVERY requested step, format, extension, resolution, codec, duration, and size. If any requested step remains unfinished or mismatches, immediately run the next or corrective step; as soon as all requested outputs are verified, stop calling tools and reply in the user's language — concisely for simple file conversions/edits, or with clear structured detail when the user asked for analysis, inspection, comparison, or explanation.
            5. Whenever a critical parameter, track, or target file is genuinely ambiguous (before or after inspecting files), call `askUserClarification` with 1 short question and 2-4 clickable options in the user's language.
            """
        }
        let tier1Instructions = """
        \(coreSystemPrompt)

        On-demand native toolkits — call `activateMediaToolkit(domains: [...])` to mount 1–\(maxActiveDomains) specialized toolkits in stage order (set `replaceExisting: true` when switching stages):
        \(domainMenu)
        """

        let visualAttachments: [(image: CGImage, filename: String)] = StudioOnDeviceModelProvider.supportsVisionInput
            ? await loadDownscaledVisionAttachments(
                from: workingFiles,
                hasImages: effImages,
                hasVideos: effVideos,
                hasPDFs: effPDFs,
                maxImageAttachments: budget.maxVisionAttachments
            )
            : []
        var coreTools = buildCoreTools(
            context: context,
            fileCount: workingFiles.count,
            attachedKinds: attachedKinds,
            hasPreviousOutputs: !previousOutputFiles.isEmpty,
            maxActiveDomains: maxActiveDomains
        )
        coreTools = await trimToolsToFitContextBudget(
            tools: coreTools,
            instructions: Instructions(tier1Instructions),
            prompt: prompt,
            contextSize: contextWindowTokens,
            visionAttachmentCount: visualAttachments.count
        )

        // Keep turn 0 in .allowed mode so pure visual/metadata/general questions (e.g. "Describe this image")
        // can be answered directly without forcing an unnecessary tool call.
        let requireInitialToolCall = false
        let codexProfile = StudioCodexDynamicProfile(
            model: StudioOnDeviceModelProvider.localLanguageModel,
            coreSystemPrompt: coreSystemPrompt,
            tier1DomainMenu: domainMenu,
            coreTools: coreTools,
            context: context,
            attachedKinds: attachedKinds,
            fileCount: workingFiles.count,
            requireInitialToolCall: requireInitialToolCall,
            maxToolCalls: budget.maxToolCalls,
            maxTier2Tools: maxTier2Tools,
            maxTier2ToolSchemaTokens: maxTier2ToolSchemaTokens,
            maxActiveDomains: maxActiveDomains,
            reasoningLevel: .deep,
            compactHistoryMaxChars: budget.compactHistoryMaxChars,
            onReasoningWhisper: onReasoningWhisper,
            onPlanReady: onPlanReady,
            onPlannedSteps: onPlannedSteps
        )
        var session = StudioOnDeviceModelProvider.makeDynamicSession(profile: codexProfile)
        // Leave per-call options empty so StudioCodexDynamicProfile's declarative modifiers
        // (.samplingMode, .reasoningLevel, .maximumResponseTokens, .toolCallingMode) govern every stage.
        let agentOptions = GenerationOptions()

        func streamFinalText(from activeSession: LanguageModelSession, promptInput: Prompt) async throws -> String {
            var streamed = ""
            for try await snapshot in activeSession.streamResponse(
                to: promptInput,
                options: agentOptions
            ) {
                try Task.checkCancellation()
                streamed = snapshot.content
                let trimmed = streamed.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty && !trimmed.hasPrefix("{") && !trimmed.hasPrefix("[") {
                    onStreamingText(streamed)
                }
            }
            return streamed
        }

        do {
            let finalResponseText: String
            if workingFiles.isEmpty {
                finalResponseText = try await streamFinalText(from: session, promptInput: Prompt(prompt))
            } else if !visualAttachments.isEmpty {
                let names = visualAttachments.map(\.filename).joined(separator: ", ")
                onReasoningWhisper(String(localized: "Vision · Inspecting \(names)"))
                do {
                    let multimodalPrompt = Prompt {
                        prompt
                        for visual in visualAttachments {
                            Attachment(visual.image).label(visual.filename)
                        }
                    }
                    finalResponseText = try await streamFinalText(from: session, promptInput: multimodalPrompt)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    // If tool steps already ran before throwing, surface to partial-result synthesis instead of double-running.
                    guard await context.executedStepCount() == 0 else {
                        throw error
                    }
                    // Retry text-only on a fresh session so preserved failed multimodal transcript entries do not pollute context.
                    await context.resetTransientFailureState()
                    session = StudioOnDeviceModelProvider.makeDynamicSession(profile: codexProfile)
                    finalResponseText = try await streamFinalText(from: session, promptInput: Prompt(prompt))
                }
            } else {
                finalResponseText = try await streamFinalText(from: session, promptInput: Prompt(prompt))
            }
            try Task.checkCancellation()

            if let whisper = extractLatestReasoningWhisper(from: session.transcript) {
                onReasoningWhisper(whisper)
            }

            if let built = await context.buildFinalResult(agentSummary: finalResponseText) {
                return built
            }

            let directText = finalResponseText.trimmingCharacters(in: .whitespacesAndNewlines)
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
                // If an error (e.g. context-window pressure or tool decoding error) interrupted a multi-step
                // pipeline after Step 1 completed, launch a fresh compact continuation session on the
                // current workspace outputs so remaining requested stages finish instead of returning only Step 1.
                if partial.clarification == nil, !isNonRetryableModelError(primaryError) {
                    let snapshot = await context.continuationSnapshot()
                    let shouldAttemptContinuation = !snapshot.pendingDomains.isEmpty
                        || (!partial.outputFiles.isEmpty && snapshot.workspaceState.fileCount > 0)
                    if shouldAttemptContinuation {
                        await context.resetTransientFailureState()
                        let contState = snapshot.workspaceState
                        let contRelevant = StudioCapabilityRegistry.relevantDomains(
                            attachedKinds: contState.kinds,
                            fileCount: contState.fileCount
                        )
                        let resolvedContDomains = contRelevant.isEmpty ? StudioMediaDomain.allCases : contRelevant
                        let contAllowed = resolvedContDomains.map(\.rawValue)
                        let contDomainList = resolvedContDomains.map(\.rawValue).joined(separator: ", ")
                        var contCoreTools: [any Tool] = [
                            StudioActivateToolkitTool(context: context, allowedDomainNames: contAllowed, maxActiveDomains: 2)
                        ]
                        if contState.fileCount >= 2 || contState.poolCount >= 2 || contState.producedOutputCount > 0 || !previousOutputFiles.isEmpty {
                            contCoreTools.append(StudioWorkspaceFilesTool(context: context))
                        }
                        let completedLines = snapshot.completedStepSummaries.suffix(3).joined(separator: " | ")
                        let activeNames = snapshot.activeFilenames.prefix(6).joined(separator: ", ")
                        let contPoolNote = contState.producedOutputCount > 0
                            ? " Use `manageWorkspaceFiles` (`useLatestOutputs`, `selectByIndices`, `selectByNames`, or `useAllProducedOutputs`) if the next step should process a produced output."
                            : ""
                        let contSystemPrompt = """
                        \(Self.sharedAgentSystemHeader)
                        Completed step(s): \(completedLines)
                        Current workspace files (\(contState.fileCount)): \(activeNames).\(contPoolNote)
                        Continue ONLY the remaining unfinished part(s) of the user's request. Do NOT repeat completed steps. If every part of the user's request is already complete, reply clearly in the user's language without calling tools.
                        """
                        let contModel: any LanguageModel = isGuardrailOrRefusalError(primaryError)
                            ? StudioOnDeviceModelProvider.permissiveLocalLanguageModel
                            : StudioOnDeviceModelProvider.localLanguageModel
                        let contProfile = StudioCodexDynamicProfile(
                            model: contModel,
                            coreSystemPrompt: contSystemPrompt,
                            tier1DomainMenu: "Domains: \(contDomainList)",
                            coreTools: contCoreTools,
                            context: context,
                            attachedKinds: contState.kinds,
                            fileCount: contState.fileCount,
                            requireInitialToolCall: false,
                            maxToolCalls: max(6, budget.maxToolCalls / 2),
                            maxTier2Tools: max(3, min(budget.maxTier2Tools, contState.fileCount >= 2 ? 4 : 3)),
                            maxTier2ToolSchemaTokens: budget.continuationSchemaTokens,
                            maxActiveDomains: 2,
                            reasoningLevel: .moderate,
                            compactHistoryMaxChars: budget.recoveryHistoryMaxChars,
                            initialActiveDomains: snapshot.pendingDomains,
                            initialPendingDomains: snapshot.pendingDomains,
                            initialPlannedStepLabels: snapshot.completedStepLabels,
                            onReasoningWhisper: onReasoningWhisper,
                            onPlanReady: onPlanReady,
                            onPlannedSteps: onPlannedSteps
                        )
                        let contSession = StudioOnDeviceModelProvider.makeDynamicSession(profile: contProfile)
                        do {
                            let contText = try await streamFinalText(from: contSession, promptInput: Prompt(prompt))
                            try Task.checkCancellation()
                            if let continued = await context.buildFinalResult(agentSummary: contText) {
                                return continued
                            }
                        } catch is CancellationError {
                            throw CancellationError()
                        } catch {
                            // Fall through to partial-result handling below
                        }
                    }
                }
                if partial.outputFiles.isEmpty,
                   let rawExtracted = partial.textOutput,
                   !rawExtracted.isEmpty,
                   partial.systemImage != "sparkles" {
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
                        let clipped = rawExtracted.count > 3_800
                            ? String(rawExtracted.prefix(3_800)) + "\n…[truncated]"
                            : rawExtracted
                        let synthesisInstructions = """
                        You are Apple Intelligence in MyConverter Studio. Current date: \(currentDateLine).
                        Fulfill the user's request directly using the extracted content below.
                        Reply clearly and concisely in the same language as the user's request.
                        """
                        let synthesisQuery = """
                        User request: "\(prompt)"

                        Extracted content:
                        \(clipped)
                        """
                        let synthSession = StudioOnDeviceModelProvider.makePermissiveLocalSession(
                            instructions: synthesisInstructions
                        )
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

            // Compact DynamicProfile recovery session under context-window pressure (zero keyword routing)
            await context.resetTransientFailureState()
            let shortNames = workingFiles.prefix(6).map(\.filename).joined(separator: ", ")
            let compactSystemPrompt: String
            if workingFiles.isEmpty {
                compactSystemPrompt = """
                \(Self.sharedAgentSystemHeader) No files attached.
                Answer media questions directly in the user's language, or call `activateMediaToolkit(domains: [...])` to mount any available file-free toolkit listed below.
                """
            } else {
                compactSystemPrompt = """
                \(Self.sharedAgentSystemHeader) Files (\(workingFiles.count)): \(shortNames).
                Immediately call `activateMediaToolkit(domains: [...])` to execute any file edit/conversion/export request (never ask for confirmation in text), run the tool, then reply clearly in the user's language. Answer directly without tools only for pure questions.
                """
            }
            let relevantRecoveryDomains = StudioCapabilityRegistry.relevantDomains(
                attachedKinds: attachedKinds,
                fileCount: workingFiles.count
            )
            let resolvedRecoveryDomains = relevantRecoveryDomains.isEmpty ? StudioMediaDomain.allCases : relevantRecoveryDomains
            let compactDomainList = resolvedRecoveryDomains
                .map(\.rawValue)
                .joined(separator: ", ")
            let recoveryAllowedDomains = resolvedRecoveryDomains.map(\.rawValue)
            var recoveryCoreTools: [any Tool] = [
                StudioActivateToolkitTool(context: context, allowedDomainNames: recoveryAllowedDomains, maxActiveDomains: 2)
            ]
            if isNonRetryableModelError(primaryError) {
                throw friendlyGenerationError(from: primaryError)
            }
            if workingFiles.count >= 2 || !previousOutputFiles.isEmpty {
                recoveryCoreTools.append(StudioWorkspaceFilesTool(context: context))
            }
            let recoveryModel: any LanguageModel = isGuardrailOrRefusalError(primaryError)
                ? StudioOnDeviceModelProvider.permissiveLocalLanguageModel
                : StudioOnDeviceModelProvider.localLanguageModel
            let recoveryProfile = StudioCodexDynamicProfile(
                model: recoveryModel,
                coreSystemPrompt: compactSystemPrompt,
                tier1DomainMenu: "Domains: \(compactDomainList)",
                coreTools: recoveryCoreTools,
                context: context,
                attachedKinds: attachedKinds,
                fileCount: workingFiles.count,
                requireInitialToolCall: false,
                maxToolCalls: max(6, budget.maxToolCalls / 2),
                maxTier2Tools: max(3, min(budget.maxTier2Tools, workingFiles.count >= 2 ? 4 : 3)),
                maxTier2ToolSchemaTokens: budget.recoverySchemaTokens,
                maxActiveDomains: 2,
                reasoningLevel: .moderate,
                compactHistoryMaxChars: budget.recoveryHistoryMaxChars,
                onReasoningWhisper: onReasoningWhisper,
                onPlanReady: onPlanReady,
                onPlannedSteps: onPlannedSteps
            )
            let retrySession = StudioOnDeviceModelProvider.makeDynamicSession(profile: recoveryProfile)
            do {
                let retryContent = try await streamFinalText(from: retrySession, promptInput: Prompt(prompt))
                try Task.checkCancellation()
                if let built = await context.buildFinalResult(agentSummary: retryContent) {
                    return built
                }
                let retryText = retryContent.trimmingCharacters(in: .whitespacesAndNewlines)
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
                throw friendlyGenerationError(from: primaryError)
            }
            throw friendlyGenerationError(from: primaryError)
        }
        #else
        throw StudioAgentError.unsupportedOS
        #endif
    }

    /// Prewarms and retains an on-device `FoundationModels` session so the first
    /// Studio prompt starts responding with minimal latency.
    nonisolated static func prewarmSession() {
        #if canImport(FoundationModels)
        guard StudioOnDeviceModelProvider.isAvailable else { return }
        Task {
            await StudioSessionPrewarmer.shared.prewarmIfNeeded()
        }
        #endif
    }

    #if canImport(FoundationModels)
    /// Builds pure Tier-1 meta/control tools (`activateMediaToolkit`, optional `manageWorkspaceFiles`,
    /// and `askUserClarification`) so Tier-1 stays ultra-lean on both 4K and 8K on-device windows.
    @available(iOS 27.0, macOS 27.0, *)
    private nonisolated static func buildCoreTools(
        context: StudioAgentContext,
        fileCount: Int,
        attachedKinds: Set<StudioMediaKind>,
        hasPreviousOutputs: Bool,
        maxActiveDomains: Int = 2
    ) -> [any Tool] {
        let relevantDomains = StudioCapabilityRegistry.relevantDomains(
            attachedKinds: attachedKinds,
            fileCount: fileCount
        )
        let allowedDomainNames = (relevantDomains.isEmpty ? StudioMediaDomain.allCases : relevantDomains)
            .map(\.rawValue)

        var tools: [any Tool] = [
            StudioActivateToolkitTool(context: context, allowedDomainNames: allowedDomainNames, maxActiveDomains: maxActiveDomains)
        ]
        if fileCount >= 2 || hasPreviousOutputs {
            tools.append(StudioWorkspaceFilesTool(context: context))
        }
        tools.append(StudioClarificationTool(context: context))
        return tools
    }

    /// Instantiates the concrete `Tool`(s) for a dynamically activated `StudioMediaDomain`.
    nonisolated static func buildDomainTools(
        for domain: StudioMediaDomain,
        context: StudioAgentContext
    ) -> [any Tool] {
        switch domain {
        case .mediaTranscode:
            return [StudioTranscodeMediaTool(context: context)]
        case .mediaInspect:
            return [StudioMediaInspectTool(context: context)]
        case .videoEdit:
            return [StudioVideoTimelineTool(context: context), StudioVideoFrameAndMixTool(context: context)]
        case .videoVisual:
            return [StudioVideoVisualTool(context: context)]
        case .videoEnhance:
            return [StudioVideoEnhanceTool(context: context)]
        case .imageEdit:
            return [StudioImageTransformTool(context: context), StudioImageDesignTool(context: context)]
        case .proColorAndRAW:
            return [StudioProColorAndRAWTool(context: context)]
        case .visionMedia:
            return [StudioVisionMediaTool(context: context)]
        case .audioEdit:
            return [StudioAudioEditTool(context: context)]
        case .proAudioDSP:
            return [StudioProAudioDSPTool(context: context)]
        case .mediaCompose:
            return [StudioImageComposeTool(context: context)]
        case .pdfTools:
            return [StudioPDFToolsTool(context: context)]
        case .documentAndText:
            return [StudioDocumentAndTextTool(context: context)]
        case .speechAndSubtitles:
            return [StudioSpeechAndSubtitlesTool(context: context)]
        case .creativeAnd3D:
            return [StudioCreativeAnd3DTool(context: context)]
        case .archiveAndRename:
            return [StudioArchiveTool(context: context), StudioBatchRenameTool(context: context)]
        case .presetsAndBatch:
            return [StudioMediaConvertTool(context: context)]
        case .mediaAILab:
            return [StudioMediaAILabTool(context: context)]
        case .designAndMotionLab:
            return [StudioDesignAndMotionLabTool(context: context)]
        case .devAndDataLab:
            return [StudioDevAndDataLabTool(context: context)]
        case .knowledgeAndResearchLab:
            return [StudioKnowledgeLabTool(context: context)]
        case .templatesAndUtilities:
            return [StudioChartsAndCardsTool(context: context), StudioPDFTemplatesTool(context: context)]
        }
    }

    /// Shared Tier-1 catalog meta tools (single source of truth for `registeredToolCatalogSnapshot`).
    private nonisolated static func coreCatalogTools(context: StudioAgentContext) -> [any Tool] {
        [
            StudioWorkspaceFilesTool(context: context)
        ]
    }

    /// Returns a live snapshot of every compiled `FoundationModels.Tool` (meta + all 22 Tier-2 domains),
    /// including each tool's compiled `GenerationSchema` signature, so `StudioCapabilityRegistry`
    /// automatically reflects any tool addition, rename, description edit, or `@Guide`/parameter change
    /// across Tier-1 agent menus, recommended prompts, live autocomplete, and cache fingerprints.
    nonisolated static func registeredToolCatalogSnapshot() -> [(domain: StudioMediaDomain?, name: String, description: String, parameterSchemaSignature: String)] {
        let probeContext = StudioAgentContext(
            initialFiles: [],
            originalPrompt: "",
            onProgress: { _ in }
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        func encodeSchemaSignature(_ schema: GenerationSchema) -> String {
            if let data = try? encoder.encode(schema),
               let json = String(data: data, encoding: .utf8) {
                return json
            }
            return String(describing: schema)
        }
        var snapshot: [(domain: StudioMediaDomain?, name: String, description: String, parameterSchemaSignature: String)] = []
        for tool in coreCatalogTools(context: probeContext) {
            snapshot.append((nil, tool.name, tool.description, encodeSchemaSignature(tool.parameters)))
        }
        for domain in StudioMediaDomain.allCases {
            for tool in buildDomainTools(for: domain, context: probeContext) {
                snapshot.append((domain, tool.name, tool.description, encodeSchemaSignature(tool.parameters)))
            }
        }
        return snapshot
    }

    /// Loads up to `maxImageAttachments` compact downscaled `CGImage` attachments from attached images
    /// (512px when constrained or multiple images are attached, 768px for a single image on 8K+ devices),
    /// OR extracts 1 representative video keyframe via `AVAssetImageGenerator`, OR rasterizes page 1 of
    /// an attached PDF via CoreGraphics `CGPDFDocument` so visual instructions are multimodally grounded on-device.
    private nonisolated static func loadDownscaledVisionAttachments(
        from files: [IntentFile],
        hasImages: Bool,
        hasVideos: Bool,
        hasPDFs: Bool = false,
        maxImageAttachments: Int = 2
    ) async -> [(image: CGImage, filename: String)] {
        if hasImages {
            let limit = max(1, min(maxImageAttachments, 2))
            let imageFiles = files.filter {
                StudioWorkspaceModel.isImageFile($0)
                    && URL(filePath: $0.filename).pathExtension.lowercased() != "svg"
            }.prefix(limit)
            let maxPixelSize = (limit == 1 || imageFiles.count >= 2) ? 512 : 768
            var loaded: [(image: CGImage, filename: String)] = []
            for target in imageFiles {
                if Task.isCancelled { return loaded }
                guard let url = target.fileURL else { continue }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { continue }
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true
                ]
                if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                    loaded.append((cgImage, target.filename))
                }
            }
            if !loaded.isEmpty { return loaded }
        }

        if hasVideos,
           let videoFile = files.first(where: { StudioWorkspaceModel.isVideoFile($0) }),
           let url = videoFile.fileURL {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let asset = AVURLAsset(url: url)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 640, height: 640)
            let durationSec = (try? await asset.load(.duration)).map { CMTimeGetSeconds($0) } ?? 0
            let sampleSec = (durationSec.isFinite && durationSec > 1.5) ? min(durationSec * 0.2, 5.0) : 0.2
            let time = CMTime(seconds: sampleSec, preferredTimescale: 600)
            if let cgImage = try? await generator.image(at: time).image {
                return [(cgImage, "\(videoFile.filename) (frame)")]
            }
        }

        if hasPDFs,
           let pdfFile = files.first(where: { StudioWorkspaceModel.isPDFFile($0) }),
           let url = pdfFile.fileURL {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let cgDoc = CGPDFDocument(url as CFURL),
               !cgDoc.isEncrypted || cgDoc.isUnlocked,
               let page = cgDoc.page(at: 1) {
                let pageRect = page.getBoxRect(.mediaBox)
                if pageRect.width > 0 && pageRect.height > 0 {
                    let maxDim: CGFloat = 512
                    let scale = min(maxDim / pageRect.width, maxDim / pageRect.height, 2.0)
                    let width = max(1, Int((pageRect.width * scale).rounded()))
                    let height = max(1, Int((pageRect.height * scale).rounded()))
                    if let ctx = CGContext(
                        data: nil,
                        width: width,
                        height: height,
                        bitsPerComponent: 8,
                        bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                    ) {
                        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
                        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
                        ctx.scaleBy(x: scale, y: scale)
                        ctx.translateBy(x: -pageRect.origin.x, y: -pageRect.origin.y)
                        ctx.drawPDFPage(page)
                        if let cgImage = ctx.makeImage() {
                            return [(cgImage, "\(pdfFile.filename) (page 1)")]
                        }
                    }
                }
            }
        }

        return []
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
    nonisolated static func extractReasoningSnippet(from reasoning: Transcript.Reasoning) -> String? {
        let text = reasoning.segments.compactMap { seg -> String? in
            if case .text(let t) = seg { return t.content }
            return nil
        }.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let firstLine = text.components(separatedBy: .newlines).first ?? text
        return String(firstLine.prefix(120))
    }


    /// Compacts older verbose tool outputs and prunes older reasoning traces in a `Transcript`
    /// history while preserving critical `Verified outputs:` / `Active working files` chaining lines
    /// verbatim so multi-step on-device pipelines stay accurate inside the 4,096-token window.
    @available(iOS 27.0, macOS 27.0, *)
    nonisolated static func compactTranscriptEntries(
        _ entries: [Transcript.Entry],
        maxOlderToolOutputChars: Int = 360
    ) -> [Transcript.Entry] {
        let toolOutputIndices = entries.indices.filter { idx in
            if case .toolOutput = entries[idx] { return true }
            return false
        }
        let reasoningIndices = entries.indices.filter { idx in
            if case .reasoning = entries[idx] { return true }
            return false
        }
        guard toolOutputIndices.count >= 2 || reasoningIndices.count > 1 else { return entries }

        let protectedToolOutputs = Set(toolOutputIndices.suffix(1))
        let latestReasoningIndex = reasoningIndices.last

        return entries.enumerated().compactMap { idx, entry -> Transcript.Entry? in
            if case .reasoning = entry, idx != latestReasoningIndex {
                return nil
            }
            guard !protectedToolOutputs.contains(idx),
                  case .toolOutput(let output) = entry else {
                return entry
            }
            let rawText = output.segments.compactMap { seg -> String? in
                if case .text(let t) = seg { return t.content }
                return nil
            }.joined(separator: "\n")
            guard rawText.count > maxOlderToolOutputChars else { return entry }

            // Preserve structured output-file verification & active-file lines before truncating
            let lines = rawText.components(separatedBy: .newlines)
            let priorityLines = lines.filter { line in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                return trimmed.hasPrefix("Verified outputs:")
                    || trimmed.hasPrefix("Total output:")
                    || trimmed.hasPrefix("Workspace pool")
                    || trimmed.hasPrefix("Active files")
                    || trimmed.hasPrefix("Active working files")
                    || trimmed.hasPrefix("WARNING:")
                    || trimmed.hasPrefix("- ")
            }.prefix(5)
            let compacted: String
            if !priorityLines.isEmpty {
                let head = String(rawText.prefix(140)).trimmingCharacters(in: .whitespacesAndNewlines)
                let preserved = priorityLines.joined(separator: "\n")
                compacted = String("\(head)\n\(preserved)".prefix(maxOlderToolOutputChars)) + " …[compacted]"
            } else {
                compacted = String(rawText.prefix(maxOlderToolOutputChars)) + " …[compacted]"
            }
            return .toolOutput(
                Transcript.ToolOutput(
                    id: output.id,
                    toolName: output.toolName,
                    segments: [.text(Transcript.TextSegment(content: compacted))]
                )
            )
        }
    }

    /// Uses Apple FoundationModels' exact `tokenCount(for:)` API to keep
    /// instructions + tools + prompt + vision attachments comfortably inside the on-device context window.
    @available(iOS 26.4, macOS 26.4, *)
    private nonisolated static func trimToolsToFitContextBudget(
        tools: [any Tool],
        instructions: Instructions,
        prompt: String,
        contextSize: Int,
        visionAttachmentCount: Int = 0
    ) async -> [any Tool] {
        guard tools.count > 2 else { return tools }
        let maxInputBudget = max(1_800, Int(Double(contextSize) * 0.66))
        let baseInstructions = await StudioOnDeviceModelProvider.tokenCount(for: instructions) ?? 420
        let promptTokens = await StudioOnDeviceModelProvider.tokenCount(for: prompt) ?? 120
        let visionTokens = max(0, visionAttachmentCount) * 380
        var candidate = tools
        while candidate.count > 2 {
            let toolTokens = await StudioOnDeviceModelProvider.tokenCount(for: candidate) ?? (candidate.count * 240)
            if baseInstructions + promptTokens + visionTokens + toolTokens <= maxInputBudget {
                break
            }
            candidate.removeLast()
        }
        return candidate
    }

    @available(iOS 27.0, macOS 27.0, *)
    private nonisolated static func isGuardrailOrRefusalError(_ error: Error) -> Bool {
        if let lmError = error as? LanguageModelError {
            switch lmError {
            case .guardrailViolation, .refusal:
                return true
            default:
                return false
            }
        }
        if let genError = error as? LanguageModelSession.GenerationError {
            switch genError {
            case .guardrailViolation, .refusal:
                return true
            default:
                return false
            }
        }
        return false
    }

    @available(iOS 27.0, macOS 27.0, *)
    private nonisolated static func isNonRetryableModelError(_ error: Error) -> Bool {
        if case .assetsUnavailable = error as? SystemLanguageModel.Error {
            return true
        }
        if let lmError = error as? LanguageModelError {
            switch lmError {
            case .unsupportedLanguageOrLocale:
                return true
            default:
                return false
            }
        }
        return false
    }

    private nonisolated static func friendlyGenerationError(from error: Error) -> StudioAgentError {
        if #available(iOS 27.0, macOS 27.0, *) {
            if case .assetsUnavailable = error as? SystemLanguageModel.Error {
                return .modelNotReady
            }
            if let sessionError = error as? LanguageModelSession.Error {
                switch sessionError {
                case .concurrentRequests:
                    return .generationFailed(String(localized: "Another Apple Intelligence request is already running. Try again in a moment."))
                case .transcriptMutationWhileResponding:
                    return .generationFailed(String(localized: "The on-device session state changed mid-response. Please try again."))
                @unknown default:
                    break
                }
            }
            if let lmError = error as? LanguageModelError {
                switch lmError {
                case .contextSizeExceeded:
                    return .generationFailed(String(localized: "The request or attached files exceeded the on-device model context window. Try fewer files or split into shorter steps."))
                case .guardrailViolation, .refusal:
                    return .generationFailed(String(localized: "On-device safety guardrails blocked this request. Try rephrasing your instruction."))
                case .rateLimited:
                    return .generationFailed(String(localized: "On-device Apple Intelligence is temporarily busy. Please try again shortly."))
                case .unsupportedLanguageOrLocale:
                    return .generationFailed(String(localized: "This language or locale is not yet supported by the on-device Apple Intelligence model."))
                case .timeout:
                    return .generationFailed(String(localized: "The on-device model timed out before finishing. Try a simpler or shorter step."))
                default:
                    break
                }
            }
        }
        if let genError = error as? LanguageModelSession.GenerationError {
            switch genError {
            case .exceededContextWindowSize:
                return .generationFailed(String(localized: "The request or attached files exceeded the on-device model context window. Try fewer files or split into shorter steps."))
            case .guardrailViolation, .refusal:
                return .generationFailed(String(localized: "On-device safety guardrails blocked this request. Try rephrasing your instruction."))
            case .assetsUnavailable:
                return .modelNotReady
            default:
                break
            }
        }
        return .generationFailed(error.localizedDescription)
    }
    #endif
}


#if canImport(FoundationModels)
// MARK: - Retained On-Device Session Prewarmer & Map-Reduce Long-Document Intelligence

private actor StudioSessionPrewarmer {
    static let shared = StudioSessionPrewarmer()
    private var warmSession: LanguageModelSession?
    private var lastPrewarmAt: Date?

    func prewarmIfNeeded() {
        guard StudioOnDeviceModelProvider.isAvailable else { return }
        let now = Date()
        if let lastPrewarmAt, now.timeIntervalSince(lastPrewarmAt) < 60, warmSession != nil {
            return
        }
        if warmSession == nil {
            warmSession = StudioOnDeviceModelProvider.makeLocalSession(
                instructions: StudioAgentRunner.sharedAgentSystemHeader
            )
        }
        warmSession?.prewarm()
        lastPrewarmAt = now
    }
}

enum StudioMapReduceIntelligence {
    nonisolated static func analyze(
        fullText: String,
        instruction: String,
        currentDateLine: String,
        onProgress: @escaping @Sendable (String) -> Void,
        onSubProgress: @escaping @Sendable (Double) -> Void = { _ in },
        onStreamingText: @escaping @Sendable (String) -> Void
    ) async throws -> String {
        let targetChunkChars = StudioOnDeviceBudget(contextTokens: StudioOnDeviceModelProvider.contextSizeTokens).mapReduceChunkChars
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
        Extract only the essential facts, decisions, numbers, or details from this section that help fulfill the user's instruction.
        Keep your notes concise (under 180 words) in the same language as the user's instruction.
        """

        for (index, chunk) in chunks.enumerated() {
            try Task.checkCancellation()
            onProgress(String(localized: "Analyzing section \(index + 1) of \(chunks.count) with Apple Intelligence…"))
            let mapSession = StudioOnDeviceModelProvider.makePermissiveLocalSession(instructions: mapInstructions)
            let query = """
            User instruction: "\(instruction)"
            Section \(index + 1)/\(chunks.count):
            \(chunk)
            """
            let mapOptions: GenerationOptions
            if #available(iOS 27.0, macOS 27.0, *) {
                mapOptions = GenerationOptions(samplingMode: .greedy, toolCallingMode: .disallowed)
            } else {
                mapOptions = GenerationOptions(samplingMode: .greedy)
            }
            if let resp = try? await mapSession.respond(
                to: query,
                options: mapOptions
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
        let reduceSession = StudioOnDeviceModelProvider.makePermissiveLocalSession(
            instructions: reduceInstructions
        )
        let reduceOptions: GenerationOptions
        if #available(iOS 27.0, macOS 27.0, *) {
            reduceOptions = GenerationOptions(samplingMode: .greedy, toolCallingMode: .disallowed)
        } else {
            reduceOptions = GenerationOptions(samplingMode: .greedy)
        }
        var latest = ""
        for try await snapshot in reduceSession.streamResponse(
            to: query,
            options: reduceOptions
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

enum StudioAgentParsing {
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

// MARK: - Registry-Synchronized On-Device Prompt Suggestions & Live Autocomplete

extension StudioAgentRunner {
    @Generable(description: "3 distinct, format-appropriate follow-up Studio commands that fit the actual output format and use ONLY the live tools listed in the instructions.")
    fileprivate struct GenerableCategorizedFollowUps {
        @Guide(description: "Follow-up 1 — A practical next action applicable to the current output format using ONLY the live tools listed in the instructions.")
        var optimizeOrConvert: String

        @Guide(description: "Follow-up 2 — A different practical next action applicable to the current output format using ONLY the live tools listed in the instructions.")
        var enhanceOrTransform: String

        @Guide(description: "Follow-up 3 — A third distinct next action applicable to the current output format without repeating the completed action.")
        var shareOrPackage: String
    }

    private nonisolated static func activeAppLanguageCode() -> String {
        Bundle.main.preferredLocalizations.first
            ?? Locale.preferredLanguages.first
            ?? "en"
    }

    private nonisolated static let languageNeutralTechnicalTokens: Set<String> = [
        "mp4", "mov", "m4v", "mkv", "webm", "avi", "flv", "wmv", "mxf", "3gp", "ts", "gif", "apng",
        "mp3", "m4a", "m4r", "wav", "flac", "opus", "ogg", "aac", "aiff", "caf", "ac3", "midi",
        "png", "jpg", "jpeg", "webp", "heic", "heif", "avif", "tiff", "bmp", "svg", "raw", "dng", "cr3", "nef", "arw",
        "pdf", "zip", "srt", "vtt", "ass", "lrc", "json", "yaml", "toml", "csv", "xml", "plist", "html", "md", "txt",
        "docx", "xlsx", "pptx", "epub", "usdz", "stl", "lut", "cube", "ahap", "icc", "exif", "gps",
        "h264", "h.264", "hevc", "h265", "h.265", "prores", "vp9", "av1", "alac", "pcm", "hdr", "sdr",
        "4k", "2k", "1080p", "720p", "480p", "1440p", "24fps", "30fps", "60fps", "120fps", "fps",
        "lufs", "fft", "dsp", "ocr", "qr", "tts", "bgm", "pip", "ssim", "psnr", "p3", "srgb", "cmyk",
        "1:1", "16:9", "9:16", "4:5", "4:3", "mb", "kb", "kbps", "hz", "khz", "10bit", "10-bit", "ffmpeg"
    ]

    /// Single source of truth for resolving suggestion/autocomplete output language across
    /// both `StudioAgentRunner` and `StudioWorkspaceModel`, treating format/codec tokens
    /// (e.g. "mp4", "hevc 4k", "gif 60fps") as language-neutral so non-English users
    /// typing technical tokens keep native-language autocomplete.
    nonisolated static func resolvedOutputLanguageCode(forUserText text: String? = nil) -> String {
        let appCode = activeAppLanguageCode()
        guard let raw = text?.trimmingCharacters(in: .whitespacesAndNewlines), raw.count >= 2 else {
            return appCode
        }
        if raw.unicodeScalars.contains(where: { (0xAC00...0xD7A3).contains($0.value) || (0x3131...0x318E).contains($0.value) }) {
            return "ko"
        }
        if raw.unicodeScalars.contains(where: { (0x3040...0x30FF).contains($0.value) }) {
            return "ja"
        }
        if raw.unicodeScalars.contains(where: { (0x4E00...0x9FFF).contains($0.value) }) {
            return appCode.lowercased().hasPrefix("zh-hant") ? "zh-Hant" : "zh-Hans"
        }
        let words = raw.split(whereSeparator: \.isWhitespace)
        let nonTechnicalWords = words.filter { word in
            let cleaned = word.lowercased().trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
            guard !cleaned.isEmpty else { return false }
            if cleaned.allSatisfy({ $0.isNumber }) { return false }
            return !languageNeutralTechnicalTokens.contains(cleaned)
                && !languageNeutralTechnicalTokens.contains(word.lowercased())
        }
        guard !nonTechnicalWords.isEmpty, (nonTechnicalWords.count >= 2 || nonTechnicalWords.joined().count >= 6) else {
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

    nonisolated static func resolvedOutputNLLanguage(forUserText text: String? = nil) -> NLLanguage {
        mapLanguageCodeToNLLanguage(resolvedOutputLanguageCode(forUserText: text))
    }

    private nonisolated static func activeAppLanguageDescriptor(forCode overrideCode: String? = nil) -> String {
        let code = overrideCode ?? activeAppLanguageCode()
        let displayName = Locale(identifier: "en").localizedString(forIdentifier: code) ?? code
        return "\(displayName) (\(code))"
    }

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

    /// Dynamically fits live-tool `capabilitiesSummary` + prompt instructions inside the device's
    /// exact `FoundationModels` token budget (`tokenCount(for:)`) so recommendations, autocomplete,
    /// follow-ups, and prompt enhancement never fail silently with `exceededContextWindowSize`
    /// even when many mixed media types or 0 files are attached on 4K devices.
    private nonisolated static func fitCapabilitiesSummaryToContextBudget(
        hasVideos: Bool,
        hasImages: Bool,
        hasAudio: Bool,
        hasPDFs: Bool,
        hasZIPs: Bool,
        hasTextDocuments: Bool,
        hasTranscodableMedia: Bool,
        fileCount: Int,
        promptText: String,
        buildInstructions: (String) -> String
    ) async -> String {
        let contextSize = StudioOnDeviceModelProvider.contextSizeTokens
        let defaultSummary = StudioCapabilityRegistry.capabilitiesSummary(
            hasVideos: hasVideos,
            hasImages: hasImages,
            hasAudio: hasAudio,
            hasPDFs: hasPDFs,
            hasZIPs: hasZIPs,
            hasTextDocuments: hasTextDocuments,
            hasTranscodableMedia: hasTranscodableMedia,
            fileCount: fileCount
        )
        guard #available(iOS 26.4, macOS 26.4, *) else {
            return buildInstructions(defaultSummary)
        }
        let maxInputTokens = max(1_600, Int(Double(contextSize) * 0.68))
        let promptTokens = await StudioOnDeviceModelProvider.tokenCount(for: promptText) ?? 140
        let candidateCaps: [Int?] = [nil, 120, 88, 60, 44]
        var lastBuilt = buildInstructions(defaultSummary)
        for cap in candidateCaps {
            let summary = cap == nil ? defaultSummary : StudioCapabilityRegistry.capabilitiesSummary(
                hasVideos: hasVideos,
                hasImages: hasImages,
                hasAudio: hasAudio,
                hasPDFs: hasPDFs,
                hasZIPs: hasZIPs,
                hasTextDocuments: hasTextDocuments,
                hasTranscodableMedia: hasTranscodableMedia,
                fileCount: fileCount,
                maxCharsPerToolOverride: cap
            )
            let built = buildInstructions(summary)
            lastBuilt = built
            let instTokens = await StudioOnDeviceModelProvider.tokenCount(for: Instructions(built)) ?? (built.count / 4)
            if instTokens + promptTokens <= maxInputTokens {
                return built
            }
        }
        return lastBuilt
    }

    /// Generates 3 diverse, registry-synchronized follow-up prompts after a Studio run.
    nonisolated static func suggestFollowUpPrompts(
        originalPrompt: String,
        result: StudioExecutionResult,
        attachedExtensions: [String] = []
    ) async -> [String] {
        guard StudioOnDeviceModelProvider.isAvailable else { return [] }
        if #available(iOS 27.0, macOS 27.0, *), !StudioOnDeviceModelProvider.supportsGuidedGeneration { return [] }
        let targetLangCode = resolvedOutputLanguageCode(forUserText: originalPrompt)
        let appLanguage = activeAppLanguageDescriptor(forCode: targetLangCode)
        let nativeDirective = nativeOutputLanguageDirective(forCode: targetLangCode)
        let hasText = (result.textOutput?.isEmpty == false)
        let outputExts = Array(Set(result.outputFiles.map { $0.fileExtension.uppercased() }.filter { !$0.isEmpty })).sorted().joined(separator: ", ")
        let effectiveExts = result.outputFiles.isEmpty ? attachedExtensions : result.outputFiles.map(\.fileExtension)
        let classified = StudioCapabilityRegistry.classifyExtensions(effectiveExts)
        let hasTranscodable = classified.hasVideos || classified.hasImages || classified.hasAudio || effectiveExts.contains {
            StudioCapabilityRegistry.isTranscodableMediaFilename("file.\($0)")
        }
        let effectiveCount = result.outputFiles.isEmpty ? max(1, attachedExtensions.count) : result.outputFiles.count
        let contextPrompt = """
        \(nativeDirective)
        Original user request: "\(originalPrompt)"
        Completed action: \(result.actionLabel)
        Summary: \(result.summary)
        Output file count: \(result.outputFiles.count)
        Output formats: \(outputExts.isEmpty ? "text only" : outputExts)
        Has text output: \(hasText)
        """
        let instructions = await fitCapabilitiesSummaryToContextBudget(
            hasVideos: classified.hasVideos,
            hasImages: classified.hasImages,
            hasAudio: classified.hasAudio,
            hasPDFs: classified.hasPDFs,
            hasZIPs: classified.hasZIPs,
            hasTextDocuments: hasText || classified.hasTextDocuments,
            hasTranscodableMedia: hasTranscodable,
            fileCount: effectiveCount,
            promptText: contextPrompt
        ) { caps in
            """
            You suggest 3 genuinely diverse, immediately executable natural-language follow-up commands for MyConverter Studio.
            Rules:
            - ALWAYS write every suggestion strictly in \(appLanguage), matching the user's active workflow language seamlessly.
            - Keep each suggestion to one short, natural sentence (under 45 characters for CJK/Korean, under 9 words for European languages), with no icons, bullets, or numbering.
            - NEVER include raw filenames or internal tool/operation identifiers (e.g. transcodeMedia, inspectOrCompareMedia, transformImages, generateColorScopes) — write plain natural user commands only.
            - NEVER repeat an action already completed in "Completed action" or suggest converting a file to the exact same format it already has.
            - ONLY suggest operations that genuinely apply to the listed Output formats (e.g., never suggest audio-only or video-only analysis/editing for an image, PDF, text, or ZIP output).
            - Make all 3 suggestions meaningfully DIFFERENT from each other and from the original prompt.
            - Suggest ONLY capabilities listed below (automatically synced with Studio's registered tools):
            \(caps)
            """
        }
        let followUpOptions: GenerationOptions = {
            if #available(iOS 27.0, macOS 27.0, *) {
                return GenerationOptions(samplingMode: .greedy, toolCallingMode: .disallowed)
            }
            return GenerationOptions(samplingMode: .greedy)
        }()
        guard let response = try? await StudioOnDeviceModelProvider.makeLocalSession(instructions: instructions).respond(
            to: contextPrompt,
            generating: GenerableCategorizedFollowUps.self,
            options: followUpOptions
        ) else {
            return []
        }
        let raw = [
            response.content.optimizeOrConvert,
            response.content.enhanceOrTransform,
            response.content.shareOrPackage
        ]
        let normalizedOriginal = originalPrompt.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var seen = Set<String>()
        return raw
            .map { stripLeadingInternalToolPrefix(stripWrappingQuotesAndBullets($0)) }
            .filter { item in
                let lower = item.lowercased()
                return !item.isEmpty && lower != normalizedOriginal && seen.insert(lower).inserted
            }
    }

    @Generable(description: "4 diverse Studio workflow suggestions spanning 4 distinct categories using ONLY the live tools listed in the instructions.")
    fileprivate struct GenerableCategorizedInitialPrompts {
        @Guide(description: "Category 1 — Format/codec conversion, compression, or export using ONLY the live tools listed in the instructions.")
        var optimizationOrConversion: String

        @Guide(description: "Category 2 — Inspection, extraction, transcription, translation, or analysis using ONLY the live tools listed in the instructions.")
        var intelligenceOrLanguage: String

        @Guide(description: "Category 3 — Specialized Apple native editing, visual, audio, document, or creative transform using ONLY the live tools listed in the instructions.")
        var creativeOrVisual: String

        @Guide(description: "Category 4 — Practical 2-step chained workflow combining two live tools listed in the instructions.")
        var chainedOrPrivacyWorkflow: String
    }

    @Generable(description: "4 diverse file-free Studio prompts using ONLY the live file-free tools listed in the instructions or general media format/codec questions.")
    fileprivate struct GenerableFileFreeInitialPrompts {
        @Guide(description: "Category 1 — File-free visual, card, chart, QR/barcode, or creative generation using ONLY the live tools listed in the instructions.")
        var visualOrCardCreation: String

        @Guide(description: "Category 2 — File-free speech/audio synthesis or structured text/document creation using ONLY the live tools listed in the instructions.")
        var speechOrDocumentCreation: String

        @Guide(description: "Category 3 — File-free printable PDF template, calendar/contact pass, or developer/study utility using ONLY the live tools listed in the instructions.")
        var templateOrUtilityCreation: String

        @Guide(description: "Category 4 — Practical media format, codec, FFmpeg, or Apple framework question or 2-step file-free workflow using ONLY the live tools listed in the instructions.")
        var mediaQuestionOrWorkflow: String
    }

    @Generable(description: "3 complementary live completions while the user is typing a Studio command using ONLY the live tools listed in the instructions.")
    fileprivate struct GenerableLiveCompletions {
        @Guide(description: "Direct, concise, immediately executable completion of the user's partial input using ONLY the live tools listed in the instructions.")
        var directCompletion: String

        @Guide(description: "Richer 2-step chained Studio workflow combining live tools listed in the instructions.")
        var chainedWorkflowExpansion: String

        @Guide(description: "Practical alternative angle related to the user's partial input using ONLY the live tools listed in the instructions.")
        var creativeAlternative: String
    }

    /// Streams 4 diverse, registry-synchronized initial prompt suggestions tailored to attached files.
    nonisolated static func suggestInitialPrompts(
        filenames: [String],
        hasVideos: Bool,
        hasImages: Bool,
        hasAudio: Bool,
        hasPDFs: Bool,
        hasZIPs: Bool = false,
        hasTextDocuments: Bool,
        richFileContext: String? = nil,
        recentPrompts: [String] = [],
        onPartial: (@Sendable ([String]) -> Void)? = nil
    ) async -> [String] {
        guard StudioOnDeviceModelProvider.isAvailable else { return [] }
        if #available(iOS 27.0, macOS 27.0, *), !StudioOnDeviceModelProvider.supportsGuidedGeneration { return [] }
        let appLanguage = activeAppLanguageDescriptor()
        let nativeDirective = nativeOutputLanguageDirective()
        let effectiveHasZIPs = hasZIPs || filenames.contains { $0.lowercased().hasSuffix(".zip") }
        let avoidBlock = recentPrompts.isEmpty
            ? ""
            : "\nAvoid repeating these recent prompts: " + recentPrompts.prefix(4).joined(separator: " | ")
        let hasTranscodable = hasVideos || hasImages || hasAudio || filenames.contains {
            StudioCapabilityRegistry.isTranscodableMediaFilename($0)
        }
        let scopeNote = filenames.isEmpty
            ? "tailored for file-free creation using ONLY the live tools listed below, or general media format/codec questions"
            : "tailored to the attached file metadata"
        let attachedExts = Array(Set(filenames.map { URL(filePath: $0).pathExtension.uppercased() }.filter { !$0.isEmpty })).sorted().joined(separator: ", ")
        let formatsLine = attachedExts.isEmpty ? "" : "\nAttached formats: \(attachedExts)"
        let clippedMeta = richFileContext.map { $0.count > 480 ? String($0.prefix(480)) + "…" : $0 }
        let metadataBlock = (clippedMeta?.isEmpty == false) ? "\nMetadata:\n\(clippedMeta!)" : ""
        let prompt = """
        \(nativeDirective)
        Attached file count: \(filenames.count)
        Types: videos=\(hasVideos), images=\(hasImages), audio=\(hasAudio), pdfs=\(hasPDFs), zips=\(effectiveHasZIPs), textDocs=\(hasTextDocuments)\(formatsLine)\(metadataBlock)
        """
        let instructions = await fitCapabilitiesSummaryToContextBudget(
            hasVideos: hasVideos,
            hasImages: hasImages,
            hasAudio: hasAudio,
            hasPDFs: hasPDFs,
            hasZIPs: effectiveHasZIPs,
            hasTextDocuments: hasTextDocuments,
            hasTranscodableMedia: hasTranscodable,
            fileCount: filenames.count,
            promptText: prompt
        ) { caps in
            """
            You suggest 4 diverse, immediately executable natural-language commands for MyConverter Studio (an all-purpose FFmpeg & Apple native file studio) \(scopeNote).
            Rules:
            - ALWAYS write every suggestion strictly in \(appLanguage). Never copy English phrases from these instructions.
            - Keep each suggestion to one crisp, single-line natural sentence (under 46 characters for CJK/Korean, under 10 words for European languages), with NO icons, bullets, or numbering.
            - NEVER include raw filenames or internal tool/operation identifiers (e.g. transcodeMedia, inspectOrCompareMedia, transformImages) — write plain natural user commands only.
            - NEVER suggest converting a single file to the exact same format it already has.
            - Suggest ONLY real capabilities listed below (automatically synced with Studio's registered tools):
            \(caps)\(avoidBlock)
            """
        }

        let session = StudioOnDeviceModelProvider.makeLocalSession(instructions: instructions)
        let initialOptions: GenerationOptions = {
            if #available(iOS 27.0, macOS 27.0, *) {
                return GenerationOptions(temperature: 0.6, toolCallingMode: .disallowed)
            }
            return GenerationOptions(temperature: 0.6)
        }()
        var lastEmittedCount = 0
        var finalItems: [String] = []
        func cleanSuggestion(_ raw: String?) -> String? {
            guard let raw else { return nil }
            let cleaned = stripLeadingInternalToolPrefix(stripWrappingQuotesAndBullets(raw))
            return cleaned.isEmpty ? nil : cleaned
        }
        func processPartialQuad(_ f1: String?, _ f2: String?, _ f3: String?, _ f4: String?) {
            var completedNow: [String] = []
            if let s1 = cleanSuggestion(f1), f2 != nil {
                completedNow.append(s1)
            }
            if let s2 = cleanSuggestion(f2), f3 != nil {
                completedNow.append(s2)
            }
            if let s3 = cleanSuggestion(f3), f4 != nil {
                completedNow.append(s3)
            }
            if completedNow.count > lastEmittedCount {
                lastEmittedCount = completedNow.count
                onPartial?(completedNow)
            }
            var allSeen = Set<String>()
            finalItems = [f1, f2, f3, f4]
                .compactMap(cleanSuggestion)
                .filter { allSeen.insert($0.lowercased()).inserted }
        }
        do {
            if filenames.isEmpty {
                for try await snapshot in session.streamResponse(
                    to: prompt,
                    generating: GenerableFileFreeInitialPrompts.self,
                    options: initialOptions
                ) {
                    try Task.checkCancellation()
                    let c = snapshot.content
                    processPartialQuad(c.visualOrCardCreation, c.speechOrDocumentCreation, c.templateOrUtilityCreation, c.mediaQuestionOrWorkflow)
                }
            } else {
                for try await snapshot in session.streamResponse(
                    to: prompt,
                    generating: GenerableCategorizedInitialPrompts.self,
                    options: initialOptions
                ) {
                    try Task.checkCancellation()
                    let c = snapshot.content
                    processPartialQuad(c.optimizationOrConversion, c.intelligenceOrLanguage, c.creativeOrVisual, c.chainedOrPrivacyWorkflow)
                }
            }
        } catch {
            if !finalItems.isEmpty { return finalItems }
            return []
        }
        return finalItems
    }

    /// Streams 3 registry-synchronized live typing completions while the user types.
    nonisolated static func suggestLiveCompletions(
        partialQuery: String,
        fileCount: Int,
        hasVideos: Bool,
        hasImages: Bool,
        hasAudio: Bool,
        hasPDFs: Bool,
        hasZIPs: Bool = false,
        hasTextDocuments: Bool,
        attachedExtensions: [String] = [],
        richFileContext: String? = nil,
        latestResultContext: String? = nil,
        recentPrompts: [String] = [],
        onPartial: (@Sendable ([String]) -> Void)? = nil
    ) async -> [String] {
        let trimmed = partialQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2, StudioOnDeviceModelProvider.isAvailable else { return [] }
        if #available(iOS 27.0, macOS 27.0, *), !StudioOnDeviceModelProvider.supportsGuidedGeneration { return [] }
        let targetLangCode = resolvedOutputLanguageCode(forUserText: trimmed)
        let appLanguage = activeAppLanguageDescriptor(forCode: targetLangCode)
        let nativeDirective = nativeOutputLanguageDirective(forCode: targetLangCode)
        let avoidBlock = recentPrompts.isEmpty
            ? ""
            : "\nRecent prompts (avoid exact repeats): " + recentPrompts.prefix(3).joined(separator: " | ")
        let resultBlock = (latestResultContext?.isEmpty == false)
            ? "\nLatest completed output (user may be chaining a follow-up): \(latestResultContext!)"
            : ""
        let hasTranscodable = hasVideos || hasImages || hasAudio || attachedExtensions.contains {
            StudioCapabilityRegistry.isTranscodableMediaFilename("file.\($0)")
        }
        let cleanExts = Array(Set(attachedExtensions.map { $0.uppercased() }.filter { !$0.isEmpty })).sorted().joined(separator: ", ")
        let formatsLine = cleanExts.isEmpty ? "" : "\nAttached formats: \(cleanExts)"
        let clippedMeta = richFileContext.map { $0.count > 420 ? String($0.prefix(420)) + "…" : $0 }
        let metadataBlock = (clippedMeta?.isEmpty == false) ? "\nMetadata:\n\(clippedMeta!)" : ""
        let query = """
        \(nativeDirective)
        Partial input: "\(trimmed)"
        Attached files: count=\(fileCount), video=\(hasVideos), image=\(hasImages), audio=\(hasAudio), pdf=\(hasPDFs), zip=\(hasZIPs), text=\(hasTextDocuments)\(formatsLine)\(resultBlock)\(metadataBlock)
        """
        let instructions = await fitCapabilitiesSummaryToContextBudget(
            hasVideos: hasVideos,
            hasImages: hasImages,
            hasAudio: hasAudio,
            hasPDFs: hasPDFs,
            hasZIPs: hasZIPs,
            hasTextDocuments: hasTextDocuments,
            hasTranscodableMedia: hasTranscodable,
            fileCount: fileCount,
            promptText: query
        ) { caps in
            """
            You generate 3 complementary, immediately executable natural-language Studio commands from the user's partial input:
            1) directCompletion: completes the user's exact conversion/edit/analysis intent crisply.
            2) chainedWorkflowExpansion: elevates the user's intent into a practical 2-step FFmpeg or Apple native workflow.
            3) creativeAlternative: offers a distinct format, quality, or privacy-optimized alternative.
            Rules:
            - ALWAYS write ALL 3 suggestions strictly in \(appLanguage), matching the user's natural typing language.
            - Keep each to one natural sentence (under 50 chars for CJK/Korean, under 11 words for European languages), with NO icons, bullets, numbering, or quotes.
            - NEVER include raw filenames, internal tool/operation identifiers (e.g. transcodeMedia, transformImages), or suggest converting a single file to the exact same format it already has.
            - Suggest ONLY capabilities listed below (automatically synced with Studio's registered tools):
            \(caps)\(avoidBlock)
            """
        }
        let lowerInput = trimmed.lowercased()
        let session = StudioOnDeviceModelProvider.makeLocalSession(instructions: instructions)
        let liveOptions: GenerationOptions = {
            if #available(iOS 27.0, macOS 27.0, *) {
                return GenerationOptions(temperature: 0.35, toolCallingMode: .disallowed)
            }
            return GenerationOptions(temperature: 0.35)
        }()
        var lastEmittedCount = 0
        var finalItems: [String] = []
        do {
            for try await snapshot in session.streamResponse(
                to: query,
                generating: GenerableLiveCompletions.self,
                options: liveOptions
            ) {
                try Task.checkCancellation()
                let c = snapshot.content
                func cleanCompletion(_ raw: String?) -> String? {
                    guard let raw else { return nil }
                    let cleaned = stripLeadingInternalToolPrefix(stripWrappingQuotesAndBullets(raw))
                    return (!cleaned.isEmpty && cleaned.lowercased() != lowerInput) ? cleaned : nil
                }
                var completedNow: [String] = []
                if let d = cleanCompletion(c.directCompletion), c.chainedWorkflowExpansion != nil {
                    completedNow.append(d)
                }
                if let ch = cleanCompletion(c.chainedWorkflowExpansion), c.creativeAlternative != nil {
                    completedNow.append(ch)
                }
                if completedNow.count > lastEmittedCount {
                    lastEmittedCount = completedNow.count
                    onPartial?(completedNow)
                }
                var seen = Set<String>()
                finalItems = [c.directCompletion, c.chainedWorkflowExpansion, c.creativeAlternative]
                    .compactMap(cleanCompletion)
                    .filter { seen.insert($0.lowercased()).inserted }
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

    /// Refines a brief draft into a concrete, registry-synchronized Studio prompt.
    nonisolated static func enhancePrompt(
        draft: String,
        fileCount: Int,
        hasVideos: Bool,
        hasImages: Bool,
        hasAudio: Bool,
        hasPDFs: Bool,
        hasZIPs: Bool = false,
        hasTextDocuments: Bool,
        attachedExtensions: [String] = [],
        richFileContext: String? = nil
    ) async -> String? {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, StudioOnDeviceModelProvider.isAvailable else { return nil }
        if #available(iOS 27.0, macOS 27.0, *), !StudioOnDeviceModelProvider.supportsGuidedGeneration { return nil }
        let targetLangCode = resolvedOutputLanguageCode(forUserText: trimmed)
        let appLanguage = activeAppLanguageDescriptor(forCode: targetLangCode)
        let nativeDirective = nativeOutputLanguageDirective(forCode: targetLangCode)
        let hasTranscodable = hasVideos || hasImages || hasAudio || attachedExtensions.contains {
            StudioCapabilityRegistry.isTranscodableMediaFilename("file.\($0)")
        }
        let clippedMeta = richFileContext.map { $0.count > 420 ? String($0.prefix(420)) + "…" : $0 }
        let metadataBlock = (clippedMeta?.isEmpty == false) ? "\nMetadata:\n\(clippedMeta!)" : ""
        let query = """
        \(nativeDirective)
        User draft: "\(trimmed)"
        Attached files: count=\(fileCount), video=\(hasVideos), image=\(hasImages), audio=\(hasAudio), pdf=\(hasPDFs), zip=\(hasZIPs), text=\(hasTextDocuments)\(metadataBlock)
        """
        let instructions = await fitCapabilitiesSummaryToContextBudget(
            hasVideos: hasVideos,
            hasImages: hasImages,
            hasAudio: hasAudio,
            hasPDFs: hasPDFs,
            hasZIPs: hasZIPs,
            hasTextDocuments: hasTextDocuments,
            hasTranscodableMedia: hasTranscodable,
            fileCount: fileCount,
            promptText: query
        ) { caps in
            """
            You refine a brief or vague user command into one crisp, specific, immediately executable natural-language prompt for MyConverter Studio (an all-purpose FFmpeg & Apple native file studio).
            Rules:
            - ALWAYS reply strictly in \(appLanguage), matching the user's active writing language organically.
            - Keep it to 1 natural sentence (under 75 chars for CJK/Korean, under 18 words for European languages), with no quotes, prefixes, internal tool names (e.g. transcodeMedia, transformImages), or explanations.
            - Use ONLY real capabilities listed below (automatically synced with Studio's registered tools):
            \(caps)
            """
        }
        let enhanceOptions: GenerationOptions = {
            if #available(iOS 27.0, macOS 27.0, *) {
                return GenerationOptions(samplingMode: .greedy, toolCallingMode: .disallowed)
            }
            return GenerationOptions(samplingMode: .greedy)
        }()
        guard let response = try? await StudioOnDeviceModelProvider.makeLocalSession(instructions: instructions).respond(
            to: query,
            generating: GenerableEnhancedPrompt.self,
            options: enhanceOptions
        ) else {
            return nil
        }
        let refined = stripLeadingInternalToolPrefix(stripWrappingQuotesAndBullets(response.content.enhancedPrompt))
        return refined.isEmpty ? nil : refined
    }
}
#else
extension StudioAgentRunner {
    nonisolated static func resolvedOutputNLLanguage(forUserText text: String? = nil) -> NLLanguage {
        let code = Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en"
        return mapLanguageCodeToNLLanguage(code)
    }

    nonisolated static func suggestFollowUpPrompts(
        originalPrompt: String,
        result: StudioExecutionResult,
        attachedExtensions: [String] = []
    ) async -> [String] {
        []
    }

    nonisolated static func suggestInitialPrompts(
        filenames: [String],
        hasVideos: Bool,
        hasImages: Bool,
        hasAudio: Bool,
        hasPDFs: Bool,
        hasZIPs: Bool = false,
        hasTextDocuments: Bool,
        richFileContext: String? = nil,
        recentPrompts: [String] = [],
        onPartial: (@Sendable ([String]) -> Void)? = nil
    ) async -> [String] {
        []
    }

    nonisolated static func suggestLiveCompletions(
        partialQuery: String,
        fileCount: Int,
        hasVideos: Bool,
        hasImages: Bool,
        hasAudio: Bool,
        hasPDFs: Bool,
        hasZIPs: Bool = false,
        hasTextDocuments: Bool,
        attachedExtensions: [String] = [],
        richFileContext: String? = nil,
        latestResultContext: String? = nil,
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
        hasZIPs: Bool = false,
        hasTextDocuments: Bool,
        attachedExtensions: [String] = [],
        richFileContext: String? = nil
    ) async -> String? {
        nil
    }
}
#endif

extension StudioAgentRunner {
    nonisolated static func mapLanguageCodeToNLLanguage(_ rawCode: String) -> NLLanguage {
        let code = rawCode.lowercased()
        if code.hasPrefix("ko") { return .korean }
        if code.hasPrefix("ja") { return .japanese }
        if code.hasPrefix("zh-hant") || code.hasPrefix("zh-tw") || code.hasPrefix("zh-hk") { return .traditionalChinese }
        if code.hasPrefix("zh") { return .simplifiedChinese }
        if code.hasPrefix("de") { return .german }
        if code.hasPrefix("es") { return .spanish }
        if code.hasPrefix("fr") { return .french }
        if code.hasPrefix("it") { return .italian }
        if code.hasPrefix("pt") { return .portuguese }
        return .english
    }
}

extension StudioAgentRunner {
    /// Removes accidental leading bullet/number prefixes and wrapping quotes emitted by small on-device models.
    nonisolated static func stripWrappingQuotesAndBullets(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = text.range(of: #"^(?:[-*•·]+|\d+[.)])\s+"#, options: .regularExpression) {
            text.removeSubrange(range)
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let quotePairs: [(Character, Character)] = [("\"", "\""), ("'", "'"), ("“", "”"), ("‘", "’")]
        for (open, close) in quotePairs {
            if text.count >= 2, text.first == open, text.last == close {
                text = String(text.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return text
    }

    /// Strips accidental leading live internal tool-name prefixes (e.g. "transcodeMedia: ...")
    /// emitted by small on-device models, derived dynamically from `registeredLiveToolNames`.
    nonisolated static func stripLeadingInternalToolPrefix(_ raw: String) -> String {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        #if canImport(FoundationModels)
        for toolName in StudioCapabilityRegistry.registeredLiveToolNames {
            let colonPrefix = toolName + ":"
            if text.lowercased().hasPrefix(colonPrefix.lowercased()) {
                let remainder = String(text.dropFirst(colonPrefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !remainder.isEmpty { return remainder }
            }
        }
        #endif
        return text
    }
}
