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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
                        withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.82)) {
                            selection = option
                        }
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
                HStack(spacing: 6) {
                    Text(LocalizedStringKey(label(selection)))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(isDisabled ? Color.secondary.opacity(0.80) : Color.primary)
                        .contentTransition(.numericText())
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(
                            isHovered && !isDisabled
                                ? AnyShapeStyle(Color.accentColor)
                                : AnyShapeStyle(
                                    (colorScheme == .dark ? Color.white : Color.primary)
                                        .opacity(isDisabled ? 0.35 : 0.52)
                                )
                        )
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, metrics.controlHorizontalPadding)
                .padding(.vertical, metrics.controlVerticalPadding)
                .background(
                    ConverterControlBackground(
                        isDisabled: isDisabled,
                        isHighlighted: isHovered
                    )
                )
                .contentShape(Capsule(style: .continuous))
                .scaleEffect(reduceMotion ? 1.0 : (isHovered && !isDisabled ? 1.018 : 1.0))
            }
            .buttonStyle(.plain)
            .converterControlFrame(using: metrics)
            .disabled(isDisabled)
            .opacity(isDisabled ? 0.55 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.78), value: isHovered)
            #if os(macOS)
            .onHover { hovering in
                isHovered = hovering
            }
            #else
            .sensoryFeedback(.selection, trigger: selection)
            #endif
            .accessibilityLabel(Text(title))
            .accessibilityValue(Text(LocalizedStringKey(label(selection))))
        }
    }
}
