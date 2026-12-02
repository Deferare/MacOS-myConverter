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
            self.frame(maxWidth: metrics.controlColumnWidth, alignment: .trailing)
        }
    }
}

struct ConverterSettingRow<Control: View>: View {
    let title: LocalizedStringKey
    let control: Control
    let showsDivider: Bool
    @Environment(\.converterSettingMetrics) private var metrics
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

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
                    Spacer(minLength: 4)
                    control
                }
            }
        }
        .padding(.horizontal, metrics.rowHorizontalPadding)
        .padding(.vertical, metrics.rowVerticalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if isHovered {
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
            if showsDivider {
                ConverterRowDivider()
            }
        }
        #if os(macOS)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovered = hovering
            }
        }
        #endif
    }

    private var titleLabel: some View {
        Text(title)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.primary.opacity(0.90))
            .lineLimit(metrics.stacksControlsVertically ? nil : 2)
            .minimumScaleFactor(metrics.stacksControlsVertically ? 1 : 0.85)
            .layoutPriority(1)
    }
}

/// Subtle visual divider header inside long conversion forms (e.g., Audio track settings within Video).
struct ConverterSettingsSubheader: View {
    let title: LocalizedStringKey
    let systemImage: String

    @Environment(\.converterSettingMetrics) private var metrics
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .tracking(0.5)

            Rectangle()
                .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.065))
                .frame(height: 1)
        }
        .padding(.horizontal, metrics.rowHorizontalPadding)
        .padding(.top, 14)
        .padding(.bottom, 4)
        .accessibilityAddTraits(.isHeader)
    }
}

struct ConverterSettingsHint: View {
    let text: String
    var showsDivider = true
    @Environment(\.converterSettingMetrics) private var metrics

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.top, 1)
                .accessibilityHidden(true)

            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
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
