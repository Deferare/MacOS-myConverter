import SwiftUI

struct MenuPicker<Option: Identifiable & Hashable>: View {
    let title: LocalizedStringKey
    @Binding var selection: Option
    let options: [Option]
    let disabledWhenEmpty: Bool
    let showsDivider: Bool
    let label: (Option) -> String

    @Environment(\.converterSettingMetrics) private var metrics
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    init(
        _ title: LocalizedStringKey,
        selection: Binding<Option>,
        options: [Option],
        disabledWhenEmpty: Bool = false,
        showsDivider: Bool = true,
        label: @escaping (Option) -> String
    ) {
        self.title = title
        _selection = selection
        self.options = options
        self.disabledWhenEmpty = disabledWhenEmpty
        self.showsDivider = showsDivider
        self.label = label
    }

    private var isDisabled: Bool {
        disabledWhenEmpty && options.isEmpty
    }

    private var pickerOptions: [Option] {
        guard !options.contains(selection) else { return options }
        return [selection] + options.filter { $0 != selection }
    }

    var body: some View {
        ConverterSettingRow(title, showsDivider: showsDivider) {
            Menu {
                ForEach(pickerOptions, id: \.self) { option in
                    Button {
                        selection = option
                    } label: {
                        HStack(spacing: 8) {
                            if option == selection {
                                Image(systemName: "checkmark")
                                    .font(.caption.weight(.bold))
                                    .accessibilityHidden(true)
                            }

                            Text(LocalizedStringKey(label(option)))
                                .lineLimit(1)
                        }
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Text(LocalizedStringKey(label(selection)))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isDisabled ? Color.secondary.opacity(0.80) : Color.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(
                            (colorScheme == .dark ? Color.white : Color.primary)
                                .opacity(isDisabled ? 0.35 : (isHovered ? 0.85 : 0.56))
                        )
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, metrics.controlHorizontalPadding)
                .padding(.vertical, metrics.controlVerticalPadding)
                .converterControlFrame(using: metrics)
                .background(
                    ConverterControlBackground(
                        isDisabled: isDisabled,
                        isHighlighted: isHovered
                    )
                )
                .contentShape(RoundedRectangle(cornerRadius: metrics.controlCornerRadius, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(isDisabled)
            .opacity(isDisabled ? 0.55 : 1)
            #if os(macOS)
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.14)) {
                    isHovered = hovering
                }
            }
            #endif
            .accessibilityLabel(Text(title))
            .accessibilityValue(Text(LocalizedStringKey(label(selection))))
        }
    }
}
