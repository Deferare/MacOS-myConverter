#if os(macOS)
import AppKit
import SwiftUI

struct UnifiedFileRowCompletedActionsView: View {
    let url: URL
    let tint: Color
    let spacing: CGFloat
    let buttonHeight: CGFloat

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GlassEffectContainer(spacing: spacing) {
            HStack(spacing: spacing) {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                } label: {
                    Label("Show in Finder", systemImage: "folder")
                        .labelStyle(.iconOnly)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 36, height: buttonHeight)
                        .glassEffect(.regular.interactive(), in: Capsule())
                }
                .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.05, pressedScale: 0.93))
                .help("Show in Finder")
                .accessibilityHint(Text("Reveals the converted file in Finder."))

                Button {
                    NSWorkspace.shared.open(url)
                } label: {
                    Text("Open")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 14)
                        .frame(height: buttonHeight)
                        .glassEffect(
                            .regular.tint(tint.opacity(colorScheme == .dark ? 0.22 : 0.12)).interactive(),
                            in: Capsule()
                        )
                }
                .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.04, pressedScale: 0.94))
                .accessibilityHint(Text("Opens the converted file in its default app."))
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

struct UnifiedFileRowStatusPlaceholderView: View {
    let title: LocalizedStringKey
    let color: Color

    var body: some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .glassEffect(Glass.regular.tint(color.opacity(0.22)).interactive(false), in: Capsule())
            .fixedSize(horizontal: true, vertical: false)
    }
}
#endif
