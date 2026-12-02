#if os(iOS)
import SwiftUI

enum IPadMediaConverterStyle {
    static let sectionTitleFont = Font.subheadline.weight(.semibold)
    static let panelCornerRadius: CGFloat = 24
    static let compactPanelCornerRadius: CGFloat = 22
    static let panelPadding: CGFloat = 22
    static let compactPanelPadding: CGFloat = 16
    static let settingsSectionSpacing: CGFloat = 14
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

struct IPadEmptySettingsPanel: View {
    let kind: ContentViewModel.MediaKind
    let settingMetrics: ConverterSettingMetrics
    let isCompact: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        LiquidGlassSurfaceCard(
            tint: kind.liquidGlassTint,
            secondaryTint: kind.secondaryGlassTint,
            cornerRadius: isCompact ? IPadMediaConverterStyle.compactPanelCornerRadius : IPadMediaConverterStyle.panelCornerRadius,
            contentPadding: isCompact ? 16 : 18
        ) {
            HStack(spacing: 12) {
                Image(systemName: "slider.horizontal.3")
                    .font(.body.weight(.medium))
                    .foregroundStyle(kind.accessibleTint(for: colorScheme))
                    .frame(width: 24, alignment: .center)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Conversion Settings")
                        .font(IPadMediaConverterStyle.sectionTitleFont)
                        .accessibilityAddTraits(.isHeader)

                    Text("Import files to unlock compatible conversion settings.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)
            }
        }
        .converterSettingMetrics(settingMetrics)
    }
}
#endif
