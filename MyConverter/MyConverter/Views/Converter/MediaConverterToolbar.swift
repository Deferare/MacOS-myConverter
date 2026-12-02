#if os(macOS)
import AppKit
import SwiftUI

struct MediaConverterToolbarContent: ToolbarContent {
    let kind: ContentViewModel.MediaKind
    let screenState: ContentViewModel.ConverterScreenState
    let clearAnimation: Animation
    let onClear: () -> Void
    let onImport: () -> Void
    let onPrimaryAction: () -> Void

    @ToolbarContentBuilder
    var body: some ToolbarContent {
        if screenState.selectedFileCount > 0 {
            if !screenState.isConverting {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        withAnimation(clearAnimation) {
                            onClear()
                        }
                    } label: {
                        Label("Clear Files", systemImage: "trash")
                            .labelStyle(.iconOnly)
                    }
                    .help("Clear Files")
                    .accessibilityHint(Text("Removes all files from the conversion queue."))

                    Button {
                        onImport()
                    } label: {
                        Label("Add Files", systemImage: "plus")
                            .labelStyle(.iconOnly)
                    }
                    .help("Add Files")
                    .accessibilityHint(Text("Opens a file picker to add media files."))
                }

                ToolbarSpacer(.fixed, placement: .primaryAction)
            }

            ToolbarItem(placement: .primaryAction) {
                Button(action: onPrimaryAction) {
                    HStack(spacing: 5) {
                        Image(systemName: screenState.isConverting ? "stop.fill" : "play.fill")
                            .font(.caption.weight(.bold))
                            .accessibilityHidden(true)

                        Text(screenState.primaryActionTitle)
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 4)
                }
                .buttonStyle(.glassProminent)
                .tint(screenState.isConverting ? .red : kind.liquidGlassTint)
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
