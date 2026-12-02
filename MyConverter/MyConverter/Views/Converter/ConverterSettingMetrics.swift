import SwiftUI

struct ConverterSettingMetrics {
    let controlCornerRadius: CGFloat
    let rowHorizontalPadding: CGFloat
    let rowVerticalPadding: CGFloat
    let controlHorizontalPadding: CGFloat
    let controlVerticalPadding: CGFloat
    let controlColumnWidth: CGFloat
    let hintVerticalPadding: CGFloat
    let rowSpacing: CGFloat

    /// Standard single-column layout on macOS.
    static let regular = ConverterSettingMetrics(
        controlCornerRadius: 999,
        rowHorizontalPadding: 4,
        rowVerticalPadding: 11,
        controlHorizontalPadding: 13,
        controlVerticalPadding: 6.5,
        controlColumnWidth: 240,
        hintVerticalPadding: 10,
        rowSpacing: 14
    )

    /// Two-column inspector panel layout on wide macOS & wide iPad windows.
    static let inspector = ConverterSettingMetrics(
        controlCornerRadius: 999,
        rowHorizontalPadding: 2,
        rowVerticalPadding: 10,
        controlHorizontalPadding: 12,
        controlVerticalPadding: 6,
        controlColumnWidth: 184,
        hintVerticalPadding: 9,
        rowSpacing: 12
    )

    /// Medium regular width on iPad (single column).
    static let compact = ConverterSettingMetrics(
        controlCornerRadius: 999,
        rowHorizontalPadding: 4,
        rowVerticalPadding: 11,
        controlHorizontalPadding: 13,
        controlVerticalPadding: 7,
        controlColumnWidth: 230,
        hintVerticalPadding: 10,
        rowSpacing: 12
    )

    /// Compact width on iPhone & narrow iPad Slide Over / Split View.
    static let phone = ConverterSettingMetrics(
        controlCornerRadius: 999,
        rowHorizontalPadding: 2,
        rowVerticalPadding: 10,
        controlHorizontalPadding: 12,
        controlVerticalPadding: 7,
        controlColumnWidth: 184,
        hintVerticalPadding: 9,
        rowSpacing: 10
    )
}

extension EnvironmentValues {
    @Entry var converterSettingMetrics: ConverterSettingMetrics = .regular
}

extension View {
    func converterSettingMetrics(_ metrics: ConverterSettingMetrics) -> some View {
        environment(\.converterSettingMetrics, metrics)
    }
}
