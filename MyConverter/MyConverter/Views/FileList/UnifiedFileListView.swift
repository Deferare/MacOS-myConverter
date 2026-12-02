import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct UnifiedFileListView: View {
    let kind: ContentViewModel.MediaKind
    let screenState: ContentViewModel.ConverterScreenState
    let inputHeaderState: ContentViewModel.ConverterInputHeaderState
    let state: ContentViewModel.SelectedFileListState
    let dropPlaceholder: LocalizedStringKey
    let fileDropAreaHeight: CGFloat
    let usesExpandedListHeight: Bool
    let isDropTargeted: Bool
    @Binding var draggedSelectedFileURL: URL?
    let onImport: () -> Void
    let onReorder: (_ draggedURL: URL, _ targetURL: URL) -> Void
    let onRemove: (_ url: URL) -> Void

    var body: some View {
        Group {
            if state.selectedURLs.isEmpty {
                DropFileView(
                    kind: kind,
                    isDropTargeted: isDropTargeted,
                    placeholder: dropPlaceholder,
                    fileDropAreaHeight: fileDropAreaHeight,
                    action: onImport
                )
                .transition(.opacity.combined(with: .scale(scale: 0.985)))
            } else {
                populatedListView
                    .transition(.opacity.combined(with: .scale(scale: 0.985)))
            }
        }
    }

    // MARK: - Populated List

    private var populatedListView: some View {
        let rowDescriptors = makeRowDescriptors()
        let availableURLPaths = Set(rowDescriptors.map { $0.url.path(percentEncoded: false) })
        let maxListHeight: CGFloat = usesExpandedListHeight ? 660 : fileDropAreaHeight
        let layout = UnifiedFileListLayout(
            fileDropAreaHeight: maxListHeight,
            rowDescriptors: rowDescriptors
        )

        return LiquidGlassSurfaceCard(
            tint: kind.liquidGlassTint,
            secondaryTint: kind.secondaryGlassTint,
            cornerRadius: 24,
            contentPadding: 0,
            isDropTargeted: isDropTargeted
        ) {
            VStack(alignment: .leading, spacing: 0) {
                ConverterFlowHeader(
                    kind: kind,
                    screenState: screenState,
                    inputHeaderState: inputHeaderState
                )
                .equatable()
                .frame(minHeight: 22)
                .padding(.horizontal, UnifiedFileRowStyle.Metrics.rowHorizontalPadding)
                .padding(.vertical, 15)

                LiquidGlassHairlineDivider()

                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: UnifiedFileListLayout.rowSpacing) {
                        ForEach(Array(rowDescriptors.enumerated()), id: \.element.id) { index, row in
                            UnifiedFileRowView(
                                kind: kind,
                                sourceURL: row.url,
                                rowStatus: row.rowStatus,
                                estimateConfig: state.estimateConfig,
                                canRemove: !state.isConverting,
                                showsDivider: index < rowDescriptors.count - 1,
                                isBeingDragged: draggedSelectedFileURL == row.url,
                                onRemove: {
                                    withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                        onRemove(row.url)
                                    }
                                }
                            )
                            .equatable()
                            .contextMenu {
                                if !state.isConverting {
                                    Button(role: .destructive) {
                                        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                            onRemove(row.url)
                                        }
                                    } label: {
                                        Label("Remove File", systemImage: "trash")
                                    }
                                }
                            }
                            .transition(.identity)
                            .onDrag {
                                guard !state.isConverting else {
                                    return NSItemProvider()
                                }
                                draggedSelectedFileURL = row.url
                                return NSItemProvider(object: NSString(string: row.url.path(percentEncoded: false)))
                            }
                            .onDrop(
                                of: [UTType.text],
                                delegate: SelectedFileReorderDropDelegate(
                                    targetURL: row.url,
                                    availableURLPaths: availableURLPaths,
                                    draggedURL: $draggedSelectedFileURL,
                                    isEnabled: !state.isConverting,
                                    onMove: { draggedURL, targetURL in
                                        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                            onReorder(draggedURL, targetURL)
                                        }
                                    }
                                )
                            )
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: layout.visibleRowsHeight)
                .padding(.vertical, 6)
            }
        }
        .scaleEffect(isDropTargeted ? 1.008 : 1.0)
        .onChange(of: state.isConverting) { _, isConverting in
            if isConverting {
                draggedSelectedFileURL = nil
            }
        }
        .onDisappear {
            draggedSelectedFileURL = nil
        }
    }

    private func makeRowDescriptors() -> [UnifiedFileListRowDescriptor] {
        state.selectedURLs.map { url in
            UnifiedFileListRowDescriptor(
                url: url,
                rowStatus: state.rowStatus(for: url)
            )
        }
    }
}
