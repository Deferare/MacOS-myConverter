import SwiftUI

struct ConverterSettingMetrics {
    let rowCornerRadius: CGFloat
    let controlCornerRadius: CGFloat
    let rowHorizontalPadding: CGFloat
    let rowVerticalPadding: CGFloat
    let controlHorizontalPadding: CGFloat
    let controlVerticalPadding: CGFloat
    let controlColumnWidth: CGFloat
    let sectionSpacing: CGFloat
    let hintVerticalPadding: CGFloat
    let folderIconSize: CGFloat
    let folderIconCornerRadius: CGFloat
    let chooseButtonHorizontalPadding: CGFloat
    let chooseButtonVerticalPadding: CGFloat
    let rowSpacing: CGFloat
    let stacksControlsVertically: Bool

    /// Standard single-column layout on macOS.
    static let regular = ConverterSettingMetrics(
        rowCornerRadius: 18,
        controlCornerRadius: 999,
        rowHorizontalPadding: 4,
        rowVerticalPadding: 11,
        controlHorizontalPadding: 13,
        controlVerticalPadding: 6.5,
        controlColumnWidth: 240,
        sectionSpacing: 12,
        hintVerticalPadding: 10,
        folderIconSize: 28,
        folderIconCornerRadius: 9,
        chooseButtonHorizontalPadding: 13,
        chooseButtonVerticalPadding: 6,
        rowSpacing: 14,
        stacksControlsVertically: false
    )

    /// Two-column inspector panel layout on wide macOS & wide iPad windows.
    static let inspector = ConverterSettingMetrics(
        rowCornerRadius: 16,
        controlCornerRadius: 999,
        rowHorizontalPadding: 2,
        rowVerticalPadding: 10,
        controlHorizontalPadding: 12,
        controlVerticalPadding: 6,
        controlColumnWidth: 184,
        sectionSpacing: 10,
        hintVerticalPadding: 9,
        folderIconSize: 26,
        folderIconCornerRadius: 8,
        chooseButtonHorizontalPadding: 12,
        chooseButtonVerticalPadding: 5,
        rowSpacing: 12,
        stacksControlsVertically: false
    )

    /// Medium regular width on iPad (single column).
    static let compact = ConverterSettingMetrics(
        rowCornerRadius: 17,
        controlCornerRadius: 999,
        rowHorizontalPadding: 4,
        rowVerticalPadding: 11,
        controlHorizontalPadding: 13,
        controlVerticalPadding: 7,
        controlColumnWidth: 230,
        sectionSpacing: 12,
        hintVerticalPadding: 10,
        folderIconSize: 28,
        folderIconCornerRadius: 9,
        chooseButtonHorizontalPadding: 13,
        chooseButtonVerticalPadding: 6,
        rowSpacing: 12,
        stacksControlsVertically: false
    )

    /// Compact width on iPhone & narrow iPad Slide Over / Split View.
    static let phone = ConverterSettingMetrics(
        rowCornerRadius: 16,
        controlCornerRadius: 999,
        rowHorizontalPadding: 2,
        rowVerticalPadding: 10,
        controlHorizontalPadding: 12,
        controlVerticalPadding: 7,
        controlColumnWidth: 184,
        sectionSpacing: 10,
        hintVerticalPadding: 9,
        folderIconSize: 26,
        folderIconCornerRadius: 8,
        chooseButtonHorizontalPadding: 12,
        chooseButtonVerticalPadding: 6,
        rowSpacing: 10,
        stacksControlsVertically: false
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
