#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers

struct IPadMediaConverterView: View {
    let kind: ContentViewModel.MediaKind
    let viewModel: ContentViewModel
    var tabActivationToken: Int = 0

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isDropTargeted = false
    @State private var draggedSelectedFileURL: URL?
    @State private var containerSize: CGSize = .zero

    private var renderState: ContentViewModel.ConverterRenderState {
        kind.converterRenderState(in: viewModel)
    }

    private var layoutClass: IOSLayoutClass {
        IOSLayoutClass.resolve(
            hasCompactWidth: horizontalSizeClass == .compact,
            availableWidth: containerSize.width > 0 ? containerSize.width : (horizontalSizeClass == .compact ? 390 : 820)
        )
    }

    private var isCompactLayout: Bool {
        layoutClass == .compact
    }

    private var usesTwoColumnLayout: Bool {
        !isCompactLayout && containerSize.width >= 940 && !renderState.selectedFileListState.selectedURLs.isEmpty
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

    private var supportedFormatsSummary: String {
        kind.supportedFormatBadges.joined(separator: " · ")
    }

    var body: some View {
        ScrollView {
            Group {
                if renderState.selectedFileListState.selectedURLs.isEmpty {
                    // Pure, centered empty Morphing Lens drop stage
                    VStack {
                        emptyInputSection
                            .frame(maxWidth: isCompactLayout ? .infinity : 660)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(
                        minHeight: max(isCompactLayout ? 360 : 420, containerSize.height - (isCompactLayout ? 72 : 84)),
                        alignment: .center
                    )
                    .transition(.opacity.combined(with: .scale(scale: 0.985)))
                } else if usesTwoColumnLayout {
                    HStack(alignment: .top, spacing: 18) {
                        filesSection
                            .frame(maxWidth: .infinity, alignment: .top)

                        settingsSection
                            .frame(width: 376)
                    }
                    .frame(maxWidth: 1200)
                    .transition(.opacity.combined(with: .scale(scale: 0.985)))
                } else {
                    VStack(spacing: 16) {
                        filesSection
                        settingsSection
                    }
                    .frame(maxWidth: 840)
                    .transition(.opacity.combined(with: .scale(scale: 0.985)))
                }
            }
            .padding(.horizontal, contentHorizontalPadding)
            .padding(.top, isCompactLayout ? 8 : 12)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity)
            .animation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.84), value: renderState.selectedFileListState.selectedURLs.isEmpty)
            .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.84), value: usesTwoColumnLayout)
        }
        .onGeometryChange(for: CGSize.self) { proxy in
            proxy.size
        } action: { newSize in
            if abs(newSize.width - containerSize.width) > 1 || abs(newSize.height - containerSize.height) > 1 {
                containerSize = newSize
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
        let selectedFormat = viewModel.videoOptionsState.selectedOutputFormat
        let selectedEncoder = viewModel.videoOptionsState.selectedVideoEncoder
        guard kind == .video,
              !selectedFormat.usesGIFPalettePipeline,
              viewModel.videoOptionsState.selectedResolution == .original,
              let outputSettings = try? viewModel.buildVideoOutputSettings() else {
            viewModel.videoBatchExceeds4KOnOriginal = false
            kind.startConversion(in: viewModel)
            return
        }

        let urls = renderState.selectedFileListState.selectedURLs
        let expectedSourceIDs = urls.map(viewModel.sourceIdentifier(for:))
        kind.runPreflightCheck(in: viewModel) {
            let (hasOversizedVideo, requires4KDownscale) = await detachedTaskValue(priority: .userInitiated) {
                await VideoConversionEngine.inspectIOSOversizedVideoPreflight(
                    urls: urls,
                    outputSettings: outputSettings
                )
            }
            guard !Task.isCancelled else { return }
            let currentSourceIDs = kind.mediaStateSnapshot(in: viewModel).selectedSourceURLs
                .map(viewModel.sourceIdentifier(for:))
            guard currentSourceIDs == expectedSourceIDs,
                  !currentSourceIDs.isEmpty,
                  viewModel.videoOptionsState.selectedResolution == .original,
                  viewModel.videoOptionsState.selectedOutputFormat == selectedFormat,
                  viewModel.videoOptionsState.selectedVideoEncoder == selectedEncoder else {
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
        IPadEmptyInputCardView(
            kind: kind,
            tabActivationToken: tabActivationToken,
            isCompactLayout: isCompactLayout,
            isDropTargeted: isDropTargeted,
            supportedFormatsSummary: supportedFormatsSummary,
            onStartImport: { source in
                kind.startImport(from: source, in: viewModel)
            }
        )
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
            contentPadding: 0,
            isDropTargeted: isDropTargeted
        ) {
            VStack(alignment: .leading, spacing: 0) {
                ConverterFlowHeader(
                    kind: kind,
                    screenState: renderState.screenState,
                    inputHeaderState: renderState.inputHeaderState
                )
                .equatable()
                .frame(minHeight: 22)
                .padding(.horizontal, panelPadding)
                .padding(.vertical, 15)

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
                .padding(.vertical, 6)
            }
        }
        .scaleEffect(reduceMotion ? 1.0 : (isDropTargeted ? 1.008 : 1.0))
        .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.78), value: isDropTargeted)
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
        guard draggedSelectedFileURL == nil else {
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

    private var settingsSection: some View {
        LiquidGlassSurfaceCard(
            tint: kind.liquidGlassTint,
            secondaryTint: kind.secondaryGlassTint,
            cornerRadius: panelCornerRadius,
            contentPadding: 0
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

/// Isolates continuous pointer/Pencil hover updates so 120Hz hover motion on iPad
/// never invalidates the parent `IPadMediaConverterView`, toolbar, or scroll container.
private struct IPadEmptyInputCardView: View {
    let kind: ContentViewModel.MediaKind
    let tabActivationToken: Int
    let isCompactLayout: Bool
    let isDropTargeted: Bool
    let supportedFormatsSummary: String
    let onStartImport: (ContentViewModel.ImportSource) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoverLocation: CGPoint?
    @State private var cardSize: CGSize = .zero

    private var isHovered: Bool {
        hoverLocation != nil
    }

    private var hoverUnitPoint: UnitPoint? {
        guard !reduceMotion, let loc = hoverLocation, cardSize.width > 0, cardSize.height > 0 else {
            return nil
        }
        return UnitPoint(
            x: min(max(loc.x / cardSize.width, 0), 1),
            y: min(max(loc.y / cardSize.height, 0), 1)
        )
    }

    private var pointerParallax: CGSize {
        guard !reduceMotion, let unit = hoverUnitPoint else {
            return .zero
        }
        return CGSize(
            width: (unit.x - 0.5) * 18,
            height: (unit.y - 0.5) * 12
        )
    }

    var body: some View {
        let titleKey: LocalizedStringKey = isDropTargeted ? "Drop to Import" : "Drop Files Here"
        let subtitleKey: LocalizedStringKey = isDropTargeted
            ? "Release to add the files to this queue."
            : "Drop files here or tap the button above to browse."

        LiquidGlassSurfaceCard(
            tint: kind.liquidGlassTint,
            secondaryTint: kind.secondaryGlassTint,
            cornerRadius: isCompactLayout ? 26 : 28,
            contentPadding: 0,
            isDropTargeted: isDropTargeted,
            isHovered: isHovered,
            hoverUnitPoint: hoverUnitPoint,
            tracksPointerCatchlight: false
        ) {
            VStack(spacing: isCompactLayout ? 20 : 22) {
                IPadImportSourceControl(
                    sources: kind.availableImportSources,
                    defaultSource: kind.defaultImportSource,
                    startImport: onStartImport
                ) {
                    IPadImportTriggerCircle(
                        kind: kind,
                        tabActivationToken: tabActivationToken,
                        isDropTargeted: isDropTargeted,
                        isHovered: isHovered,
                        pointerParallax: pointerParallax,
                        scale: isCompactLayout ? 0.98 : 1.08
                    )
                }
                .buttonStyle(.plain)
                .hoverEffectDisabled()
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
                    .tracking(0.35)
                    .padding(.top, 4)
            }
            .padding(.horizontal, isCompactLayout ? 24 : 36)
            .padding(.vertical, isCompactLayout ? 36 : 44)
            .frame(maxWidth: .infinity)
            .frame(height: isCompactLayout ? 344 : 400)
            .overlay {
                if let unit = hoverUnitPoint {
                    RadialGradient(
                        colors: [
                            kind.liquidGlassTint.opacity(colorScheme == .dark ? 0.16 : 0.09),
                            kind.secondaryGlassTint.opacity(colorScheme == .dark ? 0.065 : 0.035),
                            .clear
                        ],
                        center: unit,
                        startRadius: 10,
                        endRadius: 260
                    )
                    .allowsHitTesting(false)
                }
            }
        }
        .scaleEffect(reduceMotion ? 1.0 : (isDropTargeted ? 1.016 : (isHovered ? 1.01 : 1.0)))
        .onGeometryChange(for: CGSize.self) { proxy in
            proxy.size
        } action: { newSize in
            if abs(newSize.width - cardSize.width) > 1 || abs(newSize.height - cardSize.height) > 1 {
                cardSize = newSize
            }
        }
        .onContinuousHover(coordinateSpace: .local) { phase in
            switch phase {
            case let .active(location):
                hoverLocation = location
            case .ended:
                withAnimation(.spring(response: 0.36, dampingFraction: 0.78)) {
                    hoverLocation = nil
                }
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.76), value: isDropTargeted)
        .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.78), value: isHovered)
    }
}
#endif
