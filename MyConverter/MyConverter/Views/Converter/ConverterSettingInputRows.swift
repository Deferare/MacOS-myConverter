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
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .padding(.horizontal, metrics.controlHorizontalPadding)
                .padding(.vertical, metrics.controlVerticalPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    ConverterControlBackground(
                        isDisabled: false,
                        isHighlighted: isFocused
                    )
                )
                .converterControlFrame(using: metrics)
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

    var body: some View {
        HStack(spacing: 12) {
            pathSummary
            chooseButton
        }
        .padding(.horizontal, metrics.rowHorizontalPadding)
        .padding(.vertical, metrics.rowVerticalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) {
            LiquidGlassHairlineDivider()
        }
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.65 : 1)
    }

    private var pathSummary: some View {
        HStack(spacing: 10) {
            Image(systemName: hasSelection ? "folder.fill" : "folder")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(hasSelection ? tint : .secondary)
                .frame(width: 20, alignment: .center)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("Output Folder")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                Text(pathText)
                    .font(.subheadline.weight(hasSelection ? .medium : .regular))
                    .foregroundStyle(hasSelection ? Color.primary : Color.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Output Folder"))
        .accessibilityValue(Text(pathText))
    }

    private var chooseButton: some View {
        let buttonTitle: LocalizedStringKey = hasSelection ? "Change" : "Choose"
        let accessibilityLabel: LocalizedStringKey = hasSelection
            ? "Change Output Folder"
            : "Choose Output Folder"

        return Button(action: onChoose) {
            Text(buttonTitle)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, 4)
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
