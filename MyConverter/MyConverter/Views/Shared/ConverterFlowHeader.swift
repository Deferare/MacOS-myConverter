import SwiftUI

/// Minimal, single-line conversion flow header connecting Source Count -> Morphing Lens -> Output Format.
/// Surfaces only actionable warning/error messages, leaving per-file progress and completion to each row.
struct ConverterFlowHeader: View, Equatable {
    let kind: ContentViewModel.MediaKind
    let screenState: ContentViewModel.ConverterScreenState
    let inputHeaderState: ContentViewModel.ConverterInputHeaderState

    @Environment(\.colorScheme) private var colorScheme

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.kind == rhs.kind &&
            lhs.screenState == rhs.screenState &&
            lhs.inputHeaderState == rhs.inputHeaderState
    }

    private var fileCountLabel: String {
        if screenState.selectedFileCount == 1 {
            return String(localized: "1 file")
        }
        return String(localized: "\(screenState.selectedFileCount) files")
    }

    private var showsAlertStatus: Bool {
        inputHeaderState.statusLevel != .normal
    }

    private var statusColor: Color {
        switch inputHeaderState.statusLevel {
        case .error:
            return .red
        case .warning:
            return .orange
        case .normal:
            return .secondary
        }
    }

    private var statusSymbolName: String {
        switch inputHeaderState.statusLevel {
        case .error:
            return "exclamationmark.circle.fill"
        case .warning:
            return "exclamationmark.triangle.fill"
        case .normal:
            return "info.circle.fill"
        }
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                pipelineSummary
                Spacer(minLength: 8)
                if showsAlertStatus {
                    statusSummary
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                pipelineSummary
                if showsAlertStatus {
                    statusSummary
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var pipelineSummary: some View {
        HStack(spacing: 8) {
            Text(fileCountLabel)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)
                .contentTransition(.numericText())
                .lineLimit(1)

            MorphingLensMiniBridge(
                primaryTint: kind.liquidGlassTint,
                secondaryTint: kind.secondaryGlassTint,
                isConverting: inputHeaderState.isConverting
            )

            Text(screenState.selectedFormatLabel)
                .font(.caption.weight(.semibold))
                .foregroundStyle(kind.accessibleTint(for: colorScheme))
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .padding(.horizontal, 9)
                .padding(.vertical, 3.5)
                .background {
                    Capsule(style: .continuous)
                        .fill(kind.liquidGlassTint.opacity(colorScheme == .dark ? (inputHeaderState.isConverting ? 0.22 : 0.14) : (inputHeaderState.isConverting ? 0.15 : 0.10)))
                        .overlay {
                            Capsule(style: .continuous)
                                .strokeBorder(
                                    kind.liquidGlassTint.opacity(colorScheme == .dark ? (inputHeaderState.isConverting ? 0.40 : 0.22) : (inputHeaderState.isConverting ? 0.30 : 0.18)),
                                    lineWidth: 0.85
                                )
                        }
                }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.82), value: screenState.selectedFileCount)
        .animation(.spring(response: 0.28, dampingFraction: 0.82), value: screenState.selectedFormatLabel)
        .accessibilityElement(children: .combine)
    }

    private var statusSummary: some View {
        HStack(spacing: 6) {
            Image(systemName: statusSymbolName)
                .font(.caption.weight(.semibold))
                .foregroundStyle(statusColor)
                .accessibilityHidden(true)

            Text(inputHeaderState.statusMessage)
                .font(.caption.weight(.medium))
                .foregroundStyle(statusColor)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}
