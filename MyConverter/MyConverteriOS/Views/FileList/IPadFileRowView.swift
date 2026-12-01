#if os(iOS)
import SwiftUI

struct IPadFileRow: View {
    let kind: ContentViewModel.MediaKind
    let url: URL
    let order: Int
    let rowStatus: ContentViewModel.SelectedFileListState.RowStatus
    let estimateConfig: OutputSizeEstimator.RowEstimateConfig?
    let thumbnailProvider: any ThumbnailProvider
    let canRemove: Bool
    let onRemove: () -> Void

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
                    order: order,
                    completedOutputURL: rowStatus.completedOutputURL,
                    completedOutputSizeBytes: rowStatus.completedOutputSizeBytes,
                    estimateConfig: showsEstimatedOutputSize ? estimateConfig : nil,
                    thumbnailProvider: thumbnailProvider
                )
                IPadFileRowOutputSection(rowStatus: rowStatus)
                IPadFileRowStatusIndicator(rowStatus: rowStatus)
                if canRemove {
                    Button(action: onRemove) {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, 4)
                    .accessibilityLabel(Text("Remove File"))
                    .accessibilityHint(Text("Removes this file from the conversion queue."))
                }
            }
            .frame(minHeight: IPadFileRowStyle.Metrics.thumbnailHeight)

            if rowStatus.showsProgressBar {
                ProgressView(value: rowStatus.progressValue, total: 1.0)
                    .progressViewStyle(
                        ExactLinearProgressViewStyle(tint: rowStatus.statusAppearance.color)
                    )
                    .frame(height: IPadFileRowStyle.Metrics.progressBarHeight)
                    .transition(IPadFileRowStyle.progressTransition)
                    .accessibilityLabel(Text("Conversion progress"))
                    .accessibilityValue(Text("\(max(0, min(Int((rowStatus.progressValue * 100).rounded()), 100)))%"))
            }
        }
        .padding(.horizontal, IPadFileRowStyle.Metrics.rowHorizontalPadding)
        .padding(.vertical, IPadFileRowStyle.Metrics.rowVerticalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(IPadFileRowBackground())
        .animation(.spring(response: 0.24, dampingFraction: 0.86), value: rowStatus.showsProgressBar)
    }
}
#endif
