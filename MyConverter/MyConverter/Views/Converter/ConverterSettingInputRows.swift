import SwiftUI

struct ConverterTextFieldRow: View {
    let title: LocalizedStringKey
    let prompt: LocalizedStringKey
    let showsDivider: Bool
    @Binding var text: String
    @Environment(\.converterSettingMetrics) private var metrics
    @FocusState private var isFocused: Bool

    init(
        _ title: LocalizedStringKey,
        prompt: LocalizedStringKey,
        showsDivider: Bool = true,
        text: Binding<String>
    ) {
        self.title = title
        self.prompt = prompt
        self.showsDivider = showsDivider
        _text = text
    }

    var body: some View {
        ConverterSettingRow(title, showsDivider: showsDivider) {
            TextField(prompt, text: $text)
                .focused($isFocused)
                .textFieldStyle(.plain)
                .multilineTextAlignment(.trailing)
                .font(.subheadline.weight(.medium).monospacedDigit())
                .padding(.horizontal, metrics.controlHorizontalPadding)
                .padding(.vertical, metrics.controlVerticalPadding)
                .frame(width: min(148, metrics.controlColumnWidth))
                .background(
                    ConverterControlBackground(
                        isDisabled: false,
                        isHighlighted: isFocused
                    )
                )
                .accessibilityLabel(Text(title))
        }
    }
}

struct OutputFolderSelectionRow: View {
    let pathText: String
    let hasSelection: Bool
    let tint: Color
    let isDisabled: Bool
    let onChoose: () -> Void

    @Environment(\.converterSettingMetrics) private var metrics
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Output Folder")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary.opacity(0.90))

                Text(pathText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .contentTransition(.opacity)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(.easeOut(duration: 0.18), value: pathText)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text("Output Folder"))
            .accessibilityValue(Text(pathText))

            chooseButton
        }
        .padding(.horizontal, metrics.rowHorizontalPadding)
        .padding(.vertical, metrics.rowVerticalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if isHovered && !isDisabled {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(
                        colorScheme == .dark
                            ? Color.white.opacity(0.045)
                            : Color.black.opacity(0.03)
                    )
                    .padding(.horizontal, -6)
                    .padding(.vertical, 2)
            }
        }
        .overlay(alignment: .bottom) {
            LiquidGlassHairlineDivider()
        }
        #if os(macOS)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovered = hovering
            }
        }
        #endif
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.65 : 1)
    }

    private var chooseButton: some View {
        let buttonTitle: LocalizedStringKey = hasSelection ? "Change" : "Choose"
        let accessibilityLabel: LocalizedStringKey = hasSelection
            ? "Change Output Folder"
            : "Choose Output Folder"

        return Button(action: onChoose) {
            HStack(spacing: 5) {
                Image(systemName: hasSelection ? "folder.fill" : "folder")
                    .font(.caption2.weight(.semibold))
                    .accessibilityHidden(true)

                Text(buttonTitle)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .padding(.horizontal, 3)
            .padding(.vertical, 2)
        }
        .buttonStyle(.glass)
        .tint(tint)
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityLabel(Text(accessibilityLabel))
        .accessibilityHint(Text("Selects the destination folder for converted files."))
    }
}

struct ConverterToggleRow: View {
    let title: LocalizedStringKey
    let showsDivider: Bool
    @Binding var isOn: Bool

    init(
        _ title: LocalizedStringKey,
        showsDivider: Bool = true,
        isOn: Binding<Bool>
    ) {
        self.title = title
        self.showsDivider = showsDivider
        _isOn = isOn
    }

    var body: some View {
        ConverterSettingRow(title, showsDivider: showsDivider) {
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
        }
    }
}
