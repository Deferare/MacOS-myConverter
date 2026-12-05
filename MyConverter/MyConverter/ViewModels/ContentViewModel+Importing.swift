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
            guard !urls.isEmpty else { return }
            if isConversionBusy(in: viewModel) {
                viewModel.enqueueMessageAlert(
                    title: String(localized: "Cannot Import While Converting"),
                    message: String(
                        localized: "Finish or cancel the active conversion before importing shared files."
                    )
                )
                return
            }
            let applied = applyImportedSources(urls, in: viewModel)
            if !applied {
                viewModel.enqueueMessageAlert(
                    title: String(localized: "Unsupported Files"),
                    message: String(
                        localized: "None of the selected files are supported for conversion."
                    )
                )
            }
        case .failure(let error):
            let nsError = error as NSError
            if nsError.domain == NSCocoaErrorDomain && nsError.code == CocoaError.userCancelled.rawValue {
                return
            }
            ContentViewModel.logger.error("Failed to select file: \(error.localizedDescription, privacy: .public)")
            viewModel.enqueueMessageAlert(
                title: String(localized: "Import Failed"),
                message: error.localizedDescription
            )
        }
    }

    @discardableResult
    func applyImportedSources(_ urls: [URL], in viewModel: ContentViewModel) -> Bool {
        guard !isConversionBusy(in: viewModel) else { return false }
        let expanded = OutputPathUtilities.expandImportedURLs(urls)
        let acceptedURLs = ContentViewModelSupport.uniqueStandardizedURLs(expanded.files)
            .filter(acceptsInput(_:))
        guard !acceptedURLs.isEmpty else { return false }

        let existingSelection = mediaStateSnapshot(in: viewModel).selectedSourceURLs
        let mergedSelection = ContentViewModelSupport.uniqueStandardizedURLs(
            existingSelection + acceptedURLs
        )
        guard mergedSelection.map(viewModel.sourceIdentifier(for:)) != existingSelection.map(viewModel.sourceIdentifier(for:)) else {
            return true
        }
        viewModel.securityScopeManager.retainParentDirectoryScopes(
            expanded.expandedDirectories,
            for: self
        )
        applySelectedSources(mergedSelection, in: viewModel)
        return true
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
    var pickerFilter: PHPickerFilter? {
        switch self {
        case .images: .images
        case .videos: .videos
        case .none: nil
        }
    }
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
        switch self {
        case .video:
            String(localized: "Some video files were skipped:")
        case .image:
            String(localized: "Some image files were skipped:")
        case .audio:
            String(localized: "Some audio files were skipped:")
        }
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
    static let extraVideoImportTypes: [UTType] = extraImportTypes(forExtensions: [
        "mkv", "webm", "flv", "ts", "m2ts", "mts", "ogv", "wmv", "avi", "3gp", "mxf"
    ])

    static let extraAudioImportTypes: [UTType] = extraImportTypes(forExtensions: [
        "ogg", "oga", "opus", "flac", "mka", "wma", "ac3", "caf", "aiff", "aif"
    ])

    static let extraImageImportTypes: [UTType] = extraImportTypes(forExtensions: [
        "avif", "heic", "heif", "webp", "jxl", "jp2", "tga", "exr", "apng", "ico", "icns"
    ])

    private static func extraImportTypes(forExtensions extensions: [String]) -> [UTType] {
        var seen = Set<String>()
        var types: [UTType] = []
        for ext in extensions {
            if let type = FormatOptionUtilities.cachedUTType(forFilenameExtension: ext),
               seen.insert(type.identifier).inserted {
                types.append(type)
            }
        }
        return types
    }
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

    private static let videoImportMetadata = ImportMetadata(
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
            var types: [UTType] = [.movie, .video]
            if let mkvType, !types.contains(mkvType) {
                types.append(mkvType)
            }
            for extra in ContentViewModel.extraVideoImportTypes where !types.contains(extra) {
                types.append(extra)
            }
            return types
        },
        availableImportSources: [.photoLibrary, .files],
        photoLibraryFilter: .videos,
        preferredPhotoLibraryItemTypeIdentifiers: [
            UTType.movie.identifier,
            UTType.video.identifier,
            UTType.audiovisualContent.identifier
        ],
        temporaryImportFallbackFileExtension: "mov"
    )

    private static let imageImportMetadata = ImportMetadata(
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
        preferredImportTypes: { _ in
            var types: [UTType] = [.image]
            for extra in ContentViewModel.extraImageImportTypes where !types.contains(extra) {
                types.append(extra)
            }
            return types
        },
        availableImportSources: [.photoLibrary, .files],
        photoLibraryFilter: .images,
        preferredPhotoLibraryItemTypeIdentifiers: [UTType.image.identifier],
        temporaryImportFallbackFileExtension: "jpg"
    )

    private static let audioImportMetadata = ImportMetadata(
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
            var types: [UTType] = [.audio, .movie, .video, .audiovisualContent]
            if let mkvType, !types.contains(mkvType) {
                types.append(mkvType)
            }
            for extra in ContentViewModel.extraAudioImportTypes + ContentViewModel.extraVideoImportTypes where !types.contains(extra) {
                types.append(extra)
            }
            return types
        },
        availableImportSources: [.photoLibrary, .files],
        photoLibraryFilter: .videos,
        preferredPhotoLibraryItemTypeIdentifiers: [
            UTType.movie.identifier,
            UTType.video.identifier,
            UTType.audiovisualContent.identifier,
            UTType.audio.identifier
        ],
        temporaryImportFallbackFileExtension: "mov"
    )

    var importMetadata: ImportMetadata {
        switch self {
        case .video: Self.videoImportMetadata
        case .image: Self.imageImportMetadata
        case .audio: Self.audioImportMetadata
        }
    }
}

// MARK: - DropHandling

extension ContentViewModel.MediaKind {
    func handleDroppedURLs(
        _ urls: [URL],
        in viewModel: ContentViewModel
    ) -> Bool {
        guard !urls.isEmpty else { return false }
        if isConversionBusy(in: viewModel) {
            viewModel.enqueueMessageAlert(
                title: String(localized: "Cannot Import While Converting"),
                message: String(
                    localized: "Finish or cancel the active conversion before importing shared files."
                )
            )
            return false
        }
        let applied = applyImportedSources(urls, in: viewModel)
        if !applied {
            viewModel.enqueueMessageAlert(
                title: String(localized: "Unsupported Files"),
                message: String(
                    localized: "None of the selected files are supported for conversion."
                )
            )
        }
        return applied
    }
}
