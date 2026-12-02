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
    }

    enum Metrics {
        static let rowSpacing: CGFloat = 10
        static let rowCornerRadius: CGFloat = 18
        static let thumbnailBorderOpacity: CGFloat = 0.14
        static let accessorySpacing: CGFloat = 8
        static let progressBarHeight: CGFloat = 6
    }

    static func metrics(isCompact: Bool) -> LayoutMetrics {
        if isCompact {
            return LayoutMetrics(
                rowHorizontalPadding: 12,
                rowVerticalPadding: 12,
                titleSpacing: 10,
                thumbnailWidth: 64,
                thumbnailHeight: 52,
                thumbnailCornerRadius: 10,
                statusIndicatorWidth: 28
            )
        }

        return LayoutMetrics(
            rowHorizontalPadding: 14,
            rowVerticalPadding: 14,
            titleSpacing: 13,
            thumbnailWidth: 84,
            thumbnailHeight: 58,
            thumbnailCornerRadius: 11,
            statusIndicatorWidth: 34
        )
    }

    static var progressTransition: some Transition {
        .opacity.combined(with: .move(edge: .top))
    }
}
#endif
