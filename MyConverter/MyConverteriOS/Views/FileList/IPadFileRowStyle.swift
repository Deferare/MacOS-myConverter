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
        static let rowCornerRadius: CGFloat = 16
        static let thumbnailBorderOpacity: CGFloat = 0.12
        static let accessorySpacing: CGFloat = 8
        static let progressBarHeight: CGFloat = 6
    }

    static func metrics(isCompact: Bool) -> LayoutMetrics {
        if isCompact {
            return LayoutMetrics(
                rowHorizontalPadding: 14,
                rowVerticalPadding: 16,
                titleSpacing: 10,
                thumbnailWidth: 68,
                thumbnailHeight: 56,
                thumbnailCornerRadius: 10,
                statusIndicatorWidth: 30
            )
        }

        return LayoutMetrics(
            rowHorizontalPadding: 18,
            rowVerticalPadding: 20,
            titleSpacing: 12,
            thumbnailWidth: 92,
            thumbnailHeight: 64,
            thumbnailCornerRadius: 10,
            statusIndicatorWidth: 36
        )
    }

    static var progressTransition: AnyTransition {
        .asymmetric(
            insertion: .opacity.combined(with: .move(edge: .top)),
            removal: .opacity.combined(with: .move(edge: .top))
        )
    }
}

struct IPadFileRowBackground: View {
    var body: some View {
        RoundedRectangle(cornerRadius: IPadFileRowStyle.Metrics.rowCornerRadius, style: .continuous)
            .fill(.white.opacity(0.06))
            .overlay(
                RoundedRectangle(cornerRadius: IPadFileRowStyle.Metrics.rowCornerRadius, style: .continuous)
                    .stroke(.white.opacity(0.10), lineWidth: 1)
            )
    }
}
#endif
