#if os(macOS)
import SwiftUI

struct UnifiedFileRowSourceSection: View, Equatable {
    let kind: ContentViewModel.MediaKind
    let sourceURL: URL
    let completedOutputURL: URL?
    let completedOutputSizeBytes: Int64?
    let estimateConfig: OutputSizeEstimator.RowEstimateConfig?
    var isHovered: Bool = false

    @State private var sourceMetadata: FileRowMetadataLoader.SourceMetadata?
    @State private var loadedOutputSizeBytes: Int64?

    static func == (lhs: UnifiedFileRowSourceSection, rhs: UnifiedFileRowSourceSection) -> Bool {
        lhs.kind == rhs.kind &&
            lhs.sourceURL == rhs.sourceURL &&
            lhs.completedOutputURL == rhs.completedOutputURL &&
            lhs.completedOutputSizeBytes == rhs.completedOutputSizeBytes &&
            lhs.estimateConfig == rhs.estimateConfig &&
            lhs.isHovered == rhs.isHovered
    }

    private var resolvedOutputSizeBytes: Int64? {
        completedOutputSizeBytes ?? loadedOutputSizeBytes
    }

    private var subtitleText: String? {
        FileRowMetadataFormatter.formatRowSubtitle(
            sourceURL: sourceURL,
            sourceMetadata: sourceMetadata,
            completedOutputURL: completedOutputURL,
            resolvedOutputSizeBytes: resolvedOutputSizeBytes,
            estimateConfig: estimateConfig
        )
    }

    var body: some View {
        HStack(spacing: UnifiedFileRowStyle.Metrics.titleSpacing) {
            UnifiedFileRowThumbnailView(
                kind: kind,
                sourceURL: sourceURL,
                size: CGSize(
                    width: UnifiedFileRowStyle.Metrics.thumbnailWidth,
                    height: UnifiedFileRowStyle.Metrics.thumbnailHeight
                ),
                cornerRadius: UnifiedFileRowStyle.Metrics.thumbnailCornerRadius,
                borderOpacity: UnifiedFileRowStyle.Metrics.thumbnailBorderOpacity,
                isHovered: isHovered
            )
            .fixedSize()
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(sourceURL.lastPathComponent)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                if let subtitleText {
                    Text(subtitleText)
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .task(id: sourceURL) {
            let loaded = await FileRowMetadataLoader.loadSourceMetadata(for: sourceURL)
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

struct UnifiedFileRowOutputSection: View {
    let kind: ContentViewModel.MediaKind
    let rowStatus: ContentViewModel.SelectedFileListState.RowStatus
    let displayedCompletedOutputURL: URL?

    var body: some View {
        HStack(spacing: UnifiedFileRowStyle.Metrics.outputSectionSpacing) {
            if let outputURL = displayedCompletedOutputURL {
                UnifiedFileRowCompletedActionsView(
                    url: outputURL,
                    tint: kind.liquidGlassTint,
                    spacing: UnifiedFileRowStyle.Metrics.outputSectionSpacing,
                    buttonHeight: UnifiedFileRowStyle.Metrics.completedActionHeight
                )
                .transition(.offset(x: UnifiedFileRowStyle.Metrics.completionAccessoryOffset).combined(with: .opacity))
            } else if case .skipped = rowStatus {
                UnifiedFileRowStatusPlaceholderView(title: "Skipped", color: .orange)
            }
        }
        .padding(.leading, outputSectionLeadingPadding)
        .fixedSize(horizontal: true, vertical: false)
        .layoutPriority(1)
    }

    private var outputSectionLeadingPadding: CGFloat {
        switch rowStatus {
        case .completed, .skipped:
            return UnifiedFileRowStyle.Metrics.outputSectionSpacing
        case .pending, .converting:
            return 0
        }
    }
}

struct UnifiedFileRowStatusIndicator: View {
    let kind: ContentViewModel.MediaKind
    let rowStatus: ContentViewModel.SelectedFileListState.RowStatus
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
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
                            .fill(kind.liquidGlassTint.opacity(colorScheme == .dark ? 0.20 : 0.12))
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .animation(.linear(duration: 0.08), value: rowStatus.progressPercentageText)
            case .pending, .completed, .skipped:
                Image(systemName: rowStatus.statusAppearance.symbolName)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(rowStatus.statusAppearance.color)
                    .symbolEffect(.bounce, value: rowStatus.isCompleted)
                    .frame(width: UnifiedFileRowStyle.Metrics.statusIndicatorWidth)
            }
        }
        .accessibilityLabel(rowStatus.accessibilityLabel)
    }
}
#endif
