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

struct ConverterSettingsPlaceholder: View {
    let kind: ContentViewModel.MediaKind
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ConverterPanelCard(
            tint: kind.liquidGlassTint,
            secondaryTint: kind.secondaryGlassTint,
            contentPadding: 18
        ) {
            HStack(spacing: 12) {
                Image(systemName: "slider.horizontal.3")
                    .font(.body.weight(.medium))
                    .foregroundStyle(kind.accessibleTint(for: colorScheme))
                    .frame(width: 24, alignment: .center)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Conversion Settings")
                        .font(.subheadline.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)

                    Text("Import files to unlock compatible conversion settings.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)
            }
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

    @State private var containerWidth: CGFloat = 0

    private var usesTwoColumnLayout: Bool {
        screenState.showsSettings && containerWidth >= 880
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
                if usesTwoColumnLayout {
                    HStack(alignment: .top, spacing: 18) {
                        inputArea(true)
                            .frame(maxWidth: .infinity, alignment: .top)

                        ConverterPanelCard(
                            tint: kind.liquidGlassTint,
                            secondaryTint: kind.secondaryGlassTint,
                            contentPadding: 20
                        ) {
                            formSections
                        }
                        .converterSettingMetrics(.inspector)
                        .frame(width: 392)
                    }
                    .frame(maxWidth: 1240)
                } else {
                    VStack(spacing: 16) {
                        inputArea(false)

                        if screenState.showsSettings {
                            ConverterPanelCard(
                                tint: kind.liquidGlassTint,
                                secondaryTint: kind.secondaryGlassTint,
                                contentPadding: 22
                            ) {
                                formSections
                            }
                            .converterSettingMetrics(.regular)
                        } else {
                            ConverterSettingsPlaceholder(kind: kind)
                        }
                    }
                    .frame(maxWidth: 860)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 12)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity)
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { newWidth in
            if abs(newWidth - containerWidth) > 1 {
                containerWidth = newWidth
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
