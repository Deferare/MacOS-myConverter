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


// MARK: - macOS 27 Multi-Profile On-Device DynamicProfile (3-State Orchestrator)

#if canImport(FoundationModels)
@available(iOS 27.0, macOS 27.0, *)
extension SessionPropertyValues {
    @SessionPropertyEntry
    nonisolated var studioToolCallCount: Int = 0

    /// Tracks `activateMediaToolkit` swaps separately from media execution steps so
    /// mounting a toolkit never prematurely triggers the Finalize profile.
    @SessionPropertyEntry
    nonisolated var studioToolkitSwapCount: Int = 0

    /// Tracks `manageWorkspaceFiles` subset/reorder switches separately so selecting
    /// target files never burns a media execution slot or drops `.required` before processing.
    @SessionPropertyEntry
    nonisolated var studioWorkspaceSwitchCount: Int = 0

    /// Strict 2-slot LRU queue of dynamically mounted `StudioMediaDomain`s updated
    /// natively by `StudioActivateToolkitTool` via `@SessionProperty`.
    @SessionPropertyEntry
    nonisolated var studioActiveDomainQueue: [StudioMediaDomain] = []

    @SessionPropertyEntry
    nonisolated var studioClarificationAsked: Bool = false

    /// Set true immediately after `activateMediaToolkit` mounts or swaps a toolkit and cleared
    /// once a mounted execution tool runs, so multi-stage pipelines enforce `.required` on the
    /// next turn instead of letting the on-device model exit prematurely.
    @SessionPropertyEntry
    nonisolated var studioAwaitingMountedToolExecution: Bool = false

    /// Live media kinds & file count of `context.currentFiles`, refreshed after each tool step
    /// so `DynamicProfile` and `activateMediaToolkit`'s dynamic schema adapt automatically
    /// during multi-stage pipelines (e.g. PDF → images → imageEdit, video → audio → proAudioDSP).
    @SessionPropertyEntry
    nonisolated var studioLiveMediaKinds: Set<StudioMediaKind>? = nil

    @SessionPropertyEntry
    nonisolated var studioLiveFileCount: Int? = nil

    /// Tracks whether any active workspace file is FFmpeg/VideoToolbox/ImageIO transcodable
    /// (video, audio, image, or subtitle) so `transcodeMedia` is never wastefully mounted for
    /// non-media `.text` files (`.md`, `.json`, `.docx`, `.csv`) yet dynamically mounts if a
    /// prior step produces transcodable media.
    @SessionPropertyEntry
    nonisolated var studioLiveHasTranscodableMedia: Bool? = nil

    /// Tracks whether the most recent `activateMediaToolkit` call actually mounted/swapped a domain
    /// so invalid or duplicate toolkit calls never burn a swap slot or lock `.required`.
    @SessionPropertyEntry
    nonisolated var studioLastToolkitSwapApplied: Bool = false

    /// Set true when a tool step returns a recoverable diagnostic error so DynamicProfile
    /// keeps `.required` active for self-healing retry without burning an execution slot.
    @SessionPropertyEntry
    nonisolated var studioLastToolCallFailed: Bool = false

    /// Live human-readable step labels emitted as the on-device agent mounts and executes tools.
    @SessionPropertyEntry
    nonisolated var studioPlannedStepLabels: [String] = []
}

/// Declarative macOS 27 `LanguageModelSession.DynamicProfile` orchestrating 3 distinct
/// on-device execution profiles without keyword hardcoding or manual lock bridges:
/// 1. **Core Profile (Tier 1)**: Starts lean with `transcodeMedia`, `inspectOrCompareMedia`,
///    `activateMediaToolkit`, `manageWorkspaceFiles`, and `askUserClarification`. Enforces
///    `ToolCallingMode.required` on turn 0 when files are attached.
/// 2. **Domain-Expanded Profile (Tier 2)**: Activated automatically as soon as `activateMediaToolkit`
///    updates `@SessionProperty(\.studioActiveDomainQueue)`, mounting only the requested Apple
///    native media tools alongside core conversion tools within the device's context budget.
/// 3. **Finalize Profile**: Activated on clarification (`@SessionProperty(\.studioClarificationAsked)`)
///    or `maxToolCalls` with `.disallowed` to guarantee clean termination.
@available(iOS 27.0, macOS 27.0, *)
nonisolated struct StudioCodexDynamicProfile: LanguageModelSession.DynamicProfile {
    let model: any LanguageModel
    let coreSystemPrompt: String
    let tier1DomainMenu: String
    let coreTools: [any Tool]
    let context: StudioAgentContext
    let attachedKinds: Set<StudioMediaKind>
    let fileCount: Int
    let hasTranscodableMedia: Bool
    let requireInitialToolCall: Bool
    let maxToolCalls: Int
    let maxTier2Tools: Int
    let maxTier2ToolSchemaTokens: Int
    let maxActiveDomains: Int
    let reasoningLevel: ContextOptions.ReasoningLevel?
    let compactHistoryMaxChars: Int

    private var effectiveReasoningLevel: ContextOptions.ReasoningLevel? {
        model.capabilities.contains(.reasoning) ? reasoningLevel : nil
    }

    private var effectiveFinalizeReasoningLevel: ContextOptions.ReasoningLevel? {
        nil
    }
    let onReasoningWhisper: @Sendable (String) -> Void
    let onPlanReady: @Sendable (String) -> Void
    let onPlannedSteps: @Sendable ([String]) -> Void

    private let toolCallCount = SessionProperty(\.studioToolCallCount)
    private let toolkitSwapCount = SessionProperty(\.studioToolkitSwapCount)
    private let workspaceSwitchCount = SessionProperty(\.studioWorkspaceSwitchCount)
    private let activeDomainQueue = SessionProperty(\.studioActiveDomainQueue)
    private let clarificationAsked = SessionProperty(\.studioClarificationAsked)
    private let awaitingMountedToolExecution = SessionProperty(\.studioAwaitingMountedToolExecution)
    private let liveMediaKinds = SessionProperty(\.studioLiveMediaKinds)
    private let liveFileCount = SessionProperty(\.studioLiveFileCount)
    private let liveHasTranscodableMedia = SessionProperty(\.studioLiveHasTranscodableMedia)
    private let lastToolkitSwapApplied = SessionProperty(\.studioLastToolkitSwapApplied)
    private let lastToolCallFailed = SessionProperty(\.studioLastToolCallFailed)
    private let plannedStepLabels = SessionProperty(\.studioPlannedStepLabels)
    private var maxToolkitSwaps: Int { maxActiveDomains >= 3 ? 8 : 6 }
    private let maxWorkspaceSwitches = 4

    private var liveSupportsTranscode: Bool {
        effectiveFileCount > 0 && (
            liveHasTranscodableMedia.wrappedValue ?? hasTranscodableMedia
        )
    }

    private var effectiveKinds: Set<StudioMediaKind> {
        liveMediaKinds.wrappedValue ?? attachedKinds
    }

    private var effectiveFileCount: Int {
        liveFileCount.wrappedValue ?? fileCount
    }

    private var liveRelevantDomains: [StudioMediaDomain] {
        let relevant = StudioCapabilityRegistry.relevantDomains(
            attachedKinds: effectiveKinds,
            fileCount: effectiveFileCount
        )
        return relevant.isEmpty ? StudioMediaDomain.allCases : relevant
    }

    private func makeLiveActivateToolkitTool() -> StudioActivateToolkitTool {
        StudioActivateToolkitTool(
            context: context,
            allowedDomainNames: liveRelevantDomains.map(\.rawValue),
            maxActiveDomains: maxActiveDomains
        )
    }

    private var tier1ToolsLive: [any Tool] {
        let liveActivate = makeLiveActivateToolkitTool()
        var tools = coreTools.map { tool in
            tool.name == "activateMediaToolkit" ? liveActivate : tool
        }
        if toolkitSwapCount.wrappedValue >= maxToolkitSwaps {
            tools.removeAll { $0.name == "activateMediaToolkit" }
        }
        if workspaceSwitchCount.wrappedValue >= maxWorkspaceSwitches {
            tools.removeAll { $0.name == "manageWorkspaceFiles" }
        }
        // Respect trimToolsToFitContextBudget on turn 0; dynamically mount/unmount
        // core tools once a prior step mutates the workspace (e.g., 0 files -> generated file,
        // ZIP/PDF -> multiple images, or switching to non-media text/PDF) while staying strictly
        // within both maxTier2Tools and maxTier2ToolSchemaTokens.
        guard liveMediaKinds.wrappedValue != nil || liveFileCount.wrappedValue != nil else {
            return tools
        }
        if !liveSupportsTranscode {
            tools.removeAll { $0.name == "transcodeMedia" }
        }
        var seen = Set(tools.map(\.name))
        var usedSchemaTokens = tools.reduce(0) { sum, tool in
            sum + StudioCapabilityRegistry.estimatedSchemaTokens(forToolName: tool.name)
        }
        func mountWithinTier1Budget(_ tool: any Tool, prioritizeFront: Bool = false) {
            guard !seen.contains(tool.name) else { return }
            let cost = StudioCapabilityRegistry.estimatedSchemaTokens(forToolName: tool.name)
            if (tools.count >= maxTier2Tools || usedSchemaTokens + cost > maxTier2ToolSchemaTokens),
               let clarificationIdx = tools.firstIndex(where: { $0.name == "askUserClarification" }) {
                tools.remove(at: clarificationIdx)
                seen.remove("askUserClarification")
                usedSchemaTokens -= StudioCapabilityRegistry.estimatedSchemaTokens(forToolName: "askUserClarification")
            }
            guard tools.count < maxTier2Tools, usedSchemaTokens + cost <= maxTier2ToolSchemaTokens else { return }
            seen.insert(tool.name)
            if prioritizeFront {
                tools.insert(tool, at: 0)
            } else {
                tools.append(tool)
            }
            usedSchemaTokens += cost
        }
        if liveSupportsTranscode {
            mountWithinTier1Budget(StudioTranscodeMediaTool(context: context), prioritizeFront: true)
        }
        if effectiveFileCount > 0 {
            mountWithinTier1Budget(StudioMediaInspectTool(context: context))
        }
        if effectiveFileCount >= 2 && workspaceSwitchCount.wrappedValue < maxWorkspaceSwitches {
            mountWithinTier1Budget(StudioWorkspaceFilesTool(context: context))
        }
        return tools
    }

    private func tier1InstructionsText(mountedTools: [any Tool]) -> String {
        let canActivateToolkit = mountedTools.contains { $0.name == "activateMediaToolkit" }
        let liveFilesNote: String = {
            guard (liveMediaKinds.wrappedValue != nil || liveFileCount.wrappedValue != nil),
                  effectiveFileCount > 0,
                  (effectiveKinds != attachedKinds || effectiveFileCount != fileCount) else { return "" }
            let kindSummary = effectiveKinds.map(\.rawValue).sorted().joined(separator: ", ")
            let kindClause = kindSummary.isEmpty ? "" : " (\(kindSummary))"
            return "\nWorkspace now holds \(effectiveFileCount) active file(s)\(kindClause) ready for processing or chaining."
        }()
        let recoveryNote = lastToolCallFailed.wrappedValue
            ? "\nThe previous tool step returned a recoverable diagnostic — adjust parameters or switch to a better-fitting tool and retry now."
            : ""
        guard canActivateToolkit else {
            return "\(coreSystemPrompt)\(liveFilesNote)\(recoveryNote)"
        }
        let dynamicMenu: String
        if liveMediaKinds.wrappedValue != nil || liveFileCount.wrappedValue != nil {
            dynamicMenu = StudioCapabilityRegistry.domainCatalogForAgent(
                attachedKinds: effectiveKinds,
                fileCount: effectiveFileCount
            )
        } else {
            dynamicMenu = tier1DomainMenu
        }
        return """
        \(coreSystemPrompt)\(liveFilesNote)\(recoveryNote)

        On-demand native toolkits — call `activateMediaToolkit(domains: [...])` to mount any specialized workflow on the next step (set `replaceExisting: true` when switching stages):
        \(dynamicMenu)
        """
    }

    private var finalizeInstructionsText: String {
        if clarificationAsked.wrappedValue {
            return """
            \(coreSystemPrompt)
            A clarification question with clickable options is now shown to the user. Reply with one brief sentence in the same language as the user's prompt inviting them to pick an option.
            """
        }
        if toolCallCount.wrappedValue == 0 {
            return """
            \(coreSystemPrompt)
            No media processing tool was executed. Do NOT claim the task is complete; briefly explain what was missing or how the user should refine the request in one short sentence in the user's language.
            """
        }
        return """
        \(coreSystemPrompt)
        Tool execution is complete. Reply with one crisp final sentence in the same language as the user's prompt.
        """
    }

    /// Mounts newly activated native domain tools first (most recently activated prioritized),
    /// guarantees `activateMediaToolkit` stays available for stage switching, and strictly
    /// enforces both `maxTier2Tools` and `maxTier2ToolSchemaTokens` so on-device 4K/8K
    /// context budgets are never exceeded even with rich multi-parameter tool schemas.
    private func buildExpandedTools(for orderedDomains: [StudioMediaDomain]) -> [any Tool] {
        var combined: [any Tool] = []
        var seen = Set<String>()
        var usedSchemaTokens = 0
        let canSwitchWorkspace = workspaceSwitchCount.wrappedValue < maxWorkspaceSwitches
        let needsWorkspaceSelector = canSwitchWorkspace && (effectiveFileCount >= 2 || coreTools.contains(where: { $0.name == "manageWorkspaceFiles" }))
        func addRequired(_ tool: any Tool) {
            if seen.insert(tool.name).inserted {
                combined.append(tool)
                usedSchemaTokens += StudioCapabilityRegistry.estimatedSchemaTokens(forToolName: tool.name)
            }
        }
        @discardableResult
        func addIfFitsBudget(_ tool: any Tool) -> Bool {
            guard combined.count < maxTier2Tools, !seen.contains(tool.name) else { return false }
            let cost = StudioCapabilityRegistry.estimatedSchemaTokens(forToolName: tool.name)
            guard usedSchemaTokens + cost <= maxTier2ToolSchemaTokens else { return false }
            seen.insert(tool.name)
            combined.append(tool)
            usedSchemaTokens += cost
            return true
        }
        // 1. Most recently activated domain's tools always take top priority
        if let latestDomain = orderedDomains.last {
            for tool in StudioAgentRunner.buildDomainTools(for: latestDomain, context: context) {
                addRequired(tool)
            }
        }
        // 2. Preserve live activateMediaToolkit while swap budget remains so multi-stage pipelines can swap domains
        if toolkitSwapCount.wrappedValue < maxToolkitSwaps {
            addRequired(makeLiveActivateToolkitTool())
        }

        // 3. On 4K multi-file workflows with a 2-tool domain, prioritize manageWorkspaceFiles so
        // the model never loses file-selection capability; otherwise mount transcodeMedia first
        // when the live workspace contains transcodable media, the domain is transcode-adjacent
        // (or a prior step newly produced transcodable media, e.g. PDF -> images or 0 files -> poster),
        // and its schema fits within maxTier2ToolSchemaTokens.
        let latestSupportsTranscodeChaining = orderedDomains.last.map(StudioCapabilityRegistry.isTranscodeAdjacentDomain) ?? true
        let workspaceGainedTranscodableMedia = liveSupportsTranscode && !hasTranscodableMedia
        let prioritizeSelectorOnConstrainedMultiFile = maxTier2Tools <= 4 && needsWorkspaceSelector && combined.count >= 3
        if prioritizeSelectorOnConstrainedMultiFile {
            let selector = coreTools.first(where: { $0.name == "manageWorkspaceFiles" })
                ?? StudioWorkspaceFilesTool(context: context)
            addIfFitsBudget(selector)
        }
        if liveSupportsTranscode && (maxTier2Tools > 4 || latestSupportsTranscodeChaining || workspaceGainedTranscodableMedia) {
            let transcodeTool = coreTools.first(where: { $0.name == "transcodeMedia" })
                ?? StudioTranscodeMediaTool(context: context)
            addIfFitsBudget(transcodeTool)
        }

        // 4. Mount manageWorkspaceFiles in multi-file / previous-output workflows when budget allows
        if needsWorkspaceSelector {
            let selector = coreTools.first(where: { $0.name == "manageWorkspaceFiles" })
                ?? StudioWorkspaceFilesTool(context: context)
            addIfFitsBudget(selector)
        }

        // 5. Mount older domain's tools (if 2+ domains are active) while within slot & token budgets
        if orderedDomains.count > 1 {
            for olderDomain in orderedDomains.dropLast().reversed() {
                for tool in StudioAgentRunner.buildDomainTools(for: olderDomain, context: context) {
                    guard combined.count < maxTier2Tools else { break }
                    addIfFitsBudget(tool)
                }
            }
        }

        // 6. Fill remaining slots up to maxTier2Tools & maxTier2ToolSchemaTokens with live-aware secondary core tools
        let secondaryCoreOrder = ["inspectOrCompareMedia", "askUserClarification"]
        for preferredName in secondaryCoreOrder {
            guard combined.count < maxTier2Tools else { break }
            if let coreTool = coreTools.first(where: { $0.name == preferredName }) {
                addIfFitsBudget(coreTool)
            } else if preferredName == "inspectOrCompareMedia", effectiveFileCount > 0 {
                addIfFitsBudget(StudioMediaInspectTool(context: context))
            }
        }
        return combined
    }

    /// Uses compact, file-relevant domain names instead of repeating the full Tier-1 menu,
    /// reclaiming ~450-550 tokens inside the 4K on-device context window for Tier-2 tool schemas.
    private func buildExpandedInstructions(for orderedDomains: [StudioMediaDomain], mountedTools: [any Tool]) -> String {
        let activeSet = Set(orderedDomains)
        let activeNames = orderedDomains.map(\.rawValue).joined(separator: ", ")
        let swappable = liveRelevantDomains
            .filter { !activeSet.contains($0) }
            .map(\.rawValue)
            .joined(separator: ", ")
        let swapHint = swappable.isEmpty
            ? ""
            : " (other domains: \(swappable))"
        let liveFilesNote: String = {
            guard (liveMediaKinds.wrappedValue != nil || liveFileCount.wrappedValue != nil),
                  effectiveFileCount > 0,
                  (effectiveKinds != attachedKinds || effectiveFileCount != fileCount) else { return "" }
            let kindSummary = effectiveKinds.map(\.rawValue).sorted().joined(separator: ", ")
            let kindClause = kindSummary.isEmpty ? "" : " (\(kindSummary))"
            return "\nWorkspace now holds \(effectiveFileCount) active file(s)\(kindClause) ready for processing or chaining."
        }()
        let isTranscodeMounted = mountedTools.contains { $0.name == "transcodeMedia" }
        let canActivateToolkit = mountedTools.contains { $0.name == "activateMediaToolkit" }
        let transcodeHint: String
        if isTranscodeMounted && canActivateToolkit {
            transcodeHint = "Chain with `transcodeMedia` for format conversion, or call `activateMediaToolkit(domains: [...], replaceExisting: true)` to switch stages\(swapHint). "
        } else if isTranscodeMounted {
            transcodeHint = "Chain with `transcodeMedia` for format conversion if needed. "
        } else if canActivateToolkit && liveSupportsTranscode {
            transcodeHint = "Call `activateMediaToolkit(domains: [], returnToCore: true)` to return to Tier-1 `transcodeMedia`, or `activateMediaToolkit(domains: [...], replaceExisting: true)` to switch stages\(swapHint). "
        } else if canActivateToolkit {
            transcodeHint = "Call `activateMediaToolkit(domains: [...], replaceExisting: true)` if you need to switch stages\(swapHint). "
        } else {
            transcodeHint = ""
        }
        let recoveryNote = lastToolCallFailed.wrappedValue
            ? "\nThe previous tool step returned a recoverable diagnostic — adjust parameters or switch to a better-fitting tool and retry now."
            : ""
        return """
        \(coreSystemPrompt)\(liveFilesNote)\(recoveryNote)

        Active toolkits: \(activeNames).
        Call the mounted tool(s) now. \(transcodeHint)Verify `Verified outputs:`, then reply with one crisp sentence in the user's language.
        """
    }

    private func friendlyToolStepName(toolName: String) -> String {
        StudioCapabilityRegistry.stepDisplayName(forToolName: toolName)
    }

    private func friendlyToolCallWhisper(toolName: String, stepNumber: Int) -> String {
        let stepName = friendlyToolStepName(toolName: toolName)
        switch toolName {
        case "activateMediaToolkit", "askUserClarification":
            return stepName
        default:
            return String(localized: "Step \(stepNumber) · \(stepName)")
        }
    }

    private func handleReasoning(_ reasoning: Transcript.Reasoning) {
        if let snippet = StudioAgentRunner.extractReasoningSnippet(from: reasoning) {
            onReasoningWhisper(snippet)
            onPlanReady(snippet)
        }
    }

    private func handleToolCall(_ toolCall: Transcript.ToolCall) {
        let stepNum = toolCallCount.wrappedValue + 1
        let whisper = friendlyToolCallWhisper(toolName: toolCall.toolName, stepNumber: stepNum)
        onReasoningWhisper(whisper)
        // Meta-orchestration tools do not emit onStepCompleted; excluding them prevents ghost steps
        // in livePlannedSteps and keeps step pills synchronized with liveStepTrace across all locales.
        let isMetaTool = toolCall.toolName == "activateMediaToolkit"
            || toolCall.toolName == "askUserClarification"
            || toolCall.toolName == "manageWorkspaceFiles"
        if !isMetaTool {
            var labels = plannedStepLabels.wrappedValue
            let cleanLabel = friendlyToolStepName(toolName: toolCall.toolName)
            if labels.last != cleanLabel {
                labels.append(cleanLabel)
                plannedStepLabels.wrappedValue = labels
                onPlannedSteps(labels)
            }
        }
    }

    private func handleToolOutput(_ toolCall: Transcript.ToolCall) async {
        if toolCall.toolName == "activateMediaToolkit" {
            // Count every activateMediaToolkit invocation (including invalid/duplicate ones)
            // so a confused model can never spin indefinitely before hitting maxToolkitSwaps.
            toolkitSwapCount.wrappedValue += 1
            let wasInvalidDomain = await context.consumeRecoverableFailureFlag()
            let hadPriorRecoverableFailure = lastToolCallFailed.wrappedValue
            if lastToolkitSwapApplied.wrappedValue {
                awaitingMountedToolExecution.wrappedValue = !activeDomainQueue.wrappedValue.isEmpty || effectiveFileCount > 0
                lastToolCallFailed.wrappedValue = false
            } else if wasInvalidDomain {
                lastToolCallFailed.wrappedValue = true
                awaitingMountedToolExecution.wrappedValue = false
            } else {
                // Duplicate activation of an already-mounted domain: keep .required active if
                // a mounted tool is still awaiting execution or recovering from a failed step.
                lastToolCallFailed.wrappedValue = false
                if !activeDomainQueue.wrappedValue.isEmpty && (toolCallCount.wrappedValue == 0 || hadPriorRecoverableFailure) {
                    awaitingMountedToolExecution.wrappedValue = true
                }
            }
            lastToolkitSwapApplied.wrappedValue = false
        } else if toolCall.toolName == "manageWorkspaceFiles" {
            workspaceSwitchCount.wrappedValue += 1
            let failed = await context.consumeRecoverableFailureFlag()
            lastToolCallFailed.wrappedValue = failed
            let state = await context.currentWorkspaceState()
            liveMediaKinds.wrappedValue = state.kinds
            liveFileCount.wrappedValue = state.fileCount
            liveHasTranscodableMedia.wrappedValue = state.hasTranscodableMedia
            // Enforce a follow-up processing step after switching active workspace files so
            // multi-file branching (e.g. file 1 -> videoEdit, file 2 -> imageEdit) never exits early.
            awaitingMountedToolExecution.wrappedValue = !failed && state.fileCount > 0
        } else if toolCall.toolName == "askUserClarification" {
            awaitingMountedToolExecution.wrappedValue = false
            lastToolCallFailed.wrappedValue = false
        } else {
            let wasRecoverableFailure = await context.consumeRecoverableFailureFlag()
            if wasRecoverableFailure {
                lastToolCallFailed.wrappedValue = true
                let failedLabel = friendlyToolStepName(toolName: toolCall.toolName)
                var labels = plannedStepLabels.wrappedValue
                if labels.last == failedLabel {
                    labels.removeLast()
                    plannedStepLabels.wrappedValue = labels
                    onPlannedSteps(labels)
                }
            } else {
                lastToolCallFailed.wrappedValue = false
                toolCallCount.wrappedValue += 1
                awaitingMountedToolExecution.wrappedValue = false
            }
            let state = await context.currentWorkspaceState()
            liveMediaKinds.wrappedValue = state.kinds
            liveFileCount.wrappedValue = state.fileCount
            liveHasTranscodableMedia.wrappedValue = state.hasTranscodableMedia
        }
    }

    var body: some LanguageModelSession.DynamicProfile {
        let swapBudgetExhausted = toolkitSwapCount.wrappedValue > maxToolkitSwaps
            || (toolkitSwapCount.wrappedValue >= maxToolkitSwaps && !awaitingMountedToolExecution.wrappedValue)
        let workspaceBudgetExhausted = workspaceSwitchCount.wrappedValue > maxWorkspaceSwitches
            || (workspaceSwitchCount.wrappedValue >= maxWorkspaceSwitches && !awaitingMountedToolExecution.wrappedValue)
        if clarificationAsked.wrappedValue
            || toolCallCount.wrappedValue >= maxToolCalls
            || swapBudgetExhausted
            || workspaceBudgetExhausted {
            Profile {
                Instructions(finalizeInstructionsText)
            }
            .model(model)
            .samplingMode(.greedy)
            .reasoningLevel(effectiveFinalizeReasoningLevel)
            .maximumResponseTokens(clarificationAsked.wrappedValue ? 96 : (toolCallCount.wrappedValue > 0 ? 384 : nil))
            .toolCallingMode(.disallowed)
            .transcriptErrorHandlingPolicy(.preserveTranscript)
            .historyTransform { entries in
                StudioAgentRunner.compactTranscriptEntries(entries, maxOlderToolOutputChars: compactHistoryMaxChars)
            }
        } else if !activeDomainQueue.wrappedValue.isEmpty {
            let expandedTools = buildExpandedTools(for: activeDomainQueue.wrappedValue)
            let supportsTools = model.capabilities.contains(.toolCalling)
            Profile {
                Instructions(buildExpandedInstructions(for: activeDomainQueue.wrappedValue, mountedTools: expandedTools))
                expandedTools
            }
            .model(model)
            .samplingMode(.greedy)
            .reasoningLevel(effectiveReasoningLevel)
            .toolCallingMode((supportsTools && !expandedTools.isEmpty && (toolCallCount.wrappedValue == 0 || awaitingMountedToolExecution.wrappedValue || lastToolCallFailed.wrappedValue)) ? .required : .allowed)
            .transcriptErrorHandlingPolicy(.preserveTranscript)
            .historyTransform { entries in
                StudioAgentRunner.compactTranscriptEntries(entries, maxOlderToolOutputChars: compactHistoryMaxChars)
            }
            .onReasoning { reasoning in
                handleReasoning(reasoning)
            }
            .onToolCall { toolCall in
                handleToolCall(toolCall)
            }
            .onToolOutput { toolCall, _ in
                await handleToolOutput(toolCall)
            }
        } else {
            let mountedTier1Tools = tier1ToolsLive
            let supportsTools = model.capabilities.contains(.toolCalling)
            let mustExecuteTool = (toolCallCount.wrappedValue == 0 && (requireInitialToolCall || (workspaceSwitchCount.wrappedValue > 0 && effectiveFileCount > 0)))
                || awaitingMountedToolExecution.wrappedValue
                || lastToolCallFailed.wrappedValue
            Profile {
                Instructions(tier1InstructionsText(mountedTools: mountedTier1Tools))
                mountedTier1Tools
            }
            .model(model)
            .samplingMode(.greedy)
            .reasoningLevel(effectiveReasoningLevel)
            .toolCallingMode((supportsTools && !mountedTier1Tools.isEmpty && mustExecuteTool) ? .required : .allowed)
            .transcriptErrorHandlingPolicy(.preserveTranscript)
            .historyTransform { entries in
                StudioAgentRunner.compactTranscriptEntries(entries, maxOlderToolOutputChars: compactHistoryMaxChars)
            }
            .onReasoning { reasoning in
                handleReasoning(reasoning)
            }
            .onToolCall { toolCall in
                handleToolCall(toolCall)
            }
            .onToolOutput { toolCall, _ in
                await handleToolOutput(toolCall)
            }
        }
    }
}
#endif

