import SwiftUI

struct UnifiedFileRowView: View, Equatable {
    let kind: ContentViewModel.MediaKind
    let sourceURL: URL
    let rowStatus: ContentViewModel.SelectedFileListState.RowStatus
    let estimateConfig: OutputSizeEstimator.RowEstimateConfig?
    let canRemove: Bool
    let showsDivider: Bool
    let isBeingDragged: Bool
    let onRemove: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var displayedCompletedOutputURL: URL?
    @State private var completionAccessoryRevealTask: Task<Void, Never>?
    @State private var isHovered = false

    init(
        kind: ContentViewModel.MediaKind,
        sourceURL: URL,
        rowStatus: ContentViewModel.SelectedFileListState.RowStatus,
        estimateConfig: OutputSizeEstimator.RowEstimateConfig? = nil,
        canRemove: Bool = true,
        showsDivider: Bool = false,
        isBeingDragged: Bool = false,
        onRemove: @escaping () -> Void = {}
    ) {
        self.kind = kind
        self.sourceURL = sourceURL
        self.rowStatus = rowStatus
        self.estimateConfig = estimateConfig
        self.canRemove = canRemove
        self.showsDivider = showsDivider
        self.isBeingDragged = isBeingDragged
        self.onRemove = onRemove
        _displayedCompletedOutputURL = State(initialValue: rowStatus.completedOutputURL)
        _completionAccessoryRevealTask = State(initialValue: nil)
    }

    static func == (lhs: UnifiedFileRowView, rhs: UnifiedFileRowView) -> Bool {
        lhs.kind == rhs.kind &&
            lhs.sourceURL == rhs.sourceURL &&
            lhs.rowStatus == rhs.rowStatus &&
            lhs.estimateConfig == rhs.estimateConfig &&
            lhs.canRemove == rhs.canRemove &&
            lhs.showsDivider == rhs.showsDivider &&
            lhs.isBeingDragged == rhs.isBeingDragged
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
                    kind: kind,
                    sourceURL: sourceURL,
                    completedOutputURL: rowStatus.completedOutputURL,
                    completedOutputSizeBytes: rowStatus.completedOutputSizeBytes,
                    estimateConfig: showsEstimatedOutputSize ? estimateConfig : nil,
                    isHovered: isHovered
                )
                .equatable()

                UnifiedFileRowOutputSection(
                    kind: kind,
                    rowStatus: rowStatus,
                    displayedCompletedOutputURL: displayedCompletedOutputURL
                )

                if isHovered && canRemove {
                    Button(action: onRemove) {
                        Image(systemName: "xmark")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 26, height: 26)
                            .glassEffect(.regular.interactive(), in: Circle())
                    }
                    .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.08, pressedScale: 0.90))
                    .frame(width: UnifiedFileRowStyle.Metrics.statusIndicatorWidth)
                    .help("Remove File")
                    .accessibilityLabel(Text("Remove File"))
                    .padding(.leading, 4)
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
                } else {
                    UnifiedFileRowStatusIndicator(
                        kind: kind,
                        rowStatus: rowStatus
                    )
                    .padding(.leading, 4)
                }
            }
            .frame(minHeight: primaryContentMinHeight)

            if rowStatus.showsProgressBar {
                ProgressView(value: rowStatus.progressValue, total: 1.0)
                    .progressViewStyle(
                        ExactLinearProgressViewStyle(
                            tint: kind.liquidGlassTint,
                            secondaryTint: kind.secondaryGlassTint,
                            trackColor: colorScheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.075)
                        )
                    )
                    .frame(height: UnifiedFileRowStyle.Metrics.progressBarHeight)
                    .animation(progressAnimation, value: rowStatus.progressValue)
                    .transition(progressTransition)
                    .accessibilityLabel(Text("Conversion progress"))
                    .accessibilityValue(Text(rowStatus.progressPercentageText))
            }
        }
        .padding(.horizontal, UnifiedFileRowStyle.Metrics.rowHorizontalPadding)
        .padding(.vertical, UnifiedFileRowStyle.Metrics.rowVerticalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            rowHighlightBackdrop
        }
        .overlay(alignment: .bottom) {
            if showsDivider {
                LiquidGlassHairlineDivider(leadingInset: UnifiedFileRowStyle.Metrics.dividerLeadingInset)
                    .padding(.trailing, UnifiedFileRowStyle.Metrics.rowHorizontalPadding)
            }
        }
        .opacity(isBeingDragged ? 0.45 : 1.0)
        .scaleEffect(reduceMotion ? 1.0 : (isBeingDragged ? 0.985 : 1.0))
        .animation(visibilityTransitionAnimation, value: rowStatus.showsProgressBar)
        .animation(visibilityTransitionAnimation, value: showsCompletedActions)
        .animation(.easeOut(duration: 0.14), value: isHovered)
        .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.80), value: isBeingDragged)
        .onHover { hovering in
            isHovered = hovering
        }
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

    @ViewBuilder
    private var rowHighlightBackdrop: some View {
        if rowStatus.showsProgressBar {
            RoundedRectangle(cornerRadius: UnifiedFileRowStyle.Metrics.hoverCornerRadius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            kind.liquidGlassTint.opacity(colorScheme == .dark ? 0.12 : 0.07),
                            kind.secondaryGlassTint.opacity(colorScheme == .dark ? 0.04 : 0.025),
                            .clear
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
        } else if isHovered {
            RoundedRectangle(cornerRadius: UnifiedFileRowStyle.Metrics.hoverCornerRadius, style: .continuous)
                .fill(
                    colorScheme == .dark
                        ? Color.white.opacity(0.055)
                        : Color.black.opacity(0.035)
                )
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
        }
    }

    private var visibilityTransitionAnimation: Animation {
        UnifiedFileRowStyle.Metrics.visibilityTransitionAnimation
    }

    private var progressTransition: some Transition {
        .opacity.combined(with: .move(edge: .top))
    }

    private var progressAnimation: Animation? {
        switch rowStatus {
        case .converting:
            .linear(duration: UnifiedFileRowStyle.Metrics.progressAnimationDuration)
        case .pending, .completed, .skipped:
            nil
        }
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
