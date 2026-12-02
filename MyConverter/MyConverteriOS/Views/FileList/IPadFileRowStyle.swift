#if os(iOS)
import SwiftUI

enum IPadFileRowStyle {
    struct LayoutMetrics {
        let rowHorizontalPadding: CGFloat
        let rowVerticalPadding: CGFloat
        let titleSpacing: CGFloat
        let thumbnailWidth: CGFloat
        let thumbnailHeight: CGFloat
        let thumbnailCornerRadius: CGFloat
        let statusIndicatorWidth: CGFloat

        var dividerLeadingInset: CGFloat {
            rowHorizontalPadding + thumbnailWidth + titleSpacing
        }
    }

    enum Metrics {
        static let rowSpacing: CGFloat = 8
        static let hoverCornerRadius: CGFloat = 14
        static let thumbnailBorderOpacity: CGFloat = 0.14
        static let accessorySpacing: CGFloat = 8
        static let progressBarHeight: CGFloat = 4.5
    }

    static func metrics(isCompact: Bool) -> LayoutMetrics {
        if isCompact {
            return LayoutMetrics(
                rowHorizontalPadding: 16,
                rowVerticalPadding: 11,
                titleSpacing: 11,
                thumbnailWidth: 58,
                thumbnailHeight: 46,
                thumbnailCornerRadius: 9,
                statusIndicatorWidth: 28
            )
        }

        return LayoutMetrics(
            rowHorizontalPadding: 20,
            rowVerticalPadding: 12,
            titleSpacing: 13,
            thumbnailWidth: 76,
            thumbnailHeight: 52,
            thumbnailCornerRadius: 10,
            statusIndicatorWidth: 34
        )
    }

    static var progressTransition: some Transition {
        .opacity.combined(with: .move(edge: .top))
    }
}
#endif
