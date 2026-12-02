import Foundation
import SwiftUI

extension ContentViewModel {
    enum MediaKind: String, Equatable, Hashable, Sendable, CaseIterable {
        case video
        case image
        case audio

        var sidebarTitle: String {
            switch self {
            case .video:
                return String(localized: "Video")
            case .image:
                return String(localized: "Image")
            case .audio:
                return String(localized: "Audio")
            }
        }

        var converterTitle: String {
            switch self {
            case .video:
                return String(localized: "Convert Video")
            case .image:
                return String(localized: "Convert Image")
            case .audio:
                return String(localized: "Convert Audio")
            }
        }
    }
}

// MARK: - MediaKindBehavior

extension ContentViewModel.MediaKind {
    var mediaStateDescriptor: ContentViewModel.MediaStateDescriptor {
        switch self {
        case .video: ContentViewModel.videoStateDescriptor
        case .image: ContentViewModel.imageStateDescriptor
        case .audio: ContentViewModel.audioStateDescriptor
        }
    }

    @MainActor
    func performConversion(in viewModel: ContentViewModel) async {
        switch self {
        case .video:
            await viewModel.performVideoConversion()
        case .image:
            await viewModel.performImageConversion()
        case .audio:
            await viewModel.performAudioConversion()
        }
    }

    func analyzeSelectedSources(_ urls: [URL], in viewModel: ContentViewModel) {
        analyzeSelectionCompatibility(in: viewModel, urls: urls)
    }

    func resetCompatibilityMetadata(in viewModel: ContentViewModel) {
        if self == .image {
            ContentViewModel.resetImageCompatibilityMetadata(viewModel)
        }
    }
}

// MARK: - Selection

extension ContentViewModel.MediaKind {
    func assignSelection(_ urls: [URL], in viewModel: ContentViewModel) {
        synchronizeSourceSecurityScope(for: urls, in: viewModel)
        setSourceURL(urls.first, in: viewModel)
        setQueuedSourceURLs(Array(urls.dropFirst()), in: viewModel)
    }
}

// MARK: - SourceOrdering

extension ContentViewModel.MediaKind {
    func moveSelectedSource(
        from draggedURL: URL,
        to targetURL: URL,
        in viewModel: ContentViewModel
    ) {
        guard !isConversionBusy(in: viewModel) else { return }
        let snapshot = mediaStateSnapshot(in: viewModel)
        guard let reordered = reorderedURLsByMoving(
            draggedURL,
            to: targetURL,
            in: snapshot.selectedSourceURLs
        ) else {
            return
        }

        let previousPrimarySourceID = snapshot.selectedSourceURLs.first.map(viewModel.sourceIdentifier(for:))
        cancelPreflightCheck(in: viewModel)
        assignSelection(reordered, in: viewModel)
        refreshSelectionAfterPrimarySourceChange(
            reordered,
            previousPrimarySourceID: previousPrimarySourceID,
            in: viewModel
        )
    }

    func removeSelectedSource(
        _ url: URL,
        in viewModel: ContentViewModel
    ) {
        guard !isConversionBusy(in: viewModel) else { return }
        let snapshot = mediaStateSnapshot(in: viewModel)
        let targetID = viewModel.sourceIdentifier(for: url)
        let remaining = snapshot.selectedSourceURLs.filter {
            viewModel.sourceIdentifier(for: $0) != targetID
        }
        guard remaining.count != snapshot.selectedSourceURLs.count else { return }

        guard !remaining.isEmpty else {
            clearSelectedSource(in: viewModel)
            return
        }

        var updatedOutputsByID = convertedOutputURLsBySourceID(in: viewModel)
        let removedOutputURL = updatedOutputsByID.removeValue(forKey: targetID)
        setConvertedOutputURLsBySourceID(updatedOutputsByID, in: viewModel)
        var updatedOutputSizesByID = convertedOutputSizesBySourceID(in: viewModel)
        updatedOutputSizesByID.removeValue(forKey: targetID)
        setConvertedOutputSizesBySourceID(updatedOutputSizesByID, in: viewModel)
        if let removedOutputURL {
            let removedOutputPath = removedOutputURL.standardizedFileURL.path(percentEncoded: false)
            let updatedConverted = convertedURLs(in: viewModel).filter {
                $0.standardizedFileURL.path(percentEncoded: false) != removedOutputPath
            }
            setConvertedURLs(updatedConverted, in: viewModel)
            setConvertedURL(updatedConverted.last, in: viewModel)
        }

        cancelPreflightCheck(in: viewModel)

        var updatedProcessedIDs = processedSourceIDs(in: viewModel)
        updatedProcessedIDs.remove(targetID)
        setProcessedSourceIDs(updatedProcessedIDs, in: viewModel)

        let previousPrimarySourceID = snapshot.selectedSourceURLs.first.map(viewModel.sourceIdentifier(for:))
        assignSelection(remaining, in: viewModel)
        refreshSelectionAfterSourceRemoval(
            remaining,
            previousPrimarySourceID: previousPrimarySourceID,
            in: viewModel
        )
    }
}

private func reorderedURLsByMoving(_ draggedURL: URL, to targetURL: URL, in urls: [URL]) -> [URL]? {
    ContentViewModelSupport.reorderedURLsByMoving(draggedURL, to: targetURL, in: urls)
}
