import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct MediaConverterInputSectionView: View, Equatable {
    let kind: ContentViewModel.MediaKind
    let renderState: ContentViewModel.ConverterRenderState
    let tabActivationToken: Int
    let isDropTargeted: Bool
    @Binding var draggedSelectedFileURL: URL?
    let fileDropAreaHeight: CGFloat
    let usesExpandedListHeight: Bool
    let onImport: () -> Void
    let onReorder: (_ draggedURL: URL, _ targetURL: URL) -> Void
    let onRemove: (_ url: URL) -> Void

    private let fileSelectionAnimation: Animation = .easeOut(duration: 0.22)

    static func == (lhs: MediaConverterInputSectionView, rhs: MediaConverterInputSectionView) -> Bool {
        lhs.kind == rhs.kind &&
            lhs.renderState == rhs.renderState &&
            lhs.tabActivationToken == rhs.tabActivationToken &&
            lhs.isDropTargeted == rhs.isDropTargeted &&
            lhs.draggedSelectedFileURL == rhs.draggedSelectedFileURL &&
            lhs.fileDropAreaHeight == rhs.fileDropAreaHeight &&
            lhs.usesExpandedListHeight == rhs.usesExpandedListHeight
    }

    var body: some View {
        let _ = PerformanceSignpost.event("InputSectionRender")

        UnifiedFileListView(
            kind: kind,
            screenState: renderState.screenState,
            inputHeaderState: renderState.inputHeaderState,
            state: renderState.selectedFileListState,
            tabActivationToken: tabActivationToken,
            dropPlaceholder: "Drop Files Here",
            fileDropAreaHeight: fileDropAreaHeight,
            usesExpandedListHeight: usesExpandedListHeight,
            isDropTargeted: isDropTargeted,
            draggedSelectedFileURL: $draggedSelectedFileURL,
            onImport: onImport,
            onReorder: onReorder,
            onRemove: onRemove
        )
        .animation(fileSelectionAnimation, value: renderState.selectedFileListState.selectedURLs.count)
        .animation(.spring(response: 0.3, dampingFraction: 0.72), value: isDropTargeted)
    }
}

struct MediaConverterDetailView<FormSections: View>: View {
    let kind: ContentViewModel.MediaKind
    let renderState: ContentViewModel.ConverterRenderState
    let tabActivationToken: Int
    @Binding var isDropTargeted: Bool
    @Binding var draggedSelectedFileURL: URL?
    let fileDropAreaHeight: CGFloat
    let onDrop: ([URL]) -> Bool
    let onImport: () -> Void
    let onReorder: (_ draggedURL: URL, _ targetURL: URL) -> Void
    let onRemove: (_ url: URL) -> Void
    let onClear: () -> Void
    let onPrimaryAction: () -> Void
    let formSections: FormSections
    private let fileSelectionAnimation: Animation = .easeOut(duration: 0.22)

    init(
        kind: ContentViewModel.MediaKind,
        renderState: ContentViewModel.ConverterRenderState,
        tabActivationToken: Int = 0,
        isDropTargeted: Binding<Bool>,
        draggedSelectedFileURL: Binding<URL?>,
        fileDropAreaHeight: CGFloat,
        onDrop: @escaping ([URL]) -> Bool,
        onImport: @escaping () -> Void,
        onReorder: @escaping (_ draggedURL: URL, _ targetURL: URL) -> Void,
        onRemove: @escaping (_ url: URL) -> Void,
        onClear: @escaping () -> Void,
        onPrimaryAction: @escaping () -> Void,
        @ViewBuilder formSections: () -> FormSections
    ) {
        self.kind = kind
        self.renderState = renderState
        self.tabActivationToken = tabActivationToken
        _isDropTargeted = isDropTargeted
        _draggedSelectedFileURL = draggedSelectedFileURL
        self.fileDropAreaHeight = fileDropAreaHeight
        self.onDrop = onDrop
        self.onImport = onImport
        self.onReorder = onReorder
        self.onRemove = onRemove
        self.onClear = onClear
        self.onPrimaryAction = onPrimaryAction
        self.formSections = formSections()
    }

    var body: some View {
        ConverterDetailContainer(
            kind: kind,
            screenState: renderState.screenState,
            isDropTargeted: $isDropTargeted,
            onDrop: onDrop,
            inputArea: { usesTwoColumnLayout in
                MediaConverterInputSectionView(
                    kind: kind,
                    renderState: renderState,
                    tabActivationToken: tabActivationToken,
                    isDropTargeted: isDropTargeted,
                    draggedSelectedFileURL: $draggedSelectedFileURL,
                    fileDropAreaHeight: fileDropAreaHeight,
                    usesExpandedListHeight: usesTwoColumnLayout,
                    onImport: onImport,
                    onReorder: onReorder,
                    onRemove: onRemove
                )
                .equatable()
            },
            formSections: {
                formSections
            }
        )
        .navigationTitle(kind.converterTitle)
        .toolbar {
            MediaConverterToolbarContent(
                kind: kind,
                screenState: renderState.screenState,
                clearAnimation: fileSelectionAnimation,
                onClear: onClear,
                onImport: onImport,
                onPrimaryAction: onPrimaryAction
            )
        }
        .tint(kind.liquidGlassTint)
    }
}
