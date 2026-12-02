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

    private var pointerOffset: CGSize {
        guard !reduceMotion, let loc = hoverLocation, cardSize.width > 0, cardSize.height > 0 else {
            return .zero
        }
        let dx = ((loc.x / cardSize.width) - 0.5) * 10
        let dy = ((loc.y / cardSize.height) - 0.5) * 8
        return CGSize(width: dx, height: dy)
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
            cornerRadius: 26,
            contentPadding: 0,
            isDropTargeted: isDropTargeted,
            isHovered: isHovered
        ) {
            ZStack {
                if let loc = hoverLocation, !reduceMotion {
                    RadialGradient(
                        colors: [
                            kind.liquidGlassTint.opacity(colorScheme == .dark ? 0.14 : 0.085),
                            kind.secondaryGlassTint.opacity(colorScheme == .dark ? 0.06 : 0.035),
                            .clear
                        ],
                        center: UnitPoint(
                            x: cardSize.width > 0 ? loc.x / cardSize.width : 0.5,
                            y: cardSize.height > 0 ? loc.y / cardSize.height : 0.5
                        ),
                        startRadius: 12,
                        endRadius: 240
                    )
                    .allowsHitTesting(false)
                }

                VStack(spacing: 20) {
                    MorphingLensHeroEmblem(
                        primaryTint: kind.liquidGlassTint,
                        secondaryTint: kind.secondaryGlassTint,
                        isDropTargeted: isDropTargeted,
                        isHovered: isHovered,
                        scale: 1.04
                    )
                    .offset(pointerOffset)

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
                        .tracking(0.3)
                        .padding(.top, 4)
                }
                .padding(32)
                .frame(maxWidth: .infinity)
                .frame(minHeight: fileDropAreaHeight)
            }
            .onGeometryChange(for: CGSize.self) { proxy in
                proxy.size
            } action: { newSize in
                cardSize = newSize
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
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
                withAnimation(.easeOut(duration: 0.25)) {
                    hoverLocation = nil
                }
            }
        }
        .onDisappear {
            setPointingCursor(false)
            hoverLocation = nil
        }
        .scaleEffect(isDropTargeted ? 1.006 : 1.0)
        .animation(.spring(response: 0.34, dampingFraction: 0.74), value: isDropTargeted)
        .animation(.easeOut(duration: 0.16), value: isHovered)
    }
}
