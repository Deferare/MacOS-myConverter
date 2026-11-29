import Foundation
import os
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#elseif os(iOS)
import PhotosUI
#endif

extension ContentViewModel.MediaKind {
    func handleFileImportResult(
        _ result: Result<[URL], Error>,
        in viewModel: ContentViewModel
    ) {
        switch result {
        case .success(let urls):
            applyImportedSources(urls, in: viewModel)
        case .failure(let error):
            ContentViewModel.logger.error("Failed to select file: \(error.localizedDescription, privacy: .public)")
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

// MARK: - ImportRequestState


extension ContentViewModel.MediaKind {
    func preferredImportTypes() -> [UTType] {
        preferredImportTypes(mkvType: ContentViewModel.mkvImportType)
    }

    func requestFileImport(in viewModel: ContentViewModel) {
        viewModel.isImporting = true
    }
}

#if os(iOS)
extension ContentViewModel.IOSPhotoLibraryFilter {
    private static let pickerFilters: [Self: PHPickerFilter?] = [
        .images: .images,
        .videos: .videos,
        .none: nil
    ]

    var pickerFilter: PHPickerFilter? { Self.pickerFilters[self] ?? nil }
}

extension ContentViewModel.MediaKind {
    var photoLibraryPickerFilter: PHPickerFilter? {
        photoLibraryFilter.pickerFilter
    }

    func startImport(from source: ContentViewModel.ImportSource, in viewModel: ContentViewModel) {
        viewModel.activeImportRequest = ContentViewModel.ImportRequest(kind: self, source: source)
        viewModel.isImporting = source == .files
    }
}

extension ContentViewModel {
    var activeFileImportRequest: ImportRequest? {
        guard let activeImportRequest, activeImportRequest.source == .files else { return nil }
        return activeImportRequest
    }

    var activePhotoLibraryImportRequest: ImportRequest? {
        guard let activeImportRequest, activeImportRequest.source == .photoLibrary else { return nil }
        return activeImportRequest
    }

    func finishActiveImportRequest() {
        activeImportRequest = nil
        isImporting = false
    }
}
#endif

// MARK: - ImportMetadata

extension ContentViewModel.MediaKind {
    var sidebarSystemImage: String {
        importMetadata.sidebarSystemImage
    }

    var outputDirectoryURLKeyPath: ReferenceWritableKeyPath<ContentViewModel, URL?> {
        importMetadata.outputDirectoryURLKeyPath
    }

    func selectedOutputFormatLabel(in viewModel: ContentViewModel) -> String {
        importMetadata.selectedOutputFormatLabel(viewModel)
    }

    var saveSettingsFailureContext: String {
        importMetadata.saveSettingsFailureContext
    }

    var loadSettingsFailureContext: String {
        importMetadata.loadSettingsFailureContext
    }

    var outputLabel: String {
        importMetadata.outputLabel
    }

    var missingSourceLog: String {
        importMetadata.missingSourceLog
    }

    var destinationErrorCode: Int {
        importMetadata.destinationErrorCode
    }

    var skippedSummaryPrefix: String {
        importMetadata.skippedSummaryPrefix
    }

    var treatExportCancellationAsCancelled: Bool {
        importMetadata.treatExportCancellationAsCancelled
    }

    var errorLogPrefix: String {
        importMetadata.errorLogPrefix
    }

    var includeDebugInfo: Bool {
        importMetadata.includeDebugInfo
    }

    func acceptsInput(_ url: URL) -> Bool {
        importMetadata.acceptsInput(url)
    }

    func preferredImportTypes(mkvType: UTType?) -> [UTType] {
        importMetadata.preferredImportTypes(mkvType)
    }

    var availableImportSources: [ContentViewModel.ImportSource] {
        importMetadata.availableImportSources
    }

    var defaultImportSource: ContentViewModel.ImportSource? {
        availableImportSources.first(where: { $0 == .files }) ?? availableImportSources.first
    }

    var photoLibraryFilter: ContentViewModel.IOSPhotoLibraryFilter {
        importMetadata.photoLibraryFilter
    }

    var preferredPhotoLibraryItemTypeIdentifiers: [String] {
        importMetadata.preferredPhotoLibraryItemTypeIdentifiers
    }

    var temporaryImportFallbackFileExtension: String {
        importMetadata.temporaryImportFallbackFileExtension
    }
}

// MARK: - ImportMetadataDefinitions

extension ContentViewModel {
    enum IOSPhotoLibraryFilter {
        case images
        case videos
        case none
    }

    static let mkvImportType = FormatOptionUtilities.cachedUTType(forFilenameExtension: "mkv")
}

extension ContentViewModel.MediaKind {
    struct ImportMetadata {
        let sidebarSystemImage: String
        let outputDirectoryURLKeyPath: ReferenceWritableKeyPath<ContentViewModel, URL?>
        let selectedOutputFormatLabel: (ContentViewModel) -> String
        let saveSettingsFailureContext: String
        let loadSettingsFailureContext: String
        let outputLabel: String
        let missingSourceLog: String
        let destinationErrorCode: Int
        let skippedSummaryPrefix: String
        let treatExportCancellationAsCancelled: Bool
        let errorLogPrefix: String
        let includeDebugInfo: Bool
        let acceptsInput: (URL) -> Bool
        let preferredImportTypes: (UTType?) -> [UTType]
        let availableImportSources: [ContentViewModel.ImportSource]
        let photoLibraryFilter: ContentViewModel.IOSPhotoLibraryFilter
        let preferredPhotoLibraryItemTypeIdentifiers: [String]
        let temporaryImportFallbackFileExtension: String
    }

    static let importMetadataByKind: [Self: ImportMetadata] = [
        .video: ImportMetadata(
            sidebarSystemImage: "film",
            outputDirectoryURLKeyPath: \.videoOptionsState.selectedOutputDirectoryURL,
            selectedOutputFormatLabel: {
                $0.selectedOutputFormatLabel(using: ContentViewModel.videoOutputFormatDescriptor)
            },
            saveSettingsFailureContext: "Failed to persist video settings",
            loadSettingsFailureContext: "Failed to load persisted video settings",
            outputLabel: "Video",
            missingSourceLog: "No file to convert.",
            destinationErrorCode: -1001,
            skippedSummaryPrefix: "Some video files were skipped:",
            treatExportCancellationAsCancelled: true,
            errorLogPrefix: "Conversion failed",
            includeDebugInfo: true,
            acceptsInput: { ContentViewModelSupport.isVideoInputURL($0) },
            preferredImportTypes: { mkvType in
                [.movie, .video, mkvType].compactMap { $0 }
            },
            availableImportSources: [.photoLibrary, .files],
            photoLibraryFilter: .videos,
            preferredPhotoLibraryItemTypeIdentifiers: [
                UTType.movie.identifier,
                UTType.video.identifier,
                UTType.audiovisualContent.identifier
            ],
            temporaryImportFallbackFileExtension: "mov"
        ),
        .image: ImportMetadata(
            sidebarSystemImage: "photo",
            outputDirectoryURLKeyPath: \.imageOptionsState.selectedOutputDirectoryURL,
            selectedOutputFormatLabel: {
                $0.selectedOutputFormatLabel(using: ContentViewModel.imageOutputFormatDescriptor)
            },
            saveSettingsFailureContext: "Failed to persist image settings",
            loadSettingsFailureContext: "Failed to load persisted image settings",
            outputLabel: "Image",
            missingSourceLog: "No image file to convert.",
            destinationErrorCode: -1002,
            skippedSummaryPrefix: "Some image files were skipped:",
            treatExportCancellationAsCancelled: false,
            errorLogPrefix: "Image conversion failed",
            includeDebugInfo: false,
            acceptsInput: { ContentViewModelSupport.isImageInputURL($0) },
            preferredImportTypes: { _ in [.image] },
            availableImportSources: [.photoLibrary, .files],
            photoLibraryFilter: .images,
            preferredPhotoLibraryItemTypeIdentifiers: [UTType.image.identifier],
            temporaryImportFallbackFileExtension: "jpg"
        ),
        .audio: ImportMetadata(
            sidebarSystemImage: "waveform",
            outputDirectoryURLKeyPath: \.audioOptionsState.selectedOutputDirectoryURL,
            selectedOutputFormatLabel: {
                $0.selectedOutputFormatLabel(using: ContentViewModel.audioOutputFormatDescriptor)
            },
            saveSettingsFailureContext: "Failed to persist audio settings",
            loadSettingsFailureContext: "Failed to load persisted audio settings",
            outputLabel: "Audio",
            missingSourceLog: "No audio file to convert.",
            destinationErrorCode: -1003,
            skippedSummaryPrefix: "Some audio files were skipped:",
            treatExportCancellationAsCancelled: true,
            errorLogPrefix: "Audio conversion failed",
            includeDebugInfo: false,
            acceptsInput: { ContentViewModelSupport.isAudioInputURL($0) },
            preferredImportTypes: { mkvType in
                [.audio, .movie, .video, .audiovisualContent, mkvType].compactMap { $0 }
            },
            availableImportSources: [.files],
            photoLibraryFilter: .none,
            preferredPhotoLibraryItemTypeIdentifiers: [UTType.audio.identifier],
            temporaryImportFallbackFileExtension: "m4a"
        )
    ]

    var importMetadata: ImportMetadata {
        Self.importMetadataByKind[self] ?? Self.importMetadataByKind[.video]!
    }
}

// MARK: - DropHandling


extension ContentViewModel {
    func handleMediaDrop(
        providers: [NSItemProvider],
        accept: @escaping (URL) -> Bool,
        applySelection: @escaping @MainActor ([URL]) -> Void
    ) -> Bool {
        handleDroppedFiles(providers: providers, accept: accept, onResolvedURLs: applySelection)
    }

    func handleDroppedFiles(
        providers: [NSItemProvider],
        accept: @escaping (URL) -> Bool,
        onResolvedURLs: @escaping @MainActor ([URL]) -> Void
    ) -> Bool {
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileProviders.isEmpty else {
            return false
        }

        let group = DispatchGroup()
        let lock = NSLock()
        let resolvedStorage = ResolvedDropURLStorage(count: fileProviders.count)

        for (index, provider) in fileProviders.enumerated() {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }

                let finalURL: URL?
                if let data = item as? Data {
                    finalURL = URL(dataRepresentation: data, relativeTo: nil)
                } else if let url = item as? URL {
                    finalURL = url
                } else {
                    finalURL = nil
                }

                guard let finalURL else { return }

                lock.lock()
                resolvedStorage.urls[index] = finalURL
                lock.unlock()
            }
        }

        group.notify(queue: .main) {
            let orderedURLs = resolvedStorage.urls.compactMap { $0 }
            let accepted = ContentViewModelSupport.uniqueStandardizedURLs(orderedURLs)
                .filter(accept)
            guard !accepted.isEmpty else { return }

            onResolvedURLs(accepted)
        }

        return true
    }
}

private final class ResolvedDropURLStorage: @unchecked Sendable {
    nonisolated(unsafe) var urls: [URL?]

    nonisolated init(count: Int) {
        self.urls = Array(repeating: nil, count: count)
    }
}

extension ContentViewModel.MediaKind {
    func handleDrop(
        providers: [NSItemProvider],
        in viewModel: ContentViewModel
    ) -> Bool {
        guard !isConverting(in: viewModel) else { return false }
        return viewModel.handleMediaDrop(
            providers: providers,
            accept: acceptsInput(_:),
            applySelection: { [weak viewModel] urls in
                guard let viewModel, !self.isConverting(in: viewModel) else { return }
                self.applyImportedSources(urls, in: viewModel)
            }
        )
    }
}
