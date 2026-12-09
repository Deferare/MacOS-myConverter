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

    /// Strict LRU queue of dynamically mounted `StudioMediaDomain`s updated
    /// natively by `StudioActivateToolkitTool` via `@SessionProperty`.
    @SessionPropertyEntry
    nonisolated var studioActiveDomainQueue: [StudioMediaDomain] = []

    /// Ordered queue of explicitly activated domains that have not yet executed a tool.
    /// Ensures multi-stage cross-domain plans run every requested stage before exiting.
    @SessionPropertyEntry
    nonisolated var studioPendingDomainQueue: [StudioMediaDomain] = []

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

    /// Tracks whether `initialActiveDomains` / `initialPendingDomains` (used by compact
    /// continuation sessions) have been seeded into the live `@SessionProperty` queues.
    @SessionPropertyEntry
    nonisolated var studioDidSeedInitialDomains: Bool = false

    /// Counts consecutive duplicate-action blocks so a looping on-device model releases
    /// `.required` immediately and terminates cleanly instead of spinning to `maxToolCalls`.
    @SessionPropertyEntry
    nonisolated var studioConsecutiveDuplicateBlocks: Int = 0

    /// Set true when the immediately preceding tool call was skipped as a duplicate step.
    @SessionPropertyEntry
    nonisolated var studioLastToolWasDuplicate: Bool = false

    /// Tracks consecutive tool executions inside the same domain to prevent unrequested wandering.
    @SessionPropertyEntry
    nonisolated var studioConsecutiveSameDomainCalls: Int = 0

    @SessionPropertyEntry
    nonisolated var studioLastExecutedDomainRaw: String = ""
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
    var initialActiveDomains: [StudioMediaDomain] = []
    var initialPendingDomains: [StudioMediaDomain] = []
    var initialPlannedStepLabels: [String] = []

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
    private let pendingDomainQueue = SessionProperty(\.studioPendingDomainQueue)
    private let clarificationAsked = SessionProperty(\.studioClarificationAsked)
    private let awaitingMountedToolExecution = SessionProperty(\.studioAwaitingMountedToolExecution)
    private let liveMediaKinds = SessionProperty(\.studioLiveMediaKinds)
    private let liveFileCount = SessionProperty(\.studioLiveFileCount)
    private let liveHasTranscodableMedia = SessionProperty(\.studioLiveHasTranscodableMedia)
    private let lastToolkitSwapApplied = SessionProperty(\.studioLastToolkitSwapApplied)
    private let lastToolCallFailed = SessionProperty(\.studioLastToolCallFailed)
    private let plannedStepLabels = SessionProperty(\.studioPlannedStepLabels)
    private let didSeedInitialDomains = SessionProperty(\.studioDidSeedInitialDomains)
    private let consecutiveDuplicateBlocks = SessionProperty(\.studioConsecutiveDuplicateBlocks)
    private let lastToolWasDuplicate = SessionProperty(\.studioLastToolWasDuplicate)
    private let consecutiveSameDomainCalls = SessionProperty(\.studioConsecutiveSameDomainCalls)
    private let lastExecutedDomainRaw = SessionProperty(\.studioLastExecutedDomainRaw)
    private var maxToolkitSwaps: Int { maxActiveDomains >= 3 ? 8 : 6 }
    private let maxWorkspaceSwitches = 4

    private var effectiveActiveDomainQueue: [StudioMediaDomain] {
        if !didSeedInitialDomains.wrappedValue && activeDomainQueue.wrappedValue.isEmpty && !initialActiveDomains.isEmpty {
            return initialActiveDomains
        }
        return activeDomainQueue.wrappedValue
    }

    private var effectivePendingDomainQueue: [StudioMediaDomain] {
        if !didSeedInitialDomains.wrappedValue && pendingDomainQueue.wrappedValue.isEmpty && !initialPendingDomains.isEmpty {
            return initialPendingDomains
        }
        return pendingDomainQueue.wrappedValue
    }

    private var effectiveAwaitingMountedToolExecution: Bool {
        awaitingMountedToolExecution.wrappedValue
            || (!didSeedInitialDomains.wrappedValue && !initialPendingDomains.isEmpty)
    }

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
        // Clarification is only valid before media execution starts; once outputs exist, never
        // allow askUserClarification to hijack or discard completed work.
        if toolCallCount.wrappedValue > 0 {
            tools.removeAll { $0.name == "askUserClarification" }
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

    /// Orders active domains so unexecuted (pending) stages run in their requested order first,
    /// followed by any already-executed active domains in recency order.
    private func prioritizedActiveDomains(for orderedDomains: [StudioMediaDomain]) -> [StudioMediaDomain] {
        let activeSet = Set(orderedDomains)
        var prioritized: [StudioMediaDomain] = []
        var seen = Set<StudioMediaDomain>()
        for pending in effectivePendingDomainQueue where activeSet.contains(pending) {
            if seen.insert(pending).inserted {
                prioritized.append(pending)
            }
        }
        for domain in orderedDomains.reversed() where seen.insert(domain).inserted {
            prioritized.append(domain)
        }
        return prioritized
    }

    /// Mounts explicitly activated native domain tools first (preserving pending stage order so
    /// multi-domain requests are never starved by opportunistic core tools), guarantees
    /// `activateMediaToolkit` stays available for stage switching, and strictly enforces
    /// `maxTier2ToolSchemaTokens` so on-device 4K/8K context budgets are never exceeded.
    private func buildExpandedTools(for orderedDomains: [StudioMediaDomain]) -> [any Tool] {
        var combined: [any Tool] = []
        var seen = Set<String>()
        var usedSchemaTokens = 0
        let prioritizedDomains = prioritizedActiveDomains(for: orderedDomains)
        let effectiveMaxTools = prioritizedDomains.count >= 2 ? max(maxTier2Tools, 5) : maxTier2Tools
        let canSwitchWorkspace = workspaceSwitchCount.wrappedValue < maxWorkspaceSwitches
        let needsWorkspaceSelector = canSwitchWorkspace && (effectiveFileCount >= 2 || coreTools.contains(where: { $0.name == "manageWorkspaceFiles" }))
        func addRequired(_ tool: any Tool) {
            if seen.insert(tool.name).inserted {
                combined.append(tool)
                usedSchemaTokens += StudioCapabilityRegistry.estimatedSchemaTokens(forToolName: tool.name)
            }
        }
        @discardableResult
        func addIfFitsBudget(_ tool: any Tool, toolCap: Int = effectiveMaxTools) -> Bool {
            guard combined.count < toolCap, !seen.contains(tool.name) else { return false }
            let cost = StudioCapabilityRegistry.estimatedSchemaTokens(forToolName: tool.name)
            guard usedSchemaTokens + cost <= maxTier2ToolSchemaTokens else { return false }
            seen.insert(tool.name)
            combined.append(tool)
            usedSchemaTokens += cost
            return true
        }
        // 1. Primary (next pending or most recent) activated domain always takes top priority
        if let primaryDomain = prioritizedDomains.first {
            for tool in StudioAgentRunner.buildDomainTools(for: primaryDomain, context: context) {
                addRequired(tool)
            }
        }
        // 2. Preserve live activateMediaToolkit while swap budget remains so multi-stage pipelines can swap domains
        if toolkitSwapCount.wrappedValue < maxToolkitSwaps {
            addRequired(makeLiveActivateToolkitTool())
        }

        // 3. Mount all other explicitly requested active domains BEFORE opportunistic core tools
        // so multi-domain requests (e.g. stage1 + stage2) co-mount cleanly within the token budget.
        if prioritizedDomains.count > 1 {
            for secondaryDomain in prioritizedDomains.dropFirst() {
                for tool in StudioAgentRunner.buildDomainTools(for: secondaryDomain, context: context) {
                    guard combined.count < effectiveMaxTools else { break }
                    addIfFitsBudget(tool)
                }
            }
        }

        // 4. On 4K multi-file workflows with a single active domain, prioritize manageWorkspaceFiles
        // so the model never loses file-selection capability; otherwise mount transcodeMedia when
        // the live workspace contains transcodable media, the domain is transcode-adjacent
        // (or a prior step newly produced transcodable media), and its schema fits within budget.
        let primarySupportsTranscodeChaining = prioritizedDomains.first.map(StudioCapabilityRegistry.isTranscodeAdjacentDomain) ?? true
        let workspaceGainedTranscodableMedia = liveSupportsTranscode && !hasTranscodableMedia
        let prioritizeSelectorOnConstrainedMultiFile = maxTier2Tools <= 4 && needsWorkspaceSelector && combined.count >= 3
        if prioritizeSelectorOnConstrainedMultiFile {
            let selector = coreTools.first(where: { $0.name == "manageWorkspaceFiles" })
                ?? StudioWorkspaceFilesTool(context: context)
            addIfFitsBudget(selector, toolCap: maxTier2Tools)
        }
        if liveSupportsTranscode && (maxTier2Tools > 4 || primarySupportsTranscodeChaining || workspaceGainedTranscodableMedia) {
            let transcodeTool = coreTools.first(where: { $0.name == "transcodeMedia" })
                ?? StudioTranscodeMediaTool(context: context)
            addIfFitsBudget(transcodeTool, toolCap: maxTier2Tools)
        }

        // 5. Mount manageWorkspaceFiles in multi-file / previous-output workflows when budget allows
        if needsWorkspaceSelector {
            let selector = coreTools.first(where: { $0.name == "manageWorkspaceFiles" })
                ?? StudioWorkspaceFilesTool(context: context)
            addIfFitsBudget(selector, toolCap: maxTier2Tools)
        }

        // 6. Fill remaining slots up to maxTier2Tools & maxTier2ToolSchemaTokens with live-aware secondary core tools.
        // Unmount askUserClarification once any media step has executed so completed outputs can never be discarded.
        let secondaryCoreOrder = toolCallCount.wrappedValue > 0
            ? ["inspectOrCompareMedia"]
            : ["inspectOrCompareMedia", "askUserClarification"]
        for preferredName in secondaryCoreOrder {
            guard combined.count < maxTier2Tools else { break }
            if let coreTool = coreTools.first(where: { $0.name == preferredName }) {
                addIfFitsBudget(coreTool, toolCap: maxTier2Tools)
            } else if preferredName == "inspectOrCompareMedia", effectiveFileCount > 0 {
                addIfFitsBudget(StudioMediaInspectTool(context: context), toolCap: maxTier2Tools)
            }
        }
        return combined
    }

    /// Uses compact, live-tool-annotated domain hints instead of repeating the full Tier-1 menu,
    /// reclaiming ~450-550 tokens inside the 4K on-device context window for Tier-2 tool schemas.
    private func buildExpandedInstructions(for orderedDomains: [StudioMediaDomain], mountedTools: [any Tool]) -> String {
        let activeSet = Set(orderedDomains)
        let prioritizedDomains = prioritizedActiveDomains(for: orderedDomains)
        let activeNames = prioritizedDomains.map(\.rawValue).joined(separator: ", ")
        let pendingDomains = effectivePendingDomainQueue.filter { activeSet.contains($0) }
        let pendingNote = pendingDomains.isEmpty
            ? ""
            : "\nPending activated toolkit(s) not yet executed: \(pendingDomains.map(\.rawValue).joined(separator: ", "))."
        let swappable = liveRelevantDomains
            .filter { !activeSet.contains($0) }
            .map(StudioCapabilityRegistry.compactDomainHint(for:))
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
        let duplicateNote = lastToolWasDuplicate.wrappedValue
            ? "\nYour previous call repeated an already-completed step and was skipped. Do NOT call that operation again — switch to another needed toolkit via `activateMediaToolkit(domains: [...], replaceExisting: true)` or finish now without calling tools."
            : ""
        let sameDomainCheckpoint = (consecutiveSameDomainCalls.wrappedValue >= 2 && !effectiveAwaitingMountedToolExecution)
            ? "\nCheckpoint: \(consecutiveSameDomainCalls.wrappedValue) step(s) already ran in '\(activeNames)'. Do NOT run extra unrequested operations in this toolkit — switch to another needed domain via `activateMediaToolkit(domains: [...], replaceExisting: true)` or finish now."
            : ""
        let actionDirective: String
        if toolCallCount.wrappedValue == 0 || effectiveAwaitingMountedToolExecution || lastToolCallFailed.wrappedValue {
            actionDirective = "Call the mounted tool(s) now. \(transcodeHint)"
        } else {
            actionDirective = "Completed \(toolCallCount.wrappedValue) step(s). Check `Verified outputs:` against the user's request: if every requested part is done, STOP calling tools and reply in one crisp sentence in the user's language. Do NOT invoke unrequested extra operations in the current toolkit. Only call another tool if an explicit part of the user's request is still unfinished (\(transcodeHint.isEmpty ? "switch toolkits if needed" : transcodeHint.trimmingCharacters(in: .whitespaces)))."
        }
        return """
        \(coreSystemPrompt)\(liveFilesNote)\(pendingNote)\(recoveryNote)\(duplicateNote)\(sameDomainCheckpoint)

        Active toolkits: \(activeNames).
        \(actionDirective)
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
        let stepNum = initialPlannedStepLabels.count + toolCallCount.wrappedValue + 1
        let whisper = friendlyToolCallWhisper(toolName: toolCall.toolName, stepNumber: stepNum)
        onReasoningWhisper(whisper)
        // Meta-orchestration tools do not emit onStepCompleted; excluding them prevents ghost steps
        // in livePlannedSteps and keeps step pills synchronized with liveStepTrace across all locales.
        let isMetaTool = toolCall.toolName == "activateMediaToolkit"
            || toolCall.toolName == "askUserClarification"
            || toolCall.toolName == "manageWorkspaceFiles"
        if !isMetaTool {
            var labels = plannedStepLabels.wrappedValue
            if labels.isEmpty && !initialPlannedStepLabels.isEmpty {
                labels = initialPlannedStepLabels
            }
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
            didSeedInitialDomains.wrappedValue = true
            // Count every activateMediaToolkit invocation (including invalid/duplicate ones)
            // so a confused model can never spin indefinitely before hitting maxToolkitSwaps.
            toolkitSwapCount.wrappedValue += 1
            let wasInvalidDomain = await context.consumeRecoverableFailureFlag()
            let hadPriorRecoverableFailure = lastToolCallFailed.wrappedValue
            if lastToolkitSwapApplied.wrappedValue {
                awaitingMountedToolExecution.wrappedValue = !activeDomainQueue.wrappedValue.isEmpty || effectiveFileCount > 0
                lastToolCallFailed.wrappedValue = false
                lastToolWasDuplicate.wrappedValue = false
                consecutiveDuplicateBlocks.wrappedValue = 0
                consecutiveSameDomainCalls.wrappedValue = 0
                lastExecutedDomainRaw.wrappedValue = ""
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
            await context.updateMirroredPendingDomains(pendingDomainQueue.wrappedValue)
        } else {
            if !didSeedInitialDomains.wrappedValue {
                if activeDomainQueue.wrappedValue.isEmpty && !initialActiveDomains.isEmpty {
                    activeDomainQueue.wrappedValue = initialActiveDomains
                }
                if pendingDomainQueue.wrappedValue.isEmpty && !initialPendingDomains.isEmpty {
                    pendingDomainQueue.wrappedValue = initialPendingDomains
                }
                didSeedInitialDomains.wrappedValue = true
            }
            if toolCall.toolName == "manageWorkspaceFiles" {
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
                let wasDuplicateBlock = await context.consumeDuplicateBlockFlag()
                let wasRecoverableFailure = await context.consumeRecoverableFailureFlag()
                if wasDuplicateBlock {
                    consecutiveDuplicateBlocks.wrappedValue += 1
                    lastToolWasDuplicate.wrappedValue = true
                    lastToolCallFailed.wrappedValue = false
                    awaitingMountedToolExecution.wrappedValue = false
                    let dupLabel = friendlyToolStepName(toolName: toolCall.toolName)
                    var labels = plannedStepLabels.wrappedValue
                    if labels.last == dupLabel {
                        labels.removeLast()
                        plannedStepLabels.wrappedValue = labels
                        onPlannedSteps(labels)
                    }
                } else if wasRecoverableFailure {
                    lastToolCallFailed.wrappedValue = true
                    lastToolWasDuplicate.wrappedValue = false
                    let failedLabel = friendlyToolStepName(toolName: toolCall.toolName)
                    var labels = plannedStepLabels.wrappedValue
                    if labels.last == failedLabel {
                        labels.removeLast()
                        plannedStepLabels.wrappedValue = labels
                        onPlannedSteps(labels)
                    }
                } else {
                    lastToolCallFailed.wrappedValue = false
                    lastToolWasDuplicate.wrappedValue = false
                    consecutiveDuplicateBlocks.wrappedValue = 0
                    toolCallCount.wrappedValue += 1
                    if let executedDomain = StudioCapabilityRegistry.domain(forToolName: toolCall.toolName) {
                        if lastExecutedDomainRaw.wrappedValue == executedDomain.rawValue {
                            consecutiveSameDomainCalls.wrappedValue += 1
                        } else {
                            lastExecutedDomainRaw.wrappedValue = executedDomain.rawValue
                            consecutiveSameDomainCalls.wrappedValue = 1
                        }
                        pendingDomainQueue.wrappedValue.removeAll { $0 == executedDomain }
                        // Auto-retire the completed stage domain when another pending stage remains
                        // so the next stage immediately receives primary tool slots without starvation.
                        if !pendingDomainQueue.wrappedValue.isEmpty && activeDomainQueue.wrappedValue.count > 1 {
                            activeDomainQueue.wrappedValue.removeAll { $0 == executedDomain }
                        }
                    } else {
                        lastExecutedDomainRaw.wrappedValue = ""
                        consecutiveSameDomainCalls.wrappedValue = 0
                    }
                    awaitingMountedToolExecution.wrappedValue = !pendingDomainQueue.wrappedValue.isEmpty
                    await context.updateMirroredPendingDomains(pendingDomainQueue.wrappedValue)
                }
                let state = await context.currentWorkspaceState()
                liveMediaKinds.wrappedValue = state.kinds
                liveFileCount.wrappedValue = state.fileCount
                liveHasTranscodableMedia.wrappedValue = state.hasTranscodableMedia
            }
        }
    }

    var body: some LanguageModelSession.DynamicProfile {
        let activeDomains = effectiveActiveDomainQueue
        let awaitingMounted = effectiveAwaitingMountedToolExecution
        let swapBudgetExhausted = toolkitSwapCount.wrappedValue > maxToolkitSwaps
            || (toolkitSwapCount.wrappedValue >= maxToolkitSwaps && !awaitingMounted)
        let workspaceBudgetExhausted = workspaceSwitchCount.wrappedValue > maxWorkspaceSwitches
            || (workspaceSwitchCount.wrappedValue >= maxWorkspaceSwitches && !awaitingMounted)
        if clarificationAsked.wrappedValue
            || toolCallCount.wrappedValue >= maxToolCalls
            || consecutiveDuplicateBlocks.wrappedValue >= 2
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
        } else if !activeDomains.isEmpty {
            let expandedTools = buildExpandedTools(for: activeDomains)
            let supportsTools = model.capabilities.contains(.toolCalling)
            Profile {
                Instructions(buildExpandedInstructions(for: activeDomains, mountedTools: expandedTools))
                expandedTools
            }
            .model(model)
            .samplingMode(.greedy)
            .reasoningLevel(effectiveReasoningLevel)
            .toolCallingMode((supportsTools && !expandedTools.isEmpty && (toolCallCount.wrappedValue == 0 || awaitingMounted || lastToolCallFailed.wrappedValue)) ? .required : .allowed)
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
                || awaitingMounted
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

