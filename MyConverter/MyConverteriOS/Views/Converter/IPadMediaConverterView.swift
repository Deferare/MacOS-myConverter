#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers

struct IPadMediaConverterView: View {
    let kind: ContentViewModel.MediaKind
    let viewModel: ContentViewModel

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isDropTargeted = false
    @State private var draggedSelectedFileURL: URL?
    @State private var availableWidth: CGFloat = 0
    @State private var emptyCardHoverLocation: CGPoint?
    @State private var emptyCardSize: CGSize = .zero

    private var renderState: ContentViewModel.ConverterRenderState {
        kind.converterRenderState(in: viewModel)
    }

    private var layoutClass: IOSLayoutClass {
        IOSLayoutClass.resolve(
            hasCompactWidth: horizontalSizeClass == .compact,
            availableWidth: availableWidth > 0 ? availableWidth : (horizontalSizeClass == .compact ? 390 : 820)
        )
    }

    private var isCompactLayout: Bool {
        layoutClass == .compact
    }

    private var usesTwoColumnLayout: Bool {
        !isCompactLayout && availableWidth >= 940 && !renderState.selectedFileListState.selectedURLs.isEmpty
    }

    private var settingMetrics: ConverterSettingMetrics {
        if isCompactLayout {
            return .phone
        }
        if usesTwoColumnLayout {
            return .inspector
        }
        return .compact
    }

    private var contentHorizontalPadding: CGFloat {
        isCompactLayout ? 16 : 22
    }

    private var panelCornerRadius: CGFloat {
        isCompactLayout ? IPadMediaConverterStyle.compactPanelCornerRadius : IPadMediaConverterStyle.panelCornerRadius
    }

    private var panelPadding: CGFloat {
        isCompactLayout ? IPadMediaConverterStyle.compactPanelPadding : IPadMediaConverterStyle.panelPadding
    }

    private var isEmptyCardHovered: Bool {
        emptyCardHoverLocation != nil
    }

    private var emptyCardPointerOffset: CGSize {
        guard !reduceMotion, let loc = emptyCardHoverLocation, emptyCardSize.width > 0, emptyCardSize.height > 0 else {
            return .zero
        }
        let dx = ((loc.x / emptyCardSize.width) - 0.5) * 10
        let dy = ((loc.y / emptyCardSize.height) - 0.5) * 8
        return CGSize(width: dx, height: dy)
    }

    private var supportedFormatsSummary: String {
        kind.supportedFormatBadges.joined(separator: " · ")
    }

    var body: some View {
        ScrollView {
            Group {
                if renderState.selectedFileListState.selectedURLs.isEmpty {
                    VStack(spacing: 16) {
                        emptyInputSection
                        emptySettingsSection
                    }
                    .frame(maxWidth: 840)
                } else if usesTwoColumnLayout {
                    HStack(alignment: .top, spacing: 18) {
                        filesSection
                            .frame(maxWidth: .infinity, alignment: .top)

                        settingsSection
                            .frame(width: 388)
                    }
                    .frame(maxWidth: 1220)
                } else {
                    VStack(spacing: 16) {
                        filesSection
                        settingsSection
                    }
                    .frame(maxWidth: 860)
                }
            }
            .padding(.horizontal, contentHorizontalPadding)
            .padding(.top, isCompactLayout ? 8 : 12)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity)
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { newWidth in
            if abs(newWidth - availableWidth) > 1 {
                availableWidth = newWidth
            }
        }
        .background {
            IPadMediaConverterBackground(kind: kind)
                .equatable()
        }
        .backgroundExtensionEffect()
        .navigationTitle(kind.converterTitle)
        .toolbar {
            IPadMediaConverterToolbarContent(
                screenState: renderState.screenState,
                selectedURLs: renderState.selectedFileListState.selectedURLs,
                actionTint: kind.liquidGlassTint,
                onClear: {
                    withAnimation(.easeOut(duration: 0.22)) {
                        kind.clearSelectedSource(in: viewModel)
                    }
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
                    }
                    .accessibilityLabel(Text("Add Files"))
                    .accessibilityHint(Text("Choose media files to import."))
                }
            )
        }
        .tint(kind.liquidGlassTint)
    }

    private func handleStartConversionTap() {
        guard !kind.isConversionBusy(in: viewModel), !kind.isCheckingPreflight(in: viewModel) else { return }
        guard kind == .video,
              viewModel.videoOptionsState.selectedResolution == .original,
              let outputSettings = try? viewModel.buildVideoOutputSettings() else {
            viewModel.videoBatchExceeds4KOnOriginal = false
            kind.startConversion(in: viewModel)
            return
        }

        let urls = renderState.selectedFileListState.selectedURLs
        let expectedSourceIDs = urls.map(viewModel.sourceIdentifier(for:))
        kind.runPreflightCheck(in: viewModel) {
            let hasOversizedVideo = await VideoConversionEngine.anyVideoExceeds4K(urls: urls)
            let requires4KDownscale = hasOversizedVideo
                ? await VideoConversionEngine.anyVideoRequires4KDownscaleForIOSHardwareEncoder(
                    urls: urls,
                    outputSettings: outputSettings
                )
                : false
            guard !Task.isCancelled else { return }
            let currentSourceIDs = kind.mediaStateSnapshot(in: viewModel).selectedSourceURLs
                .map(viewModel.sourceIdentifier(for:))
            guard currentSourceIDs == expectedSourceIDs,
                  !currentSourceIDs.isEmpty,
                  viewModel.videoOptionsState.selectedResolution == .original else {
                return
            }
            if requires4KDownscale {
                viewModel.videoBatchExceeds4KOnOriginal = false
                viewModel.enqueueAlert(.ios4KDownscalePrompt())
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

        return LiquidGlassSurfaceCard(
            tint: kind.liquidGlassTint,
            secondaryTint: kind.secondaryGlassTint,
            cornerRadius: panelCornerRadius,
            contentPadding: 0,
            isDropTargeted: isDropTargeted,
            isHovered: isEmptyCardHovered
        ) {
            ZStack {
                if let loc = emptyCardHoverLocation, !reduceMotion {
                    RadialGradient(
                        colors: [
                            kind.liquidGlassTint.opacity(colorScheme == .dark ? 0.14 : 0.085),
                            kind.secondaryGlassTint.opacity(colorScheme == .dark ? 0.06 : 0.035),
                            .clear
                        ],
                        center: UnitPoint(
                            x: emptyCardSize.width > 0 ? loc.x / emptyCardSize.width : 0.5,
                            y: emptyCardSize.height > 0 ? loc.y / emptyCardSize.height : 0.5
                        ),
                        startRadius: 12,
                        endRadius: 240
                    )
                    .allowsHitTesting(false)
                }

                VStack(spacing: isCompactLayout ? 18 : 20) {
                    importSourceControl {
                        IPadImportTriggerCircle(
                            kind: kind,
                            isDropTargeted: isDropTargeted,
                            isHovered: isEmptyCardHovered,
                            scale: isCompactLayout ? 0.94 : 1.04
                        )
                        .offset(emptyCardPointerOffset)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Add Files"))
                    .accessibilityHint(Text("Choose media files to import."))

                    VStack(spacing: 6) {
                        Text(titleKey)
                            .font((isCompactLayout ? Font.headline : Font.title3).weight(.semibold))
                            .foregroundStyle(.primary)

                        Text(subtitleKey)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.horizontal, 12)

                    Text(supportedFormatsSummary)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.tertiary)
                        .tracking(0.3)
                        .padding(.top, 2)
                }
                .padding(.horizontal, isCompactLayout ? 20 : 28)
                .padding(.vertical, isCompactLayout ? 32 : 36)
                .frame(maxWidth: .infinity)
                .frame(minHeight: isCompactLayout ? 308 : 372)
            }
            .onGeometryChange(for: CGSize.self) { proxy in
                proxy.size
            } action: { newSize in
                emptyCardSize = newSize
            }
        }
        .onContinuousHover(coordinateSpace: .local) { phase in
            switch phase {
            case let .active(location):
                emptyCardHoverLocation = location
            case .ended:
                withAnimation(.easeOut(duration: 0.25)) {
                    emptyCardHoverLocation = nil
                }
            }
        }
        .dropDestination(for: IPadPhotoLibraryImporter.ImportedMediaFile.self) { items, _ in
            handleDroppedItems(items)
        } isTargeted: { targeted in
            guard draggedSelectedFileURL == nil else {
                isDropTargeted = false
                return
            }
            isDropTargeted = targeted
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.76), value: isDropTargeted)
        .animation(.easeOut(duration: 0.16), value: isEmptyCardHovered)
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
        LiquidGlassSurfaceCard(
            tint: kind.liquidGlassTint,
            secondaryTint: kind.secondaryGlassTint,
            cornerRadius: panelCornerRadius,
            contentPadding: panelPadding,
            isDropTargeted: isDropTargeted
        ) {
            VStack(alignment: .leading, spacing: 14) {
                ConverterFlowHeader(
                    kind: kind,
                    screenState: renderState.screenState,
                    inputHeaderState: renderState.inputHeaderState
                )
                .equatable()

                LiquidGlassHairlineDivider()

                IPadFileSelectionList(
                    kind: kind,
                    state: renderState.selectedFileListState,
                    draggedSelectedFileURL: $draggedSelectedFileURL,
                    thumbnailProvider: viewModel.services.thumbnailProvider,
                    onReorder: { draggedURL, targetURL in
                        kind.moveSelectedSource(from: draggedURL, to: targetURL, in: viewModel)
                    },
                    onRemove: { url in
                        kind.removeSelectedSource(url, in: viewModel)
                    }
                )
            }
        }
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
        IPadEmptySettingsPanel(
            kind: kind,
            settingMetrics: settingMetrics,
            isCompact: isCompactLayout
        )
    }

    private var settingsSection: some View {
        LiquidGlassSurfaceCard(
            tint: kind.liquidGlassTint,
            secondaryTint: kind.secondaryGlassTint,
            cornerRadius: panelCornerRadius,
            contentPadding: panelPadding
        ) {
            MediaSettingsFormContent(
                kind: kind,
                isConverting: renderState.screenState.isConverting,
                viewModel: viewModel
            )
        }
        .converterSettingMetrics(settingMetrics)
    }
}
#endif
