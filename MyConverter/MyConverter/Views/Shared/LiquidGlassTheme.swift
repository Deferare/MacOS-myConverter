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
    static let darkCanvasTop = Color(red: 0.048, green: 0.062, blue: 0.092)
    static let darkCanvasBottom = Color(red: 0.026, green: 0.036, blue: 0.058)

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

/// GPU-friendly optical backdrop with soft Cobalt/Teal caustics that cross-fade smoothly across tabs.
/// Includes a gentle central refraction glow so centered glass cards on both macOS and iPadOS catch rich color.
struct LiquidGlassCanvasBackdrop: View, Equatable {
    let primaryTint: Color
    let secondaryTint: Color

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.42), value: primaryTint)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.42), value: secondaryTint)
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
                // Upper-right primary caustic
                RadialGradient(
                    colors: [
                        primaryTint.opacity(isDark ? 0.24 : 0.14),
                        primaryTint.opacity(isDark ? 0.08 : 0.045),
                        .clear
                    ],
                    center: UnitPoint(x: 0.82, y: 0.12),
                    startRadius: maxDimension * 0.02,
                    endRadius: maxDimension * 0.62
                )

                // Lower-left secondary caustic
                RadialGradient(
                    colors: [
                        secondaryTint.opacity(isDark ? 0.19 : 0.12),
                        secondaryTint.opacity(isDark ? 0.06 : 0.035),
                        .clear
                    ],
                    center: UnitPoint(x: 0.16, y: 0.86),
                    startRadius: maxDimension * 0.02,
                    endRadius: maxDimension * 0.58
                )

                // Subtle central refractive wash so centered glass cards feel luminous on large iPad/Mac canvases
                RadialGradient(
                    colors: [
                        primaryTint.opacity(isDark ? 0.10 : 0.06),
                        secondaryTint.opacity(isDark ? 0.06 : 0.035),
                        .clear
                    ],
                    center: UnitPoint(x: 0.50, y: 0.46),
                    startRadius: maxDimension * 0.01,
                    endRadius: maxDimension * 0.48
                )
            }
        }
    }
}

/// True translucent Liquid Glass content surface calibrated per platform:
/// - macOS uses vibrant `.ultraThinMaterial` paired with crisp specular rim highlights.
/// - iOS/iPadOS avoids UIKit's muddy desaturated gray material fog by rendering a pure,
///   luminous crystal-glass tint layer that lets the Cobalt/Teal optical canvas breathe cleanly.
struct LiquidGlassSurfaceCard<Content: View>: View {
    let tint: Color
    let secondaryTint: Color
    let cornerRadius: CGFloat
    let contentPadding: CGFloat
    let isDropTargeted: Bool
    let isHovered: Bool
    let hoverUnitPoint: UnitPoint?
    let tracksPointerCatchlight: Bool
    let content: Content

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pointerHoverModel = LiquidGlassPointerHoverModel()

    init(
        tint: Color = LiquidGlassBrandPalette.cobaltTop,
        secondaryTint: Color = LiquidGlassBrandPalette.tealTop,
        cornerRadius: CGFloat = 24,
        contentPadding: CGFloat = 22,
        isDropTargeted: Bool = false,
        isHovered: Bool = false,
        hoverUnitPoint: UnitPoint? = nil,
        tracksPointerCatchlight: Bool = true,
        @ViewBuilder content: () -> Content
    ) {
        self.tint = tint
        self.secondaryTint = secondaryTint
        self.cornerRadius = cornerRadius
        self.contentPadding = contentPadding
        self.isDropTargeted = isDropTargeted
        self.isHovered = isHovered
        self.hoverUnitPoint = hoverUnitPoint
        self.tracksPointerCatchlight = tracksPointerCatchlight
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
            .onGeometryChange(for: CGSize.self) { proxy in
                proxy.size
            } action: { newSize in
                guard tracksPointerCatchlight, hoverUnitPoint == nil else { return }
                pointerHoverModel.updateSize(newSize)
            }
            .onContinuousHover(coordinateSpace: .local) { phase in
                guard tracksPointerCatchlight, hoverUnitPoint == nil, !reduceMotion else { return }
                switch phase {
                case let .active(location):
                    pointerHoverModel.updateLocation(location)
                case .ended:
                    withAnimation(.easeOut(duration: 0.28)) {
                        pointerHoverModel.clearLocation()
                    }
                }
            }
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
            #if os(macOS)
            ZStack {
                shape.fill(.ultraThinMaterial)

                shape.fill(
                    LinearGradient(
                        colors: colorScheme == .dark
                            ? [
                                Color.white.opacity(isDropTargeted ? 0.075 : 0.052),
                                Color.white.opacity(0.012)
                            ]
                            : [
                                Color.white.opacity(isDropTargeted ? 0.72 : (isHovered ? 0.66 : 0.58)),
                                Color.white.opacity(0.28)
                            ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

                if isDropTargeted || isHovered {
                    shape.fill(
                        LinearGradient(
                            colors: [
                                tint.opacity(isDropTargeted ? (colorScheme == .dark ? 0.16 : 0.09) : (colorScheme == .dark ? 0.07 : 0.04)),
                                secondaryTint.opacity(isDropTargeted ? (colorScheme == .dark ? 0.10 : 0.055) : (colorScheme == .dark ? 0.04 : 0.02))
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                }
            }
            #else
            // Pure optical crystal translucency on iOS/iPadOS — avoids UIKit's gray-veiled blur fog
            ZStack {
                shape.fill(
                    LinearGradient(
                        colors: colorScheme == .dark
                            ? [
                                Color(red: 0.11, green: 0.15, blue: 0.23).opacity(isDropTargeted ? 0.54 : (isHovered ? 0.46 : 0.38)),
                                Color(red: 0.06, green: 0.09, blue: 0.15).opacity(isDropTargeted ? 0.46 : 0.32)
                            ]
                            : [
                                Color.white.opacity(isDropTargeted ? 0.84 : (isHovered ? 0.78 : 0.70)),
                                Color.white.opacity(isDropTargeted ? 0.68 : 0.52)
                            ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

                // Subtle Cobalt/Teal chromatic glass depth matching macOS vibrancy
                shape.fill(
                    LinearGradient(
                        colors: [
                            tint.opacity(isDropTargeted ? (colorScheme == .dark ? 0.18 : 0.11) : (colorScheme == .dark ? 0.085 : 0.045)),
                            secondaryTint.opacity(isDropTargeted ? (colorScheme == .dark ? 0.12 : 0.07) : (colorScheme == .dark ? 0.045 : 0.025)),
                            .clear
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

                // Crisp top-down glass sheen
                shape.fill(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(colorScheme == .dark ? 0.09 : 0.42),
                            .clear
                        ],
                        startPoint: .top,
                        endPoint: .center
                    )
                )
            }
            #endif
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
                shape.strokeBorder(
                    LinearGradient(
                        colors: colorScheme == .dark
                            ? [
                                Color.white.opacity(0.24),
                                tint.opacity(0.14),
                                Color.white.opacity(0.05)
                            ]
                            : [
                                Color.white.opacity(0.96),
                                Color.white.opacity(0.50),
                                tint.opacity(0.14)
                            ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )

                if let unit = hoverUnitPoint, isHovered {
                    shape.strokeBorder(
                        RadialGradient(
                            colors: [
                                Color.white.opacity(colorScheme == .dark ? 0.52 : 0.95),
                                tint.opacity(colorScheme == .dark ? 0.42 : 0.36),
                                .clear
                            ],
                            center: unit,
                            startRadius: 4,
                            endRadius: 210
                        ),
                        lineWidth: 1.25
                    )
                } else if tracksPointerCatchlight && hoverUnitPoint == nil {
                    LiquidGlassPointerRimOverlay(
                        cornerRadius: cornerRadius,
                        tint: tint,
                        model: pointerHoverModel
                    )
                }
            }
        }
    }

    private var shadowColor: Color {
        if isDropTargeted {
            return tint.opacity(colorScheme == .dark ? 0.28 : 0.16)
        }
        return Color.black.opacity(colorScheme == .dark ? 0.22 : 0.05)
    }
}

@Observable
private final class LiquidGlassPointerHoverModel {
    var location: CGPoint?
    var size: CGSize = .zero

    func updateSize(_ newSize: CGSize) {
        if abs(newSize.width - size.width) > 1 || abs(newSize.height - size.height) > 1 {
            size = newSize
        }
    }

    func updateLocation(_ newLocation: CGPoint) {
        if let prev = location,
           abs(newLocation.x - prev.x) < 1.5,
           abs(newLocation.y - prev.y) < 1.5 {
            return
        }
        location = newLocation
    }

    func clearLocation() {
        if location != nil {
            location = nil
        }
    }
}

/// Isolates high-frequency pointer hover updates to the rim catchlight layer so moving the cursor
/// over large file lists or settings cards never invalidates the parent card body or its children.
private struct LiquidGlassPointerRimOverlay: View {
    let cornerRadius: CGFloat
    let tint: Color
    let model: LiquidGlassPointerHoverModel

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var hoverUnitPoint: UnitPoint? {
        guard !reduceMotion,
              let loc = model.location,
              model.size.width > 0,
              model.size.height > 0 else {
            return nil
        }
        return UnitPoint(
            x: min(max(loc.x / model.size.width, 0), 1),
            y: min(max(loc.y / model.size.height, 0), 1)
        )
    }

    var body: some View {
        if let unit = hoverUnitPoint {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(
                    RadialGradient(
                        colors: [
                            Color.white.opacity(colorScheme == .dark ? 0.28 : 0.75),
                            tint.opacity(0.20),
                            .clear
                        ],
                        center: unit,
                        startRadius: 4,
                        endRadius: 170
                    ),
                    lineWidth: 1.0
                )
                .allowsHitTesting(false)
        }
    }
}

/// Tactile press-scale button style shared across macOS, iPhone, and iPad glass controls.
struct TactileGlassButtonStyle: ButtonStyle {
    var hoverScale: CGFloat = 1.035
    var pressedScale: CGFloat = 0.94

    func makeBody(configuration: Configuration) -> some View {
        TactileGlassButtonBody(
            label: configuration.label,
            isPressed: configuration.isPressed,
            hoverScale: hoverScale,
            pressedScale: pressedScale
        )
    }
}

private struct TactileGlassButtonBody<Label: View>: View {
    let label: Label
    let isPressed: Bool
    let hoverScale: CGFloat
    let pressedScale: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        label
            .scaleEffect(reduceMotion ? 1.0 : (isPressed ? pressedScale : (isHovered ? hoverScale : 1.0)))
            .brightness(reduceMotion ? 0 : (isPressed ? 0.04 : (isHovered ? 0.02 : 0)))
            .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.66), value: isPressed)
            .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.74), value: isHovered)
            #if os(macOS)
            .onHover { hovering in
                isHovered = hovering
            }
            #endif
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
                        Color.white.opacity(isDisabled ? 0.03 : (isHighlighted ? 0.15 : 0.095)),
                        Color.white.opacity(isDisabled ? 0.02 : (isHighlighted ? 0.09 : 0.055))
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
                    Color.white.opacity(isDisabled ? 0.35 : (isHighlighted ? 0.90 : 0.72))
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
