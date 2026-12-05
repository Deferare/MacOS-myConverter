import AppIntents
import SwiftUI

// MARK: - Interactive Snippet Tone

nonisolated enum SnippetStatusTone: String, AppEnum, Sendable {
    case accent
    case success
    case warning
    case error

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Snippet Tone"

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .accent: "Accent",
        .success: "Success",
        .warning: "Warning",
        .error: "Error"
    ]
}

// MARK: - Interactive Snippet Action Intents (Invoked Directly Inside Siri & Spotlight Popovers)

struct SnippetStartConversionActionIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Queued Conversion"
    static let isDiscoverable: Bool = false
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Media Type")
    var mediaKind: MediaKindChoice?

    init() {}

    init(mediaKind: MediaKindChoice?) {
        self.mediaKind = mediaKind
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let session = ActiveConverterSessionRegistry.shared.activeSession else {
            return .result()
        }
        let viewModel = session.viewModel
        let targetKind = mediaKind?.mediaKind
            ?? ActiveConverterSessionRegistry.shared.resolveTargetKind(
                in: viewModel,
                activeTab: session.entry.selectedTab
            )
        let snapshot = targetKind.mediaStateSnapshot(in: viewModel)
        guard !snapshot.isConverting, snapshot.selectedFileCount > 0 else {
            return .result()
        }
        let screenState = targetKind.converterRenderState(in: viewModel).screenState
        if screenState.canConvert {
            session.entry.startConversion(targetKind)
        }
        return .result()
    }
}

struct SnippetCancelConversionActionIntent: AppIntent {
    static let title: LocalizedStringResource = "Cancel Running Conversion"
    static let isDiscoverable: Bool = false
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Media Type")
    var mediaKind: MediaKindChoice?

    init() {}

    init(mediaKind: MediaKindChoice?) {
        self.mediaKind = mediaKind
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let session = ActiveConverterSessionRegistry.shared.activeSession else {
            return .result()
        }
        let viewModel = session.viewModel
        if let explicitKind = mediaKind?.mediaKind, explicitKind.isConverting(in: viewModel) {
            session.entry.cancelConversion(explicitKind)
            return .result()
        }
        for kind in ContentViewModel.MediaKind.allCases where kind.isConverting(in: viewModel) {
            session.entry.cancelConversion(kind)
            break
        }
        return .result()
    }
}

// MARK: - Live Interactive Conversion Control SnippetIntent (iOS 26 / macOS 26)

struct ConversionControlSnippetIntent: SnippetIntent {
    static let title: LocalizedStringResource = "Conversion Control Snippet"

    @Parameter(title: "Headline")
    var headline: String

    @Parameter(title: "Detail")
    var detail: String

    @Parameter(title: "Media Type")
    var mediaKind: MediaKindChoice?

    @Parameter(title: "Badges")
    var badges: [String]

    @Parameter(title: "Tone")
    var tone: SnippetStatusTone

    init() {
        self.headline = String(localized: "MyConverter")
        self.detail = ""
        self.mediaKind = nil
        self.badges = []
        self.tone = .accent
    }

    init(
        headline: String,
        detail: String,
        mediaKind: MediaKindChoice? = nil,
        badges: [String] = [],
        tone: SnippetStatusTone = .accent
    ) {
        self.headline = headline
        self.detail = detail
        self.mediaKind = mediaKind
        self.badges = badges
        self.tone = tone
    }

    @MainActor
    func perform() async throws -> some IntentResult & ShowsSnippetView {
        guard let session = ActiveConverterSessionRegistry.shared.activeSession else {
            let fallbackTint: Color = Self.resolvedTint(tone: tone, defaultKindTint: .accentColor)
            return .result(
                view: SiriInteractiveConversionSnippetView(
                    title: headline,
                    subtitle: detail,
                    systemImage: mediaKind.map(Self.symbolName(for:)) ?? "sparkles",
                    tint: fallbackTint,
                    badges: badges,
                    progress: nil,
                    primaryAction: .openApp(mediaKind ?? .video),
                    secondaryAction: nil
                )
            )
        }

        let viewModel = session.viewModel
        let resolvedKind = mediaKind?.mediaKind
            ?? ActiveConverterSessionRegistry.shared.resolveTargetKind(
                in: viewModel,
                activeTab: session.entry.selectedTab
            )
        let resolvedChoice = MediaKindChoice(kind: resolvedKind)
        let snapshot = resolvedKind.mediaStateSnapshot(in: viewModel)
        let screenState = resolvedKind.converterRenderState(in: viewModel).screenState

        let liveTint = Self.resolvedTint(tone: tone, defaultKindTint: resolvedKind.liquidGlassTint)
        let liveSubtitle: String
        let liveProgress: Double?
        let primaryAction: SiriInteractiveSnippetAction?
        let secondaryAction: SiriInteractiveSnippetAction?

        if snapshot.isConverting {
            let percent = Int((min(max(snapshot.displayedProgress, 0), 1) * 100).rounded())
            liveProgress = snapshot.displayedProgress
            liveSubtitle = snapshot.totalBatchCount > 1
                ? String(localized: "Converting file \(max(snapshot.currentBatchIndex, 1)) of \(snapshot.totalBatchCount) (\(percent)%).")
                : String(localized: "Converting (\(percent)% complete).")
            primaryAction = .cancelConversion(resolvedChoice)
            secondaryAction = .openApp(resolvedChoice)
        } else if !snapshot.convertedURLs.isEmpty {
            liveProgress = nil
            liveSubtitle = detail.isEmpty
                ? String(localized: "\(snapshot.convertedURLs.count) converted file(s) ready.")
                : detail
            primaryAction = .showFolder(resolvedChoice)
            secondaryAction = .openApp(resolvedChoice)
        } else if snapshot.selectedFileCount > 0 && screenState.canConvert {
            liveProgress = nil
            liveSubtitle = detail.isEmpty
                ? String(localized: "\(snapshot.selectedFileCount) file(s) queued and ready to convert.")
                : detail
            primaryAction = .startConversion(resolvedChoice)
            secondaryAction = .openApp(resolvedChoice)
        } else {
            liveProgress = nil
            liveSubtitle = detail.isEmpty
                ? String(localized: "No files queued in \(resolvedKind.converterTitle).")
                : detail
            primaryAction = .openApp(resolvedChoice)
            secondaryAction = nil
        }

        let displayBadges: [String]
        if !badges.isEmpty {
            displayBadges = badges
        } else {
            displayBadges = Self.defaultBadges(for: resolvedKind, in: viewModel)
        }

        return .result(
            view: SiriInteractiveConversionSnippetView(
                title: headline.isEmpty ? resolvedKind.converterTitle : headline,
                subtitle: liveSubtitle,
                systemImage: resolvedKind.sidebarSystemImage,
                tint: liveTint,
                badges: displayBadges,
                progress: liveProgress,
                primaryAction: primaryAction,
                secondaryAction: secondaryAction
            )
        )
    }

    private nonisolated static func symbolName(for choice: MediaKindChoice) -> String {
        switch choice {
        case .video: "film"
        case .image: "photo"
        case .audio: "waveform"
        }
    }

    private nonisolated static func resolvedTint(tone: SnippetStatusTone, defaultKindTint: Color) -> Color {
        switch tone {
        case .accent: defaultKindTint
        case .success: .green
        case .warning: .orange
        case .error: .red
        }
    }

    @MainActor
    private static func defaultBadges(
        for kind: ContentViewModel.MediaKind,
        in viewModel: ContentViewModel
    ) -> [String] {
        switch kind {
        case .video:
            let opts = viewModel.videoOptionsState
            return [opts.selectedOutputFormat.displayName, opts.selectedResolution.rawValue, opts.selectedVideoQuality.rawValue]
        case .image:
            let opts = viewModel.imageOptionsState
            return [opts.selectedOutputFormat.displayName, opts.selectedResolution.rawValue, opts.selectedQuality.rawValue]
        case .audio:
            let opts = viewModel.audioOptionsState
            return [opts.selectedOutputFormat.displayName, opts.selectedOutputMode.rawValue, opts.selectedOutputBitRate.rawValue]
        }
    }
}

// MARK: - Interactive Snippet View

enum SiriInteractiveSnippetAction: Sendable {
    case startConversion(MediaKindChoice)
    case cancelConversion(MediaKindChoice)
    case showFolder(MediaKindChoice)
    case openApp(MediaKindChoice)
}

struct SiriInteractiveConversionSnippetView: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let tint: Color
    let badges: [String]
    let progress: Double?
    let primaryAction: SiriInteractiveSnippetAction?
    let secondaryAction: SiriInteractiveSnippetAction?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SiriConversionSnippetView(
                title: title,
                subtitle: subtitle,
                systemImage: systemImage,
                tint: tint,
                badges: badges,
                progress: progress
            )

            if primaryAction != nil || secondaryAction != nil {
                HStack(spacing: 8) {
                    if let primaryAction {
                        actionButton(for: primaryAction, prominent: true)
                    }
                    if let secondaryAction {
                        actionButton(for: secondaryAction, prominent: false)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
            }
        }
    }

    @ViewBuilder
    private func actionButton(
        for action: SiriInteractiveSnippetAction,
        prominent: Bool
    ) -> some View {
        switch action {
        case let .startConversion(kind):
            if prominent {
                Button(intent: SnippetStartConversionActionIntent(mediaKind: kind)) {
                    Label("Start", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(tint)
            } else {
                Button(intent: SnippetStartConversionActionIntent(mediaKind: kind)) {
                    Label("Start", systemImage: "play.fill")
                }
                .buttonStyle(.bordered)
            }

        case let .cancelConversion(kind):
            Button(intent: SnippetCancelConversionActionIntent(mediaKind: kind)) {
                Label("Cancel", systemImage: "xmark.circle.fill")
                    .frame(maxWidth: prominent ? .infinity : nil)
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)

        case let .showFolder(kind):
            if prominent {
                Button(intent: RevealOutputFolderIntent(mediaKind: kind)) {
                    Label("Output Folder", systemImage: "folder.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(tint)
            } else {
                Button(intent: RevealOutputFolderIntent(mediaKind: kind)) {
                    Label("Output Folder", systemImage: "folder.fill")
                }
                .buttonStyle(.bordered)
            }

        case let .openApp(kind):
            if prominent {
                Button(intent: OpenMediaTabIntent(mediaKind: kind)) {
                    Label("Open MyConverter", systemImage: "arrow.up.forward.app")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(tint)
            } else {
                Button(intent: OpenMediaTabIntent(mediaKind: kind)) {
                    Label("Open", systemImage: "arrow.up.forward.app")
                }
                .buttonStyle(.bordered)
            }
        }
    }
}
