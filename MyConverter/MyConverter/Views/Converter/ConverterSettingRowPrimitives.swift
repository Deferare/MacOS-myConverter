import SwiftUI

struct ConverterControlBackground: View {
    let isDisabled: Bool
    var isHighlighted: Bool = false
    var accentTint: Color = .accentColor

    @Environment(\.converterSettingMetrics) private var metrics

    var body: some View {
        LiquidGlassControlSurface(
            cornerRadius: metrics.controlCornerRadius,
            isDisabled: isDisabled,
            isHighlighted: isHighlighted,
            accentTint: accentTint
        )
    }
}

private struct ConverterRowDivider: View {
    var body: some View {
        LiquidGlassHairlineDivider()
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
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.primary.opacity(0.92))
            .lineLimit(metrics.stacksControlsVertically ? nil : 2)
            .minimumScaleFactor(metrics.stacksControlsVertically ? 1 : 0.85)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Subtle visual divider header inside long conversion forms (e.g., Audio track settings within Video).
struct ConverterSettingsSubheader: View {
    let title: LocalizedStringKey
    let systemImage: String

    @Environment(\.converterSettingMetrics) private var metrics
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            Text(title)
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .tracking(0.6)

            Rectangle()
                .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.07))
                .frame(height: 1)
        }
        .padding(.horizontal, metrics.rowHorizontalPadding)
        .padding(.top, 14)
        .padding(.bottom, 6)
        .accessibilityAddTraits(.isHeader)
    }
}

struct ConverterSettingsHint: View {
    let text: String
    var showsDivider = true
    @Environment(\.converterSettingMetrics) private var metrics
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .symbolRenderingMode(.hierarchical)
                .padding(.top, 1)
                .accessibilityHidden(true)

            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, metrics.hintVerticalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(
                    colorScheme == .dark
                        ? Color.white.opacity(0.055)
                        : Color.black.opacity(0.035)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(
                            colorScheme == .dark
                                ? Color.white.opacity(0.09)
                                : Color.black.opacity(0.06),
                            lineWidth: 1
                        )
                }
        }
        .padding(.top, 10)
        .accessibilityElement(children: .combine)
        .overlay(alignment: .bottom) {
            if showsDivider {
                ConverterRowDivider()
            }
        }
    }
}
