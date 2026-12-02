import SwiftUI

private enum AboutThemeMetrics {
    static let cardCornerRadius: CGFloat = 24
    static let rowIconWidth: CGFloat = 22
    static let rowIconSpacing: CGFloat = 14
    static let rowHorizontalPadding: CGFloat = 12
    static let rowVerticalPadding: CGFloat = 13
    static let dividerLeadingInset: CGFloat = rowHorizontalPadding + rowIconWidth + rowIconSpacing
}

struct AboutPanelCard<Content: View>: View {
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
            cornerRadius: AboutThemeMetrics.cardCornerRadius,
            contentPadding: contentPadding
        ) {
            content
        }
    }
}

struct AboutSectionDivider: View {
    var body: some View {
        LiquidGlassHairlineDivider(leadingInset: AboutThemeMetrics.dividerLeadingInset)
            .padding(.trailing, AboutThemeMetrics.rowHorizontalPadding)
    }
}

struct AboutMetadataRow: View {
    let title: LocalizedStringKey
    let value: String
    let systemImage: String
    var trailingSystemImage: String? = nil
    var emphasizesValue = false
    var isInteractive = false

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        HStack(alignment: .center, spacing: AboutThemeMetrics.rowIconSpacing) {
            Image(systemName: systemImage)
                .font(.body.weight(.medium))
                .foregroundStyle(emphasizesValue ? Color.accentColor : .secondary)
                .frame(width: AboutThemeMetrics.rowIconWidth, alignment: .center)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                Text(value)
                    .font(.body.weight(.medium))
                    .foregroundStyle(emphasizesValue ? Color.accentColor : .primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .layoutPriority(1)
            .frame(maxWidth: .infinity, alignment: .leading)

            if let trailingSystemImage {
                Image(systemName: trailingSystemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isHovered ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary))
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, AboutThemeMetrics.rowHorizontalPadding)
        .padding(.vertical, AboutThemeMetrics.rowVerticalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if isInteractive && isHovered {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        colorScheme == .dark
                            ? Color.white.opacity(0.06)
                            : Color.black.opacity(0.04)
                    )
            }
        }
        #if os(macOS)
        .onHover { hovering in
            guard isInteractive else { return }
            withAnimation(.easeOut(duration: 0.14)) {
                isHovered = hovering
            }
        }
        #endif
        .accessibilityElement(children: .combine)
    }
}
