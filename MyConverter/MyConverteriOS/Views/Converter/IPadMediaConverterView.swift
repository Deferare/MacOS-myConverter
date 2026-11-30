#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers

struct IPadMediaConverterView: View {
    let kind: ContentViewModel.MediaKind
    let viewModel: ContentViewModel
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.colorScheme) private var colorScheme
    @State private var isDropTargeted = false
    @State private var draggedSelectedFileURL: URL?

    private var panelBorderColor: Color {
        (colorScheme == .dark ? Color.white : Color.primary)
            .opacity(colorScheme == .dark ? 0.10 : 0.12)
    }

    private var renderState: ContentViewModel.ConverterRenderState {
        kind.converterRenderState(in: viewModel)
    }

    private var toolbarUtilityTint: Color {
        Color(uiColor: .label)
    }

    private var settingMetrics: ConverterSettingMetrics {
        if horizontalSizeClass == .compact {
            return .phone
        }

        return .compact
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                if renderState.selectedFileListState.selectedURLs.isEmpty {
                    emptyInputSection
                    emptySettingsSection
                } else {
                    filesSection
                    settingsSection
                }
            }
            .padding(20)
            .frame(maxWidth: 1100)
            .frame(maxWidth: .infinity)
        }
        .background(IPadMediaConverterBackground(tint: kind.liquidGlassTint).ignoresSafeArea())
        .navigationTitle(kind.converterTitle)
        .toolbar {
            IPadMediaConverterToolbarContent(
                screenState: renderState.screenState,
                selectedURLs: renderState.selectedFileListState.selectedURLs,
                utilityTint: toolbarUtilityTint,
                actionTint: kind.liquidGlassTint,
                onClear: {
                    kind.clearSelectedSource(in: viewModel)
                },
                onPrimaryAction: {
                    if kind.isConverting(in: viewModel) {
                        kind.cancelConversion(in: viewModel)
                    } else {
                        handleStartConversionTap()
                    }
                },
                importControl: {
                    importSourceControl {
                        Label("Add Files", systemImage: "plus")
                            .labelStyle(.iconOnly)
                            .foregroundStyle(toolbarUtilityTint)
                    }
                    .accessibilityLabel(Text("Add Files"))
                    .accessibilityHint(Text("Choose media files to import."))
                }
            )
        }
        .tint(kind.liquidGlassTint)
        .alert(
            Text("Original Resolution Unsupported"),
            isPresented: Binding(
                get: { viewModel.shouldPrompt4KDownscale },
                set: { viewModel.shouldPrompt4KDownscale = $0 }
            )
        ) {
            Button("Confirm") {
                viewModel.videoBatchExceeds4KOnOriginal = false
                viewModel.videoOptionsState.selectedResolution = .r3840x2160
                kind.startConversion(in: viewModel)
            }
            Button("Cancel", role: .cancel) {
                viewModel.videoBatchExceeds4KOnOriginal = false
            }
        } message: {
            Text("This device's hardware encoder does not support the original resolution. Convert at 4K (3840×2160) instead?")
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
            Text("Conversion Paused by System"),
            isPresented: Binding(
                get: { viewModel.shouldShowBackgroundExpirationAlert },
                set: { viewModel.shouldShowBackgroundExpirationAlert = $0 }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("iOS ended the background task due to system time limits. Tap Start to resume remaining files.")
        }
    }

    private func handleStartConversionTap() {
        guard kind == .video,
              viewModel.videoOptionsState.selectedResolution == .original,
              let outputSettings = try? viewModel.buildVideoOutputSettings() else {
            viewModel.videoBatchExceeds4KOnOriginal = false
            kind.startConversion(in: viewModel)
            return
        }

        let urls = renderState.selectedFileListState.selectedURLs
        Task { @MainActor in
            let hasOversizedVideo = await VideoConversionEngine.anyVideoExceeds4K(urls: urls)
            let requires4KDownscale = hasOversizedVideo
                ? await VideoConversionEngine.anyVideoRequires4KDownscaleForIOSHardwareEncoder(
                    urls: urls,
                    outputSettings: outputSettings
                )
                : false
            if requires4KDownscale {
                viewModel.videoBatchExceeds4KOnOriginal = false
                viewModel.shouldPrompt4KDownscale = true
            } else {
                viewModel.videoBatchExceeds4KOnOriginal = hasOversizedVideo
                kind.startConversion(in: viewModel)
            }
        }
    }

    private var emptyInputSection: some View {
        let titleKey: LocalizedStringKey = isDropTargeted ? "Drop to Import" : "Drop Files Here"
        let subtitleKey: LocalizedStringKey = isDropTargeted
            ? "Release to add the files to this queue."
            : "Drop files here or tap the button above to browse."

        return VStack(spacing: 18) {
            importSourceControl {
                IPadImportTriggerCircle(
                    tint: kind.liquidGlassTint,
                    isDropTargeted: isDropTargeted
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Add Files"))
            .accessibilityHint(Text("Choose media files to import."))

            VStack(spacing: 8) {
                Text(titleKey)
                    .font(.system(size: 23, weight: .bold, design: .rounded))

                Text(subtitleKey)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: 430)
        .padding(IPadMediaConverterStyle.panelPadding)
        .background(IPadMediaConverterPanelBackground(tint: kind.liquidGlassTint))
        .overlay(
            RoundedRectangle(cornerRadius: IPadMediaConverterStyle.panelCornerRadius, style: .continuous)
                .stroke(isDropTargeted ? kind.liquidGlassTint.opacity(0.45) : panelBorderColor, lineWidth: isDropTargeted ? 2 : 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: IPadMediaConverterStyle.panelCornerRadius, style: .continuous))
        .dropDestination(for: IPadPhotoLibraryImporter.ImportedMediaFile.self) { items, _ in
            handleDroppedItems(items)
        } isTargeted: { targeted in
            guard draggedSelectedFileURL == nil else {
                isDropTargeted = false
                return
            }
            isDropTargeted = targeted
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.78), value: isDropTargeted)
    }

    private func importSourceControl<Label: View>(
        @ViewBuilder label: () -> Label
    ) -> some View {
        IPadImportSourceControl(
            sources: kind.availableImportSources,
            defaultSource: kind.defaultImportSource,
            startImport: { source in
                kind.startImport(from: source, in: viewModel)
            },
            label: label
        )
    }

    private var filesSection: some View {
        IPadFileSelectionList(
            kind: kind,
            state: renderState.selectedFileListState,
            inputHeaderState: renderState.inputHeaderState,
            isDropTargeted: isDropTargeted,
            draggedSelectedFileURL: $draggedSelectedFileURL,
            thumbnailProvider: viewModel.services.thumbnailProvider,
            onReorder: { draggedURL, targetURL in
                kind.moveSelectedSource(from: draggedURL, to: targetURL, in: viewModel)
            },
            onRemove: { url in
                kind.removeSelectedSource(url, in: viewModel)
            }
        )
        .padding(IPadMediaConverterStyle.panelPadding)
        .background(IPadMediaConverterPanelBackground(tint: kind.liquidGlassTint))
        .overlay(
            RoundedRectangle(cornerRadius: IPadMediaConverterStyle.panelCornerRadius, style: .continuous)
                .stroke(isDropTargeted ? kind.liquidGlassTint.opacity(0.45) : panelBorderColor, lineWidth: isDropTargeted ? 2 : 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: IPadMediaConverterStyle.panelCornerRadius, style: .continuous))
        .dropDestination(for: IPadPhotoLibraryImporter.ImportedMediaFile.self) { items, _ in
            handleDroppedItems(items)
        } isTargeted: { targeted in
            guard draggedSelectedFileURL == nil else {
                isDropTargeted = false
                return
            }
            isDropTargeted = targeted
        }
    }

    private func handleDroppedItems(_ items: [IPadPhotoLibraryImporter.ImportedMediaFile]) -> Bool {
        let urls = items.map(\.url)
        guard !renderState.screenState.isConverting, draggedSelectedFileURL == nil else {
            cleanupUnretainedManagedImports(from: urls)
            return false
        }

        let handled = kind.handleDroppedURLs(urls, in: viewModel)
        cleanupUnretainedManagedImports(from: urls)
        return handled
    }

    private func cleanupUnretainedManagedImports(from urls: [URL]) {
        let retainedPaths = Set(
            kind.mediaStateSnapshot(in: viewModel).selectedSourceURLs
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

    private var emptySettingsSection: some View {
        IPadEmptySettingsPanel(settingMetrics: settingMetrics)
    }

    private var settingsSection: some View {
        VStack(alignment: .leading, spacing: IPadMediaConverterStyle.settingsSectionSpacing) {
            Text("Conversion Settings")
                .font(IPadMediaConverterStyle.sectionTitleFont)

            VStack(spacing: 0) {
                MediaSettingsFormContent(
                    kind: kind,
                    isConverting: renderState.screenState.isConverting,
                    viewModel: viewModel
                )
            }
        }
        .padding(IPadMediaConverterStyle.panelPadding)
        .background(IPadMediaConverterPanelBackground(tint: kind.liquidGlassTint))
        .overlay(
            RoundedRectangle(cornerRadius: IPadMediaConverterStyle.panelCornerRadius, style: .continuous)
                .stroke(panelBorderColor, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: IPadMediaConverterStyle.panelCornerRadius, style: .continuous))
        .converterSettingMetrics(settingMetrics)
    }
}
#endif
