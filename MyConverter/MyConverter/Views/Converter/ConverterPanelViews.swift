#if os(macOS)
import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ConverterPanelCard<Content: View>: View {
    let content: Content
    @Environment(\.colorScheme) private var colorScheme

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        let base: Color = colorScheme == .dark ? .white : .primary
        content
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(base.opacity(colorScheme == .dark ? 0.05 : 0.04))
                    .overlay(
                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                            .stroke(base.opacity(colorScheme == .dark ? 0.10 : 0.12), lineWidth: 1)
                    )
            )
    }
}

struct ConverterSettingsPlaceholder: View {
    var body: some View {
        ConverterPanelCard {
            HStack(spacing: 16) {
                Image(systemName: "slider.horizontal.3")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 42, height: 42)
                    .glassEffect(.regular.interactive(false), in: Circle())
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 6) {
                    Text("Conversion Settings")
                        .font(.title3.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)

                    Text("Import files to unlock compatible conversion settings.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct ConverterDetailContainer<InputArea: View, FormSections: View>: View {
    let screenState: ContentViewModel.ConverterScreenState
    @Binding var isDropTargeted: Bool
    let onDrop: ([URL]) -> Bool
    let inputArea: InputArea
    let formSections: FormSections

    init(
        screenState: ContentViewModel.ConverterScreenState,
        isDropTargeted: Binding<Bool>,
        onDrop: @escaping ([URL]) -> Bool,
        @ViewBuilder inputArea: () -> InputArea,
        @ViewBuilder formSections: () -> FormSections
    ) {
        self.screenState = screenState
        _isDropTargeted = isDropTargeted
        self.onDrop = onDrop
        self.inputArea = inputArea()
        self.formSections = formSections()
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(spacing: 20) {
                inputArea

                if screenState.showsSettings {
                    ConverterPanelCard {
                        VStack(alignment: .leading, spacing: 18) {
                            Text("Conversion Settings")
                                .font(.headline)
                                .accessibilityAddTraits(.isHeader)

                            VStack(spacing: 14) {
                                formSections
                            }
                        }
                    }
                } else {
                    ConverterSettingsPlaceholder()
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 12)
            .padding(.bottom, 24)
            .frame(maxWidth: 960)
            .frame(maxWidth: .infinity)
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
