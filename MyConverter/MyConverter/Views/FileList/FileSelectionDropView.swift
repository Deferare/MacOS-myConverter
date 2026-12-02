import AppKit
import SwiftUI

struct DropFileView: View {
    let kind: ContentViewModel.MediaKind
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
            width: (unit.x - 0.5) * 14,
            height: (unit.y - 0.5) * 10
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

        LiquidGlassSurfaceCard(
            tint: kind.liquidGlassTint,
            secondaryTint: kind.secondaryGlassTint,
            cornerRadius: 28,
            contentPadding: 0,
            isDropTargeted: isDropTargeted,
            isHovered: isHovered,
            hoverUnitPoint: hoverUnitPoint
        ) {
            ZStack {
                if let unit = hoverUnitPoint {
                    RadialGradient(
                        colors: [
                            kind.liquidGlassTint.opacity(colorScheme == .dark ? 0.14 : 0.08),
                            kind.secondaryGlassTint.opacity(colorScheme == .dark ? 0.055 : 0.03),
                            .clear
                        ],
                        center: unit,
                        startRadius: 10,
                        endRadius: 260
                    )
                    .allowsHitTesting(false)
                }

                VStack(spacing: 22) {
                    MorphingLensHeroEmblem(
                        primaryTint: kind.liquidGlassTint,
                        secondaryTint: kind.secondaryGlassTint,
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
                .padding(.vertical, 44)
                .frame(maxWidth: .infinity)
                .frame(minHeight: fileDropAreaHeight)
            }
            .onGeometryChange(for: CGSize.self) { proxy in
                proxy.size
            } action: { newSize in
                cardSize = newSize
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .onTapGesture(perform: action)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(Text("Click to browse for files to convert."))
        .accessibilityAction {
            action()
        }
        .onContinuousHover(coordinateSpace: .local) { phase in
            switch phase {
            case let .active(location):
                setPointingCursor(true)
                hoverLocation = location
            case .ended:
                setPointingCursor(false)
                withAnimation(.easeOut(duration: 0.28)) {
                    hoverLocation = nil
                }
            }
        }
        .onDisappear {
            setPointingCursor(false)
            hoverLocation = nil
        }
        .scaleEffect(isDropTargeted ? 1.008 : 1.0)
        .animation(.spring(response: 0.34, dampingFraction: 0.74), value: isDropTargeted)
        .animation(.easeOut(duration: 0.16), value: isHovered)
    }
}
