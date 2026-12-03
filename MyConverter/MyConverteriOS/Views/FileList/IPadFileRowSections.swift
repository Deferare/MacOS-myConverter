#if os(iOS)
import SwiftUI
import UIKit

struct IPadFileRowSourceSection: View, Equatable {
    let kind: ContentViewModel.MediaKind
    let url: URL
    let completedOutputURL: URL?
    let completedOutputSizeBytes: Int64?
    let estimateConfig: OutputSizeEstimator.RowEstimateConfig?
    let thumbnailProvider: any ThumbnailProvider
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var sourceMetadata: FileRowMetadataLoader.SourceMetadata?
    @State private var loadedOutputSizeBytes: Int64?

    static func == (lhs: IPadFileRowSourceSection, rhs: IPadFileRowSourceSection) -> Bool {
        lhs.kind == rhs.kind &&
            lhs.url == rhs.url &&
            lhs.completedOutputURL == rhs.completedOutputURL &&
            lhs.completedOutputSizeBytes == rhs.completedOutputSizeBytes &&
            lhs.estimateConfig == rhs.estimateConfig &&
            lhs.thumbnailProvider === rhs.thumbnailProvider
    }

    private var resolvedOutputSizeBytes: Int64? {
        completedOutputSizeBytes ?? loadedOutputSizeBytes
    }

    private var subtitleText: String? {
        FileRowMetadataFormatter.formatRowSubtitle(
            sourceURL: url,
            sourceMetadata: sourceMetadata,
            completedOutputURL: completedOutputURL,
            resolvedOutputSizeBytes: resolvedOutputSizeBytes,
            estimateConfig: estimateConfig
        )
    }

    var body: some View {
        let isCompact = horizontalSizeClass == .compact
        let metrics = IPadFileRowStyle.metrics(isCompact: isCompact)

        HStack(spacing: metrics.titleSpacing) {
            IPadThumbnailView(
                kind: kind,
                url: url,
                provider: thumbnailProvider,
                fallbackSystemImage: kind.sidebarSystemImage,
                size: CGSize(width: metrics.thumbnailWidth, height: metrics.thumbnailHeight),
                cornerRadius: metrics.thumbnailCornerRadius
            )
            .fixedSize()
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(url.lastPathComponent)
                    .font((isCompact ? Font.subheadline : Font.body).weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(isCompact ? 2 : 1)
                    .truncationMode(.middle)

                if let subtitleText {
                    Text(subtitleText)
                        .font((isCompact ? Font.caption : Font.subheadline).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .truncationMode(.tail)
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .task(id: url) {
            let loaded = await FileRowMetadataLoader.loadSourceMetadata(for: url)
            guard !Task.isCancelled else { return }
            sourceMetadata = loaded
        }
        .task(id: completedOutputURL) {
            guard let completedOutputURL else {
                loadedOutputSizeBytes = nil
                return
            }
            if completedOutputSizeBytes != nil {
                loadedOutputSizeBytes = completedOutputSizeBytes
                return
            }
            let loaded = await FileRowMetadataLoader.loadFileSizeBytes(for: completedOutputURL)
            guard !Task.isCancelled else { return }
            loadedOutputSizeBytes = loaded
        }
    }
}

struct IPadFileRowOutputSection: View {
    let kind: ContentViewModel.MediaKind
    let rowStatus: ContentViewModel.SelectedFileListState.RowStatus
    @Environment(\.colorScheme) private var colorScheme
    @State private var missingFileAlertPresented = false

    var body: some View {
        Group {
            switch rowStatus {
            case let .completed(outputURL, _):
                Button {
                    openContainingFolderInFiles(for: outputURL)
                } label: {
                    Label("Show in Files", systemImage: "folder")
                        .labelStyle(.iconOnly)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(kind.accessibleTint(for: colorScheme))
                        .frame(width: 36, height: 36)
                        .glassEffect(
                            .regular.tint(kind.liquidGlassTint.opacity(colorScheme == .dark ? 0.20 : 0.10)).interactive(),
                            in: Circle()
                        )
                }
                .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.06, pressedScale: 0.90))
                .padding(.leading, IPadFileRowStyle.Metrics.accessorySpacing)
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(1)
                .accessibilityLabel(Text("Show in Files"))
                .accessibilityHint(Text("Opens the converted file's folder in the Files app."))
            case .skipped:
                statusPill(title: "Skipped", color: .orange)
                    .padding(.leading, IPadFileRowStyle.Metrics.accessorySpacing)
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(1)
            case .pending, .converting:
                EmptyView()
            }
        }
        .alert(
            String(localized: "File Not Found"),
            isPresented: $missingFileAlertPresented
        ) {
            Button(String(localized: "OK"), role: .cancel) {}
        } message: {
            Text(
                String(
                    localized: "The converted file could not be found. It may have been moved, deleted, or the drive may be disconnected."
                )
            )
        }
    }

    private func statusPill(title: LocalizedStringKey, color: Color) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .glassEffect(Glass.regular.tint(color.opacity(0.22)).interactive(false), in: Capsule())
    }

    private func openContainingFolderInFiles(for outputURL: URL) {
        let folderURL = outputURL.deletingLastPathComponent().standardizedFileURL
        Task {
            let fileExists = await Task.detached(priority: .userInitiated) {
                SecurityScopedResourceAccess.withAccess(to: folderURL) {
                    SecurityScopedResourceAccess.withAccess(to: outputURL) {
                        FileManager.default.fileExists(atPath: outputURL.path(percentEncoded: false))
                    }
                }
            }.value
            guard fileExists else {
                missingFileAlertPresented = true
                return
            }

            let fallbackURL = URL(string: "shareddocuments://")

            var components = URLComponents(url: folderURL, resolvingAgainstBaseURL: false)
            components?.scheme = "shareddocuments"
            guard let targetURL = components?.url ?? fallbackURL else { return }

            let opened = await UIApplication.shared.open(targetURL)
            if !opened, let fallbackURL, targetURL != fallbackURL {
                _ = await UIApplication.shared.open(fallbackURL)
            }
        }
    }
}

struct IPadFileRowStatusIndicator: View {
    let kind: ContentViewModel.MediaKind
    let rowStatus: ContentViewModel.SelectedFileListState.RowStatus
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let metrics = IPadFileRowStyle.metrics(isCompact: horizontalSizeClass == .compact)
        Group {
            switch rowStatus {
            case .converting:
                Text(rowStatus.progressPercentageText)
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(kind.accessibleTint(for: colorScheme))
                    .contentTransition(.numericText())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background {
                        Capsule(style: .continuous)
                            .fill(kind.liquidGlassTint.opacity(colorScheme == .dark ? 0.22 : 0.12))
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .animation(.linear(duration: 0.08), value: rowStatus.progressPercentageText)
            case .pending, .completed, .skipped:
                Image(systemName: rowStatus.statusAppearance.symbolName)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(rowStatus.statusAppearance.color)
                    .symbolEffect(.bounce, value: rowStatus.isCompleted)
                    .frame(width: metrics.statusIndicatorWidth)
            }
        }
        .accessibilityLabel(rowStatus.accessibilityLabel)
    }
}

struct IPadThumbnailView: View {
    let kind: ContentViewModel.MediaKind
    let url: URL
    let provider: any ThumbnailProvider
    let fallbackSystemImage: String
    let size: CGSize
    let cornerRadius: CGFloat
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @State private var cgImage: CGImage?

    init(
        kind: ContentViewModel.MediaKind,
        url: URL,
        provider: any ThumbnailProvider,
        fallbackSystemImage: String,
        size: CGSize,
        cornerRadius: CGFloat
    ) {
        self.kind = kind
        self.url = url
        self.provider = provider
        self.fallbackSystemImage = fallbackSystemImage
        self.size = size
        self.cornerRadius = cornerRadius
        let cached: CGImage?
        if let service = provider as? QuickLookThumbnailProviderService {
            let windowScenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            let preferredScene = windowScenes.first(where: { $0.activationState == .foregroundActive }) ?? windowScenes.first
            let screenScale = preferredScene?.screen.scale ?? 2
            cached = service.cachedThumbnail(for: url, size: size, scale: screenScale)
        } else {
            cached = nil
        }
        _cgImage = State(initialValue: cached)
    }

    private var strokeColor: Color {
        colorScheme == .dark
            ? Color.white.opacity(IPadFileRowStyle.Metrics.thumbnailBorderOpacity)
            : Color.black.opacity(IPadFileRowStyle.Metrics.thumbnailBorderOpacity * 0.72)
    }

    var body: some View {
        Group {
            if let cgImage {
                Image(decorative: cgImage, scale: 1.0)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity)
            } else {
                placeholderThumbnail
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.20), value: cgImage != nil)
        .frame(
            width: size.width,
            height: size.height
        )
        .clipShape(
            RoundedRectangle(
                cornerRadius: cornerRadius,
                style: .continuous
            )
        )
        .overlay(
            RoundedRectangle(
                cornerRadius: cornerRadius,
                style: .continuous
            )
            .strokeBorder(strokeColor, lineWidth: 1)
        )
        .task(id: "\(url.path(percentEncoded: false))|\(Int(size.width))x\(Int(size.height))|\(Int((displayScale * 100).rounded()))") {
            let loaded: CGImage?
            if let service = provider as? QuickLookThumbnailProviderService {
                loaded = await service.makeThumbnail(
                    for: url,
                    size: size,
                    scale: displayScale
                )
            } else {
                loaded = await provider.makeThumbnail(
                    for: url,
                    size: size
                )
            }
            guard !Task.isCancelled else { return }
            if let loaded {
                cgImage = loaded
            }
        }
    }

    private var placeholderThumbnail: some View {
        ZStack {
            RoundedRectangle(
                cornerRadius: cornerRadius,
                style: .continuous
            )
            .fill(
                LinearGradient(
                    colors: [
                        kind.liquidGlassTint.opacity(colorScheme == .dark ? 0.22 : 0.14),
                        kind.secondaryGlassTint.opacity(colorScheme == .dark ? 0.10 : 0.06)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )

            Image(systemName: fallbackSystemImage)
                .font(.title3.weight(.semibold))
                .foregroundStyle(kind.accessibleTint(for: colorScheme))
        }
    }
}
#endif
