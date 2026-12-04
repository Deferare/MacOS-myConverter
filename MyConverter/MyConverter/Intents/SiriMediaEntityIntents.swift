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
