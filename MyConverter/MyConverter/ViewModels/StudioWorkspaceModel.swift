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
    var aiLiveTypingSuggestions: [StudioSuggestionItem] = []
    var liveTypingQueryKey: String = ""
    @ObservationIgnored private var aiLiveTypingCache: [String: [StudioSuggestionItem]] = [:]
    var aiFollowUpPrompts: [String] = []
    var attachedFileSignals: StudioAttachmentSignals = StudioAttachmentSignals()
    var suggestionRotationSeed: Int = 0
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
            let clean = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard clean.count >= 4, clean.count <= 96 else { return nil }
            guard Self.matchesLanguage(clean, expected: targetLang) else { return nil }
            guard seen.insert(clean.lowercased()).inserted else { return nil }
            return clean
        }
    }

    func cycleSuggestions() {
        let previousSuggestions = aiInitialSuggestions.map(\.prompt)
        suggestionRotationSeed &+= 1
        refreshFileSignalsAndSuggestions(avoiding: previousSuggestions)
    }

    /// Debounced on-device Apple Intelligence (`FoundationModels`) live completion while typing.
    func scheduleLiveTypingSuggestions() {
        liveSuggestionTask?.cancel()
        let query = activePromptQuery
        guard !isRunning, query.count >= 2, SmartPresetAssistant.availability == .available else {
            if query.count < 2 {
                aiLiveTypingSuggestions = []
                liveTypingQueryKey = ""
            }
            return
        }
        let normalizedKey = query.lowercased()
        if let cached = aiLiveTypingCache[normalizedKey], !cached.isEmpty {
            liveTypingQueryKey = normalizedKey
            aiLiveTypingSuggestions = cached
            return
        }
        if normalizedKey == liveTypingQueryKey && !aiLiveTypingSuggestions.isEmpty {
            return
        }
        let count = attachedURLs.count
        let hasVid = hasVideos
        let hasImg = hasImages
        let hasAud = hasAudio
        let hasPDF = hasPDFs
        let hasZIP = hasZIPs
        let hasTxt = hasTextDocuments
        let attachedExts = Array(Set(attachedURLs.map { $0.pathExtension.uppercased() }.filter { !$0.isEmpty })).sorted()
        let richMeta = attachedFileSignals.richContextSummary
        let recentSnapshot = recentExecutedPrompts
        let latestContext: String? = latestResult.map { res in
            let exts = Array(Set(res.outputFiles.map { $0.fileExtension.uppercased() }.filter { !$0.isEmpty })).sorted().joined(separator: ", ")
            return "\(res.actionLabel) (\(res.outputFiles.count) output file(s)\(exts.isEmpty ? "" : ": " + exts))"
        }
        let expectedTypingLang = Self.resolvedTypingNLLanguage(for: query)

        liveSuggestionTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(240))
            guard !Task.isCancelled, let self else { return }
            guard self.activePromptQuery.lowercased() == normalizedKey, !self.isRunning else { return }
            let generated = await StudioAgentRunner.suggestLiveCompletions(
                partialQuery: query,
                layoutCorrectedQuery: nil,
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
                typingFlowHint: nil,
                recentPrompts: recentSnapshot,
                onPartial: { [weak self] partialRaw in
                    Task { @MainActor [weak self] in
                        guard let self, self.activePromptQuery.lowercased() == normalizedKey, !self.isRunning else { return }
                        let filteredPartial = self.sanitizeAISuggestions(partialRaw, expectedLanguage: expectedTypingLang)
                        guard !filteredPartial.isEmpty else { return }
                        self.liveTypingQueryKey = normalizedKey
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
            self.aiLiveTypingCache[normalizedKey] = items
            self.liveTypingQueryKey = normalizedKey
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
            && (!attachedURLs.isEmpty || SmartPresetAssistant.availability == .available)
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

    // MARK: - File Management

    func addFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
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
        errorMessage = nil
        latestResult = nil
        latestOutputFiles.removeAll()
        aiLiveTypingCache.removeAll()
        aiLiveTypingSuggestions.removeAll()
        liveTypingQueryKey = ""
        suggestionRotationSeed &+= 1
        showsSuggestions = !hasExecutedInSession
        SmartPresetAssistant.prewarmIfAvailable()
        StudioAgentRunner.prewarmSession()
        refreshFileSignalsAndSuggestions()
        syncSpotlightStudioFiles()
    }

    func ensureInitialSuggestionsIfNeeded() {
        guard !isRunning, aiInitialSuggestions.isEmpty, initialSuggestionTask == nil else { return }
        refreshFileSignalsAndSuggestions()
    }

    func removeFile(_ url: URL) {
        let path = url.standardizedFileURL.path(percentEncoded: false)
        attachedURLs.removeAll { $0.standardizedFileURL.path(percentEncoded: false) == path }
        if let scoped = activeSecurityScopedURLs.removeValue(forKey: path) {
            scoped.stopAccessingSecurityScopedResource()
        }
        if attachedURLs.isEmpty {
            hasExecutedInSession = false
            attachedFileSignals = StudioAttachmentSignals()
            aiInitialSuggestions.removeAll()
        }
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

    func clearFiles(refreshSuggestions: Bool = true) {
        guard !isRunning else { return }
        signalProbeTask?.cancel()
        initialSuggestionTask?.cancel()
        liveSuggestionTask?.cancel()
        followUpTask?.cancel()
        stopProgressPulse()
        attachedURLs.removeAll()
        attachedFileSignals = StudioAttachmentSignals()
        for url in activeSecurityScopedURLs.values {
            url.stopAccessingSecurityScopedResource()
        }
        activeSecurityScopedURLs.removeAll()
        recentTurnMemory.removeAll()
        latestOutputFiles.removeAll()
        resultHistory.removeAll()
        aiInitialSuggestions.removeAll()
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
            let folders = ["StudioOutputs", "StudioSiriImports", "StudioSiriClipboard"]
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
    private func refreshFileSignalsAndSuggestions(avoiding extraAvoidPrompts: [String] = []) {
        signalProbeTask?.cancel()
        initialSuggestionTask?.cancel()
        liveSuggestionTask?.cancel()
        aiInitialSuggestions = []
        aiLiveTypingSuggestions = []
        aiLiveTypingCache.removeAll()
        liveTypingQueryKey = ""
        let combinedAvoidPrompts = extraAvoidPrompts + recentExecutedPrompts
        guard !attachedURLs.isEmpty else {
            attachedFileSignals = StudioAttachmentSignals()
            guard SmartPresetAssistant.availability == .available else { return }
            initialSuggestionTask = Task { [weak self] in
                defer {
                    if !Task.isCancelled {
                        self?.initialSuggestionTask = nil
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
            let probed = await StudioAttachmentSignalProber.probe(urls: urlsSnapshot)
            guard !Task.isCancelled, let self else { return }
            let currentPaths = self.attachedURLs.map { $0.standardizedFileURL.path(percentEncoded: false) }
            guard currentPaths == snapshotPaths else { return }
            self.attachedFileSignals = probed

            guard SmartPresetAssistant.availability == .available else { return }
            self.initialSuggestionTask?.cancel()
            self.initialSuggestionTask = Task { [weak self] in
                defer {
                    if !Task.isCancelled {
                        self?.initialSuggestionTask = nil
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
        clearFiles(refreshSuggestions: false)
        hasExecutedInSession = true
        addFiles(urls)
    }

    func selectResultFromHistory(_ result: StudioExecutionResult) {
        latestResult = result
        aiFollowUpPrompts = []
    }

    func dismissResult() {
        followUpTask?.cancel()
        latestResult = nil
        aiFollowUpPrompts = []
        errorMessage = nil
        livePlanSummary = nil
        liveReasoningWhisper = nil
        livePlannedSteps = []
        streamingTextOutput = ""
        suggestionRotationSeed &+= 1
        resetExecutionProgressState()
        showsSuggestions = !hasExecutedInSession
    }

    func cancelExecution() {
        activeRunID = UUID()
        runningTask?.cancel()
        runningTask = nil
        stopProgressPulse()
        isRunning = false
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
        if enriched.clarification == nil, SmartPresetAssistant.availability == .available {
            let expectedFollowUpLang = Self.resolvedTypingNLLanguage(for: prompt)
            followUpTask = Task { [weak self] in
                let suggested = await StudioAgentRunner.suggestFollowUpPrompts(
                    originalPrompt: prompt,
                    result: completedResult
                )
                let filtered = self?.sanitizeAISuggestions(suggested, expectedLanguage: expectedFollowUpLang) ?? []
                guard !Task.isCancelled, let self, self.latestResult?.id == completedID, !filtered.isEmpty else {
                    return
                }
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
        guard !draft.isEmpty, !isRunning, !isEnhancingPrompt, SmartPresetAssistant.availability == .available else {
            return
        }
        isEnhancingPrompt = true
        let count = attachedURLs.count
        let hasVid = hasVideos
        let hasImg = hasImages
        let hasAud = hasAudio
        let hasPDF = hasPDFs
        let hasZIP = hasZIPs
        let hasTxt = hasTextDocuments
        let richMeta = attachedFileSignals.richContextSummary
        Task { [weak self] in
            defer { self?.isEnhancingPrompt = false }
            if let enhanced = await StudioAgentRunner.enhancePrompt(
                draft: draft,
                fileCount: count,
                hasVideos: hasVid,
                hasImages: hasImg,
                hasAudio: hasAud,
                hasPDFs: hasPDF,
                hasZIPs: hasZIP,
                hasTextDocuments: hasTxt,
                richFileContext: richMeta.isEmpty ? nil : richMeta
            ), let self, !self.isRunning {
                self.promptText = enhanced
            }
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
            return aiLiveTypingSuggestions
        }
        if latestResult != nil && !promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return []
        }

        var items: [StudioSuggestionItem] = []
        var seen = Set<String>()
        func appendUnique(_ item: StudioSuggestionItem) {
            if seen.insert(item.prompt.lowercased()).inserted {
                items.append(item)
            }
        }

        if let result = latestResult {
            for (idx, text) in contextualFollowUpPrompts(for: result).prefix(3).enumerated() {
                appendUnique(StudioSuggestionItem(id: "followup-\(result.id.uuidString.prefix(5))-\(idx)", prompt: text, siriHint: text))
            }
        }
        if let pinned = pinnedPrompts.first {
            appendUnique(StudioSuggestionItem(id: "pin-\(pinned.hashValue)", prompt: pinned, siriHint: pinned))
        }
        for item in aiInitialSuggestions {
            appendUnique(item)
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
            runPrompt()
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
        result.clarification == nil ? aiFollowUpPrompts : []
    }

    func runPrompt() {
        let trimmed = promptText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isRunning else { return }
        guard !attachedURLs.isEmpty || SmartPresetAssistant.availability == .available else { return }

        let urls = attachedURLs
        let hasVid = hasVideos
        let hasImg = hasImages
        let hasAud = hasAudio
        let hasPDF = hasPDFs
        let hasTextDoc = hasTextDocuments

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

    // MARK: - Intent & Native Engine Execution Bridge

    nonisolated static func execute(
        action: StudioResolvedAction,
        files: [IntentFile],
        originalPrompt: String,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> StudioExecutionResult {
        if action.requiresInputFiles && files.isEmpty {
            throw StudioAdvancedEngineError.missingRequiredFile(String(localized: "at least one file"))
        }
        switch action {
        case let .removeBackground(cropToSubject):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let intent = RemoveImageBackgroundIntent()
            intent.inputFiles = targetFiles
            intent.cropToSubject = cropToSubject
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value ?? [])
            return StudioExecutionResult(
                summary: saved.isEmpty
                    ? String(localized: "Could not isolate a foreground subject in the provided image(s).")
                    : String(localized: "Removed background from \(saved.count) image(s) as transparent PNG."),
                actionLabel: String(localized: "Remove Background"),
                systemImage: "person.and.background.dotted",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .extractTextOCR(timestampSeconds):
            let ocrCandidates = files.filter { isImageFile($0) || isVideoFile($0) || isPDFFile($0) }
            let targetFiles = Array((ocrCandidates.isEmpty ? files : ocrCandidates).prefix(6))
            var sections: [String] = []
            for (index, file) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let extracted: String
                if isPDFFile(file) {
                    extracted = (try await StudioAdvancedEngines.extractPDFText(
                        file,
                        startPage: nil,
                        endPage: nil
                    )).trimmingCharacters(in: .whitespacesAndNewlines)
                } else {
                    let intent = ExtractTextFromMediaIntent()
                    intent.inputFile = file
                    intent.timestampSeconds = timestampSeconds
                    let result = try await intent.perform()
                    if file.filename == targetFiles.first?.filename {
                        donate(intent)
                    }
                    extracted = (result.value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if !extracted.isEmpty {
                    sections.append(targetFiles.count > 1 ? "=== \(file.filename) ===\n\(extracted)" : extracted)
                }
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            let text = sections.joined(separator: "\n\n")
            return StudioExecutionResult(
                summary: text.isEmpty
                    ? String(localized: "No readable text was found.")
                    : (targetFiles.count > 1
                        ? String(localized: "Extracted text from \(sections.count) of \(targetFiles.count) files using Vision OCR.")
                        : String(localized: "Extracted text using on-device Vision OCR.")),
                actionLabel: String(localized: "Vision OCR"),
                systemImage: "text.viewfinder",
                textOutput: text,
                outputFiles: [],
                completedAt: .now
            )

        case let .pickBestThumbnail(format):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let intent = ExtractBestVideoThumbnailIntent()
            intent.inputFile = videoFile
            intent.outputFormat = format
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value.map { [$0] } ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Selected the highest-scoring thumbnail using Vision Image Aesthetics."),
                actionLabel: String(localized: "AI Best Thumbnail"),
                systemImage: "photo.badge.checkmark",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .extractMultipleFrames(count, format):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let intent = ExtractMultipleVideoFramesIntent()
            intent.inputFile = videoFile
            intent.frameCount = max(2, min(count, 12))
            intent.outputFormat = format
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Extracted \(saved.count) evenly spaced frames."),
                actionLabel: String(localized: "Extract Frames"),
                systemImage: "rectangle.grid.2x2",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .smartCrop(aspectRatio, format):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let intent = SmartCropImageIntent()
            intent.inputFiles = targetFiles
            intent.aspectRatio = aspectRatio
            intent.outputFormat = format
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Smart-cropped \(saved.count) image(s) around the main subject."),
                actionLabel: String(localized: "Smart Crop"),
                systemImage: "crop",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .trimVideo(startSeconds, endSeconds):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let intent = TrimVideoClipIntent()
            intent.inputFile = videoFile
            intent.startSeconds = startSeconds
            intent.endSeconds = endSeconds
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value.map { [$0] } ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Trimmed video from \(String(format: "%.1fs", startSeconds)) to \(String(format: "%.1fs", endSeconds))."),
                actionLabel: String(localized: "Trim Video"),
                systemImage: "scissors",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .changeVideoSpeed(speed):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let intent = ChangeVideoSpeedIntent()
            intent.inputFile = videoFile
            intent.speed = speed
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value.map { [$0] } ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Adjusted playback speed to \(String(format: "%.2gx", speed.multiplier))."),
                actionLabel: String(localized: "Video Speed"),
                systemImage: "forward.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .mergeVideoClips:
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.count >= 2 ? videoFiles : files
            let intent = MergeVideoClipsIntent()
            intent.inputFiles = targetFiles
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value.map { [$0] } ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Merged \(targetFiles.count) video clips into a single MP4."),
                actionLabel: String(localized: "Merge Videos"),
                systemImage: "film.stack",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .muteVideo:
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? files : videoFiles
            let saved = try await StudioNativeMediaOperations.muteVideos(targetFiles, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Removed audio track from \(saved.count) video(s) without re-encoding."),
                actionLabel: String(localized: "Mute Video"),
                systemImage: "speaker.slash.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .muxVideoAndAudio:
            guard let videoFile = files.first(where: { isVideoFile($0) }),
                  let audioFile = files.first(where: { isAudioFile($0) }) else {
                throw StudioNativeError.missingVideoAndAudioPair
            }
            let saved = try await StudioNativeMediaOperations.muxVideo(videoFile, withAudio: audioFile)
            return StudioExecutionResult(
                summary: String(localized: "Replaced audio track on \(videoFile.filename) with \(audioFile.filename)."),
                actionLabel: String(localized: "Mux Video & Audio"),
                systemImage: "film.stack",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .applyImageFilter(style):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioNativeMediaOperations.applyImageFilter(style, to: targetFiles, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Applied \(style.displayLabel) filter to \(saved.count) image(s)."),
                actionLabel: style.displayLabel,
                systemImage: "camera.filters",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .rotateOrFlipImages(degrees, flipHorizontal):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioNativeMediaOperations.rotateOrFlipImages(
                targetFiles,
                clockwiseDegrees: degrees,
                flipHorizontal: flipHorizontal,
                onSubProgress: onSubProgress
            )
            let desc = flipHorizontal
                ? String(localized: "Flipped \(saved.count) image(s) horizontally.")
                : String(localized: "Rotated \(saved.count) image(s) by \(degrees)°.")
            return StudioExecutionResult(
                summary: desc,
                actionLabel: flipHorizontal ? String(localized: "Flip Image") : String(localized: "Rotate Image"),
                systemImage: flipHorizontal ? "arrow.left.and.right.righttriangle.left.righttriangle.right" : "rotate.right",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .resizeImages(resolution, format, quality):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let intent = ResizeAndOptimizeImagesIntent()
            intent.inputFiles = targetFiles
            intent.resolution = resolution
            intent.outputFormat = format
            intent.quality = quality
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Resized and optimized \(saved.count) image(s) to \(format.rawValue.uppercased())."),
                actionLabel: String(localized: "Resize & Optimize"),
                systemImage: "arrow.up.left.and.arrow.down.right",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .applyPreset(preset):
            let intent = ConvertFilesWithPresetIntent()
            intent.inputFiles = files
            intent.preset = preset
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Converted \(saved.count) file(s) using the selected preset."),
                actionLabel: String(localized: "Preset Convert"),
                systemImage: "slider.horizontal.3",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .transcribeSpeech(languageCode):
            let mediaCandidates = files.filter { isAudioFile($0) || isVideoFile($0) }
            let targetFiles = Array((mediaCandidates.isEmpty ? [files[0]] : mediaCandidates).prefix(4))
            var sections: [String] = []
            for (index, mediaFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let intent = TranscribeMediaIntent()
                intent.inputFile = mediaFile
                intent.languageCode = languageCode
                let result = try await intent.perform()
                if mediaFile.filename == targetFiles.first?.filename {
                    donate(intent)
                }
                let transcript = (result.value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !transcript.isEmpty {
                    sections.append(targetFiles.count > 1 ? "=== \(mediaFile.filename) ===\n\(transcript)" : transcript)
                }
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            let text = sections.joined(separator: "\n\n")
            return StudioExecutionResult(
                summary: text.isEmpty
                    ? String(localized: "No speech was detected.")
                    : (targetFiles.count > 1
                        ? String(localized: "Transcribed \(sections.count) media file(s) on-device using Apple SpeechAnalyzer.")
                        : String(localized: "Transcribed audio on-device using Apple SpeechAnalyzer.")),
                actionLabel: String(localized: "Speech Transcript"),
                systemImage: "waveform.badge.mic",
                textOutput: text,
                outputFiles: [],
                completedAt: .now
            )

        case let .generateSubtitlesSRT(languageCode):
            let mediaFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let intent = GenerateVideoSubtitlesIntent()
            intent.inputFile = mediaFile
            intent.languageCode = languageCode
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value.map { [$0] } ?? [])
            let previewText = saved.first.flatMap { try? String(contentsOf: $0.url, encoding: .utf8) }
            return StudioExecutionResult(
                summary: String(localized: "Generated timestamped SRT subtitles on-device."),
                actionLabel: String(localized: "SRT Subtitles"),
                systemImage: "captions.bubble",
                textOutput: previewText,
                outputFiles: saved,
                completedAt: .now
            )

        case let .combineImagesToPDF(documentName):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let intent = CombineImagesToPDFIntent()
            intent.inputFiles = targetFiles
            intent.documentName = documentName
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value.map { [$0] } ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Combined \(targetFiles.count) image(s) into a multi-page PDF."),
                actionLabel: String(localized: "Images to PDF"),
                systemImage: "doc.richtext",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .stripMetadata(format):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let intent = StripImageMetadataIntent()
            intent.inputFiles = targetFiles
            intent.outputFormat = format
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Removed GPS location and EXIF metadata from \(saved.count) image(s)."),
                actionLabel: String(localized: "Privacy Scrub"),
                systemImage: "hand.raised.shield",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .compressVideoToTargetSize(targetMB):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? files : videoFiles
            let intent = CompressVideoToTargetSizeIntent()
            intent.inputFiles = targetFiles
            intent.targetSizeMB = targetMB
            intent.outputFormat = .mp4
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value ?? [])
            let mbStr = targetMB.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(targetMB))" : String(format: "%.1f", targetMB)
            return StudioExecutionResult(
                summary: String(localized: "Compressed \(saved.count) video(s) to target under \(mbStr) MB."),
                actionLabel: String(localized: "Target-Size Compress"),
                systemImage: "arrow.down.right.and.arrow.up.left",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createGIF(resolution, fps, speed):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? files : videoFiles
            let intent = CreateGIFFromVideoIntent()
            intent.inputFiles = targetFiles
            intent.resolution = resolution
            intent.frameRate = fps
            intent.playbackSpeed = speed
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Created \(saved.count) animated GIF(s)."),
                actionLabel: String(localized: "Animated GIF"),
                systemImage: "sparkles.tv",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .remuxVideo(container):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? files : videoFiles
            let intent = RemuxVideoContainerIntent()
            intent.inputFiles = targetFiles
            intent.targetContainer = container
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Losslessly remuxed \(saved.count) video(s) to \(container.rawValue.uppercased())."),
                actionLabel: String(localized: "Lossless Remux"),
                systemImage: "bolt.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .extractAudio(format):
            let intent = ExtractAudioIntent()
            intent.inputFiles = files
            intent.outputFormat = format
            intent.audioBitRate = .auto
            intent.audioChannels = .auto
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Extracted \(saved.count) \(format.rawValue.uppercased()) audio file(s)."),
                actionLabel: String(localized: "Extract Audio"),
                systemImage: "waveform",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .compareFiles:
            if files.count >= 2 {
                let intent = CompareMediaFilesIntent()
                intent.firstFile = files[0]
                intent.secondFile = files[1]
                let result = try await intent.perform()
                donate(intent)
                let summary = result.value ?? ""
                return StudioExecutionResult(
                    summary: summary,
                    actionLabel: String(localized: "Media Comparison"),
                    systemImage: "arrow.left.arrow.right",
                    textOutput: summary,
                    outputFiles: [],
                    completedAt: .now
                )
            }
            let intent = InspectMediaBatchSummaryIntent()
            intent.inputFiles = files
            let result = try await intent.perform()
            donate(intent)
            let summary = result.value ?? ""
            return StudioExecutionResult(
                summary: summary,
                actionLabel: String(localized: "Media Inspection"),
                systemImage: "doc.text.magnifyingglass",
                textOutput: summary,
                outputFiles: [],
                completedAt: .now
            )

        case let .checkCompatibility(targetFormat):
            let intent = CheckFormatCompatibilityIntent()
            intent.inputFile = files[0]
            intent.targetFormat = targetFormat
            let result = try await intent.perform()
            donate(intent)
            let report = result.value ?? ""
            return StudioExecutionResult(
                summary: report,
                actionLabel: String(localized: "Format Compatibility"),
                systemImage: "checkmark.seal.fill",
                textOutput: report,
                outputFiles: [],
                completedAt: .now
            )

        case .inspectBatch:
            let intent = InspectMediaBatchSummaryIntent()
            intent.inputFiles = files
            let result = try await intent.perform()
            donate(intent)
            let summary = result.value ?? ""
            return StudioExecutionResult(
                summary: summary,
                actionLabel: String(localized: "Media Inspection"),
                systemImage: "doc.text.magnifyingglass",
                textOutput: summary,
                outputFiles: [],
                completedAt: .now
            )

        case let .convertMixedBatch(videoFormat, imageFormat, audioFormat):
            let intent = ConvertMixedMediaBatchIntent()
            intent.inputFiles = files
            intent.videoFormat = videoFormat
            intent.imageFormat = imageFormat
            intent.audioFormat = audioFormat
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Converted mixed batch (\(saved.count) output file(s))."),
                actionLabel: String(localized: "Mixed Batch Convert"),
                systemImage: "square.stack.3d.up.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .renderPDFToImages(format, startPage, endPage):
            let pdfFile = files.first(where: { isPDFFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.renderPDFToImages(
                pdfFile,
                format: format,
                startPage: startPage,
                endPage: endPage
            )
            return StudioExecutionResult(
                summary: String(localized: "Rendered \(saved.count) PDF page(s) as \(format.rawValue.uppercased()) images."),
                actionLabel: String(localized: "PDF to Images"),
                systemImage: "photo.on.rectangle.angled",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .mergePDFs:
            let pdfFiles = files.filter { isPDFFile($0) }
            let targetFiles = pdfFiles.count >= 2 ? pdfFiles : files
            let saved = try await StudioAdvancedEngines.mergePDFs(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Merged \(targetFiles.count) PDF documents into one PDF."),
                actionLabel: String(localized: "Merge PDFs"),
                systemImage: "doc.on.doc.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .extractPDFText(startPage, endPage):
            let pdfFiles = files.filter { isPDFFile($0) }
            let targetFiles = Array((pdfFiles.isEmpty ? [files[0]] : pdfFiles).prefix(6))
            var sections: [String] = []
            for (index, pdfFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let extracted = try await StudioAdvancedEngines.extractPDFText(
                    pdfFile,
                    startPage: startPage,
                    endPage: endPage
                ).trimmingCharacters(in: .whitespacesAndNewlines)
                if !extracted.isEmpty {
                    sections.append(targetFiles.count > 1 ? "=== \(pdfFile.filename) ===\n\(extracted)" : extracted)
                }
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            let text = sections.joined(separator: "\n\n")
            return StudioExecutionResult(
                summary: text.isEmpty
                    ? String(localized: "No readable text was found in this PDF.")
                    : (targetFiles.count > 1
                        ? String(localized: "Extracted text from \(sections.count) PDF document(s).")
                        : String(localized: "Extracted text from \(targetFiles[0].filename).")),
                actionLabel: String(localized: "PDF Text"),
                systemImage: "doc.text.magnifyingglass",
                textOutput: text,
                outputFiles: [],
                completedAt: .now
            )

        case .compressPDF:
            let pdfFiles = files.filter { isPDFFile($0) }
            let targetFiles = pdfFiles.isEmpty ? [files[0]] : pdfFiles
            var saved: [StudioOutputFile] = []
            for (index, pdfFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.compressPDF(pdfFile))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Compressed \(saved.count) PDF documents into smaller PDFs.")
                    : String(localized: "Compressed \(targetFiles[0].filename) into a smaller PDF."),
                actionLabel: String(localized: "Compress PDF"),
                systemImage: "arrow.down.right.and.arrow.up.left",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createImageCollage(format):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.count >= 2 ? imageFiles : files
            let saved = try await StudioAdvancedEngines.createImageCollage(targetFiles, format: format)
            return StudioExecutionResult(
                summary: String(localized: "Created a photo collage from \(targetFiles.count) image(s)."),
                actionLabel: String(localized: "Photo Collage"),
                systemImage: "rectangle.grid.2x2.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .watermarkImages(text):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.watermarkImages(targetFiles, text: text)
            return StudioExecutionResult(
                summary: String(localized: "Added watermark to \(saved.count) image(s)."),
                actionLabel: String(localized: "Watermark"),
                systemImage: "textformat",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createSlideshowVideo(secondsPerPhoto):
            let imageFiles = files.filter { isImageFile($0) }
            let audioFile = files.first(where: { isAudioFile($0) })
            let targetImages = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.createSlideshowVideo(
                imageFiles: targetImages,
                audioFile: audioFile,
                secondsPerPhoto: secondsPerPhoto
            )
            let desc = audioFile != nil
                ? String(localized: "Created a 1080p slideshow video from \(targetImages.count) photo(s) with soundtrack.")
                : String(localized: "Created a 1080p slideshow video from \(targetImages.count) photo(s).")
            return StudioExecutionResult(
                summary: desc,
                actionLabel: String(localized: "Photo Slideshow"),
                systemImage: "play.rectangle.on.rectangle.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .mergeAudioClips:
            let audioFiles = files.filter { isAudioFile($0) }
            let targetFiles = audioFiles.count >= 2 ? audioFiles : files
            let saved = try await StudioAdvancedEngines.mergeAudioClips(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Merged \(targetFiles.count) audio clips into one M4A."),
                actionLabel: String(localized: "Merge Audio"),
                systemImage: "waveform",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .trimAudio(startSeconds, endSeconds):
            let audioFile = files.first(where: { isAudioFile($0) }) ?? files[0]
            let trimmed = try await StudioAdvancedEngines.trimAudio(
                audioFile,
                startSeconds: startSeconds,
                endSeconds: endSeconds
            )
            return StudioExecutionResult(
                summary: String(localized: "Trimmed audio from \(String(format: "%.1fs", trimmed.start)) to \(String(format: "%.1fs", trimmed.end))."),
                actionLabel: String(localized: "Trim Audio"),
                systemImage: "scissors",
                textOutput: nil,
                outputFiles: [trimmed.output],
                completedAt: .now
            )

        case let .rotateVideo(degrees):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.rotateVideo(videoFile, clockwiseDegrees: degrees))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Rotated \(saved.count) videos by \(degrees)°.")
                    : String(localized: "Rotated \(targetFiles[0].filename) by \(degrees)°."),
                actionLabel: String(localized: "Rotate Video"),
                systemImage: "rotate.right",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .extractPDFPages(startPage, endPage, splitIndividually):
            let pdfFile = files.first(where: { isPDFFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.extractPDFPages(
                pdfFile,
                startPage: startPage,
                endPage: endPage,
                splitIndividually: splitIndividually
            )
            let label = splitIndividually ? String(localized: "Split PDF") : String(localized: "Extract PDF Pages")
            let desc = splitIndividually
                ? String(localized: "Split \(pdfFile.filename) into \(saved.count) separate PDF file(s).")
                : String(localized: "Extracted selected pages from \(pdfFile.filename).")
            return StudioExecutionResult(
                summary: desc,
                actionLabel: label,
                systemImage: "doc.on.doc",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createZIPArchive(archiveName):
            let saved = try await StudioAdvancedEngines.createZIPArchive(files, archiveName: archiveName)
            return StudioExecutionResult(
                summary: String(localized: "Bundled \(files.count) file(s) into \(saved.filename)."),
                actionLabel: String(localized: "ZIP Archive"),
                systemImage: "doc.zipper",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .padImagesToAspectRatio(aspectRatio, backgroundStyle):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.padImagesToAspectRatio(
                targetFiles,
                aspectRatio: aspectRatio,
                backgroundStyle: backgroundStyle
            )
            return StudioExecutionResult(
                summary: String(localized: "Fitted \(saved.count) image(s) to \(aspectRatio) with \(backgroundStyle) canvas."),
                actionLabel: String(localized: "Fit Canvas"),
                systemImage: "aspectratio",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .adjustAudioVolume(volumeMultiplier, fadeInSeconds, fadeOutSeconds):
            let audioFile = files.first(where: { isAudioFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.adjustAudioVolume(
                audioFile,
                volumeMultiplier: volumeMultiplier,
                fadeInSeconds: fadeInSeconds,
                fadeOutSeconds: fadeOutSeconds
            )
            return StudioExecutionResult(
                summary: String(localized: "Adjusted audio volume and fades for \(audioFile.filename)."),
                actionLabel: String(localized: "Audio Mix"),
                systemImage: "speaker.wave.3.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .blurFacesInImages(mosaic):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let res = try await StudioAdvancedEngines.blurFacesInImages(targetFiles, mosaic: mosaic)
            let styleLabel = mosaic ? String(localized: "Face Mosaic") : String(localized: "Face Blur")
            let summaryText = res.totalFacesDetected == 0
                ? String(localized: "No faces were detected in the provided image(s).")
                : String(localized: "Anonymized \(res.totalFacesDetected) face(s) across \(res.outputs.count) image(s).")
            return StudioExecutionResult(
                summary: summaryText,
                actionLabel: styleLabel,
                systemImage: "eye.slash.fill",
                textOutput: nil,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case .scanBarcodes:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let text = try await StudioAdvancedEngines.scanBarcodes(targetFiles)
            return StudioExecutionResult(
                summary: text.isEmpty
                    ? String(localized: "No QR codes or barcodes were detected.")
                    : String(localized: "Decoded QR / barcode content using Vision."),
                actionLabel: String(localized: "QR & Barcode Scan"),
                systemImage: "qrcode.viewfinder",
                textOutput: text,
                outputFiles: [],
                completedAt: .now
            )

        case let .generateQRCode(content):
            let saved = try StudioAdvancedEngines.generateQRCode(content: content)
            return StudioExecutionResult(
                summary: String(localized: "Generated a high-resolution QR code PNG."),
                actionLabel: String(localized: "QR Code"),
                systemImage: "qrcode",
                textOutput: content,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createVideoStoryboard(frameCount, format):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.createVideoStoryboard(
                videoFile,
                frameCount: frameCount,
                format: format
            )
            return StudioExecutionResult(
                summary: String(localized: "Created a \(frameCount)-frame storyboard grid from \(videoFile.filename)."),
                actionLabel: String(localized: "Video Storyboard"),
                systemImage: "rectangle.grid.3x2.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .captureVideoFrameAt(timestampSeconds, format):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let intent = ExtractVideoFrameIntent()
            intent.inputFile = videoFile
            intent.timestampSeconds = max(0, timestampSeconds)
            intent.outputFormat = format
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value.map { [$0] } ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Captured frame at \(String(format: "%.1fs", max(0, timestampSeconds))) as \(format.rawValue.uppercased())."),
                actionLabel: String(localized: "Capture Frame"),
                systemImage: "camera.viewfinder",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .modifyPDFPages(reverseOrder, removePageNumber):
            let pdfFile = files.first(where: { isPDFFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.modifyPDFPages(
                pdfFile,
                reverseOrder: reverseOrder,
                removePageNumber: removePageNumber
            )
            let label = reverseOrder ? String(localized: "Reverse PDF") : String(localized: "Edit PDF Pages")
            let desc = reverseOrder
                ? String(localized: "Reversed the page order of \(pdfFile.filename).")
                : String(localized: "Updated pages in \(pdfFile.filename).")
            return StudioExecutionResult(
                summary: desc,
                actionLabel: label,
                systemImage: "doc.badge.gearshape",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .readTextDocument(searchQuery, startLine, lineCount):
            let textFiles = files.filter { isTextDocumentFile($0) }
            let targetFiles = Array((textFiles.isEmpty ? [files[0]] : textFiles).prefix(6))
            var sections: [String] = []
            for (index, textFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let content = try StudioAdvancedEngines.readTextFileExcerpt(
                    textFile,
                    searchQuery: searchQuery,
                    startLine: startLine,
                    lineCount: lineCount
                ).trimmingCharacters(in: .whitespacesAndNewlines)
                if !content.isEmpty {
                    sections.append(targetFiles.count > 1 ? "=== \(textFile.filename) ===\n\(content)" : content)
                }
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            let text = sections.joined(separator: "\n\n")
            return StudioExecutionResult(
                summary: text.isEmpty
                    ? String(localized: "The selected text file is empty.")
                    : (targetFiles.count > 1
                        ? String(localized: "Read \(sections.count) text document(s) (\(text.count) characters).")
                        : String(localized: "Read \(targetFiles[0].filename) (\(text.count) characters).")),
                actionLabel: String(localized: "Read Document"),
                systemImage: "doc.plaintext",
                textOutput: text,
                outputFiles: [],
                completedAt: .now
            )

        case let .extractColorPalette(colorCount):
            let imageFile = files.first(where: { isImageFile($0) }) ?? files[0]
            let res = try await StudioAdvancedEngines.extractColorPalette(imageFile, colorCount: colorCount)
            return StudioExecutionResult(
                summary: String(localized: "Extracted \(res.hexList.count) dominant colors from \(imageFile.filename)."),
                actionLabel: String(localized: "Color Palette"),
                systemImage: "paintpalette.fill",
                textOutput: res.hexList.joined(separator: "  "),
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .reframeVideo(aspectRatio, backgroundStyle):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.reframeVideo(
                    videoFile,
                    aspectRatio: aspectRatio,
                    backgroundStyle: backgroundStyle
                ))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Reframed \(saved.count) videos to \(aspectRatio) with \(backgroundStyle) background.")
                    : String(localized: "Reframed \(targetFiles[0].filename) to \(aspectRatio) with \(backgroundStyle) background."),
                actionLabel: String(localized: "Reframe Video"),
                systemImage: "aspectratio.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .watermarkPDF(text):
            let pdfFiles = files.filter { isPDFFile($0) }
            let targetFiles = pdfFiles.isEmpty ? [files[0]] : pdfFiles
            var saved: [StudioOutputFile] = []
            for (index, pdfFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.watermarkPDF(pdfFile, text: text))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Stamped watermark across \(saved.count) PDF documents.")
                    : String(localized: "Stamped watermark across every page of \(targetFiles[0].filename)."),
                actionLabel: String(localized: "PDF Watermark"),
                systemImage: "doc.badge.gearshape",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createWaveformVideo(title):
            let audioFile = files.first(where: { isAudioFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.createWaveformPosterVideo(audioFile, title: title)
            return StudioExecutionResult(
                summary: String(localized: "Created a 1080p audio waveform video from \(audioFile.filename)."),
                actionLabel: String(localized: "Waveform Video"),
                systemImage: "waveform.circle.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .mixBackgroundMusic(musicVolume):
            guard let videoFile = files.first(where: { isVideoFile($0) }),
                  let audioFile = files.first(where: { isAudioFile($0) }) else {
                throw StudioNativeError.missingVideoAndAudioPair
            }
            let saved = try await StudioAdvancedEngines.mixBackgroundMusic(
                videoFile: videoFile,
                audioFile: audioFile,
                musicVolume: musicVolume
            )
            return StudioExecutionResult(
                summary: String(localized: "Mixed \(audioFile.filename) as background music onto \(videoFile.filename) while keeping original audio."),
                actionLabel: String(localized: "Mix BGM"),
                systemImage: "music.note.tv",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .replaceImageBackgroundColor(hexColor):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.replaceImageBackgroundColor(targetFiles, hexColor: hexColor)
            return StudioExecutionResult(
                summary: String(localized: "Replaced background with \(hexColor) on \(saved.count) image(s)."),
                actionLabel: String(localized: "Solid Background"),
                systemImage: "person.crop.square.filled.and.at.rectangle",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .rotatePDFPages(degrees):
            let pdfFiles = files.filter { isPDFFile($0) }
            let targetFiles = pdfFiles.isEmpty ? [files[0]] : pdfFiles
            var saved: [StudioOutputFile] = []
            for (index, pdfFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.rotatePDFPages(pdfFile, clockwiseDegrees: degrees))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Rotated all pages of \(saved.count) PDF documents by \(degrees)°.")
                    : String(localized: "Rotated all pages of \(targetFiles[0].filename) by \(degrees)°."),
                actionLabel: String(localized: "Rotate PDF"),
                systemImage: "rotate.right",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createSideBySideComparison(format):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.count >= 2 ? imageFiles : files
            let saved = try await StudioAdvancedEngines.createSideBySideComparison(targetFiles, format: format)
            return StudioExecutionResult(
                summary: String(localized: "Created a before/after side-by-side comparison image."),
                actionLabel: String(localized: "Side-by-Side Compare"),
                systemImage: "rectangle.split.2x1.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createGradientPoster(title, subtitle, aspectRatio, theme):
            let saved = try StudioAdvancedEngines.createGradientPosterImage(
                title: title,
                subtitle: subtitle,
                aspectRatio: aspectRatio,
                theme: theme
            )
            return StudioExecutionResult(
                summary: String(localized: "Created a \(aspectRatio) \(theme) poster card PNG."),
                actionLabel: String(localized: "Poster Card"),
                systemImage: "rectangle.portrait.on.rectangle.portrait.angled",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .loopVideo(repeatCount):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.loopVideo(videoFile, repeatCount: repeatCount)
            return StudioExecutionResult(
                summary: String(localized: "Looped \(videoFile.filename) \(max(2, min(repeatCount, 10)))× seamlessly."),
                actionLabel: String(localized: "Loop Video"),
                systemImage: "repeat",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .classifyImages:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let description = try await StudioAdvancedEngines.classifyImages(targetFiles)
            return StudioExecutionResult(
                summary: description.isEmpty
                    ? String(localized: "Could not classify objects in the provided image(s).")
                    : String(localized: "Analyzed visual scenes in \(targetFiles.count) image(s) using on-device Vision."),
                actionLabel: String(localized: "Vision Scene Analysis"),
                systemImage: "eye.fill",
                textOutput: description,
                outputFiles: [],
                completedAt: .now
            )

        case .createAppIconSet:
            let imageFile = files.first(where: { isImageFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.createAppIconSet(imageFile)
            return StudioExecutionResult(
                summary: String(localized: "Generated multi-size App Icon & Favicon PNG set (1024px down to 16px) in \(saved.filename)."),
                actionLabel: String(localized: "App Icon Set"),
                systemImage: "app.badge.checkmark",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .addVideoTextOverlay(text, position):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.addVideoTextOverlay(
                videoFile,
                text: text,
                position: position
            )
            return StudioExecutionResult(
                summary: String(localized: "Added text overlay to \(videoFile.filename) at \(position)."),
                actionLabel: String(localized: "Video Text Overlay"),
                systemImage: "textformat.abc",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .stitchImagesVertically(format):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.count >= 2 ? imageFiles : files
            let saved = try await StudioAdvancedEngines.stitchImagesVertically(targetFiles, format: format)
            return StudioExecutionResult(
                summary: String(localized: "Stitched \(targetFiles.count) image(s) vertically into one long \(format.rawValue.uppercased())."),
                actionLabel: String(localized: "Vertical Stitch"),
                systemImage: "rectangle.split.1x2.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .encryptPDF(password):
            let pdfFiles = files.filter { isPDFFile($0) }
            let targetFiles = pdfFiles.isEmpty ? [files[0]] : pdfFiles
            var saved: [StudioOutputFile] = []
            for (index, pdfFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.encryptPDF(pdfFile, password: password))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Password-protected \(saved.count) PDF documents with AES-256 encryption.")
                    : String(localized: "Password-protected \(targetFiles[0].filename) with AES-256 encryption."),
                actionLabel: String(localized: "Lock PDF"),
                systemImage: "lock.doc.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createRingtoneM4R(startSeconds, durationSeconds):
            let mediaFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let res = try await StudioAdvancedEngines.createRingtoneM4R(
                mediaFile,
                startSeconds: startSeconds,
                durationSeconds: durationSeconds
            )
            return StudioExecutionResult(
                summary: String(localized: "Created a \(String(format: "%.1fs", res.duration)) iPhone ringtone (.m4r) starting at \(String(format: "%.1fs", res.start))."),
                actionLabel: String(localized: "iPhone Ringtone"),
                systemImage: "bell.and.waves.left.and.right.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createScreenshotMockup(theme):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.createScreenshotMockup(targetFiles, theme: theme)
            return StudioExecutionResult(
                summary: String(localized: "Framed \(saved.count) screenshot(s) in a \(theme) presentation mockup."),
                actionLabel: String(localized: "Mockup Frame"),
                systemImage: "macwindow.on.rectangle",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .batchRenameFiles(prefix, suffix, startNumber, lowercaseSlug):
            let saved = try await StudioAdvancedEngines.batchRenameFiles(
                files,
                prefix: prefix,
                suffix: suffix,
                startNumber: startNumber,
                lowercaseSlug: lowercaseSlug
            )
            return StudioExecutionResult(
                summary: String(localized: "Renamed \(saved.count) file(s) cleanly."),
                actionLabel: String(localized: "Batch Rename"),
                systemImage: "pencil.and.list.clipboard",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .decryptPDF(password):
            let pdfFiles = files.filter { isPDFFile($0) }
            let targetFiles = pdfFiles.isEmpty ? [files[0]] : pdfFiles
            var saved: [StudioOutputFile] = []
            for (index, pdfFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.decryptPDF(pdfFile, password: password))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Unlocked \(saved.count) PDF documents and saved unprotected copies.")
                    : String(localized: "Unlocked \(targetFiles[0].filename) and saved an unprotected PDF copy."),
                actionLabel: String(localized: "Unlock PDF"),
                systemImage: "lock.open.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .splitVideoIntoEqualClips(segmentCount):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.splitVideoIntoEqualClips(videoFile, segmentCount: segmentCount)
            return StudioExecutionResult(
                summary: String(localized: "Split \(videoFile.filename) into \(saved.count) equal-length MP4 clip(s)."),
                actionLabel: String(localized: "Split Video"),
                systemImage: "rectangle.split.3x1.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createImageContactSheetPDF(columns):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.createImageContactSheetPDF(targetFiles, columns: columns)
            return StudioExecutionResult(
                summary: String(localized: "Created a \(columns)×\(columns) multi-up photo contact-sheet PDF from \(targetFiles.count) image(s)."),
                actionLabel: String(localized: "Contact Sheet PDF"),
                systemImage: "square.grid.2x2.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .synthesizeSpeechAudio(text, languageCode):
            let saved = try await StudioAdvancedEngines.synthesizeSpeechAudio(
                text: text,
                languageCode: languageCode
            )
            return StudioExecutionResult(
                summary: String(localized: "Synthesized on-device spoken voiceover audio (\(saved.filename))."),
                actionLabel: String(localized: "Voiceover Audio"),
                systemImage: "waveform.and.person.filled",
                textOutput: text,
                outputFiles: [saved],
                completedAt: .now
            )

        case .computeFileChecksums:
            let report = try await StudioAdvancedEngines.computeFileChecksums(files)
            return StudioExecutionResult(
                summary: String(localized: "Computed SHA-256 checksums for \(files.count) file(s)."),
                actionLabel: String(localized: "SHA-256 Checksum"),
                systemImage: "number.square.fill",
                textOutput: report,
                outputFiles: [],
                completedAt: .now
            )

        case .inspectPhotoEXIF:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let report = try await StudioAdvancedEngines.inspectPhotoEXIFMetadata(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Inspected camera EXIF, exposure, and GPS details for \(targetFiles.count) photo(s)."),
                actionLabel: String(localized: "Photo EXIF Details"),
                systemImage: "camera.aperture",
                textOutput: report,
                outputFiles: [],
                completedAt: .now
            )

        case .inspectStreams:
            let report = try await StudioAdvancedEngines.inspectMediaStreams(files)
            return StudioExecutionResult(
                summary: String(localized: "Inspected exact FFmpeg stream indices, language tags, metadata, and chapters for \(files.count) file(s)."),
                actionLabel: String(localized: "Stream & Track Inspector"),
                systemImage: "list.bullet.indent",
                textOutput: report,
                outputFiles: [],
                completedAt: .now
            )

        case .compareVideoQualitySSIM:
            let report = try await StudioAdvancedEngines.compareVideoQualitySSIMPSNR(files)
            return StudioExecutionResult(
                summary: String(localized: "Measured objective FFmpeg SSIM and PSNR quality scores between 2 videos."),
                actionLabel: String(localized: "Quality Comparison (SSIM/PSNR)"),
                systemImage: "checkmark.seal.fill",
                textOutput: report,
                outputFiles: [],
                completedAt: .now
            )

        case .autoCropBlackBars:
            let saved = try await StudioAdvancedEngines.autoCropBlackBars(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Automatically detected and cropped black letterbox/pillarbox bars from \(saved.count) video(s)."),
                actionLabel: String(localized: "Auto-Crop Black Bars"),
                systemImage: "crop",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .losslessSegmentSplit(segmentSeconds):
            let saved = try await StudioAdvancedEngines.losslessSegmentSplit(files, segmentSeconds: segmentSeconds, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Losslessly split into \(saved.count) keyframe-aligned \(segmentSeconds)s segment(s) without re-encoding."),
                actionLabel: String(localized: "Lossless Segment Split"),
                systemImage: "scissors",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createPrivacySafeImages(mosaicFaces):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let res = try await StudioAdvancedEngines.createPrivacySafeImages(targetFiles, mosaicFaces: mosaicFaces)
            return StudioExecutionResult(
                summary: String(localized: "Protected \(res.outputs.count) photo(s): anonymized \(res.facesDetected) face(s), redacted \(res.redactedTextRegions) sensitive text region(s), and scrubbed all GPS/EXIF metadata."),
                actionLabel: String(localized: "Privacy Shield"),
                systemImage: "hand.raised.shield.fill",
                textOutput: nil,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case .proAutoEnhanceImages:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let res = try await StudioAdvancedEngines.proAutoEnhanceImages(targetFiles)
            let desc = res.leveledCount > 0
                ? String(localized: "Auto-leveled \(res.leveledCount) photo(s) and enhanced exposure, color, and clarity on GPU.")
                : String(localized: "Enhanced exposure, white balance, and clarity on GPU for \(res.outputs.count) photo(s).")
            return StudioExecutionResult(
                summary: desc,
                actionLabel: String(localized: "Pro Auto-Enhance"),
                systemImage: "wand.and.stars",
                textOutput: nil,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case .enhanceVoiceClarity:
            let target = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let res = try await StudioAdvancedEngines.enhanceVoiceClarity(target)
            return StudioExecutionResult(
                summary: String(localized: "Enhanced spoken voice clarity and normalized loudness (\(String(format: "%+.1f dB", res.appliedGainDB)))."),
                actionLabel: String(localized: "Voice Clarity"),
                systemImage: "waveform.badge.mic",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .trimImageMargins:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let res = try await StudioAdvancedEngines.trimWhitespaceMargins(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Auto-trimmed uniform outer margins on \(res.trimmedCount) of \(res.outputs.count) image(s)."),
                actionLabel: String(localized: "Auto-Trim Margins"),
                systemImage: "crop",
                textOutput: nil,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case .analyzePhotoQuality:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let report = try await StudioAdvancedEngines.analyzePhotoQualityWithVision(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Evaluated \(targetFiles.count) photo(s) with Apple Vision Aesthetics & Horizon analysis."),
                actionLabel: String(localized: "Vision Quality Report"),
                systemImage: "sparkles.rectangle.stack",
                textOutput: report,
                outputFiles: [],
                completedAt: .now
            )

        case .separateImageSubjects:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let res = try await StudioAdvancedEngines.separateForegroundSubjects(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Separated \(res.subjectCount) foreground subject(s) into \(res.outputs.count) transparent PNG file(s) with Vision."),
                actionLabel: String(localized: "Separate Subjects"),
                systemImage: "square.on.square.dashed",
                textOutput: nil,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case .analyzeAudioSpectrum:
            let resolved = preferredAudioOrVideoFiles(files)
            let report = try await StudioAdvancedEngines.analyzeAudioLoudnessAndSpectrum(resolved)
            return StudioExecutionResult(
                summary: String(localized: "Analyzed LUFS loudness, True Peak, and 3-band vDSP FFT spectrum for \(resolved.count) file(s)."),
                actionLabel: String(localized: "Audio Loudness & Spectrum"),
                systemImage: "waveform.path.ecg",
                textOutput: report,
                outputFiles: [],
                completedAt: .now
            )

        case .convertDocumentToMarkdown:
            let targetFiles = files.filter { isImageFile($0) || isPDFFile($0) }
            let resolved = targetFiles.isEmpty ? files : targetFiles
            let res = try await StudioModernAppleEngines.convertDocumentToMarkdown(resolved)
            var detailParts: [String] = []
            if res.tableCount > 0 { detailParts.append(String(localized: "\(res.tableCount) table(s)")) }
            if res.listCount > 0 { detailParts.append(String(localized: "\(res.listCount) list(s)")) }
            let extra = detailParts.isEmpty ? "" : " (\(detailParts.joined(separator: ", ")))"
            return StudioExecutionResult(
                summary: String(localized: "Reconstructed structured Markdown document using Vision Document Recognition\(extra)."),
                actionLabel: String(localized: "Structured Document → Markdown"),
                systemImage: "doc.richtext",
                textOutput: res.markdown,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .translateFileWithAppleTranslation(targetLanguage, bilingualSubtitles):
            let res = try await StudioModernAppleEngines.translateFileOnDevice(
                files,
                targetLanguageCode: targetLanguage,
                bilingualSubtitles: bilingualSubtitles,
                onSubProgress: onSubProgress
            )
            let engineLabel = res.usedAppleTranslation ? "Apple Translation" : "Apple Intelligence"
            let actionTitle = bilingualSubtitles
                ? String(localized: "Bilingual Subtitles (.srt)")
                : String(localized: "On-Device Translation")
            let summaryText = bilingualSubtitles
                ? String(localized: "Created dual-language subtitles (\(res.segmentCount) cues) on-device with \(engineLabel).")
                : String(localized: "Translated \(res.segmentCount) section(s) on-device with \(engineLabel).")
            return StudioExecutionResult(
                summary: summaryText,
                actionLabel: actionTitle,
                systemImage: "translate",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .generateImagePlaygroundArt(concept, style):
            let refImg = files.first { isImageFile($0) }
            let out = try await StudioModernAppleEngines.generateImagePlaygroundArt(
                prompt: concept,
                style: style,
                referenceImageFile: refImg
            )
            return StudioExecutionResult(
                summary: refImg != nil
                    ? String(localized: "Remixed photo with Apple Intelligence Image Playground.")
                    : String(localized: "Generated artwork on-device with Apple Intelligence Image Playground."),
                actionLabel: String(localized: "Image Playground"),
                systemImage: "wand.and.stars",
                textOutput: nil,
                outputFiles: [out],
                completedAt: .now
            )

        case .tagContentWithAppleIntelligence:
            let res = try await StudioModernAppleEngines.tagContentWithAppleIntelligence(files)
            return StudioExecutionResult(
                summary: String(localized: "Extracted \(res.topics.count) topic(s) and \(res.tags.count) tag(s) with Apple Intelligence Content Tagging."),
                actionLabel: String(localized: "Semantic Content Tagging"),
                systemImage: "tag.fill",
                textOutput: res.report,
                outputFiles: [],
                completedAt: .now
            )

        case .extractStructuredDocumentJSON:
            let res = try await StudioModernAppleEngines.extractStructuredDocumentJSON(files)
            return StudioExecutionResult(
                summary: String(localized: "Extracted \(res.fieldCount) structured field(s) into \(res.output.filename)."),
                actionLabel: String(localized: "Structured Data (JSON)"),
                systemImage: "curlybraces.square.fill",
                textOutput: res.report,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateMediaChaptersAndBrief:
            let res = try await StudioModernAppleEngines.generateMediaChaptersAndBrief(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Generated \(res.chapterCount) timestamped chapter(s) and brief in \(res.output.filename)."),
                actionLabel: String(localized: "Chapters & Brief"),
                systemImage: "list.bullet.rectangle.portrait.fill",
                textOutput: res.markdown,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .applyStudioPortraitBackdrop(style):
            let outputs = try await StudioModernAppleEngines.applyStudioPortraitBackdrop(files, style: style)
            return StudioExecutionResult(
                summary: String(localized: "Applied studio lighting backdrop to \(outputs.count) photo(s) using Vision Instance Mask."),
                actionLabel: String(localized: "Studio Lighting Backdrop"),
                systemImage: "light.max",
                textOutput: nil,
                outputFiles: outputs,
                completedAt: .now
            )

        case .compareDocumentsWithAI:
            let res = try await StudioModernAppleEngines.compareDocumentsWithAI(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Compared \(files.count) documents and found \(res.diffCount) key difference(s) in \(res.output.filename)."),
                actionLabel: String(localized: "AI Document Comparison"),
                systemImage: "doc.on.doc.fill",
                textOutput: res.markdown,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .applySelectiveColorPop:
            let outputs = try await StudioModernAppleEngines.applySelectiveColorPop(files)
            return StudioExecutionResult(
                summary: String(localized: "Kept foreground subject in color over a monochrome backdrop for \(outputs.count) photo(s)."),
                actionLabel: String(localized: "Selective Color Pop"),
                systemImage: "camera.filters",
                textOutput: nil,
                outputFiles: outputs,
                completedAt: .now
            )

        case .auditDocumentRisksAndActions:
            let res = try await StudioModernAppleEngines.auditDocumentRisksAndActions(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Audited document: \(res.riskCount) risk(s) and \(res.actionCount) action item(s) saved to \(res.output.filename)."),
                actionLabel: String(localized: "Document Risk Audit"),
                systemImage: "checklist.checked",
                textOutput: res.markdown,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateSocialCropPack:
            let outputs = try await StudioModernAppleEngines.generateSocialCropPack(files)
            return StudioExecutionResult(
                summary: String(localized: "Generated \(outputs.count) smart-framed social crop(s) (1:1, 4:5, 9:16, 16:9)."),
                actionLabel: String(localized: "Social Crop Pack"),
                systemImage: "aspectratio",
                textOutput: nil,
                outputFiles: outputs,
                completedAt: .now
            )

        case let .draftShareMessage(toneHint):
            let res = try await StudioModernAppleEngines.draftReplyOrShareMessage(files, toneHint: toneHint, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Drafted ready-to-send message: \(res.subject)"),
                actionLabel: String(localized: "AI Share Draft"),
                systemImage: "envelope.badge.fill",
                textOutput: res.markdown,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .enhanceCleanDocumentScan(monochrome):
            let res = try await StudioModernAppleEngines.enhanceCleanDocumentScan(files, monochrome: monochrome)
            return StudioExecutionResult(
                summary: String(localized: "Enhanced \(res.outputs.count) clean document scan(s) (\(res.rectifiedCount) perspective-rectified)."),
                actionLabel: String(localized: "Clean Document Scan"),
                systemImage: "doc.viewfinder.fill",
                textOutput: nil,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case .extractCalendarEventFromContent:
            let res = try await StudioModernAppleEngines.extractCalendarEventFromContent(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: res.summary,
                actionLabel: String(localized: "Calendar Event"),
                systemImage: "calendar.badge.plus",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .generateSmartVideoThumbnailPack(count):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let outputs = try await StudioModernAppleEngines.generateSmartVideoThumbnailPack(videoFile, count: count, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Selected \(outputs.count) sharpest hero thumbnail(s) using Vision AI."),
                actionLabel: String(localized: "Smart Thumbnail Pack"),
                systemImage: "photo.stack.fill",
                textOutput: nil,
                outputFiles: outputs,
                completedAt: .now
            )

        case .generateInteractiveStudySheetHTML:
            let res = try await StudioModernAppleEngines.generateInteractiveStudySheetHTML(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Built interactive study guide '\(res.title)' with \(res.cardCount) flashcards and \(res.quizCount) quiz questions."),
                actionLabel: String(localized: "Interactive Study Guide"),
                systemImage: "graduationcap.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .applyCinematicDepthFocus(blurRadius):
            let outputs = try await StudioModernAppleEngines.applyCinematicDepthFocus(files, blurRadius: blurRadius)
            return StudioExecutionResult(
                summary: String(localized: "Applied cinematic depth bokeh to \(outputs.count) photo(s)."),
                actionLabel: String(localized: "Cinematic Depth Focus"),
                systemImage: "camera.aperture",
                textOutput: nil,
                outputFiles: outputs,
                completedAt: .now
            )

        case let .generateDepthCoverPoster(headline, subtitle):
            let outputs = try await StudioModernAppleEngines.generateDepthCoverPoster(
                files,
                customHeadline: headline,
                customSubtitle: subtitle,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Created \(outputs.count) depth-layered editorial cover poster(s)."),
                actionLabel: String(localized: "Depth-Layered Cover Poster"),
                systemImage: "magazine.fill",
                textOutput: nil,
                outputFiles: outputs,
                completedAt: .now
            )

        case .generateInteractiveBriefingHTML:
            let res = try await StudioModernAppleEngines.generateInteractiveBriefingHTML(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Created interactive briefing '\(res.title)' with \(res.metricCount) KPIs and \(res.actionCount) action items."),
                actionLabel: String(localized: "Interactive Executive Briefing"),
                systemImage: "safari.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .generateProductStudioPackshot(style):
            let outputs = try await StudioModernAppleEngines.generateProductStudioPackshot(
                files,
                style: style,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Rendered \(outputs.count) product studio packshot(s) with grounded shadow."),
                actionLabel: String(localized: "Product Studio Packshot"),
                systemImage: "shippingbox.fill",
                textOutput: nil,
                outputFiles: outputs,
                completedAt: .now
            )

        case .extractExpenseLedgerCSV:
            let res = try await StudioModernAppleEngines.extractExpenseLedgerCSV(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Extracted \(res.entryCount) receipt/invoice entry(s) into an expense ledger CSV."),
                actionLabel: String(localized: "Expense Ledger CSV"),
                systemImage: "tablecells.fill",
                textOutput: res.markdown,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .createAudiogramQuoteVideo:
            let res = try await StudioModernAppleEngines.createAudiogramQuoteVideo(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Rendered animated audiogram quote video '\(res.headline)'."),
                actionLabel: String(localized: "Audiogram Quote Video"),
                systemImage: "waveform.and.magnifyingglass",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateInteractiveDataDashboardHTML:
            let res = try await StudioModernAppleEngines.generateInteractiveDataDashboardHTML(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Built interactive data dashboard '\(res.title)' (\(res.rowCount) rows · \(res.colCount) cols)."),
                actionLabel: String(localized: "Interactive Data Dashboard"),
                systemImage: "chart.bar.xaxis",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateTravelPhotoJournalHTML:
            let res = try await StudioModernAppleEngines.generateTravelPhotoJournalHTML(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Built travel photo journal '\(res.title)' (\(res.photoCount) photos · \(res.gpsStopCount) GPS stops)."),
                actionLabel: String(localized: "Travel Photo Journal"),
                systemImage: "map.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateBrandColorSystemHTML:
            let res = try await StudioModernAppleEngines.generateBrandColorSystemHTML(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Built brand color system '\(res.paletteName)' (\(res.hexCodes.joined(separator: " · ")))."),
                actionLabel: String(localized: "Brand Color System"),
                systemImage: "paintpalette.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateInteractivePodcastShowNotesHTML:
            let res = try await StudioModernAppleEngines.generateInteractivePodcastShowNotesHTML(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Built interactive show notes '\(res.title)' (\(res.chapterCount) chapters)."),
                actionLabel: String(localized: "Podcast Show Notes"),
                systemImage: "mic.badge.waveform.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateInteractiveVideoStoryboardHTML:
            let res = try await StudioModernAppleEngines.generateInteractiveVideoStoryboardHTML(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Built interactive storyboard '\(res.title)' across \(res.sceneCount) scenes."),
                actionLabel: String(localized: "Vision Video Storyboard"),
                systemImage: "film.stack.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateUIDesignAuditHTML:
            let res = try await StudioModernAppleEngines.generateUIDesignAuditHTML(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Audited '\(res.title)' (\(res.aaPassCount)/\(res.tokenCount) WCAG AA+ color tokens)."),
                actionLabel: String(localized: "UI Design Audit"),
                systemImage: "slider.horizontal.2.rectangle.and.arrow.trianglehead.2.clockwise.rotate.90",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .extractSoundEventHighlightClip(let targetSoundHint):
            let res = try await StudioModernAppleEngines.extractSoundEventHighlightClip(files, targetSoundHint: targetSoundHint, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Extracted peak '\(res.topEvent)' highlight clip starting at \(String(format: "%.1fs", res.startSeconds))."),
                actionLabel: String(localized: "Sound Event Highlight"),
                systemImage: "waveform.badge.magnifyingglass",
                textOutput: res.report,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateSpatialParallaxCardHTML:
            let res = try await StudioModernAppleEngines.generateSpatialParallaxCardHTML(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Created interactive 3D spatial depth card '\(res.title)'."),
                actionLabel: String(localized: "3D Spatial Photo Card"),
                systemImage: "cube.transparent.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateInteractiveKnowledgeGraphHTML:
            let res = try await StudioModernAppleEngines.generateInteractiveKnowledgeGraphHTML(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Mapped '\(res.title)' with \(res.nodeCount) concepts and \(res.edgeCount) links."),
                actionLabel: String(localized: "Interactive Knowledge Graph"),
                systemImage: "point.3.connected.trianglepath.dotted",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateSpokenAudioBriefing:
            let res = try await StudioModernAppleEngines.generateSpokenAudioBriefing(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Created playable AI audio briefing '\(res.title)'."),
                actionLabel: String(localized: "AI Audio Briefing"),
                systemImage: "headphones.circle.fill",
                textOutput: res.scriptMarkdown,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateSpatial3DUSDZ:
            let res = try await StudioNextGenAppleEngines.generateSpatial3DUSDZ(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Crafted interactive 3D AR spatial model '\(res.title)' (.usdz)."),
                actionLabel: String(localized: "3D AR Spatial Model"),
                systemImage: "arkit",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateTwoHostAIPodcast:
            let res = try await StudioNextGenAppleEngines.generateTwoHostAIPodcast(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Produced two-host AI podcast '\(res.title)' (\(res.turnCount) dialogue turns)."),
                actionLabel: String(localized: "Two-Host AI Podcast"),
                systemImage: "person.2.wave.2.fill",
                textOutput: res.transcriptMarkdown,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateGeospatialRouteGPX:
            let res = try await StudioNextGenAppleEngines.generateGeospatialRouteGPX(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Mapped '\(res.title)' across \(res.stopCount) GPS stop(s) (\(String(format: "%.1f", res.totalDistanceKM)) km)."),
                actionLabel: String(localized: "GPS Route Atlas"),
                systemImage: "map.fill",
                textOutput: res.summaryMarkdown,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateCodeArchitectureBlueprintHTML:
            let res = try await StudioNextGenAppleEngines.generateCodeArchitectureBlueprintHTML(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Mapped '\(res.title)' (\(res.symbolCount) symbols, \(res.importCount) imports)."),
                actionLabel: String(localized: "Code Architecture Blueprint"),
                systemImage: "cpu.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .vectorizeImageToSVG(colorLayers):
            let res = try await StudioUltraAppleEngines.vectorizeImageToSVG(files, colorLayers: colorLayers, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Vectorized '\(res.title)' into crisp scalable SVG (\(res.pathCount) Bézier paths across \(res.layerCount) color layers)."),
                actionLabel: String(localized: "Scalable SVG Vector"),
                systemImage: "scribble.variable",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .publishEBookEPUB:
            let res = try await StudioUltraAppleEngines.publishEBookEPUB(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Published Apple Books eBook '\(res.title)' (\(res.chapterCount) chapters · \(res.wordCount) words)."),
                actionLabel: String(localized: "Apple Books eBook"),
                systemImage: "book.closed.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .extractCinematicLUT:
            let res = try await StudioUltraAppleEngines.extractCinematicLUT(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Synthesized 17×17×17 3D film LUT '\(res.lookName)' (.cube)."),
                actionLabel: String(localized: "3D Film Color LUT"),
                systemImage: "cube.fill",
                textOutput: res.summaryMarkdown,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .applyColorLUT(intensity):
            let res = try await StudioUltraAppleEngines.applyColorLUT(files, intensity: intensity, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Graded photo with 3D color LUT '\(res.lookName)' on Metal GPU."),
                actionLabel: String(localized: "3D LUT Color Grade"),
                systemImage: "camera.filters",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .createBeatSyncedVisualizerVideo:
            let res = try await StudioUltraAppleEngines.createBeatSyncedVisualizerVideo(files, onSubProgress: onSubProgress)
            let bpmBadge = res.bpm > 0 ? " (\(res.bpm) BPM)" : ""
            return StudioExecutionResult(
                summary: String(localized: "Rendered 32-band Accelerate FFT visualizer '\(res.headline)'\(bpmBadge)."),
                actionLabel: String(localized: "Beat Spectrum Visualizer"),
                systemImage: "waveform.circle.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateInteractiveKanbanHTML:
            let res = try await StudioUltraAppleEngines.generateInteractiveKanbanHTML(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Created interactive Kanban board '\(res.title)' (\(res.cardCount) actionable cards)."),
                actionLabel: String(localized: "Interactive Kanban Board"),
                systemImage: "rectangle.split.3x1.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .transcribeAudioToMIDI:
            let res = try await StudioQuantumAppleEngines.transcribeAudioToMIDI(files, onSubProgress: onSubProgress)
            let chordLine = res.chords.isEmpty ? "" : "\nChords: \(res.chords.joined(separator: " → "))"
            return StudioExecutionResult(
                summary: String(localized: "Transcribed \(res.noteCount) MIDI notes in \(res.keyName) (~ \(res.bpm) BPM)."),
                actionLabel: String(localized: "Audio to MIDI Score"),
                systemImage: "pianokeys.inverse",
                textOutput: "Key: \(res.keyName) · Tempo: \(res.bpm) BPM · Notes: \(res.noteCount)\(chordLine)",
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .renderMIDIToAudio(timbre):
            let res = try await StudioQuantumAppleEngines.renderMIDIToAudio(files, timbre: timbre, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Synthesized studio audio (\(res.noteCount) notes, \(String(format: "%.1fs", res.durationSeconds)))."),
                actionLabel: String(localized: "MIDI Studio Audio"),
                systemImage: "music.note",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .separateAudioStems(mode):
            let res = try await StudioQuantumAppleEngines.separateAudioStems(files, mode: mode, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Separated \(res.modeLabel) via Accelerate vDSP STFT (\(res.outputs.count) stem track(s))."),
                actionLabel: String(localized: "Vocal & Instrumental Stems"),
                systemImage: "slider.vertical.3",
                textOutput: nil,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case let .renderSpatial3DAudio(preset):
            let res = try await StudioQuantumAppleEngines.renderSpatial3DAudio(files, preset: preset, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Rendered immersive '\(res.presetTitle)' HRTF binaural spatial audio (.m4a)."),
                actionLabel: String(localized: "Spatial 3D Audio"),
                systemImage: "airpodsmax",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createDepthParallaxVideo(motionStyle):
            let res = try await StudioQuantumAppleEngines.createDepthParallaxVideo(files, motionStyle: motionStyle, onSubProgress: onSubProgress)
            let label = res.isBeforeAfterWipe ? String(localized: "Before/After Wipe Video") : String(localized: "2.5D Depth-Parallax Video")
            let sum = res.isBeforeAfterWipe
                ? String(localized: "Rendered Vision-aligned Before & After liquid wipe reveal video (.mp4).")
                : String(localized: "Rendered 2.5D neural depth-parallax motion video (.mp4) with Vision subject separation.")
            return StudioExecutionResult(
                summary: sum,
                actionLabel: label,
                systemImage: res.isBeforeAfterWipe ? "rectangle.split.2x1.fill" : "cube.transparent.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateFontSpecimenStudio:
            let res = try await StudioQuantumAppleEngines.generateFontSpecimenStudio(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Built interactive CoreText Type Specimen for '\(res.familyName)' (\(res.glyphCount) glyphs)."),
                actionLabel: String(localized: "CoreText Type Specimen"),
                systemImage: "textformat",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .synthesizeMultiDocumentResearchMatrix:
            let res = try await StudioQuantumAppleEngines.synthesizeMultiDocumentResearchMatrix(files, userPrompt: originalPrompt, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Cross-checked \(res.documentCount) documents with \(res.findingCount) cited findings."),
                actionLabel: String(localized: "Cited Research Matrix"),
                systemImage: "doc.text.magnifyingglass",
                textOutput: res.summaryText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .generateHapticPatternAHAP(preset):
            guard let target = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files.first else {
                throw StudioPrismEngineError.unsupportedInput
            }
            let res = try await StudioPrismAppleEngines.generateHapticPatternAHAP(target, preset: preset, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Generated \(res.presetLabel) CoreHaptics pattern with \(res.transientCount) transient hits & \(res.continuousCount) bass swells (.ahap)."),
                actionLabel: String(localized: "CoreHaptics Pattern"),
                systemImage: "iphone.radiowaves.left.and.right",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .createDynamicAppearanceWallpaperHEIC:
            let res = try await StudioPrismAppleEngines.createDynamicAppearanceWallpaperHEIC(files, onSubProgress: onSubProgress)
            let summary = res.synthesizedDark
                ? String(localized: "Synthesized twilight Dark variant & packaged dynamic Light/Dark wallpaper (\(res.width)×\(res.height), .heic).")
                : String(localized: "Combined Light & Dark photos into a macOS Dynamic Appearance Wallpaper (\(res.width)×\(res.height), .heic).")
            return StudioExecutionResult(
                summary: summary,
                actionLabel: String(localized: "Dynamic Wallpaper"),
                systemImage: "sun.horizon.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .analyzeBodyPoseBiomechanics(style):
            guard let target = files.first(where: { isImageFile($0) || isVideoFile($0) }) ?? files.first else {
                throw StudioPrismEngineError.unsupportedInput
            }
            let res = try await StudioPrismAppleEngines.analyzeBodyPoseBiomechanics(target, style: style, onSubProgress: onSubProgress)
            let s = res.summary
            var details: [String] = [
                String(localized: "\(s.jointCount) joints · \(s.symmetryScore)% symmetry")
            ]
            if let lk = s.leftKneeDeg { details.append("L-Knee \(lk)°") }
            if let rk = s.rightKneeDeg { details.append("R-Knee \(rk)°") }
            if let le = s.leftElbowDeg { details.append("L-Elbow \(le)°") }
            if let re = s.rightElbowDeg { details.append("R-Elbow \(re)°") }
            if let lean = s.torsoLeanDeg { details.append("Torso lean \(lean)°") }
            return StudioExecutionResult(
                summary: String(localized: "Rendered Vision AI biomechanical pose HUD (\(details.joined(separator: " · ")))."),
                actionLabel: String(localized: "Body Pose HUD"),
                systemImage: "figure.walk.motion",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createSyncedLyricVideo(aspect):
            let res = try await StudioPrismAppleEngines.createSyncedLyricVideo(files, aspect: aspect, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Rendered Liquid Glass synced lyric video with \(res.lineCount) timed verses (\(Int(res.durationSeconds.rounded()))s, .mp4)."),
                actionLabel: String(localized: "Synced Lyric Video"),
                systemImage: "quote.bubble.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .convertToLRCLyrics:
            guard let target = files.first else { throw StudioPrismEngineError.unsupportedInput }
            let res = try await StudioPrismAppleEngines.convertToLRCLyrics(target, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Exported \(res.lineCount) timestamped lyric lines to standard .lrc format."),
                actionLabel: String(localized: "Synced LRC Lyrics"),
                systemImage: "music.note.list",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .masterOrStyleAudio(preset, targetLUFS):
            guard let target = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files.first else {
                throw StudioPrismEngineError.unsupportedInput
            }
            let res = try await StudioPrismAppleEngines.masterOrStyleAudio(target, preset: preset, targetLUFS: targetLUFS, onSubProgress: onSubProgress)
            let m = res.metrics
            return StudioExecutionResult(
                summary: String(localized: "Processed '\(m.presetName)': \(String(format: "%.1f", m.inputLUFS)) → \(String(format: "%.1f", m.outputLUFS)) LUFS (peak \(String(format: "%.1f", m.truePeakDB)) dBTP)."),
                actionLabel: m.presetName,
                systemImage: "dial.high.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .exportSQLiteStudioReport(format, tableFilter):
            guard let target = files.first(where: {
                let e = URL(filePath: $0.filename).pathExtension.lowercased()
                return e == "sqlite" || e == "sqlite3" || e == "db"
            }) ?? files.first else { throw StudioPrismEngineError.unsupportedInput }
            let res = try await StudioPrismAppleEngines.exportSQLiteStudioReport(target, outputFormat: format, tableNameFilter: tableFilter, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Exported SQLite snapshot (\(res.tableCount) tables, \(res.totalRows) rows) as .\(format.lowercased())."),
                actionLabel: String(localized: "SQLite Explorer"),
                systemImage: "cylinder.split.1x2.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .extractColorSwatchASE(swatchCount):
            guard let target = files.first(where: { isImageFile($0) }) ?? files.first else {
                throw StudioPrismEngineError.unsupportedInput
            }
            let res = try await StudioPrismAppleEngines.extractColorSwatchASE(target, swatchCount: swatchCount, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Extracted \(res.swatches.count)-color Adobe Swatch palette '\(res.paletteTitle)' (.ase)."),
                actionLabel: String(localized: "Adobe Swatch Palette"),
                systemImage: "swatchpalette.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .developCameraRAW(preset, exposureEV, outputFormat):
            guard let target = files.first(where: { isImageFile($0) }) ?? files.first else {
                throw StudioAuroraEngineError.unsupportedInput
            }
            let res = try await StudioAuroraAppleEngines.developCameraRAW(
                target,
                preset: preset,
                exposureEV: exposureEV,
                outputFormat: outputFormat,
                onSubProgress: onSubProgress
            )
            let evNote = abs(res.appliedEV) > 0.01
                ? String(format: " (%@%.1f EV)", res.appliedEV > 0 ? "+" : "", res.appliedEV)
                : ""
            return StudioExecutionResult(
                summary: String(localized: "Developed \(res.cameraModel) RAW with \(res.presetLabel)\(evNote) · \(res.dimensions) Display P3."),
                actionLabel: String(localized: "Camera RAW Lab"),
                systemImage: "camera.filters",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createWalletPassPKPass(styleHint, titleHint, promptContext):
            let res = try await StudioAuroraAppleEngines.createWalletPassPKPass(
                files,
                styleHint: styleHint,
                titleHint: titleHint,
                promptContext: promptContext,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Apple Wallet Pass"),
                systemImage: "wallet.pass.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .generateMusicXMLScore(titleHint, transposeSemitones):
            let res = try await StudioAuroraAppleEngines.generateMusicXMLScore(
                files,
                titleHint: titleHint,
                transposeSemitones: transposeSemitones,
                onSubProgress: onSubProgress
            )
            let noteCount = res.score.notes.filter { !$0.isRest }.count
            return StudioExecutionResult(
                summary: String(localized: "Engraved '\(res.score.title)' (\(res.score.measureCount) measures, \(noteCount) notes, \(res.score.keyName), \(res.score.tempoBPM) BPM) as MusicXML 4.0."),
                actionLabel: String(localized: "MusicXML Sheet Score"),
                systemImage: "music.quarternote.3",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .generateAnkiFlashcardDeck(deckTitle, cardCount, promptTopic):
            let res = try await StudioAuroraAppleEngines.generateAnkiFlashcardDeck(
                files,
                deckTitle: deckTitle,
                cardCount: cardCount,
                promptTopic: promptTopic,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Compiled '\(res.deck.deckName)' with \(res.deck.cards.count) spaced-repetition flashcards (.apkg)."),
                actionLabel: String(localized: "Anki Flashcard Deck"),
                systemImage: "rectangle.stack.fill.badge.plus",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createComputationalLongExposure(mode, frameCount, stabilize):
            let res = try await StudioAuroraAppleEngines.createComputationalLongExposure(
                files,
                mode: mode,
                frameCount: frameCount,
                stabilize: stabilize,
                onSubProgress: onSubProgress
            )
            let spanStr = String(format: "%.1fs", res.simulatedSpanSeconds)
            return StudioExecutionResult(
                summary: String(localized: "Blended \(res.usedFrames) Vision-aligned frames (\(spanStr)) into \(res.modeLabel)."),
                actionLabel: res.modeLabel,
                systemImage: "camera.shutter.button.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .generateUnifiedDiffPatch(contextLines):
            let textFiles = files.filter { isTextDocumentFile($0) }
            let pair = textFiles.count >= 2 ? textFiles : files
            guard pair.count >= 2 else { throw StudioAuroraEngineError.diffRequiresTwoFiles }
            let res = try StudioAuroraAppleEngines.generateUnifiedDiffPatch(pair[0], pair[1], contextLines: contextLines)
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Unified Diff Patch"),
                systemImage: "arrow.left.arrow.right.square.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .convertOrAuditPlistOrCatalog(targetFormat):
            guard let target = files.first(where: {
                let e = URL(filePath: $0.filename).pathExtension.lowercased()
                return e == "plist" || e == "xcstrings" || e == "json"
            }) ?? files.first else {
                throw StudioAuroraEngineError.unsupportedInput
            }
            let res = try await StudioAuroraAppleEngines.convertOrAuditPlistOrCatalog(
                target,
                targetFormat: targetFormat,
                onSubProgress: onSubProgress
            )
            let isCat = URL(filePath: target.filename).pathExtension.lowercased() == "xcstrings"
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: isCat ? String(localized: "Localization Audit") : String(localized: "Property List Studio"),
                systemImage: isCat ? "globe.badge.chevron.backward" : "list.bullet.rectangle.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrConvertExcelXLSX(targetFormat, titleHint, promptTopic):
            let res = try await StudioNebulaAppleEngines.createOrConvertExcelXLSX(
                files,
                targetFormat: targetFormat,
                titleHint: titleHint,
                promptTopic: promptTopic,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Excel Workbook Studio"),
                systemImage: "tablecells.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrConvertWordDOCX(targetFormat, titleHint, promptTopic):
            let res = try await StudioNebulaAppleEngines.createOrConvertWordDOCX(
                files,
                targetFormat: targetFormat,
                titleHint: titleHint,
                promptTopic: promptTopic,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Word Document Studio"),
                systemImage: "doc.text.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .encryptOrDecryptVault(mode, passphrase, hint):
            let res = try await StudioNebulaAppleEngines.encryptOrDecryptVault(
                files,
                mode: mode,
                passphrase: passphrase,
                hint: hint,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: res.isEncrypted ? String(localized: "AES-256 Studio Vault") : String(localized: "Vault Unlocked"),
                systemImage: res.isEncrypted ? "lock.shield.fill" : "lock.open.fill",
                textOutput: res.detailText,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case let .applyOrInspectInvisibleImageSeal(mode, message, author):
            guard let target = files.first(where: { isImageFile($0) }) ?? files.first else {
                throw StudioNebulaEngineError.unsupportedInput
            }
            let res = try StudioNebulaAppleEngines.applyOrInspectInvisibleImageSeal(
                target,
                mode: mode,
                message: message,
                author: author,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Invisible Provenance Seal"),
                systemImage: "checkmark.seal.fill",
                textOutput: res.output == nil ? res.summaryText : nil,
                outputFiles: res.output.map { [$0] } ?? [],
                completedAt: .now
            )

        case let .inspectOrConvertCertificate(targetFormat):
            guard let target = files.first else { throw StudioNebulaEngineError.unsupportedInput }
            let res = try StudioNebulaAppleEngines.inspectOrConvertCertificate(
                target,
                targetFormat: targetFormat,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "X.509 Certificate Lab"),
                systemImage: "checkerboard.shield",
                textOutput: res.detailMarkdown,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .processOrCreateJupyterNotebook(targetFormat, promptTopic):
            let res = try await StudioNebulaAppleEngines.processOrCreateJupyterNotebook(
                files,
                targetFormat: targetFormat,
                promptTopic: promptTopic,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Jupyter Notebook Lab"),
                systemImage: "book.pages.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .processEmailEML(mode):
            guard let target = files.first else { throw StudioNebulaEngineError.unsupportedInput }
            let res = try await StudioNebulaAppleEngines.processEmailEML(
                target,
                mode: mode,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Email Archive Studio"),
                systemImage: "envelope.open.fill",
                textOutput: res.textOutput,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case let .analyzeAudioSpectrogram(colorMap, scale):
            guard let target = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files.first else {
                throw StudioNebulaEngineError.unsupportedInput
            }
            let res = try await StudioNebulaAppleEngines.analyzeAudioSpectrogram(
                target,
                colorMap: colorMap,
                scale: scale,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Forensic Spectrogram"),
                systemImage: "waveform.path.ecg.rectangle.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectComicCBZ(titleHint, isMangaRTL):
            let res = try await StudioNebulaAppleEngines.createOrInspectComicCBZ(
                files,
                titleHint: titleHint,
                isMangaRTL: isMangaRTL,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Comic Archive Studio"),
                systemImage: "books.vertical.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectMermaidDiagram(diagramType, promptTopic):
            let res = try await StudioNebulaAppleEngines.createOrInspectMermaidDiagram(
                files,
                diagramType: diagramType,
                promptTopic: promptTopic,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Mermaid Diagram Studio"),
                systemImage: "point.3.connected.trianglepath.dotted",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .convertStructuredConfig(targetFormat):
            guard let target = files.first else { throw StudioNebulaEngineError.unsupportedInput }
            let res = try StudioNebulaAppleEngines.convertStructuredConfig(
                target,
                targetFormat: targetFormat,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Config Transcoder"),
                systemImage: "curlybraces.square.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrConvertPresentationPPTX(targetFormat, theme, slideCount, titleHint, promptTopic):
            let res = try await StudioCelestiaAppleEngines.createOrConvertPresentationPPTX(
                files,
                targetFormat: targetFormat,
                theme: theme,
                slideCount: slideCount,
                titleHint: titleHint,
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "PowerPoint Studio"),
                systemImage: "rectangle.on.rectangle.angled",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .generateOrConvertChordPro(targetFormat, transposeSemitones, titleHint, promptTopic):
            let res = try await StudioCelestiaAppleEngines.generateOrConvertChordPro(
                files,
                targetFormat: targetFormat,
                transposeSemitones: transposeSemitones,
                titleHint: titleHint,
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "ChordPro Lead Sheet"),
                systemImage: "guitars.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrConvertMindMapOPML(targetFormat, titleHint, promptTopic):
            let res = try await StudioCelestiaAppleEngines.createOrConvertMindMapOPML(
                files,
                targetFormat: targetFormat,
                titleHint: titleHint,
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "OPML Mind Map"),
                systemImage: "circle.hexagongrid.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .extractOrConvertBibliography(targetFormat, citationStyle, promptTopic):
            let res = try await StudioCelestiaAppleEngines.extractOrConvertBibliography(
                files,
                targetFormat: targetFormat,
                citationStyle: citationStyle,
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Citation Studio"),
                systemImage: "text.book.closed.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .auditOrSanitizeHARTrace(mode):
            guard let target = files.first else { throw StudioCelestiaEngineError.harParseFailed }
            let res = try await StudioCelestiaAppleEngines.auditOrSanitizeHARTrace(target, mode: mode)
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "HAR Network Lab"),
                systemImage: "network",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .inspectOrConvertICCProfile(mode, targetProfileName):
            let res = try StudioCelestiaAppleEngines.inspectOrConvertICCProfile(
                files,
                mode: mode,
                targetProfileName: targetProfileName
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "ICC Gamut Lab"),
                systemImage: "scope",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .generateOrConvertLaTeX(targetFormat, titleHint, promptTopic):
            let res = try await StudioCelestiaAppleEngines.generateOrConvertLaTeX(
                files,
                targetFormat: targetFormat,
                titleHint: titleHint,
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "LaTeX Paper Studio"),
                systemImage: "function",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .buildOrParseRSSFeed(targetFormat, titleHint, authorHint, promptTopic):
            let res = try await StudioCelestiaAppleEngines.buildOrParseRSSFeed(
                files,
                targetFormat: targetFormat,
                titleHint: titleHint,
                authorHint: authorHint,
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "RSS Feed Studio"),
                systemImage: "dot.radiowaves.up.forward",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .sculptImageTo3DSTL(mode, widthMM, maxDepthMM, isolateSubject):
            guard let target = files.first else { throw StudioCelestiaEngineError.stlSculptFailed }
            let res = try await StudioCelestiaAppleEngines.sculptImageTo3DSTL(
                target,
                mode: mode,
                widthMM: widthMM,
                maxDepthMM: maxDepthMM,
                isolateSubject: isolateSubject
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "3D STL Sculptor"),
                systemImage: "cube.transparent.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrEnhanceSubtitles(mode, targetFormat, targetLanguage, shiftSeconds, promptTopic):
            let res = try await StudioSolsticeAppleEngines.createOrEnhanceSubtitles(
                files.compactMap(\.fileURL),
                mode: mode,
                targetFormat: targetFormat,
                targetLanguage: targetLanguage,
                shiftSeconds: shiftSeconds,
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Subtitle & SDH Studio"),
                systemImage: "captions.bubble.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrConvertExcalidrawDiagram(targetFormat, promptTopic):
            let res = try await StudioSolsticeAppleEngines.createOrConvertExcalidrawDiagram(
                files.compactMap(\.fileURL),
                targetFormat: targetFormat,
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Excalidraw Sketch"),
                systemImage: "scribble.variable",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectConfigSpec(mode, targetFormat, promptTopic):
            let res = try await StudioSolsticeAppleEngines.createOrInspectConfigSpec(
                files.compactMap(\.fileURL),
                mode: mode,
                targetFormat: targetFormat,
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: mode.lowercased() == "openapi"
                    ? String(localized: "OpenAPI 3.1 Studio")
                    : String(localized: "Config & Spec Lab"),
                systemImage: "slider.horizontal.below.square.filled.and.square",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .analyzeOrGenerateGCode(promptTopic):
            let res = try await StudioSolsticeAppleEngines.analyzeOrGenerateGCode(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "G-Code Toolpath Lab"),
                systemImage: "cube.transparent.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .extractOrGenerateDesignTokens(targetFormat, promptTopic):
            let res = try await StudioSolsticeAppleEngines.extractOrGenerateDesignTokens(
                files.compactMap(\.fileURL),
                targetFormat: targetFormat,
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Design Tokens Studio"),
                systemImage: "paintpalette.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrCustomizeLottieAnimation(preset, fps, primaryHex, promptTopic):
            let res = try await StudioZenithAppleEngines.createOrCustomizeLottieAnimation(
                files.compactMap(\.fileURL),
                preset: preset,
                fps: fps,
                primaryHex: primaryHex,
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Lottie Motion Studio"),
                systemImage: "sparkles.rectangle.stack.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .synthesizeOrInspectMaterialX(finishHint, promptTopic):
            let res = try await StudioZenithAppleEngines.synthesizeOrInspectMaterialX(
                files.compactMap(\.fileURL),
                finishHint: finishHint,
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "MaterialX PBR Studio"),
                systemImage: "circle.hexagongrid.circle.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectDXFBlueprint(targetFormat, promptTopic):
            let res = try await StudioZenithAppleEngines.createOrInspectDXFBlueprint(
                files.compactMap(\.fileURL),
                targetFormat: targetFormat,
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "CAD Blueprint Lab"),
                systemImage: "ruler.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .generateOrInspectGraphQLSchema(promptTopic):
            let res = try await StudioZenithAppleEngines.generateOrInspectGraphQLSchema(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "GraphQL Schema Studio"),
                systemImage: "point.3.filled.connected.trianglepath.dotted",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .generateOrInspectMetalShader(styleHint, promptTopic):
            let res = try await StudioZenithAppleEngines.generateOrInspectMetalShader(
                files.compactMap(\.fileURL),
                styleHint: styleHint,
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Metal Shader Studio"),
                systemImage: "wand.and.rays",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectMeshGradient(moodHint, promptTopic):
            let res = try await StudioLuminaAppleEngines.createOrInspectMeshGradient(
                files.compactMap(\.fileURL),
                moodHint: moodHint,
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Mesh Gradient Studio"),
                systemImage: "circle.grid.3x3.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectHTTPCollection(promptTopic):
            let res = try await StudioLuminaAppleEngines.createOrInspectHTTPCollection(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "HTTP Playground"),
                systemImage: "arrow.left.arrow.right.circle.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectRegexLab(promptTopic):
            let res = try await StudioLuminaAppleEngines.createOrInspectRegexLab(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Regex Pattern Lab"),
                systemImage: "text.magnifyingglass",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectCronSchedule(promptTopic):
            let res = try await StudioLuminaAppleEngines.createOrInspectCronSchedule(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Cron Schedule Lab"),
                systemImage: "clock.arrow.2.circlepath",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectProtobufSchema(promptTopic):
            let res = try await StudioLuminaAppleEngines.createOrInspectProtobufSchema(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Protobuf Schema Studio"),
                systemImage: "shippingbox.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectParallaxCard(promptTopic):
            let res = try await StudioAetherAppleEngines.createOrInspectParallaxCard(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "3D Parallax Card"),
                systemImage: "square.stack.3d.forward.dottedline.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectReceiptLedger(promptTopic):
            let res = try await StudioAetherAppleEngines.createOrInspectReceiptLedger(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Smart Receipt Splitter"),
                systemImage: "receipt.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectBeatGrid(promptTopic):
            let res = try await StudioAetherAppleEngines.createOrInspectBeatGrid(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Beat Grid Studio"),
                systemImage: "square.grid.4x3.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectSQLSchema(promptTopic):
            let res = try await StudioAetherAppleEngines.createOrInspectSQLSchema(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "SQL ER Schema Studio"),
                systemImage: "cylinder.split.1x2.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectContrastLab(promptTopic):
            let res = try await StudioAetherAppleEngines.createOrInspectContrastLab(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "WCAG Contrast Lab"),
                systemImage: "circle.lefthalf.filled",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectSoundscape(promptTopic):
            let res = try await StudioNovaAppleEngines.createOrInspectSoundscape(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Ambient Soundscape"),
                systemImage: "waveform.badge.magnifyingglass",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectAppIconKit(promptTopic):
            let res = try await StudioNovaAppleEngines.createOrInspectAppIconKit(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Liquid Glass Icon Kit"),
                systemImage: "app.badge.checkmark.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectTimeline(promptTopic):
            let res = try await StudioNovaAppleEngines.createOrInspectTimeline(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Interactive Timeline"),
                systemImage: "calendar.day.timeline.leading",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectClauseXRay(promptTopic):
            let res = try await StudioNovaAppleEngines.createOrInspectClauseXRay(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Clause Risk X-Ray"),
                systemImage: "doc.text.magnifyingglass",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectKineticPoster(promptTopic):
            let res = try await StudioNovaAppleEngines.createOrInspectKineticPoster(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Kinetic Motion Poster"),
                systemImage: "text.word.spacing",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectPhotoCoach(promptTopic):
            let res = try await StudioOrionAppleEngines.createOrInspectPhotoCoach(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Photo Composition Coach"),
                systemImage: "camera.viewfinder",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectVocalIQ(promptTopic):
            let res = try await StudioOrionAppleEngines.createOrInspectVocalIQ(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Vocal IQ Mastering"),
                systemImage: "slider.vertical.3",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectStyleLab(promptTopic):
            let res = try await StudioOrionAppleEngines.createOrInspectStyleLab(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Writing Style Lab"),
                systemImage: "text.quote",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectDecisionMatrix(promptTopic):
            let res = try await StudioOrionAppleEngines.createOrInspectDecisionMatrix(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Decision Matrix"),
                systemImage: "scale.3d",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectActionHub(promptTopic):
            let res = try await StudioOrionAppleEngines.createOrInspectActionHub(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Meeting Action Hub"),
                systemImage: "checklist",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectBestShot(promptTopic):
            let res = try await StudioVegaAppleEngines.createOrInspectBestShot(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Best-Shot Curator"),
                systemImage: "crown.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectSoundRadar(promptTopic):
            let res = try await StudioVegaAppleEngines.createOrInspectSoundRadar(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Sound Event Radar"),
                systemImage: "waveform.badge.magnifyingglass",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectPrivacyShield(promptTopic):
            let res = try await StudioVegaAppleEngines.createOrInspectPrivacyShield(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Privacy Shield"),
                systemImage: "lock.shield.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectPaceDirector(promptTopic):
            let res = try await StudioVegaAppleEngines.createOrInspectPaceDirector(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Pace Director"),
                systemImage: "film.stack.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectSemanticAtlas(promptTopic):
            let res = try await StudioVegaAppleEngines.createOrInspectSemanticAtlas(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Semantic Atlas"),
                systemImage: "point.3.connected.trianglepath.dotted",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectCodeForge(promptTopic):
            let res = try await StudioSiriusAppleEngines.createOrInspectCodeForge(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Code Forge"),
                systemImage: "chevron.left.forwardslash.chevron.right",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectDataScope(promptTopic):
            let res = try await StudioSiriusAppleEngines.createOrInspectDataScope(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "DataScope"),
                systemImage: "tablecells.badge.ellipsis",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectFaceCast(promptTopic):
            let res = try await StudioSiriusAppleEngines.createOrInspectFaceCast(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Face Cast"),
                systemImage: "person.2.crop.square.stack.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectVideoHighlights(promptTopic):
            let res = try await StudioSiriusAppleEngines.createOrInspectVideoHighlights(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Highlight Reel"),
                systemImage: "sparkles.tv.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectAudioID(promptTopic):
            let res = try await StudioSiriusAppleEngines.createOrInspectAudioID(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Audio ID"),
                systemImage: "shazam.logo.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectTableForge(promptTopic):
            let res = try await StudioPolarisAppleEngines.createOrInspectTableForge(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Table Forge"),
                systemImage: "tablecells.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectSpeechDiarize(promptTopic):
            let res = try await StudioPolarisAppleEngines.createOrInspectSpeechDiarize(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Speech Diarize"),
                systemImage: "person.wave.2.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectRelightStudio(promptTopic):
            let res = try await StudioPolarisAppleEngines.createOrInspectRelightStudio(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Relight Studio"),
                systemImage: "sun.max.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectExifForensics(promptTopic):
            let res = try await StudioPolarisAppleEngines.createOrInspectExifForensics(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "EXIF Forensics"),
                systemImage: "camera.metering.matrix",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectSpatialSoundstage(promptTopic):
            let res = try await StudioPolarisAppleEngines.createOrInspectSpatialSoundstage(
                files.compactMap(\.fileURL),
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "3D Soundstage"),
                systemImage: "dot.radiowaves.left.and.right",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectMathLab(promptTopic):
            let res = try await StudioAltairAppleEngines.createOrInspectMathLab(
                urls: files.compactMap(\.fileURL),
                userPrompt: promptTopic ?? ""
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Math Lab"),
                systemImage: "function",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectSmartChapters(promptTopic):
            let res = try await StudioAltairAppleEngines.createOrInspectSmartChapters(
                urls: files.compactMap(\.fileURL),
                userPrompt: promptTopic ?? ""
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Smart Chapters"),
                systemImage: "list.bullet.rectangle.portrait.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectHarmonyLab(promptTopic):
            let res = try await StudioAltairAppleEngines.createOrInspectHarmonyLab(
                urls: files.compactMap(\.fileURL),
                userPrompt: promptTopic ?? ""
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Color Harmony"),
                systemImage: "paintpalette.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectFileXRay(promptTopic):
            let res = try await StudioAltairAppleEngines.createOrInspectFileXRay(
                urls: files.compactMap(\.fileURL),
                userPrompt: promptTopic ?? ""
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "File X-Ray"),
                systemImage: "waveform.path.ecg.rectangle.fill",
                textOutput: res.companionText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .smartAutoRenameFiles:
            let renamed = try await StudioAdvancedEngines.smartAutoRenameFiles(files)
            return StudioExecutionResult(
                summary: String(localized: "Smart-renamed \(renamed.count) file(s) using capture date and on-device Vision AI content."),
                actionLabel: String(localized: "Smart Auto-Rename"),
                systemImage: "text.badge.star",
                textOutput: nil,
                outputFiles: renamed,
                completedAt: .now
            )

        case let .extractAnimatedImageFrames(maxFrames):
            let imageFile = files.first(where: { isImageFile($0) }) ?? files[0]
            let res = try await StudioAdvancedEngines.extractAnimatedImageFrames(imageFile, maxFrames: maxFrames)
            return StudioExecutionResult(
                summary: String(localized: "Extracted \(res.outputs.count) PNG frame(s) from \(imageFile.filename) (\(res.totalFrames) total frames)."),
                actionLabel: String(localized: "Animated Frames"),
                systemImage: "photo.stack.fill",
                textOutput: nil,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case .redactSensitiveDocument:
            let textFiles = files.filter { isTextDocumentFile($0) }
            let targetFiles = textFiles.isEmpty ? files : textFiles
            let res = try await StudioAdvancedEngines.redactSensitiveTextInDocuments(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Redacted \(res.totalRedactions) sensitive item(s) across \(res.outputs.count) document(s)."),
                actionLabel: String(localized: "Document Privacy Redact"),
                systemImage: "hand.raised.shield.fill",
                textOutput: nil,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case .analyzeDocumentTextMetrics:
            let report = try await StudioAdvancedEngines.analyzeDocumentTextMetrics(files)
            return StudioExecutionResult(
                summary: String(localized: "Analyzed word count, reading time, named entities, and keywords with Apple NaturalLanguage."),
                actionLabel: String(localized: "Document Analytics"),
                systemImage: "text.magnifyingglass",
                textOutput: report,
                outputFiles: [],
                completedAt: .now
            )

        case let .stampPhotoDateOverlay(customDateText):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let stamped = try await StudioAdvancedEngines.stampPhotoDateOverlay(targetFiles, customDateText: customDateText)
            return StudioExecutionResult(
                summary: String(localized: "Stamped retro 35mm film date on \(stamped.count) photo(s)."),
                actionLabel: String(localized: "Film Date Stamp"),
                systemImage: "calendar.badge.clock",
                textOutput: nil,
                outputFiles: stamped,
                completedAt: .now
            )

        case .analyzeDocumentSentiment:
            let report = try await StudioAdvancedEngines.analyzeDocumentSentiment(files)
            return StudioExecutionResult(
                summary: String(localized: "Analyzed overall tone and paragraph sentiment with Apple NaturalLanguage."),
                actionLabel: String(localized: "Sentiment & Tone"),
                systemImage: "face.smiling",
                textOutput: report,
                outputFiles: [],
                completedAt: .now
            )

        case .addPDFPageNumbers:
            let pdfFiles = files.filter { isPDFFile($0) }
            let targetFiles = pdfFiles.isEmpty ? [files[0]] : pdfFiles
            var saved: [StudioOutputFile] = []
            for (index, pdfFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.addPDFPageNumbers(pdfFile))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Stamped page numbers across \(saved.count) PDF documents.")
                    : String(localized: "Stamped page numbers across every page of \(targetFiles[0].filename)."),
                actionLabel: String(localized: "PDF Page Numbers"),
                systemImage: "list.number",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .generateDataChart(title, labels, values, horizontal):
            let saved = try StudioAdvancedEngines.generateDataChartPNG(
                title: title,
                labels: labels,
                values: values,
                horizontal: horizontal
            )
            return StudioExecutionResult(
                summary: String(localized: "Generated high-resolution bar chart PNG (\(saved.filename))."),
                actionLabel: String(localized: "Data Chart"),
                systemImage: "chart.bar.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createCircularAvatar(size):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.createCircularAvatar(targetFiles, size: size)
            return StudioExecutionResult(
                summary: String(localized: "Created \(saved.count) circular transparent avatar PNG(s)."),
                actionLabel: String(localized: "Circular Avatar"),
                systemImage: "person.crop.circle.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .convertStructuredData(targetFormat):
            let dataFile = files.first(where: { isTextDocumentFile($0) }) ?? files[0]
            let saved = try StudioAdvancedEngines.convertStructuredData(dataFile, targetFormat: targetFormat)
            return StudioExecutionResult(
                summary: String(localized: "Converted \(dataFile.filename) cleanly to \(targetFormat.uppercased())."),
                actionLabel: String(localized: "Data Convert"),
                systemImage: "tablecells",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .analyzeStructuredData(groupByColumn, valueColumn):
            let dataFile = files.first(where: { isTextDocumentFile($0) }) ?? files[0]
            let report = try StudioAdvancedEngines.analyzeStructuredData(
                dataFile,
                groupByColumn: groupByColumn,
                valueColumn: valueColumn
            )
            return StudioExecutionResult(
                summary: String(localized: "Computed exact statistics for \(dataFile.filename)."),
                actionLabel: String(localized: "Data Analysis"),
                systemImage: "chart.bar.doc.horizontal",
                textOutput: report,
                outputFiles: [],
                completedAt: .now
            )

        case let .replaceTextInDocument(find, replaceWith, caseSensitive):
            let textFiles = files.filter { isTextDocumentFile($0) }
            let targetFiles = textFiles.isEmpty ? [files[0]] : textFiles
            var saved: [StudioOutputFile] = []
            var totalReplaced = 0
            for (index, textFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try StudioAdvancedEngines.replaceTextInDocument(
                    textFile,
                    find: find,
                    replaceWith: replaceWith,
                    caseSensitive: caseSensitive
                )
                saved.append(res.output)
                totalReplaced += res.replacementCount
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: String(localized: "Replaced \(totalReplaced) occurrence(s) across \(saved.count) file(s)."),
                actionLabel: String(localized: "Find & Replace"),
                systemImage: "magnifyingglass",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .shiftSubtitleTiming(offsetSeconds):
            let subFile = files.first(where: { isTextDocumentFile($0) }) ?? files[0]
            let res = try StudioAdvancedEngines.shiftSubtitleTimestamps(subFile, offsetSeconds: offsetSeconds)
            let sign = offsetSeconds >= 0 ? "+" : ""
            return StudioExecutionResult(
                summary: String(localized: "Shifted \(res.shiftedCueCount) subtitle cue(s) by \(sign)\(String(format: "%.2fs", offsetSeconds))."),
                actionLabel: String(localized: "Sync Subtitles"),
                systemImage: "captions.bubble",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createPolaroidFrame(caption):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.createPolaroidFrame(targetFiles, caption: caption)
            return StudioExecutionResult(
                summary: String(localized: "Framed \(saved.count) photo(s) as Polaroid print card(s)."),
                actionLabel: String(localized: "Polaroid Frame"),
                systemImage: "photo.artframe",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .convertImageToBase64DataURI:
            let imageFile = files.first(where: { isImageFile($0) }) ?? files[0]
            let uri = try StudioAdvancedEngines.convertImageToBase64DataURI(imageFile)
            return StudioExecutionResult(
                summary: String(localized: "Encoded \(imageFile.filename) as a Base64 Data URI (\(uri.count) chars)."),
                actionLabel: String(localized: "Base64 Data URI"),
                systemImage: "chevron.left.forwardslash.chevron.right",
                textOutput: uri,
                outputFiles: [],
                completedAt: .now
            )

        case let .changeAudioSpeed(speedMultiplier):
            let targetFiles = preferredAudioOrVideoFiles(files)
            var saved: [StudioOutputFile] = []
            var applied = speedMultiplier
            for (index, audioFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioAdvancedEngines.changeAudioSpeed(audioFile, speedMultiplier: speedMultiplier)
                saved.append(res.output)
                applied = res.appliedSpeed
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Adjusted playback speed to \(String(format: "%.2gx", applied)) for \(saved.count) audio files.")
                    : String(localized: "Adjusted audio playback speed to \(String(format: "%.2gx", applied))."),
                actionLabel: String(localized: "Audio Speed"),
                systemImage: "gauge.with.dots.needle.67percent",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .applyImageRoundedCorners(cornerRadiusPercent):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.applyImageRoundedCorners(
                targetFiles,
                cornerRadiusPercent: cornerRadiusPercent
            )
            return StudioExecutionResult(
                summary: String(localized: "Rounded corners on \(saved.count) image(s) as transparent PNG."),
                actionLabel: String(localized: "Rounded Corners"),
                systemImage: "square.on.square.dashed",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .applyVideoFilter(style):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.applyVideoFilter(videoFile, style: style))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Applied \(style.displayLabel) GPU video filter to \(saved.count) videos.")
                    : String(localized: "Applied \(style.displayLabel) GPU video filter to \(targetFiles[0].filename)."),
                actionLabel: String(localized: "Video \(style.displayLabel)"),
                systemImage: "camera.filters",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createAnimatedGIFFromImages(frameDelaySeconds):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.count >= 2 ? imageFiles : files
            let saved = try await StudioAdvancedEngines.createAnimatedGIFFromImages(
                targetFiles,
                frameDelaySeconds: frameDelaySeconds
            )
            return StudioExecutionResult(
                summary: String(localized: "Created an animated GIF from \(targetFiles.count) image(s)."),
                actionLabel: String(localized: "Images to GIF"),
                systemImage: "sparkles.tv",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .createSplitScreenVideo:
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.count >= 2 ? videoFiles : files
            let saved = try await StudioAdvancedEngines.createSplitScreenVideo(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Created a 1080p side-by-side split-screen comparison video."),
                actionLabel: String(localized: "Split-Screen Video"),
                systemImage: "rectangle.split.2x1.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createPictureInPictureVideo(corner):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.count >= 2 ? videoFiles : files
            let saved = try await StudioAdvancedEngines.createPictureInPictureVideo(targetFiles, corner: corner)
            return StudioExecutionResult(
                summary: String(localized: "Created a 1080p Picture-in-Picture video with overlay in \(corner)."),
                actionLabel: String(localized: "Picture-in-Picture"),
                systemImage: "pip.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .renderAudioWaveformPNG(title):
            let audioFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.renderAudioWaveformPNG(audioFile, title: title)
            return StudioExecutionResult(
                summary: String(localized: "Rendered a high-resolution audio waveform PNG from \(audioFile.filename)."),
                actionLabel: String(localized: "Waveform PNG"),
                systemImage: "waveform",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .extractZIPArchive:
            let zipFile = files.first(where: { $0.filename.lowercased().hasSuffix(".zip") }) ?? files[0]
            let saved = try await StudioAdvancedEngines.extractZIPArchive(zipFile)
            return StudioExecutionResult(
                summary: String(localized: "Extracted \(saved.count) file(s) from \(zipFile.filename)."),
                actionLabel: String(localized: "Extract ZIP"),
                systemImage: "doc.zipper",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .addVideoFadeInOut(fadeInSeconds, fadeOutSeconds):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.addVideoFadeInOut(
                    videoFile,
                    fadeInSeconds: fadeInSeconds,
                    fadeOutSeconds: fadeOutSeconds
                ))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Added smooth fade-in/out to \(saved.count) videos.")
                    : String(localized: "Added smooth fade-in (\(String(format: "%.1fs", fadeInSeconds))) and fade-out (\(String(format: "%.1fs", fadeOutSeconds))) to \(targetFiles[0].filename)."),
                actionLabel: String(localized: "Video Fade"),
                systemImage: "circle.lefthalf.filled",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createIntroTitleVideo(title, subtitle, aspectRatio, theme, durationSeconds):
            let audioFile = files.first(where: { isAudioFile($0) })
            let saved = try await StudioAdvancedEngines.createIntroTitleVideo(
                title: title,
                subtitle: subtitle,
                aspectRatio: aspectRatio,
                theme: theme,
                durationSeconds: durationSeconds,
                audioFile: audioFile
            )
            return StudioExecutionResult(
                summary: String(localized: "Created a \(String(format: "%.1fs", durationSeconds)) \(aspectRatio) intro title video (\(saved.filename))."),
                actionLabel: String(localized: "Intro Title Video"),
                systemImage: "sparkles.tv",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .mergeTextDocuments:
            let textFiles = files.filter { isTextDocumentFile($0) }
            let targetFiles = textFiles.isEmpty ? files : textFiles
            let res = try StudioAdvancedEngines.mergeTextDocuments(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Merged \(targetFiles.count) text document(s) into \(res.output.filename)."),
                actionLabel: String(localized: "Merge Text Docs"),
                systemImage: "doc.on.doc",
                textOutput: res.combinedText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .splitImageIntoGrid(columns, rows):
            let imageFile = files.first(where: { isImageFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.createImageGridSplit(imageFile, columns: columns, rows: rows)
            return StudioExecutionResult(
                summary: String(localized: "Split \(imageFile.filename) into \(saved.count) PNG grid tile(s) (\(columns)×\(rows))."),
                actionLabel: String(localized: "Grid Split"),
                systemImage: "square.grid.3x3",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .stripSubtitleTimestamps:
            let subFile = files.first(where: { isTextDocumentFile($0) }) ?? files[0]
            let res = try StudioAdvancedEngines.stripSubtitleTimestamps(subFile)
            return StudioExecutionResult(
                summary: String(localized: "Stripped timestamps from \(subFile.filename) and saved clean script (\(res.output.filename))."),
                actionLabel: String(localized: "Clean Script"),
                systemImage: "text.alignleft",
                textOutput: res.cleanText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .scanDocumentPerspective(enhanceContrast):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let res = try await StudioAdvancedEngines.scanAndDeskewDocuments(targetFiles, enhanceContrast: enhanceContrast)
            let desc = res.detectedCount > 0
                ? String(localized: "Deskewed and scanned \(res.detectedCount) document(s) using Vision.")
                : String(localized: "Enhanced \(res.outputs.count) image(s) for crisp document readability.")
            return StudioExecutionResult(
                summary: desc,
                actionLabel: String(localized: "Document Scan"),
                systemImage: "doc.viewfinder.fill",
                textOutput: nil,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case let .stitchImagesHorizontally(format):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.count >= 2 ? imageFiles : files
            let saved = try await StudioAdvancedEngines.stitchImagesHorizontally(targetFiles, format: format)
            return StudioExecutionResult(
                summary: String(localized: "Stitched \(targetFiles.count) image(s) horizontally into one \(format.rawValue.uppercased())."),
                actionLabel: String(localized: "Horizontal Stitch"),
                systemImage: "rectangle.split.2x1.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .generateBarcode(content, symbology):
            let saved = try StudioAdvancedEngines.generateBarcodePNG(content: content, symbology: symbology)
            return StudioExecutionResult(
                summary: String(localized: "Generated a high-resolution \(symbology.uppercased()) barcode PNG."),
                actionLabel: String(localized: "Barcode"),
                systemImage: "barcode",
                textOutput: content,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .cropVideoToAspectRatio(aspectRatio):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.cropVideoToAspectRatio(videoFile, aspectRatio: aspectRatio))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Center-cropped \(saved.count) videos to fill \(aspectRatio) with zero borders.")
                    : String(localized: "Center-cropped \(targetFiles[0].filename) to fill \(aspectRatio) with zero borders."),
                actionLabel: String(localized: "Crop Video"),
                systemImage: "crop",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .normalizeAudioLoudness:
            let targetFiles = preferredAudioOrVideoFiles(files)
            var saved: [StudioOutputFile] = []
            var lastGainDB: Double = 0
            for (index, audioFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioAdvancedEngines.normalizeAudioLoudness(audioFile)
                saved.append(res.output)
                lastGainDB = res.appliedGainDB
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            let sign = lastGainDB >= 0 ? "+" : ""
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Normalized audio loudness for \(saved.count) files.")
                    : String(localized: "Normalized audio loudness for \(targetFiles[0].filename) (\(sign)\(String(format: "%.1f", lastGainDB)) dB)."),
                actionLabel: String(localized: "Normalize Audio"),
                systemImage: "waveform.badge.plus",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .redactSensitiveText(keywords):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let res = try await StudioAdvancedEngines.redactSensitiveTextInImages(targetFiles, keywords: keywords)
            let desc = res.redactedCount == 0
                ? String(localized: "No matching sensitive text was detected in the image(s).")
                : String(localized: "Redacted \(res.redactedCount) sensitive text region(s) across \(res.outputs.count) image(s).")
            return StudioExecutionResult(
                summary: desc,
                actionLabel: String(localized: "Redact Text"),
                systemImage: "eye.slash.fill",
                textOutput: nil,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case .flipVideoHorizontally:
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.flipVideoHorizontally(videoFile))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Flipped \(saved.count) videos horizontally on GPU.")
                    : String(localized: "Flipped \(targetFiles[0].filename) horizontally on GPU."),
                actionLabel: String(localized: "Flip Video"),
                systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .trimAudioSilence:
            let targetFiles = preferredAudioOrVideoFiles(files)
            var saved: [StudioOutputFile] = []
            var lastRange: (Double, Double) = (0, 0)
            for (index, audioFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioAdvancedEngines.trimAudioSilence(audioFile)
                saved.append(res.output)
                lastRange = (res.trimmedStart, res.trimmedEnd)
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Trimmed leading/trailing silence from \(saved.count) audio files.")
                    : String(localized: "Trimmed leading/trailing silence (kept \(String(format: "%.1fs", lastRange.0))–\(String(format: "%.1fs", lastRange.1)))."),
                actionLabel: String(localized: "Trim Silence"),
                systemImage: "scissors",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .adjustImageColor(brightness, contrast, saturation):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.adjustImageColor(
                targetFiles,
                brightness: brightness,
                contrast: contrast,
                saturation: saturation
            )
            return StudioExecutionResult(
                summary: String(localized: "Adjusted brightness, contrast, and saturation on \(saved.count) image(s)."),
                actionLabel: String(localized: "Color Grade"),
                systemImage: "slider.horizontal.3",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .createBoomerangVideo:
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.createBoomerangVideo(videoFile)
            return StudioExecutionResult(
                summary: String(localized: "Created a smooth forward-and-reverse Boomerang MP4 from \(videoFile.filename)."),
                actionLabel: String(localized: "Boomerang"),
                systemImage: "repeat.circle.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createDieCutStickers(borderWidth):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.createDieCutStickers(targetFiles, borderWidth: borderWidth)
            return StudioExecutionResult(
                summary: String(localized: "Created \(saved.count) white-bordered die-cut sticker PNG(s)."),
                actionLabel: String(localized: "Die-Cut Sticker"),
                systemImage: "star.square.on.square.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .crossfadeAudioClips(crossfadeSeconds):
            let audioFiles = files.filter { isAudioFile($0) }
            let targetFiles = audioFiles.count >= 2 ? audioFiles : files
            let saved = try await StudioAdvancedEngines.createAudioCrossfadeMix(targetFiles, crossfadeSeconds: crossfadeSeconds)
            return StudioExecutionResult(
                summary: String(localized: "Merged \(targetFiles.count) audio tracks with a \(String(format: "%.1fs", crossfadeSeconds)) crossfade."),
                actionLabel: String(localized: "Crossfade Audio"),
                systemImage: "waveform.path",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .createDarkModePDF:
            let pdfFiles = files.filter { isPDFFile($0) }
            let targetFiles = pdfFiles.isEmpty ? [files[0]] : pdfFiles
            var saved: [StudioOutputFile] = []
            for (index, pdfFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.createDarkModePDF(pdfFile))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Converted \(saved.count) PDF documents into Dark Mode PDFs.")
                    : String(localized: "Converted \(targetFiles[0].filename) into an eye-friendly Dark Mode PDF."),
                actionLabel: String(localized: "Dark Mode PDF"),
                systemImage: "moon.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .watermarkImagesTiled(text):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.watermarkImagesTiled(targetFiles, text: text)
            return StudioExecutionResult(
                summary: String(localized: "Applied diagonal repeating proof watermark to \(saved.count) image(s)."),
                actionLabel: String(localized: "Tiled Watermark"),
                systemImage: "textformat",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createCalendarICS(title, startISO, endISO, location, notes):
            let saved = try StudioAdvancedEngines.createCalendarICS(
                title: title,
                startISO: startISO,
                endISO: endISO,
                location: location,
                notes: notes
            )
            return StudioExecutionResult(
                summary: String(localized: "Created Apple Calendar event file (\(saved.filename))."),
                actionLabel: String(localized: "Calendar Event"),
                systemImage: "calendar.badge.plus",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createContactVCard(fullName, organization, title, phone, email, website, notes):
            let saved = try StudioAdvancedEngines.createContactVCard(
                fullName: fullName,
                organization: organization,
                title: title,
                phone: phone,
                email: email,
                website: website,
                notes: notes
            )
            return StudioExecutionResult(
                summary: String(localized: "Created Apple Contacts vCard (\(saved.filename))."),
                actionLabel: String(localized: "Contact Card"),
                systemImage: "person.crop.rectangle.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .createPDFTwoUpHandout:
            let pdfFile = files.first(where: { isPDFFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.createPDFTwoUpHandout(pdfFile)
            return StudioExecutionResult(
                summary: String(localized: "Created a 2-up landscape handout PDF from \(pdfFile.filename)."),
                actionLabel: String(localized: "2-Up Handout PDF"),
                systemImage: "rectangle.split.2x1",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createTitleThumbnail(title, subtitle):
            let targetFile = files.first(where: { isVideoFile($0) || isImageFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.createTitleThumbnail(targetFile, title: title, subtitle: subtitle)
            return StudioExecutionResult(
                summary: String(localized: "Designed a cover thumbnail PNG with title overlay (\(saved.filename))."),
                actionLabel: String(localized: "Cover Thumbnail"),
                systemImage: "photo.artframe",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createWiFiQRCodeCard(ssid, password, security):
            let saved = try StudioAdvancedEngines.createWiFiQRCodeCard(ssid: ssid, password: password, security: security)
            return StudioExecutionResult(
                summary: String(localized: "Created a printable Wi-Fi auto-join QR card for \(ssid)."),
                actionLabel: String(localized: "Wi-Fi QR Card"),
                systemImage: "wifi",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createImageBorderFrame(borderPercent, colorHex):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.createImageBorderFrame(
                targetFiles,
                borderPercent: borderPercent,
                colorHex: colorHex
            )
            return StudioExecutionResult(
                summary: String(localized: "Added a clean \(colorHex) gallery border frame to \(saved.count) image(s)."),
                actionLabel: String(localized: "Border Frame"),
                systemImage: "square.dashed",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .overlayLogoOnVideo(corner):
            guard let videoFile = files.first(where: { isVideoFile($0) }),
                  let logoFile = files.first(where: { isImageFile($0) }) else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }
            let saved = try await StudioAdvancedEngines.overlayLogoOnVideo(
                videoFile: videoFile,
                logoFile: logoFile,
                corner: corner
            )
            return StudioExecutionResult(
                summary: String(localized: "Overlaid \(logoFile.filename) onto \(videoFile.filename) in \(corner)."),
                actionLabel: String(localized: "Logo Overlay"),
                systemImage: "photo.badge.plus",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .createPassportIDPhotoSheet:
            let imageFile = files.first(where: { isImageFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.createPassportIDPhotoSheet(imageFile)
            return StudioExecutionResult(
                summary: String(localized: "Created a printable 4×6-inch 6-up ID/passport photo sheet from \(imageFile.filename)."),
                actionLabel: String(localized: "ID Photo Sheet"),
                systemImage: "person.crop.rectangle.stack.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .stripPDFMetadata:
            let pdfFiles = files.filter { isPDFFile($0) }
            let targetFiles = pdfFiles.isEmpty ? [files[0]] : pdfFiles
            var saved: [StudioOutputFile] = []
            for (index, pdfFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.stripPDFMetadata(pdfFile))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Removed hidden metadata from \(saved.count) PDF documents.")
                    : String(localized: "Removed author, creator, and hidden metadata from \(targetFiles[0].filename)."),
                actionLabel: String(localized: "Scrub PDF Metadata"),
                systemImage: "hand.raised.shield.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createPresentationSlidesPDF(deckTitle, subtitle, slideTitles, slideBullets, theme):
            let saved = try StudioAdvancedEngines.createPresentationSlidesPDF(
                deckTitle: deckTitle,
                subtitle: subtitle,
                slideTitles: slideTitles,
                slideBullets: slideBullets,
                theme: theme
            )
            return StudioExecutionResult(
                summary: String(localized: "Generated a \(slideTitles.count + 1)-slide 16:9 presentation deck PDF (\(saved.filename))."),
                actionLabel: String(localized: "Slide Deck PDF"),
                systemImage: "rectangle.on.rectangle.angled",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .extractSignaturePNG:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.createSignatureTransparentPNG(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Extracted \(saved.count) transparent handwritten signature PNG(s)."),
                actionLabel: String(localized: "Signature PNG"),
                systemImage: "signature",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .generatePieChart(title, labels, values):
            let saved = try StudioAdvancedEngines.generatePieChartPNG(title: title, labels: labels, values: values)
            return StudioExecutionResult(
                summary: String(localized: "Generated high-resolution donut/pie chart PNG (\(saved.filename))."),
                actionLabel: String(localized: "Pie Chart"),
                systemImage: "chart.pie.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .inspectZIPContents:
            let zipFile = files.first(where: { $0.filename.lowercased().hasSuffix(".zip") }) ?? files[0]
            let report = try StudioAdvancedEngines.inspectZIPContents(zipFile)
            return StudioExecutionResult(
                summary: String(localized: "Inspected contents of \(zipFile.filename) without extracting."),
                actionLabel: String(localized: "Inspect ZIP"),
                systemImage: "doc.zipper",
                textOutput: report,
                outputFiles: [],
                completedAt: .now
            )

        case let .signPDFWithImage(pageNumber, corner):
            guard let pdfFile = files.first(where: { isPDFFile($0) }),
                  let sigFile = files.first(where: { isImageFile($0) }) else {
                throw StudioAdvancedEngineError.invalidPDF
            }
            let saved = try await StudioAdvancedEngines.stampSignatureOnPDF(
                pdfFile: pdfFile,
                signatureFile: sigFile,
                pageNumber: pageNumber,
                corner: corner
            )
            return StudioExecutionResult(
                summary: String(localized: "Stamped signature onto \(pdfFile.filename) (\(saved.filename))."),
                actionLabel: String(localized: "Sign PDF"),
                systemImage: "signature",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .generateLineChart(title, labels, values):
            let saved = try StudioAdvancedEngines.generateLineChartPNG(title: title, labels: labels, values: values)
            return StudioExecutionResult(
                summary: String(localized: "Generated high-resolution trend line chart PNG (\(saved.filename))."),
                actionLabel: String(localized: "Line Chart"),
                systemImage: "chart.xyaxis.line",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .addPDFHeaderFooter(headerText, footerText):
            let pdfFile = files.first(where: { isPDFFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.addPDFHeaderFooter(
                pdfFile,
                headerText: headerText,
                footerText: footerText
            )
            return StudioExecutionResult(
                summary: String(localized: "Added custom header/footer across every page of \(pdfFile.filename)."),
                actionLabel: String(localized: "PDF Header & Footer"),
                systemImage: "doc.text.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .burnSubtitlesOnVideo:
            guard let videoFile = files.first(where: { isVideoFile($0) }),
                  let subFile = files.first(where: { isTextDocumentFile($0) }) else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }
            let saved = try await StudioAdvancedEngines.burnSubtitlesOnVideo(
                videoFile: videoFile,
                subtitleFile: subFile
            )
            return StudioExecutionResult(
                summary: String(localized: "Burned synchronized subtitles from \(subFile.filename) onto \(videoFile.filename) on GPU."),
                actionLabel: String(localized: "Burn Subtitles"),
                systemImage: "captions.bubble.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createInvoicePDF(title, issuer, client, itemNames, itemAmounts, currency, notes):
            let saved = try StudioAdvancedEngines.createInvoicePDF(
                invoiceTitle: title,
                issuer: issuer,
                client: client,
                itemNames: itemNames,
                itemAmounts: itemAmounts,
                currency: currency,
                notes: notes
            )
            return StudioExecutionResult(
                summary: String(localized: "Generated clean vector invoice/quote PDF (\(saved.filename))."),
                actionLabel: String(localized: "Invoice PDF"),
                systemImage: "doc.plaintext.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .compareTextDocuments:
            let textFiles = files.filter { isTextDocumentFile($0) }
            let pair = textFiles.count >= 2 ? textFiles : files
            guard pair.count >= 2 else {
                throw StudioAdvancedEngineError.exportFailed
            }
            let diffRes = try? StudioAuroraAppleEngines.generateUnifiedDiffPatch(pair[0], pair[1], contextLines: 3)
            let report = try StudioAdvancedEngines.compareTextDocuments(pair[0], pair[1])
            return StudioExecutionResult(
                summary: diffRes?.summaryText ?? String(localized: "Compared \(pair[0].filename) and \(pair[1].filename) line-by-line."),
                actionLabel: String(localized: "Text Diff"),
                systemImage: "arrow.left.arrow.right.square",
                textOutput: diffRes == nil ? report : nil,
                outputFiles: diffRes.map { [$0.output] } ?? [],
                completedAt: .now
            )

        case .reverseVideo:
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.reverseVideo(videoFile)
            return StudioExecutionResult(
                summary: String(localized: "Reversed video playback for \(videoFile.filename)."),
                actionLabel: String(localized: "Reverse Video"),
                systemImage: "backward.frame.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .createColoringPageLineArt:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.createColoringPageLineArt(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Converted \(saved.count) photo(s) into sketch / coloring-page line art PNG."),
                actionLabel: String(localized: "Line Art Sketch"),
                systemImage: "pencil.and.outline",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createChecklistPDF(title, items, subtitle):
            let saved = try StudioAdvancedEngines.createChecklistPDF(title: title, items: items, subtitle: subtitle)
            return StudioExecutionResult(
                summary: String(localized: "Created printable vector checklist PDF with \(items.count) items (\(saved.filename))."),
                actionLabel: String(localized: "Checklist PDF"),
                systemImage: "checklist",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .loopAudio(repeatCount):
            let audioFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.loopAudio(audioFile, repeatCount: repeatCount)
            return StudioExecutionResult(
                summary: String(localized: "Looped \(audioFile.filename) \(max(2, min(repeatCount, 10)))× seamlessly."),
                actionLabel: String(localized: "Loop Audio"),
                systemImage: "repeat",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .blurImageBackground(blurRadius):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.blurImageBackground(targetFiles, blurRadius: blurRadius)
            return StudioExecutionResult(
                summary: String(localized: "Applied portrait bokeh background blur to \(saved.count) photo(s)."),
                actionLabel: String(localized: "Background Blur"),
                systemImage: "camera.aperture",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createFlashcardsPDF(title, questions, answers):
            let saved = try StudioAdvancedEngines.createFlashcardsPDF(title: title, questions: questions, answers: answers)
            return StudioExecutionResult(
                summary: String(localized: "Created printable cut-out flashcards PDF with \(min(questions.count, answers.count)) cards (\(saved.filename))."),
                actionLabel: String(localized: "Flashcards PDF"),
                systemImage: "rectangle.on.rectangle.angled",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .extractVideoHighlightClip(clipDurationSeconds):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let res = try await StudioAdvancedEngines.extractVideoHighlightClip(videoFile, clipDurationSeconds: clipDurationSeconds)
            return StudioExecutionResult(
                summary: String(localized: "Extracted AI-scored highlight clip (\(String(format: "%.1fs", res.startSec))–\(String(format: "%.1fs", res.endSec))) from \(videoFile.filename)."),
                actionLabel: String(localized: "AI Highlight Clip"),
                systemImage: "sparkles.tv",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createResumeProfilePDF(fullName, headline, contactLine, summary, sectionTitles, sectionBodies):
            let saved = try StudioAdvancedEngines.createResumeOrProfilePDF(
                fullName: fullName,
                headline: headline,
                contactLine: contactLine,
                summary: summary,
                sectionTitles: sectionTitles,
                sectionBodies: sectionBodies
            )
            return StudioExecutionResult(
                summary: String(localized: "Generated clean vector profile/resume PDF (\(saved.filename))."),
                actionLabel: String(localized: "Profile PDF"),
                systemImage: "person.text.rectangle.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .overlayLogoOnImages(corner):
            let imageFiles = files.filter { isImageFile($0) }
            guard imageFiles.count >= 2 else {
                throw StudioAdvancedEngineError.needsAtLeastTwoImages
            }
            let logoFile = imageFiles.last!
            let photoFiles = Array(imageFiles.dropLast())
            let saved = try await StudioAdvancedEngines.overlayLogoOnImages(photoFiles: photoFiles, logoFile: logoFile, corner: corner)
            return StudioExecutionResult(
                summary: String(localized: "Stamped \(logoFile.filename) onto \(saved.count) photo(s) in \(corner)."),
                actionLabel: String(localized: "Logo Watermark"),
                systemImage: "photo.badge.plus",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createSocialCarouselPNGs(slideHeadlines, slideBodies, theme):
            let saved = try StudioAdvancedEngines.createSocialCarouselPNGs(
                slideHeadlines: slideHeadlines,
                slideBodies: slideBodies,
                theme: theme
            )
            return StudioExecutionResult(
                summary: String(localized: "Designed \(saved.count) 4:5 social carousel slide PNG(s) in \(theme) theme."),
                actionLabel: String(localized: "Social Carousel"),
                systemImage: "rectangle.stack.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .splitAudioIntoEqualClips(segmentCount):
            let audioFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.splitAudioIntoEqualClips(audioFile, segmentCount: segmentCount)
            return StudioExecutionResult(
                summary: String(localized: "Split \(audioFile.filename) into \(saved.count) equal-length M4A clip(s)."),
                actionLabel: String(localized: "Split Audio"),
                systemImage: "scissors",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createVisualBusinessCardPNG(fullName, title, organization, phone, email, website, theme):
            let saved = try StudioAdvancedEngines.createVisualBusinessCardPNG(
                fullName: fullName,
                title: title,
                organization: organization,
                phone: phone,
                email: email,
                website: website,
                theme: theme
            )
            return StudioExecutionResult(
                summary: String(localized: "Designed a printable QR business card PNG for \(fullName)."),
                actionLabel: String(localized: "QR Business Card"),
                systemImage: "person.crop.rectangle.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createCertificateAwardPDF(recipientName, awardTitle, descriptionText, issuer, dateText):
            let saved = try StudioAdvancedEngines.createCertificateAwardPDF(
                recipientName: recipientName,
                awardTitle: awardTitle,
                descriptionText: descriptionText,
                issuer: issuer,
                dateText: dateText
            )
            return StudioExecutionResult(
                summary: String(localized: "Created printable landscape vector certificate PDF for \(recipientName) (\(saved.filename))."),
                actionLabel: String(localized: "Certificate PDF"),
                systemImage: "rosette",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .applyImageDuotone(theme):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.applyImageDuotoneEffect(targetFiles, theme: theme)
            return StudioExecutionResult(
                summary: String(localized: "Applied \(theme) editorial duotone effect to \(saved.count) image(s)."),
                actionLabel: String(localized: "Duotone Art"),
                systemImage: "paintpalette.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createMultiQRLinkCard(title, subtitle, labels, urls, theme):
            let saved = try StudioAdvancedEngines.createMultiQRLinkCardPNG(
                title: title,
                subtitle: subtitle,
                labels: labels,
                urls: urls,
                theme: theme
            )
            return StudioExecutionResult(
                summary: String(localized: "Designed a printable multi-QR link card PNG with \(min(labels.count, urls.count)) QR codes."),
                actionLabel: String(localized: "Multi-QR Link Card"),
                systemImage: "qrcode",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createTimelineInfographic(title, dates, events, theme):
            let saved = try StudioAdvancedEngines.createTimelineInfographicPNG(
                title: title,
                dates: dates,
                events: events,
                theme: theme
            )
            return StudioExecutionResult(
                summary: String(localized: "Rendered a \(min(dates.count, events.count))-milestone visual timeline infographic PNG."),
                actionLabel: String(localized: "Timeline Roadmap"),
                systemImage: "timeline.selection",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .applyImagePixelArt:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.applyImagePixelArtEffect(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Converted \(saved.count) photo(s) into retro 8-bit pixel art PNG."),
                actionLabel: String(localized: "Pixel Art"),
                systemImage: "squareshape.split.3x3",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .prependPDFCoverPage(title, subtitle, theme):
            let pdfFile = files.first(where: { isPDFFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.prependCoverPageToPDF(
                pdfFile,
                title: title,
                subtitle: subtitle,
                theme: theme
            )
            return StudioExecutionResult(
                summary: String(localized: "Prepended a styled \(theme) cover page to \(pdfFile.filename)."),
                actionLabel: String(localized: "PDF Cover Page"),
                systemImage: "doc.richtext.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createComparisonMatrix(title, optionNames, criteria, rows, theme):
            let saved = try StudioAdvancedEngines.createComparisonMatrixPNG(
                title: title,
                optionNames: optionNames,
                criteria: criteria,
                rows: rows,
                theme: theme
            )
            return StudioExecutionResult(
                summary: String(localized: "Rendered a \(optionNames.count)-option comparison matrix PNG (\(saved.filename))."),
                actionLabel: String(localized: "Comparison Matrix"),
                systemImage: "tablecells.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createNotesTemplatePDF(title, style, pageCount):
            let saved = try StudioAdvancedEngines.createNotesTemplatePDF(
                title: title,
                style: style,
                pageCount: pageCount
            )
            return StudioExecutionResult(
                summary: String(localized: "Generated a \(max(1, min(pageCount, 10)))-page printable \(style) notes template PDF (\(saved.filename))."),
                actionLabel: String(localized: "Notes Template PDF"),
                systemImage: "note.text",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .applyImageVintageFilm:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.applyImageVintageFilmLook(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Applied 35mm vintage film look with grain and vignette to \(saved.count) photo(s)."),
                actionLabel: String(localized: "Vintage Film"),
                systemImage: "camera.filters",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createWeeklyPlannerPDF(weekTitle, theme):
            let saved = try StudioAdvancedEngines.createWeeklyPlannerPDF(weekTitle: weekTitle, theme: theme)
            return StudioExecutionResult(
                summary: String(localized: "Generated printable A4 landscape weekly planner PDF (\(saved.filename))."),
                actionLabel: String(localized: "Weekly Planner PDF"),
                systemImage: "calendar",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createQuoteCardPNG(quote, author, aspectRatio, theme):
            let saved = try StudioAdvancedEngines.createQuoteCardPNG(
                quote: quote,
                author: author,
                aspectRatio: aspectRatio,
                theme: theme
            )
            return StudioExecutionResult(
                summary: String(localized: "Designed a \(aspectRatio) \(theme) editorial quote card PNG (\(saved.filename))."),
                actionLabel: String(localized: "Quote Card"),
                systemImage: "quote.bubble.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .applyImageComicArt:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.applyImageComicArtEffect(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Converted \(saved.count) photo(s) into pop-art comic illustration PNG."),
                actionLabel: String(localized: "Comic Art"),
                systemImage: "sparkles.rectangle.stack.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createMindMapDiagram(centralTopic, branches, theme):
            let saved = try StudioAdvancedEngines.createMindMapDiagramPNG(
                centralTopic: centralTopic,
                branches: branches,
                theme: theme
            )
            return StudioExecutionResult(
                summary: String(localized: "Rendered a \(min(branches.count, 8))-branch visual mind map PNG (\(saved.filename))."),
                actionLabel: String(localized: "Mind Map"),
                systemImage: "point.3.connected.trianglepath.dotted",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .inspectPDFStructure:
            let pdfFile = files.first(where: { isPDFFile($0) }) ?? files[0]
            let report = try await StudioAdvancedEngines.inspectPDFStructure(pdfFile)
            return StudioExecutionResult(
                summary: String(localized: "Inspected page structure and table of contents for \(pdfFile.filename)."),
                actionLabel: String(localized: "PDF Structure"),
                systemImage: "list.bullet.indent",
                textOutput: report,
                outputFiles: [],
                completedAt: .now
            )

        case .applyImageTiltShift:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.applyImageTiltShiftMiniature(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Applied tilt-shift miniature depth-of-field effect to \(saved.count) photo(s)."),
                actionLabel: String(localized: "Tilt-Shift"),
                systemImage: "camera.aperture",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .pickBestPhotos(topCount):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let res = try await StudioAdvancedEngines.pickBestPhotos(targetFiles, topCount: topCount)
            return StudioExecutionResult(
                summary: String(localized: "Selected top \(res.outputs.count) photo(s) using Vision Aesthetics & Face Quality."),
                actionLabel: String(localized: "Best Photos"),
                systemImage: "star.bubble.fill",
                textOutput: res.reportText,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case .straightenHorizon:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let res = try await StudioAdvancedEngines.straightenPhotoHorizon(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Auto-leveled horizon on \(res.correctedCount) of \(res.outputs.count) photo(s) with Vision."),
                actionLabel: String(localized: "Auto-Straighten"),
                systemImage: "level.fill",
                textOutput: res.summaryLines.joined(separator: "\n"),
                outputFiles: res.outputs,
                completedAt: .now
            )

        case let .highlightPDFKeywords(keywords):
            guard let pdfFile = files.first(where: { isPDFFile($0) }) ?? files.first else {
                throw StudioAdvancedEngineError.missingRequiredFile("a PDF document")
            }
            let res = try await StudioAdvancedEngines.highlightPDFKeywords(pdfFile, keywords: keywords)
            let pageSummary = res.matchedPages.isEmpty
                ? String(localized: "No matching keywords found.")
                : String(localized: "Highlighted \(res.matchCount) match(es) across page(s) \(res.matchedPages.map(String.init).joined(separator: ", ")).")
            return StudioExecutionResult(
                summary: pageSummary,
                actionLabel: String(localized: "Highlight PDF"),
                systemImage: "highlighter",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .classifyAudioSounds:
            guard let targetFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files.first else {
                throw StudioAdvancedEngineError.missingRequiredFile("an audio or video file")
            }
            let report = try await StudioAdvancedEngines.classifyAudioSounds(targetFile)
            return StudioExecutionResult(
                summary: String(localized: "Classified on-device sound events in \(targetFile.filename) with SoundAnalysis."),
                actionLabel: String(localized: "Sound Analysis"),
                systemImage: "waveform.badge.magnifyingglass",
                textOutput: report,
                outputFiles: [],
                completedAt: .now
            )

        case let .findSimilarPhotos(maxDistance):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let res = try await StudioAdvancedEngines.findSimilarPhotos(targetFiles, maxDistance: maxDistance)
            let summaryText = res.duplicateGroupsCount == 0
                ? String(localized: "All \(res.outputs.count) photos are visually unique.")
                : String(localized: "Found \(res.duplicateGroupsCount) similar group(s) and kept \(res.outputs.count) best unique photo(s).")
            return StudioExecutionResult(
                summary: summaryText,
                actionLabel: String(localized: "Find Similar Photos"),
                systemImage: "photo.stack.fill",
                textOutput: res.reportText,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case let .detectVideoScenes(sensitivity, exportKeyframes):
            guard let videoFile = files.first(where: { isVideoFile($0) }) ?? files.first else {
                throw StudioAdvancedEngineError.missingRequiredFile("a video file")
            }
            let res = try await StudioAdvancedEngines.detectVideoScenes(
                videoFile,
                sensitivity: sensitivity,
                exportKeyframes: exportKeyframes
            )
            return StudioExecutionResult(
                summary: String(localized: "Detected \(res.sceneCount) scene/slide transition(s) in \(videoFile.filename) with Vision FeaturePrint."),
                actionLabel: String(localized: "Video Scenes"),
                systemImage: "film.stack",
                textOutput: res.reportText,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case .extractTableToCSV:
            let res = try await StudioAdvancedEngines.extractTableToCSV(files)
            return StudioExecutionResult(
                summary: String(localized: "Extracted \(res.rowCount) table row(s) with Vision OCR into \(res.output.filename)."),
                actionLabel: String(localized: "Table to CSV"),
                systemImage: "tablecells.fill",
                textOutput: res.markdownPreview,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .makeSearchablePDF:
            guard let pdfFile = files.first(where: { isPDFFile($0) }) ?? files.first else {
                throw StudioAdvancedEngineError.missingRequiredFile("a PDF document")
            }
            let res = try await StudioAdvancedEngines.createSearchablePDF(pdfFile)
            let msg = res.ocrPageCount > 0
                ? String(localized: "Embedded searchable Vision OCR text across \(res.ocrPageCount) page(s) (\(res.totalBlocks) blocks).")
                : String(localized: "This PDF already contains selectable digital text.")
            return StudioExecutionResult(
                summary: msg,
                actionLabel: String(localized: "Searchable OCR PDF"),
                systemImage: "doc.text.viewfinder",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .upscaleImages(scaleFactor, denoise):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.upscaleAndEnhanceImages(
                targetFiles,
                scaleFactor: scaleFactor,
                denoise: denoise
            )
            let factorStr = scaleFactor.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(scaleFactor))×" : String(format: "%.1f×", scaleFactor)
            return StudioExecutionResult(
                summary: String(localized: "Upscaled and denoised \(saved.count) image(s) by \(factorStr) on GPU."),
                actionLabel: String(localized: "Upscale \(factorStr)"),
                systemImage: "sparkles.rectangle.stack",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .removeVideoSilence:
            guard let videoFile = files.first(where: { isVideoFile($0) }) ?? files.first else {
                throw StudioAdvancedEngineError.missingRequiredFile("a video file")
            }
            let res = try await StudioAdvancedEngines.removeVideoSilence(videoFile)
            return StudioExecutionResult(
                summary: String(localized: "Removed \(String(format: "%.1fs", res.removedSeconds)) of silent pauses across \(res.keptSegments) active segment(s)."),
                actionLabel: String(localized: "Jump-Cut Silence"),
                systemImage: "scissors",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .runCustomFFmpeg(request):
            let saved = try await StudioAdvancedEngines.runCustomFFmpegPipeline(files, request: request, onSubProgress: onSubProgress)
            let extLabel = request.outputExtension.uppercased()
            var specParts: [String] = [extLabel]
            if let vc = request.videoCodec, !vc.isEmpty {
                let shortVC = vc.replacingOccurrences(of: "_videotoolbox", with: "").uppercased()
                if let prof = request.videoProfile, !prof.isEmpty {
                    specParts.append("\(shortVC) \(prof.uppercased())")
                } else {
                    specParts.append(shortVC)
                }
            }
            if let vb = request.videoBitrateKbps { specParts.append("\(vb)k") }
            if let q = request.quality { specParts.append("Q\(q)") }
            if let fps = request.frameRate { specParts.append("\(String(format: "%.3g", fps))fps") }
            if let ac = request.audioCodec, !ac.isEmpty { specParts.append(ac.uppercased()) }
            if let ab = request.audioBitrateKbps { specParts.append("\(ab)k") }
            if let sr = request.sampleRateHz { specParts.append("\(sr / 1000)kHz") }
            if request.toneMapHDRToSDR { specParts.append("HDR→SDR") }
            if let subLang = request.subtitleLanguage, !subLang.isEmpty { specParts.append("+Sub(\(subLang))") }
            if let aDelay = request.audioDelaySeconds, abs(aDelay) >= 0.01 {
                specParts.append(String(format: "Audio %+.2fs", aDelay))
            }
            if request.attachCoverArt { specParts.append("Cover Art") }
            if request.stripMetadata { specParts.append("No Meta") }
            let specSummary = specParts.prefix(5).joined(separator: " · ")
            return StudioExecutionResult(
                summary: String(localized: "Converted \(saved.count) file(s) (\(specSummary))."),
                actionLabel: "FFmpeg · \(extLabel)",
                systemImage: "terminal.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .smartConvert:
            let intent = SmartConvertMediaIntent()
            intent.inputFiles = files
            intent.request = originalPrompt
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Converted \(saved.count) file(s) using Smart Convert."),
                actionLabel: String(localized: "Smart Convert"),
                systemImage: "sparkles",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )
        }
    }

    nonisolated static func isImageFile(_ file: IntentFile) -> Bool {
        if let url = file.fileURL {
            return ContentViewModelSupport.isImageInputURL(url)
        }
        if let type = file.type, type.conforms(to: .image) && !type.conforms(to: .gif) {
            return true
        }
        let ext = URL(filePath: file.filename).pathExtension.lowercased()
        return ["png", "jpg", "jpeg", "webp", "heic", "heif", "heics", "avif", "tiff", "tif", "bmp", "svg", "gif", "apng", "dng", "cr2", "cr3", "nef", "nrw", "arw", "srf", "sr2", "raf", "orf", "rw2", "pef", "srw"].contains(ext)
    }

    nonisolated static func isVideoFile(_ file: IntentFile) -> Bool {
        if let url = file.fileURL {
            return ContentViewModelSupport.isVideoInputURL(url)
        }
        if let type = file.type, type.conforms(to: .movie) || type.conforms(to: .video) || type.conforms(to: .audiovisualContent) {
            return true
        }
        let ext = URL(filePath: file.filename).pathExtension.lowercased()
        return ["mp4", "mov", "m4v", "mkv", "webm", "avi", "ts", "m2ts", "flv", "wmv", "mxf", "3gp", "mpg", "mpeg", "ogv"].contains(ext)
    }

    nonisolated static func isPureAudioURL(_ url: URL) -> Bool {
        ContentViewModelSupport.isAudioInputURL(url) && !ContentViewModelSupport.isVideoInputURL(url)
    }

    nonisolated static func isAudioFile(_ file: IntentFile) -> Bool {
        if let url = file.fileURL {
            return isPureAudioURL(url)
        }
        if isVideoFile(file) {
            return false
        }
        if let type = file.type, type.conforms(to: .audio) {
            return true
        }
        let ext = URL(filePath: file.filename).pathExtension.lowercased()
        return ["mp3", "m4a", "m4r", "wav", "flac", "aac", "ogg", "opus", "aiff", "aif", "caf", "ac3", "mid", "midi", "wma"].contains(ext)
    }

    /// Prefers pure audio files when present so chained pipelines (e.g. extract audio from video
    /// followed by loudness normalization or silence trimming) do not redundantly re-process
    /// the preserved original video track.
    private nonisolated static func preferredAudioOrVideoFiles(_ files: [IntentFile]) -> [IntentFile] {
        let pureAudio = files.filter { isAudioFile($0) }
        if !pureAudio.isEmpty { return pureAudio }
        let videoFiles = files.filter { isVideoFile($0) }
        if !videoFiles.isEmpty { return videoFiles }
        return files
    }

    nonisolated static func isPDFFile(_ file: IntentFile) -> Bool {
        if let url = file.fileURL, url.pathExtension.lowercased() == "pdf" {
            return true
        }
        if let type = file.type, type.conforms(to: .pdf) {
            return true
        }
        return URL(filePath: file.filename).pathExtension.lowercased() == "pdf"
    }

    private nonisolated static let supportedTextExtensions: Set<String> = [
        "txt", "md", "markdown", "srt", "vtt", "ass", "ssa", "json", "csv", "tsv", "xml", "log",
        "yaml", "yml", "html", "htm", "css", "js", "jsx", "ts", "tsx", "swift", "py", "sh", "sql", "ini", "toml",
        "go", "rs", "java", "kt", "c", "cpp", "h", "hpp", "cs", "rb", "gpx", "geojson", "kml", "lrc",
        "diff", "patch", "plist", "xcstrings", "mmd", "mermaid", "excalidraw",
        "docx", "xlsx", "pptx", "epub", "rtf", "sqlite", "sqlite3", "db",
        "cube", "ahap", "ics", "vcf", "tex", "bib", "opml", "har", "eml", "ipynb",
        "http", "rest", "proto", "graphql", "gql", "dxf", "gcode", "mtlx", "metal", "lottie",
        "pem", "cer", "crt", "der", "cho", "chordpro", "rss", "atom", "apkg", "pkpass"
    ]

    nonisolated static func isTextDocumentURL(_ url: URL) -> Bool {
        supportedTextExtensions.contains(url.pathExtension.lowercased())
    }

    nonisolated static func isTextDocumentFile(_ file: IntentFile) -> Bool {
        if let url = file.fileURL, isTextDocumentURL(url) {
            return true
        }
        if let type = file.type, type.conforms(to: .plainText) || type.conforms(to: .json) || type.conforms(to: .commaSeparatedText) {
            return true
        }
        let ext = URL(filePath: file.filename).pathExtension.lowercased()
        return supportedTextExtensions.contains(ext)
    }

    nonisolated static func isZIPURL(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "zip"
    }

    nonisolated static func isZIPFile(_ file: IntentFile) -> Bool {
        if let url = file.fileURL, isZIPURL(url) {
            return true
        }
        if let type = file.type, type.conforms(to: .zip) {
            return true
        }
        return URL(filePath: file.filename).pathExtension.lowercased() == "zip"
    }

    private nonisolated static func donate<I: AppIntent>(_ intent: I) {
        Task.detached(priority: .utility) {
            _ = try? await IntentDonationManager.shared.donate(intent: intent)
        }
    }

    /// Copies intent outputs into a stable Studio outputs folder so they remain accessible for
    /// Quick Look, Finder reveal, ShareLink, and fileExporter after the intent finishes.
    private nonisolated static func persistIntentFiles(_ intentFiles: [IntentFile]) throws -> [StudioOutputFile] {
        let studioDir = URL.temporaryDirectory
            .appending(path: "StudioOutputs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: studioDir, withIntermediateDirectories: true, attributes: nil)

        var outputs: [StudioOutputFile] = []
        for file in intentFiles {
            let ext = URL(filePath: file.filename).pathExtension.isEmpty
                ? (file.type?.preferredFilenameExtension ?? "bin")
                : URL(filePath: file.filename).pathExtension
            let stem = URL(filePath: file.filename).deletingPathExtension().lastPathComponent
            let safeStem = stem.isEmpty ? "output" : stem
            let destURL = studioDir.appending(
                path: "\(safeStem)_\(UUID().uuidString.prefix(6)).\(ext)",
                directoryHint: .notDirectory
            )

            if let srcURL = file.fileURL, FileManager.default.fileExists(atPath: srcURL.path(percentEncoded: false)) {
                try? FileManager.default.removeItem(at: destURL)
                try FileManager.default.copyItem(at: srcURL, to: destURL)
            } else {
                try file.data.write(to: destURL, options: .atomic)
            }

            let size = (try? destURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
            outputs.append(
                StudioOutputFile(
                    url: destURL,
                    filename: file.filename,
                    sizeBytes: size,
                    fileExtension: ext.uppercased()
                )
            )
        }
        return outputs
    }
}

// MARK: - Native Studio Media Operations (Mute, Mux Video+Audio, CoreImage Filters & Rotate/Flip)

private enum StudioNativeError: LocalizedError {
    case missingVideoAndAudioPair
    case noVideoTrackFound
    case exportFailed
    case imageProcessingFailed

    var errorDescription: String? {
        switch self {
        case .missingVideoAndAudioPair:
            String(localized: "Attach at least one video file and one audio file to combine them.")
        case .noVideoTrackFound:
            String(localized: "No video track was found in the selected file.")
        case .exportFailed:
            String(localized: "Could not export the processed media file.")
        case .imageProcessingFailed:
            String(localized: "Could not process one or more image files.")
        }
    }
}

private enum StudioNativeMediaOperations {
    nonisolated static func muteVideos(
        _ files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [StudioOutputFile] {
        let outputDir = URL.temporaryDirectory.appending(path: "StudioOutputs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true, attributes: nil)

        var outputs: [StudioOutputFile] = []
        for (index, file) in files.enumerated() {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "mp4")
            defer {
                if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) }
            }

            let stem = URL(filePath: file.filename).deletingPathExtension().lastPathComponent
            let safeStem = stem.isEmpty ? "muted" : stem
            let destURL = outputDir.appending(
                path: "\(safeStem)_muted_\(UUID().uuidString.prefix(6)).mp4",
                directoryHint: .notDirectory
            )

            try await SecurityScopedResourceAccess.withAccess(to: src.url) {
                let asset = AVURLAsset(url: src.url)
                let duration = try await asset.load(.duration)
                guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
                    throw StudioNativeError.noVideoTrackFound
                }

                let composition = AVMutableComposition()
                guard let compVideo = composition.addMutableTrack(
                    withMediaType: .video,
                    preferredTrackID: kCMPersistentTrackID_Invalid
                ) else {
                    throw StudioNativeError.exportFailed
                }
                try compVideo.insertTimeRange(
                    CMTimeRange(start: .zero, duration: duration),
                    of: videoTrack,
                    at: .zero
                )
                compVideo.preferredTransform = try await videoTrack.load(.preferredTransform)

                if let passthrough = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) {
                    passthrough.shouldOptimizeForNetworkUse = true
                    if (try? await passthrough.export(to: destURL, as: .mp4)) != nil {
                        return
                    }
                    try? OutputPathUtilities.removeFileIfExists(at: destURL)
                }

                guard let fallback = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
                    throw StudioNativeError.exportFailed
                }
                fallback.shouldOptimizeForNetworkUse = true
                try await fallback.export(to: destURL, as: .mp4)
            }

            let size = (try? destURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
            outputs.append(
                StudioOutputFile(
                    url: destURL,
                    filename: "\(safeStem)_muted.mp4",
                    sizeBytes: size,
                    fileExtension: "MP4"
                )
            )
            onSubProgress?(Double(index + 1) / Double(max(1, files.count)))
        }
        return outputs
    }

    nonisolated static func muxVideo(_ videoFile: IntentFile, withAudio audioFile: IntentFile) async throws -> StudioOutputFile {
        let outputDir = URL.temporaryDirectory.appending(path: "StudioOutputs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true, attributes: nil)

        let videoSrc = try materialize(videoFile, fallbackExtension: "mp4")
        let audioSrc = try materialize(audioFile, fallbackExtension: "m4a")
        defer {
            if videoSrc.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: videoSrc.url) }
            if audioSrc.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: audioSrc.url) }
        }

        let stem = URL(filePath: videoFile.filename).deletingPathExtension().lastPathComponent
        let safeStem = stem.isEmpty ? "combined" : stem
        let destURL = outputDir.appending(
            path: "\(safeStem)_audio_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        try await SecurityScopedResourceAccess.withAccess(to: videoSrc.url) {
            try await SecurityScopedResourceAccess.withAccess(to: audioSrc.url) {
                let videoAsset = AVURLAsset(url: videoSrc.url)
                let audioAsset = AVURLAsset(url: audioSrc.url)

                let videoDuration = try await videoAsset.load(.duration)
                let audioDuration = try await audioAsset.load(.duration)
                guard let videoTrack = try await videoAsset.loadTracks(withMediaType: .video).first else {
                    throw StudioNativeError.noVideoTrackFound
                }
                guard let audioTrack = try await audioAsset.loadTracks(withMediaType: .audio).first else {
                    throw StudioNativeError.missingVideoAndAudioPair
                }

                let composition = AVMutableComposition()
                guard let compVideo = composition.addMutableTrack(
                    withMediaType: .video,
                    preferredTrackID: kCMPersistentTrackID_Invalid
                ),
                let compAudio = composition.addMutableTrack(
                    withMediaType: .audio,
                    preferredTrackID: kCMPersistentTrackID_Invalid
                ) else {
                    throw StudioNativeError.exportFailed
                }

                try compVideo.insertTimeRange(
                    CMTimeRange(start: .zero, duration: videoDuration),
                    of: videoTrack,
                    at: .zero
                )
                compVideo.preferredTransform = try await videoTrack.load(.preferredTransform)

                let audioInsertDuration = CMTimeMinimum(videoDuration, audioDuration)
                try compAudio.insertTimeRange(
                    CMTimeRange(start: .zero, duration: audioInsertDuration),
                    of: audioTrack,
                    at: .zero
                )

                if let passthrough = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) {
                    passthrough.shouldOptimizeForNetworkUse = true
                    if (try? await passthrough.export(to: destURL, as: .mp4)) != nil {
                        return
                    }
                    try? OutputPathUtilities.removeFileIfExists(at: destURL)
                }

                guard let fallback = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
                    throw StudioNativeError.exportFailed
                }
                fallback.shouldOptimizeForNetworkUse = true
                try await fallback.export(to: destURL, as: .mp4)
            }
        }

        let size = (try? destURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
        return StudioOutputFile(
            url: destURL,
            filename: "\(safeStem)_with_audio.mp4",
            sizeBytes: size,
            fileExtension: "MP4"
        )
    }

    nonisolated static func applyImageFilter(
        _ style: StudioImageFilterStyle,
        to files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [StudioOutputFile] {
        let outputDir = URL.temporaryDirectory.appending(path: "StudioOutputs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true, attributes: nil)

        let ciContext = CIContext()
        var outputs: [StudioOutputFile] = []

        for (index, file) in files.enumerated() {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "jpg")
            defer {
                if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) }
            }

            let stem = URL(filePath: file.filename).deletingPathExtension().lastPathComponent
            let safeStem = stem.isEmpty ? "filtered" : stem
            let ext = src.url.pathExtension.lowercased() == "png" ? "png" : "jpg"
            let utType: UTType = ext == "png" ? .png : .jpeg
            let destURL = outputDir.appending(
                path: "\(safeStem)_\(style.rawValue)_\(UUID().uuidString.prefix(6)).\(ext)",
                directoryHint: .notDirectory
            )

            let succeeded: Bool = SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let baseImage = CIImage(contentsOf: src.url, options: [.applyOrientationProperty: true]) else {
                    return false
                }
                var processed = baseImage

                switch style {
                case .mono:
                    if let filter = CIFilter(name: "CIPhotoEffectMono") {
                        filter.setValue(processed, forKey: kCIInputImageKey)
                        if let out = filter.outputImage { processed = out }
                    }
                case .vivid:
                    if let filter = CIFilter(name: "CIVibrance") {
                        filter.setValue(processed, forKey: kCIInputImageKey)
                        filter.setValue(0.65, forKey: kCIInputAmountKey)
                        if let out = filter.outputImage { processed = out }
                    }
                case .warm:
                    if let filter = CIFilter(name: "CITemperatureAndTint") {
                        filter.setValue(processed, forKey: kCIInputImageKey)
                        filter.setValue(CIVector(x: 7800, y: 0), forKey: "inputNeutral")
                        filter.setValue(CIVector(x: 6500, y: 0), forKey: "inputTargetNeutral")
                        if let out = filter.outputImage { processed = out }
                    }
                case .sepia:
                    if let filter = CIFilter(name: "CISepiaTone") {
                        filter.setValue(processed, forKey: kCIInputImageKey)
                        filter.setValue(0.8, forKey: kCIInputIntensityKey)
                        if let out = filter.outputImage { processed = out }
                    }
                case .autoEnhance:
                    for filter in processed.autoAdjustmentFilters() {
                        filter.setValue(processed, forKey: kCIInputImageKey)
                        if let out = filter.outputImage { processed = out }
                    }
                case .blur:
                    if let filter = CIFilter(name: "CIGaussianBlur") {
                        filter.setValue(processed.clampedToExtent(), forKey: kCIInputImageKey)
                        filter.setValue(6.0, forKey: kCIInputRadiusKey)
                        if let out = filter.outputImage?.cropped(to: baseImage.extent) { processed = out }
                    }
                case .sharpen:
                    if let filter = CIFilter(name: "CIUnsharpMask") {
                        filter.setValue(processed, forKey: kCIInputImageKey)
                        filter.setValue(2.5, forKey: kCIInputRadiusKey)
                        filter.setValue(0.65, forKey: kCIInputIntensityKey)
                        if let out = filter.outputImage { processed = out }
                    }
                }

                guard let cgImage = ciContext.createCGImage(processed, from: baseImage.extent) else {
                    return false
                }
                return writeCGImage(cgImage, to: destURL, utType: utType)
            }

            if succeeded {
                let size = (try? destURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
                outputs.append(
                    StudioOutputFile(
                        url: destURL,
                        filename: "\(safeStem)_\(style.rawValue).\(ext)",
                        sizeBytes: size,
                        fileExtension: ext.uppercased()
                    )
                )
            }
            onSubProgress?(Double(index + 1) / Double(max(1, files.count)))
        }

        if outputs.isEmpty { throw StudioNativeError.imageProcessingFailed }
        return outputs
    }

    nonisolated static func rotateOrFlipImages(
        _ files: [IntentFile],
        clockwiseDegrees: Int,
        flipHorizontal: Bool,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [StudioOutputFile] {
        let outputDir = URL.temporaryDirectory.appending(path: "StudioOutputs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true, attributes: nil)

        let ciContext = CIContext()
        var outputs: [StudioOutputFile] = []

        for (index, file) in files.enumerated() {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer {
                if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) }
            }

            let stem = URL(filePath: file.filename).deletingPathExtension().lastPathComponent
            let safeStem = stem.isEmpty ? "edited" : stem
            let ext = src.url.pathExtension.lowercased() == "png" ? "png" : "jpg"
            let utType: UTType = ext == "png" ? .png : .jpeg
            let suffix = flipHorizontal ? "flipped" : "rot\(clockwiseDegrees)"
            let destURL = outputDir.appending(
                path: "\(safeStem)_\(suffix)_\(UUID().uuidString.prefix(6)).\(ext)",
                directoryHint: .notDirectory
            )

            let succeeded: Bool = SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let baseImage = CIImage(contentsOf: src.url, options: [.applyOrientationProperty: true]) else {
                    return false
                }
                let orientation: CGImagePropertyOrientation
                if flipHorizontal {
                    orientation = .upMirrored
                } else {
                    switch ((clockwiseDegrees % 360) + 360) % 360 {
                    case 90: orientation = .right
                    case 180: orientation = .down
                    case 270: orientation = .left
                    default: orientation = .up
                    }
                }
                let transformed = baseImage.oriented(orientation)
                guard let cgImage = ciContext.createCGImage(transformed, from: transformed.extent) else {
                    return false
                }
                return writeCGImage(cgImage, to: destURL, utType: utType)
            }

            if succeeded {
                let size = (try? destURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
                outputs.append(
                    StudioOutputFile(
                        url: destURL,
                        filename: "\(safeStem)_\(suffix).\(ext)",
                        sizeBytes: size,
                        fileExtension: ext.uppercased()
                    )
                )
            }
            onSubProgress?(Double(index + 1) / Double(max(1, files.count)))
        }

        if outputs.isEmpty { throw StudioNativeError.imageProcessingFailed }
        return outputs
    }

    private nonisolated static func materialize(
        _ file: IntentFile,
        fallbackExtension: String
    ) throws -> (url: URL, ownsTemp: Bool) {
        if let fileURL = file.fileURL {
            return (fileURL, false)
        }
        let ext = URL(filePath: file.filename).pathExtension.isEmpty
            ? (file.type?.preferredFilenameExtension ?? fallbackExtension)
            : URL(filePath: file.filename).pathExtension
        let tempURL = OutputPathUtilities.workingDirectoryURL()
            .appending(path: "studio_native_\(UUID().uuidString).\(ext)", directoryHint: .notDirectory)
        try FileManager.default.createDirectory(
            at: tempURL.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: nil
        )
        try file.data.write(to: tempURL, options: .atomic)
        return (tempURL, true)
    }

    private nonisolated static func writeCGImage(_ cgImage: CGImage, to url: URL, utType: UTType) -> Bool {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, utType.identifier as CFString, 1, nil) else {
            return false
        }
        let props: [CFString: Any] = utType == .png ? [:] : [kCGImageDestinationLossyCompressionQuality: 0.92]
        CGImageDestinationAddImage(dest, cgImage, props as CFDictionary)
        return CGImageDestinationFinalize(dest)
    }
}

// MARK: - Studio Action Catalog & Deterministic Fallback Router

nonisolated enum StudioResolvedAction: Sendable {
    case removeBackground(cropToSubject: Bool)
    case extractTextOCR(timestampSeconds: Double?)
    case pickBestThumbnail(format: ThumbnailImageFormatChoice)
    case extractMultipleFrames(count: Int, format: ThumbnailImageFormatChoice)
    case smartCrop(aspectRatio: SmartCropAspectRatioChoice, format: ThumbnailImageFormatChoice)
    case trimVideo(startSeconds: Double, endSeconds: Double)
    case changeVideoSpeed(speed: VideoPlaybackSpeedChoice)
    case mergeVideoClips
    case muteVideo
    case muxVideoAndAudio
    case applyImageFilter(style: StudioImageFilterStyle)
    case rotateOrFlipImages(degrees: Int, flipHorizontal: Bool)
    case resizeImages(resolution: MediaResolutionChoice, format: ImageOutputFormatChoice, quality: ImageQualityChoice)
    case applyPreset(preset: ConversionUseCasePreset)
    case transcribeSpeech(languageCode: String?)
    case generateSubtitlesSRT(languageCode: String?)
    case combineImagesToPDF(documentName: String?)
    case renderPDFToImages(format: ThumbnailImageFormatChoice, startPage: Int? = nil, endPage: Int? = nil)
    case mergePDFs
    case extractPDFText(startPage: Int? = nil, endPage: Int? = nil)
    case compressPDF
    case createImageCollage(format: ThumbnailImageFormatChoice)
    case watermarkImages(text: String)
    case createSlideshowVideo(secondsPerPhoto: Double)
    case mergeAudioClips
    case trimAudio(startSeconds: Double, endSeconds: Double)
    case rotateVideo(degrees: Int)
    case extractPDFPages(startPage: Int?, endPage: Int?, splitIndividually: Bool)
    case createZIPArchive(archiveName: String?)
    case padImagesToAspectRatio(aspectRatio: String, backgroundStyle: String)
    case adjustAudioVolume(volumeMultiplier: Float, fadeInSeconds: Double, fadeOutSeconds: Double)
    case blurFacesInImages(mosaic: Bool)
    case scanBarcodes
    case generateQRCode(content: String)
    case createVideoStoryboard(frameCount: Int, format: ThumbnailImageFormatChoice)
    case captureVideoFrameAt(timestampSeconds: Double, format: ThumbnailImageFormatChoice)
    case modifyPDFPages(reverseOrder: Bool, removePageNumber: Int?)
    case readTextDocument(searchQuery: String? = nil, startLine: Int? = nil, lineCount: Int? = nil)
    case extractColorPalette(colorCount: Int)
    case reframeVideo(aspectRatio: String, backgroundStyle: String)
    case watermarkPDF(text: String)
    case createWaveformVideo(title: String?)
    case mixBackgroundMusic(musicVolume: Float)
    case replaceImageBackgroundColor(hexColor: String)
    case rotatePDFPages(degrees: Int)
    case createSideBySideComparison(format: ThumbnailImageFormatChoice)
    case createGradientPoster(title: String, subtitle: String?, aspectRatio: String, theme: String)
    case loopVideo(repeatCount: Int)
    case classifyImages
    case createAppIconSet
    case addVideoTextOverlay(text: String, position: String)
    case stitchImagesVertically(format: ThumbnailImageFormatChoice)
    case encryptPDF(password: String)
    case createRingtoneM4R(startSeconds: Double, durationSeconds: Double)
    case createScreenshotMockup(theme: String)
    case batchRenameFiles(prefix: String?, suffix: String?, startNumber: Int, lowercaseSlug: Bool)
    case decryptPDF(password: String)
    case splitVideoIntoEqualClips(segmentCount: Int)
    case createImageContactSheetPDF(columns: Int)
    case synthesizeSpeechAudio(text: String, languageCode: String?)
    case computeFileChecksums
    case inspectPhotoEXIF
    case inspectStreams
    case compareVideoQualitySSIM
    case autoCropBlackBars
    case losslessSegmentSplit(segmentSeconds: Int)
    case createPrivacySafeImages(mosaicFaces: Bool)
    case proAutoEnhanceImages
    case enhanceVoiceClarity
    case trimImageMargins
    case analyzePhotoQuality
    case separateImageSubjects
    case analyzeAudioSpectrum
    case convertDocumentToMarkdown
    case translateFileWithAppleTranslation(targetLanguage: String, bilingualSubtitles: Bool)
    case generateImagePlaygroundArt(concept: String, style: String)
    case tagContentWithAppleIntelligence
    case extractStructuredDocumentJSON
    case generateMediaChaptersAndBrief
    case applyStudioPortraitBackdrop(style: String)
    case compareDocumentsWithAI
    case applySelectiveColorPop
    case auditDocumentRisksAndActions
    case generateSocialCropPack
    case draftShareMessage(toneHint: String?)
    case enhanceCleanDocumentScan(monochrome: Bool)
    case extractCalendarEventFromContent
    case generateSmartVideoThumbnailPack(count: Int)
    case generateInteractiveStudySheetHTML
    case applyCinematicDepthFocus(blurRadius: Double)
    case generateDepthCoverPoster(headline: String?, subtitle: String?)
    case generateInteractiveBriefingHTML
    case generateProductStudioPackshot(style: String)
    case extractExpenseLedgerCSV
    case createAudiogramQuoteVideo
    case generateInteractiveDataDashboardHTML
    case generateTravelPhotoJournalHTML
    case generateBrandColorSystemHTML
    case generateInteractivePodcastShowNotesHTML
    case generateInteractiveVideoStoryboardHTML
    case generateUIDesignAuditHTML
    case extractSoundEventHighlightClip(targetSoundHint: String?)
    case generateSpatialParallaxCardHTML
    case generateInteractiveKnowledgeGraphHTML
    case generateSpokenAudioBriefing
    case generateSpatial3DUSDZ
    case generateTwoHostAIPodcast
    case generateGeospatialRouteGPX
    case generateCodeArchitectureBlueprintHTML
    case vectorizeImageToSVG(colorLayers: Int)
    case publishEBookEPUB
    case extractCinematicLUT
    case applyColorLUT(intensity: Double)
    case createBeatSyncedVisualizerVideo
    case generateInteractiveKanbanHTML
    case transcribeAudioToMIDI
    case renderMIDIToAudio(timbre: String)
    case separateAudioStems(mode: String)
    case renderSpatial3DAudio(preset: String)
    case createDepthParallaxVideo(motionStyle: String)
    case generateFontSpecimenStudio
    case synthesizeMultiDocumentResearchMatrix
    case generateHapticPatternAHAP(preset: String)
    case createDynamicAppearanceWallpaperHEIC
    case analyzeBodyPoseBiomechanics(style: String)
    case createSyncedLyricVideo(aspect: String)
    case convertToLRCLyrics
    case masterOrStyleAudio(preset: String, targetLUFS: Double)
    case exportSQLiteStudioReport(format: String, tableFilter: String?)
    case extractColorSwatchASE(swatchCount: Int)
    case developCameraRAW(preset: String, exposureEV: Double, outputFormat: String)
    case createWalletPassPKPass(styleHint: String?, titleHint: String?, promptContext: String?)
    case generateMusicXMLScore(titleHint: String?, transposeSemitones: Int)
    case generateAnkiFlashcardDeck(deckTitle: String?, cardCount: Int, promptTopic: String?)
    case createComputationalLongExposure(mode: String, frameCount: Int, stabilize: Bool)
    case generateUnifiedDiffPatch(contextLines: Int)
    case convertOrAuditPlistOrCatalog(targetFormat: String)
    case createOrConvertExcelXLSX(targetFormat: String, titleHint: String?, promptTopic: String?)
    case createOrConvertWordDOCX(targetFormat: String, titleHint: String?, promptTopic: String?)
    case encryptOrDecryptVault(mode: String, passphrase: String?, hint: String?)
    case applyOrInspectInvisibleImageSeal(mode: String, message: String?, author: String?)
    case inspectOrConvertCertificate(targetFormat: String)
    case processOrCreateJupyterNotebook(targetFormat: String, promptTopic: String?)
    case processEmailEML(mode: String)
    case analyzeAudioSpectrogram(colorMap: String, scale: String)
    case createOrInspectComicCBZ(titleHint: String?, isMangaRTL: Bool)
    case createOrInspectMermaidDiagram(diagramType: String, promptTopic: String?)
    case convertStructuredConfig(targetFormat: String)
    case createOrConvertPresentationPPTX(targetFormat: String, theme: String, slideCount: Int, titleHint: String?, promptTopic: String?)
    case generateOrConvertChordPro(targetFormat: String, transposeSemitones: Int, titleHint: String?, promptTopic: String?)
    case createOrConvertMindMapOPML(targetFormat: String, titleHint: String?, promptTopic: String?)
    case extractOrConvertBibliography(targetFormat: String, citationStyle: String, promptTopic: String?)
    case auditOrSanitizeHARTrace(mode: String)
    case inspectOrConvertICCProfile(mode: String, targetProfileName: String)
    case generateOrConvertLaTeX(targetFormat: String, titleHint: String?, promptTopic: String?)
    case buildOrParseRSSFeed(targetFormat: String, titleHint: String?, authorHint: String?, promptTopic: String?)
    case sculptImageTo3DSTL(mode: String, widthMM: Double, maxDepthMM: Double, isolateSubject: Bool)
    case createOrEnhanceSubtitles(mode: String, targetFormat: String, targetLanguage: String?, shiftSeconds: Double, promptTopic: String?)
    case createOrConvertExcalidrawDiagram(targetFormat: String, promptTopic: String?)
    case createOrInspectConfigSpec(mode: String, targetFormat: String, promptTopic: String?)
    case analyzeOrGenerateGCode(promptTopic: String?)
    case extractOrGenerateDesignTokens(targetFormat: String, promptTopic: String?)
    case createOrCustomizeLottieAnimation(preset: String?, fps: Int, primaryHex: String?, promptTopic: String?)
    case synthesizeOrInspectMaterialX(finishHint: String?, promptTopic: String?)
    case createOrInspectDXFBlueprint(targetFormat: String, promptTopic: String?)
    case generateOrInspectGraphQLSchema(promptTopic: String?)
    case generateOrInspectMetalShader(styleHint: String?, promptTopic: String?)
    case createOrInspectMeshGradient(moodHint: String?, promptTopic: String?)
    case createOrInspectHTTPCollection(promptTopic: String?)
    case createOrInspectRegexLab(promptTopic: String?)
    case createOrInspectCronSchedule(promptTopic: String?)
    case createOrInspectProtobufSchema(promptTopic: String?)
    case createOrInspectParallaxCard(promptTopic: String?)
    case createOrInspectReceiptLedger(promptTopic: String?)
    case createOrInspectBeatGrid(promptTopic: String?)
    case createOrInspectSQLSchema(promptTopic: String?)
    case createOrInspectContrastLab(promptTopic: String?)
    case createOrInspectSoundscape(promptTopic: String?)
    case createOrInspectAppIconKit(promptTopic: String?)
    case createOrInspectTimeline(promptTopic: String?)
    case createOrInspectClauseXRay(promptTopic: String?)
    case createOrInspectKineticPoster(promptTopic: String?)
    case createOrInspectPhotoCoach(promptTopic: String?)
    case createOrInspectVocalIQ(promptTopic: String?)
    case createOrInspectStyleLab(promptTopic: String?)
    case createOrInspectDecisionMatrix(promptTopic: String?)
    case createOrInspectActionHub(promptTopic: String?)
    case createOrInspectBestShot(promptTopic: String?)
    case createOrInspectSoundRadar(promptTopic: String?)
    case createOrInspectPrivacyShield(promptTopic: String?)
    case createOrInspectPaceDirector(promptTopic: String?)
    case createOrInspectSemanticAtlas(promptTopic: String?)
    case createOrInspectCodeForge(promptTopic: String?)
    case createOrInspectDataScope(promptTopic: String?)
    case createOrInspectFaceCast(promptTopic: String?)
    case createOrInspectVideoHighlights(promptTopic: String?)
    case createOrInspectAudioID(promptTopic: String?)
    case createOrInspectTableForge(promptTopic: String?)
    case createOrInspectSpeechDiarize(promptTopic: String?)
    case createOrInspectRelightStudio(promptTopic: String?)
    case createOrInspectExifForensics(promptTopic: String?)
    case createOrInspectSpatialSoundstage(promptTopic: String?)
    case createOrInspectMathLab(promptTopic: String?)
    case createOrInspectSmartChapters(promptTopic: String?)
    case createOrInspectHarmonyLab(promptTopic: String?)
    case createOrInspectFileXRay(promptTopic: String?)
    case smartAutoRenameFiles
    case addPDFPageNumbers
    case generateDataChart(title: String, labels: [String], values: [Double], horizontal: Bool)
    case createCircularAvatar(size: Int)
    case convertStructuredData(targetFormat: String)
    case analyzeStructuredData(groupByColumn: String?, valueColumn: String?)
    case replaceTextInDocument(find: String, replaceWith: String, caseSensitive: Bool)
    case shiftSubtitleTiming(offsetSeconds: Double)
    case createPolaroidFrame(caption: String?)
    case convertImageToBase64DataURI
    case changeAudioSpeed(speedMultiplier: Double)
    case applyImageRoundedCorners(cornerRadiusPercent: Double)
    case applyVideoFilter(style: StudioImageFilterStyle)
    case createAnimatedGIFFromImages(frameDelaySeconds: Double)
    case createSplitScreenVideo
    case createPictureInPictureVideo(corner: String)
    case renderAudioWaveformPNG(title: String?)
    case extractZIPArchive
    case addVideoFadeInOut(fadeInSeconds: Double, fadeOutSeconds: Double)
    case createIntroTitleVideo(title: String, subtitle: String?, aspectRatio: String, theme: String, durationSeconds: Double)
    case mergeTextDocuments
    case splitImageIntoGrid(columns: Int, rows: Int)
    case stripSubtitleTimestamps
    case scanDocumentPerspective(enhanceContrast: Bool)
    case stitchImagesHorizontally(format: ThumbnailImageFormatChoice)
    case generateBarcode(content: String, symbology: String)
    case cropVideoToAspectRatio(aspectRatio: String)
    case normalizeAudioLoudness
    case redactSensitiveText(keywords: [String])
    case flipVideoHorizontally
    case trimAudioSilence
    case adjustImageColor(brightness: Double, contrast: Double, saturation: Double)
    case createBoomerangVideo
    case createDieCutStickers(borderWidth: Int)
    case crossfadeAudioClips(crossfadeSeconds: Double)
    case createDarkModePDF
    case watermarkImagesTiled(text: String)
    case createCalendarICS(title: String, startISO: String, endISO: String?, location: String?, notes: String?)
    case createContactVCard(fullName: String, organization: String?, title: String?, phone: String?, email: String?, website: String?, notes: String?)
    case createPDFTwoUpHandout
    case createTitleThumbnail(title: String, subtitle: String?)
    case createWiFiQRCodeCard(ssid: String, password: String?, security: String)
    case createImageBorderFrame(borderPercent: Double, colorHex: String)
    case overlayLogoOnVideo(corner: String)
    case createPassportIDPhotoSheet
    case stripPDFMetadata
    case createPresentationSlidesPDF(deckTitle: String, subtitle: String?, slideTitles: [String], slideBullets: [String], theme: String)
    case extractSignaturePNG
    case generatePieChart(title: String, labels: [String], values: [Double])
    case inspectZIPContents
    case signPDFWithImage(pageNumber: Int?, corner: String)
    case generateLineChart(title: String, labels: [String], values: [Double])
    case addPDFHeaderFooter(headerText: String?, footerText: String?)
    case burnSubtitlesOnVideo
    case createInvoicePDF(title: String, issuer: String?, client: String?, itemNames: [String], itemAmounts: [Double], currency: String, notes: String?)
    case compareTextDocuments
    case reverseVideo
    case createColoringPageLineArt
    case createChecklistPDF(title: String, items: [String], subtitle: String?)
    case loopAudio(repeatCount: Int)
    case blurImageBackground(blurRadius: Double)
    case createFlashcardsPDF(title: String, questions: [String], answers: [String])
    case extractVideoHighlightClip(clipDurationSeconds: Double)
    case createResumeProfilePDF(fullName: String, headline: String?, contactLine: String?, summary: String?, sectionTitles: [String], sectionBodies: [String])
    case overlayLogoOnImages(corner: String)
    case createSocialCarouselPNGs(slideHeadlines: [String], slideBodies: [String], theme: String)
    case splitAudioIntoEqualClips(segmentCount: Int)
    case createVisualBusinessCardPNG(fullName: String, title: String?, organization: String?, phone: String?, email: String?, website: String?, theme: String)
    case createCertificateAwardPDF(recipientName: String, awardTitle: String, descriptionText: String?, issuer: String?, dateText: String?)
    case applyImageDuotone(theme: String)
    case createMultiQRLinkCard(title: String, subtitle: String?, labels: [String], urls: [String], theme: String)
    case createTimelineInfographic(title: String, dates: [String], events: [String], theme: String)
    case applyImagePixelArt
    case prependPDFCoverPage(title: String, subtitle: String?, theme: String)
    case createComparisonMatrix(title: String, optionNames: [String], criteria: [String], rows: [String], theme: String)
    case createNotesTemplatePDF(title: String?, style: String, pageCount: Int)
    case applyImageVintageFilm
    case createWeeklyPlannerPDF(weekTitle: String?, theme: String)
    case createQuoteCardPNG(quote: String, author: String?, aspectRatio: String, theme: String)
    case applyImageComicArt
    case createMindMapDiagram(centralTopic: String, branches: [String], theme: String)
    case inspectPDFStructure
    case applyImageTiltShift
    case pickBestPhotos(topCount: Int)
    case straightenHorizon
    case highlightPDFKeywords(keywords: [String])
    case classifyAudioSounds
    case findSimilarPhotos(maxDistance: Float)
    case detectVideoScenes(sensitivity: Float, exportKeyframes: Bool)
    case extractTableToCSV
    case makeSearchablePDF
    case upscaleImages(scaleFactor: Double, denoise: Bool)
    case removeVideoSilence
    case stripMetadata(format: ThumbnailImageFormatChoice)
    case compressVideoToTargetSize(targetMB: Double)
    case createGIF(resolution: MediaResolutionChoice, fps: VideoFrameRateChoice, speed: GIFSpeedChoice)
    case remuxVideo(container: RemuxContainerChoice)
    case extractAudio(format: AudioOutputFormatChoice)
    case compareFiles
    case checkCompatibility(targetFormat: String)
    case extractAnimatedImageFrames(maxFrames: Int)
    case redactSensitiveDocument
    case analyzeDocumentTextMetrics
    case stampPhotoDateOverlay(customDateText: String?)
    case analyzeDocumentSentiment
    case inspectBatch
    case convertMixedBatch(videoFormat: VideoOutputFormatChoice, imageFormat: ImageOutputFormatChoice, audioFormat: AudioOutputFormatChoice)
    case runCustomFFmpeg(request: StudioCustomFFmpegRequest)
    case smartConvert

    /// Returns `false` for standalone creation actions that work with zero attached files.
    nonisolated var requiresInputFiles: Bool {
        switch self {
        case .generateQRCode,
             .createGradientPoster,
             .synthesizeSpeechAudio,
             .generateDataChart,
             .createIntroTitleVideo,
             .generateBarcode,
             .createCalendarICS,
             .createContactVCard,
             .createWiFiQRCodeCard,
             .createPresentationSlidesPDF,
             .generatePieChart,
             .generateLineChart,
             .createInvoicePDF,
             .createChecklistPDF,
             .createFlashcardsPDF,
             .createResumeProfilePDF,
             .createSocialCarouselPNGs,
             .createVisualBusinessCardPNG,
             .createCertificateAwardPDF,
             .createMultiQRLinkCard,
             .createTimelineInfographic,
             .createComparisonMatrix,
             .createNotesTemplatePDF,
             .createWeeklyPlannerPDF,
             .createQuoteCardPNG,
             .createMindMapDiagram,
             .generateImagePlaygroundArt,
             .generateAnkiFlashcardDeck,
             .createWalletPassPKPass,
             .createOrConvertExcelXLSX,
             .createOrConvertWordDOCX,
             .createOrInspectMermaidDiagram,
             .createOrConvertPresentationPPTX,
             .generateOrConvertChordPro,
             .createOrConvertMindMapOPML,
             .extractOrConvertBibliography,
             .inspectOrConvertICCProfile,
             .generateOrConvertLaTeX,
             .buildOrParseRSSFeed,
             .createOrEnhanceSubtitles,
             .createOrConvertExcalidrawDiagram,
             .createOrInspectConfigSpec,
             .analyzeOrGenerateGCode,
             .extractOrGenerateDesignTokens,
             .createOrCustomizeLottieAnimation,
             .synthesizeOrInspectMaterialX,
             .createOrInspectDXFBlueprint,
             .generateOrInspectGraphQLSchema,
             .generateOrInspectMetalShader,
             .createOrInspectMeshGradient,
             .createOrInspectHTTPCollection,
             .createOrInspectRegexLab,
             .createOrInspectCronSchedule,
             .createOrInspectProtobufSchema,
             .createOrInspectParallaxCard,
             .createOrInspectReceiptLedger,
             .createOrInspectBeatGrid,
             .createOrInspectSQLSchema,
             .createOrInspectContrastLab,
             .createOrInspectSoundscape,
             .createOrInspectAppIconKit,
             .createOrInspectTimeline,
             .createOrInspectClauseXRay,
             .createOrInspectKineticPoster,
             .createOrInspectPhotoCoach,
             .createOrInspectVocalIQ,
             .createOrInspectStyleLab,
             .createOrInspectDecisionMatrix,
             .createOrInspectActionHub,
             .createOrInspectBestShot,
             .createOrInspectSoundRadar,
             .createOrInspectPrivacyShield,
             .createOrInspectPaceDirector,
             .createOrInspectSemanticAtlas,
             .createOrInspectCodeForge,
             .createOrInspectDataScope,
             .createOrInspectFaceCast,
             .createOrInspectVideoHighlights,
             .createOrInspectAudioID,
             .createOrInspectTableForge,
             .createOrInspectSpeechDiarize,
             .createOrInspectRelightStudio,
             .createOrInspectExifForensics,
             .createOrInspectSpatialSoundstage,
             .createOrInspectMathLab,
             .createOrInspectSmartChapters,
             .createOrInspectHarmonyLab,
             .createOrInspectFileXRay:
            return false
        default:
            return true
        }
    }

    nonisolated var progressLabel: String {
        switch self {
        case .removeBackground: String(localized: "Removing background with Vision…")
        case .extractTextOCR: String(localized: "Extracting text with Vision OCR…")
        case .pickBestThumbnail: String(localized: "Scoring frames with Vision Aesthetics…")
        case .extractMultipleFrames: String(localized: "Extracting video frames…")
        case .smartCrop: String(localized: "Smart-cropping around subject…")
        case .trimVideo: String(localized: "Trimming video clip…")
        case .changeVideoSpeed: String(localized: "Adjusting video playback speed…")
        case .mergeVideoClips: String(localized: "Merging video clips…")
        case .muteVideo: String(localized: "Removing audio track…")
        case .muxVideoAndAudio: String(localized: "Combining video and audio tracks…")
        case let .applyImageFilter(style): String(localized: "Applying \(style.displayLabel) filter…")
        case let .rotateOrFlipImages(_, flip): flip ? String(localized: "Flipping image…") : String(localized: "Rotating image…")
        case .resizeImages: String(localized: "Resizing and optimizing images…")
        case .applyPreset: String(localized: "Applying conversion preset…")
        case .transcribeSpeech: String(localized: "Transcribing speech on-device…")
        case .generateSubtitlesSRT: String(localized: "Generating SRT subtitles…")
        case .combineImagesToPDF: String(localized: "Building PDF document…")
        case .renderPDFToImages: String(localized: "Rendering PDF pages as images…")
        case .mergePDFs: String(localized: "Merging PDF documents…")
        case .extractPDFText: String(localized: "Extracting text from PDF…")
        case .compressPDF: String(localized: "Compressing PDF document…")
        case .createImageCollage: String(localized: "Composing photo collage…")
        case .watermarkImages: String(localized: "Applying watermark to images…")
        case .createSlideshowVideo: String(localized: "Rendering 1080p photo slideshow video…")
        case .mergeAudioClips: String(localized: "Merging audio clips…")
        case .trimAudio: String(localized: "Trimming audio clip…")
        case .rotateVideo: String(localized: "Rotating video…")
        case let .extractPDFPages(_, _, split): split ? String(localized: "Splitting PDF pages…") : String(localized: "Extracting PDF pages…")
        case .createZIPArchive: String(localized: "Creating ZIP archive…")
        case .padImagesToAspectRatio: String(localized: "Fitting images to canvas…")
        case .adjustAudioVolume: String(localized: "Adjusting audio volume & fades…")
        case .blurFacesInImages: String(localized: "Detecting and blurring faces with Vision…")
        case .scanBarcodes: String(localized: "Scanning QR & barcodes with Vision…")
        case .generateQRCode: String(localized: "Generating high-res QR code…")
        case .createVideoStoryboard: String(localized: "Building video storyboard grid…")
        case .captureVideoFrameAt: String(localized: "Capturing video frame…")
        case .modifyPDFPages: String(localized: "Updating PDF pages…")
        case .readTextDocument: String(localized: "Reading attached text document…")
        case .extractColorPalette: String(localized: "Extracting dominant color palette…")
        case .reframeVideo: String(localized: "Reframing video aspect ratio on GPU…")
        case .watermarkPDF: String(localized: "Stamping watermark across PDF pages…")
        case .createWaveformVideo: String(localized: "Rendering audio waveform video…")
        case .mixBackgroundMusic: String(localized: "Mixing background music with video audio…")
        case .replaceImageBackgroundColor: String(localized: "Replacing background with solid color…")
        case .rotatePDFPages: String(localized: "Rotating PDF pages…")
        case .createSideBySideComparison: String(localized: "Creating side-by-side comparison…")
        case .createGradientPoster: String(localized: "Rendering gradient poster card…")
        case .loopVideo: String(localized: "Looping video clip…")
        case .classifyImages: String(localized: "Analyzing image scene with Vision…")
        case .createAppIconSet: String(localized: "Generating App Icon & Favicon set…")
        case .addVideoTextOverlay: String(localized: "Rendering video text overlay on GPU…")
        case .stitchImagesVertically: String(localized: "Stitching images vertically…")
        case .encryptPDF: String(localized: "Encrypting PDF with password…")
        case .createRingtoneM4R: String(localized: "Creating iPhone ringtone (.m4r)…")
        case .createScreenshotMockup: String(localized: "Framing screenshot mockup…")
        case .batchRenameFiles: String(localized: "Renaming files cleanly…")
        case .decryptPDF: String(localized: "Unlocking password-protected PDF…")
        case .splitVideoIntoEqualClips: String(localized: "Splitting video into equal clips…")
        case .createImageContactSheetPDF: String(localized: "Building photo contact-sheet PDF…")
        case .synthesizeSpeechAudio: String(localized: "Synthesizing spoken voiceover audio…")
        case .computeFileChecksums: String(localized: "Computing SHA-256 checksums…")
        case .inspectPhotoEXIF: String(localized: "Inspecting photo EXIF & GPS metadata…")
        case .inspectStreams: String(localized: "Inspecting FFmpeg streams, tracks, and chapters…")
        case .compareVideoQualitySSIM: String(localized: "Measuring SSIM & PSNR video quality…")
        case .autoCropBlackBars: String(localized: "Detecting and cropping black bars…")
        case let .losslessSegmentSplit(sec): String(localized: "Losslessly splitting every \(sec)s…")
        case .createPrivacySafeImages: String(localized: "Applying Privacy Shield (faces, text, GPS/EXIF)…")
        case .proAutoEnhanceImages: String(localized: "Auto-leveling horizon and enhancing color & clarity…")
        case .enhanceVoiceClarity: String(localized: "Enhancing spoken voice clarity on-device…")
        case .trimImageMargins: String(localized: "Auto-trimming outer image margins…")
        case .analyzePhotoQuality: String(localized: "Scoring photo aesthetics and composition with Vision…")
        case .separateImageSubjects: String(localized: "Separating foreground subjects with Vision…")
        case .analyzeAudioSpectrum: String(localized: "Analyzing audio loudness & spectrum with Accelerate…")
        case .convertDocumentToMarkdown: String(localized: "Parsing document layout & tables with Vision…")
        case let .translateFileWithAppleTranslation(_, bilingual):
            bilingual
                ? String(localized: "Creating bilingual subtitles with Apple Translation…")
                : String(localized: "Translating on-device with Apple Translation…")
        case .generateImagePlaygroundArt: String(localized: "Creating artwork with Image Playground…")
        case .tagContentWithAppleIntelligence: String(localized: "Extracting semantic topics & tags with Apple Intelligence…")
        case .extractStructuredDocumentJSON: String(localized: "Extracting structured JSON with Vision & Apple Intelligence…")
        case .generateMediaChaptersAndBrief: String(localized: "Generating timestamped chapters with Apple Intelligence…")
        case .applyStudioPortraitBackdrop: String(localized: "Compositing studio lighting backdrop with Vision…")
        case .compareDocumentsWithAI: String(localized: "Comparing documents with Vision & Apple Intelligence…")
        case .applySelectiveColorPop: String(localized: "Applying selective color pop with Vision…")
        case .auditDocumentRisksAndActions: String(localized: "Auditing document risks and obligations with Apple Intelligence…")
        case .generateSocialCropPack: String(localized: "Framing social crop pack with Vision Saliency…")
        case .draftShareMessage: String(localized: "Drafting ready-to-send message with Apple Intelligence…")
        case .enhanceCleanDocumentScan: String(localized: "Rectifying and enhancing document scan with Vision…")
        case .extractCalendarEventFromContent: String(localized: "Extracting calendar event with Apple Intelligence…")
        case .generateSmartVideoThumbnailPack: String(localized: "Scoring sharpest video hero frames with Vision AI…")
        case .generateInteractiveStudySheetHTML: String(localized: "Building interactive flashcards & quiz with Apple Intelligence…")
        case .applyCinematicDepthFocus: String(localized: "Rendering optical depth bokeh with Vision AI…")
        case .generateDepthCoverPoster: String(localized: "Composing depth-layered magazine cover with Vision AI…")
        case .generateInteractiveBriefingHTML: String(localized: "Building interactive executive briefing webpage with Apple Intelligence…")
        case .generateProductStudioPackshot: String(localized: "Rendering product studio packshot with Vision AI…")
        case .extractExpenseLedgerCSV: String(localized: "Extracting receipts & invoices into expense ledger CSV…")
        case .createAudiogramQuoteVideo: String(localized: "Rendering animated audiogram quote video with Apple Intelligence…")
        case .generateInteractiveDataDashboardHTML: String(localized: "Building interactive Liquid Glass data dashboard…")
        case .generateTravelPhotoJournalHTML: String(localized: "Mapping GPS & EXIF moments into an interactive travel photo journal…")
        case .generateBrandColorSystemHTML: String(localized: "Extracting WCAG brand color system & design tokens…")
        case .generateInteractivePodcastShowNotesHTML: String(localized: "Building interactive podcast show notes & searchable transcript…")
        case .generateInteractiveVideoStoryboardHTML: String(localized: "Detecting video scenes with Vision & building interactive storyboard…")
        case .generateUIDesignAuditHTML: String(localized: "Auditing UI hierarchy & WCAG contrast tokens with Vision…")
        case .extractSoundEventHighlightClip: String(localized: "Analyzing sound events with SoundAnalysis & extracting highlight clip…")
        case .generateSpatialParallaxCardHTML: String(localized: "Separating foreground subject & crafting 3D spatial parallax card…")
        case .generateInteractiveKnowledgeGraphHTML: String(localized: "Mapping entities & relationships into an interactive knowledge graph…")
        case .generateSpokenAudioBriefing: String(localized: "Writing briefing script & synthesizing spoken audio (.m4a)…")
        case .generateSpatial3DUSDZ: String(localized: "Sculpting 3D AR spatial diorama (.usdz) with Vision & SceneKit…")
        case .generateTwoHostAIPodcast: String(localized: "Scripting & recording two-host AI podcast dialogue (.m4a)…")
        case .generateGeospatialRouteGPX: String(localized: "Extracting GPS coordinates & plotting Apple Maps route (.gpx)…")
        case .generateCodeArchitectureBlueprintHTML: String(localized: "Mapping code symbols & building interactive architecture blueprint…")
        case .vectorizeImageToSVG: String(localized: "Tracing Vision contours & fitting smooth SVG Bézier curves…")
        case .publishEBookEPUB: String(localized: "Designing editorial cover & packaging Apple Books eBook (.epub)…")
        case .extractCinematicLUT: String(localized: "Analyzing color zones & synthesizing 17×17×17 3D LUT (.cube)…")
        case .applyColorLUT: String(localized: "Applying 3D color LUT via Metal CoreImage…")
        case .createBeatSyncedVisualizerVideo: String(localized: "Computing 32-band Accelerate FFT spectrum & rendering beat visualizer…")
        case .generateInteractiveKanbanHTML: String(localized: "Structuring action items & decisions into an interactive Kanban board…")
        case .transcribeAudioToMIDI: String(localized: "Analyzing harmonic pitch & chords via Accelerate FFT into MIDI (.mid)…")
        case .renderMIDIToAudio: String(localized: "Synthesizing stereo studio piano audio (.m4a) from MIDI score…")
        case .separateAudioStems: String(localized: "Separating vocal & instrumental stems via Accelerate STFT…")
        case .renderSpatial3DAudio: String(localized: "Rendering 3D HRTF binaural spatial audio via AVAudioEnvironmentNode…")
        case .createDepthParallaxVideo: String(localized: "Lifting Vision depth layers & rendering 2.5D motion video (.mp4)…")
        case .generateFontSpecimenStudio: String(localized: "Inspecting CoreText metrics & building interactive Type Specimen…")
        case .synthesizeMultiDocumentResearchMatrix: String(localized: "Cross-referencing documents with NLEmbedding & FoundationModels…")
        case .generateHapticPatternAHAP: String(localized: "Analyzing spectral flux & bass transients into CoreHaptics (.ahap)…")
        case .createDynamicAppearanceWallpaperHEIC: String(localized: "Synthesizing & packaging dynamic Light/Dark HEIC wallpaper…")
        case .analyzeBodyPoseBiomechanics: String(localized: "Detecting 19-joint Vision body pose & rendering angle HUD…")
        case .createSyncedLyricVideo: String(localized: "Rendering Liquid Glass synced lyric video (.mp4)…")
        case .convertToLRCLyrics: String(localized: "Formatting timestamped synced lyrics (.lrc)…")
        case .masterOrStyleAudio: String(localized: "Running offline AVAudioEngine EQ, reverb & true-peak limiter…")
        case .exportSQLiteStudioReport: String(localized: "Inspecting SQLite3 schema & exporting structured rows…")
        case .extractColorSwatchASE: String(localized: "Clustering colors & encoding binary Adobe Swatch (.ase)…")
        case .developCameraRAW: String(localized: "Developing Camera RAW sensor data through CIRAWFilter Metal pipeline…")
        case .createWalletPassPKPass: String(localized: "Assembling Apple Wallet pass (.pkpass) & SHA-1 manifest…")
        case .generateMusicXMLScore: String(localized: "Engraving quantized MusicXML 4.0 digital sheet score…")
        case .generateAnkiFlashcardDeck: String(localized: "Synthesizing spaced-repetition cards & compiling Anki (.apkg)…")
        case .createComputationalLongExposure: String(localized: "Aligning frames via Vision & stacking through Accelerate vDSP…")
        case .generateUnifiedDiffPatch: String(localized: "Computing POSIX unified diff hunks (.diff)…")
        case .convertOrAuditPlistOrCatalog: String(localized: "Inspecting Apple Property List / String Catalog structure…")
        case .createOrConvertExcelXLSX: String(localized: "Compiling styled OpenXML Excel workbook (.xlsx)…")
        case .createOrConvertWordDOCX: String(localized: "Building styled OpenXML Word document (.docx)…")
        case .encryptOrDecryptVault: String(localized: "Deriving PBKDF2-SHA256 key & running AES-256-GCM vault cipher…")
        case .applyOrInspectInvisibleImageSeal: String(localized: "Embedding / verifying SHA-256 invisible image provenance seal…")
        case .inspectOrConvertCertificate: String(localized: "Auditing X.509 SSL/TLS certificate via Apple Security…")
        case .processOrCreateJupyterNotebook: String(localized: "Processing Jupyter Notebook (.ipynb) cells & outputs…")
        case .processEmailEML: String(localized: "Decoding RFC 5322 MIME email & auth headers…")
        case .analyzeAudioSpectrogram: String(localized: "Running Accelerate vDSP FFT forensic spectrogram…")
        case .createOrInspectComicCBZ: String(localized: "Assembling .cbz comic / manga archive & ComicInfo.xml…")
        case .createOrInspectMermaidDiagram: String(localized: "Synthesizing offline interactive Mermaid diagram (.mmd)…")
        case .convertStructuredConfig: String(localized: "Transcoding YAML / TOML / JSON structured configuration…")
        case .createOrConvertPresentationPPTX: String(localized: "Compiling 16:9 OpenXML PowerPoint deck (.pptx)…")
        case .generateOrConvertChordPro: String(localized: "Analyzing chords & building playable ChordPro sheet (.cho)…")
        case .createOrConvertMindMapOPML: String(localized: "Synthesizing hierarchical OPML 2.0 mind map (.opml)…")
        case .extractOrConvertBibliography: String(localized: "Extracting & formatting academic references (.bib / .ris)…")
        case .auditOrSanitizeHARTrace: String(localized: "Auditing & sanitizing HTTP Archive network trace (.har)…")
        case .inspectOrConvertICCProfile: String(localized: "Inspecting ICC color profile & CIE 1931 gamut…")
        case .generateOrConvertLaTeX: String(localized: "Compiling scientific LaTeX document (.tex)…")
        case .buildOrParseRSSFeed: String(localized: "Building / parsing RSS 2.0 & Atom feed…")
        case .sculptImageTo3DSTL: String(localized: "Sculpting watertight 3D-printable STL relief mesh…")
        case .createOrEnhanceSubtitles: String(localized: "Crafting bilingual & SoundAnalysis SDH captions…")
        case .createOrConvertExcalidrawDiagram: String(localized: "Sketching interactive Excalidraw architecture board…")
        case .createOrInspectConfigSpec: String(localized: "Analyzing OpenAPI 3.1 & zero-trust config spec…")
        case .analyzeOrGenerateGCode: String(localized: "Simulating 3D printer G-Code layer toolpaths…")
        case .extractOrGenerateDesignTokens: String(localized: "Extracting W3C Design Tokens & WCAG contrast…")
        case .createOrCustomizeLottieAnimation: String(localized: "Synthesizing 60fps Lottie vector motion…")
        case .synthesizeOrInspectMaterialX: String(localized: "Synthesizing RealityKit MaterialX 3D PBR shader…")
        case .createOrInspectDXFBlueprint: String(localized: "Drafting precision 2D CAD DXF blueprint…")
        case .generateOrInspectGraphQLSchema: String(localized: "Compiling GraphQL SDL schema & queries…")
        case .generateOrInspectMetalShader: String(localized: "Compiling SwiftUI stitchable Apple Metal shader…")
        case .createOrInspectMeshGradient: String(localized: "Synthesizing 3×3 SwiftUI MeshGradient palette…")
        case .createOrInspectHTTPCollection: String(localized: "Building interactive HTTP & cURL playground…")
        case .createOrInspectRegexLab: String(localized: "Compiling & verifying on-device Regex pattern…")
        case .createOrInspectCronSchedule: String(localized: "Calculating Cron schedule & next run timeline…")
        case .createOrInspectProtobufSchema: String(localized: "Synthesizing proto3 Protocol Buffers schema…")
        case .createOrInspectParallaxCard: String(localized: "Separating Vision subject & 3D parallax depth…")
        case .createOrInspectReceiptLedger: String(localized: "Extracting line items with Apple Vision OCR…")
        case .createOrInspectBeatGrid: String(localized: "Analyzing audio tempo & synthesizing beat grid…")
        case .createOrInspectSQLSchema: String(localized: "Designing relational SQL tables & SwiftData models…")
        case .createOrInspectContrastLab: String(localized: "Computing WCAG 2.1 contrast & color vision audit…")
        case .createOrInspectSoundscape: String(localized: "Synthesizing 4-layer procedural ambient soundscape…")
        case .createOrInspectAppIconKit: String(localized: "Crafting adaptive Liquid Glass app icon & brand kit…")
        case .createOrInspectTimeline: String(localized: "Extracting chronological milestones with NaturalLanguage…")
        case .createOrInspectClauseXRay: String(localized: "Running on-device contract clause risk X-Ray…")
        case .createOrInspectKineticPoster: String(localized: "Choreographing live kinetic typography motion poster…")
        case .createOrInspectPhotoCoach: String(localized: "Scoring photo aesthetics, Vision saliency & horizon…")
        case .createOrInspectVocalIQ: String(localized: "Measuring audio LUFS & 5-band vDSP EQ spectrum…")
        case .createOrInspectStyleLab: String(localized: "Analyzing NaturalLanguage cadence & morphing tones…")
        case .createOrInspectDecisionMatrix: String(localized: "Synthesizing weighted trade-off decision matrix…")
        case .createOrInspectActionHub: String(localized: "Extracting meeting decisions, owners & follow-ups…")
        case .createOrInspectBestShot: String(localized: "Scoring burst sharpness, faces & Vision 26 lens smudge…")
        case .createOrInspectSoundRadar: String(localized: "Classifying 300+ sound events with SoundAnalysis…")
        case .createOrInspectPrivacyShield: String(localized: "Auditing EXIF GPS, PII & metadata forensics…")
        case .createOrInspectPaceDirector: String(localized: "Analyzing video 3s hook, cuts & pacing rhythm…")
        case .createOrInspectSemanticAtlas: String(localized: "Computing NLEmbedding semantic document similarity…")
        case .createOrInspectCodeForge: String(localized: "Executing sandboxed JavaScriptCore transform…")
        case .createOrInspectDataScope: String(localized: "Profiling DataFrame correlations & outliers with TabularData…")
        case .createOrInspectFaceCast: String(localized: "Grouping faces with MediaIntelligence & Vision…")
        case .createOrInspectVideoHighlights: String(localized: "Analyzing video highlights & KeyFrame with MediaIntelligence…")
        case .createOrInspectAudioID: String(localized: "Fingerprinting audio tracks with ShazamKit & vDSP…")
        case .createOrInspectTableForge: String(localized: "Extracting live editable table with Vision OCR…")
        case .createOrInspectSpeechDiarize: String(localized: "Diarizing speakers with Speech & vDSP…")
        case .createOrInspectRelightStudio: String(localized: "Sculpting 3D light stage with Vision & CoreImage…")
        case .createOrInspectExifForensics: String(localized: "Inspecting camera EXIF telemetry & privacy…")
        case .createOrInspectSpatialSoundstage: String(localized: "Building 3D HRTF spatial soundstage…")
        case .createOrInspectMathLab: String(localized: "Solving equation & verifying live with JavaScriptCore…")
        case .createOrInspectSmartChapters: String(localized: "Detecting acoustic chapter boundaries with vDSP…")
        case .createOrInspectHarmonyLab: String(localized: "Extracting perceptual color harmonies & tokens…")
        case .createOrInspectFileXRay: String(localized: "Running forensic file X-Ray & SHA-256 audit…")
        case .smartAutoRenameFiles: String(localized: "Analyzing content & dates for smart file rename…")
        case .addPDFPageNumbers: String(localized: "Adding page numbers to PDF…")
        case .generateDataChart: String(localized: "Rendering data chart PNG…")
        case .createCircularAvatar: String(localized: "Creating circular avatar PNG…")
        case .convertStructuredData: String(localized: "Converting structured data…")
        case .analyzeStructuredData: String(localized: "Analyzing dataset statistics…")
        case .replaceTextInDocument: String(localized: "Replacing text across document…")
        case .shiftSubtitleTiming: String(localized: "Shifting subtitle timestamps…")
        case .createPolaroidFrame: String(localized: "Framing Polaroid print card…")
        case .convertImageToBase64DataURI: String(localized: "Encoding image as Base64 Data URI…")
        case .changeAudioSpeed: String(localized: "Adjusting audio playback speed…")
        case .applyImageRoundedCorners: String(localized: "Rounding image corners…")
        case let .applyVideoFilter(style): String(localized: "Applying \(style.displayLabel) filter to video on GPU…")
        case .createAnimatedGIFFromImages: String(localized: "Building animated GIF from images…")
        case .createSplitScreenVideo: String(localized: "Composing split-screen comparison video…")
        case .createPictureInPictureVideo: String(localized: "Composing Picture-in-Picture video…")
        case .renderAudioWaveformPNG: String(localized: "Rendering audio waveform PNG…")
        case .extractZIPArchive: String(localized: "Extracting ZIP archive…")
        case .addVideoFadeInOut: String(localized: "Applying cinematic video & audio fades…")
        case .createIntroTitleVideo: String(localized: "Rendering typography intro title video…")
        case .mergeTextDocuments: String(localized: "Merging text documents…")
        case .splitImageIntoGrid: String(localized: "Splitting image into grid tiles…")
        case .stripSubtitleTimestamps: String(localized: "Stripping subtitle timestamps…")
        case .scanDocumentPerspective: String(localized: "Scanning and straightening document with Vision…")
        case .stitchImagesHorizontally: String(localized: "Stitching images horizontally…")
        case .generateBarcode: String(localized: "Generating high-res barcode…")
        case .cropVideoToAspectRatio: String(localized: "Cropping video to aspect ratio on GPU…")
        case .normalizeAudioLoudness: String(localized: "Normalizing audio loudness…")
        case .redactSensitiveText: String(localized: "Redacting sensitive text with Vision…")
        case .flipVideoHorizontally: String(localized: "Flipping video horizontally on GPU…")
        case .trimAudioSilence: String(localized: "Detecting and trimming audio silence…")
        case .adjustImageColor: String(localized: "Adjusting image color and exposure…")
        case .createBoomerangVideo: String(localized: "Rendering Boomerang loop video…")
        case .createDieCutStickers: String(localized: "Creating die-cut white-bordered stickers…")
        case .crossfadeAudioClips: String(localized: "Crossfading and merging audio clips…")
        case .createDarkModePDF: String(localized: "Converting PDF to Dark Mode…")
        case .watermarkImagesTiled: String(localized: "Applying full-canvas proof watermark…")
        case .createCalendarICS: String(localized: "Generating Apple Calendar (.ics) invite…")
        case .createContactVCard: String(localized: "Creating Apple Contacts (.vcf) card…")
        case .createPDFTwoUpHandout: String(localized: "Building 2-up handout PDF…")
        case .createTitleThumbnail: String(localized: "Designing cover thumbnail…")
        case .createWiFiQRCodeCard: String(localized: "Generating Wi-Fi QR card…")
        case .createImageBorderFrame: String(localized: "Adding gallery border frame…")
        case .overlayLogoOnVideo: String(localized: "Compositing logo watermark on video…")
        case .createPassportIDPhotoSheet: String(localized: "Building 4×6 6-up ID photo sheet…")
        case .stripPDFMetadata: String(localized: "Scrubbing hidden PDF metadata…")
        case .createPresentationSlidesPDF: String(localized: "Rendering 16:9 presentation slide deck PDF…")
        case .extractSignaturePNG: String(localized: "Extracting transparent signature PNG…")
        case .generatePieChart: String(localized: "Rendering donut/pie chart PNG…")
        case .inspectZIPContents: String(localized: "Inspecting ZIP archive contents…")
        case .signPDFWithImage: String(localized: "Stamping signature onto PDF…")
        case .generateLineChart: String(localized: "Rendering trend line chart PNG…")
        case .addPDFHeaderFooter: String(localized: "Adding header & footer to PDF…")
        case .burnSubtitlesOnVideo: String(localized: "Burning synchronized subtitles onto video on GPU…")
        case .createInvoicePDF: String(localized: "Generating vector invoice/quote PDF…")
        case .compareTextDocuments: String(localized: "Comparing text files line-by-line…")
        case .reverseVideo: String(localized: "Reversing video playback…")
        case .createColoringPageLineArt: String(localized: "Converting photo to sketch line art…")
        case .createChecklistPDF: String(localized: "Generating printable checklist PDF…")
        case .loopAudio: String(localized: "Looping audio track seamlessly…")
        case .blurImageBackground: String(localized: "Blurring photo background with Vision depth cutout…")
        case .createFlashcardsPDF: String(localized: "Generating printable study flashcards PDF…")
        case .extractVideoHighlightClip: String(localized: "Scoring video frames for AI highlight clip…")
        case .createResumeProfilePDF: String(localized: "Generating vector profile/resume PDF…")
        case .overlayLogoOnImages: String(localized: "Stamping PNG logo watermark onto photo(s)…")
        case .createSocialCarouselPNGs: String(localized: "Designing 4:5 social carousel slides…")
        case .splitAudioIntoEqualClips: String(localized: "Splitting audio into equal clips…")
        case .createVisualBusinessCardPNG: String(localized: "Designing visual QR business card PNG…")
        case .createCertificateAwardPDF: String(localized: "Generating printable vector certificate PDF…")
        case .applyImageDuotone: String(localized: "Applying editorial duotone color grade…")
        case .createMultiQRLinkCard: String(localized: "Designing multi-QR link card PNG…")
        case .createTimelineInfographic: String(localized: "Rendering visual timeline roadmap PNG…")
        case .applyImagePixelArt: String(localized: "Converting photo into retro pixel art…")
        case .prependPDFCoverPage: String(localized: "Prepending styled cover page to PDF…")
        case .createComparisonMatrix: String(localized: "Rendering visual comparison matrix PNG…")
        case .createNotesTemplatePDF: String(localized: "Generating printable vector notes template PDF…")
        case .applyImageVintageFilm: String(localized: "Applying 35mm vintage film color grade & grain…")
        case .createWeeklyPlannerPDF: String(localized: "Generating printable weekly planner PDF…")
        case .createQuoteCardPNG: String(localized: "Designing editorial social quote card PNG…")
        case .applyImageComicArt: String(localized: "Converting photo into pop-art comic illustration…")
        case .createMindMapDiagram: String(localized: "Rendering radial mind map diagram PNG…")
        case .inspectPDFStructure: String(localized: "Inspecting PDF table of contents & structure…")
        case .applyImageTiltShift: String(localized: "Applying tilt-shift miniature depth-of-field…")
        case .pickBestPhotos: String(localized: "Ranking best photos with Vision Aesthetics…")
        case .straightenHorizon: String(localized: "Detecting & straightening horizon with Vision…")
        case .highlightPDFKeywords: String(localized: "Highlighting keywords across PDF pages…")
        case .classifyAudioSounds: String(localized: "Classifying sound events with SoundAnalysis…")
        case .findSimilarPhotos: String(localized: "Clustering similar photos with Vision FeaturePrint…")
        case .detectVideoScenes: String(localized: "Detecting video scene transitions with Vision…")
        case .extractTableToCSV: String(localized: "Extracting structured table into CSV with Vision OCR…")
        case .makeSearchablePDF: String(localized: "Embedding searchable Vision OCR text layer…")
        case .upscaleImages: String(localized: "Upscaling & denoising images on GPU…")
        case .removeVideoSilence: String(localized: "Detecting & cutting silent video pauses…")
        case .stripMetadata: String(localized: "Removing GPS & EXIF metadata…")
        case .compressVideoToTargetSize: String(localized: "Compressing video to target size…")
        case .createGIF: String(localized: "Creating animated GIF…")
        case .remuxVideo: String(localized: "Remuxing video container…")
        case .extractAudio: String(localized: "Extracting audio track…")
        case .compareFiles: String(localized: "Comparing media files…")
        case .checkCompatibility: String(localized: "Checking format compatibility…")
        case .extractAnimatedImageFrames: String(localized: "Extracting animated image frames…")
        case .redactSensitiveDocument: String(localized: "Redacting sensitive personal info…")
        case .analyzeDocumentTextMetrics: String(localized: "Analyzing document text metrics with NaturalLanguage…")
        case .stampPhotoDateOverlay: String(localized: "Stamping retro film capture date…")
        case .analyzeDocumentSentiment: String(localized: "Analyzing document sentiment & tone…")
        case .inspectBatch: String(localized: "Inspecting media files…")
        case .convertMixedBatch: String(localized: "Converting mixed media batch…")
        case let .runCustomFFmpeg(request): Self.customFFmpegProgressLabel(for: request)
        case .smartConvert: String(localized: "Running smart conversion…")
        }
    }

    private nonisolated static func customFFmpegProgressLabel(for request: StudioCustomFFmpegRequest) -> String {
        let ext = request.outputExtension.uppercased()
        if request.attachCoverArt {
            return String(localized: "Attaching cover art to \(ext)…")
        }
        if ["SRT", "VTT", "ASS"].contains(ext) {
            return String(localized: "Extracting \(ext) subtitles…")
        }
        if ["MP3", "M4A", "M4R", "WAV", "FLAC", "OPUS", "OGG", "AAC", "AIFF", "CAF", "AC3"].contains(ext) {
            return String(localized: "Extracting \(ext) audio…")
        }
        if request.subtitleCodec != nil || request.subtitleLanguage != nil {
            return String(localized: "Muxing subtitles into \(ext)…")
        }
        return String(localized: "Converting to \(ext)…")
    }

    nonisolated var shortLabel: String {
        let trimmed = progressLabel.trimmingCharacters(in: CharacterSet(charactersIn: "…. "))
        return trimmed.isEmpty ? progressLabel : trimmed
    }

    nonisolated var stepSymbol: String {
        switch self {
        case .removeBackground, .replaceImageBackgroundColor:
            "person.and.background.dotted"
        case .extractTextOCR, .extractTableToCSV:
            "text.viewfinder"
        case .pickBestThumbnail, .extractMultipleFrames, .captureVideoFrameAt, .createVideoStoryboard:
            "photo.badge.checkmark"
        case .smartCrop, .cropVideoToAspectRatio:
            "crop"
        case .trimVideo, .trimAudio, .trimAudioSilence, .removeVideoSilence, .splitVideoIntoEqualClips, .splitAudioIntoEqualClips:
            "scissors"
        case .changeVideoSpeed, .changeAudioSpeed:
            "forward.fill"
        case .mergeVideoClips, .muxVideoAndAudio, .detectVideoScenes:
            "film.stack"
        case .muteVideo:
            "speaker.slash.fill"
        case .applyImageFilter, .applyVideoFilter, .applyImageVintageFilm:
            "camera.filters"
        case .rotateOrFlipImages, .rotateVideo, .rotatePDFPages, .flipVideoHorizontally:
            "rotate.right"
        case .resizeImages, .padImagesToAspectRatio, .reframeVideo, .upscaleImages:
            "aspectratio"
        case .transcribeSpeech, .classifyAudioSounds:
            "waveform.badge.mic"
        case .generateSubtitlesSRT, .shiftSubtitleTiming, .burnSubtitlesOnVideo:
            "captions.bubble"
        case .combineImagesToPDF, .mergePDFs, .extractPDFText, .compressPDF, .extractPDFPages,
             .modifyPDFPages, .watermarkPDF, .encryptPDF, .decryptPDF, .addPDFPageNumbers,
             .createDarkModePDF, .createPDFTwoUpHandout, .stripPDFMetadata, .addPDFHeaderFooter,
             .prependPDFCoverPage, .inspectPDFStructure, .highlightPDFKeywords, .makeSearchablePDF:
            "doc.richtext"
        case .renderPDFToImages, .createImageCollage, .createImageContactSheetPDF, .splitImageIntoGrid:
            "rectangle.grid.2x2"
        case .createSlideshowVideo, .createGIF, .createAnimatedGIFFromImages, .createIntroTitleVideo,
             .extractVideoHighlightClip:
            "sparkles.tv"
        case .mergeAudioClips, .extractAudio, .adjustAudioVolume, .createWaveformVideo,
             .renderAudioWaveformPNG, .normalizeAudioLoudness, .crossfadeAudioClips, .synthesizeSpeechAudio:
            "waveform"
        case .createZIPArchive, .extractZIPArchive, .inspectZIPContents:
            "doc.zipper"
        case .blurFacesInImages, .redactSensitiveText, .stripMetadata:
            "hand.raised.shield"
        case .createPrivacySafeImages, .redactSensitiveDocument:
            "hand.raised.shield.fill"
        case .proAutoEnhanceImages:
            "wand.and.stars"
        case .enhanceVoiceClarity:
            "waveform.badge.mic"
        case .trimImageMargins:
            "crop"
        case .analyzePhotoQuality:
            "sparkles.rectangle.stack"
        case .separateImageSubjects:
            "square.on.square.dashed"
        case .analyzeAudioSpectrum:
            "waveform.path.ecg"
        case .convertDocumentToMarkdown:
            "doc.richtext"
        case .translateFileWithAppleTranslation:
            "translate"
        case .generateImagePlaygroundArt:
            "wand.and.stars"
        case .tagContentWithAppleIntelligence:
            "tag.fill"
        case .extractStructuredDocumentJSON:
            "curlybraces.square.fill"
        case .generateMediaChaptersAndBrief:
            "list.bullet.rectangle.portrait.fill"
        case .applyStudioPortraitBackdrop:
            "light.max"
        case .compareDocumentsWithAI:
            "doc.on.doc.fill"
        case .applySelectiveColorPop:
            "camera.filters"
        case .auditDocumentRisksAndActions:
            "checklist.checked"
        case .generateSocialCropPack:
            "aspectratio"
        case .draftShareMessage:
            "envelope.badge.fill"
        case .enhanceCleanDocumentScan:
            "doc.viewfinder.fill"
        case .extractCalendarEventFromContent:
            "calendar.badge.plus"
        case .generateSmartVideoThumbnailPack:
            "photo.stack.fill"
        case .generateInteractiveStudySheetHTML:
            "graduationcap.fill"
        case .applyCinematicDepthFocus:
            "camera.aperture"
        case .generateDepthCoverPoster:
            "magazine.fill"
        case .generateInteractiveBriefingHTML:
            "safari.fill"
        case .generateProductStudioPackshot:
            "shippingbox.fill"
        case .extractExpenseLedgerCSV:
            "tablecells.fill"
        case .createAudiogramQuoteVideo:
            "waveform.and.magnifyingglass"
        case .generateInteractiveDataDashboardHTML:
            "chart.bar.xaxis"
        case .generateTravelPhotoJournalHTML:
            "map.fill"
        case .generateBrandColorSystemHTML:
            "paintpalette.fill"
        case .generateInteractivePodcastShowNotesHTML:
            "mic.badge.waveform.fill"
        case .generateInteractiveVideoStoryboardHTML:
            "film.stack.fill"
        case .generateUIDesignAuditHTML:
            "paintbrush.pointed.fill"
        case .extractSoundEventHighlightClip:
            "waveform.badge.magnifyingglass"
        case .generateSpatialParallaxCardHTML:
            "cube.transparent.fill"
        case .generateInteractiveKnowledgeGraphHTML:
            "point.3.connected.trianglepath.dotted"
        case .generateSpokenAudioBriefing:
            "headphones.circle.fill"
        case .generateSpatial3DUSDZ:
            "arkit"
        case .generateTwoHostAIPodcast:
            "person.2.wave.2.fill"
        case .generateGeospatialRouteGPX:
            "map.fill"
        case .generateCodeArchitectureBlueprintHTML:
            "cpu.fill"
        case .vectorizeImageToSVG:
            "scribble.variable"
        case .publishEBookEPUB:
            "book.closed.fill"
        case .extractCinematicLUT:
            "cube.fill"
        case .applyColorLUT:
            "camera.filters"
        case .createBeatSyncedVisualizerVideo:
            "waveform.circle.fill"
        case .generateInteractiveKanbanHTML:
            "rectangle.split.3x1.fill"
        case .transcribeAudioToMIDI:
            "pianokeys.inverse"
        case .renderMIDIToAudio:
            "music.note"
        case .separateAudioStems:
            "slider.vertical.3"
        case .renderSpatial3DAudio:
            "airpodsmax"
        case .createDepthParallaxVideo:
            "cube.transparent.fill"
        case .generateFontSpecimenStudio:
            "textformat"
        case .synthesizeMultiDocumentResearchMatrix:
            "doc.text.magnifyingglass"
        case .generateHapticPatternAHAP:
            "iphone.radiowaves.left.and.right"
        case .createDynamicAppearanceWallpaperHEIC:
            "sun.horizon.fill"
        case .analyzeBodyPoseBiomechanics:
            "figure.walk.motion"
        case .createSyncedLyricVideo:
            "quote.bubble.fill"
        case .convertToLRCLyrics:
            "music.note.list"
        case .masterOrStyleAudio:
            "dial.high.fill"
        case .exportSQLiteStudioReport:
            "cylinder.split.1x2.fill"
        case .extractColorSwatchASE:
            "swatchpalette.fill"
        case .developCameraRAW:
            "camera.filters"
        case .createWalletPassPKPass:
            "wallet.pass.fill"
        case .generateMusicXMLScore:
            "music.quarternote.3"
        case .generateAnkiFlashcardDeck:
            "rectangle.stack.fill.badge.plus"
        case .createComputationalLongExposure:
            "camera.shutter.button.fill"
        case .generateUnifiedDiffPatch:
            "arrow.left.arrow.right.square.fill"
        case .convertOrAuditPlistOrCatalog:
            "list.bullet.rectangle.fill"
        case .createOrConvertExcelXLSX:
            "tablecells.fill"
        case .createOrConvertWordDOCX:
            "doc.text.fill"
        case .encryptOrDecryptVault:
            "lock.shield.fill"
        case .applyOrInspectInvisibleImageSeal:
            "checkmark.seal.fill"
        case .inspectOrConvertCertificate:
            "checkerboard.shield"
        case .processOrCreateJupyterNotebook:
            "book.pages.fill"
        case .processEmailEML:
            "envelope.open.fill"
        case .analyzeAudioSpectrogram:
            "waveform.path.ecg.rectangle.fill"
        case .createOrInspectComicCBZ:
            "books.vertical.fill"
        case .createOrInspectMermaidDiagram:
            "point.3.connected.trianglepath.dotted"
        case .convertStructuredConfig:
            "curlybraces.square.fill"
        case .createOrConvertPresentationPPTX:
            "rectangle.on.rectangle.angled"
        case .generateOrConvertChordPro:
            "guitars.fill"
        case .createOrConvertMindMapOPML:
            "circle.hexagongrid.fill"
        case .extractOrConvertBibliography:
            "text.book.closed.fill"
        case .auditOrSanitizeHARTrace:
            "network"
        case .inspectOrConvertICCProfile:
            "scope"
        case .generateOrConvertLaTeX:
            "function"
        case .buildOrParseRSSFeed:
            "dot.radiowaves.up.forward"
        case .sculptImageTo3DSTL:
            "cube.transparent.fill"
        case .createOrEnhanceSubtitles:
            "captions.bubble.fill"
        case .createOrConvertExcalidrawDiagram:
            "scribble.variable"
        case .createOrInspectConfigSpec:
            "slider.horizontal.below.square.filled.and.square"
        case .analyzeOrGenerateGCode:
            "cube.transparent.fill"
        case .extractOrGenerateDesignTokens:
            "paintpalette.fill"
        case .createOrCustomizeLottieAnimation:
            "sparkles.rectangle.stack.fill"
        case .synthesizeOrInspectMaterialX:
            "circle.hexagongrid.circle.fill"
        case .createOrInspectDXFBlueprint:
            "ruler.fill"
        case .generateOrInspectGraphQLSchema:
            "point.3.filled.connected.trianglepath.dotted"
        case .generateOrInspectMetalShader:
            "wand.and.rays"
        case .createOrInspectMeshGradient:
            "circle.grid.3x3.fill"
        case .createOrInspectHTTPCollection:
            "arrow.left.arrow.right.circle.fill"
        case .createOrInspectRegexLab:
            "text.magnifyingglass"
        case .createOrInspectCronSchedule:
            "clock.arrow.2.circlepath"
        case .createOrInspectProtobufSchema:
            "shippingbox.fill"
        case .createOrInspectParallaxCard:
            "square.stack.3d.forward.dottedline.fill"
        case .createOrInspectReceiptLedger:
            "receipt.fill"
        case .createOrInspectBeatGrid:
            "square.grid.4x3.fill"
        case .createOrInspectSQLSchema:
            "cylinder.split.1x2.fill"
        case .createOrInspectContrastLab:
            "circle.lefthalf.filled"
        case .createOrInspectSoundscape:
            "waveform.badge.magnifyingglass"
        case .createOrInspectAppIconKit:
            "app.badge.checkmark.fill"
        case .createOrInspectTimeline:
            "calendar.day.timeline.leading"
        case .createOrInspectClauseXRay:
            "doc.text.magnifyingglass"
        case .createOrInspectKineticPoster:
            "text.word.spacing"
        case .createOrInspectPhotoCoach:
            "camera.viewfinder"
        case .createOrInspectVocalIQ:
            "slider.vertical.3"
        case .createOrInspectStyleLab:
            "text.quote"
        case .createOrInspectDecisionMatrix:
            "scale.3d"
        case .createOrInspectActionHub:
            "checklist"
        case .createOrInspectBestShot:
            "crown.fill"
        case .createOrInspectSoundRadar:
            "waveform.badge.magnifyingglass"
        case .createOrInspectPrivacyShield:
            "lock.shield.fill"
        case .createOrInspectPaceDirector:
            "film.stack.fill"
        case .createOrInspectSemanticAtlas:
            "point.3.connected.trianglepath.dotted"
        case .createOrInspectCodeForge:
            "chevron.left.forwardslash.chevron.right"
        case .createOrInspectDataScope:
            "tablecells.badge.ellipsis"
        case .createOrInspectFaceCast:
            "person.2.crop.square.stack.fill"
        case .createOrInspectVideoHighlights:
            "sparkles.tv.fill"
        case .createOrInspectAudioID:
            "shazam.logo.fill"
        case .createOrInspectTableForge:
            "tablecells.fill"
        case .createOrInspectSpeechDiarize:
            "person.wave.2.fill"
        case .createOrInspectRelightStudio:
            "sun.max.fill"
        case .createOrInspectExifForensics:
            "camera.metering.matrix"
        case .createOrInspectSpatialSoundstage:
            "dot.radiowaves.left.and.right"
        case .createOrInspectMathLab:
            "function"
        case .createOrInspectSmartChapters:
            "list.bullet.rectangle.portrait.fill"
        case .createOrInspectHarmonyLab:
            "paintpalette.fill"
        case .createOrInspectFileXRay:
            "waveform.path.ecg.rectangle.fill"
        case .smartAutoRenameFiles:
            "text.badge.star"
        case .extractAnimatedImageFrames:
            "photo.stack.fill"
        case .analyzeDocumentTextMetrics:
            "text.magnifyingglass"
        case .stampPhotoDateOverlay:
            "calendar.badge.clock"
        case .analyzeDocumentSentiment:
            "face.smiling"
        case .scanBarcodes, .generateQRCode, .createMultiQRLinkCard:
            "qrcode"
        case .generateBarcode:
            "barcode"
        case .readTextDocument, .mergeTextDocuments, .stripSubtitleTimestamps, .replaceTextInDocument, .compareTextDocuments:
            "doc.plaintext"
        case .extractColorPalette, .applyImageDuotone:
            "paintpalette.fill"
        case .mixBackgroundMusic:
            "music.note.tv"
        case .loopVideo, .loopAudio, .createBoomerangVideo, .reverseVideo:
            "repeat"
        case .classifyImages, .pickBestPhotos, .findSimilarPhotos:
            "eye.fill"
        case .scanDocumentPerspective:
            "doc.viewfinder.fill"
        case .blurImageBackground, .applyImageTiltShift, .inspectPhotoEXIF:
            "camera.aperture"
        case .inspectStreams:
            "list.bullet.indent"
        case .compareVideoQualitySSIM:
            "checkmark.seal.fill"
        case .autoCropBlackBars:
            "crop"
        case .losslessSegmentSplit:
            "scissors"
        case .extractSignaturePNG, .signPDFWithImage:
            "signature"
        case .generateDataChart, .generatePieChart, .generateLineChart, .analyzeStructuredData:
            "chart.bar.fill"
        case .createCalendarICS, .createWeeklyPlannerPDF:
            "calendar"
        case .createContactVCard, .createVisualBusinessCardPNG:
            "person.crop.rectangle.fill"
        case .createPresentationSlidesPDF, .createFlashcardsPDF:
            "rectangle.on.rectangle.angled"
        case .createChecklistPDF:
            "checklist"
        case .createCertificateAwardPDF:
            "rosette"
        case .createMindMapDiagram:
            "point.3.connected.trianglepath.dotted"
        case .runCustomFFmpeg:
            "terminal.fill"
        default:
            "sparkles"
        }
    }
}
