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

/// Interactive physical-glass wrapper for the Morphing Lens AppIcon in About.
/// Responds to pointer hover with smooth 3D glass tilt + specular sheen, and springs on tap.
struct InteractiveAboutAppIcon<IconContent: View>: View {
    let size: CGFloat
    let iconContent: IconContent

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoverLocation: CGPoint?
    @State private var isBouncing = false
    @State private var tapCount = 0

    init(
        size: CGFloat,
        @ViewBuilder iconContent: () -> IconContent
    ) {
        self.size = size
        self.iconContent = iconContent()
    }

    private var cornerRadius: CGFloat {
        size * 0.225
    }

    private var isHovered: Bool {
        hoverLocation != nil
    }

    private var hoverUnitPoint: UnitPoint {
        guard let loc = hoverLocation, size > 0 else {
            return .center
        }
        return UnitPoint(
            x: min(max(loc.x / size, 0), 1),
            y: min(max(loc.y / size, 0), 1)
        )
    }

    private var tiltX: Double {
        guard !reduceMotion, isHovered else { return 0 }
        return Double(0.5 - hoverUnitPoint.y) * 16
    }

    private var tiltY: Double {
        guard !reduceMotion, isHovered else { return 0 }
        return Double(hoverUnitPoint.x - 0.5) * 16
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        iconContent
            .frame(width: size, height: size)
            .clipShape(shape)
            .overlay {
                if isHovered && !reduceMotion {
                    shape
                        .fill(
                            RadialGradient(
                                colors: [
                                    Color.white.opacity(colorScheme == .dark ? 0.28 : 0.42),
                                    Color.white.opacity(0.06),
                                    .clear
                                ],
                                center: hoverUnitPoint,
                                startRadius: 2,
                                endRadius: size * 0.72
                            )
                        )
                        .allowsHitTesting(false)
                }
            }
            .overlay {
                shape.strokeBorder(
                    Color.white.opacity(colorScheme == .dark ? (isHovered ? 0.26 : 0.14) : (isHovered ? 0.95 : 0.80)),
                    lineWidth: 1
                )
            }
            .background {
                HStack(spacing: -12) {
                    Circle()
                        .fill(LiquidGlassBrandPalette.cobaltTop.opacity(colorScheme == .dark ? (isHovered ? 0.36 : 0.22) : (isHovered ? 0.20 : 0.12)))
                        .frame(width: size * 0.62, height: size * 0.62)
                        .blur(radius: 20)

                    Circle()
                        .fill(LiquidGlassBrandPalette.tealTop.opacity(colorScheme == .dark ? (isHovered ? 0.34 : 0.20) : (isHovered ? 0.20 : 0.12)))
                        .frame(width: size * 0.62, height: size * 0.62)
                        .blur(radius: 20)
                }
                .scaleEffect(isHovered || isBouncing ? 1.12 : 1.0)
            }
            .shadow(
                color: .black.opacity(colorScheme == .dark ? 0.32 : 0.12),
                radius: isHovered ? 18 : 13,
                y: isHovered ? 9 : 6
            )
            .rotation3DEffect(.degrees(tiltX), axis: (x: 1, y: 0, z: 0), perspective: 0.6)
            .rotation3DEffect(.degrees(tiltY), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
            .scaleEffect(reduceMotion ? 1.0 : (isBouncing ? 0.94 : (isHovered ? 1.04 : 1.0)))
            .contentShape(shape)
            .onTapGesture {
                triggerBounce()
            }
            .onContinuousHover(coordinateSpace: .local) { phase in
                guard !reduceMotion else { return }
                switch phase {
                case let .active(location):
                    hoverLocation = location
                case .ended:
                    withAnimation(.spring(response: 0.36, dampingFraction: 0.72)) {
                        hoverLocation = nil
                    }
                }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.68), value: isHovered)
            .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.56), value: isBouncing)
            #if os(iOS)
            .sensoryFeedback(.impact(weight: .light), trigger: tapCount)
            #endif
            .accessibilityHidden(true)
    }

    private func triggerBounce() {
        tapCount += 1
        guard !reduceMotion else { return }
        isBouncing = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(120))
            isBouncing = false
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        HStack(alignment: .center, spacing: AboutThemeMetrics.rowIconSpacing) {
            Image(systemName: systemImage)
                .font(.body.weight(.medium))
                .foregroundStyle(emphasizesValue ? Color.accentColor : (isHovered ? Color.primary : Color.secondary))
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
                    .offset(x: isInteractive && isHovered && !reduceMotion ? 2 : 0)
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
                            ? Color.white.opacity(0.065)
                            : Color.black.opacity(0.04)
                    )
            }
        }
        #if os(macOS)
        .onHover { hovering in
            guard isInteractive else { return }
            withAnimation(.easeOut(duration: 0.16)) {
                isHovered = hovering
            }
        }
        #endif
        .accessibilityElement(children: .combine)
    }
}
