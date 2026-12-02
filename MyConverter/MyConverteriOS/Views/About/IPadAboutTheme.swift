#if os(iOS)
import SwiftUI

enum IPadAboutThemeMetrics {
    static let horizontalPadding: CGFloat = 20
    static let compactHorizontalPadding: CGFloat = 16
    static let verticalPadding: CGFloat = 24
    static let panelCornerRadius: CGFloat = 24
    static let heroIconSize: CGFloat = 100
    static let compactHeroIconSize: CGFloat = 84
}

struct IPadAboutBackground: View, Equatable {
    var body: some View {
        LiquidGlassCanvasBackdrop(
            primaryTint: LiquidGlassBrandPalette.cobaltTop,
            secondaryTint: LiquidGlassBrandPalette.tealTop
        )
    }
}

struct IPadAboutPanelCard<Content: View>: View {
    let contentPadding: CGFloat
    let content: Content

    init(
        contentPadding: CGFloat = 22,
        @ViewBuilder content: () -> Content
    ) {
        self.contentPadding = contentPadding
        self.content = content()
    }

    var body: some View {
        LiquidGlassSurfaceCard(
            tint: LiquidGlassBrandPalette.cobaltTop,
            secondaryTint: LiquidGlassBrandPalette.tealTop,
            cornerRadius: IPadAboutThemeMetrics.panelCornerRadius,
            contentPadding: contentPadding
        ) {
            content
        }
    }
}
#endif
