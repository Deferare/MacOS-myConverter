import AppKit
import SwiftUI

struct ConverterInputAreaBackground: View {
    let isDropTargeted: Bool
    let usesDashedBorder: Bool
    @Environment(\.colorScheme) private var colorScheme

    private let cornerRadius: CGFloat = 24

    private var surfaceBaseColor: Color {
        colorScheme == .dark ? .white : .primary
    }

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius)
            .fill(
                LinearGradient(
                    colors: [
                        isDropTargeted ? Color.accentColor.opacity(0.10) : surfaceBaseColor.opacity(0.05),
                        isDropTargeted ? Color.accentColor.opacity(0.03) : .clear
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .overlay {
                if isDropTargeted {
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .strokeBorder(Color.accentColor.opacity(0.35), lineWidth: 1.5)
                }
            }
            .overlay {
                if isDropTargeted {
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .stroke(surfaceBaseColor.opacity(0.10), lineWidth: 1)
                }
            }
    }
}

struct DropFileView: View {
    let isDropTargeted: Bool
    let placeholder: LocalizedStringKey
    let fileDropAreaHeight: CGFloat
    let action: () -> Void
    @State private var hasPushedPointingCursor = false

    private var decorativeGlass: Glass {
        Glass.regular.interactive(false)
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

        VStack(spacing: 16) {
            Image(systemName: isDropTargeted ? "arrow.down.circle.fill" : "plus.circle.fill")
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(.primary)
                .symbolRenderingMode(.hierarchical)
                .padding(24)
                .glassEffect(decorativeGlass, in: Circle())
                .scaleEffect(isDropTargeted ? 1.08 : 1.0)
                .accessibilityHidden(true)

            VStack(spacing: 10) {
                Text(titleKey)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)

                Text(subtitleKey)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .frame(height: fileDropAreaHeight)
        .background(
            ConverterInputAreaBackground(
                isDropTargeted: isDropTargeted,
                usesDashedBorder: true
            )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(.white.opacity(0.03))
                .blur(radius: isDropTargeted ? 18 : 0)
                .opacity(isDropTargeted ? 1 : 0)
        )
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .onTapGesture(perform: action)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(Text("Click to browse for files to convert."))
        .accessibilityAction {
            action()
        }
        .onHover { isHovering in
            setPointingCursor(isHovering)
        }
        .onDisappear {
            setPointingCursor(false)
        }
        .scaleEffect(isDropTargeted ? 1.005 : 1.0)
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: isDropTargeted)
    }
}
