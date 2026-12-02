import SwiftUI

extension ContentViewModel.MediaKind {
    @ViewBuilder
    @MainActor
    func formSectionContent(viewModel: ContentViewModel) -> some View {
        switch self {
        case .video:
            VideoConverterFormSectionView(viewModel: viewModel).equatable()
        case .image:
            ImageConverterFormSectionView(viewModel: viewModel).equatable()
        case .audio:
            AudioConverterFormSectionView(viewModel: viewModel).equatable()
        }
    }
}

struct MediaSettingsFormContent: View {
    let kind: ContentViewModel.MediaKind
    let isConverting: Bool
    let viewModel: ContentViewModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.converterSettingMetrics) private var metrics

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            LiquidGlassCardHeader(
                title: "Conversion Settings",
                systemImage: "slider.horizontal.3",
                tint: kind.accessibleTint(for: colorScheme)
            )
            .padding(.horizontal, metrics.rowHorizontalPadding)
            .padding(.bottom, 6)

            LiquidGlassHairlineDivider()

            OutputFolderSelectionRow(
                pathText: kind.selectedOutputDirectoryURL(in: viewModel).map {
                    viewModel.abbreviatedOutputDirectoryPath($0)
                } ?? String(localized: "No folder selected"),
                hasSelection: kind.hasSelectedOutputDirectory(in: viewModel),
                tint: kind.accessibleTint(for: colorScheme),
                isDisabled: isConverting,
                onChoose: {
                    Task {
                        await kind.chooseOutputDirectory(in: viewModel)
                    }
                }
            )

            kind.formSectionContent(viewModel: viewModel)
        }
    }
}
