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


// MARK: - Studio Media Domains & Single-Source-of-Truth Capability Registry

nonisolated enum StudioMediaKind: String, Hashable, Sendable {
    case video
    case audio
    case image
    case pdf
    case zip
    case text
}

/// On-demand Apple native, media, document, speech & creative tool domains mounted dynamically via `DynamicProfile`.
/// Zero keyword routing: the on-device model decides autonomously when to load or swap any domain.
nonisolated enum StudioMediaDomain: String, CaseIterable, Hashable, Sendable {
    case mediaTranscode
    case mediaInspect
    case videoEdit
    case videoVisual
    case videoEnhance
    case imageEdit
    case proColorAndRAW
    case visionMedia
    case audioEdit
    case proAudioDSP
    case mediaCompose
    case pdfTools
    case documentAndText
    case speechAndSubtitles
    case creativeAnd3D
    case archiveAndRename
    case presetsAndBatch
    case mediaAILab
    case designAndMotionLab
    case devAndDataLab
    case knowledgeAndResearchLab
    case templatesAndUtilities
}

/// Structural metadata for a Studio domain or core tool group.
/// Capability descriptions, operations, and parameters are NEVER duplicated here — they are
/// derived 100% live from each compiled `FoundationModels.Tool` (`name`, `description`, and
/// `GenerationSchema`) so editing any tool automatically synchronizes the agent menu,
/// recommended prompts, live autocomplete, follow-ups, and prompt enhancement.
nonisolated struct StudioToolDescriptor: Sendable {
    let id: String
    let toolNames: [String]
    let domain: StudioMediaDomain? // nil = meta/control tool (non-domain)
    let supportedKinds: Set<StudioMediaKind>
    let minFileCount: Int
    let stepDisplayName: String
    let stepDisplayNamesByTool: [String: String]

    var toolName: String {
        toolNames.joined(separator: " / ")
    }

    init(
        id: String,
        toolNames: [String],
        domain: StudioMediaDomain?,
        supportedKinds: Set<StudioMediaKind>,
        minFileCount: Int,
        stepDisplayName: String,
        stepDisplayNamesByTool: [String: String] = [:]
    ) {
        self.id = id
        self.toolNames = toolNames
        self.domain = domain
        self.supportedKinds = supportedKinds
        self.minFileCount = minFileCount
        self.stepDisplayName = stepDisplayName
        self.stepDisplayNamesByTool = stepDisplayNamesByTool
    }
}

/// Single Source of Truth synchronizing:
/// 1) `activateMediaToolkit` domain catalog & `DynamicInstructions`
/// 2) `suggestInitialPrompts`
/// 3) `suggestLiveCompletions`
/// 4) `suggestFollowUpPrompts`
/// 5) `enhancePrompt`
/// 6) `stepDisplayName(forToolName:)` live step badges & `capabilityFingerprint` cache invalidation
/// Proportional on-device context budget derived directly from `contextWindowTokens`
/// so 4K, 6K, 8K, and 16K+ devices scale smoothly without hardcoded binary branches.
nonisolated struct StudioOnDeviceBudget: Sendable, Equatable {
    let contextTokens: Int
    let tier1MenuTokenBudget: Int
    let maxTier2Tools: Int
    let maxActiveDomains: Int
    let maxTier2ToolSchemaTokens: Int
    let compactHistoryMaxChars: Int
    let maxVisionAttachments: Int
    let continuationSchemaTokens: Int
    let recoverySchemaTokens: Int
    let recoveryHistoryMaxChars: Int
    let textOutputCharBudget: Int
    let mapReduceChunkChars: Int
    let maxToolCalls: Int

    init(contextTokens: Int) {
        let clamped = max(2_048, contextTokens)
        self.contextTokens = clamped
        self.tier1MenuTokenBudget = max(900, Int((Double(clamped) * 0.48).rounded()))
        self.maxTier2Tools = max(4, min(8, Int((Double(clamped) / 1_365.0).rounded())))
        self.maxActiveDomains = max(2, min(3, clamped >= 8_192 ? 3 : 2))
        self.maxTier2ToolSchemaTokens = max(1_400, Int((Double(clamped) * 0.41).rounded()))
        self.compactHistoryMaxChars = max(240, Int((Double(clamped) * 0.065).rounded()))
        self.maxVisionAttachments = max(1, min(3, clamped / 4_096))
        self.continuationSchemaTokens = max(1_350, Int((Double(clamped) * 0.35).rounded()))
        self.recoverySchemaTokens = max(1_350, Int((Double(clamped) * 0.34).rounded()))
        self.recoveryHistoryMaxChars = max(160, Int((Double(clamped) * 0.045).rounded()))
        self.textOutputCharBudget = max(2_000, Int((Double(clamped) * 0.60).rounded()))
        self.mapReduceChunkChars = max(2_000, Int((Double(clamped) * 0.52).rounded()))
        self.maxToolCalls = max(12, min(24, Int((Double(clamped) / 384.0).rounded())))
    }
}

/// Any tool or domain added/changed in `StudioAgentTools.swift` automatically stays in sync across agent, UI & suggestions.
enum StudioCapabilityRegistry {
    nonisolated static let descriptors: [StudioToolDescriptor] = [
        // --- Tier 2 Dynamic Domains (loaded autonomously by the model via activateMediaToolkit) ---
        StudioToolDescriptor(
            id: "domain-media-transcode",
            toolNames: ["transcodeMedia"],
            domain: .mediaTranscode,
            supportedKinds: [.video, .audio, .image, .text],
            minFileCount: 1,
            stepDisplayName: String(localized: "Transcoding media")
        ),
        StudioToolDescriptor(
            id: "domain-media-inspect",
            toolNames: ["inspectOrCompareMedia"],
            domain: .mediaInspect,
            supportedKinds: [.video, .audio, .image, .pdf, .zip, .text],
            minFileCount: 1,
            stepDisplayName: String(localized: "Inspecting media")
        ),
        StudioToolDescriptor(
            id: "domain-video-edit",
            toolNames: ["editVideoTimeline", "styleAndMixVideo"],
            domain: .videoEdit,
            supportedKinds: [.video, .audio, .image, .text],
            minFileCount: 1,
            stepDisplayName: String(localized: "Editing video")
        ),
        StudioToolDescriptor(
            id: "domain-video-visual",
            toolNames: ["extractVideoVisuals"],
            domain: .videoVisual,
            supportedKinds: [.video],
            minFileCount: 1,
            stepDisplayName: String(localized: "Analyzing video frames")
        ),
        StudioToolDescriptor(
            id: "domain-video-enhance",
            toolNames: ["enhanceVideo"],
            domain: .videoEnhance,
            supportedKinds: [.video],
            minFileCount: 1,
            stepDisplayName: String(localized: "Enhancing video on Apple Silicon")
        ),
        StudioToolDescriptor(
            id: "domain-image-edit",
            toolNames: ["transformImages", "styleImages"],
            domain: .imageEdit,
            supportedKinds: [.image],
            minFileCount: 1,
            stepDisplayName: String(localized: "Processing images")
        ),
        StudioToolDescriptor(
            id: "domain-pro-color-raw",
            toolNames: ["proColorAndRAW"],
            domain: .proColorAndRAW,
            supportedKinds: [.image, .video],
            minFileCount: 1,
            stepDisplayName: String(localized: "Grading color & RAW")
        ),
        StudioToolDescriptor(
            id: "domain-vision-media",
            toolNames: ["visionMedia"],
            domain: .visionMedia,
            supportedKinds: [.image, .video, .pdf, .text],
            minFileCount: 0,
            stepDisplayName: String(localized: "Running Apple Vision")
        ),
        StudioToolDescriptor(
            id: "domain-audio-edit",
            toolNames: ["editAudio"],
            domain: .audioEdit,
            supportedKinds: [.audio, .video],
            minFileCount: 1,
            stepDisplayName: String(localized: "Editing audio")
        ),
        StudioToolDescriptor(
            id: "domain-pro-audio-dsp",
            toolNames: ["proAudioDSP"],
            domain: .proAudioDSP,
            supportedKinds: [.audio, .video, .text],
            minFileCount: 1,
            stepDisplayName: String(localized: "Mastering audio DSP")
        ),
        StudioToolDescriptor(
            id: "domain-media-compose",
            toolNames: ["composeImages"],
            domain: .mediaCompose,
            supportedKinds: [.image, .pdf, .audio],
            minFileCount: 2,
            stepDisplayName: String(localized: "Composing media")
        ),
        StudioToolDescriptor(
            id: "domain-pdf-tools",
            toolNames: ["editPDF"],
            domain: .pdfTools,
            supportedKinds: [.pdf, .image],
            minFileCount: 1,
            stepDisplayName: String(localized: "Editing PDF")
        ),
        StudioToolDescriptor(
            id: "domain-document-text",
            toolNames: ["processDocuments"],
            domain: .documentAndText,
            supportedKinds: [.text, .pdf, .image, .video, .audio],
            minFileCount: 0,
            stepDisplayName: String(localized: "Processing document")
        ),
        StudioToolDescriptor(
            id: "domain-speech-subtitles",
            toolNames: ["speechAndSubtitles"],
            domain: .speechAndSubtitles,
            supportedKinds: [.video, .audio, .text, .pdf, .image],
            minFileCount: 0,
            stepDisplayName: String(localized: "Speech & subtitles")
        ),
        StudioToolDescriptor(
            id: "domain-creative-3d",
            toolNames: ["creativeStudio"],
            domain: .creativeAnd3D,
            supportedKinds: [.image, .video, .audio, .text, .pdf],
            minFileCount: 0,
            stepDisplayName: String(localized: "Crafting creative output")
        ),
        StudioToolDescriptor(
            id: "domain-archive-rename",
            toolNames: ["bundleFilesAsZIP", "renameFiles"],
            domain: .archiveAndRename,
            supportedKinds: [.video, .audio, .image, .pdf, .zip, .text],
            minFileCount: 1,
            stepDisplayName: String(localized: "Packaging files")
        ),
        StudioToolDescriptor(
            id: "domain-presets-batch",
            toolNames: ["convertMedia"],
            domain: .presetsAndBatch,
            supportedKinds: [.video, .audio, .image],
            minFileCount: 1,
            stepDisplayName: String(localized: "Applying media preset")
        ),
        StudioToolDescriptor(
            id: "domain-media-ai-lab",
            toolNames: ["mediaAILab"],
            domain: .mediaAILab,
            supportedKinds: [.video, .audio, .image],
            minFileCount: 1,
            stepDisplayName: String(localized: "Running Media AI Lab")
        ),
        StudioToolDescriptor(
            id: "domain-design-motion-lab",
            toolNames: ["designAndMotionLab"],
            domain: .designAndMotionLab,
            supportedKinds: [.image, .text, .pdf],
            minFileCount: 0,
            stepDisplayName: String(localized: "Running Design & Motion Lab")
        ),
        StudioToolDescriptor(
            id: "domain-dev-data-lab",
            toolNames: ["devAndDataLab"],
            domain: .devAndDataLab,
            supportedKinds: [.text, .pdf, .image, .zip],
            minFileCount: 0,
            stepDisplayName: String(localized: "Running Dev & Data Lab")
        ),
        StudioToolDescriptor(
            id: "domain-knowledge-research-lab",
            toolNames: ["knowledgeAndResearchLab"],
            domain: .knowledgeAndResearchLab,
            supportedKinds: [.text, .pdf, .image, .audio, .video],
            minFileCount: 0,
            stepDisplayName: String(localized: "Synthesizing research & notes")
        ),
        StudioToolDescriptor(
            id: "domain-templates-utilities",
            toolNames: ["chartsAndCards", "pdfTemplates"],
            domain: .templatesAndUtilities,
            supportedKinds: [.text, .pdf, .image],
            minFileCount: 0,
            stepDisplayName: String(localized: "Generating chart or template"),
            stepDisplayNamesByTool: [
                "chartsAndCards": String(localized: "Generating chart or card"),
                "pdfTemplates": String(localized: "Building PDF template")
            ]
        )
    ]

    /// Cached live snapshot of all compiled `FoundationModels.Tool`s so `domainCatalogForAgent`,
    /// `relevantDomains`, `capabilitiesSummary`, and `capabilityFingerprint` stay 100% synchronized
    /// with live compiled tools without re-instantiating tool schemas on every keystroke.
    #if canImport(FoundationModels)
    nonisolated static let liveToolCatalogSnapshot: [(domain: StudioMediaDomain?, name: String, description: String, parameterSchemaSignature: String)] = {
        StudioAgentRunner.registeredToolCatalogSnapshot()
    }()

    /// Live set of every compiled `FoundationModels.Tool` name currently registered in Studio.
    nonisolated static let registeredLiveToolNames: Set<String> = Set(liveToolCatalogSnapshot.map(\.name))
    #endif

    /// Returns ALL live Tier-2 domains unconditionally in descriptor order (zero static rule-based
    /// domain filtering — the on-device model sees every registered domain and chooses autonomously).
    /// Automatically discovers any newly added live domain even without a static descriptor entry.
    nonisolated static func relevantDomains(
        attachedKinds: Set<StudioMediaKind>,
        fileCount: Int = 1
    ) -> [StudioMediaDomain] {
        _ = attachedKinds
        _ = fileCount
        #if canImport(FoundationModels)
        let activeLiveDomains = Set(liveToolCatalogSnapshot.compactMap(\.domain))
        #endif
        var result = descriptors.compactMap { desc -> StudioMediaDomain? in
            guard let domain = desc.domain else { return nil }
            #if canImport(FoundationModels)
            guard activeLiveDomains.contains(domain) else { return nil }
            #endif
            return domain
        }
        #if canImport(FoundationModels)
        let describedDomains = Set(descriptors.compactMap(\.domain))
        for domain in StudioMediaDomain.allCases where activeLiveDomains.contains(domain) && !describedDomains.contains(domain) {
            result.append(domain)
        }
        #endif
        return result
    }

    /// Automatically compresses a live `FoundationModels.Tool.description` for constrained 4K
    /// Tier-1 domain menus without any hardcoded manual summaries:
    /// 1) Strips leading framework/category prefix up to `": "` (when `<= 100` chars).
    /// 2) Removes parenthetical glosses `(...)` and normalizes whitespace/commas.
    /// 3) Clips cleanly at `,`/`;`/` ` word boundaries with `…` within `maxChars`.
    nonisolated static func compactToolDescriptionForConstrainedContext(_ raw: String, maxChars: Int) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let colonRange = text.range(of: ": ") {
            let prefixLen = text.distance(from: text.startIndex, to: colonRange.lowerBound)
            let remainder = String(text[colonRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if prefixLen <= 100 && !remainder.isEmpty {
                text = remainder
            }
        }
        if let parenRegex = try? NSRegularExpression(pattern: #"\s*\([^()]*\)"#) {
            for _ in 0..<2 {
                let nsText = text as NSString
                let next = parenRegex.stringByReplacingMatches(
                    in: text,
                    range: NSRange(location: 0, length: nsText.length),
                    withTemplate: ""
                )
                if next == text { break }
                text = next
            }
        }
        if let spaceRegex = try? NSRegularExpression(pattern: #"\s{2,}"#) {
            let nsText = text as NSString
            text = spaceRegex.stringByReplacingMatches(
                in: text,
                range: NSRange(location: 0, length: nsText.length),
                withTemplate: " "
            )
        }
        text = text
            .replacingOccurrences(of: " ,", with: ",")
            .replacingOccurrences(of: " ;", with: ";")
            .trimmingCharacters(in: CharacterSet(charactersIn: " ,;."))
        let cap = max(24, maxChars)
        guard text.count > cap else { return text }
        let prefixStr = String(text.prefix(cap))
        if let lastBreak = prefixStr.lastIndex(where: { $0 == "," || $0 == ";" || $0 == " " }),
           prefixStr.distance(from: prefixStr.startIndex, to: lastBreak) >= cap / 2 {
            return String(prefixStr[..<lastBreak]).trimmingCharacters(in: CharacterSet(charactersIn: ",; ")) + "…"
        }
        return prefixStr.trimmingCharacters(in: CharacterSet(charactersIn: ",; ")) + "…"
    }

    /// Pure 22-domain menu injected into the agent's Tier-1 instructions with zero 1st-stage
    /// rule-based domain filtering. Dynamically measures the full live menu against
    /// `StudioOnDeviceBudget(contextTokens:).tier1MenuTokenBudget`:
    /// - When the full untruncated menu fits the budget (e.g. 22 domains on 8K+), emits full live
    ///   descriptions + `[ops/params]`.
    /// - Whenever the full menu exceeds the budget (on 4K/6K devices, or on 8K+ as domain count
    ///   grows), automatically switches to 3-step compression (and scales per-tool caps down if
    ///   needed) while preserving every domain and tool name.
    nonisolated static func domainCatalogForAgent(
        attachedKinds: Set<StudioMediaKind>,
        fileCount: Int = 1,
        contextTokensOverride: Int? = nil
    ) -> String {
        _ = attachedKinds
        _ = fileCount
        let domainDescriptors = descriptors.filter { $0.domain != nil }
        let resolvedContextTokens: Int = {
            if let override = contextTokensOverride { return override }
            #if canImport(FoundationModels)
            return StudioOnDeviceModelProvider.contextSizeTokens
            #else
            return 8_192
            #endif
        }()
        let budget = StudioOnDeviceBudget(contextTokens: resolvedContextTokens)
        #if canImport(FoundationModels)
        let liveByDomain = Dictionary(grouping: liveToolCatalogSnapshot) { $0.domain }
        let describedDomains = Set(descriptors.compactMap(\.domain))
        let unlistedLiveDomains = StudioMediaDomain.allCases.filter {
            !describedDomains.contains($0) && !(liveByDomain[$0]?.isEmpty ?? true)
        }
        let orderedDomains = domainDescriptors.compactMap(\.domain) + unlistedLiveDomains

        func renderMenu(compact: Bool, singleCap: Int = 96, multiCap: Int = 72) -> String {
            orderedDomains.compactMap { domain -> String? in
                guard let liveTools = liveByDomain[domain], !liveTools.isEmpty else {
                    return nil
                }
                let liveToolNames = liveTools.map { "`\($0.name)`" }.joined(separator: ", ")
                let liveDescriptions = liveTools.map { tool -> String in
                    if compact {
                        let cap = liveTools.count >= 2 ? multiCap : singleCap
                        let compactText = compactToolDescriptionForConstrainedContext(tool.description, maxChars: cap)
                        return "\(tool.name): \(compactText)"
                    }
                    return formatLiveToolLine(
                        name: tool.name,
                        description: tool.description,
                        parameterSchemaSignature: tool.parameterSchemaSignature,
                        maxDescChars: nil,
                        maxExtraOps: 12
                    )
                }.joined(separator: " | ")
                return "- \(domain.rawValue) (\(liveToolNames)): \(liveDescriptions)"
            }.joined(separator: "\n")
        }

        let fullMenu = renderMenu(compact: false)
        let estimatedFullTokens = Int((Double(fullMenu.count) / 3.8).rounded())
        if estimatedFullTokens <= budget.tier1MenuTokenBudget {
            return fullMenu
        }
        let compactMenu = renderMenu(compact: true)
        let estimatedCompactTokens = Int((Double(compactMenu.count) / 3.8).rounded())
        if estimatedCompactTokens <= budget.tier1MenuTokenBudget {
            return compactMenu
        }
        let scale = Double(budget.tier1MenuTokenBudget) / Double(max(1, estimatedCompactTokens))
        let scaledSingle = max(32, Int((96.0 * scale).rounded()))
        let scaledMulti = max(24, Int((72.0 * scale).rounded()))
        return renderMenu(compact: true, singleCap: scaledSingle, multiCap: scaledMulti)
        #else
        return domainDescriptors.map { desc in
            let domainLabel = desc.domain?.rawValue ?? "core"
            return "- \(domainLabel) (\(desc.toolName)): \(desc.stepDisplayName)"
        }.joined(separator: "\n")
        #endif
    }

    /// Deterministic fingerprint derived from all registered `descriptors` AND live compiled
    /// `FoundationModels.Tool` metadata (name, description, and compiled `GenerationSchema`)
    /// so suggestion and live-autocomplete caches automatically invalidate whenever any tool,
    /// domain, description, or `@Guide`/parameter schema changes.
    nonisolated static let capabilityFingerprint: String = {
        var hash: UInt64 = 0xcbf29ce484222325
        let prime: UInt64 = 0x100000001b3
        func mix(_ text: String) {
            for byte in text.utf8 {
                hash ^= UInt64(byte)
                hash &*= prime
            }
            hash ^= 0x1f
            hash &*= prime
        }
        for desc in descriptors {
            mix(desc.id)
            mix(desc.toolNames.joined(separator: ","))
            mix(desc.domain?.rawValue ?? "core")
            mix(String(desc.minFileCount))
            mix(desc.stepDisplayName)
            for key in desc.stepDisplayNamesByTool.keys.sorted() {
                mix(key)
                mix(desc.stepDisplayNamesByTool[key] ?? "")
            }
            mix(desc.supportedKinds.map(\.rawValue).sorted().joined(separator: ","))
        }
        for domain in StudioMediaDomain.allCases {
            mix(domain.rawValue)
        }
        #if canImport(FoundationModels)
        mix(String(liveToolCatalogSnapshot.count))
        for liveTool in liveToolCatalogSnapshot {
            mix(liveTool.domain?.rawValue ?? "core")
            mix(liveTool.name)
            mix(liveTool.description)
            mix(liveTool.parameterSchemaSignature)
        }
        #endif
        return String(hash, radix: 16)
    }()

    /// Resolves the owning `StudioMediaDomain` for any registered tool name (`nil` for Tier-1 core tools).
    nonisolated static func domain(forToolName toolName: String) -> StudioMediaDomain? {
        #if canImport(FoundationModels)
        if let live = liveToolCatalogSnapshot.first(where: { $0.name == toolName }) {
            return live.domain
        }
        #endif
        return descriptors.first(where: { $0.toolNames.contains(toolName) })?.domain
    }

    /// Compact `domainName(tool1/tool2)` hint derived live from compiled tools so Tier-2
    /// stage-switching instructions preserve tool visibility without repeating full menus.
    nonisolated static func compactDomainHint(for domain: StudioMediaDomain) -> String {
        #if canImport(FoundationModels)
        let toolNames = liveToolCatalogSnapshot
            .filter { $0.domain == domain }
            .map(\.name)
        #else
        let toolNames = descriptors.first(where: { $0.domain == domain })?.toolNames ?? []
        #endif
        let meaningful = toolNames.filter { $0.caseInsensitiveCompare(domain.rawValue) != .orderedSame }
        guard !meaningful.isEmpty else { return domain.rawValue }
        return "\(domain.rawValue)(\(meaningful.joined(separator: "/")))"
    }


    /// Lookup table built directly from `descriptors` AND live compiled `FoundationModels.Tool`s
    /// (plus meta-orchestration tools) so adding, renaming, or moving any live tool automatically
    /// syncs step badges without stale static entries.
    private nonisolated static let stepDisplayNamesByToolName: [String: String] = {
        var map: [String: String] = [
            "activateMediaToolkit": String(localized: "Selecting Apple native toolkit…"),
            "manageWorkspaceFiles": String(localized: "Organizing workspace files"),
            "askUserClarification": String(localized: "Preparing quick options…")
        ]
        var domainStepNames: [StudioMediaDomain: String] = [:]
        for desc in descriptors {
            if let domain = desc.domain {
                domainStepNames[domain] = desc.stepDisplayName
            }
            for name in desc.toolNames {
                map[name] = desc.stepDisplayNamesByTool[name] ?? desc.stepDisplayName
            }
        }
        #if canImport(FoundationModels)
        for liveTool in liveToolCatalogSnapshot {
            if map[liveTool.name] == nil, let domain = liveTool.domain, let label = domainStepNames[domain] {
                map[liveTool.name] = label
            }
        }
        #endif
        return map
    }()

    /// Converts an unregistered camelCase tool name (e.g. `spatialAudioLab`) into a readable label
    /// so newly added `FoundationModels.Tool`s get clean step badges automatically.
    private nonisolated static func humanizedToolName(_ toolName: String) -> String {
        let trimmed = toolName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return String(localized: "Running Studio tool") }
        var words: [String] = []
        var current = ""
        for ch in trimmed {
            if ch == "_" || ch == "-" {
                if !current.isEmpty { words.append(current); current = "" }
                continue
            }
            if ch.isUppercase, let last = current.last, last.isLowercase {
                words.append(current)
                current = String(ch)
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty { words.append(current) }
        guard !words.isEmpty else { return String(localized: "Running Studio tool") }
        return words.map { word in
            if word.count <= 4 && word.allSatisfy(\.isUppercase) { return word }
            return word.prefix(1).uppercased() + word.dropFirst()
        }.joined(separator: " ")
    }

    /// Single-source-of-truth localized step label for every registered Studio tool name.
    nonisolated static func stepDisplayName(forToolName toolName: String) -> String {
        stepDisplayNamesByToolName[toolName] ?? humanizedToolName(toolName)
    }

    /// Cached per-tool schema token weights derived from live compiled `FoundationModels.Tool`
    /// metadata (description + JSON Schema signature) so `StudioCodexDynamicProfile` can
    /// synchronously enforce Tier-2 token budgets on 4K/8K devices without exceeding context size.
    private nonisolated static let estimatedSchemaTokensByToolName: [String: Int] = {
        var map: [String: Int] = [
            "activateMediaToolkit": 260,
            "askUserClarification": 140
        ]
        #if canImport(FoundationModels)
        for tool in liveToolCatalogSnapshot {
            let rawChars = tool.name.count + tool.description.count + tool.parameterSchemaSignature.count
            map[tool.name] = max(120, Int((Double(rawChars) / 3.6).rounded()))
        }
        if #available(iOS 27.0, macOS 27.0, *) {
            let probeContext = StudioAgentContext(initialFiles: [], originalPrompt: "", onProgress: { _ in })
            let encoder = JSONEncoder()
            let metaTools: [any Tool] = [
                StudioActivateToolkitTool(context: probeContext, allowedDomainNames: StudioMediaDomain.allCases.map(\.rawValue)),
                StudioClarificationTool(context: probeContext)
            ]
            for meta in metaTools {
                let schemaLen = (try? encoder.encode(meta.parameters).count) ?? String(describing: meta.parameters).count
                let rawChars = meta.name.count + meta.description.count + schemaLen
                map[meta.name] = max(120, Int((Double(rawChars) / 3.6).rounded()))
            }
        }
        #endif
        return map
    }()

    nonisolated static func estimatedSchemaTokens(forToolName toolName: String) -> Int {
        estimatedSchemaTokensByToolName[toolName] ?? 240
    }

    /// Dynamically builds the exact supported-capabilities summary for recommendation,
    /// autocomplete, follow-up, and prompt-enhancement sessions strictly from live compiled
    /// `FoundationModels.Tool` metadata with per-tool fair budgeting, ensuring any tool
    /// addition, removal, rename, or description update stays synchronized automatically
    /// without truncating secondary tools in multi-tool domains.
    nonisolated static func capabilitiesSummary(
        hasVideos: Bool,
        hasImages: Bool,
        hasAudio: Bool,
        hasPDFs: Bool = false,
        hasZIPs: Bool = false,
        hasTextDocuments: Bool = false,
        hasTranscodableMedia: Bool? = nil,
        fileCount: Int = 1,
        maxCharsPerToolOverride: Int? = nil
    ) -> String {
        var kinds = Set<StudioMediaKind>()
        if hasVideos { kinds.insert(.video) }
        if hasImages { kinds.insert(.image) }
        if hasAudio { kinds.insert(.audio) }
        if hasPDFs { kinds.insert(.pdf) }
        if hasZIPs { kinds.insert(.zip) }
        if hasTextDocuments { kinds.insert(.text) }

        let effectiveCount = max(0, fileCount)
        let effectiveTranscodable = hasTranscodableMedia ?? (hasVideos || hasImages || hasAudio)
        let matching = descriptors.filter { desc in
            guard effectiveCount >= desc.minFileCount else { return false }
            if desc.toolNames.contains("transcodeMedia") && !effectiveTranscodable {
                return false
            }
            return kinds.isEmpty || !desc.supportedKinds.isDisjoint(with: kinds)
        }
        let perToolCap: Int = {
            if let override = maxCharsPerToolOverride { return max(36, override) }
            #if canImport(FoundationModels)
            let ctxTokens = StudioOnDeviceModelProvider.contextSizeTokens
            if ctxTokens >= 8_192 { return 300 }
            #endif
            return matching.count >= 8 ? 140 : 220
        }()
        #if canImport(FoundationModels)
        let liveSnapshot = liveToolCatalogSnapshot
        let liveToolsByDomain = Dictionary(grouping: liveSnapshot) { $0.domain }
        let liveToolsByName = Dictionary(uniqueKeysWithValues: liveSnapshot.map { ($0.name, $0) })
        var lines: [String] = []
        var coveredToolNames = Set<String>()
        let extraOpsCap = perToolCap >= 220 ? 16 : (perToolCap >= 120 ? 10 : 6)
        func formatLiveTool(_ tool: (domain: StudioMediaDomain?, name: String, description: String, parameterSchemaSignature: String)) -> String {
            formatLiveToolLine(
                name: tool.name,
                description: tool.description,
                parameterSchemaSignature: tool.parameterSchemaSignature,
                maxDescChars: perToolCap,
                maxExtraOps: extraOpsCap
            )
        }
        for desc in matching {
            let liveForDescriptor: [(domain: StudioMediaDomain?, name: String, description: String, parameterSchemaSignature: String)]
            if let domain = desc.domain {
                liveForDescriptor = liveToolsByDomain[domain] ?? []
            } else {
                liveForDescriptor = desc.toolNames.compactMap { liveToolsByName[$0] }
            }
            // Never fall back to static descriptor text when a tool/domain has been removed from live buildDomainTools.
            guard !liveForDescriptor.isEmpty else { continue }
            for tool in liveForDescriptor {
                coveredToolNames.insert(tool.name)
                lines.append(formatLiveTool(tool))
            }
        }
        let describedDomains = Set(descriptors.compactMap(\.domain))
        let describedCoreToolNames = Set(descriptors.filter { $0.domain == nil }.flatMap(\.toolNames))
        let relevantDomainSet = Set(matching.compactMap(\.domain))
        for liveTool in liveSnapshot {
            guard !coveredToolNames.contains(liveTool.name) else { continue }
            guard liveTool.name != "manageWorkspaceFiles" else { continue }
            if liveTool.name == "transcodeMedia" && (!effectiveTranscodable || effectiveCount == 0) { continue }
            if liveTool.domain == nil && describedCoreToolNames.contains(liveTool.name) { continue }
            if liveTool.domain == nil && effectiveCount == 0 { continue }
            if let domain = liveTool.domain, describedDomains.contains(domain), !relevantDomainSet.contains(domain) { continue }
            lines.append(formatLiveTool(liveTool))
        }
        #else
        var lines = matching.map { desc -> String in
            "\(desc.toolName): \(desc.stepDisplayName)"
        }
        #endif
        if effectiveCount == 0 {
            lines.append("Note: No files are attached — suggest only file-free creation workflows from the live tools listed above, or general media format/codec questions.")
        } else if effectiveCount < 2 {
            lines.append("Note: Only 1 file is attached — avoid suggesting multi-file merge, collage, side-by-side comparison, or 2-video SSIM comparison.")
        }
        return lines.joined(separator: "\n")
    }

    /// Extracts live `@Guide(.anyOf([...]))` operation/preset/format/style identifiers from a compiled
    /// `GenerationSchema` JSON signature across all anchor properties so even schema-only tool edits
    /// automatically surface in agent menus, initial suggestions, live autocomplete, follow-ups,
    /// and prompt enhancement without scraping unrelated property names.
    nonisolated static func extractLiveSchemaOperations(from parameterSchemaSignature: String) -> [String] {
        let anchorCandidates = [
            "operation", "preset", "outputExtension",
            "outputFormat", "audioFormat", "containerFormat", "filterStyle", "aspectRatio"
        ]

        // Primary path: exact JSON Schema decoding from `JSONEncoder().encode(tool.parameters)`
        if let data = parameterSchemaSignature.data(using: .utf8),
           let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let properties = root["properties"] as? [String: Any] {
            let defs = (root["$defs"] as? [String: Any]) ?? (root["definitions"] as? [String: Any]) ?? [:]
            var seen = Set<String>()
            var ops: [String] = []
            func appendEnums(from node: [String: Any]) {
                if let constVal = node["const"] as? String, seen.insert(constVal).inserted {
                    ops.append(constVal)
                    if ops.count >= 64 { return }
                }
                if let enumValues = node["enum"] as? [String] {
                    for val in enumValues where seen.insert(val).inserted {
                        ops.append(val)
                        if ops.count >= 64 { return }
                    }
                }
                if let items = node["items"] as? [String: Any] {
                    appendEnums(from: items)
                    if ops.count >= 64 { return }
                }
                if let anyOf = node["anyOf"] as? [[String: Any]] {
                    for branch in anyOf {
                        appendEnums(from: branch)
                        if ops.count >= 64 { return }
                    }
                }
                if let oneOf = node["oneOf"] as? [[String: Any]] {
                    for branch in oneOf {
                        appendEnums(from: branch)
                        if ops.count >= 64 { return }
                    }
                }
                if let ref = node["$ref"] as? String {
                    let refName = ref.components(separatedBy: "/").last ?? ref
                    if let target = defs[refName] as? [String: Any] {
                        appendEnums(from: target)
                    }
                }
            }
            let anchorSet = Set(anchorCandidates)
            for anchor in anchorCandidates {
                if let prop = properties[anchor] as? [String: Any] {
                    appendEnums(from: prop)
                    if ops.count >= 64 { return ops }
                }
            }
            for key in properties.keys.sorted() where !anchorSet.contains(key) {
                if let prop = properties[key] as? [String: Any] {
                    appendEnums(from: prop)
                    if ops.count >= 64 { return ops }
                }
            }
            return ops
        }

        // Fallback path for non-JSON debug descriptions
        let anchorRanges = anchorCandidates.compactMap { parameterSchemaSignature.range(of: $0) }
        guard !anchorRanges.isEmpty else {
            return []
        }
        guard let regex = try? NSRegularExpression(pattern: #"\"([a-z][A-Za-z0-9_]{1,36})\""#) else {
            return []
        }
        let ignoredKeys: Set<String> = [
            "operation", "preset", "outputExtension", "outputFormat", "audioFormat", "containerFormat", "filterStyle", "aspectRatio",
            "string", "object", "array", "enum", "anyOf", "type",
            "description", "properties", "required", "additionalProperties", "items",
            "title", "format", "nullable", "integer", "number", "boolean"
        ]
        var seen = Set<String>()
        var ops: [String] = []
        for anchorRange in anchorRanges {
            let tail = String(parameterSchemaSignature[anchorRange.lowerBound...].prefix(1_800))
            let nsTail = tail as NSString
            let matches = regex.matches(in: tail, range: NSRange(location: 0, length: nsTail.length))
            for match in matches where match.numberOfRanges >= 2 {
                let token = nsTail.substring(with: match.range(at: 1))
                guard !ignoredKeys.contains(token), seen.insert(token).inserted else { continue }
                ops.append(token)
                if ops.count >= 64 { return ops }
            }
        }
        return ops
    }

    /// Extracts top-level parameter property names from a compiled `GenerationSchema` JSON
    /// signature so parameter-driven tools without `.anyOf` enums (e.g. `transcodeMedia`, `renameFiles`)
    /// also surface newly added options automatically across agent menus and suggestions.
    nonisolated static func extractLiveSchemaProperties(from parameterSchemaSignature: String) -> [String] {
        guard let data = parameterSchemaSignature.data(using: .utf8),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let properties = root["properties"] as? [String: Any] else {
            return []
        }
        return properties.keys.sorted()
    }

    /// Formats a live tool entry combining its description (clipped cleanly at word/punctuation
    /// boundaries when budgeted) plus any live schema operations (or non-enum parameter names)
    /// omitted by clipping or added via schema-only edits.
    private nonisolated static func formatLiveToolLine(
        name: String,
        description: String,
        parameterSchemaSignature: String,
        maxDescChars: Int?,
        maxExtraOps: Int
    ) -> String {
        let clippedDesc: String
        if let cap = maxDescChars, description.count > cap {
            let prefixStr = String(description.prefix(cap))
            if let lastBreak = prefixStr.lastIndex(where: { $0 == "," || $0 == ";" || $0 == " " }),
               prefixStr.distance(from: prefixStr.startIndex, to: lastBreak) >= cap / 2 {
                clippedDesc = String(prefixStr[..<lastBreak]).trimmingCharacters(in: CharacterSet(charactersIn: ",; ")) + "…"
            } else {
                clippedDesc = prefixStr + "…"
            }
        } else {
            clippedDesc = description
        }
        guard maxExtraOps > 0 else {
            return "\(name): \(clippedDesc)"
        }
        let lowerDesc = clippedDesc.lowercased()
        let liveOps = extractLiveSchemaOperations(from: parameterSchemaSignature)
        let missingTokens: [String]
        let tagLabel: String
        if !liveOps.isEmpty {
            missingTokens = liveOps.filter { !lowerDesc.contains($0.lowercased()) }
            tagLabel = "ops"
        } else {
            missingTokens = extractLiveSchemaProperties(from: parameterSchemaSignature)
                .filter { !lowerDesc.contains($0.lowercased()) }
            tagLabel = "params"
        }
        let extraTokens: [String]
        if missingTokens.count <= maxExtraOps {
            extraTokens = missingTokens
        } else if maxExtraOps >= 4 {
            let headCount = maxExtraOps / 2
            let tailCount = maxExtraOps - headCount
            extraTokens = Array(missingTokens.prefix(headCount)) + Array(missingTokens.suffix(tailCount))
        } else {
            extraTokens = Array(missingTokens.prefix(maxExtraOps))
        }
        if extraTokens.isEmpty {
            return "\(name): \(clippedDesc)"
        }
        return "\(name): \(clippedDesc) [\(tagLabel): \(extraTokens.joined(separator: ", "))]"
    }

    /// Returns true when a filename is an FFmpeg/VideoToolbox/AudioToolbox/ImageIO transcodable
    /// media or subtitle format (video, audio, image, or `.srt`/`.vtt`/`.ass`/`.ssa`/`.sub`/`.lrc`).
    /// Prevents mounting the heavy 29-parameter `transcodeMedia` schema for non-media `.text` files
    /// like `.md`, `.json`, `.csv`, `.docx`, `.xlsx`, `.pptx`, or source code.
    nonisolated static func isTranscodableMediaFilename(_ filename: String) -> Bool {
        let ext = URL(filePath: filename).pathExtension.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !ext.isEmpty else { return false }
        let subtitleExts: Set<String> = ["srt", "vtt", "ass", "ssa", "sub", "lrc"]
        if subtitleExts.contains(ext) { return true }
        let classified = classifyExtensions([ext])
        return classified.hasVideos || classified.hasAudio || classified.hasImages
    }

    /// Single source of truth for classifying output/attached file extensions into Studio media flags
    /// so initial suggestions, live autocomplete, and follow-up prompts stay 100% synchronized with tools.
    nonisolated static func classifyExtensions(_ extensions: [String]) -> (
        hasVideos: Bool,
        hasImages: Bool,
        hasAudio: Bool,
        hasPDFs: Bool,
        hasZIPs: Bool,
        hasTextDocuments: Bool
    ) {
        let videoExts: Set<String> = ["mp4", "mov", "m4v", "mkv", "webm", "avi", "flv", "wmv", "mxf", "3gp", "ts", "m2ts", "mpg", "mpeg", "ogv", "gif", "apng"]
        let audioExts: Set<String> = ["mp3", "m4a", "m4r", "wav", "flac", "opus", "ogg", "aac", "aiff", "aif", "caf", "ac3", "mid", "midi", "wma"]
        let imageExts: Set<String> = ["png", "jpg", "jpeg", "webp", "heic", "heif", "heics", "avif", "tiff", "tif", "bmp", "ico", "svg", "gif", "apng", "dng", "cr2", "cr3", "nef", "nrw", "arw", "srf", "sr2", "raf", "orf", "rw2", "pef", "srw", "cbz", "otf", "ttf", "woff", "woff2"]
        let textExts: Set<String> = ["txt", "md", "markdown", "srt", "vtt", "ass", "ssa", "lrc", "json", "csv", "tsv", "yaml", "yml", "toml", "plist", "xcstrings", "xml", "html", "htm", "css", "js", "jsx", "tsx", "swift", "py", "sh", "ini", "log", "go", "rs", "java", "kt", "c", "cpp", "h", "hpp", "cs", "rb", "diff", "patch", "mmd", "mermaid", "excalidraw", "tex", "bib", "opml", "har", "eml", "ipynb", "rtf", "docx", "xlsx", "pptx", "epub", "gpx", "geojson", "kml", "cube", "ahap", "ics", "vcf", "sql", "sqlite", "sqlite3", "db", "http", "rest", "proto", "graphql", "gql", "dxf", "gcode", "mtlx", "metal", "lottie", "pem", "cer", "crt", "der", "cho", "chordpro", "rss", "atom", "apkg", "pkpass"]

        var hasVideos = false
        var hasImages = false
        var hasAudio = false
        var hasPDFs = false
        var hasZIPs = false
        var hasTextDocuments = false

        for rawExt in extensions {
            let ext = rawExt.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if videoExts.contains(ext) { hasVideos = true }
            if audioExts.contains(ext) { hasAudio = true }
            if imageExts.contains(ext) { hasImages = true }
            if ext == "pdf" { hasPDFs = true }
            if ext == "zip" { hasZIPs = true }
            if textExts.contains(ext) { hasTextDocuments = true }
        }
        return (hasVideos, hasImages, hasAudio, hasPDFs, hasZIPs, hasTextDocuments)
    }
}

// MARK: - Studio Agent Context (Shared Across Autonomous Tool Calls)

/// Thread-safe execution context shared by all `FoundationModels.Tool` invocations within
/// a single Studio request. Each tool operates on `currentFiles`, records its step result,
/// and automatically feeds newly produced files forward so Apple Intelligence can chain
/// arbitrary multi-step pipelines across FFmpeg and Apple native frameworks.
actor StudioAgentContext {
    private(set) var currentFiles: [IntentFile]
    private let initialFiles: [IntentFile]
    private let previousOutputFiles: [IntentFile]
    let originalPrompt: String
    private(set) var steps: [StudioExecutionResult] = []
    private(set) var stepTrace: [StudioLiveStep] = []
    private(set) var producedOutputPool: [StudioOutputFile] = []
    private var consumedOutputURLs: Set<URL> = []
    private(set) var customFFmpegFailureCount: Int = 0
    private(set) var recoverableToolFailureCount: Int = 0
    private var lastToolStepWasRecoverableFailure: Bool = false
    private var executedActionSignatures: Set<String> = []
    private var lastToolStepWasDuplicateBlock: Bool = false
    private var isExecutingToolAction: Bool = false
    private var toolActionWaiters: [CheckedContinuation<Void, Never>] = []
    private var mirroredPendingDomains: [StudioMediaDomain] = []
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

    private func beginSerializedToolAction() async {
        if isExecutingToolAction {
            await withCheckedContinuation { continuation in
                toolActionWaiters.append(continuation)
            }
        }
        isExecutingToolAction = true
    }

    private func endSerializedToolAction() {
        if !toolActionWaiters.isEmpty {
            let next = toolActionWaiters.removeFirst()
            next.resume()
        } else {
            isExecutingToolAction = false
        }
    }

    func updateMirroredPendingDomains(_ domains: [StudioMediaDomain]) {
        mirroredPendingDomains = domains
    }

    func continuationSnapshot() -> (
        completedStepSummaries: [String],
        completedStepLabels: [String],
        activeFilenames: [String],
        pendingDomains: [StudioMediaDomain],
        workspaceState: (kinds: Set<StudioMediaKind>, fileCount: Int, hasTranscodableMedia: Bool, poolCount: Int, producedOutputCount: Int)
    ) {
        let completed = steps.map { "\($0.actionLabel): \($0.summary)" }
        let labels = stepTrace.map(\.label)
        let filenames = currentFiles.map(\.filename)
        return (completed, labels, filenames, mirroredPendingDomains, currentWorkspaceState())
    }

    func readFullExtractedText() -> String {
        fullExtractedText
    }

    func executedStepCount() -> Int {
        steps.count
    }

    private func intentFile(from output: StudioOutputFile) -> IntentFile {
        let ext = output.url.pathExtension
        let type = UTType(filenameExtension: ext) ?? .item
        return IntentFile(fileURL: output.url, filename: output.filename, type: type)
    }

    private func fileIdentityKey(for file: IntentFile) -> String {
        file.fileURL?.standardizedFileURL.path(percentEncoded: false) ?? file.filename
    }

    /// Unified 1-based workspace file pool combining original attached files and all outputs
    /// produced during this run so the on-device model can autonomously select or combine any files.
    private func unifiedWorkspacePool() -> [(file: IntentFile, tag: String)] {
        var pool: [(file: IntentFile, tag: String)] = []
        var seen = Set<String>()
        let seedFiles = initialFiles.isEmpty ? previousOutputFiles : initialFiles
        let seedTag = initialFiles.isEmpty ? "prev" : "original"
        for file in seedFiles {
            if seen.insert(fileIdentityKey(for: file)).inserted {
                pool.append((file, seedTag))
            }
        }
        for file in currentFiles {
            if seen.insert(fileIdentityKey(for: file)).inserted {
                pool.append((file, "prev"))
            }
        }
        for out in producedOutputPool {
            let intent = intentFile(from: out)
            if seen.insert(fileIdentityKey(for: intent)).inserted {
                pool.append((intent, "output"))
            }
        }
        return pool
    }

    private func workspacePoolSummary() -> String {
        let pool = unifiedWorkspacePool()
        guard !pool.isEmpty else { return "Workspace pool (0): empty" }
        let activeKeys = Set(currentFiles.map(fileIdentityKey(for:)))
        func formatEntry(at zeroIndex: Int) -> String {
            let entry = pool[zeroIndex]
            let isActive = activeKeys.contains(fileIdentityKey(for: entry.file))
            let status = isActive ? "\(entry.tag), active" : entry.tag
            return "[\(zeroIndex + 1)] \(entry.file.filename) (\(status))"
        }
        let rendered: String
        if pool.count <= 12 {
            rendered = pool.indices.map(formatEntry(at:)).joined(separator: ", ")
        } else {
            let head = (0..<4).map(formatEntry(at:)).joined(separator: ", ")
            let tailStart = pool.count - 6
            let tail = (tailStart..<pool.count).map(formatEntry(at:)).joined(separator: ", ")
            rendered = "\(head), …, \(tail)"
        }
        return "Workspace pool (\(pool.count)): \(rendered)"
    }

    private func recordProducedOutputs(_ outputs: [StudioOutputFile]) {
        guard !outputs.isEmpty else { return }
        let producedURLSet = Set(producedOutputPool.map { $0.url.standardizedFileURL })
        for active in currentFiles {
            if let url = active.fileURL?.standardizedFileURL, producedURLSet.contains(url) {
                consumedOutputURLs.insert(url)
            }
        }
        var seen = producedURLSet
        for out in outputs {
            if seen.insert(out.url.standardizedFileURL).inserted {
                producedOutputPool.append(out)
            }
        }
    }

    func currentWorkspaceState() -> (kinds: Set<StudioMediaKind>, fileCount: Int, hasTranscodableMedia: Bool, poolCount: Int, producedOutputCount: Int) {
        var kinds = Set<StudioMediaKind>()
        var hasTranscodable = false
        for file in currentFiles {
            if StudioWorkspaceModel.isVideoFile(file) { kinds.insert(.video); hasTranscodable = true }
            if StudioWorkspaceModel.isImageFile(file) { kinds.insert(.image); hasTranscodable = true }
            if StudioWorkspaceModel.isAudioFile(file) { kinds.insert(.audio); hasTranscodable = true }
            if StudioWorkspaceModel.isPDFFile(file) { kinds.insert(.pdf) }
            if StudioWorkspaceModel.isZIPFile(file) { kinds.insert(.zip) }
            if StudioWorkspaceModel.isTextDocumentFile(file) { kinds.insert(.text) }
            if !hasTranscodable && StudioCapabilityRegistry.isTranscodableMediaFilename(file.filename) {
                hasTranscodable = true
            }
        }
        return (kinds, currentFiles.count, hasTranscodable, unifiedWorkspacePool().count, producedOutputPool.count)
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

    /// Selects active working files autonomously from the unified workspace pool
    /// (original files + all produced outputs) by name, 1-based index, latest outputs,
    /// all produced outputs, previous turn outputs, or restoring original files.
    func manageWorkspaceFiles(
        operation: String,
        filenames: [String]?,
        indices: [Int]?
    ) async -> String {
        await beginSerializedToolAction()
        defer { endSerializedToolAction() }
        let op = operation.trimmingCharacters(in: .whitespacesAndNewlines)
        let pool = unifiedWorkspacePool().map(\.file)
        let resolvedSelection: [IntentFile]

        switch op {
        case "selectByNames":
            let queries = (filenames ?? [])
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty }
            var matched: [IntentFile] = []
            var seen = Set<String>()
            for q in queries {
                if let exact = pool.first(where: { $0.filename.lowercased() == q })
                    ?? pool.first(where: { $0.filename.lowercased().contains(q) }) {
                    let key = fileIdentityKey(for: exact)
                    if seen.insert(key).inserted {
                        matched.append(exact)
                    }
                }
            }
            guard !matched.isEmpty else {
                lastToolStepWasRecoverableFailure = true
                return "No files matched \(queries). \(workspacePoolSummary())"
            }
            resolvedSelection = matched
        case "selectByIndices":
            var picks: [IntentFile] = []
            var seenZeroIndices = Set<Int>()
            for idx in (indices ?? []) {
                let zero = idx - 1
                guard zero >= 0 && zero < pool.count, seenZeroIndices.insert(zero).inserted else { continue }
                picks.append(pool[zero])
            }
            guard !picks.isEmpty else {
                lastToolStepWasRecoverableFailure = true
                return "Invalid 1-based file indices. Valid range is 1...\(pool.count). \(workspacePoolSummary())"
            }
            resolvedSelection = picks
        case "useLatestOutputs":
            let latestOutputs = steps.last(where: { !$0.outputFiles.isEmpty })?.outputFiles ?? []
            guard !latestOutputs.isEmpty else {
                lastToolStepWasRecoverableFailure = true
                return "No output files have been produced yet; keeping current files. \(workspacePoolSummary())"
            }
            resolvedSelection = latestOutputs.map(intentFile(from:))
        case "usePreviousOutputs":
            guard !previousOutputFiles.isEmpty else {
                lastToolStepWasRecoverableFailure = true
                return "No previous turn output files are available; keeping current files."
            }
            resolvedSelection = previousOutputFiles
        case "useAllProducedOutputs":
            guard !producedOutputPool.isEmpty else {
                lastToolStepWasRecoverableFailure = true
                return "No produced output files are available yet; keeping current files."
            }
            resolvedSelection = producedOutputPool.map(intentFile(from:))
        case "restoreOriginalFiles":
            resolvedSelection = initialFiles.isEmpty ? pool : initialFiles
        default:
            lastToolStepWasRecoverableFailure = true
            return "Unknown manageWorkspaceFiles operation '\(op)'. Valid operations: selectByNames, selectByIndices, useLatestOutputs, useAllProducedOutputs, restoreOriginalFiles, usePreviousOutputs. \(workspacePoolSummary())"
        }
        lastToolStepWasRecoverableFailure = false
        currentFiles = resolvedSelection

        let names = currentFiles.map(\.filename).joined(separator: ", ")
        return "Active working files (\(currentFiles.count)): \(names)\n\(workspacePoolSummary())"
    }

    func consumeRecoverableFailureFlag() -> Bool {
        let value = lastToolStepWasRecoverableFailure
        lastToolStepWasRecoverableFailure = false
        return value
    }

    func consumeDuplicateBlockFlag() -> Bool {
        let value = lastToolStepWasDuplicateBlock
        lastToolStepWasDuplicateBlock = false
        return value
    }

    func resetTransientFailureState() {
        lastToolStepWasRecoverableFailure = false
        lastToolStepWasDuplicateBlock = false
        recoverableToolFailureCount = 0
        customFFmpegFailureCount = 0
    }


    private static func actionSignature(for action: StudioResolvedAction, files: [IntentFile]) -> String {
        let fileKey = files.map { $0.filename.lowercased() }.sorted().joined(separator: "|")
        return "\(String(describing: action))::\(fileKey)"
    }

    func markRecoverableToolFailure(_ diagnostic: String) -> String {
        recoverableToolFailureCount += 1
        lastToolStepWasRecoverableFailure = true
        return diagnostic
    }

    /// Executes the unified FFmpeg pipeline with self-healing error feedback:
    /// up to 2 failures return concise FFmpeg diagnostics to the on-device LLM so it can
    /// fix filter syntax, codec, or parameters and retry automatically.
    func executeCustomFFmpegWithRecovery(_ request: StudioCustomFFmpegRequest) async throws -> String {
        do {
            let output = try await executeAction(.runCustomFFmpeg(request: request), allowGeneralRecovery: false)
            lastToolStepWasRecoverableFailure = false
            return output
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as ConversionError {
            if case let .ffmpegFailed(_, detail) = error, customFFmpegFailureCount < 2 {
                customFFmpegFailureCount += 1
                lastToolStepWasRecoverableFailure = true
                let clipped = detail
                    .split(whereSeparator: \.isNewline)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .suffix(2)
                    .joined(separator: " | ")
                let reason = clipped.isEmpty ? error.localizedDescription : String(clipped.prefix(220))
                return "FFmpeg attempt \(customFFmpegFailureCount)/2 failed: \(reason). Adjust videoFilter/audioFilter/filterComplex, codec (use h264_videotoolbox/hevc_videotoolbox/prores_videotoolbox/aac_at/alac_at/libmp3lame), pixelFormat, or outputExtension and retry `transcodeMedia`, or activate another native Apple toolkit via `activateMediaToolkit`."
            }
            throw error
        } catch let error as StudioAdvancedEngineError {
            if customFFmpegFailureCount < 2 {
                customFFmpegFailureCount += 1
                lastToolStepWasRecoverableFailure = true
                let reason = String(error.localizedDescription.prefix(220))
                return "Media transcode attempt \(customFFmpegFailureCount)/2 failed: \(reason). Activate `mediaInspect` (`inspectOrCompareMedia(operation: \"inspectStreams\")`) to verify streams, adjust parameters, or activate another native Apple toolkit."
            }
            throw error
        }
    }

    private func totalBytes(of files: [IntentFile]) -> Int64 {
        files.reduce(0) { sum, file in
            guard let url = file.fileURL else { return sum }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) else {
                return sum
            }
            return sum + Int64(bytes)
        }
    }

    /// Probes newly generated output files on disk (exact size, delta vs input, resolution,
    /// duration, codecs) and flags 0-byte/missing anomalies so the on-device model can
    /// self-verify user constraints before finishing.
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

        let probeLimit = 6
        let probed = await StudioFileContextProber.buildRichContext(for: Array(intentOutputs.prefix(probeLimit)))
        var lines: [String] = [probed]
        if intentOutputs.count > probeLimit {
            lines.append("… and \(intentOutputs.count - probeLimit) more output file(s).")
        }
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
        await beginSerializedToolAction()
        defer { endSerializedToolAction() }
        try Task.checkCancellation()

        let signature = Self.actionSignature(for: action, files: currentFiles)
        if executedActionSignatures.contains(signature) {
            lastToolStepWasDuplicateBlock = true
            lastToolStepWasRecoverableFailure = false
            return "Duplicate step skipped: '\(action.shortLabel)' was already completed on the current workspace file(s). Do NOT repeat completed steps. If another part of the user's request requires a different toolkit, call activateMediaToolkit(domains: [...], replaceExisting: true) now; otherwise stop calling tools and reply to the user."
        }
        lastToolStepWasDuplicateBlock = false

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
                lastToolStepWasRecoverableFailure = true
                let detail = String(error.localizedDescription.prefix(220))
                return "Tool step failed (\(recoverableToolFailureCount)/2): \(detail). Inspect the error, adjust parameters or switch to a more suitable tool (or activate `mediaTranscode` for custom FFmpeg transforms), and retry."
            }
            throw error
        }
        lastToolStepWasRecoverableFailure = false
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
        executedActionSignatures.insert(signature)
        lastToolStepWasDuplicateBlock = false
        steps.append(result)
        stepTrace.append(liveStep)
        onStepCompleted(liveStep)

        // Full model-autonomous file selection: accumulate produced outputs into the unified
        // workspace pool without overwriting `currentFiles`. The model decides via
        // `manageWorkspaceFiles` whether to chain outputs, keep originals, or combine both.
        if !result.outputFiles.isEmpty {
            recordProducedOutputs(result.outputFiles)
        }

        var report = "Completed \(result.actionLabel): \(result.summary)"
        if !result.outputFiles.isEmpty {
            let verified = await verifyProducedOutputs(result.outputFiles, inputBytes: inputBytesBeforeStep)
            let activeNames = currentFiles.map(\.filename).joined(separator: ", ")
            let chainingHint: String
            if !mirroredPendingDomains.isEmpty {
                let pendingList = mirroredPendingDomains.map(\.rawValue).joined(separator: ", ")
                chainingHint = "Pending mounted toolkit(s): \(pendingList). Call manageWorkspaceFiles(operation: \"useLatestOutputs\") FIRST to chain the next stage onto the new output(s) (or \"selectByIndices\" / \"selectByNames\" / \"useAllProducedOutputs\")."
            } else {
                chainingHint = "To chain another refinement or stage onto the new output(s), call manageWorkspaceFiles(operation: \"useLatestOutputs\") FIRST (or \"selectByIndices\" / \"selectByNames\" / \"useAllProducedOutputs\")."
            }
            report += " Produced \(result.outputFiles.count) file(s).\nVerified outputs:\n\(verified)\n\(workspacePoolSummary())\nActive files are STILL: \(activeNames). \(chainingHint)"
        }
        if let text = result.textOutput, !text.isEmpty {
            let maxStored = 60_000
            if fullExtractedText.count < maxStored {
                let remaining = maxStored - fullExtractedText.count
                let addition = text.count > remaining ? String(text.prefix(remaining)) : text
                fullExtractedText = fullExtractedText.isEmpty ? addition : (fullExtractedText + "\n\n" + addition)
            }
            let budget: Int = {
                #if canImport(FoundationModels)
                return StudioOnDeviceBudget(contextTokens: StudioOnDeviceModelProvider.contextSizeTokens).textOutputCharBudget
                #else
                return 2_200
                #endif
            }()
            let snippet = text.count > budget
                ? String(text.prefix(budget)) + "\n…[truncated: showing first \(budget) of \(text.count) chars — call `processDocuments(operation: \"analyzeLongText\")` to synthesize the full extracted text on-device]"
                : text
            report += "\nOutput text:\n\(snippet)"
        }
        return report
    }

    func synthesizeLongExtractedText(
        instruction: String,
        title: String,
        saveAsFile: Bool,
        fileExtension: String
    ) async throws -> String {
        let source = fullExtractedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else {
            return "No extracted text is available yet. Read or extract text from a document, PDF, image, or audio file first."
        }
        #if canImport(FoundationModels)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd (EEE)"
        let dateLine = formatter.string(from: .now)
        onPhaseChanged(.synthesizing)
        let synthesized = try await StudioMapReduceIntelligence.analyze(
            fullText: source,
            instruction: instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? originalPrompt : instruction,
            currentDateLine: dateLine,
            onProgress: onProgress,
            onSubProgress: onSubProgress,
            onStreamingText: onStreamingText
        )
        guard !synthesized.isEmpty else {
            return "On-device synthesis returned empty text."
        }
        return try await recordTextIntelligence(
            title: title,
            content: synthesized,
            saveAsFile: saveAsFile,
            fileExtension: fileExtension
        )
        #else
        return "On-device synthesis is unavailable on this OS."
        #endif
    }

    func recordTextIntelligence(
        title: String,
        content: String,
        saveAsFile: Bool,
        fileExtension: String
    ) async throws -> String {
        await beginSerializedToolAction()
        defer { endSerializedToolAction() }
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
        if !savedFiles.isEmpty {
            recordProducedOutputs(savedFiles)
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
            let activeNames = currentFiles.map(\.filename).joined(separator: ", ")
            let activeNote = activeNames.isEmpty
                ? "Call manageWorkspaceFiles(operation: \"useLatestOutputs\") if a follow-up step should process this saved file."
                : "Active files are STILL: \(activeNames). Call manageWorkspaceFiles(operation: \"useLatestOutputs\") FIRST if the next step should process this saved file."
            return "Delivered text result '\(label)' (\(content.count) chars) and saved file.\nVerified outputs:\n\(verified)\n\(workspacePoolSummary())\n\(activeNote)"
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
        let latestStepFiles = steps.last(where: { !$0.outputFiles.isEmpty })?.outputFiles ?? []
        let leafOutputs = producedOutputPool.filter { !consumedOutputURLs.contains($0.url.standardizedFileURL) }
        let finalFiles = leafOutputs.isEmpty
            ? (latestStepFiles.isEmpty ? producedOutputPool : latestStepFiles)
            : leafOutputs

        if let clarification = pendingClarification {
            return StudioExecutionResult(
                summary: clarification.question,
                actionLabel: String(localized: "Needs Clarification"),
                systemImage: "questionmark.bubble.fill",
                textOutput: nil,
                outputFiles: finalFiles,
                completedAt: .now,
                executedSteps: steps.isEmpty ? [String(localized: "Needs Clarification")] : steps.map(\.actionLabel),
                stepTrace: stepTrace,
                totalDurationSeconds: max(0.05, Date().timeIntervalSince(startedAt)),
                clarification: clarification
            )
        }
        guard let lastStep = steps.last else { return nil }

        let cleanAgentSummary = agentSummary?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let isRawJSONSummary = cleanAgentSummary.map { $0.hasPrefix("{") || $0.hasPrefix("[") } ?? false

        let useDirectAgentAnswer: Bool = {
            guard let answer = cleanAgentSummary, !answer.isEmpty, !isRawJSONSummary else { return false }
            guard finalFiles.isEmpty, lastStep.systemImage != "sparkles", answer.count >= 20 else { return false }
            guard let rawText = lastStep.textOutput, !rawText.isEmpty else { return false }
            return true
        }()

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
        } else if let cleanAgentSummary, !cleanAgentSummary.isEmpty, !isRawJSONSummary, cleanAgentSummary.count <= 2_400 {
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

