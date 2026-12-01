#if os(macOS)
import SwiftUI

struct UnifiedFileRowSourceSection: View {
    let sourceURL: URL
    let order: Int
    let completedOutputURL: URL?
    let completedOutputSizeBytes: Int64?
    let estimateConfig: OutputSizeEstimator.RowEstimateConfig?
    let decorativeGlass: Glass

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
            url: sourceURL,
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
        HStack(spacing: UnifiedFileRowStyle.Metrics.titleSpacing) {
            Text("\(order)")
                .font(.system(.caption2, design: .monospaced).weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 5)
                .padding(.vertical, 3)
                .glassEffect(decorativeGlass, in: Capsule())
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(1)

            UnifiedFileRowThumbnailView(
                sourceURL: sourceURL,
                size: CGSize(
                    width: UnifiedFileRowStyle.Metrics.thumbnailWidth,
                    height: UnifiedFileRowStyle.Metrics.thumbnailHeight
                ),
                cornerRadius: UnifiedFileRowStyle.Metrics.thumbnailCornerRadius,
                borderOpacity: UnifiedFileRowStyle.Metrics.thumbnailBorderOpacity
            )
            .fixedSize()
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(sourceURL.lastPathComponent)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)

                if let subtitleText {
                    Text(subtitleText)
                        .font(.caption.monospacedDigit())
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
            sourceMetadata = await FileRowMetadataLoader.loadSourceMetadata(for: sourceURL)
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

struct UnifiedFileRowOutputSection: View {
    let rowStatus: ContentViewModel.SelectedFileListState.RowStatus
    let displayedCompletedOutputURL: URL?
    let completedActionsTransition: AnyTransition
    let actionLabelColor: Color
    let actionButtonFillColor: Color
    let actionButtonBorderColor: Color

    var body: some View {
        HStack(spacing: UnifiedFileRowStyle.Metrics.outputSectionSpacing) {
            if let outputURL = displayedCompletedOutputURL {
                UnifiedFileRowCompletedActionsView(
                    url: outputURL,
                    spacing: UnifiedFileRowStyle.Metrics.outputSectionSpacing,
                    buttonHeight: UnifiedFileRowStyle.Metrics.completedActionHeight,
                    labelColor: actionLabelColor,
                    fillColor: actionButtonFillColor,
                    borderColor: actionButtonBorderColor
                )
                .transition(completedActionsTransition)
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
    let rowStatus: ContentViewModel.SelectedFileListState.RowStatus

    var body: some View {
        Image(systemName: rowStatus.statusAppearance.symbolName)
            .font(.callout.weight(.semibold))
            .foregroundStyle(rowStatus.statusAppearance.color)
            .frame(width: UnifiedFileRowStyle.Metrics.statusIndicatorWidth)
            .accessibilityLabel(rowStatus.accessibilityLabel)
    }
}

struct UnifiedFileRowBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let base: Color = colorScheme == .dark ? .white : .primary
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(base.opacity(colorScheme == .dark ? 0.06 : 0.05))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(base.opacity(colorScheme == .dark ? 0.10 : 0.12), lineWidth: 1)
            )
    }
}
#endif
