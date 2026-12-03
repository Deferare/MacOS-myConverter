#if os(iOS)
import SwiftUI

struct IPadFileRow: View {
    let kind: ContentViewModel.MediaKind
    let url: URL
    let rowStatus: ContentViewModel.SelectedFileListState.RowStatus
    let estimateConfig: OutputSizeEstimator.RowEstimateConfig?
    let thumbnailProvider: any ThumbnailProvider
    var showsDivider: Bool = false
    var isBeingDragged: Bool = false

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
                .equatable()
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
                            trackColor: colorScheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.075)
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
        .background {
            if rowStatus.showsProgressBar {
                RoundedRectangle(cornerRadius: IPadFileRowStyle.Metrics.hoverCornerRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                kind.liquidGlassTint.opacity(colorScheme == .dark ? 0.12 : 0.07),
                                kind.secondaryGlassTint.opacity(colorScheme == .dark ? 0.04 : 0.025),
                                .clear
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
            }
        }
        .overlay(alignment: .bottom) {
            if showsDivider {
                LiquidGlassHairlineDivider(leadingInset: layoutMetrics.dividerLeadingInset)
                    .padding(.trailing, layoutMetrics.rowHorizontalPadding)
            }
        }
        .opacity(isBeingDragged ? 0.45 : 1.0)
        .scaleEffect(reduceMotion ? 1.0 : (isBeingDragged ? 0.985 : 1.0))
        .animation(.spring(response: 0.24, dampingFraction: 0.86), value: rowStatus.showsProgressBar)
        .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.80), value: isBeingDragged)
        .sensoryFeedback(.success, trigger: rowStatus.isCompleted)
    }
}
#endif
