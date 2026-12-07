//
//  ContentView.swift
//  MyConverter
//
//  Created by JiHoon K on 2/14/26.
//

import AppIntents
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @State private var viewModel = ContentViewModel()
    @State private var selectedTab: ConverterTab = .video
    @State private var tabActivationToken = 0
    @State private var hasTriggeredInitialTabReaction = false
    @State private var dropTargetedKinds: Set<ContentViewModel.MediaKind> = []
    @State private var draggedSelectedFileURL: URL?

    private var fileDropAreaHeight: CGFloat {
        412
    }

    private var activeAlertTitle: String {
        switch viewModel.activeAlert {
        case let .message(_, title, _):
            return title
        case .macH2644KDownscalePrompt:
            return String(localized: "Original Resolution Unsupported")
        case .none:
            return ""
        }
    }

    private var sidebarStatusByKind: [ContentViewModel.MediaKind: SidebarTabStatus] {
        var result: [ContentViewModel.MediaKind: SidebarTabStatus] = [:]
        for kind in ContentViewModel.MediaKind.allCases {
            let snapshot = kind.mediaStateSnapshot(in: viewModel)
            result[kind] = SidebarTabStatus(
                fileCount: snapshot.selectedFileCount,
                isConverting: snapshot.isConverting
            )
        }
        return result
    }

    private var commandActions: ConverterCommandActions {
        if selectedTab == .studio {
            let studio = viewModel.studioModel
            return ConverterCommandActions(
                selectedTab: $selectedTab,
                canAddFiles: !studio.isRunning,
                canImportFromPhotoLibrary: false,
                canClearFiles: !studio.attachedURLs.isEmpty && !studio.isRunning,
                canStartConversion: studio.canRun,
                isConverting: studio.isRunning,
                addFiles: {
                    studio.isImportingFiles = true
                },
                importFromPhotoLibrary: nil,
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
        let canStart = activeKind != nil
            && !isBusy
            && !(activeKind?.isCheckingPreflight(in: viewModel) ?? false)
            && (screenState?.canConvert ?? false)

        return ConverterCommandActions(
            selectedTab: $selectedTab,
            canAddFiles: activeKind != nil && !isBusy,
            canImportFromPhotoLibrary: false,
            canClearFiles: activeKind != nil && hasFiles && !isBusy,
            canStartConversion: canStart,
            isConverting: isConverting,
            addFiles: {
                guard let kind = selectedTab.mediaKind, !kind.isConversionBusy(in: viewModel) else { return }
                kind.requestFileImport(in: viewModel)
            },
            importFromPhotoLibrary: nil,
            clearFiles: {
                guard let kind = selectedTab.mediaKind, !kind.isConversionBusy(in: viewModel) else { return }
                kind.clearSelectedSource(in: viewModel)
            },
            startConversion: {
                guard let kind = selectedTab.mediaKind else { return }
                handleStartConversionClick(for: kind)
            },
            cancelConversion: {
                guard let kind = selectedTab.mediaKind, kind.isConverting(in: viewModel) else { return }
                kind.cancelConversion(in: viewModel)
            }
        )
    }

    var body: some View {
        rootNavigationView
            .focusedSceneValue(\.converterCommandActions, commandActions)
            .onAppear {
                MyConverterAppDelegate.registerWindow(viewModel: viewModel) { urls in
                    routeIncomingMediaURLs(urls)
                }
                ActiveConverterSessionRegistry.shared.register(
                    viewModel: viewModel,
                    selectedTab: selectedTab,
                    selectTab: { newTab in
                        selectedTab = newTab
                    },
                    importURLs: { urls in
                        routeIncomingMediaURLs(urls)
                    },
                    startConversion: { kind in
                        handleStartConversionClick(for: kind)
                    },
                    cancelConversion: { kind in
                        kind.cancelConversion(in: viewModel)
                    }
                )
                SmartPresetAssistant.prewarmIfAvailable()
            }
            .onDisappear {
                MyConverterAppDelegate.unregisterWindow(viewModel: viewModel)
                ActiveConverterSessionRegistry.shared.unregister(viewModel: viewModel)
            }
            .task {
                guard !hasTriggeredInitialTabReaction else { return }
                hasTriggeredInitialTabReaction = true
                try? await Task.sleep(for: .milliseconds(160))
                guard !Task.isCancelled, tabActivationToken == 0, selectedTab.mediaKind != nil || selectedTab == .studio else { return }
                tabActivationToken += 1
            }
            .onChange(of: selectedTab) { _, newTab in
                ActiveConverterSessionRegistry.shared.updateSelectedTab(newTab, for: viewModel)
                if newTab.mediaKind != nil || newTab == .studio {
                    tabActivationToken += 1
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
            .fileImporter(
                isPresented: $viewModel.isImporting,
                allowedContentTypes: selectedTab.mediaKind.map {
                    $0.preferredImportTypes()
                } ?? [.item],
                allowsMultipleSelection: true
            ) { result in
                selectedTab.mediaKind?.handleFileImportResult(result, in: viewModel)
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
                case .message:
                    Button("OK", role: .cancel) {}
                case .macH2644KDownscalePrompt:
                    if viewModel.videoEncodingSelectionState.videoEncoderOptions.contains(.h265GPU) {
                        Button("Use H.265(GPU)") {
                            viewModel.videoOptionsState.selectedVideoEncoder = .h265GPU
                            viewModel.normalizeVideoOptionDependencies()
                            ContentViewModel.MediaKind.video.startConversion(in: viewModel)
                        }
                    }
                    Button("Convert at 4K") {
                        viewModel.videoOptionsState.selectedResolution = .r3840x2160
                        ContentViewModel.MediaKind.video.startConversion(in: viewModel)
                    }
                    Button("Cancel", role: .cancel) {}
                }
            } message: { alert in
                switch alert {
                case let .message(_, _, message):
                    Text(message)
                case .macH2644KDownscalePrompt:
                    if viewModel.videoEncodingSelectionState.videoEncoderOptions.contains(.h265GPU) {
                        Text("H.264(GPU) hardware encoding does not support this video's original resolution. Switch to H.265(GPU) or convert at 4K (3840×2160)?")
                    } else {
                        Text("This device's hardware encoder does not support the original resolution. Convert at 4K (3840×2160) instead?")
                    }
                }
            }
    }

    private var activeBackdropPrimaryTint: Color {
        if selectedTab == .studio {
            return StudioWorkspaceView.studioPrimaryTint
        }
        return selectedTab.mediaKind?.liquidGlassTint ?? LiquidGlassBrandPalette.cobaltTop
    }

    private var activeBackdropSecondaryTint: Color {
        if selectedTab == .studio {
            return StudioWorkspaceView.studioSecondaryTint
        }
        return selectedTab.mediaKind?.secondaryGlassTint ?? LiquidGlassBrandPalette.tealTop
    }

    @ViewBuilder
    private var rootNavigationView: some View {
        NavigationSplitView {
            SidebarView(
                selectedTab: $selectedTab,
                statusByKind: sidebarStatusByKind,
                studioStatus: SidebarTabStatus(
                    fileCount: viewModel.studioModel.attachedURLs.count,
                    isConverting: viewModel.studioModel.isRunning
                )
            )
        } detail: {
            ZStack {
                LiquidGlassCanvasBackdrop(
                    primaryTint: activeBackdropPrimaryTint,
                    secondaryTint: activeBackdropSecondaryTint
                )
                .ignoresSafeArea()

                detailView(for: selectedTab)
            }
            .backgroundExtensionEffect()
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 880, minHeight: 620)
    }

    @ViewBuilder
    private func detailView(for tab: ConverterTab) -> some View {
        if let kind = tab.mediaKind {
            mediaDetailView(for: kind)
        } else if tab == .studio {
            StudioWorkspaceView(
                model: viewModel.studioModel,
                tabActivationToken: tabActivationToken
            )
        } else {
            AboutDetailView()
        }
    }

    private func dropTargetBinding(for kind: ContentViewModel.MediaKind) -> Binding<Bool> {
        Binding(
            get: {
                dropTargetedKinds.contains(kind)
            },
            set: { isTargeted in
                if isTargeted {
                    dropTargetedKinds.insert(kind)
                } else {
                    dropTargetedKinds.remove(kind)
                }
            }
        )
    }

    private func mediaDetailView(for kind: ContentViewModel.MediaKind) -> some View {
        let renderState = kind.converterRenderState(in: viewModel)

        return MediaConverterDetailView(
            kind: kind,
            renderState: renderState,
            tabActivationToken: tabActivationToken,
            isDropTargeted: dropTargetBinding(for: kind),
            draggedSelectedFileURL: $draggedSelectedFileURL,
            fileDropAreaHeight: fileDropAreaHeight,
            onDrop: { urls in
                kind.handleDroppedURLs(urls, in: viewModel)
            },
            onImport: {
                kind.requestFileImport(in: viewModel)
            },
            onReorder: { draggedURL, targetURL in
                kind.moveSelectedSource(from: draggedURL, to: targetURL, in: viewModel)
            },
            onRemove: { url in
                kind.removeSelectedSource(url, in: viewModel)
            },
            onClear: {
                kind.clearSelectedSource(in: viewModel)
            },
            onPrimaryAction: {
                if kind.isConverting(in: viewModel) {
                    kind.cancelConversion(in: viewModel)
                } else {
                    handleStartConversionClick(for: kind)
                }
            }
        ) {
            mediaFormSections(for: kind, screenState: renderState.screenState)
        }
    }

    private func routeIncomingMediaURLs(_ urls: [URL]) {
        guard !urls.isEmpty else { return }

        let expanded = OutputPathUtilities.expandImportedURLs(urls)
        let candidateURLs = expanded.files
        var videoURLs: [URL] = []
        var imageURLs: [URL] = []
        var audioURLs: [URL] = []
        var studioOnlyURLs: [URL] = []
        var unsupportedCount = 0

        for url in candidateURLs {
            if ContentViewModelSupport.isImageInputURL(url) {
                imageURLs.append(url)
            } else if ContentViewModelSupport.isVideoInputURL(url) {
                videoURLs.append(url)
            } else if ContentViewModelSupport.isAudioInputURL(url) {
                audioURLs.append(url)
            } else if url.pathExtension.lowercased() == "pdf"
                || StudioWorkspaceModel.isTextDocumentURL(url)
                || StudioWorkspaceModel.isZIPURL(url) {
                studioOnlyURLs.append(url)
            } else {
                unsupportedCount += 1
            }
        }

        // Route PDFs, text/subtitle/CSV/JSON documents, and ZIP archives directly to Studio on OS 27+.
        if ConverterTab.isStudioSupported && !studioOnlyURLs.isEmpty && !viewModel.studioModel.isRunning {
            viewModel.studioModel.addFiles(studioOnlyURLs)
            if videoURLs.isEmpty && imageURLs.isEmpty && audioURLs.isEmpty {
                selectedTab = .studio
                return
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
                    localized: "None of the selected files are supported for conversion."
                )
            )
        }
    }

    private func handleStartConversionClick(for kind: ContentViewModel.MediaKind) {
        guard !kind.isConversionBusy(in: viewModel), !kind.isCheckingPreflight(in: viewModel) else { return }
        let selectedFormat = viewModel.videoOptionsState.selectedOutputFormat
        let selectedEncoder = viewModel.videoOptionsState.selectedVideoEncoder
        let mayUseH264GPU = selectedEncoder == .h264GPU
            || (selectedEncoder == .auto
                && !VideoEncoderOption.h265GPU.isCompatible(with: selectedFormat)
                && VideoEncoderOption.h264GPU.isCompatible(with: selectedFormat))
        guard kind == .video,
              viewModel.videoOptionsState.selectedResolution == .original,
              mayUseH264GPU else {
            kind.startConversion(in: viewModel)
            return
        }

        let outputSettings = try? viewModel.buildVideoOutputSettings()
        let allowsAutoVideoStreamCopy = outputSettings?.allowsAutoVideoStreamCopy ?? false
        let resolvedMuxer = FFmpegArgumentBuilder.resolveMuxer(
            preferred: selectedFormat.preferredFFmpegMuxer,
            required: selectedFormat.ffmpegRequiredMuxers,
            availableMuxers: nil
        )
        let urls = kind.mediaStateSnapshot(in: viewModel).selectedSourceURLs
        let expectedSourceIDs = urls.map(viewModel.sourceIdentifier(for:))
        kind.runPreflightCheck(in: viewModel) {
            let needsPrompt = await detachedTaskValue(priority: .userInitiated) {
                await Self.anyVideoExceedsMacH264HardwareCeiling(
                    urls: urls,
                    allowsAutoVideoStreamCopy: allowsAutoVideoStreamCopy,
                    resolvedMuxer: resolvedMuxer
                )
            }
            guard !Task.isCancelled else { return }
            let currentSourceIDs = kind.mediaStateSnapshot(in: viewModel).selectedSourceURLs
                .map(viewModel.sourceIdentifier(for:))
            guard currentSourceIDs == expectedSourceIDs,
                  !currentSourceIDs.isEmpty,
                  viewModel.videoOptionsState.selectedResolution == .original,
                  viewModel.videoOptionsState.selectedVideoEncoder == selectedEncoder,
                  viewModel.videoOptionsState.selectedOutputFormat == selectedFormat else {
                return
            }
            if needsPrompt {
                viewModel.enqueueAlert(.macH2644KDownscalePrompt())
            } else {
                kind.startConversion(in: viewModel)
            }
        }
    }

    private nonisolated static func anyVideoExceedsMacH264HardwareCeiling(
        urls: [URL],
        allowsAutoVideoStreamCopy: Bool,
        resolvedMuxer: String?
    ) async -> Bool {
        guard !urls.isEmpty else { return false }
        let maxConcurrency = min(max(4, ProcessInfo.processInfo.activeProcessorCount), 8)
        let limit = min(maxConcurrency, urls.count)
        return await withTaskGroup(of: Bool.self, returning: Bool.self) { group in
            var nextIndex = 0
            while nextIndex < limit {
                let url = urls[nextIndex]
                nextIndex += 1
                group.addTask {
                    await videoExceedsMacH264HardwareCeiling(
                        for: url,
                        allowsAutoVideoStreamCopy: allowsAutoVideoStreamCopy,
                        resolvedMuxer: resolvedMuxer
                    )
                }
            }

            while let exceeded = await group.next() {
                if exceeded {
                    group.cancelAll()
                    return true
                }
                if Task.isCancelled {
                    group.cancelAll()
                    return false
                }
                if nextIndex < urls.count {
                    let url = urls[nextIndex]
                    nextIndex += 1
                    group.addTask {
                        await videoExceedsMacH264HardwareCeiling(
                            for: url,
                            allowsAutoVideoStreamCopy: allowsAutoVideoStreamCopy,
                            resolvedMuxer: resolvedMuxer
                        )
                    }
                }
            }
            return false
        }
    }

    private nonisolated static func videoExceedsMacH264HardwareCeiling(
        for url: URL,
        allowsAutoVideoStreamCopy: Bool,
        resolvedMuxer: String?
    ) async -> Bool {
        if Task.isCancelled { return false }
        guard let (width, height, fps, sourceVideoCodec) = await probeVideoDimensionsFPSAndCodec(for: url) else {
            return false
        }
        if allowsAutoVideoStreamCopy,
           FFmpegVideoEncodingSupport.canStreamCopyVideo(
               sourceCodec: sourceVideoCodec,
               toMuxer: resolvedMuxer
           ) {
            return false
        }
        let maxDimension = max(width, height)
        let minDimension = min(width, height)
        let exceeds4KDimensions = maxDimension > 3840 || minDimension > 2160
        let exceeds4K60FPS = maxDimension >= 3840 && fps > 60.5
        guard exceeds4KDimensions || exceeds4K60FPS else { return false }
        let evenWidth = max(2, (width / 2) * 2)
        let evenHeight = max(2, (height / 2) * 2)
        return !CloudAndStoragePreflight.supportsHardwareVideoEncoding(
            width: evenWidth,
            height: evenHeight,
            fps: fps,
            isHEVC: false,
            tenBit: false
        )
    }

    private nonisolated static func probeVideoDimensionsFPSAndCodec(
        for url: URL
    ) async -> (Int, Int, Double, String?)? {
        await SecurityScopedResourceAccess.withAccess(to: url) {
            let metadata = await FileRowMetadataLoader.loadSourceMetadata(for: url)
            let fallbackFPS: Double
            if let nominalFPS = metadata.nominalFrameRate, nominalFPS.isFinite, nominalFPS > 1 {
                fallbackFPS = min(nominalFPS, 1_000.0)
            } else {
                fallbackFPS = 30.0
            }
            if let width = metadata.pixelWidth, let height = metadata.pixelHeight, width > 0, height > 0 {
                return (width, height, fallbackFPS, metadata.videoCodec)
            }

            let asset = AVURLAsset(url: url)
            if let track = try? await asset.loadTracks(withMediaType: .video).first,
               let (naturalSize, preferredTransform, nominalFrameRate) = try? await track.load(
                   .naturalSize,
                   .preferredTransform,
                   .nominalFrameRate
               ) {
                let transformed = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform)
                let rawW = abs(transformed.width)
                let rawH = abs(transformed.height)
                guard rawW.isFinite, rawH.isFinite, rawW > 0, rawH > 0, rawW <= 65_536, rawH <= 65_536 else {
                    return nil
                }
                let width = Int(rawW.rounded())
                let height = Int(rawH.rounded())
                let nominalFPS = Double(nominalFrameRate)
                let fps = (nominalFPS.isFinite && nominalFPS > 1) ? min(nominalFPS, 1_000.0) : 30.0
                if width > 0, height > 0 {
                    return (width, height, fps, metadata.videoCodec)
                }
            }

            guard let dimsText = metadata.dimensionsText else { return nil }
            let parts = dimsText.split(separator: "×").compactMap { Int($0) }
            guard parts.count == 2, parts[0] > 0, parts[1] > 0 else { return nil }
            return (parts[0], parts[1], fallbackFPS, metadata.videoCodec)
        }
    }

    @ViewBuilder
    private func mediaFormSections(
        for kind: ContentViewModel.MediaKind,
        screenState: ContentViewModel.ConverterScreenState
    ) -> some View {
        MediaSettingsFormContent(
            kind: kind,
            isConverting: screenState.isConverting,
            viewModel: viewModel
        )
    }
}

#Preview {
    ContentView()
}
