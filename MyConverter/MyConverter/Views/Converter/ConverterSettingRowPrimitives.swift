import SwiftUI

struct ConverterControlBackground: View {
    let isDisabled: Bool
    @Environment(\.converterSettingMetrics) private var metrics
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let base: Color = colorScheme == .dark ? .white : .primary
        RoundedRectangle(cornerRadius: metrics.controlCornerRadius, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [
                        base.opacity(isDisabled ? 0.03 : (colorScheme == .dark ? 0.09 : 0.07)),
                        base.opacity(isDisabled ? 0.02 : (colorScheme == .dark ? 0.05 : 0.04))
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .overlay(
                RoundedRectangle(cornerRadius: metrics.controlCornerRadius, style: .continuous)
                    .stroke(base.opacity(isDisabled ? 0.05 : (colorScheme == .dark ? 0.12 : 0.14)), lineWidth: 1)
            )
    }
}

private struct ConverterRowDivider: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Rectangle()
            .fill((colorScheme == .dark ? Color.white : Color.primary).opacity(colorScheme == .dark ? 0.08 : 0.10))
            .frame(height: 1)
    }
}

extension View {
    @ViewBuilder
    func converterControlFrame(using metrics: ConverterSettingMetrics) -> some View {
        if metrics.stacksControlsVertically {
            self.frame(maxWidth: .infinity, alignment: .leading)
        } else {
            self.frame(width: metrics.controlColumnWidth, alignment: .leading)
        }
    }
}

struct ConverterSettingRow<Control: View>: View {
    let title: LocalizedStringKey
    let control: Control
    let showsDivider: Bool
    @Environment(\.converterSettingMetrics) private var metrics

    init(
        _ title: LocalizedStringKey,
        showsDivider: Bool = true,
        @ViewBuilder control: () -> Control
    ) {
        self.title = title
        self.showsDivider = showsDivider
        self.control = control()
    }

    var body: some View {
        Group {
            if metrics.stacksControlsVertically {
                VStack(alignment: .leading, spacing: metrics.rowSpacing) {
                    titleLabel
                    control
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                HStack(spacing: metrics.rowSpacing) {
                    titleLabel
                    control
                }
            }
        }
        .padding(.horizontal, metrics.rowHorizontalPadding)
        .padding(.vertical, metrics.rowVerticalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) {
            if showsDivider {
                ConverterRowDivider()
            }
        }
    }

    private var titleLabel: some View {
        Text(title)
            .font(.body.weight(.medium))
            .foregroundStyle(.primary)
            .lineLimit(metrics.stacksControlsVertically ? nil : 1)
            .minimumScaleFactor(metrics.stacksControlsVertically ? 1 : 0.8)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ConverterSettingsHint: View {
    let text: String
    var showsDivider = true
    @Environment(\.converterSettingMetrics) private var metrics

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "info.circle")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, metrics.rowHorizontalPadding)
        .padding(.vertical, metrics.hintVerticalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .overlay(alignment: .bottom) {
            if showsDivider {
                ConverterRowDivider()
            }
        }
    }
}
