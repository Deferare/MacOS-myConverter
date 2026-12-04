import AppIntents
import Foundation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 1. Composable Entity Query Intent (Chaining-Friendly, No Dialog)

struct GetQueuedMediaFilesIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Queued Files"
    static let description = IntentDescription(
        "Returns the list of media files currently loaded in the open MyConverter window, optionally filtered by media type (Video, Image, or Audio).",
        categoryName: "In-App Control",
        searchKeywords: ["queue", "list", "files", "loaded", "video", "image", "audio"],
        resultValueName: "Queued Media Files"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Media Type",
        description: "Optional media type filter (Video, Image, or Audio). Leave empty to return all queued files."
    )
    var mediaKind: MediaKindChoice?

    static var parameterSummary: some ParameterSummary {
        Summary("Get queued \(\.$mediaKind) files in MyConverter")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<[QueuedMediaFileEntity]> {
        let entities = QueuedMediaFileQuery.collectQueuedEntitiesOnMainActor(
            filterKind: mediaKind?.mediaKind
        )
        return .result(value: entities)
    }
}

// MARK: - 2. Composable Converted Output Export Intent (Chaining-Friendly, No Dialog)

struct GetConvertedFilesIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Converted Files"
    static let description = IntentDescription(
        "Returns the recently converted output files from the open MyConverter window so they can be shared, saved, or passed to another app.",
        categoryName: "In-App Control",
        searchKeywords: ["converted", "output", "result", "export", "share", "files"],
        resultValueName: "Converted Files"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Media Type",
        description: "Optional media type filter (Video, Image, or Audio). Leave empty to return all converted outputs."
    )
    var mediaKind: MediaKindChoice?

    static var parameterSummary: some ParameterSummary {
        Summary("Get converted \(\.$mediaKind) files from MyConverter")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> {
        guard let session = ActiveConverterSessionRegistry.shared.activeSession else {
            return .result(value: [])
        }
        let viewModel = session.viewModel
        let kinds = mediaKind.map { [$0.mediaKind] } ?? ContentViewModel.MediaKind.allCases
        var outputs: [IntentFile] = []

        for kind in kinds {
            let snapshot = kind.mediaStateSnapshot(in: viewModel)
            for url in snapshot.convertedURLs {
                let ext = url.pathExtension
                let contentType = UTType(filenameExtension: ext) ?? .item
                outputs.append(
                    IntentFile(
                        fileURL: url,
                        filename: url.lastPathComponent,
                        type: contentType
                    )
                )
            }
        }
        return .result(value: outputs)
    }
}

// MARK: - 3. Clear Current Queue Intent

struct ClearCurrentQueueIntent: AppIntent {
    static let title: LocalizedStringResource = "Clear Conversion Queue"
    static let description = IntentDescription(
        "Removes loaded files from the conversion queue in the open MyConverter window when no conversion is actively running.",
        categoryName: "In-App Control",
        searchKeywords: ["clear", "remove", "reset", "queue", "files"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Media Type",
        description: "Optional media type queue to clear (Video, Image, or Audio). Leave empty to clear the active tab."
    )
    var mediaKind: MediaKindChoice?

    static var parameterSummary: some ParameterSummary {
        Summary("Clear \(\.$mediaKind) queue in MyConverter")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        guard let session = ActiveConverterSessionRegistry.shared.activeSession else {
            let message = String(localized: "MyConverter is not currently open.")
            return .result(
                dialog: IntentDialog("\(message)"),
                view: SiriConversionSnippetView(
                    title: String(localized: "MyConverter"),
                    subtitle: message,
                    systemImage: "trash"
                )
            )
        }

        let viewModel = session.viewModel
        let targetKind = mediaKind?.mediaKind
            ?? ActiveConverterSessionRegistry.shared.resolveTargetKind(
                in: viewModel,
                activeTab: session.entry.selectedTab
            )

        if targetKind.isConversionBusy(in: viewModel) {
            let message = String(localized: "Cannot clear the queue while a conversion is running.")
            return .result(
                dialog: IntentDialog("\(message)"),
                view: SiriConversionSnippetView(
                    title: targetKind.converterTitle,
                    subtitle: message,
                    systemImage: "exclamationmark.triangle.fill",
                    tint: .orange
                )
            )
        }

        let count = targetKind.mediaStateSnapshot(in: viewModel).selectedFileCount
        guard count > 0 else {
            let message = String(localized: "The queue is already empty.")
            return .result(
                dialog: IntentDialog("\(message)"),
                view: SiriConversionSnippetView(
                    title: targetKind.converterTitle,
                    subtitle: message,
                    systemImage: "checkmark.circle",
                    tint: targetKind.liquidGlassTint
                )
            )
        }

        targetKind.clearSelectedSource(in: viewModel)
        let message = String(localized: "Cleared \(count) file(s) from the queue.")
        return .result(
            dialog: IntentDialog(full: "\(message)", supporting: "Queue cleared."),
            view: SiriConversionSnippetView(
                title: targetKind.converterTitle,
                subtitle: message,
                systemImage: "trash",
                tint: targetKind.liquidGlassTint
            )
        )
    }
}

// MARK: - 4. Open Specific Converter Tab Intent

struct OpenMediaTabIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Converter Tab"
    static let description = IntentDescription(
        "Opens MyConverter directly to the Video, Image, or Audio converter tab.",
        categoryName: "Navigation",
        searchKeywords: ["open", "tab", "video", "image", "audio", "converter"]
    )
    static let openAppWhenRun: Bool = true

    @Parameter(
        title: "Media Type",
        description: "Which converter tab to open (Video, Image, or Audio).",
        default: .video
    )
    var mediaKind: MediaKindChoice

    init() {
        self.mediaKind = .video
    }

    init(mediaKind: MediaKindChoice) {
        self.mediaKind = mediaKind
    }

    static var parameterSummary: some ParameterSummary {
        Summary("Open \(\.$mediaKind) converter in MyConverter")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        ActiveConverterSessionRegistry.shared.requestTabSelection(
            ConverterTab(kind: mediaKind.mediaKind)
        )
        return .result()
    }
}

struct OpenStudioTabIntent: AppIntent {
    static let title: LocalizedStringResource = "Open MyConverter Studio"
    static let description = IntentDescription(
        "Opens MyConverter directly to the Studio workspace where you can drop any media and run natural-language AI tasks.",
        categoryName: "Navigation",
        searchKeywords: ["open", "studio", "ai", "workspace", "siri", "natural language", "myconverter"]
    )
    static let openAppWhenRun: Bool = true

    static var parameterSummary: some ParameterSummary {
        Summary("Open Studio in MyConverter")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        ActiveConverterSessionRegistry.shared.requestTabSelection(.studio)
        return .result()
    }
}

// MARK: - 5. Open Specific Queued Media File (Spotlight & Onscreen Entity Deep-Link)

struct OpenQueuedMediaFileIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open Queued Media File"
    static let description = IntentDescription(
        "Opens MyConverter directly to the converter tab containing the selected queued or converted media file.",
        categoryName: "Navigation",
        searchKeywords: ["open", "file", "queued", "spotlight", "video", "image", "audio"]
    )

    @Parameter(
        title: "Queued File",
        description: "The queued media file to open in MyConverter."
    )
    var target: QueuedMediaFileEntity

    init() {}

    init(target: QueuedMediaFileEntity) {
        self.target = target
    }

    static var parameterSummary: some ParameterSummary {
        Summary("Open \(\.$target) in MyConverter")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        ActiveConverterSessionRegistry.shared.requestTabSelection(
            ConverterTab(kind: target.displayMediaKind.mediaKind)
        )
        return .result()
    }
}

// MARK: - 6. Convert Specific Queued / Onscreen Entities with Natural-Language Request

struct ConvertQueuedMediaFilesIntent: AppIntent {
    static let title: LocalizedStringResource = "Convert Queued Media Files"
    static let description = IntentDescription(
        "Applies an optional natural-language conversion instruction to one or more queued or onscreen MyConverter files and starts converting them.",
        categoryName: "In-App Control",
        searchKeywords: ["convert", "queued", "onscreen", "this", "file", "mp4", "gif", "webp", "mp3"]
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Queued Files",
        description: "One or more queued media files in MyConverter (including the file currently onscreen)."
    )
    var files: [QueuedMediaFileEntity]

    @Parameter(
        title: "Request",
        description: "Optional natural-language instruction such as 'to MP4 only' or 'compress for Discord'. Leave empty to use current settings."
    )
    var request: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Convert \(\.$files) in MyConverter") {
            \.$request
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent {
        guard let session = ActiveConverterSessionRegistry.shared.activeSession else {
            let message = String(localized: "MyConverter is not currently open.")
            return .result(
                dialog: IntentDialog("\(message)"),
                snippetIntent: ConversionControlSnippetIntent(
                    headline: String(localized: "MyConverter"),
                    detail: message,
                    tone: .warning
                )
            )
        }

        guard let firstEntity = files.first else {
            let message = String(localized: "No queued files were specified to convert.")
            return .result(
                dialog: IntentDialog("\(message)"),
                snippetIntent: ConversionControlSnippetIntent(
                    headline: String(localized: "MyConverter"),
                    detail: message,
                    tone: .warning
                )
            )
        }

        let viewModel = session.viewModel
        let targetKind = firstEntity.displayMediaKind.mediaKind
        let targetChoice = MediaKindChoice(kind: targetKind)
        let desiredTab = ConverterTab(kind: targetKind)
        if session.entry.selectedTab != desiredTab {
            session.entry.selectTab(desiredTab)
        }

        if targetKind.isConversionBusy(in: viewModel) {
            let message = String(localized: "A conversion is already running in \(targetKind.converterTitle).")
            return .result(
                dialog: IntentDialog("\(message)"),
                snippetIntent: ConversionControlSnippetIntent(
                    headline: targetKind.converterTitle,
                    detail: message,
                    mediaKind: targetChoice,
                    tone: .warning
                )
            )
        }

        var badges: [String] = []
        var summaryText = String(localized: "Started converting \(files.count) queued file(s).")
        var shouldStart = true

        if let trimmedRequest = request?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trimmedRequest.isEmpty {
            let applied = try await viewModel.applySmartPreset(prompt: trimmedRequest, for: targetKind)
            badges = applied.appliedBadges
            if applied.prefersStreamCopy && !badges.contains("Stream Copy") {
                badges.append("Stream Copy")
            }
            summaryText = applied.summary
            shouldStart = applied.shouldStartConversion
        }

        let screenState = targetKind.converterRenderState(in: viewModel).screenState
        if shouldStart && screenState.canConvert {
            session.entry.startConversion(targetKind)
        }

        return .result(
            dialog: IntentDialog(full: "\(summaryText)", supporting: "Ready in \(targetKind.converterTitle)"),
            snippetIntent: ConversionControlSnippetIntent(
                headline: targetKind.converterTitle,
                detail: summaryText,
                mediaKind: targetChoice,
                badges: badges
            )
        )
    }
}
