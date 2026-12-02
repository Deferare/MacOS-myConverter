import SwiftUI

/// Left half of the Morphing Lens mark: rounded-left square representing input media.
nonisolated struct MorphingLensInputShape: InsettableShape {
    var insetAmount: CGFloat = 0

    func inset(by amount: CGFloat) -> Self {
        var copy = self
        copy.insetAmount += amount
        return copy
    }

    func path(in rect: CGRect) -> Path {
        let insetRect = rect.insetBy(dx: insetAmount, dy: insetAmount)
        guard insetRect.width > 0, insetRect.height > 0 else { return Path() }
        let cornerRadius = min(insetRect.width, insetRect.height) * 0.28
        var path = Path()
        path.move(to: CGPoint(x: insetRect.minX + cornerRadius, y: insetRect.minY))
        path.addLine(to: CGPoint(x: insetRect.maxX, y: insetRect.minY))
        path.addLine(to: CGPoint(x: insetRect.maxX, y: insetRect.maxY))
        path.addLine(to: CGPoint(x: insetRect.minX + cornerRadius, y: insetRect.maxY))
        path.addArc(
            center: CGPoint(x: insetRect.minX + cornerRadius, y: insetRect.maxY - cornerRadius),
            radius: cornerRadius,
            startAngle: .degrees(90),
            endAngle: .degrees(180),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: insetRect.minX, y: insetRect.minY + cornerRadius))
        path.addArc(
            center: CGPoint(x: insetRect.minX + cornerRadius, y: insetRect.minY + cornerRadius),
            radius: cornerRadius,
            startAngle: .degrees(180),
            endAngle: .degrees(270),
            clockwise: false
        )
        path.closeSubpath()
        return path
    }
}

/// Right half of the Morphing Lens mark: smooth semicircle representing converted output.
nonisolated struct MorphingLensOutputShape: InsettableShape {
    var insetAmount: CGFloat = 0

    func inset(by amount: CGFloat) -> Self {
        var copy = self
        copy.insetAmount += amount
        return copy
    }

    func path(in rect: CGRect) -> Path {
        let insetRect = rect.insetBy(dx: insetAmount, dy: insetAmount)
        guard insetRect.width > 0, insetRect.height > 0 else { return Path() }
        let radius = insetRect.height * 0.5
        let arcCenterX = max(insetRect.minX, insetRect.maxX - radius)
        var path = Path()
        path.move(to: CGPoint(x: insetRect.minX, y: insetRect.minY))
        path.addLine(to: CGPoint(x: arcCenterX, y: insetRect.minY))
        path.addArc(
            center: CGPoint(x: arcCenterX, y: insetRect.midY),
            radius: radius,
            startAngle: .degrees(-90),
            endAngle: .degrees(90),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: insetRect.minX, y: insetRect.maxY))
        path.closeSubpath()
        return path
    }
}

/// Pure, interactive Morphing Lens emblem for the empty drop zone.
/// Mirrors AppIcon.icon cleanly: Input Square + Output Semicircle bridged by a live Liquid Glass Lens.
/// Reacts fluidly to pointer hover and drag-over (plates draw toward the lens, glow intensifies, lens lifts).
struct MorphingLensHeroEmblem: View {
    let primaryTint: Color
    let secondaryTint: Color
    var isDropTargeted: Bool = false
    var isHovered: Bool = false
    var scale: CGFloat = 1.0

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isEngaged: Bool {
        isDropTargeted || isHovered
    }

    var body: some View {
        let width: CGFloat = 136 * scale
        let height: CGFloat = 96 * scale
        let formWidth: CGFloat = 52 * scale
        let formHeight: CGFloat = 72 * scale
        let lensWidth: CGFloat = (isEngaged ? 44 : 40) * scale
        let lensHeight: CGFloat = (isEngaged ? 96 : 92) * scale
        let spreadOffset: CGFloat = (isDropTargeted ? 21 : (isHovered ? 23 : 26)) * scale

        ZStack {
            // Subtle interactive optical aura
            HStack(spacing: -8 * scale) {
                Circle()
                    .fill(primaryTint.opacity(colorScheme == .dark ? (isEngaged ? 0.34 : 0.18) : (isEngaged ? 0.22 : 0.11)))
                    .frame(width: 72 * scale, height: 72 * scale)
                    .blur(radius: 22 * scale)

                Circle()
                    .fill(secondaryTint.opacity(colorScheme == .dark ? (isEngaged ? 0.34 : 0.18) : (isEngaged ? 0.22 : 0.11)))
                    .frame(width: 72 * scale, height: 72 * scale)
                    .blur(radius: 22 * scale)
            }
            .scaleEffect(isEngaged ? 1.08 : 0.96)

            // Pure Left Input Rounded Square
            MorphingLensInputShape()
                .fill(
                    LinearGradient(
                        colors: [
                            primaryTint,
                            primaryTint.opacity(colorScheme == .dark ? 0.72 : 0.85)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay {
                    MorphingLensInputShape()
                        .strokeBorder(
                            LinearGradient(
                                colors: [.white.opacity(0.45), .white.opacity(0.08)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1
                        )
                }
                .frame(width: formWidth, height: formHeight)
                .shadow(color: primaryTint.opacity(colorScheme == .dark ? 0.36 : 0.24), radius: 12 * scale, y: 6 * scale)
                .offset(x: -spreadOffset)
                .rotationEffect(.degrees(isHovered && !isDropTargeted ? -1.5 : 0))

            // Pure Right Output Semicircle
            MorphingLensOutputShape()
                .fill(
                    LinearGradient(
                        colors: [
                            secondaryTint,
                            secondaryTint.opacity(colorScheme == .dark ? 0.74 : 0.86)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay {
                    MorphingLensOutputShape()
                        .strokeBorder(
                            LinearGradient(
                                colors: [.white.opacity(0.45), .white.opacity(0.08)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1
                        )
                }
                .frame(width: formWidth, height: formHeight)
                .shadow(color: secondaryTint.opacity(colorScheme == .dark ? 0.36 : 0.24), radius: 12 * scale, y: 6 * scale)
                .offset(x: spreadOffset)
                .rotationEffect(.degrees(isHovered && !isDropTargeted ? 1.5 : 0))

            // Central Refractive Liquid Glass Lens Capsule
            ZStack {
                Image(systemName: isDropTargeted ? "arrow.down" : "plus")
                    .font(.system(size: 19 * scale, weight: .semibold))
                    .foregroundStyle(colorScheme == .dark ? Color.white : Color.primary)
                    .scaleEffect(isEngaged ? 1.08 : 1.0)
                    .contentTransition(.symbolEffect(.replace))
            }
            .frame(width: lensWidth, height: lensHeight)
            .glassEffect(
                isEngaged
                    ? .regular.tint(primaryTint.opacity(isDropTargeted ? 0.22 : 0.10)).interactive()
                    : .regular.interactive(),
                in: Capsule()
            )
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                .white.opacity(colorScheme == .dark ? 0.50 : 0.95),
                                .white.opacity(0.10),
                                .white.opacity(colorScheme == .dark ? 0.24 : 0.55)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
            }
            .shadow(
                color: Color.black.opacity(colorScheme == .dark ? 0.32 : 0.12),
                radius: (isEngaged ? 16 : 10) * scale,
                y: (isEngaged ? 8 : 5) * scale
            )
            .scaleEffect(isDropTargeted ? 1.08 : (isHovered ? 1.05 : 1.0))
        }
        .frame(width: width, height: height)
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.72), value: isHovered)
        .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.74), value: isDropTargeted)
        .accessibilityHidden(true)
    }
}

/// Compact inline Morphing Lens connector bridging Input Count -> Output Format.
struct MorphingLensMiniBridge: View {
    let primaryTint: Color
    let secondaryTint: Color
    let isConverting: Bool

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 3) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(primaryTint.opacity(0.85))
                .frame(width: 7, height: 9)

            Capsule(style: .continuous)
                .fill(
                    LinearGradient(
                        colors: colorScheme == .dark
                            ? [Color.white.opacity(0.45), Color.white.opacity(0.18)]
                            : [Color.white.opacity(0.95), Color(red: 0.86, green: 0.93, blue: 1.0).opacity(0.85)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(.white.opacity(colorScheme == .dark ? 0.45 : 0.85), lineWidth: 0.75)
                }
                .frame(width: 5, height: 14)
                .shadow(color: primaryTint.opacity(isConverting ? 0.5 : 0.12), radius: isConverting ? 4 : 1.5)

            Circle()
                .fill(secondaryTint.opacity(0.88))
                .frame(width: 8, height: 8)
        }
        .padding(.horizontal, 3)
        .accessibilityHidden(true)
    }
}

/// Faithful vector + Liquid Glass fallback app mark matching AppIcon.icon.
struct MorphingLensAppMark: View {
    let size: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let cornerRadius = size * 0.225
        let formWidth = size * 0.29
        let formHeight = size * 0.49
        let lensWidth = size * 0.145
        let lensHeight = size * 0.625

        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: colorScheme == .dark
                            ? [Color(red: 0.14, green: 0.16, blue: 0.21), Color(red: 0.08, green: 0.10, blue: 0.14)]
                            : [Color(red: 0.975, green: 0.982, blue: 0.996), Color(red: 0.895, green: 0.922, blue: 0.968)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

            MorphingLensInputShape()
                .fill(LiquidGlassBrandPalette.inputGradient)
                .frame(width: formWidth, height: formHeight)
                .shadow(color: LiquidGlassBrandPalette.cobaltBottom.opacity(0.38), radius: size * 0.06, y: size * 0.03)
                .offset(x: -formWidth * 0.48)

            MorphingLensOutputShape()
                .fill(LiquidGlassBrandPalette.outputGradient)
                .frame(width: formWidth, height: formHeight)
                .shadow(color: LiquidGlassBrandPalette.tealBottom.opacity(0.38), radius: size * 0.06, y: size * 0.03)
                .offset(x: formWidth * 0.48)

            Capsule(style: .continuous)
                .fill(
                    LinearGradient(
                        colors: colorScheme == .dark
                            ? [Color(red: 0.95, green: 0.98, blue: 1.0).opacity(0.55), Color(red: 0.75, green: 0.88, blue: 1.0).opacity(0.38)]
                            : [Color.white.opacity(0.84), Color(red: 0.90, green: 0.955, blue: 1.0).opacity(0.72)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(.white.opacity(0.75), lineWidth: max(1, size * 0.012))
                }
                .frame(width: lensWidth, height: lensHeight)
                .shadow(color: .black.opacity(0.22), radius: size * 0.05, y: size * 0.025)
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(.white.opacity(colorScheme == .dark ? 0.16 : 0.85), lineWidth: 1)
        }
    }
}
