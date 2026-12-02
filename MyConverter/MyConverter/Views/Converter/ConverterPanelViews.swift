#if os(macOS)
import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ConverterPanelCard<Content: View>: View {
    let tint: Color
    let secondaryTint: Color
    let contentPadding: CGFloat
    let content: Content

    init(
        tint: Color = LiquidGlassBrandPalette.cobaltTop,
        secondaryTint: Color = LiquidGlassBrandPalette.tealTop,
        contentPadding: CGFloat = 22,
        @ViewBuilder content: () -> Content
    ) {
        self.tint = tint
        self.secondaryTint = secondaryTint
        self.contentPadding = contentPadding
        self.content = content()
    }

    var body: some View {
        LiquidGlassSurfaceCard(
            tint: tint,
            secondaryTint: secondaryTint,
            cornerRadius: 24,
            contentPadding: contentPadding
        ) {
            content
        }
    }
}

struct ConverterDetailContainer<InputArea: View, FormSections: View>: View {
    let kind: ContentViewModel.MediaKind
    let screenState: ContentViewModel.ConverterScreenState
    @Binding var isDropTargeted: Bool
    let onDrop: ([URL]) -> Bool
    let inputArea: (_ usesTwoColumnLayout: Bool) -> InputArea
    let formSections: FormSections

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var containerSize: CGSize = .zero

    private var usesTwoColumnLayout: Bool {
        screenState.showsSettings && containerSize.width >= 880
    }

    init(
        kind: ContentViewModel.MediaKind,
        screenState: ContentViewModel.ConverterScreenState,
        isDropTargeted: Binding<Bool>,
        onDrop: @escaping ([URL]) -> Bool,
        @ViewBuilder inputArea: @escaping (_ usesTwoColumnLayout: Bool) -> InputArea,
        @ViewBuilder formSections: () -> FormSections
    ) {
        self.kind = kind
        self.screenState = screenState
        _isDropTargeted = isDropTargeted
        self.onDrop = onDrop
        self.inputArea = inputArea
        self.formSections = formSections()
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            Group {
                if !screenState.showsSettings {
                    // Pure, centered empty Morphing Lens drop stage with generous breathing room
                    VStack {
                        inputArea(false)
                            .frame(maxWidth: 680)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: max(420, containerSize.height - 44), alignment: .center)
                } else if usesTwoColumnLayout {
                    HStack(alignment: .top, spacing: 18) {
                        inputArea(true)
                            .frame(maxWidth: .infinity, alignment: .top)

                        ConverterPanelCard(
                            tint: kind.liquidGlassTint,
                            secondaryTint: kind.secondaryGlassTint,
                            contentPadding: 0
                        ) {
                            formSections
                        }
                        .converterSettingMetrics(.inspector)
                        .frame(width: 376)
                    }
                    .frame(maxWidth: 1220)
                } else {
                    VStack(spacing: 16) {
                        inputArea(false)

                        ConverterPanelCard(
                            tint: kind.liquidGlassTint,
                            secondaryTint: kind.secondaryGlassTint,
                            contentPadding: 0
                        ) {
                            formSections
                        }
                        .converterSettingMetrics(.regular)
                    }
                    .frame(maxWidth: 840)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 12)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity)
            .animation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.84), value: screenState.showsSettings)
            .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.84), value: usesTwoColumnLayout)
        }
        .onGeometryChange(for: CGSize.self) { proxy in
            proxy.size
        } action: { newSize in
            if abs(newSize.width - containerSize.width) > 1 || abs(newSize.height - containerSize.height) > 1 {
                containerSize = newSize
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !screenState.isConverting else { return false }
            return onDrop(urls)
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
    }
}
#endif
