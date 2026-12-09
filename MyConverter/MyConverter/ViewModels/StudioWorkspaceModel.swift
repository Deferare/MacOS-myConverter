import Accelerate
import AppIntents
import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia
import CoreSpotlight
import Foundation
import ImageIO
import NaturalLanguage
import Observation
import UniformTypeIdentifiers

// MARK: - Studio Suggestion Prompt

struct StudioSuggestionItem: Identifiable, Hashable, Sendable {
    let id: String
    let prompt: String
    let siriHint: String
}

// MARK: - Studio Image Filter Style

nonisolated enum StudioImageFilterStyle: String, Sendable {
    case mono
    case vivid
    case warm
    case sepia
    case autoEnhance
    case blur
    case sharpen

    var displayLabel: String {
        switch self {
        case .mono: String(localized: "Black & White")
        case .vivid: String(localized: "Vivid Color")
        case .warm: String(localized: "Warm Tone")
        case .sepia: String(localized: "Sepia Tone")
        case .autoEnhance: String(localized: "Auto Enhance")
        case .blur: String(localized: "Soft Blur")
        case .sharpen: String(localized: "Sharpen")
        }
    }
}

// MARK: - Studio Execution Result

struct StudioOutputFile: Identifiable, Hashable, Sendable {
    let id = UUID()
    let url: URL
    let filename: String
    let sizeBytes: Int64?
    let fileExtension: String
}

nonisolated enum StudioExecutionPhase: String, Sendable, Equatable {
    case understanding
    case planning
    case inspecting
    case executing
    case synthesizing
    case completed

    var symbolName: String {
        switch self {
        case .understanding: "sparkles"
        case .planning: "list.bullet.indent"
        case .inspecting: "doc.text.magnifyingglass"
        case .executing: "gearshape.2.fill"
        case .synthesizing: "text.bubble.fill"
        case .completed: "checkmark.circle.fill"
        }
    }

    var displayTitle: String {
        switch self {
        case .understanding: String(localized: "Understanding")
        case .planning: String(localized: "Planning")
        case .inspecting: String(localized: "Analyzing Files")
        case .executing: String(localized: "Working")
        case .synthesizing: String(localized: "Finalizing")
        case .completed: String(localized: "Completed")
        }
    }
}

struct StudioLiveStep: Identifiable, Hashable, Sendable {
    let id = UUID()
    let label: String
    let detail: String
    let systemImage: String
    let durationSeconds: Double?
    let outputCount: Int
    var outputURLs: [URL] = []
}

struct StudioClarificationRequest: Sendable, Hashable {
    let question: String
    let options: [String]
    let originalPrompt: String
}

struct StudioExecutionResult: Identifiable, Sendable {
    let id = UUID()
    let summary: String
    let actionLabel: String
    let systemImage: String
    let textOutput: String?
    let outputFiles: [StudioOutputFile]
    let completedAt: Date
    var executedSteps: [String] = []
    var stepTrace: [StudioLiveStep] = []
    var totalDurationSeconds: Double? = nil
    var sourcePrompt: String? = nil
    var inputTotalBytes: Int64? = nil
    var clarification: StudioClarificationRequest? = nil

    var totalOutputBytes: Int64? {
        let sizes = outputFiles.compactMap(\.sizeBytes)
        guard !sizes.isEmpty else { return nil }
        return sizes.reduce(0, +)
    }

    /// Percentage size change compared to total input bytes (negative means smaller / saved).
    var sizeDeltaPercentage: Int? {
        guard let inputBytes = inputTotalBytes, inputBytes > 0,
              let outputBytes = totalOutputBytes, outputBytes > 0 else {
            return nil
        }
        let ratio = (Double(outputBytes) - Double(inputBytes)) / Double(inputBytes)
        let percent = Int((ratio * 100).rounded())
        return percent == 0 ? nil : percent
    }
}

// MARK: - Studio Workspace ViewModel (Shared Across macOS, iPadOS, and iPhone)

@MainActor
@Observable
final class StudioWorkspaceModel {
    var attachedURLs: [URL] = []
    var promptText: String = ""
    var isRunning: Bool = false
    var showsSuggestions: Bool = true
    var hasExecutedInSession: Bool = false
    var statusMessage: String?
    var livePlanSummary: String?
    var liveReasoningWhisper: String?
    var livePlannedSteps: [String] = []
    var streamingTextOutput: String = ""
    var executionStartedAt: Date?
    var executionPhase: StudioExecutionPhase = .understanding
    var executionProgress: Double = 0
    var activeStepSymbol: String = "sparkles"
    var activeStepStartedAt: Date?
    var liveExecutedSteps: [String] = []
    var liveStepTrace: [StudioLiveStep] = []
    var errorMessage: String?
    var latestResult: StudioExecutionResult?
    var lastExecutedPrompt: String?
    var resultHistory: [StudioExecutionResult] = []
    var pinnedPrompts: [String] = StudioWorkspaceModel.savedPinnedPrompts()
    var recentExecutedPrompts: [String] = StudioWorkspaceModel.savedRecentPrompts()
    var aiInitialSuggestions: [StudioSuggestionItem] = []
    @ObservationIgnored private var lastInitialSuggestionsFingerprint: String = ""
    var aiLiveTypingSuggestions: [StudioSuggestionItem] = []
    var liveTypingQueryKey: String = ""
    @ObservationIgnored private var aiLiveTypingCache: [String: [StudioSuggestionItem]] = [:]
    var aiFollowUpPrompts: [String] = []
    @ObservationIgnored private var lastFollowUpFingerprint: String = ""
    var attachedFileSignals: StudioAttachmentSignals = StudioAttachmentSignals()
    @ObservationIgnored private var probedFilePaths: [String] = []
    var suggestionRotationSeed: Int = 0
    var isRefreshingSuggestions: Bool = false
    var isLoadingLiveTypingSuggestions: Bool = false
    var isImportingFiles: Bool = false
    var isImportingPhotos: Bool = false
    var isEnhancingPrompt: Bool = false
    var fileToExport: URL?

    var executionProgressPercentage: Int {
        let clamped = executionProgress.isFinite ? min(max(executionProgress, 0), 1) : 0
        return max(0, min(Int((clamped * 100).rounded()), 100))
    }

    var estimatedTotalSteps: Int {
        max(livePlannedSteps.count, liveStepTrace.count + (isRunning ? 1 : 0), 1)
    }

    var liveIntermediateOutputURLs: [URL] {
        var seen = Set<String>()
        var urls: [URL] = []
        for step in liveStepTrace {
            for url in step.outputURLs {
                let key = url.standardizedFileURL.path(percentEncoded: false)
                if seen.insert(key).inserted {
                    urls.append(url)
                }
            }
        }
        return urls
    }

    /// Primary Studio file exposed to Siri Onscreen Awareness (`NSUserActivity.appEntityIdentifier`).
    var primaryOnscreenFileEntity: StudioWorkspaceFileEntity? {
        if let firstOut = latestResult?.outputFiles.first {
            return StudioWorkspaceFileEntity(url: firstOut.url, isGeneratedOutput: true)
        }
        if let firstAttached = attachedURLs.first {
            return StudioWorkspaceFileEntity(url: firstAttached, isGeneratedOutput: false)
        }
        return nil
    }

    private func syncSpotlightStudioFiles() {
        let outputURLs = latestResult?.outputFiles.map(\.url) ?? []
        StudioSpotlightFileIndexer.syncStudioFiles(attachedURLs: attachedURLs, outputURLs: outputURLs)
    }

    private nonisolated static let pinnedPromptsStorageKey = "StudioPinnedPromptsV1"
    private nonisolated static let recentPromptsStorageKey = "StudioRecentExecutedPromptsV1"

    nonisolated static func savedPinnedPrompts() -> [String] {
        UserDefaults.standard.stringArray(forKey: pinnedPromptsStorageKey) ?? []
    }

    nonisolated static func savedRecentPrompts() -> [String] {
        UserDefaults.standard.stringArray(forKey: recentPromptsStorageKey) ?? []
    }

    func recordRecentExecutedPrompt(_ prompt: String, actionLabel: String? = nil, previousActionLabel: String? = nil) {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        recentExecutedPrompts.removeAll { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
        recentExecutedPrompts.insert(trimmed, at: 0)
        if recentExecutedPrompts.count > 12 {
            recentExecutedPrompts = Array(recentExecutedPrompts.prefix(12))
        }
        UserDefaults.standard.set(recentExecutedPrompts, forKey: Self.recentPromptsStorageKey)
    }

    private static var activeAppNLLanguage: NLLanguage {
        let code = (Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en").lowercased()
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

    private static func resolvedTypingNLLanguage(for query: String?) -> NLLanguage {
        StudioAgentRunner.resolvedOutputNLLanguage(forUserText: query)
    }

    private static func matchesLanguage(_ text: String, expected: NLLanguage) -> Bool {
        switch expected {
        case .korean:
            return text.unicodeScalars.contains { $0.value >= 0xAC00 && $0.value <= 0xD7A3 }
        case .japanese:
            return text.unicodeScalars.contains { ($0.value >= 0x3040 && $0.value <= 0x30FF) || ($0.value >= 0x4E00 && $0.value <= 0x9FFF) }
        case .simplifiedChinese, .traditionalChinese:
            return text.unicodeScalars.contains { $0.value >= 0x4E00 && $0.value <= 0x9FFF }
        case .english:
            return !text.unicodeScalars.contains { ($0.value >= 0xAC00 && $0.value <= 0xD7A3) || ($0.value >= 0x3040 && $0.value <= 0x30FF) || ($0.value >= 0x4E00 && $0.value <= 0x9FFF) }
        default:
            return true
        }
    }

    private func sanitizeAISuggestions(_ raw: [String], expectedLanguage: NLLanguage? = nil) -> [String] {
        let targetLang = expectedLanguage ?? Self.activeAppNLLanguage
        var seen = Set<String>()
        return raw.compactMap { line -> String? in
            let clean = StudioAgentRunner.stripWrappingQuotesAndBullets(line)
            guard clean.count >= 4, clean.count <= 96 else { return nil }
            guard Self.matchesLanguage(clean, expected: targetLang) else { return nil }
            guard seen.insert(clean.lowercased()).inserted else { return nil }
            return clean
        }
    }

    func cycleSuggestions() {
        let previousSuggestions = aiInitialSuggestions.map(\.prompt)
        suggestionRotationSeed &+= 1
        refreshFileSignalsAndSuggestions(avoiding: previousSuggestions, preserveExisting: true)
    }

    /// Debounced on-device Apple Intelligence (`FoundationModels`) live completion while typing.
    func scheduleLiveTypingSuggestions() {
        liveSuggestionTask?.cancel()
        if isEnhancingPrompt {
            enhancePromptTask?.cancel()
            enhancePromptTask = nil
            isEnhancingPrompt = false
        }
        let query = activePromptQuery
        guard !isRunning, query.count >= 2, StudioAgentRunner.isOnDeviceModelAvailable else {
            isLoadingLiveTypingSuggestions = false
            if query.count < 2 {
                aiLiveTypingSuggestions = []
                liveTypingQueryKey = ""
            }
            return
        }
        let normalizedKey = query.lowercased()
        let outputExtsRaw = latestResult?.outputFiles.map(\.fileExtension) ?? []
        let outputClassified = StudioCapabilityRegistry.classifyExtensions(outputExtsRaw)
        let count = max(attachedURLs.count, outputExtsRaw.count)
        let hasVid = hasVideos || outputClassified.hasVideos
        let hasImg = hasImages || outputClassified.hasImages
        let hasAud = hasAudio || outputClassified.hasAudio
        let hasPDF = hasPDFs || outputClassified.hasPDFs
        let hasZIP = hasZIPs || outputClassified.hasZIPs
        let hasTxt = hasTextDocuments || outputClassified.hasTextDocuments
        let attachedExts = Array(Set(
            (attachedURLs.map(\.pathExtension) + outputExtsRaw)
                .map { $0.uppercased() }
                .filter { !$0.isEmpty }
        )).sorted()
        let richMeta = attachedFileSignals.richContextSummary
        let workspaceSig = "\(count):\(attachedExts.joined(separator: ",")):\(richMeta.hashValue)"
        let cacheKey = "\(StudioCapabilityRegistry.capabilityFingerprint)|\(workspaceSig)|\(normalizedKey)"
        if let cached = aiLiveTypingCache[cacheKey], !cached.isEmpty {
            isLoadingLiveTypingSuggestions = false
            liveTypingQueryKey = cacheKey
            aiLiveTypingSuggestions = cached
            return
        }
        if cacheKey == liveTypingQueryKey && !aiLiveTypingSuggestions.isEmpty {
            isLoadingLiveTypingSuggestions = false
            return
        }
        let recentSnapshot = recentExecutedPrompts
        let latestContext: String? = latestResult.map { res in
            let exts = Array(Set(res.outputFiles.map { $0.fileExtension.uppercased() }.filter { !$0.isEmpty })).sorted().joined(separator: ", ")
            return "\(res.actionLabel) (\(res.outputFiles.count) output file(s)\(exts.isEmpty ? "" : ": " + exts))"
        }
        let expectedTypingLang = Self.resolvedTypingNLLanguage(for: query)
        isLoadingLiveTypingSuggestions = true

        liveSuggestionTask = Task { [weak self] in
            defer {
                if let self, !Task.isCancelled, self.activePromptQuery.lowercased() == normalizedKey {
                    self.isLoadingLiveTypingSuggestions = false
                }
            }
            try? await Task.sleep(for: .milliseconds(240))
            guard !Task.isCancelled, let self else { return }
            guard self.activePromptQuery.lowercased() == normalizedKey, !self.isRunning else { return }
            let generated = await StudioAgentRunner.suggestLiveCompletions(
                partialQuery: query,
                fileCount: count,
                hasVideos: hasVid,
                hasImages: hasImg,
                hasAudio: hasAud,
                hasPDFs: hasPDF,
                hasZIPs: hasZIP,
                hasTextDocuments: hasTxt,
                attachedExtensions: attachedExts,
                richFileContext: richMeta.isEmpty ? nil : richMeta,
                latestResultContext: latestContext,
                recentPrompts: recentSnapshot,
                onPartial: { [weak self] partialRaw in
                    Task { @MainActor [weak self] in
                        guard let self, self.activePromptQuery.lowercased() == normalizedKey, !self.isRunning else { return }
                        let filteredPartial = self.sanitizeAISuggestions(partialRaw, expectedLanguage: expectedTypingLang)
                        guard !filteredPartial.isEmpty else { return }
                        self.liveTypingQueryKey = cacheKey
                        self.aiLiveTypingSuggestions = filteredPartial.enumerated().map { idx, text in
                            StudioSuggestionItem(
                                id: "ai-live-\(idx)-\(text.hashValue)",
                                prompt: text,
                                siriHint: text
                            )
                        }
                    }
                }
            )
            let filtered = self.sanitizeAISuggestions(generated, expectedLanguage: expectedTypingLang)
            guard !Task.isCancelled, self.activePromptQuery.lowercased() == normalizedKey, !filtered.isEmpty else {
                return
            }
            let items = filtered.enumerated().map { idx, text in
                StudioSuggestionItem(
                    id: "ai-live-\(idx)-\(text.hashValue)",
                    prompt: text,
                    siriHint: text
                )
            }
            if self.aiLiveTypingCache.count > 24 {
                self.aiLiveTypingCache.removeAll()
            }
            self.aiLiveTypingCache[cacheKey] = items
            self.liveTypingQueryKey = cacheKey
            self.aiLiveTypingSuggestions = items
        }
    }

    func isPromptPinned(_ prompt: String) -> Bool {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        return pinnedPrompts.contains(trimmed)
    }

    func togglePinPrompt(_ prompt: String) {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let idx = pinnedPrompts.firstIndex(of: trimmed) {
            pinnedPrompts.remove(at: idx)
        } else {
            pinnedPrompts.insert(trimmed, at: 0)
            if pinnedPrompts.count > 8 {
                pinnedPrompts = Array(pinnedPrompts.prefix(8))
            }
            let recipeIntent = RunSavedStudioRecipeIntent()
            recipeIntent.recipe = StudioRecipeEntity(id: trimmed, prompt: trimmed)
            Self.donate(recipeIntent)
        }
        UserDefaults.standard.set(pinnedPrompts, forKey: Self.pinnedPromptsStorageKey)
        StudioSpotlightRecipeIndexer.syncPinnedRecipes(pinnedPrompts)
    }

    @ObservationIgnored private var runningTask: Task<Void, Never>?
    @ObservationIgnored private var progressPulseTask: Task<Void, Never>?
    @ObservationIgnored private var progressCeiling: Double = 0.14
    @ObservationIgnored private var activeStepRangeStart: Double = 0.24
    @ObservationIgnored private var activeStepRangeEnd: Double = 0.92
    @ObservationIgnored private var activeRunID = UUID()
    @ObservationIgnored private var signalProbeTask: Task<Void, Never>?
    @ObservationIgnored private var initialSuggestionTask: Task<Void, Never>?
    @ObservationIgnored private var liveSuggestionTask: Task<Void, Never>?
    @ObservationIgnored private var followUpTask: Task<Void, Never>?
    @ObservationIgnored private var enhancePromptTask: Task<Void, Never>?
    @ObservationIgnored private var activeSecurityScopedURLs: [String: URL] = [:]
    @ObservationIgnored private var recentTurnMemory: [StudioAgentTurnMemory] = []
    @ObservationIgnored private var latestOutputFiles: [IntentFile] = []

    isolated deinit {
        runningTask?.cancel()
        progressPulseTask?.cancel()
        signalProbeTask?.cancel()
        initialSuggestionTask?.cancel()
        liveSuggestionTask?.cancel()
        followUpTask?.cancel()
        enhancePromptTask?.cancel()
        for url in activeSecurityScopedURLs.values {
            url.stopAccessingSecurityScopedResource()
        }
    }

    // MARK: - Media Classification

    var hasVideos: Bool {
        attachedURLs.contains { ContentViewModelSupport.isVideoInputURL($0) }
    }

    var hasImages: Bool {
        attachedURLs.contains { ContentViewModelSupport.isImageInputURL($0) }
    }

    var hasAudio: Bool {
        attachedURLs.contains { Self.isPureAudioURL($0) }
    }

    var videoCount: Int {
        attachedURLs.filter { ContentViewModelSupport.isVideoInputURL($0) }.count
    }

    var imageCount: Int {
        attachedURLs.filter { ContentViewModelSupport.isImageInputURL($0) }.count
    }

    var audioCount: Int {
        attachedURLs.filter { Self.isPureAudioURL($0) }.count
    }

    var hasPDFs: Bool {
        attachedURLs.contains { $0.pathExtension.lowercased() == "pdf" }
    }

    var pdfCount: Int {
        attachedURLs.filter { $0.pathExtension.lowercased() == "pdf" }.count
    }

    var hasTextDocuments: Bool {
        attachedURLs.contains { Self.isTextDocumentURL($0) }
    }

    var textDocumentCount: Int {
        attachedURLs.filter { Self.isTextDocumentURL($0) }.count
    }

    var hasZIPs: Bool {
        attachedURLs.contains { Self.isZIPURL($0) }
    }

    var zipCount: Int {
        attachedURLs.filter { Self.isZIPURL($0) }.count
    }

    var canRun: Bool {
        !isRunning
            && !promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (!attachedURLs.isEmpty || StudioAgentRunner.isOnDeviceModelAvailable)
    }

    /// Non-empty query when the user is actively typing a prompt different from the last completed run.
    var activePromptQuery: String {
        let trimmed = promptText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if latestResult != nil,
           let lastExecuted = lastExecutedPrompt?.trimmingCharacters(in: .whitespacesAndNewlines),
           !lastExecuted.isEmpty,
           trimmed.caseInsensitiveCompare(lastExecuted) == .orderedSame {
            return ""
        }
        return trimmed
    }

    /// True when the user is actively typing a new query so live suggestions appear directly under the input bar.
    var isFilteringSuggestionsWhileTyping: Bool {
        !activePromptQuery.isEmpty
    }

    var shouldDisplaySuggestions: Bool {
        !isRunning
            && errorMessage == nil
            && !displayedSuggestions.isEmpty
    }

    var shouldShowLiveTypingIndicator: Bool {
        !isRunning
            && errorMessage == nil
            && isFilteringSuggestionsWhileTyping
            && isLoadingLiveTypingSuggestions
            && displayedSuggestions.isEmpty
    }

    // MARK: - File Management

    func addFiles(_ urls: [URL]) {
        guard !isRunning, !urls.isEmpty else { return }
        let expanded = OutputPathUtilities.expandImportedURLs(urls)
        let incoming = expanded.files.isEmpty ? urls : expanded.files
        var existingPaths = Set(attachedURLs.map { $0.standardizedFileURL.path(percentEncoded: false) })

        for url in incoming {
            let path = url.standardizedFileURL.path(percentEncoded: false)
            guard !existingPaths.contains(path) else { continue }
            if url.startAccessingSecurityScopedResource() {
                activeSecurityScopedURLs[path] = url
            }
            attachedURLs.append(url)
            existingPaths.insert(path)
        }
        followUpTask?.cancel()
        enhancePromptTask?.cancel()
        enhancePromptTask = nil
        isEnhancingPrompt = false
        aiFollowUpPrompts.removeAll()
        errorMessage = nil
        latestResult = nil
        latestOutputFiles.removeAll()
        probedFilePaths = []
        aiLiveTypingCache.removeAll()
        aiLiveTypingSuggestions.removeAll()
        liveTypingQueryKey = ""
        suggestionRotationSeed &+= 1
        showsSuggestions = !hasExecutedInSession
        StudioAgentRunner.prewarmSession()
        refreshFileSignalsAndSuggestions()
        syncSpotlightStudioFiles()
    }

    func ensureInitialSuggestionsIfNeeded() {
        let currentFingerprint = StudioCapabilityRegistry.capabilityFingerprint
        let fingerprintStale = lastInitialSuggestionsFingerprint != currentFingerprint
        if fingerprintStale {
            aiLiveTypingCache.removeAll()
            aiLiveTypingSuggestions.removeAll()
            liveTypingQueryKey = ""
        }
        if !aiFollowUpPrompts.isEmpty && lastFollowUpFingerprint != currentFingerprint {
            aiFollowUpPrompts.removeAll()
            lastFollowUpFingerprint = ""
        }
        guard !isRunning, (aiInitialSuggestions.isEmpty || fingerprintStale), initialSuggestionTask == nil, signalProbeTask == nil else { return }
        refreshFileSignalsAndSuggestions()
    }

    func removeFile(_ url: URL) {
        guard !isRunning else { return }
        let path = url.standardizedFileURL.path(percentEncoded: false)
        attachedURLs.removeAll { $0.standardizedFileURL.path(percentEncoded: false) == path }
        if let scoped = activeSecurityScopedURLs.removeValue(forKey: path) {
            scoped.stopAccessingSecurityScopedResource()
        }
        probedFilePaths = []
        if attachedURLs.isEmpty {
            hasExecutedInSession = false
            attachedFileSignals = StudioAttachmentSignals()
            aiInitialSuggestions.removeAll()
        }
        followUpTask?.cancel()
        enhancePromptTask?.cancel()
        enhancePromptTask = nil
        isEnhancingPrompt = false
        aiFollowUpPrompts.removeAll()
        latestResult = nil
        latestOutputFiles.removeAll()
        aiLiveTypingCache.removeAll()
        aiLiveTypingSuggestions.removeAll()
        liveTypingQueryKey = ""
        errorMessage = nil
        suggestionRotationSeed &+= 1
        showsSuggestions = !hasExecutedInSession
        refreshFileSignalsAndSuggestions()
        syncSpotlightStudioFiles()
    }

    func clearFiles(refreshSuggestions: Bool = true, preserveHistory: Bool = false) {
        guard !isRunning else { return }
        signalProbeTask?.cancel()
        initialSuggestionTask?.cancel()
        liveSuggestionTask?.cancel()
        followUpTask?.cancel()
        enhancePromptTask?.cancel()
        enhancePromptTask = nil
        isEnhancingPrompt = false
        stopProgressPulse()
        attachedURLs.removeAll()
        attachedFileSignals = StudioAttachmentSignals()
        probedFilePaths = []
        for url in activeSecurityScopedURLs.values {
            url.stopAccessingSecurityScopedResource()
        }
        activeSecurityScopedURLs.removeAll()
        latestOutputFiles.removeAll()
        if !preserveHistory {
            recentTurnMemory.removeAll()
            resultHistory.removeAll()
            lastExecutedPrompt = nil
        }
        aiInitialSuggestions.removeAll()
        isRefreshingSuggestions = false
        isLoadingLiveTypingSuggestions = false
        aiLiveTypingSuggestions.removeAll()
        aiLiveTypingCache.removeAll()
        liveTypingQueryKey = ""
        aiFollowUpPrompts.removeAll()
        promptText = ""
        latestResult = nil
        errorMessage = nil
        statusMessage = nil
        livePlanSummary = nil
        liveReasoningWhisper = nil
        livePlannedSteps = []
        streamingTextOutput = ""
        resetExecutionProgressState()
        hasExecutedInSession = false
        showsSuggestions = true
        if refreshSuggestions {
            refreshFileSignalsAndSuggestions()
        }
        syncSpotlightStudioFiles()
        Self.pruneStaleStudioTempFiles()
    }

    /// Removes stale temporary Studio output files older than 24 hours in the background
    /// so repeated runs never bloat temporary disk storage.
    private nonisolated static func pruneStaleStudioTempFiles() {
        Task.detached(priority: .background) {
            let fm = FileManager.default
            let cutoff = Date().addingTimeInterval(-24 * 60 * 60)
            let folders = ["StudioOutputs", "StudioClipboard", "StudioSiriImports", "StudioSiriClipboard"]
            for folder in folders {
                let dir = URL.temporaryDirectory.appending(path: folder, directoryHint: .isDirectory)
                guard let items = try? fm.contentsOfDirectory(
                    at: dir,
                    includingPropertiesForKeys: [.contentModificationDateKey],
                    options: [.skipsHiddenFiles]
                ) else { continue }
                for item in items {
                    if let modDate = (try? item.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate),
                       modDate < cutoff {
                        try? fm.removeItem(at: item)
                    }
                }
            }
        }
    }

    /// Probes real metadata & Vision signals (orientation, duration, file size, EXIF/GPS, faces,
    /// QR/barcodes, documents, scanned/locked PDF, document language) and feeds them into both
    /// instant categorized suggestions and on-device Apple Intelligence.
    private func refreshFileSignalsAndSuggestions(
        avoiding extraAvoidPrompts: [String] = [],
        preserveExisting: Bool = false
    ) {
        signalProbeTask?.cancel()
        initialSuggestionTask?.cancel()
        liveSuggestionTask?.cancel()
        if !preserveExisting {
            aiInitialSuggestions = []
        }
        aiLiveTypingSuggestions = []
        aiLiveTypingCache.removeAll()
        liveTypingQueryKey = ""
        isLoadingLiveTypingSuggestions = false
        let combinedAvoidPrompts = extraAvoidPrompts + recentExecutedPrompts
        guard !attachedURLs.isEmpty else {
            attachedFileSignals = StudioAttachmentSignals()
            probedFilePaths = []
            guard StudioAgentRunner.isOnDeviceModelAvailable else {
                isRefreshingSuggestions = false
                return
            }
            isRefreshingSuggestions = true
            initialSuggestionTask = Task { [weak self] in
                defer {
                    if !Task.isCancelled {
                        self?.initialSuggestionTask = nil
                        self?.isRefreshingSuggestions = false
                    }
                }
                let generated = await StudioAgentRunner.suggestInitialPrompts(
                    filenames: [],
                    hasVideos: false,
                    hasImages: false,
                    hasAudio: false,
                    hasPDFs: false,
                    hasZIPs: false,
                    hasTextDocuments: false,
                    richFileContext: nil,
                    recentPrompts: combinedAvoidPrompts,
                    onPartial: { [weak self] partialRaw in
                        Task { @MainActor [weak self] in
                            guard let self, self.attachedURLs.isEmpty else { return }
                            let filteredPartial = self.sanitizeAISuggestions(partialRaw)
                            guard !filteredPartial.isEmpty else { return }
                            self.lastInitialSuggestionsFingerprint = StudioCapabilityRegistry.capabilityFingerprint
                            self.aiInitialSuggestions = filteredPartial.enumerated().map { idx, text in
                                StudioSuggestionItem(
                                    id: "ai-init-empty-\(idx)-\(text.hashValue)",
                                    prompt: text,
                                    siriHint: text
                                )
                            }
                        }
                    }
                )
                let filtered = self?.sanitizeAISuggestions(generated) ?? []
                guard !Task.isCancelled, let self, self.attachedURLs.isEmpty, !filtered.isEmpty else { return }
                self.lastInitialSuggestionsFingerprint = StudioCapabilityRegistry.capabilityFingerprint
                self.aiInitialSuggestions = filtered.enumerated().map { idx, text in
                    StudioSuggestionItem(
                        id: "ai-init-empty-\(idx)-\(text.hashValue)",
                        prompt: text,
                        siriHint: text
                    )
                }
            }
            return
        }

        let urlsSnapshot = attachedURLs
        let filenames = attachedURLs.map(\.lastPathComponent)
        let snapshotPaths = attachedURLs.map { $0.standardizedFileURL.path(percentEncoded: false) }
        let hasVid = hasVideos
        let hasImg = hasImages
        let hasAud = hasAudio
        let hasPDF = hasPDFs
        let hasZIP = hasZIPs
        let hasTxt = hasTextDocuments
        let recentSnapshot = combinedAvoidPrompts

        signalProbeTask = Task { [weak self] in
            defer {
                if !Task.isCancelled {
                    self?.signalProbeTask = nil
                }
            }
            let probed = await StudioAttachmentSignalProber.probe(urls: urlsSnapshot)
            guard !Task.isCancelled, let self else { return }
            let currentPaths = self.attachedURLs.map { $0.standardizedFileURL.path(percentEncoded: false) }
            guard currentPaths == snapshotPaths else { return }
            self.attachedFileSignals = probed
            self.probedFilePaths = snapshotPaths
            self.aiLiveTypingCache.removeAll()
            self.liveTypingQueryKey = ""
            if !self.activePromptQuery.isEmpty && !self.isRunning {
                self.scheduleLiveTypingSuggestions()
            }

            guard StudioAgentRunner.isOnDeviceModelAvailable else {
                self.isRefreshingSuggestions = false
                return
            }
            self.isRefreshingSuggestions = true
            self.initialSuggestionTask?.cancel()
            self.initialSuggestionTask = Task { [weak self] in
                defer {
                    if !Task.isCancelled {
                        self?.initialSuggestionTask = nil
                        self?.isRefreshingSuggestions = false
                    }
                }
                let generated = await StudioAgentRunner.suggestInitialPrompts(
                    filenames: filenames,
                    hasVideos: hasVid,
                    hasImages: hasImg,
                    hasAudio: hasAud,
                    hasPDFs: hasPDF,
                    hasZIPs: hasZIP,
                    hasTextDocuments: hasTxt,
                    richFileContext: probed.richContextSummary,
                    recentPrompts: recentSnapshot,
                    onPartial: { [weak self] partialRaw in
                        Task { @MainActor [weak self] in
                            guard let self else { return }
                            let livePaths = self.attachedURLs.map { $0.standardizedFileURL.path(percentEncoded: false) }
                            guard livePaths == snapshotPaths else { return }
                            let filteredPartial = self.sanitizeAISuggestions(partialRaw)
                            guard !filteredPartial.isEmpty else { return }
                            self.lastInitialSuggestionsFingerprint = StudioCapabilityRegistry.capabilityFingerprint
                            self.aiInitialSuggestions = filteredPartial.enumerated().map { idx, text in
                                StudioSuggestionItem(
                                    id: "ai-init-\(idx)-\(text.hashValue)",
                                    prompt: text,
                                    siriHint: text
                                )
                            }
                        }
                    }
                )
                let filtered = self?.sanitizeAISuggestions(generated) ?? []
                guard !Task.isCancelled, let self, !filtered.isEmpty else { return }
                let livePaths = self.attachedURLs.map { $0.standardizedFileURL.path(percentEncoded: false) }
                guard livePaths == snapshotPaths else { return }
                self.lastInitialSuggestionsFingerprint = StudioCapabilityRegistry.capabilityFingerprint
                self.aiInitialSuggestions = filtered.enumerated().map { idx, text in
                    StudioSuggestionItem(
                        id: "ai-init-\(idx)-\(text.hashValue)",
                        prompt: text,
                        siriHint: text
                    )
                }
            }
        }
    }

    /// Feeds one or more Studio output files right back into the workspace for chained transformations.
    func useOutputAsInput(_ urls: [URL]) {
        guard !isRunning, !urls.isEmpty else { return }
        clearFiles(refreshSuggestions: false, preserveHistory: true)
        hasExecutedInSession = true
        addFiles(urls)
    }

    func selectResultFromHistory(_ result: StudioExecutionResult) {
        followUpTask?.cancel()
        latestResult = result
        if let sourcePrompt = result.sourcePrompt, !sourcePrompt.isEmpty {
            lastExecutedPrompt = sourcePrompt
        }
        latestOutputFiles = result.outputFiles.map { out in
            let ext = out.url.pathExtension
            let type = UTType(filenameExtension: ext) ?? .item
            return IntentFile(fileURL: out.url, filename: out.filename, type: type)
        }
        aiFollowUpPrompts = []
        aiLiveTypingCache.removeAll()
        aiLiveTypingSuggestions = []
        liveTypingQueryKey = ""

        guard result.clarification == nil, StudioAgentRunner.isOnDeviceModelAvailable else {
            return
        }
        let selectedID = result.id
        let prompt = result.sourcePrompt ?? lastExecutedPrompt ?? ""
        let expectedFollowUpLang = Self.resolvedTypingNLLanguage(for: prompt)
        let attachedExtsSnapshot = attachedURLs.map(\.pathExtension).filter { !$0.isEmpty }
        followUpTask = Task { [weak self] in
            let suggested = await StudioAgentRunner.suggestFollowUpPrompts(
                originalPrompt: prompt,
                result: result,
                attachedExtensions: attachedExtsSnapshot
            )
            let filtered = self?.sanitizeAISuggestions(suggested, expectedLanguage: expectedFollowUpLang) ?? []
            guard !Task.isCancelled, let self, self.latestResult?.id == selectedID, !filtered.isEmpty else {
                return
            }
            self.lastFollowUpFingerprint = StudioCapabilityRegistry.capabilityFingerprint
            self.aiFollowUpPrompts = filtered
        }
    }

    func dismissResult() {
        followUpTask?.cancel()
        latestResult = nil
        aiFollowUpPrompts = []
        aiLiveTypingCache.removeAll()
        aiLiveTypingSuggestions = []
        liveTypingQueryKey = ""
        errorMessage = nil
        livePlanSummary = nil
        liveReasoningWhisper = nil
        livePlannedSteps = []
        streamingTextOutput = ""
        suggestionRotationSeed &+= 1
        resetExecutionProgressState()
        showsSuggestions = !hasExecutedInSession
        ensureInitialSuggestionsIfNeeded()
    }

    func cancelExecution() {
        activeRunID = UUID()
        runningTask?.cancel()
        runningTask = nil
        enhancePromptTask?.cancel()
        enhancePromptTask = nil
        isEnhancingPrompt = false
        stopProgressPulse()
        isRunning = false
        isLoadingLiveTypingSuggestions = false
        statusMessage = nil
        livePlanSummary = nil
        liveReasoningWhisper = nil
        livePlannedSteps = []
        streamingTextOutput = ""
        executionStartedAt = nil
        liveExecutedSteps = []
        liveStepTrace = []
        resetExecutionProgressState()
        showsSuggestions = !hasExecutedInSession
    }

    private func startProgressPulse(for runID: UUID) {
        progressPulseTask?.cancel()
        progressPulseTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(180))
                guard !Task.isCancelled, let self, self.isRunning, self.activeRunID == runID else {
                    return
                }
                let ceiling = min(max(self.progressCeiling, self.executionProgress), 0.96)
                let gap = ceiling - self.executionProgress
                guard gap > 0.002 else { continue }
                let delta = max(0.002, gap * 0.085)
                self.executionProgress = min(ceiling, self.executionProgress + delta)
            }
        }
    }

    private func stopProgressPulse() {
        progressPulseTask?.cancel()
        progressPulseTask = nil
    }

    private func resetExecutionProgressState() {
        stopProgressPulse()
        executionPhase = .understanding
        executionProgress = 0
        progressCeiling = 0.14
        activeStepRangeStart = 0.24
        activeStepRangeEnd = 0.92
        activeStepSymbol = "sparkles"
        activeStepStartedAt = nil
    }

    private func advanceProgress(
        to floorValue: Double,
        ceiling: Double? = nil,
        phase: StudioExecutionPhase? = nil,
        symbol: String? = nil
    ) {
        let clampedFloor = min(max(floorValue, 0), 0.98)
        if clampedFloor > executionProgress {
            executionProgress = clampedFloor
        }
        if let ceiling {
            progressCeiling = max(executionProgress, min(ceiling, 0.96))
        }
        if let phase {
            executionPhase = phase
        }
        if let symbol {
            activeStepSymbol = symbol
        }
    }

    private func applyPhaseMilestone(_ phase: StudioExecutionPhase) {
        executionPhase = phase
        switch phase {
        case .understanding:
            advanceProgress(to: 0.04, ceiling: 0.12, symbol: phase.symbolName)
        case .planning:
            advanceProgress(to: 0.08, ceiling: 0.19, symbol: phase.symbolName)
        case .inspecting:
            advanceProgress(to: 0.18, ceiling: 0.25, symbol: phase.symbolName)
        case .executing:
            let total = Double(max(livePlannedSteps.count, liveStepTrace.count + 1, 1))
            let completed = Double(liveStepTrace.count)
            let start = 0.24 + (0.68 * (completed / total))
            let end = 0.24 + (0.68 * ((completed + 1) / total))
            activeStepRangeStart = start
            activeStepRangeEnd = end
            advanceProgress(to: start, ceiling: max(start + 0.04, end - 0.03), symbol: activeStepSymbol)
        case .synthesizing:
            activeStepRangeStart = max(executionProgress, 0.82)
            activeStepRangeEnd = 0.96
            advanceProgress(to: max(executionProgress, 0.82), ceiling: 0.96, symbol: "sparkles")
        case .completed:
            stopProgressPulse()
            executionProgress = 1.0
            progressCeiling = 1.0
            activeStepSymbol = "checkmark.circle.fill"
        }
    }

    private func beginActiveStep(label: String, systemImage: String, stepIndex: Int? = nil, totalStepsOverride: Int? = nil) {
        let completed = stepIndex ?? liveStepTrace.count
        let total = max(totalStepsOverride ?? max(livePlannedSteps.count, completed + 1), completed + 1, 1)
        let baseStart: Double = totalStepsOverride != nil ? 0.08 : 0.24
        let span: Double = 0.92 - baseStart
        let start = baseStart + span * (Double(completed) / Double(total))
        let end = baseStart + span * (Double(completed + 1) / Double(total))
        activeStepRangeStart = start
        activeStepRangeEnd = end
        activeStepStartedAt = .now
        activeStepSymbol = systemImage
        executionPhase = .executing
        streamingTextOutput = ""
        statusMessage = label
        advanceProgress(to: start, ceiling: max(start + 0.04, end - 0.025))
    }

    private func recordCompletedStepProgress(step: StudioLiveStep, totalStepsOverride: Int? = nil) {
        liveExecutedSteps.append(step.label)
        liveStepTrace.append(step)
        let completed = liveStepTrace.count
        let total = max(totalStepsOverride ?? max(livePlannedSteps.count, completed), completed, 1)
        let baseStart: Double = totalStepsOverride != nil ? 0.08 : 0.24
        let span: Double = 0.92 - baseStart
        let reached = baseStart + span * (Double(completed) / Double(total))
        let nextCeiling = completed < total
            ? baseStart + span * (Double(completed + 1) / Double(total)) - 0.025
            : 0.96
        activeStepRangeStart = reached
        activeStepRangeEnd = min(0.96, nextCeiling + 0.025)
        activeStepStartedAt = .now
        advanceProgress(to: reached, ceiling: max(reached + 0.02, nextCeiling))
    }

    private func updateSubProgress(_ fraction: Double) {
        guard isRunning, fraction.isFinite else { return }
        let clamped = min(max(fraction, 0), 1)
        let span = max(0, activeStepRangeEnd - activeStepRangeStart)
        let mapped = activeStepRangeStart + span * clamped * 0.94
        advanceProgress(to: mapped, ceiling: max(progressCeiling, min(0.96, activeStepRangeEnd - 0.01)))
    }

    private func completeExecution(
        with result: StudioExecutionResult,
        prompt: String,
        inputFiles: [IntentFile],
        runID: UUID
    ) async {
        stopProgressPulse()
        executionPhase = .completed
        executionProgress = 1.0
        progressCeiling = 1.0
        activeStepSymbol = "checkmark.circle.fill"
        activeStepStartedAt = nil
        statusMessage = result.actionLabel

        var enriched = result
        enriched.sourcePrompt = prompt
        if enriched.totalDurationSeconds == nil, let started = executionStartedAt {
            enriched.totalDurationSeconds = max(0.05, Date().timeIntervalSince(started))
        }
        if enriched.stepTrace.isEmpty && !liveStepTrace.isEmpty {
            enriched.stepTrace = liveStepTrace
        }
        if enriched.inputTotalBytes == nil, !inputFiles.isEmpty {
            let totalIn: Int64 = inputFiles.reduce(0) { sum, file in
                guard let url = file.fileURL else { return sum }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                guard let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) else {
                    return sum
                }
                return sum + Int64(bytes)
            }
            if totalIn > 0 {
                enriched.inputTotalBytes = totalIn
            }
        }

        // Brief 100% completion beat so the ring and bar visibly finish before morphing into the result card.
        try? await Task.sleep(for: .milliseconds(200))
        guard activeRunID == runID else { return }
        let prevActionLabel = recentTurnMemory.last?.actionLabel
        recordTurnMemory(prompt: prompt, result: enriched)
        recordRecentExecutedPrompt(prompt, actionLabel: enriched.actionLabel, previousActionLabel: prevActionLabel)
        resultHistory.append(enriched)
        if resultHistory.count > 5 {
            resultHistory.removeFirst(resultHistory.count - 5)
        }
        if !enriched.outputFiles.isEmpty {
            latestOutputFiles = enriched.outputFiles.map { out in
                let ext = out.url.pathExtension
                let type = UTType(filenameExtension: ext) ?? .item
                return IntentFile(fileURL: out.url, filename: out.filename, type: type)
            }
        }
        latestResult = enriched
        lastExecutedPrompt = prompt
        aiFollowUpPrompts = []
        aiLiveTypingCache.removeAll()
        aiLiveTypingSuggestions = []
        liveTypingQueryKey = ""
        liveExecutedSteps = []
        liveStepTrace = []
        livePlanSummary = nil
        liveReasoningWhisper = nil
        livePlannedSteps = []
        streamingTextOutput = ""
        executionStartedAt = nil
        statusMessage = nil
        isRunning = false

        // Asynchronously generate context-aware Apple Intelligence follow-up prompts
        followUpTask?.cancel()
        let completedID = enriched.id
        let completedResult = enriched
        if enriched.clarification == nil, StudioAgentRunner.isOnDeviceModelAvailable {
            let expectedFollowUpLang = Self.resolvedTypingNLLanguage(for: prompt)
            let attachedExtsSnapshot = attachedURLs.map(\.pathExtension).filter { !$0.isEmpty }
            followUpTask = Task { [weak self] in
                let suggested = await StudioAgentRunner.suggestFollowUpPrompts(
                    originalPrompt: prompt,
                    result: completedResult,
                    attachedExtensions: attachedExtsSnapshot
                )
                let filtered = self?.sanitizeAISuggestions(suggested, expectedLanguage: expectedFollowUpLang) ?? []
                guard !Task.isCancelled, let self, self.latestResult?.id == completedID, !filtered.isEmpty else {
                    return
                }
                self.lastFollowUpFingerprint = StudioCapabilityRegistry.capabilityFingerprint
                self.aiFollowUpPrompts = filtered
            }
        }

        syncSpotlightStudioFiles()

        // Donate to Siri / Spotlight so Apple Intelligence learns the user's Studio habits
        if enriched.clarification == nil {
            let donationIntent = RunStudioAgentIntent()
            donationIntent.inputFiles = inputFiles
            donationIntent.request = prompt
            Self.donate(donationIntent)
        }
    }

    /// Uses on-device Apple Intelligence (`FoundationModels`) to refine a brief draft in the
    /// command bar into a crisp, concrete multi-step Studio workflow tailored to attached files.
    func enhanceCurrentPrompt() {
        let draft = promptText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !draft.isEmpty, !isRunning, !isEnhancingPrompt, StudioAgentRunner.isOnDeviceModelAvailable else {
            return
        }
        enhancePromptTask?.cancel()
        isEnhancingPrompt = true
        let outputExtsRaw = latestResult?.outputFiles.map(\.fileExtension) ?? []
        let outputClassified = StudioCapabilityRegistry.classifyExtensions(outputExtsRaw)
        let count = max(attachedURLs.count, outputExtsRaw.count)
        let hasVid = hasVideos || outputClassified.hasVideos
        let hasImg = hasImages || outputClassified.hasImages
        let hasAud = hasAudio || outputClassified.hasAudio
        let hasPDF = hasPDFs || outputClassified.hasPDFs
        let hasZIP = hasZIPs || outputClassified.hasZIPs
        let hasTxt = hasTextDocuments || outputClassified.hasTextDocuments
        let attachedExts = Array(Set(
            (attachedURLs.map(\.pathExtension) + outputExtsRaw)
                .map { $0.lowercased() }
                .filter { !$0.isEmpty }
        )).sorted()
        let richMeta = attachedFileSignals.richContextSummary
        enhancePromptTask = Task { [weak self] in
            defer {
                if let self, !Task.isCancelled {
                    self.isEnhancingPrompt = false
                    self.enhancePromptTask = nil
                }
            }
            guard let enhanced = await StudioAgentRunner.enhancePrompt(
                draft: draft,
                fileCount: count,
                hasVideos: hasVid,
                hasImages: hasImg,
                hasAudio: hasAud,
                hasPDFs: hasPDF,
                hasZIPs: hasZIP,
                hasTextDocuments: hasTxt,
                attachedExtensions: attachedExts,
                richFileContext: richMeta.isEmpty ? nil : richMeta
            ), !Task.isCancelled, let self, !self.isRunning else {
                return
            }
            // Guard against overwriting if the user edited or cleared the draft while enhancing
            guard self.promptText.trimmingCharacters(in: .whitespacesAndNewlines) == draft else {
                return
            }
            self.promptText = enhanced
        }
    }

    private func recordTurnMemory(prompt: String, result: StudioExecutionResult) {
        let snippet = result.textOutput.map { text -> String in
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.count > 700 ? String(trimmed.prefix(700)) + "…" : trimmed
        }
        recentTurnMemory.append(
            StudioAgentTurnMemory(
                userPrompt: prompt,
                actionLabel: result.actionLabel,
                summary: result.summary,
                outputFilenames: result.outputFiles.map(\.filename),
                textSnippet: snippet
            )
        )
        if recentTurnMemory.count > 4 {
            recentTurnMemory.removeFirst(recentTurnMemory.count - 4)
        }
    }

    // MARK: - FoundationModels-Driven Suggestions

    var displayedSuggestions: [StudioSuggestionItem] {
        let query = activePromptQuery
        if !query.isEmpty {
            guard liveTypingQueryKey.hasPrefix("\(StudioCapabilityRegistry.capabilityFingerprint)|") else {
                return []
            }
            return aiLiveTypingSuggestions
        }
        // Result cards render their own adaptive follow-up pills; keep the area above the card uncluttered
        // until the user dismisses the result or begins typing a new command.
        if latestResult != nil {
            return []
        }
        guard lastInitialSuggestionsFingerprint == StudioCapabilityRegistry.capabilityFingerprint else {
            return []
        }

        // Pinned recipes render in their own Liquid Glass bar above this list; avoid duplicating them here.
        let pinnedSet = Set(pinnedPrompts.map { $0.lowercased() })
        var items: [StudioSuggestionItem] = []
        var seen = Set<String>()
        for item in aiInitialSuggestions {
            let key = item.prompt.lowercased()
            guard !pinnedSet.contains(key), seen.insert(key).inserted else { continue }
            items.append(item)
            if items.count >= 4 { return items }
        }
        return items
    }

    func resolvedHighlightTokens(for rawQuery: String) -> [String] {
        rawQuery
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isWhitespace)
            .map { String($0) }
            .filter { !$0.isEmpty }
    }

    func runSuggestion(_ item: StudioSuggestionItem) {
        promptText = item.prompt
        if canRun {
            runPrompt()
        }
    }

    func runFollowUpPrompt(_ prompt: String) {
        promptText = prompt
        if canRun {
            runPrompt(preferPreviousOutputs: !latestOutputFiles.isEmpty)
        }
    }

    func answerClarification(_ chosenOption: String) {
        let cleanChoice = chosenOption.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanChoice.isEmpty else { return }
        if let clarification = latestResult?.clarification,
           !clarification.originalPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            promptText = "\(clarification.originalPrompt) (\(cleanChoice))"
        } else {
            promptText = cleanChoice
        }
        if canRun {
            runPrompt()
        }
    }

    func contextualFollowUpPrompts(for result: StudioExecutionResult) -> [String] {
        guard result.clarification == nil,
              lastFollowUpFingerprint == StudioCapabilityRegistry.capabilityFingerprint else {
            return []
        }
        return aiFollowUpPrompts
    }

    func runPrompt(preferPreviousOutputs: Bool = false) {
        let trimmed = promptText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isRunning else { return }
        guard !attachedURLs.isEmpty || StudioAgentRunner.isOnDeviceModelAvailable else { return }

        let urls = attachedURLs
        let hasVid = hasVideos
        let hasImg = hasImages
        let hasAud = hasAudio
        let hasPDF = hasPDFs
        let hasTextDoc = hasTextDocuments

        liveSuggestionTask?.cancel()
        initialSuggestionTask?.cancel()
        followUpTask?.cancel()
        enhancePromptTask?.cancel()
        enhancePromptTask = nil
        isEnhancingPrompt = false
        isLoadingLiveTypingSuggestions = false
        isRefreshingSuggestions = false
        hasExecutedInSession = true
        showsSuggestions = false
        errorMessage = nil
        latestResult = nil
        liveExecutedSteps = []
        liveStepTrace = []
        livePlanSummary = nil
        liveReasoningWhisper = nil
        livePlannedSteps = []
        streamingTextOutput = ""
        let runID = UUID()
        activeRunID = runID
        executionStartedAt = .now
        activeStepStartedAt = .now
        executionPhase = .understanding
        executionProgress = 0.04
        progressCeiling = 0.14
        activeStepRangeStart = 0.24
        activeStepRangeEnd = 0.92
        activeStepSymbol = "sparkles"
        isRunning = true
        statusMessage = String(localized: "Understanding your request…")
        startProgressPulse(for: runID)

        runningTask = Task { [weak self] in
            guard let self else { return }
            do {
                let initialFiles = urls.map { url in
                    let ext = url.pathExtension
                    let type = UTType(filenameExtension: ext) ?? .item
                    return IntentFile(fileURL: url, filename: url.lastPathComponent, type: type)
                }

                // 1. Primary path: Autonomous FoundationModels Tool-Calling Agent (multi-step + multi-turn memory)
                let memorySnapshot = self.recentTurnMemory
                let previousOutputsSnapshot = self.latestOutputFiles
                let usePreviousOutputs = preferPreviousOutputs && !previousOutputsSnapshot.isEmpty
                let currentPaths = urls.map { $0.standardizedFileURL.path(percentEncoded: false) }
                let cachedRichContext: String? = (!usePreviousOutputs && currentPaths == self.probedFilePaths && !self.attachedFileSignals.richContextSummary.isEmpty)
                    ? self.attachedFileSignals.richContextSummary
                    : nil
                if let agentResult = try await StudioAgentRunner.run(
                    prompt: trimmed,
                    files: initialFiles,
                    hasVideos: hasVid,
                    hasImages: hasImg,
                    hasAudio: hasAud,
                    hasPDFs: hasPDF,
                    hasTextDocuments: hasTextDoc,
                    recentTurns: memorySnapshot,
                    previousOutputFiles: previousOutputsSnapshot,
                    usePreviousOutputsInitially: usePreviousOutputs,
                    precomputedRichFileContext: cachedRichContext,
                    onProgress: { [weak self] message in
                        Task { @MainActor [weak self] in
                            guard let self, self.activeRunID == runID else { return }
                            self.statusMessage = message
                        }
                    },
                    onPhaseChanged: { [weak self] phase in
                        Task { @MainActor [weak self] in
                            guard let self, self.activeRunID == runID else { return }
                            self.applyPhaseMilestone(phase)
                        }
                    },
                    onStepStarted: { [weak self] label, systemImage in
                        Task { @MainActor [weak self] in
                            guard let self, self.activeRunID == runID else { return }
                            self.beginActiveStep(label: label, systemImage: systemImage)
                        }
                    },
                    onSubProgress: { [weak self] fraction in
                        Task { @MainActor [weak self] in
                            guard let self, self.activeRunID == runID else { return }
                            self.updateSubProgress(fraction)
                        }
                    },
                    onStepCompleted: { [weak self] step in
                        Task { @MainActor [weak self] in
                            guard let self, self.activeRunID == runID else { return }
                            self.recordCompletedStepProgress(step: step)
                        }
                    },
                    onPlanReady: { [weak self] planLine in
                        Task { @MainActor [weak self] in
                            guard let self, self.activeRunID == runID else { return }
                            self.livePlanSummary = planLine
                            if self.liveStepTrace.isEmpty && self.executionPhase == .understanding {
                                self.advanceProgress(to: 0.16, ceiling: 0.23, phase: .planning)
                            }
                        }
                    },
                    onPlannedSteps: { [weak self] steps in
                        Task { @MainActor [weak self] in
                            guard let self, self.activeRunID == runID else { return }
                            self.livePlannedSteps = steps
                            if self.liveStepTrace.isEmpty && self.executionProgress < 0.24 {
                                self.advanceProgress(to: 0.18, ceiling: 0.24)
                            }
                        }
                    },
                    onStreamingText: { [weak self] partial in
                        Task { @MainActor [weak self] in
                            guard let self, self.activeRunID == runID else { return }
                            self.streamingTextOutput = partial
                            if self.executionPhase != .synthesizing {
                                self.applyPhaseMilestone(.synthesizing)
                            }
                            let streamFraction = min(0.95, Double(partial.count) / 900.0)
                            self.updateSubProgress(streamFraction)
                        }
                    },
                    onReasoningWhisper: { [weak self] whisper in
                        Task { @MainActor [weak self] in
                            guard let self, self.activeRunID == runID else { return }
                            self.liveReasoningWhisper = whisper
                        }
                    }
                ) {
                    try Task.checkCancellation()
                    guard self.activeRunID == runID else { return }
                    await self.completeExecution(with: agentResult, prompt: trimmed, inputFiles: initialFiles, runID: runID)
                    return
                }

                guard self.activeRunID == runID else { return }
                self.stopProgressPulse()
                self.errorMessage = String(localized: "Apple Intelligence could not produce a result for this request.")
                self.statusMessage = nil
                self.executionStartedAt = nil
                self.resetExecutionProgressState()
                self.isRunning = false
            } catch is CancellationError {
                guard self.activeRunID == runID else { return }
                self.stopProgressPulse()
                self.statusMessage = nil
                self.resetExecutionProgressState()
                self.isRunning = false
                self.showsSuggestions = !self.hasExecutedInSession
            } catch {
                guard self.activeRunID == runID else { return }
                self.stopProgressPulse()
                self.errorMessage = Self.formattedErrorMessage(for: error)
                self.statusMessage = nil
                self.resetExecutionProgressState()
                self.isRunning = false
            }
        }
    }

    private nonisolated static func formattedErrorMessage(for error: Error) -> String {
        if case let ConversionError.ffmpegFailed(_, detail) = error {
            let base = error.localizedDescription
            if base == String(localized: "FFmpeg conversion failed.") {
                let lastLine = detail
                    .split(whereSeparator: \.isNewline)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .last(where: { !$0.isEmpty })
                if let lastLine, !lastLine.isEmpty {
                    let clipped = lastLine.count > 180 ? String(lastLine.prefix(180)) + "…" : lastLine
                    return "\(base) (\(clipped))"
                }
            }
            return base
        }
        return error.localizedDescription
    }

}
