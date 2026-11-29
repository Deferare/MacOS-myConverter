#if os(iOS)
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct IOSRootView: View {
    @State private var viewModel = ContentViewModel()
    @State private var selectedTab: ConverterTab = .video
    @State private var selectedPhotoLibraryItems: [PhotosPickerItem] = []
    @State private var isLoadingPhotoLibraryItems = false

    private var photoLibraryPresentedBinding: Binding<Bool> {
        Binding(
            get: {
                viewModel.activePhotoLibraryImportRequest != nil && !isLoadingPhotoLibraryItems
            },
            set: { isPresented in
                guard !isPresented else { return }
                Task { @MainActor in
                    await Task.yield()
                    if selectedPhotoLibraryItems.isEmpty && !isLoadingPhotoLibraryItems {
                        viewModel.finishActiveImportRequest()
                    }
                }
            }
        )
    }

    private var activeFileImportTypes: [UTType] {
        guard let request = viewModel.activeFileImportRequest else { return [.item] }
        return request.kind.preferredImportTypes()
    }

    private var activePhotoLibraryFilter: PHPickerFilter? {
        viewModel.activePhotoLibraryImportRequest?.kind.photoLibraryPickerFilter
    }

    var body: some View {
        IOSRegularRootContent(
            viewModel: viewModel,
            selectedTab: $selectedTab
        )
        .task(id: selectedTab) {
            if let kind = selectedTab.mediaKind {
                kind.scheduleCapabilityBootstrap(in: viewModel)
            }
        }
        .fileImporter(
            isPresented: $viewModel.isImporting,
            allowedContentTypes: activeFileImportTypes,
            allowsMultipleSelection: true
        ) { result in
            guard let request = viewModel.activeFileImportRequest else {
                viewModel.finishActiveImportRequest()
                return
            }

            request.kind.handleFileImportResult(result, in: viewModel)
            viewModel.finishActiveImportRequest()
        }
        .photosPicker(
            isPresented: photoLibraryPresentedBinding,
            selection: $selectedPhotoLibraryItems,
            matching: activePhotoLibraryFilter,
            preferredItemEncoding: .current
        )
        .onChange(of: selectedPhotoLibraryItems) { _, newItems in
            guard !newItems.isEmpty else { return }
            guard let request = viewModel.activePhotoLibraryImportRequest else {
                selectedPhotoLibraryItems = []
                return
            }

            let itemsToImport = newItems
            selectedPhotoLibraryItems = []
            isLoadingPhotoLibraryItems = true

            Task {
                defer { isLoadingPhotoLibraryItems = false }
                let urls = await IPadPhotoLibraryImporter.resolveTemporaryURLs(
                    from: itemsToImport,
                    fallbackExtension: request.kind.temporaryImportFallbackFileExtension
                )

                guard viewModel.activeImportRequest?.id == request.id else {
                    urls.forEach(ContentViewModel.cleanupManagedTemporaryImportIfNeeded(for:))
                    return
                }

                if !urls.isEmpty {
                    request.kind.applyImportedSources(urls, in: viewModel)
                    let retainedPaths = Set(
                        request.kind.mediaStateSnapshot(in: viewModel).selectedSourceURLs
                            .map { $0.standardizedFileURL.path(percentEncoded: false) }
                    )
                    for url in urls where !retainedPaths.contains(url.standardizedFileURL.path(percentEncoded: false)) {
                        ContentViewModel.cleanupManagedTemporaryImportIfNeeded(for: url)
                    }
                }
                viewModel.finishActiveImportRequest()
            }
        }
        .onOpenURL { incomingURL in
            handleIncomingURL(incomingURL)
        }
    }

    private func handleIncomingURL(_ url: URL) {
        if let batchID = SharedImportBridge.extractBatchID(from: url) {
            let sharedURLs = SharedImportBridge.consumeSharedBatch(
                batchID: batchID,
                into: ContentViewModel.managedPhotoLibraryImportRootURL
            )
            routeIncomingMediaURLs(sharedURLs, cleanupUnretainedManagedImports: true)
            return
        }

        if url.isFileURL {
            routeIncomingMediaURLs([url], cleanupUnretainedManagedImports: false)
        }
    }

    private func routeIncomingMediaURLs(
        _ urls: [URL],
        cleanupUnretainedManagedImports: Bool
    ) {
        guard !urls.isEmpty else { return }

        var videoURLs: [URL] = []
        var imageURLs: [URL] = []
        var audioURLs: [URL] = []

        for url in urls {
            if ContentViewModelSupport.isImageInputURL(url) {
                imageURLs.append(url)
            } else if ContentViewModelSupport.isVideoInputURL(url) {
                videoURLs.append(url)
            } else if ContentViewModelSupport.isAudioInputURL(url) {
                audioURLs.append(url)
            }
        }

        let routedGroups: [(tab: ConverterTab, kind: ContentViewModel.MediaKind, urls: [URL])] = [
            (.video, .video, videoURLs),
            (.image, .image, imageURLs),
            (.audio, .audio, audioURLs)
        ]

        var primaryTab: ConverterTab?
        for group in routedGroups where !group.urls.isEmpty {
            if primaryTab == nil {
                primaryTab = group.tab
            }
            group.kind.applyImportedSources(group.urls, in: viewModel)
        }

        if let primaryTab {
            selectedTab = primaryTab
        }

        if cleanupUnretainedManagedImports {
            let retainedPaths = Set(
                ([ContentViewModel.MediaKind.video, .image, .audio])
                    .flatMap { $0.mediaStateSnapshot(in: viewModel).selectedSourceURLs }
                    .map { $0.standardizedFileURL.path(percentEncoded: false) }
            )
            for url in urls where !retainedPaths.contains(url.standardizedFileURL.path(percentEncoded: false)) {
                ContentViewModel.cleanupManagedTemporaryImportIfNeeded(for: url)
            }
        }
    }
}

struct IOSCompactRootContent: View {
    let viewModel: ContentViewModel
    @Binding var selectedTab: ConverterTab

    var body: some View {
        TabView(selection: $selectedTab) {
            Tab(ConverterTab.video.title, systemImage: ConverterTab.video.systemImage, value: ConverterTab.video) {
                NavigationStack {
                    IPadMediaConverterView(
                        kind: .video,
                        viewModel: viewModel
                    )
                }
            }

            Tab(ConverterTab.audio.title, systemImage: ConverterTab.audio.systemImage, value: ConverterTab.audio) {
                NavigationStack {
                    IPadMediaConverterView(
                        kind: .audio,
                        viewModel: viewModel
                    )
                }
            }

            Tab(ConverterTab.image.title, systemImage: ConverterTab.image.systemImage, value: ConverterTab.image) {
                NavigationStack {
                    IPadMediaConverterView(
                        kind: .image,
                        viewModel: viewModel
                    )
                }
            }

            Tab(ConverterTab.about.title, systemImage: ConverterTab.about.systemImage, value: ConverterTab.about) {
                NavigationStack {
                    IPadAboutView()
                }
            }
        }
    }
}
#endif
