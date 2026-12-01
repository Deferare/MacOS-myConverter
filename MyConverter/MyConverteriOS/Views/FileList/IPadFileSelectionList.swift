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

    private enum Metrics {
        static let rowSpacing: CGFloat = 8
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

        return LazyVStack(spacing: Metrics.rowSpacing) {
                ForEach(rowDescriptors) { row in
                    IPadFileRow(
                        kind: kind,
                        url: row.url,
                        rowStatus: row.rowStatus,
                        estimateConfig: state.estimateConfig,
                        thumbnailProvider: thumbnailProvider
                    )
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
                    .onDrag {
                        guard !state.isConverting else {
                            return NSItemProvider()
                        }

                        draggedSelectedFileURL = row.url
                        return NSItemProvider(object: NSString(string: row.url.path(percentEncoded: false)))
                    }
                    .onDrop(
                        of: [.text],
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
#endif
