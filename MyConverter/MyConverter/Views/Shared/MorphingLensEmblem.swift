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
/// Supports two-layer optical depth parallax when tracking the pointer so the central Liquid Glass
/// capsule floats noticeably above the Cobalt Input Square and Teal Output Semicircle, as well as
/// bespoke tactile optical reactions whenever switching between Video, Audio, and Image tabs.
struct MorphingLensHeroEmblem: View {
    private enum TabReactionPhase: Equatable {
        case idle
        case impulse
        case bloom
    }

    private enum ReactionStyle: Equatable {
        case video
        case audio
        case image
        case studio
    }

    let primaryTint: Color
    let secondaryTint: Color
    var mediaKind: ContentViewModel.MediaKind? = nil
    var customReactionSymbol: String? = nil
    var customReactionTint: Color? = nil
    var activationTrigger: Int = 0
    var isDropTargeted: Bool = false
    var isHovered: Bool = false
    var pointerParallax: CGSize = .zero
    var scale: CGFloat = 1.0

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var reactionPhase: TabReactionPhase = .idle
    @State private var showsKindGlyph = false

    private var reactionStyle: ReactionStyle {
        if let mediaKind {
            switch mediaKind {
            case .video: return .video
            case .audio: return .audio
            case .image: return .image
            }
        }
        return customReactionSymbol != nil ? .studio : .video
    }

    private var isReacting: Bool {
        reactionPhase != .idle
    }

    private var isEngaged: Bool {
        isDropTargeted || isHovered || isReacting
    }

    private var plateOffset: CGSize {
        reduceMotion ? .zero : CGSize(width: pointerParallax.width * 0.55, height: pointerParallax.height * 0.55)
    }

    private var lensOffset: CGSize {
        reduceMotion ? .zero : CGSize(width: pointerParallax.width * 1.15, height: pointerParallax.height * 1.15)
    }

    private var reactionSpreadDelta: CGFloat {
        guard !reduceMotion else { return 0 }
        switch (reactionStyle, reactionPhase) {
        case (_, .idle):
            return 0
        case (.video, .impulse):
            return -7.0 * scale
        case (.video, .bloom):
            return 4.0 * scale
        case (.audio, .impulse):
            return 5.5 * scale
        case (.audio, .bloom):
            return -3.5 * scale
        case (.image, .impulse):
            return -8.5 * scale
        case (.image, .bloom):
            return 4.5 * scale
        case (.studio, .impulse):
            return -4.5 * scale
        case (.studio, .bloom):
            return 7.5 * scale
        }
    }

    private var leftPlateVerticalOffset: CGFloat {
        guard !reduceMotion else { return 0 }
        switch (reactionStyle, reactionPhase) {
        case (.audio, .impulse):
            return -4.0 * scale
        case (.audio, .bloom):
            return 2.5 * scale
        case (.image, .bloom):
            return -2.0 * scale
        case (.studio, .impulse):
            return 3.0 * scale
        case (.studio, .bloom):
            return -3.5 * scale
        default:
            return 0
        }
    }

    private var rightPlateVerticalOffset: CGFloat {
        guard !reduceMotion else { return 0 }
        switch (reactionStyle, reactionPhase) {
        case (.audio, .impulse):
            return 4.0 * scale
        case (.audio, .bloom):
            return -2.5 * scale
        case (.image, .bloom):
            return -2.0 * scale
        case (.studio, .impulse):
            return -3.0 * scale
        case (.studio, .bloom):
            return -3.5 * scale
        default:
            return 0
        }
    }

    private var leftPlateRotation: Double {
        if !reduceMotion {
            switch (reactionStyle, reactionPhase) {
            case (.video, .impulse):
                return -6.5
            case (.video, .bloom):
                return 2.5
            case (.audio, .impulse):
                return -3.0
            case (.audio, .bloom):
                return 2.0
            case (.image, .impulse):
                return 7.5
            case (.image, .bloom):
                return -2.5
            case (.studio, .impulse):
                return -9.5
            case (.studio, .bloom):
                return 4.5
            case (_, .idle):
                break
            }
        }
        return (isHovered && !isDropTargeted) ? -1.5 : 0
    }

    private var rightPlateRotation: Double {
        if !reduceMotion {
            switch (reactionStyle, reactionPhase) {
            case (.video, .impulse):
                return 6.5
            case (.video, .bloom):
                return -2.5
            case (.audio, .impulse):
                return 3.0
            case (.audio, .bloom):
                return -2.0
            case (.image, .impulse):
                return -7.5
            case (.image, .bloom):
                return 2.5
            case (.studio, .impulse):
                return 9.5
            case (.studio, .bloom):
                return -4.5
            case (_, .idle):
                break
            }
        }
        return (isHovered && !isDropTargeted) ? 1.5 : 0
    }

    private var plateScaleX: CGFloat {
        guard !reduceMotion else { return 1.0 }
        switch (reactionStyle, reactionPhase) {
        case (_, .idle):
            return 1.0
        case (.video, .impulse):
            return 0.94
        case (.video, .bloom):
            return 1.04
        case (.audio, .impulse):
            return 0.96
        case (.audio, .bloom):
            return 1.03
        case (.image, .impulse):
            return 0.91
        case (.image, .bloom):
            return 1.05
        case (.studio, .impulse):
            return 0.92
        case (.studio, .bloom):
            return 1.07
        }
    }

    private var plateScaleY: CGFloat {
        guard !reduceMotion else { return 1.0 }
        switch (reactionStyle, reactionPhase) {
        case (_, .idle):
            return 1.0
        case (.video, .impulse):
            return 0.95
        case (.video, .bloom):
            return 1.04
        case (.audio, .impulse):
            return 1.09
        case (.audio, .bloom):
            return 0.96
        case (.image, .impulse):
            return 0.92
        case (.image, .bloom):
            return 1.05
        case (.studio, .impulse):
            return 1.06
        case (.studio, .bloom):
            return 1.06
        }
    }

    private var lensReactionScale: CGFloat {
        guard !reduceMotion else { return 1.0 }
        switch (reactionStyle, reactionPhase) {
        case (_, .idle):
            return 1.0
        case (.studio, .impulse):
            return 0.91
        case (.studio, .bloom):
            return 1.12
        case (_, .impulse):
            return 0.93
        case (_, .bloom):
            return 1.09
        }
    }

    private var lensReactionLift: CGFloat {
        guard !reduceMotion else { return 0 }
        switch (reactionStyle, reactionPhase) {
        case (_, .idle):
            return 0
        case (.studio, .impulse):
            return 2.0 * scale
        case (.studio, .bloom):
            return -4.5 * scale
        case (_, .impulse):
            return 1.5 * scale
        case (_, .bloom):
            return -2.5 * scale
        }
    }

    private var lensReactionTilt: Double {
        guard !reduceMotion else { return 0 }
        switch (reactionStyle, reactionPhase) {
        case (.video, .impulse):
            return -4.5
        case (.audio, .impulse):
            return 4.0
        case (.image, .impulse):
            return -5.5
        case (.studio, .impulse):
            return 7.0
        case (.studio, .bloom):
            return -3.0
        case (_, .bloom):
            return 1.5
        default:
            return 0
        }
    }

    private var apertureHaloScale: CGFloat {
        if !reduceMotion {
            switch (reactionStyle, reactionPhase) {
            case (.studio, .impulse):
                return 0.90
            case (.studio, .bloom):
                return 1.34
            case (_, .impulse):
                return 0.96
            case (_, .bloom):
                return 1.26
            case (_, .idle):
                break
            }
        }
        return isDropTargeted ? 1.22 : (isHovered ? 1.14 : 0.88)
    }

    private var apertureHaloOpacity: Double {
        if !reduceMotion {
            switch (reactionStyle, reactionPhase) {
            case (.studio, .impulse):
                return 0.78
            case (.studio, .bloom):
                return 0.70
            case (_, .impulse):
                return 0.72
            case (_, .bloom):
                return 0.56
            case (_, .idle):
                break
            }
        }
        return isDropTargeted ? 0.72 : (isHovered ? 0.45 : 0)
    }

    private var auraScale: CGFloat {
        guard !reduceMotion else { return 1.0 }
        switch (reactionStyle, reactionPhase) {
        case (.studio, .impulse):
            return 0.88
        case (.studio, .bloom):
            return 1.24
        case (_, .impulse):
            return 0.92
        case (_, .bloom):
            return 1.18
        case (_, .idle):
            return isEngaged ? 1.10 : 0.96
        }
    }

    private var centerSymbolName: String {
        if isDropTargeted {
            return "arrow.down"
        }
        if showsKindGlyph {
            if let customReactionSymbol {
                return customReactionSymbol
            }
            if let mediaKind {
                return mediaKind.sidebarSystemImage
            }
        }
        return "plus"
    }

    private var centerSymbolColor: Color {
        if !isDropTargeted, showsKindGlyph {
            if let customReactionTint {
                return colorScheme == .dark ? Color.white : customReactionTint
            }
            if let mediaKind {
                return colorScheme == .dark ? Color.white : mediaKind.accessibleTint(for: colorScheme)
            }
        }
        return colorScheme == .dark ? Color.white : Color.primary
    }

    var body: some View {
        let width: CGFloat = 140 * scale
        let height: CGFloat = 100 * scale
        let formWidth: CGFloat = 54 * scale
        let formHeight: CGFloat = 74 * scale
        let lensWidth: CGFloat = (isEngaged ? 44 : 40) * scale
        let lensHeight: CGFloat = (isEngaged ? 98 : 92) * scale
        let baseSpreadOffset: CGFloat = (isDropTargeted ? 21 : (isHovered ? 23 : 27)) * scale
        let spreadOffset: CGFloat = baseSpreadOffset + reactionSpreadDelta
        let baseLensScale: CGFloat = isDropTargeted ? 1.08 : (isHovered ? 1.05 : 1.0)

        ZStack {
            // Subtle dual-tone refractive aura
            #if os(macOS)
            HStack(spacing: -8 * scale) {
                Circle()
                    .fill(primaryTint.opacity(colorScheme == .dark ? (isEngaged ? 0.36 : 0.18) : (isEngaged ? 0.22 : 0.11)))
                    .frame(width: 74 * scale, height: 74 * scale)
                    .blur(radius: 24 * scale)

                Circle()
                    .fill(secondaryTint.opacity(colorScheme == .dark ? (isEngaged ? 0.36 : 0.18) : (isEngaged ? 0.22 : 0.11)))
                    .frame(width: 74 * scale, height: 74 * scale)
                    .blur(radius: 24 * scale)
            }
            .scaleEffect(auraScale)
            .offset(plateOffset)
            #else
            ZStack {
                RadialGradient(
                    colors: [
                        primaryTint.opacity(colorScheme == .dark ? (isEngaged ? 0.34 : 0.18) : (isEngaged ? 0.20 : 0.10)),
                        primaryTint.opacity(colorScheme == .dark ? (isEngaged ? 0.12 : 0.05) : (isEngaged ? 0.07 : 0.03)),
                        .clear
                    ],
                    center: .center,
                    startRadius: 2 * scale,
                    endRadius: 48 * scale
                )
                .frame(width: 96 * scale, height: 96 * scale)
                .offset(x: -22 * scale)

                RadialGradient(
                    colors: [
                        secondaryTint.opacity(colorScheme == .dark ? (isEngaged ? 0.34 : 0.18) : (isEngaged ? 0.20 : 0.10)),
                        secondaryTint.opacity(colorScheme == .dark ? (isEngaged ? 0.12 : 0.05) : (isEngaged ? 0.07 : 0.03)),
                        .clear
                    ],
                    center: .center,
                    startRadius: 2 * scale,
                    endRadius: 48 * scale
                )
                .frame(width: 96 * scale, height: 96 * scale)
                .offset(x: 22 * scale)
            }
            .scaleEffect(auraScale)
            .offset(plateOffset)
            #endif

            // Back layer: Left Input Square & Right Output Semicircle
            ZStack {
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
                                    colors: [.white.opacity(0.48), .white.opacity(0.08)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1
                            )
                    }
                    .frame(width: formWidth, height: formHeight)
                    #if os(macOS)
                    .shadow(color: primaryTint.opacity(colorScheme == .dark ? 0.38 : 0.24), radius: 12 * scale, y: 6 * scale)
                    #else
                    .shadow(color: primaryTint.opacity(colorScheme == .dark ? 0.32 : 0.20), radius: 7 * scale, y: 3 * scale)
                    #endif
                    .scaleEffect(x: plateScaleX, y: plateScaleY)
                    .offset(x: -spreadOffset, y: leftPlateVerticalOffset)
                    .rotationEffect(.degrees(leftPlateRotation))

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
                                    colors: [.white.opacity(0.48), .white.opacity(0.08)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1
                            )
                    }
                    .frame(width: formWidth, height: formHeight)
                    #if os(macOS)
                    .shadow(color: secondaryTint.opacity(colorScheme == .dark ? 0.38 : 0.24), radius: 12 * scale, y: 6 * scale)
                    #else
                    .shadow(color: secondaryTint.opacity(colorScheme == .dark ? 0.32 : 0.20), radius: 7 * scale, y: 3 * scale)
                    #endif
                    .scaleEffect(x: plateScaleX, y: plateScaleY)
                    .offset(x: spreadOffset, y: rightPlateVerticalOffset)
                    .rotationEffect(.degrees(rightPlateRotation))
            }
            .offset(plateOffset)

            // Subtle concentric optical aperture halo blooming on hover / drag-over / tab switch
            Capsule(style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            primaryTint.opacity(colorScheme == .dark ? 0.55 : 0.42),
                            secondaryTint.opacity(colorScheme == .dark ? 0.55 : 0.42)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.25
                )
                .frame(width: 48 * scale, height: 102 * scale)
                .scaleEffect(apertureHaloScale)
                .opacity(apertureHaloOpacity)
                .offset(lensOffset)

            // Front layer: Floating Central Refractive Liquid Glass Lens Capsule
            ZStack {
                Image(systemName: centerSymbolName)
                    .font(.system(size: (showsKindGlyph && !isDropTargeted ? 18 : 19) * scale, weight: .semibold))
                    .foregroundStyle(centerSymbolColor)
                    .scaleEffect(isEngaged ? 1.08 : 1.0)
                    .contentTransition(.symbolEffect(.replace))
            }
            .frame(width: lensWidth, height: lensHeight)
            #if os(macOS)
            .glassEffect(
                isEngaged
                    ? .regular.tint(primaryTint.opacity(isDropTargeted ? 0.22 : (isReacting ? 0.16 : 0.08))).interactive()
                    : .regular.interactive(),
                in: Capsule()
            )
            #else
            .background {
                Capsule(style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: colorScheme == .dark
                                ? [
                                    Color.white.opacity(isEngaged ? 0.26 : 0.18),
                                    (isDropTargeted || isReacting ? primaryTint : Color.white).opacity(isDropTargeted ? 0.22 : (isReacting ? 0.18 : 0.07))
                                ]
                                : [
                                    Color.white.opacity(isEngaged ? 0.88 : 0.78),
                                    (isReacting ? primaryTint.opacity(0.16) : Color.white.opacity(isEngaged ? 0.64 : 0.50))
                                ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            }
            #endif
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                .white.opacity(colorScheme == .dark ? 0.54 : 0.96),
                                .white.opacity(0.10),
                                .white.opacity(colorScheme == .dark ? 0.26 : 0.58)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
            }
            #if os(macOS)
            .shadow(
                color: Color.black.opacity(colorScheme == .dark ? 0.34 : 0.13),
                radius: (isEngaged ? 18 : 11) * scale,
                y: (isEngaged ? 9 : 5) * scale
            )
            #else
            .shadow(
                color: Color.black.opacity(colorScheme == .dark ? 0.26 : 0.11),
                radius: (isReacting ? 8 : 4) * scale,
                y: (isReacting ? 4 : 2) * scale
            )
            #endif
            .scaleEffect(baseLensScale * lensReactionScale)
            .rotationEffect(.degrees(lensReactionTilt))
            .offset(x: lensOffset.width, y: lensOffset.height + lensReactionLift)
        }
        .frame(width: width, height: height)
        .task(id: activationTrigger) {
            guard activationTrigger > 0 else { return }
            if reduceMotion {
                withAnimation(.easeInOut(duration: 0.20)) {
                    showsKindGlyph = true
                }
                try? await Task.sleep(for: .milliseconds(380))
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.22)) {
                    showsKindGlyph = false
                }
                return
            }

            withAnimation(.spring(response: 0.20, dampingFraction: 0.72)) {
                reactionPhase = .impulse
                showsKindGlyph = true
            }
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }

            withAnimation(.spring(response: 0.34, dampingFraction: 0.58)) {
                reactionPhase = .bloom
            }
            try? await Task.sleep(for: .milliseconds(280))
            guard !Task.isCancelled else { return }

            withAnimation(.spring(response: 0.42, dampingFraction: 0.78)) {
                reactionPhase = .idle
                showsKindGlyph = false
            }
        }
        .onDisappear {
            reactionPhase = .idle
            showsKindGlyph = false
        }
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.74), value: isHovered)
        .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.74), value: isDropTargeted)
        .animation(.easeInOut(duration: 0.28), value: mediaKind)
        .accessibilityHidden(true)
    }
}

/// Compact inline Morphing Lens connector bridging Input Count -> Output Format.
/// Plays a serene refractive breathing pulse while conversion is active.
struct MorphingLensMiniBridge: View {
    let primaryTint: Color
    let secondaryTint: Color
    let isConverting: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPulsing = false

    var body: some View {
        let activePulse = isConverting && !reduceMotion && isPulsing

        HStack(spacing: 3) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(primaryTint.opacity(activePulse ? 1.0 : 0.78))
                .frame(width: 7, height: 9)
                .scaleEffect(activePulse ? 1.06 : 0.96)

            Capsule(style: .continuous)
                .fill(
                    LinearGradient(
                        colors: colorScheme == .dark
                            ? [Color.white.opacity(activePulse ? 0.68 : 0.44), Color.white.opacity(0.18)]
                            : [Color.white.opacity(0.98), Color(red: 0.86, green: 0.93, blue: 1.0).opacity(0.85)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(.white.opacity(colorScheme == .dark ? (activePulse ? 0.72 : 0.45) : 0.88), lineWidth: 0.75)
                }
                .frame(width: 5, height: 14)
                .shadow(
                    color: (activePulse ? secondaryTint : primaryTint).opacity(isConverting ? (activePulse ? 0.72 : 0.35) : 0.12),
                    radius: isConverting ? (activePulse ? 6 : 3) : 1.5
                )
                .scaleEffect(y: activePulse ? 1.08 : 1.0)

            Circle()
                .fill(secondaryTint.opacity(activePulse ? 1.0 : 0.82))
                .frame(width: 8, height: 8)
                .scaleEffect(activePulse ? 1.12 : 0.96)
        }
        .padding(.horizontal, 3)
        .onAppear {
            updatePulseState()
        }
        .onChange(of: isConverting) { _, _ in
            updatePulseState()
        }
        .accessibilityHidden(true)
    }

    private func updatePulseState() {
        guard isConverting, !reduceMotion else {
            withAnimation(.easeOut(duration: 0.25)) {
                isPulsing = false
            }
            return
        }
        isPulsing = false
        withAnimation(.easeInOut(duration: 1.15).repeatForever(autoreverses: true)) {
            isPulsing = true
        }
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
