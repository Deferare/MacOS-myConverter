import SwiftUI

struct UnifiedFileRowView: View, Equatable {
    let sourceURL: URL
    let order: Int
    let rowStatus: ContentViewModel.SelectedFileListState.RowStatus
    let estimateConfig: OutputSizeEstimator.RowEstimateConfig?
    let canRemove: Bool
    let onRemove: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @State private var displayedCompletedOutputURL: URL?
    @State private var completionAccessoryRevealTask: Task<Void, Never>?

    init(
        sourceURL: URL,
        order: Int,
        rowStatus: ContentViewModel.SelectedFileListState.RowStatus,
        estimateConfig: OutputSizeEstimator.RowEstimateConfig? = nil,
        canRemove: Bool = false,
        onRemove: @escaping () -> Void = {}
    ) {
        self.sourceURL = sourceURL
        self.order = order
        self.rowStatus = rowStatus
        self.estimateConfig = estimateConfig
        self.canRemove = canRemove
        self.onRemove = onRemove
        _displayedCompletedOutputURL = State(initialValue: rowStatus.completedOutputURL)
        _completionAccessoryRevealTask = State(initialValue: nil)
    }

    static func == (lhs: UnifiedFileRowView, rhs: UnifiedFileRowView) -> Bool {
        lhs.sourceURL == rhs.sourceURL &&
            lhs.order == rhs.order &&
            lhs.rowStatus == rhs.rowStatus &&
            lhs.estimateConfig == rhs.estimateConfig &&
            lhs.canRemove == rhs.canRemove
    }

    static func estimatedHeight(for rowStatus: ContentViewModel.SelectedFileListState.RowStatus) -> CGFloat {
        UnifiedFileRowStyle.estimatedHeight(for: rowStatus)
    }

    private var primaryContentMinHeight: CGFloat {
        UnifiedFileRowStyle.primaryContentMinHeight(for: rowStatus)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: UnifiedFileRowStyle.Metrics.rowSpacing) {
            HStack(spacing: 0) {
                UnifiedFileRowSourceSection(
                    sourceURL: sourceURL,
                    order: order,
                    completedOutputURL: rowStatus.completedOutputURL,
                    completedOutputSizeBytes: rowStatus.completedOutputSizeBytes,
                    estimateConfig: showsEstimatedOutputSize ? estimateConfig : nil,
                    decorativeGlass: decorativeGlass
                )
                UnifiedFileRowOutputSection(
                    rowStatus: rowStatus,
                    displayedCompletedOutputURL: displayedCompletedOutputURL,
                    completedActionsTransition: completedActionsTransition,
                    actionLabelColor: actionLabelColor,
                    actionButtonFillColor: actionButtonFillColor,
                    actionButtonBorderColor: actionButtonBorderColor
                )
                UnifiedFileRowStatusIndicator(rowStatus: rowStatus)
                if canRemove {
                    Button(action: onRemove) {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, 4)
                    .help("Remove File")
                    .accessibilityLabel(Text("Remove File"))
                    .accessibilityHint(Text("Removes this file from the conversion queue."))
                }
            }
            .frame(minHeight: primaryContentMinHeight)

            if rowStatus.showsProgressBar {
                ProgressView(value: rowStatus.progressValue, total: 1.0)
                    .progressViewStyle(
                        ExactLinearProgressViewStyle(tint: rowStatus.statusAppearance.color)
                    )
                    .frame(height: UnifiedFileRowStyle.Metrics.progressBarHeight)
                    .animation(progressAnimation, value: rowStatus.progressValue)
                    .transition(progressTransition)
                    .accessibilityLabel(Text("Conversion progress"))
                    .accessibilityValue(Text("\(max(0, min(Int((rowStatus.progressValue * 100).rounded()), 100)))%"))
            }
        }
        .padding(.horizontal, UnifiedFileRowStyle.Metrics.rowHorizontalPadding)
        .padding(.vertical, UnifiedFileRowStyle.Metrics.rowVerticalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(UnifiedFileRowBackground())
        .animation(visibilityTransitionAnimation, value: rowStatus.showsProgressBar)
        .animation(visibilityTransitionAnimation, value: showsCompletedActions)
        .onAppear {
            if let outputURL = rowStatus.completedOutputURL,
               displayedCompletedOutputURL != outputURL {
                showCompletedActionsImmediately(for: outputURL)
            }
        }
        .onDisappear {
            cancelCompletionAccessoryReveal()
        }
        .onChange(of: rowStatus) { oldValue, newValue in
            syncCompletedActions(from: oldValue, to: newValue)
        }
    }

    private var visibilityTransitionAnimation: Animation {
        UnifiedFileRowStyle.Metrics.visibilityTransitionAnimation
    }

    private var progressTransition: AnyTransition {
        .asymmetric(
            insertion: .opacity.combined(with: .move(edge: .top)),
            removal: .opacity.combined(with: .move(edge: .top))
        )
    }

    private var progressAnimation: Animation? {
        switch rowStatus {
        case .converting:
            return .linear(duration: UnifiedFileRowStyle.Metrics.progressAnimationDuration)
        case .pending, .completed, .skipped:
            return nil
        }
    }

    private var completedActionsTransition: AnyTransition {
        .offset(x: UnifiedFileRowStyle.Metrics.completionAccessoryOffset)
    }

    private var showsCompletedActions: Bool {
        displayedCompletedOutputURL != nil
    }

    private var showsEstimatedOutputSize: Bool {
        switch rowStatus {
        case .pending, .converting:
            return true
        case .completed, .skipped:
            return false
        }
    }

    private var decorativeGlass: Glass {
        Glass.regular.interactive(false)
    }

    private var actionLabelColor: Color {
        colorScheme == .dark ? .white.opacity(0.82) : .primary.opacity(0.85)
    }

    private var actionButtonFillColor: Color {
        colorScheme == .dark ? .white.opacity(0.08) : .primary.opacity(0.07)
    }

    private var actionButtonBorderColor: Color {
        colorScheme == .dark ? .white.opacity(0.06) : .primary.opacity(0.12)
    }

    private func cancelCompletionAccessoryReveal() {
        completionAccessoryRevealTask?.cancel()
        completionAccessoryRevealTask = nil
    }

    private func showCompletedActionsImmediately(for outputURL: URL) {
        cancelCompletionAccessoryReveal()
        displayedCompletedOutputURL = outputURL
    }

    private func scheduleCompletedActionsReveal(for outputURL: URL) {
        displayedCompletedOutputURL = nil
        completionAccessoryRevealTask = Task { @MainActor in
            defer {
                completionAccessoryRevealTask = nil
            }

            try? await Task.sleep(
                for: UnifiedFileRowStyle.Metrics.completionAccessoryRevealDelay
            )
            guard !Task.isCancelled else { return }
            guard rowStatus.completedOutputURL == outputURL else { return }

            withAnimation(visibilityTransitionAnimation) {
                displayedCompletedOutputURL = outputURL
            }
        }
    }

    private func syncCompletedActions(
        from previousState: ContentViewModel.SelectedFileListState.RowStatus,
        to newState: ContentViewModel.SelectedFileListState.RowStatus
    ) {
        cancelCompletionAccessoryReveal()

        if let outputURL = newState.completedOutputURL {
            guard previousState.showsProgressBar else {
                showCompletedActionsImmediately(for: outputURL)
                return
            }

            scheduleCompletedActionsReveal(for: outputURL)
            return
        }

        displayedCompletedOutputURL = nil
    }
}
