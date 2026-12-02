#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers

struct IPadFileSelectionList: View {
    private struct RowDescriptor: Identifiable {
        let url: URL
        let rowStatus: ContentViewModel.SelectedFileListState.RowStatus

        var id: String {
            url.path(percentEncoded: false)
        }
    }

    let kind: ContentViewModel.MediaKind
    let state: ContentViewModel.SelectedFileListState
    @Binding var draggedSelectedFileURL: URL?
    let thumbnailProvider: any ThumbnailProvider
    let onReorder: (_ draggedURL: URL, _ targetURL: URL) -> Void
    let onRemove: (_ url: URL) -> Void

    var body: some View {
        let rowDescriptors = makeRowDescriptors()
        let availableURLPaths = Set(rowDescriptors.map { $0.url.path(percentEncoded: false) })
        let canReorder = !state.isConverting && rowDescriptors.count > 1

        return LazyVStack(spacing: 0) {
            ForEach(Array(rowDescriptors.enumerated()), id: \.element.id) { index, row in
                IPadFileRow(
                    kind: kind,
                    url: row.url,
                    rowStatus: row.rowStatus,
                    estimateConfig: state.estimateConfig,
                    thumbnailProvider: thumbnailProvider,
                    showsDivider: index < rowDescriptors.count - 1,
                    isBeingDragged: draggedSelectedFileURL == row.url
                )
                .contextMenu {
                    if !state.isConverting {
                        Button(role: .destructive) {
                            draggedSelectedFileURL = nil
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                onRemove(row.url)
                            }
                        } label: {
                            Label("Remove File", systemImage: "trash")
                        }
                    }
                }
                .onDrag {
                    guard canReorder else {
                        return NSItemProvider()
                    }

                    let rowURL = row.url
                    draggedSelectedFileURL = rowURL
                    return DragLifecycleItemProvider(path: rowURL.path(percentEncoded: false)) {
                        if draggedSelectedFileURL == rowURL {
                            draggedSelectedFileURL = nil
                        }
                    }
                }
                .onDrop(
                    of: [.text],
                    delegate: SelectedFileReorderDropDelegate(
                        targetURL: row.url,
                        availableURLPaths: availableURLPaths,
                        draggedURL: $draggedSelectedFileURL,
                        isEnabled: canReorder,
                        onMove: { draggedURL, targetURL in
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                onReorder(draggedURL, targetURL)
                            }
                        }
                    )
                )
            }
        }
        .onChange(of: state.isConverting) { _, isConverting in
            if isConverting {
                draggedSelectedFileURL = nil
            }
        }
        .onChange(of: state.selectedURLs) { _, urls in
            if let dragged = draggedSelectedFileURL, !urls.contains(dragged) {
                draggedSelectedFileURL = nil
            }
        }
        .onDisappear {
            draggedSelectedFileURL = nil
        }
    }

    private func makeRowDescriptors() -> [RowDescriptor] {
        state.selectedURLs.map { url in
            RowDescriptor(
                url: url,
                rowStatus: state.rowStatus(for: url)
            )
        }
    }
}

private nonisolated final class DragLifecycleItemProvider: NSItemProvider, @unchecked Sendable {
    private let onEnd: @MainActor () -> Void

    init(path: String, onEnd: @escaping @MainActor () -> Void) {
        self.onEnd = onEnd
        super.init()
        registerObject(NSString(string: path), visibility: .all)
    }

    deinit {
        let onEnd = self.onEnd
        Task { @MainActor in
            onEnd()
        }
    }
}
#endif
