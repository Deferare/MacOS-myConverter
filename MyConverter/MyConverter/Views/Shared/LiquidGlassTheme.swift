import SwiftUI
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

/// Signature color tokens extracted directly from the Morphing Lens Liquid Glass AppIcon.
enum LiquidGlassBrandPalette {
    static let cobaltTop = Color(red: 0.12, green: 0.48, blue: 1.00)
    static let cobaltBottom = Color(red: 0.04, green: 0.26, blue: 0.88)
    static let tealTop = Color(red: 0.00, green: 0.84, blue: 0.76)
    static let tealBottom = Color(red: 0.00, green: 0.62, blue: 0.78)

    static let lightCanvasTop = Color(red: 0.968, green: 0.978, blue: 0.996)
    static let lightCanvasBottom = Color(red: 0.916, green: 0.938, blue: 0.978)
    static let darkCanvasTop = Color(red: 0.052, green: 0.064, blue: 0.090)
    static let darkCanvasBottom = Color(red: 0.030, green: 0.040, blue: 0.060)

    static let inputGradient = LinearGradient(
        colors: [cobaltTop, cobaltBottom],
        startPoint: .top,
        endPoint: .bottom
    )

    static let outputGradient = LinearGradient(
        colors: [tealTop, tealBottom],
        startPoint: .top,
        endPoint: .bottom
    )
}

/// GPU-friendly optical backdrop with soft Cobalt/Teal caustics that real translucent glass catches.
struct LiquidGlassCanvasBackdrop: View, Equatable {
    let primaryTint: Color
    let secondaryTint: Color

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    init(
        primaryTint: Color = LiquidGlassBrandPalette.cobaltTop,
        secondaryTint: Color = LiquidGlassBrandPalette.tealTop
    ) {
        self.primaryTint = primaryTint
        self.secondaryTint = secondaryTint
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.primaryTint == rhs.primaryTint && lhs.secondaryTint == rhs.secondaryTint
    }

    var body: some View {
        ZStack {
            baseLayer

            if !reduceTransparency {
                causticLayer
            }
        }
        .ignoresSafeArea()
    }

    @ViewBuilder
    private var baseLayer: some View {
        if reduceTransparency {
            #if os(macOS)
            Color(nsColor: .windowBackgroundColor)
            #else
            Color(uiColor: .systemGroupedBackground)
            #endif
        } else {
            LinearGradient(
                colors: colorScheme == .dark
                    ? [LiquidGlassBrandPalette.darkCanvasTop, LiquidGlassBrandPalette.darkCanvasBottom]
                    : [LiquidGlassBrandPalette.lightCanvasTop, LiquidGlassBrandPalette.lightCanvasBottom],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    private var causticLayer: some View {
        GeometryReader { proxy in
            let maxDimension = max(proxy.size.width, proxy.size.height, 420)
            let isDark = colorScheme == .dark

            ZStack {
                RadialGradient(
                    colors: [
                        primaryTint.opacity(isDark ? 0.20 : 0.12),
                        primaryTint.opacity(isDark ? 0.06 : 0.035),
                        .clear
                    ],
                    center: UnitPoint(x: 0.84, y: 0.10),
                    startRadius: maxDimension * 0.02,
                    endRadius: maxDimension * 0.60
                )

                RadialGradient(
                    colors: [
                        secondaryTint.opacity(isDark ? 0.16 : 0.10),
                        secondaryTint.opacity(isDark ? 0.045 : 0.025),
                        .clear
                    ],
                    center: UnitPoint(x: 0.14, y: 0.88),
                    startRadius: maxDimension * 0.02,
                    endRadius: maxDimension * 0.56
                )
            }
        }
    }
}

/// True translucent Liquid Glass content surface with optical top-edge specular bevel
/// and optional interactive pointer-tracking rim highlight.
struct LiquidGlassSurfaceCard<Content: View>: View {
    let tint: Color
    let secondaryTint: Color
    let cornerRadius: CGFloat
    let contentPadding: CGFloat
    let isDropTargeted: Bool
    let isHovered: Bool
    let hoverUnitPoint: UnitPoint?
    let content: Content

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    init(
        tint: Color = LiquidGlassBrandPalette.cobaltTop,
        secondaryTint: Color = LiquidGlassBrandPalette.tealTop,
        cornerRadius: CGFloat = 24,
        contentPadding: CGFloat = 22,
        isDropTargeted: Bool = false,
        isHovered: Bool = false,
        hoverUnitPoint: UnitPoint? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.tint = tint
        self.secondaryTint = secondaryTint
        self.cornerRadius = cornerRadius
        self.contentPadding = contentPadding
        self.isDropTargeted = isDropTargeted
        self.isHovered = isHovered
        self.hoverUnitPoint = hoverUnitPoint
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        content
            .padding(contentPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                surfaceBackground(in: shape)
            }
            .overlay {
                surfaceBorder(in: shape)
            }
            .clipShape(shape)
            .shadow(
                color: shadowColor,
                radius: isDropTargeted ? 24 : (isHovered ? 18 : 14),
                x: 0,
                y: isDropTargeted ? 10 : 6
            )
    }

    @ViewBuilder
    private func surfaceBackground(in shape: RoundedRectangle) -> some View {
        if reduceTransparency {
            #if os(macOS)
            shape.fill(Color(nsColor: .controlBackgroundColor))
            #else
            shape.fill(Color(uiColor: .secondarySystemGroupedBackground))
            #endif
        } else {
            ZStack {
                shape.fill(.ultraThinMaterial)

                // Optical top-down frost sheen
                shape.fill(
                    LinearGradient(
                        colors: colorScheme == .dark
                            ? [
                                Color.white.opacity(isDropTargeted ? 0.085 : (isHovered ? 0.068 : 0.055)),
                                Color.white.opacity(0.012)
                            ]
                            : [
                                Color.white.opacity(isDropTargeted ? 0.72 : (isHovered ? 0.64 : 0.56)),
                                Color.white.opacity(0.28)
                            ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

                if isDropTargeted {
                    shape.fill(
                        LinearGradient(
                            colors: [
                                tint.opacity(colorScheme == .dark ? 0.14 : 0.08),
                                secondaryTint.opacity(colorScheme == .dark ? 0.09 : 0.05)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                }
            }
        }
    }

    @ViewBuilder
    private func surfaceBorder(in shape: RoundedRectangle) -> some View {
        ZStack {
            if isDropTargeted {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [tint.opacity(0.85), secondaryTint.opacity(0.85)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.75
                )
            } else {
                // Crisp Liquid Glass top-leading specular bevel fading softly toward bottom
                shape.strokeBorder(
                    LinearGradient(
                        colors: colorScheme == .dark
                            ? [
                                Color.white.opacity(0.22),
                                Color.white.opacity(0.07),
                                Color.white.opacity(0.03)
                            ]
                            : [
                                Color.white.opacity(0.95),
                                Color.white.opacity(0.42),
                                Color.black.opacity(0.06)
                            ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )

                // Interactive specular edge glint tracking pointer position on hover
                if let hoverUnitPoint, isHovered {
                    shape.strokeBorder(
                        RadialGradient(
                            colors: [
                                Color.white.opacity(colorScheme == .dark ? 0.48 : 0.95),
                                tint.opacity(colorScheme == .dark ? 0.38 : 0.34),
                                .clear
                            ],
                            center: hoverUnitPoint,
                            startRadius: 4,
                            endRadius: 210
                        ),
                        lineWidth: 1.25
                    )
                }
            }
        }
    }

    private var shadowColor: Color {
        if isDropTargeted {
            return tint.opacity(colorScheme == .dark ? 0.24 : 0.15)
        }
        return Color.black.opacity(colorScheme == .dark ? 0.22 : 0.05)
    }
}

/// Sleek frosted glass pill surface for pickers and compact inputs inside settings cards.
struct LiquidGlassControlSurface: View {
    var cornerRadius: CGFloat = 999
    var isDisabled: Bool = false
    var isHighlighted: Bool = false
    var accentTint: Color = .accentColor

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        shape
            .fill(fillStyle)
            .overlay {
                shape.strokeBorder(borderStyle, lineWidth: isHighlighted ? 1.15 : 0.85)
            }
            .shadow(
                color: Color.black.opacity(colorScheme == .dark ? 0.12 : 0.035),
                radius: 3,
                x: 0,
                y: 1
            )
    }

    private var fillStyle: AnyShapeStyle {
        if reduceTransparency {
            #if os(macOS)
            return AnyShapeStyle(Color(nsColor: .textBackgroundColor))
            #else
            return AnyShapeStyle(Color(uiColor: .tertiarySystemGroupedBackground))
            #endif
        }
        if colorScheme == .dark {
            return AnyShapeStyle(
                LinearGradient(
                    colors: [
                        Color.white.opacity(isDisabled ? 0.03 : (isHighlighted ? 0.14 : 0.095)),
                        Color.white.opacity(isDisabled ? 0.02 : (isHighlighted ? 0.08 : 0.055))
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
        }
        return AnyShapeStyle(
            LinearGradient(
                colors: [
                    Color.white.opacity(isDisabled ? 0.45 : (isHighlighted ? 0.98 : 0.88)),
                    Color.white.opacity(isDisabled ? 0.35 : (isHighlighted ? 0.88 : 0.72))
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    private var borderStyle: AnyShapeStyle {
        if isHighlighted && !isDisabled {
            return AnyShapeStyle(accentTint.opacity(0.55))
        }
        if colorScheme == .dark {
            return AnyShapeStyle(
                LinearGradient(
                    colors: [
                        Color.white.opacity(isDisabled ? 0.05 : 0.20),
                        Color.white.opacity(isDisabled ? 0.03 : 0.07)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
        }
        return AnyShapeStyle(
            LinearGradient(
                colors: [
                    Color.white.opacity(0.95),
                    Color.black.opacity(isDisabled ? 0.04 : 0.09)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }
}

/// Calibrated hairline divider for unified grouped cards.
struct LiquidGlassHairlineDivider: View {
    var leadingInset: CGFloat = 0
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Rectangle()
            .fill(
                colorScheme == .dark
                    ? Color.white.opacity(0.08)
                    : Color.black.opacity(0.065)
            )
            .frame(height: 1)
            .padding(.leading, leadingInset)
    }
}

/// Minimal section title header placed inside settings cards.
struct LiquidGlassCardHeader<Trailing: View>: View {
    let title: LocalizedStringKey
    let systemImage: String
    let tint: Color
    let trailing: Trailing

    init(
        title: LocalizedStringKey,
        systemImage: String,
        tint: Color,
        @ViewBuilder trailing: () -> Trailing = { EmptyView() }
    ) {
        self.title = title
        self.systemImage = systemImage
        self.tint = tint
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tint)
                .accessibilityHidden(true)

            Text(title)
                .font(.headline.weight(.semibold))
                .foregroundStyle(.primary)
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 8)

            trailing
        }
    }
}
