#if os(macOS)
import AppKit
import SwiftUI

struct MediaConverterToolbarContent: ToolbarContent {
    let kind: ContentViewModel.MediaKind
    let screenState: ContentViewModel.ConverterScreenState
    let utilityTint: Color
    let clearAnimation: Animation
    let onClear: () -> Void
    let onImport: () -> Void
    let onPrimaryAction: () -> Void

    @ToolbarContentBuilder
    var body: some ToolbarContent {
        if screenState.selectedFileCount > 0 {
            ToolbarItemGroup(placement: .primaryAction) {
                if !screenState.isConverting {
                    Button {
                        withAnimation(clearAnimation) {
                            onClear()
                        }
                    } label: {
                        Label("Clear Files", systemImage: "trash")
                            .labelStyle(.iconOnly)
                    }
                    .tint(utilityTint)
                    .help("Clear Files")
                    .accessibilityHint(Text("Removes all files from the conversion queue."))

                    Button("Add Files", systemImage: "plus") {
                        onImport()
                    }
                    .tint(utilityTint)
                    .accessibilityHint(Text("Opens a file picker to add media files."))
                }

                Button(action: onPrimaryAction) {
                    Text(screenState.primaryActionTitle)
                        .foregroundStyle(.white)
                }
                .buttonStyle(.borderedProminent)
                .tint(kind.liquidGlassTint)
                .disabled(!screenState.isConverting && !screenState.canConvert)
                .accessibilityHint(
                    Text(
                        screenState.isConverting
                            ? LocalizedStringKey("Stops the current conversion.")
                            : LocalizedStringKey("Starts converting the queued files.")
                    )
                )
            }
        }
    }
}
#endif
