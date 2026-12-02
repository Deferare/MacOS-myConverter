#if os(iOS)
import SwiftUI

enum IPadMediaConverterStyle {
    static let panelCornerRadius: CGFloat = 24
    static let compactPanelCornerRadius: CGFloat = 22
    static let panelPadding: CGFloat = 20
    static let compactPanelPadding: CGFloat = 16
}

struct IPadMediaConverterBackground: View, Equatable {
    let kind: ContentViewModel.MediaKind

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.kind == rhs.kind
    }

    var body: some View {
        LiquidGlassCanvasBackdrop(
            primaryTint: kind.liquidGlassTint,
            secondaryTint: kind.secondaryGlassTint
        )
    }
}
#endif
