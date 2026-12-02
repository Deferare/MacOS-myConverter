#if os(iOS)
import SwiftUI

struct IPadMediaConverterToolbarContent<ImportControl: View>: ToolbarContent {
    let screenState: ContentViewModel.ConverterScreenState
    let selectedURLs: [URL]
    let actionTint: Color
    let onClear: () -> Void
    let onPrimaryAction: () -> Void
    let importControl: ImportControl

    init(
        screenState: ContentViewModel.ConverterScreenState,
        selectedURLs: [URL],
        actionTint: Color,
        onClear: @escaping () -> Void,
        onPrimaryAction: @escaping () -> Void,
        @ViewBuilder importControl: () -> ImportControl
    ) {
        self.screenState = screenState
        self.selectedURLs = selectedURLs
        self.actionTint = actionTint
        self.onClear = onClear
        self.onPrimaryAction = onPrimaryAction
        self.importControl = importControl()
    }

    @ToolbarContentBuilder
    var body: some ToolbarContent {
        if screenState.selectedFileCount > 0 {
            if !screenState.isConverting {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button(action: onClear) {
                        Label("Clear Files", systemImage: "trash")
                            .labelStyle(.iconOnly)
                    }
                    .disabled(selectedURLs.isEmpty)
                    .accessibilityLabel(Text("Clear Files"))
                    .accessibilityHint(Text("Removes all files from the conversion queue."))

                    importControl
                }

                ToolbarSpacer(.fixed, placement: .topBarTrailing)
            }

            ToolbarItem(placement: .topBarTrailing) {
                Button(action: onPrimaryAction) {
                    HStack(spacing: 5) {
                        Image(systemName: screenState.isConverting ? "stop.fill" : "play.fill")
                            .font(.caption.weight(.bold))
                            .contentTransition(.symbolEffect(.replace))
                            .accessibilityHidden(true)

                        Text(screenState.primaryActionTitle)
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 4)
                    .animation(.spring(response: 0.28, dampingFraction: 0.82), value: screenState.isConverting)
                }
                .buttonStyle(.glassProminent)
                .tint(screenState.isConverting ? .red : actionTint)
                .disabled(!screenState.isConverting && !screenState.canConvert)
                .sensoryFeedback(.impact(weight: .medium), trigger: screenState.isConverting)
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
