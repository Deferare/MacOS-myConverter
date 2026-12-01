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
    private struct MediaBehavior {
        let descriptor: ContentViewModel.MediaStateDescriptor
        let performConversion: @MainActor (ContentViewModel) async -> Void
        let analyzeSelectedSources: (ContentViewModel, [URL]) -> Void
        let resetCompatibilityMetadata: (ContentViewModel) -> Void
    }

    private static let mediaBehaviorByKind: [Self: MediaBehavior] = [
        .video: MediaBehavior(
            descriptor: ContentViewModel.videoStateDescriptor,
            performConversion: { viewModel in
                await viewModel.performVideoConversion()
            },
            analyzeSelectedSources: { viewModel, urls in
                Self.video.analyzeSelectionCompatibility(in: viewModel, urls: urls)
            },
            resetCompatibilityMetadata: { _ in }
        ),
        .image: MediaBehavior(
            descriptor: ContentViewModel.imageStateDescriptor,
            performConversion: { viewModel in
                await viewModel.performImageConversion()
            },
            analyzeSelectedSources: { viewModel, urls in
                Self.image.analyzeSelectionCompatibility(in: viewModel, urls: urls)
            },
            resetCompatibilityMetadata: { viewModel in
                ContentViewModel.resetImageCompatibilityMetadata(viewModel)
            }
        ),
        .audio: MediaBehavior(
            descriptor: ContentViewModel.audioStateDescriptor,
            performConversion: { viewModel in
                await viewModel.performAudioConversion()
            },
            analyzeSelectedSources: { viewModel, urls in
                Self.audio.analyzeSelectionCompatibility(in: viewModel, urls: urls)
            },
            resetCompatibilityMetadata: { _ in }
        )
    ]

    private var mediaBehavior: MediaBehavior {
        Self.mediaBehaviorByKind[self] ?? Self.mediaBehaviorByKind[.video]!
    }

    var mediaStateDescriptor: ContentViewModel.MediaStateDescriptor {
        mediaBehavior.descriptor
    }

    @MainActor
    func performConversion(in viewModel: ContentViewModel) async {
        await mediaBehavior.performConversion(viewModel)
    }

    func analyzeSelectedSources(_ urls: [URL], in viewModel: ContentViewModel) {
        mediaBehavior.analyzeSelectedSources(viewModel, urls)
    }

    func resetCompatibilityMetadata(in viewModel: ContentViewModel) {
        mediaBehavior.resetCompatibilityMetadata(viewModel)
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
