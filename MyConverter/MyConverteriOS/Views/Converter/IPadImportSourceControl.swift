#if os(iOS)
import SwiftUI

struct IPadImportSourceControl<Label: View>: View {
    let sources: [ContentViewModel.ImportSource]
    let defaultSource: ContentViewModel.ImportSource?
    let startImport: (ContentViewModel.ImportSource) -> Void
    let label: Label

    init(
        sources: [ContentViewModel.ImportSource],
        defaultSource: ContentViewModel.ImportSource?,
        startImport: @escaping (ContentViewModel.ImportSource) -> Void,
        @ViewBuilder label: () -> Label
    ) {
        self.sources = sources
        self.defaultSource = defaultSource
        self.startImport = startImport
        self.label = label()
    }

    var body: some View {
        Group {
            if sources.count > 1 {
                Menu {
                    ForEach(sources) { source in
                        Button {
                            startImport(source)
                        } label: {
                            SwiftUI.Label(source.buttonTitle, systemImage: symbolName(for: source))
                        }
                    }
                } label: {
                    label
                }
            } else {
                Button {
                    if let defaultSource {
                        startImport(defaultSource)
                    }
                } label: {
                    label
                }
            }
        }
    }

    private func symbolName(for source: ContentViewModel.ImportSource) -> String {
        switch source {
        case .files:
            "folder"
        case .photoLibrary:
            "photo.on.rectangle"
        }
    }
}

struct IPadImportTriggerCircle: View {
    let kind: ContentViewModel.MediaKind
    var tabActivationToken: Int = 0
    let isDropTargeted: Bool
    var isHovered: Bool = false
    var pointerParallax: CGSize = .zero
    var scale: CGFloat = 1.0

    var body: some View {
        MorphingLensHeroEmblem(
            primaryTint: kind.liquidGlassTint,
            secondaryTint: kind.secondaryGlassTint,
            mediaKind: kind,
            activationTrigger: tabActivationToken,
            isDropTargeted: isDropTargeted,
            isHovered: isHovered,
            pointerParallax: pointerParallax,
            scale: scale
        )
        .contentShape(.interaction, Capsule(style: .continuous))
    }
}
#endif
