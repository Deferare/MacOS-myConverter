#if os(iOS)
import SwiftUI

struct IPadFileRow: View {
    let kind: ContentViewModel.MediaKind
    let url: URL
    let rowStatus: ContentViewModel.SelectedFileListState.RowStatus
    let estimateConfig: OutputSizeEstimator.RowEstimateConfig?
    let thumbnailProvider: any ThumbnailProvider

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.colorScheme) private var colorScheme

    private var layoutMetrics: IPadFileRowStyle.LayoutMetrics {
        IPadFileRowStyle.metrics(isCompact: horizontalSizeClass == .compact)
    }

    private var showsEstimatedOutputSize: Bool {
        switch rowStatus {
        case .pending, .converting:
            return true
        case .completed, .skipped:
            return false
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: IPadFileRowStyle.Metrics.rowSpacing) {
            HStack(spacing: 0) {
                IPadFileRowSourceSection(
                    kind: kind,
                    url: url,
                    completedOutputURL: rowStatus.completedOutputURL,
                    completedOutputSizeBytes: rowStatus.completedOutputSizeBytes,
                    estimateConfig: showsEstimatedOutputSize ? estimateConfig : nil,
                    thumbnailProvider: thumbnailProvider
                )
                IPadFileRowOutputSection(
                    kind: kind,
                    rowStatus: rowStatus
                )
                IPadFileRowStatusIndicator(
                    kind: kind,
                    rowStatus: rowStatus
                )
                .padding(.leading, 4)
            }
            .frame(minHeight: layoutMetrics.thumbnailHeight)

            if rowStatus.showsProgressBar {
                ProgressView(value: rowStatus.progressValue, total: 1.0)
                    .progressViewStyle(
                        ExactLinearProgressViewStyle(
                            tint: kind.liquidGlassTint,
                            secondaryTint: kind.secondaryGlassTint,
                            trackColor: colorScheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.08)
                        )
                    )
                    .frame(height: IPadFileRowStyle.Metrics.progressBarHeight)
                    .transition(IPadFileRowStyle.progressTransition)
                    .accessibilityLabel(Text("Conversion progress"))
                    .accessibilityValue(Text(rowStatus.progressPercentageText))
            }
        }
        .padding(.horizontal, layoutMetrics.rowHorizontalPadding)
        .padding(.vertical, layoutMetrics.rowVerticalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LiquidGlassRowSurface(
                tint: kind.liquidGlassTint,
                secondaryTint: kind.secondaryGlassTint,
                cornerRadius: IPadFileRowStyle.Metrics.rowCornerRadius,
                isConverting: rowStatus.showsProgressBar,
                isCompleted: rowStatus.isCompleted
            )
        )
        .animation(.spring(response: 0.24, dampingFraction: 0.86), value: rowStatus.showsProgressBar)
    }
}
#endif
