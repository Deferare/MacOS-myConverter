#if os(macOS)
import AppKit
import SwiftUI

struct LiquidGlassBackdrop: View {
    let tint: Color
    var secondaryTint: Color = LiquidGlassBrandPalette.tealTop

    var body: some View {
        LiquidGlassCanvasBackdrop(
            primaryTint: tint,
            secondaryTint: secondaryTint
        )
    }
}

struct MediaKindBackdrop: View, Equatable {
    let kind: ContentViewModel.MediaKind

    static func == (lhs: MediaKindBackdrop, rhs: MediaKindBackdrop) -> Bool {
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
