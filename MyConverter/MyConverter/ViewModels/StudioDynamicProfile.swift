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

    @SessionPropertyEntry
    nonisolated var studioLivePoolCount: Int? = nil

    @SessionPropertyEntry
    nonisolated var studioLiveProducedOutputCount: Int = 0

    /// True right after a tool produces new output file(s) until the model calls `manageWorkspaceFiles`.
    @SessionPropertyEntry
    nonisolated var studioHasUnselectedLatestOutput: Bool = false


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

}

/// Declarative macOS 27 `LanguageModelSession.DynamicProfile` orchestrating 3 distinct
/// on-device execution profiles without keyword hardcoding or manual lock bridges:
/// 1. **Core Profile (Tier 1)**: Starts ultra-lean with pure meta/control tools
///    (`activateMediaToolkit`, optional `manageWorkspaceFiles`, optional `askUserClarification`)
///    and exposes all 22 live domains unconditionally in `.allowed` mode so pure visual/metadata
///    questions need zero tools.
/// 2. **Domain-Expanded Profile (Tier 2)**: Activated automatically as soon as `activateMediaToolkit`
///    updates `@SessionProperty(\.studioActiveDomainQueue)`, mounting only the requested domain
///    tools (including `mediaTranscode` and `mediaInspect`) within the device's context budget.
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
    private let livePoolCount = SessionProperty(\.studioLivePoolCount)
    private let liveProducedOutputCount = SessionProperty(\.studioLiveProducedOutputCount)
    private let hasUnselectedLatestOutput = SessionProperty(\.studioHasUnselectedLatestOutput)
    private let lastToolkitSwapApplied = SessionProperty(\.studioLastToolkitSwapApplied)
    private let lastToolCallFailed = SessionProperty(\.studioLastToolCallFailed)
    private let plannedStepLabels = SessionProperty(\.studioPlannedStepLabels)
    private let didSeedInitialDomains = SessionProperty(\.studioDidSeedInitialDomains)
    private let consecutiveDuplicateBlocks = SessionProperty(\.studioConsecutiveDuplicateBlocks)
    private let lastToolWasDuplicate = SessionProperty(\.studioLastToolWasDuplicate)
    private var maxToolkitSwaps: Int { maxActiveDomains >= 3 ? 8 : 6 }
    private var maxWorkspaceSwitches: Int { max(8, maxToolCalls + 2) }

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


    private var effectiveKinds: Set<StudioMediaKind> {
        liveMediaKinds.wrappedValue ?? attachedKinds
    }

    private var effectiveFileCount: Int {
        liveFileCount.wrappedValue ?? fileCount
    }

    private var hasSelectableWorkspacePool: Bool {
        effectiveFileCount >= 2
            || (livePoolCount.wrappedValue ?? fileCount) >= 2
            || liveProducedOutputCount.wrappedValue > 0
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
        // Dynamically mount manageWorkspaceFiles as soon as multiple files or any produced output exist.
        if hasSelectableWorkspacePool,
           workspaceSwitchCount.wrappedValue < maxWorkspaceSwitches,
           !tools.contains(where: { $0.name == "manageWorkspaceFiles" }) {
            tools.append(StudioWorkspaceFilesTool(context: context))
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

    /// Mounts explicitly activated domain tools first (preserving pending stage order so
    /// multi-domain requests are never starved), guarantees `activateMediaToolkit` stays available
    /// for stage switching, and strictly enforces `maxTier2ToolSchemaTokens` so on-device 4K/8K
    /// context budgets are never exceeded.
    private func buildExpandedTools(for orderedDomains: [StudioMediaDomain]) -> [any Tool] {
        var combined: [any Tool] = []
        var seen = Set<String>()
        var usedSchemaTokens = 0
        let prioritizedDomains = prioritizedActiveDomains(for: orderedDomains)
        let effectiveMaxTools = prioritizedDomains.count >= 2 ? max(maxTier2Tools, 5) : maxTier2Tools
        let canSwitchWorkspace = workspaceSwitchCount.wrappedValue < maxWorkspaceSwitches
        let needsWorkspaceSelector = canSwitchWorkspace && (hasSelectableWorkspacePool || coreTools.contains(where: { $0.name == "manageWorkspaceFiles" }))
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

        // 3. Guarantee manageWorkspaceFiles is always mounted whenever multiple files or any produced output exist
        // so heavy secondary domain schemas (e.g. transcodeMedia) can never starve autonomous file selection.
        if needsWorkspaceSelector {
            let selector = coreTools.first(where: { $0.name == "manageWorkspaceFiles" })
                ?? StudioWorkspaceFilesTool(context: context)
            addRequired(selector)
        }

        // 4. Mount all other explicitly requested active domains cleanly within the token budget.
        if prioritizedDomains.count > 1 {
            for secondaryDomain in prioritizedDomains.dropFirst() {
                for tool in StudioAgentRunner.buildDomainTools(for: secondaryDomain, context: context) {
                    guard combined.count < effectiveMaxTools else { break }
                    addIfFitsBudget(tool)
                }
            }
        }

        // 5. Keep askUserClarification available only before media execution starts when budget allows.
        if toolCallCount.wrappedValue == 0,
           let clarification = coreTools.first(where: { $0.name == "askUserClarification" }) {
            addIfFitsBudget(clarification, toolCap: maxTier2Tools)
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
        let canActivateToolkit = mountedTools.contains { $0.name == "activateMediaToolkit" }
        let stageHint = canActivateToolkit
            ? "Call `activateMediaToolkit(domains: [...], replaceExisting: true)` to switch stages\(swapHint), or `activateMediaToolkit(domains: [], returnToCore: true)` to view the full domain menu. "
            : ""
        let recoveryNote = lastToolCallFailed.wrappedValue
            ? "\nThe previous tool step returned a recoverable diagnostic — adjust parameters or switch to a better-fitting tool and retry now."
            : ""
        let duplicateNote = lastToolWasDuplicate.wrappedValue
            ? "\nYour previous call repeated an already-completed step and was skipped. Do NOT call that operation again — switch to another needed toolkit via `activateMediaToolkit(domains: [...], replaceExisting: true)` or finish now without calling tools."
            : ""
        let chainingCue = (hasUnselectedLatestOutput.wrappedValue && mountedTools.contains(where: { $0.name == "manageWorkspaceFiles" }))
            ? "\nChaining reminder: Active files have NOT switched to the latest output yet. Call `manageWorkspaceFiles(operation: \"useLatestOutputs\")` FIRST if the next step should process the output just created; keep active files unchanged only to branch from the original(s), or stop if every requested step is done."
            : ""
        let actionDirective: String
        if toolCallCount.wrappedValue == 0 || effectiveAwaitingMountedToolExecution || lastToolCallFailed.wrappedValue {
            actionDirective = "Call the mounted tool(s) now. \(stageHint)"
        } else {
            actionDirective = "Completed \(toolCallCount.wrappedValue) step(s). Check `Verified outputs:` against the user's request: if every requested part is done, STOP calling tools and reply in one crisp sentence in the user's language. Never add unrequested effects or side-steps. Only call another tool if an explicit part of the user's request is still unfinished (\(stageHint.isEmpty ? "switch toolkits if needed" : stageHint.trimmingCharacters(in: .whitespaces)))."
        }
        return """
        \(coreSystemPrompt)\(liveFilesNote)\(pendingNote)\(chainingCue)\(recoveryNote)\(duplicateNote)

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
                if !failed {
                    hasUnselectedLatestOutput.wrappedValue = false
                }
                let state = await context.currentWorkspaceState()
                liveMediaKinds.wrappedValue = state.kinds
                liveFileCount.wrappedValue = state.fileCount
                livePoolCount.wrappedValue = state.poolCount
                liveProducedOutputCount.wrappedValue = state.producedOutputCount
                // Only enforce .required after workspace selection before the first processing step;
                // once at least one step has completed, keep .allowed so the model can freely stop or continue.
                awaitingMountedToolExecution.wrappedValue = !failed && state.fileCount > 0 && toolCallCount.wrappedValue == 0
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
                        pendingDomainQueue.wrappedValue.removeAll { $0 == executedDomain }
                        // Auto-retire the completed stage domain ONLY when keeping all active domains
                        // would exceed the Tier-2 schema token or tool-slot budget for the next pending stage;
                        // when budget allows (e.g. 8K+ devices), retain it so the model never needs to re-mount.
                        if !pendingDomainQueue.wrappedValue.isEmpty && activeDomainQueue.wrappedValue.count > 1 {
                            let activeDomainTools = activeDomainQueue.wrappedValue.flatMap {
                                StudioAgentRunner.buildDomainTools(for: $0, context: context).map(\.name)
                            }
                            let metaOverhead = StudioCapabilityRegistry.estimatedSchemaTokens(forToolName: "activateMediaToolkit")
                                + StudioCapabilityRegistry.estimatedSchemaTokens(forToolName: "manageWorkspaceFiles")
                            let totalTokens = metaOverhead + activeDomainTools.reduce(0) {
                                $0 + StudioCapabilityRegistry.estimatedSchemaTokens(forToolName: $1)
                            }
                            let effectiveSlotCap = max(maxTier2Tools, 5)
                            if totalTokens > maxTier2ToolSchemaTokens || (activeDomainTools.count + 2) > effectiveSlotCap {
                                activeDomainQueue.wrappedValue.removeAll { $0 == executedDomain }
                            }
                        }
                    }
                    awaitingMountedToolExecution.wrappedValue = !pendingDomainQueue.wrappedValue.isEmpty
                    await context.updateMirroredPendingDomains(pendingDomainQueue.wrappedValue)
                }
                let previousProducedCount = liveProducedOutputCount.wrappedValue
                let state = await context.currentWorkspaceState()
                if !wasDuplicateBlock && !wasRecoverableFailure && state.producedOutputCount > previousProducedCount {
                    hasUnselectedLatestOutput.wrappedValue = true
                }
                liveMediaKinds.wrappedValue = state.kinds
                liveFileCount.wrappedValue = state.fileCount
                livePoolCount.wrappedValue = state.poolCount
                liveProducedOutputCount.wrappedValue = state.producedOutputCount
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

