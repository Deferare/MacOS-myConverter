//
//  ContentView.swift
//  MyConverter
//
//  Created by JiHoon K on 2/14/26.
//

import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @State private var viewModel = ContentViewModel()
    @State private var selectedTab: ConverterTab = .video
    @State private var dropTargetedKinds: Set<ContentViewModel.MediaKind> = []
    @State private var draggedSelectedFileURL: URL?

    private var fileDropAreaHeight: CGFloat {
        468
    }

    var body: some View {
        rootNavigationView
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
            viewModel.conversionResultAlert?.title ?? "",
            isPresented: Binding(
                get: { viewModel.conversionResultAlert != nil },
                set: { if !$0 { viewModel.conversionResultAlert = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.conversionResultAlert?.message ?? "")
        }
    }

    @ViewBuilder
    private var rootNavigationView: some View {
        NavigationSplitView {
            SidebarView(selectedTab: $selectedTab)
        } detail: {
            detailView(for: selectedTab)
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 880, minHeight: 620)
    }


    @ViewBuilder
    private func detailView(for tab: ConverterTab) -> some View {
        if let kind = tab.mediaKind {
            mediaDetailView(for: kind)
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
        .alert(
            Text("Not Enough Storage Space"),
            isPresented: Binding(
                get: { viewModel.lowDiskSpaceAlertMessage != nil },
                set: { if !$0 { viewModel.lowDiskSpaceAlertMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.lowDiskSpaceAlertMessage ?? "")
        }
        .alert(
            Text("Original Resolution Unsupported"),
            isPresented: Binding(
                get: { viewModel.shouldPromptMacH2644KDownscale },
                set: { viewModel.shouldPromptMacH2644KDownscale = $0 }
            )
        ) {
            Button("Use H.265(GPU)") {
                viewModel.videoOptionsState.selectedVideoEncoder = .h265GPU
                ContentViewModel.MediaKind.video.startConversion(in: viewModel)
            }
            Button("Convert at 4K") {
                viewModel.videoOptionsState.selectedResolution = .r3840x2160
                ContentViewModel.MediaKind.video.startConversion(in: viewModel)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("H.264(GPU) hardware encoding does not support this video's original resolution. Switch to H.265(GPU) or convert at 4K (3840×2160)?")
        }
    }

    private func handleStartConversionClick(for kind: ContentViewModel.MediaKind) {
        guard kind == .video,
              viewModel.videoOptionsState.selectedResolution == .original,
              viewModel.videoOptionsState.selectedVideoEncoder == .h264GPU else {
            kind.startConversion(in: viewModel)
            return
        }

        let urls = kind.mediaStateSnapshot(in: viewModel).selectedSourceURLs
        Task { @MainActor in
            let needsPrompt = await Task.detached(priority: .userInitiated) {
                await Self.anyVideoExceedsMacH264HardwareCeiling(urls: urls)
            }.value
            if needsPrompt {
                viewModel.shouldPromptMacH2644KDownscale = true
            } else {
                kind.startConversion(in: viewModel)
            }
        }
    }

    private nonisolated static func anyVideoExceedsMacH264HardwareCeiling(urls: [URL]) async -> Bool {
        for url in urls {
            let metadata = await FileRowMetadataLoader.loadSourceMetadata(for: url)
            guard let dimsText = metadata.dimensionsText else { continue }
            let parts = dimsText.split(separator: "×").compactMap { Int($0) }
            guard parts.count == 2 else { continue }
            let width = parts[0]
            let height = parts[1]
            guard max(width, height) > 3840 || min(width, height) > 2160 else { continue }
            if !CloudAndStoragePreflight.supportsHardwareVideoEncoding(
                width: width,
                height: height,
                fps: 30,
                isHEVC: false,
                tenBit: false
            ) {
                return true
            }
        }
        return false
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
