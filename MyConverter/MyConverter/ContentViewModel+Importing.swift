import Foundation

extension ContentViewModel.MediaKind {
    func handleFileImportResult(
        _ result: Result<[URL], Error>,
        in viewModel: ContentViewModel
    ) {
        switch result {
        case .success(let urls):
            applyImportedSources(urls, in: viewModel)
        case .failure(let error):
            print("Failed to select file: \(error.localizedDescription)")
        }
    }

    func applyImportedSources(_ urls: [URL], in viewModel: ContentViewModel) {
        guard !isConverting(in: viewModel) else { return }
        let acceptedURLs = ContentViewModelSupport.uniqueStandardizedURLs(urls)
            .filter(acceptsInput(_:))
        guard !acceptedURLs.isEmpty else { return }

        let existingSelection = mediaStateSnapshot(in: viewModel).selectedSourceURLs
        let mergedSelection = ContentViewModelSupport.uniqueStandardizedURLs(
            existingSelection + acceptedURLs
        )
        guard mergedSelection.map(viewModel.sourceIdentifier(for:)) != existingSelection.map(viewModel.sourceIdentifier(for:)) else {
            return
        }
        applySelectedSources(mergedSelection, in: viewModel)
    }
}
