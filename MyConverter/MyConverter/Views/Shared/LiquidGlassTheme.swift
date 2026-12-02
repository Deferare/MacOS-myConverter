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

    static let lightCanvasTop = Color(red: 0.972, green: 0.980, blue: 0.996)
    static let lightCanvasBottom = Color(red: 0.922, green: 0.942, blue: 0.978)
    static let darkCanvasTop = Color(red: 0.058, green: 0.070, blue: 0.095)
    static let darkCanvasBottom = Color(red: 0.036, green: 0.046, blue: 0.066)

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

/// Quiet, GPU-friendly optical backdrop with restrained Cobalt/Teal caustics.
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
                        primaryTint.opacity(isDark ? 0.16 : 0.10),
                        primaryTint.opacity(isDark ? 0.045 : 0.03),
                        .clear
                    ],
                    center: UnitPoint(x: 0.85, y: 0.08),
                    startRadius: maxDimension * 0.02,
                    endRadius: maxDimension * 0.58
                )

                RadialGradient(
                    colors: [
                        secondaryTint.opacity(isDark ? 0.13 : 0.085),
                        secondaryTint.opacity(isDark ? 0.035 : 0.02),
                        .clear
                    ],
                    center: UnitPoint(x: 0.12, y: 0.90),
                    startRadius: maxDimension * 0.02,
                    endRadius: maxDimension * 0.54
                )
            }
        }
    }
}

/// Clean, restrained optical surface card for primary content sections.
struct LiquidGlassSurfaceCard<Content: View>: View {
    let tint: Color
    let secondaryTint: Color
    let cornerRadius: CGFloat
    let contentPadding: CGFloat
    let isDropTargeted: Bool
    let isHovered: Bool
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
        @ViewBuilder content: () -> Content
    ) {
        self.tint = tint
        self.secondaryTint = secondaryTint
        self.cornerRadius = cornerRadius
        self.contentPadding = contentPadding
        self.isDropTargeted = isDropTargeted
        self.isHovered = isHovered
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
                radius: isDropTargeted ? 22 : (isHovered ? 16 : 12),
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
                shape.fill(
                    colorScheme == .dark
                        ? AnyShapeStyle(Color.white.opacity(isDropTargeted ? 0.075 : (isHovered ? 0.062 : 0.048)))
                        : AnyShapeStyle(Color.white.opacity(isDropTargeted ? 0.86 : (isHovered ? 0.80 : 0.72)))
                )

                if isDropTargeted || isHovered {
                    shape.fill(
                        LinearGradient(
                            colors: [
                                tint.opacity(isDropTargeted ? (colorScheme == .dark ? 0.12 : 0.075) : (colorScheme == .dark ? 0.045 : 0.03)),
                                secondaryTint.opacity(isDropTargeted ? (colorScheme == .dark ? 0.08 : 0.045) : (colorScheme == .dark ? 0.025 : 0.015))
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
        if isDropTargeted {
            shape.strokeBorder(
                LinearGradient(
                    colors: [tint.opacity(0.78), secondaryTint.opacity(0.78)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 1.75
            )
        } else if isHovered {
            shape.strokeBorder(
                LinearGradient(
                    colors: [
                        tint.opacity(colorScheme == .dark ? 0.36 : 0.28),
                        secondaryTint.opacity(colorScheme == .dark ? 0.28 : 0.22)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 1
            )
        } else {
            shape.strokeBorder(
                LinearGradient(
                    colors: colorScheme == .dark
                        ? [Color.white.opacity(0.13), Color.white.opacity(0.04)]
                        : [Color.white.opacity(0.95), Color.black.opacity(0.06)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 1
            )
        }
    }

    private var shadowColor: Color {
        if isDropTargeted {
            return tint.opacity(colorScheme == .dark ? 0.22 : 0.14)
        }
        return Color.black.opacity(colorScheme == .dark ? 0.18 : 0.045)
    }
}

/// Clean nested surface for file queue rows with quiet hover & status feedback.
struct LiquidGlassRowSurface: View {
    let tint: Color
    var secondaryTint: Color = LiquidGlassBrandPalette.tealTop
    var cornerRadius: CGFloat = 16
    var isConverting: Bool = false
    var isCompleted: Bool = false
    var isHovered: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        ZStack {
            shape.fill(fillColor)

            if isConverting {
                shape.fill(
                    LinearGradient(
                        colors: [
                            tint.opacity(colorScheme == .dark ? 0.10 : 0.06),
                            .clear
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
            }
        }
        .overlay {
            shape.strokeBorder(borderStyle, lineWidth: isConverting ? 1.25 : 1)
        }
    }

    private var fillColor: Color {
        if reduceTransparency {
            #if os(macOS)
            return Color(nsColor: .textBackgroundColor)
            #else
            return Color(uiColor: .systemBackground)
            #endif
        }
        if colorScheme == .dark {
            return Color.white.opacity(isHovered ? 0.085 : 0.05)
        }
        return Color.white.opacity(isHovered ? 0.92 : 0.78)
    }

    private var borderStyle: AnyShapeStyle {
        if isConverting {
            return AnyShapeStyle(
                LinearGradient(
                    colors: [tint.opacity(0.55), secondaryTint.opacity(0.45)],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
        }
        if isCompleted {
            return AnyShapeStyle(
                Color.green.opacity(colorScheme == .dark ? 0.24 : 0.20)
            )
        }
        if colorScheme == .dark {
            return AnyShapeStyle(Color.white.opacity(isHovered ? 0.15 : 0.08))
        }
        return AnyShapeStyle(Color.black.opacity(isHovered ? 0.10 : 0.06))
    }
}

/// Clean, tactile control well for pickers and text inputs inside settings cards.
struct LiquidGlassControlSurface: View {
    let cornerRadius: CGFloat
    var isDisabled: Bool = false
    var isHighlighted: Bool = false
    var accentTint: Color = .accentColor

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        shape
            .fill(fillColor)
            .overlay {
                shape.strokeBorder(borderColor, lineWidth: isHighlighted ? 1.2 : 1)
            }
    }

    private var fillColor: Color {
        if reduceTransparency {
            #if os(macOS)
            return Color(nsColor: .textBackgroundColor)
            #else
            return Color(uiColor: .tertiarySystemGroupedBackground)
            #endif
        }
        if colorScheme == .dark {
            return Color.white.opacity(isDisabled ? 0.03 : (isHighlighted ? 0.11 : 0.075))
        }
        return Color.white.opacity(isDisabled ? 0.45 : (isHighlighted ? 0.96 : 0.84))
    }

    private var borderColor: Color {
        if isHighlighted && !isDisabled {
            return accentTint.opacity(0.55)
        }
        if colorScheme == .dark {
            return Color.white.opacity(isDisabled ? 0.05 : 0.12)
        }
        return Color.black.opacity(isDisabled ? 0.045 : 0.09)
    }
}

/// Calibrated hairline divider for optical cards.
struct LiquidGlassHairlineDivider: View {
    var leadingInset: CGFloat = 0
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Rectangle()
            .fill(
                colorScheme == .dark
                    ? Color.white.opacity(0.08)
                    : Color.black.opacity(0.07)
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
