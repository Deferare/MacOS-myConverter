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

    var body: some View {
        OutputFolderSelectionRow(
            pathText: kind.selectedOutputDirectoryURL(in: viewModel).map {
                viewModel.abbreviatedOutputDirectoryPath($0)
            } ?? String(localized: "No folder selected"),
            hasSelection: kind.hasSelectedOutputDirectory(in: viewModel),
            tint: kind.liquidGlassTint,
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
