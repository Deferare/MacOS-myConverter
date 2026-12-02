#if os(macOS)
import SwiftUI

enum UnifiedFileRowStyle {
    enum Metrics {
        static let rowSpacing: CGFloat = 8
        static let rowHorizontalPadding: CGFloat = 18
        static let rowVerticalPadding: CGFloat = 12
        static let hoverCornerRadius: CGFloat = 14
        static let progressBarHeight: CGFloat = 4.5
        static let titleSpacing: CGFloat = 13
        static let thumbnailWidth: CGFloat = 76
        static let thumbnailHeight: CGFloat = 52
        static let thumbnailCornerRadius: CGFloat = 10
        static let thumbnailBorderOpacity: CGFloat = 0.14
        static let outputSectionSpacing: CGFloat = 8
        static let primaryContentMinHeight: CGFloat = 52
        static let completedActionHeight: CGFloat = 30
        static let statusIndicatorWidth: CGFloat = 34
        static let completionAccessoryOffset: CGFloat = 12
        static let completionAccessoryRevealDelay: Duration = .milliseconds(180)
        static let visibilityTransitionAnimation = Animation.spring(response: 0.24, dampingFraction: 0.86)
        static let progressAnimationDuration: Double = 0.06
        static let dividerLeadingInset: CGFloat = rowHorizontalPadding + thumbnailWidth + titleSpacing
    }

    static func estimatedHeight(
        for rowStatus: ContentViewModel.SelectedFileListState.RowStatus
    ) -> CGFloat {
        let baseHeight = primaryContentMinHeight(for: rowStatus) + (Metrics.rowVerticalPadding * 2)
        guard rowStatus.showsProgressBar else {
            return baseHeight
        }

        return baseHeight + Metrics.rowSpacing + Metrics.progressBarHeight
    }

    static func primaryContentMinHeight(
        for rowStatus: ContentViewModel.SelectedFileListState.RowStatus
    ) -> CGFloat {
        let sourceContentHeight = max(Metrics.primaryContentMinHeight, Metrics.thumbnailHeight)

        switch rowStatus {
        case .completed:
            return max(sourceContentHeight, Metrics.completedActionHeight)
        case .pending, .converting, .skipped:
            return sourceContentHeight
        }
    }
}
#endif
