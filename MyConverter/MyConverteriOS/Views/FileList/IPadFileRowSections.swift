#if os(iOS)
import SwiftUI
import UIKit

struct IPadFileRowSourceSection: View {
    let kind: ContentViewModel.MediaKind
    let url: URL
    let completedOutputURL: URL?
    let completedOutputSizeBytes: Int64?
    let estimateConfig: OutputSizeEstimator.RowEstimateConfig?
    let thumbnailProvider: any ThumbnailProvider
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var sourceMetadata: FileRowMetadataLoader.SourceMetadata?
    @State private var loadedOutputSizeBytes: Int64?

    private var resolvedOutputSizeBytes: Int64? {
        completedOutputSizeBytes ?? loadedOutputSizeBytes
    }

    private var estimatedOutputSizeBytes: Int64? {
        guard completedOutputURL == nil,
              let estimateConfig,
              let sourceMetadata else {
            return nil
        }
        return OutputSizeEstimator.estimateSingleFileBytes(
            url: url,
            metadata: sourceMetadata,
            config: estimateConfig
        )
    }

    private var subtitleText: String? {
        if completedOutputURL != nil,
           let comparison = FileRowMetadataFormatter.formatSizeComparison(
               sourceBytes: sourceMetadata?.sizeBytes,
               outputBytes: resolvedOutputSizeBytes
           ) {
            return comparison
        }

        var parts = sourceMetadata?.detailParts ?? []
        if let sizeText = FileRowMetadataFormatter.formatEstimatedSizeComparison(
            sourceBytes: sourceMetadata?.sizeBytes,
            estimatedOutputBytes: estimatedOutputSizeBytes
        ) {
            parts.append(sizeText)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var body: some View {
        let isCompact = horizontalSizeClass == .compact
        let metrics = IPadFileRowStyle.metrics(isCompact: isCompact)

        HStack(spacing: metrics.titleSpacing) {
            IPadThumbnailView(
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
                    .font((isCompact ? Font.callout : Font.body).weight(.semibold))
                    .lineLimit(isCompact ? 2 : 1)
                    .truncationMode(.middle)

                if let subtitleText {
                    Text(subtitleText)
                        .font((isCompact ? Font.footnote : Font.subheadline).monospacedDigit())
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
            sourceMetadata = await FileRowMetadataLoader.loadSourceMetadata(for: url)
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
            loadedOutputSizeBytes = await Task.detached(priority: .utility) {
                FileRowMetadataLoader.fileSizeBytes(for: completedOutputURL)
            }.value
        }
    }
}

struct IPadFileRowOutputSection: View {
    let rowStatus: ContentViewModel.SelectedFileListState.RowStatus
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            switch rowStatus {
            case let .completed(outputURL, _):
                Button {
                    openContainingFolderInFiles(for: outputURL)
                } label: {
                    Label("Show in Files", systemImage: "folder")
                        .labelStyle(.iconOnly)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(actionLabelColor)
                        .frame(width: 38, height: 36)
                        .background(actionButtonBackground)
                }
                .buttonStyle(.plain)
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
    }

    private var actionLabelColor: Color {
        colorScheme == .dark ? .white.opacity(0.84) : .primary.opacity(0.85)
    }

    private var actionButtonBackground: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.primary.opacity(0.07))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(colorScheme == .dark ? Color.white.opacity(0.08) : Color.primary.opacity(0.12), lineWidth: 1)
            )
    }

    private func statusPill(title: LocalizedStringKey, color: Color) -> some View {
        Text(title)
            .font(.caption.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .glassEffect(Glass.regular.tint(color).interactive(false), in: Capsule())
    }

    private func openContainingFolderInFiles(for outputURL: URL) {
        let folderURL = outputURL.deletingLastPathComponent().standardizedFileURL
        let fallbackURL = URL(string: "shareddocuments://")

        var components = URLComponents(url: folderURL, resolvingAgainstBaseURL: false)
        components?.scheme = "shareddocuments"
        guard let targetURL = components?.url ?? fallbackURL else { return }

        UIApplication.shared.open(targetURL, options: [:]) { opened in
            guard !opened, let fallbackURL, targetURL != fallbackURL else { return }
            UIApplication.shared.open(fallbackURL, options: [:], completionHandler: nil)
        }
    }
}

struct IPadFileRowStatusIndicator: View {
    let rowStatus: ContentViewModel.SelectedFileListState.RowStatus
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        let metrics = IPadFileRowStyle.metrics(isCompact: horizontalSizeClass == .compact)
        Image(systemName: rowStatus.statusAppearance.symbolName)
            .font(.title3.weight(.semibold))
            .foregroundStyle(rowStatus.statusAppearance.color)
            .frame(width: metrics.statusIndicatorWidth)
            .accessibilityLabel(rowStatus.accessibilityLabel)
    }
}

struct IPadThumbnailView: View {
    let url: URL
    let provider: any ThumbnailProvider
    let fallbackSystemImage: String
    let size: CGSize
    let cornerRadius: CGFloat
    @Environment(\.colorScheme) private var colorScheme
    @State private var cgImage: CGImage?

    private var surfaceBase: Color {
        colorScheme == .dark ? .white : .primary
    }

    var body: some View {
        Group {
            if let cgImage {
                Image(decorative: cgImage, scale: 1.0)
                    .resizable()
                    .scaledToFill()
            } else {
                placeholderThumbnail
            }
        }
        .frame(
            width: size.width,
            height: size.height
        )
        .background(
            RoundedRectangle(
                cornerRadius: cornerRadius,
                style: .continuous
            )
            .fill(surfaceBase.opacity(0.05))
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
            .stroke(surfaceBase.opacity(IPadFileRowStyle.Metrics.thumbnailBorderOpacity), lineWidth: 1)
        )
        .task(id: "\(url.path(percentEncoded: false))|\(Int(size.width))x\(Int(size.height))") {
            cgImage = await provider.makeThumbnail(
                for: url,
                size: size
            )
        }
    }

    private var placeholderThumbnail: some View {
        ZStack {
            RoundedRectangle(
                cornerRadius: cornerRadius,
                style: .continuous
            )
            .fill(surfaceBase.opacity(0.05))

            Image(systemName: fallbackSystemImage)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.secondary)
        }
    }
}
#endif
