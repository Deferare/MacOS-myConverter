#if os(iOS)
import AppIntents
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct IOSRootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var viewModel = ContentViewModel()
    @State private var selectedTab: ConverterTab = .video
    @State private var selectedPhotoLibraryItems: [PhotosPickerItem] = []
    @State private var isLoadingPhotoLibraryItems = false
    @State private var pendingPhotoLibraryImportRequest: ContentViewModel.ImportRequest?

    private var photoLibraryPresentedBinding: Binding<Bool> {
        Binding(
            get: {
                viewModel.activePhotoLibraryImportRequest != nil && !isLoadingPhotoLibraryItems
            },
            set: { isPresented in
                guard !isPresented else { return }
                if let activeRequest = viewModel.activePhotoLibraryImportRequest {
                    pendingPhotoLibraryImportRequest = activeRequest
                }
                if !isLoadingPhotoLibraryItems {
                    viewModel.finishActiveImportRequest()
                }
            }
        )
    }

    private var activeFileImportTypes: [UTType] {
        guard let request = viewModel.activeFileImportRequest else { return [.item] }
        return request.kind.preferredImportTypes()
    }

    private var activePhotoLibraryFilter: PHPickerFilter? {
        (viewModel.activePhotoLibraryImportRequest ?? pendingPhotoLibraryImportRequest)?.kind.photoLibraryPickerFilter
    }

    private var activeAlertTitle: String {
        switch viewModel.activeAlert {
        case let .message(_, title, _):
            return title
        case .ios4KDownscalePrompt:
            return String(localized: "Original Resolution Unsupported")
        case .iosBackgroundExpiration:
            return String(localized: "Conversion Paused by System")
        case .none:
            return ""
        }
    }

    private var commandActions: ConverterCommandActions {
        if selectedTab == .studio {
            let studio = viewModel.studioModel
            return ConverterCommandActions(
                selectedTab: $selectedTab,
                canAddFiles: !studio.isRunning,
                canImportFromPhotoLibrary: !studio.isRunning,
                canClearFiles: !studio.attachedURLs.isEmpty && !studio.isRunning,
                canStartConversion: studio.canRun,
                isConverting: studio.isRunning,
                addFiles: {
                    studio.isImportingFiles = true
                },
                importFromPhotoLibrary: {
                    studio.isImportingPhotos = true
                },
                clearFiles: {
                    studio.clearFiles()
                },
                startConversion: {
                    studio.runPrompt()
                },
                cancelConversion: {
                    studio.cancelExecution()
                }
            )
        }

        let activeKind = selectedTab.mediaKind
        let screenState = activeKind?.converterRenderState(in: viewModel).screenState
        let isBusy = activeKind?.isConversionBusy(in: viewModel) ?? false
        let isConverting = activeKind?.isConverting(in: viewModel) ?? false
        let hasFiles = (screenState?.selectedFileCount ?? 0) > 0
        let supportsPhotoLibrary = activeKind?.availableImportSources.contains(.photoLibrary) ?? false
        let canStart = activeKind != nil
            && !isBusy
            && !(activeKind?.isCheckingPreflight(in: viewModel) ?? false)
            && (screenState?.canConvert ?? false)

        return ConverterCommandActions(
            selectedTab: $selectedTab,
            canAddFiles: activeKind != nil && !isBusy,
            canImportFromPhotoLibrary: supportsPhotoLibrary && !isBusy,
            canClearFiles: activeKind != nil && hasFiles && !isBusy,
            canStartConversion: canStart,
            isConverting: isConverting,
            addFiles: {
                guard let kind = selectedTab.mediaKind, !kind.isConversionBusy(in: viewModel) else { return }
                kind.startImport(from: .files, in: viewModel)
            },
            importFromPhotoLibrary: {
                guard let kind = selectedTab.mediaKind,
                      kind.availableImportSources.contains(.photoLibrary),
                      !kind.isConversionBusy(in: viewModel) else { return }
                kind.startImport(from: .photoLibrary, in: viewModel)
            },
            clearFiles: {
                guard let kind = selectedTab.mediaKind, !kind.isConversionBusy(in: viewModel) else { return }
                kind.clearSelectedSource(in: viewModel)
            },
            startConversion: {
                guard let kind = selectedTab.mediaKind else { return }
                kind.startIOSConversionWithPreflight(in: viewModel)
            },
            cancelConversion: {
                guard let kind = selectedTab.mediaKind, kind.isConverting(in: viewModel) else { return }
                kind.cancelConversion(in: viewModel)
            }
        )
    }

    var body: some View {
        IOSRegularRootContent(
            viewModel: viewModel,
            selectedTab: $selectedTab
        )
        .focusedSceneValue(\.converterCommandActions, commandActions)
        .onAppear {
            ActiveConverterSessionRegistry.shared.register(
                viewModel: viewModel,
                selectedTab: selectedTab,
                selectTab: { newTab in
                    selectedTab = newTab
                },
                importURLs: { urls in
                    routeIncomingMediaURLs(urls, cleanupUnretainedManagedImports: false)
                },
                startConversion: { kind in
                    kind.startIOSConversionWithPreflight(in: viewModel)
                },
                cancelConversion: { kind in
                    kind.cancelConversion(in: viewModel)
                }
            )
            SmartPresetAssistant.prewarmIfAvailable()
        }
        .onDisappear {
            ActiveConverterSessionRegistry.shared.unregister(viewModel: viewModel)
        }
        .onChange(of: selectedTab) { _, newTab in
            ActiveConverterSessionRegistry.shared.updateSelectedTab(newTab, for: viewModel)
            if !isLoadingPhotoLibraryItems && viewModel.activePhotoLibraryImportRequest == nil {
                pendingPhotoLibraryImportRequest = nil
            }
        }
        .userActivity(
            SiriSpotlightEntityIndexer.onscreenActivityType,
            element: QueuedMediaFileQuery.primaryVisibleEntity(in: viewModel, selectedTab: selectedTab)
        ) { entity, activity in
            activity.title = entity.fileName
            activity.appEntityIdentifier = EntityIdentifier(for: entity)
        }
        .onChange(of: QueuedMediaFileQuery.collectQueuedEntities(in: viewModel, filterKind: nil)) { _, _ in
            SiriSpotlightEntityIndexer.syncActiveQueue(in: viewModel)
        }
        .task(id: selectedTab) {
            if let kind = selectedTab.mediaKind {
                kind.scheduleCapabilityBootstrap(in: viewModel)
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .background {
                viewModel.flushPendingSettingsSaves()
            }
        }
        .onChange(of: viewModel.activePhotoLibraryImportRequest) { _, newRequest in
            if let newRequest {
                pendingPhotoLibraryImportRequest = newRequest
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
            guard let request = viewModel.activePhotoLibraryImportRequest ?? pendingPhotoLibraryImportRequest else {
                selectedPhotoLibraryItems = []
                return
            }

            let itemsToImport = newItems
            selectedPhotoLibraryItems = []
            pendingPhotoLibraryImportRequest = nil
            isLoadingPhotoLibraryItems = true

            Task {
                defer {
                    isLoadingPhotoLibraryItems = false
                    if viewModel.activeImportRequest?.id == request.id {
                        viewModel.finishActiveImportRequest()
                    }
                }
                let urls = await IPadPhotoLibraryImporter.resolveTemporaryURLs(
                    from: itemsToImport,
                    fallbackExtension: request.kind.temporaryImportFallbackFileExtension
                )

                if let activeRequest = viewModel.activeImportRequest, activeRequest.id != request.id {
                    for url in urls {
                        ContentViewModel.cleanupManagedTemporaryImportIfNeeded(for: url)
                    }
                    return
                }

                var didApplyImportedSources = false
                if !urls.isEmpty {
                    if request.kind.isConversionBusy(in: viewModel) {
                        for url in urls {
                            ContentViewModel.cleanupManagedTemporaryImportIfNeeded(for: url)
                        }
                        viewModel.enqueueMessageAlert(
                            title: String(localized: "Cannot Import While Converting"),
                            message: String(
                                localized: "Finish or cancel the active conversion before importing shared files."
                            )
                        )
                        return
                    }
                    didApplyImportedSources = request.kind.applyImportedSources(urls, in: viewModel)
                    cleanupUnretainedManagedImports(from: urls, kinds: [request.kind])
                }

                let failedCount = itemsToImport.count - urls.count
                if failedCount > 0 {
                    if urls.isEmpty {
                        viewModel.enqueueMessageAlert(
                            title: String(localized: "Import Failed"),
                            message: String(
                                localized: "Could not load the selected items from Photos. If they are stored in iCloud, check your internet connection and available storage."
                            )
                        )
                    } else {
                        viewModel.enqueueMessageAlert(
                            title: String(localized: "Some Items Could Not Be Imported"),
                            message: String(
                                localized: "\(failedCount) of \(itemsToImport.count) items could not be loaded from Photos. Check your iCloud connection and available storage."
                            )
                        )
                    }
                } else if !urls.isEmpty && !didApplyImportedSources {
                    viewModel.enqueueMessageAlert(
                        title: String(localized: "Unsupported Files"),
                        message: String(
                            localized: "None of the selected files are supported for conversion."
                        )
                    )
                }
            }
        }
        .onOpenURL { incomingURL in
            handleIncomingURL(incomingURL)
        }
        .alert(
            activeAlertTitle,
            isPresented: Binding(
                get: { viewModel.activeAlert != nil },
                set: { isPresented in
                    if !isPresented {
                        viewModel.dismissActiveAlert()
                    }
                }
            ),
            presenting: viewModel.activeAlert
        ) { alert in
            switch alert {
            case .message, .iosBackgroundExpiration:
                Button("OK", role: .cancel) {}
            case .ios4KDownscalePrompt:
                Button("Confirm") {
                    viewModel.videoBatchExceeds4KOnOriginal = false
                    viewModel.videoOptionsState.selectedResolution = .r3840x2160
                    ContentViewModel.MediaKind.video.startConversion(in: viewModel)
                }
                Button("Cancel", role: .cancel) {
                    viewModel.videoBatchExceeds4KOnOriginal = false
                }
            }
        } message: { alert in
            switch alert {
            case let .message(_, _, message):
                Text(message)
            case .ios4KDownscalePrompt:
                Text("This device's hardware encoder does not support the original resolution. Convert at 4K (3840×2160) instead?")
            case .iosBackgroundExpiration:
                Text("iOS ended the background task due to system time limits. Tap Start to resume remaining files.")
            }
        }
    }

    private func handleIncomingURL(_ url: URL) {
        if let batchID = SharedImportBridge.extractBatchID(from: url) {
            let importRootURL = ContentViewModel.managedPhotoLibraryImportRootURL
            Task {
                let sharedURLs = await SharedImportBridge.consumeSharedBatchAsync(
                    batchID: batchID,
                    into: importRootURL
                )
                if sharedURLs.isEmpty {
                    viewModel.enqueueMessageAlert(
                        title: String(localized: "Import Failed"),
                        message: String(
                            localized: "Could not import the shared files. Please check available storage and try again."
                        )
                    )
                    return
                }
                routeIncomingMediaURLs(sharedURLs, cleanupUnretainedManagedImports: true)
            }
            return
        }

        if url.isFileURL {
            routeIncomingMediaURLs([url], cleanupUnretainedManagedImports: false)
        }
    }

    private func routeIncomingMediaURLs(
        _ urls: [URL],
        cleanupUnretainedManagedImports shouldCleanup: Bool
    ) {
        guard !urls.isEmpty else { return }

        let expanded = OutputPathUtilities.expandImportedURLs(urls)
        let candidateURLs = expanded.files
        var videoURLs: [URL] = []
        var imageURLs: [URL] = []
        var audioURLs: [URL] = []
        var unsupportedCount = 0

        for url in candidateURLs {
            if ContentViewModelSupport.isImageInputURL(url) {
                imageURLs.append(url)
            } else if ContentViewModelSupport.isVideoInputURL(url) {
                videoURLs.append(url)
            } else if ContentViewModelSupport.isAudioInputURL(url) {
                audioURLs.append(url)
            } else {
                unsupportedCount += 1
            }
        }

        let routedGroups: [(tab: ConverterTab, kind: ContentViewModel.MediaKind, urls: [URL])] = [
            (.video, .video, videoURLs),
            (.image, .image, imageURLs),
            (.audio, .audio, audioURLs)
        ]

        var primaryTab: ConverterTab?
        var blockedByActiveConversionCount = 0
        for group in routedGroups where !group.urls.isEmpty {
            if group.kind.isConversionBusy(in: viewModel) {
                blockedByActiveConversionCount += group.urls.count
                continue
            }
            if primaryTab == nil {
                primaryTab = group.tab
            }
            if !expanded.expandedDirectories.isEmpty {
                viewModel.securityScopeManager.retainParentDirectoryScopes(
                    expanded.expandedDirectories,
                    for: group.kind
                )
            }
            group.kind.applyImportedSources(group.urls, in: viewModel)
        }

        if let primaryTab {
            let currentTabIsConverting = selectedTab.mediaKind?.isConversionBusy(in: viewModel) ?? false
            if !currentTabIsConverting {
                selectedTab = primaryTab
            }
        }

        if blockedByActiveConversionCount > 0 {
            viewModel.enqueueMessageAlert(
                title: String(localized: "Cannot Import While Converting"),
                message: String(
                    localized: "Finish or cancel the active conversion before importing shared files."
                )
            )
        } else if primaryTab == nil, unsupportedCount > 0 || !expanded.expandedDirectories.isEmpty {
            viewModel.enqueueMessageAlert(
                title: String(localized: "Unsupported Files"),
                message: String(
                    localized: "None of the shared files are supported for conversion."
                )
            )
        }

        if shouldCleanup {
            cleanupUnretainedManagedImports(from: candidateURLs + urls, kinds: [.video, .image, .audio])
        }
    }

    private func cleanupUnretainedManagedImports(
        from urls: [URL],
        kinds: [ContentViewModel.MediaKind]
    ) {
        let retainedPaths = Set(
            kinds
                .flatMap { $0.mediaStateSnapshot(in: viewModel).selectedSourceURLs }
                .map { $0.standardizedFileURL.path(percentEncoded: false) }
        )
        for url in urls {
            let path = url.standardizedFileURL.path(percentEncoded: false)
            let prefix = path.hasSuffix("/") ? path : path + "/"
            let isRetained = retainedPaths.contains(path)
                || retainedPaths.contains(where: { $0.hasPrefix(prefix) })
            if !isRetained {
                ContentViewModel.cleanupManagedTemporaryImportIfNeeded(for: url)
            }
        }
    }
}
#endif
