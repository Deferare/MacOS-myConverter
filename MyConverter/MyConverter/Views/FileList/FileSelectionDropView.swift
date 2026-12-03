import AppKit
import SwiftUI

struct DropFileView: View {
    let kind: ContentViewModel.MediaKind
    var tabActivationToken: Int = 0
    let isDropTargeted: Bool
    let placeholder: LocalizedStringKey
    let fileDropAreaHeight: CGFloat
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoverLocation: CGPoint?
    @State private var cardSize: CGSize = .zero
    @State private var hasPushedPointingCursor = false

    private var isHovered: Bool {
        hoverLocation != nil
    }

    private var hoverUnitPoint: UnitPoint? {
        guard !reduceMotion, let loc = hoverLocation, cardSize.width > 0, cardSize.height > 0 else {
            return nil
        }
        return UnitPoint(
            x: min(max(loc.x / cardSize.width, 0), 1),
            y: min(max(loc.y / cardSize.height, 0), 1)
        )
    }

    private var pointerParallax: CGSize {
        guard !reduceMotion, let unit = hoverUnitPoint else {
            return .zero
        }
        return CGSize(
            width: (unit.x - 0.5) * 18,
            height: (unit.y - 0.5) * 12
        )
    }

    private var supportedFormatsSummary: String {
        kind.supportedFormatBadges.joined(separator: " · ")
    }

    private func setPointingCursor(_ active: Bool) {
        if active {
            guard !hasPushedPointingCursor else { return }
            NSCursor.pointingHand.push()
            hasPushedPointingCursor = true
        } else {
            guard hasPushedPointingCursor else { return }
            NSCursor.pop()
            hasPushedPointingCursor = false
        }
    }

    var body: some View {
        let titleKey: LocalizedStringKey = isDropTargeted ? "Drop to Import" : placeholder
        let subtitleKey: LocalizedStringKey = isDropTargeted
            ? "Release to add the files to this queue"
            : "Drop files here or click anywhere in this area to browse."

        Button(action: action) {
            LiquidGlassSurfaceCard(
                tint: kind.liquidGlassTint,
                secondaryTint: kind.secondaryGlassTint,
                cornerRadius: 28,
                contentPadding: 0,
                isDropTargeted: isDropTargeted,
                isHovered: isHovered,
                hoverUnitPoint: hoverUnitPoint,
                tracksPointerCatchlight: false
            ) {
                VStack(spacing: 22) {
                    MorphingLensHeroEmblem(
                        primaryTint: kind.liquidGlassTint,
                        secondaryTint: kind.secondaryGlassTint,
                        mediaKind: kind,
                        activationTrigger: tabActivationToken,
                        isDropTargeted: isDropTargeted,
                        isHovered: isHovered,
                        pointerParallax: pointerParallax,
                        scale: 1.08
                    )

                    VStack(spacing: 6) {
                        Text(titleKey)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.primary)

                        Text(subtitleKey)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }

                    Text(supportedFormatsSummary)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.tertiary)
                        .tracking(0.35)
                        .padding(.top, 4)
                }
                .padding(.horizontal, 36)
                .padding(.vertical, 40)
                .frame(maxWidth: .infinity)
                .frame(height: fileDropAreaHeight)
                .overlay {
                    if let unit = hoverUnitPoint {
                        RadialGradient(
                            colors: [
                                kind.liquidGlassTint.opacity(colorScheme == .dark ? 0.16 : 0.09),
                                kind.secondaryGlassTint.opacity(colorScheme == .dark ? 0.07 : 0.035),
                                .clear
                            ],
                            center: unit,
                            startRadius: 10,
                            endRadius: 270
                        )
                        .allowsHitTesting(false)
                    }
                }
            }
            .scaleEffect(reduceMotion ? 1.0 : (isDropTargeted ? 1.016 : (isHovered ? 1.01 : 1.0)))
            .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        }
        .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.0, pressedScale: 0.986))
        .onGeometryChange(for: CGSize.self) { proxy in
            proxy.size
        } action: { newSize in
            if abs(newSize.width - cardSize.width) > 1 || abs(newSize.height - cardSize.height) > 1 {
                cardSize = newSize
            }
        }
        .onContinuousHover(coordinateSpace: .local) { phase in
            switch phase {
            case let .active(location):
                setPointingCursor(true)
                hoverLocation = location
            case .ended:
                setPointingCursor(false)
                withAnimation(.spring(response: 0.36, dampingFraction: 0.78)) {
                    hoverLocation = nil
                }
            }
        }
        .onDisappear {
            setPointingCursor(false)
            hoverLocation = nil
        }
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.76), value: isDropTargeted)
        .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.78), value: isHovered)
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text("Click to browse for files to convert."))
    }
}
