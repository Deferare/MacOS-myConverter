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

    /// Standard single-column layout on macOS and wide panels.
    static let regular = ConverterSettingMetrics(
        rowCornerRadius: 18,
        controlCornerRadius: 12,
        rowHorizontalPadding: 6,
        rowVerticalPadding: 13,
        controlHorizontalPadding: 12,
        controlVerticalPadding: 8,
        controlColumnWidth: 256,
        sectionSpacing: 14,
        hintVerticalPadding: 10,
        folderIconSize: 34,
        folderIconCornerRadius: 10,
        chooseButtonHorizontalPadding: 14,
        chooseButtonVerticalPadding: 7,
        rowSpacing: 14,
        stacksControlsVertically: false
    )

    /// Two-column inspector panel layout on wide macOS & wide iPad windows.
    static let inspector = ConverterSettingMetrics(
        rowCornerRadius: 16,
        controlCornerRadius: 11,
        rowHorizontalPadding: 2,
        rowVerticalPadding: 12,
        controlHorizontalPadding: 11,
        controlVerticalPadding: 8,
        controlColumnWidth: 186,
        sectionSpacing: 12,
        hintVerticalPadding: 10,
        folderIconSize: 32,
        folderIconCornerRadius: 9,
        chooseButtonHorizontalPadding: 13,
        chooseButtonVerticalPadding: 6,
        rowSpacing: 12,
        stacksControlsVertically: false
    )

    /// Medium regular width on iPad (single column).
    static let compact = ConverterSettingMetrics(
        rowCornerRadius: 17,
        controlCornerRadius: 12,
        rowHorizontalPadding: 4,
        rowVerticalPadding: 12,
        controlHorizontalPadding: 12,
        controlVerticalPadding: 9,
        controlColumnWidth: 236,
        sectionSpacing: 12,
        hintVerticalPadding: 10,
        folderIconSize: 32,
        folderIconCornerRadius: 10,
        chooseButtonHorizontalPadding: 14,
        chooseButtonVerticalPadding: 7,
        rowSpacing: 12,
        stacksControlsVertically: false
    )

    /// Compact width on iPhone & narrow iPad Slide Over / Split View.
    static let phone = ConverterSettingMetrics(
        rowCornerRadius: 16,
        controlCornerRadius: 11,
        rowHorizontalPadding: 2,
        rowVerticalPadding: 11,
        controlHorizontalPadding: 11,
        controlVerticalPadding: 8,
        controlColumnWidth: 168,
        sectionSpacing: 12,
        hintVerticalPadding: 10,
        folderIconSize: 30,
        folderIconCornerRadius: 9,
        chooseButtonHorizontalPadding: 13,
        chooseButtonVerticalPadding: 7,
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
