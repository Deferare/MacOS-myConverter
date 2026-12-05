import Foundation
import SwiftUI

struct SelectedFileRowStatusAppearance {
    let symbolName: String
    let color: Color
}

struct ExactLinearProgressViewStyle: ProgressViewStyle {
    var tint: Color
    var secondaryTint: Color? = nil
    var trackColor: Color = Color.primary.opacity(0.10)

    func makeBody(configuration: Configuration) -> some View {
        LiquidProgressBarBody(
            fraction: min(max(configuration.fractionCompleted ?? 0, 0), 1),
            tint: tint,
            trailingTint: secondaryTint ?? LiquidGlassBrandPalette.tealTop,
            trackColor: trackColor
        )
    }
}

private struct LiquidProgressBarBody: View {
    let fraction: Double
    let tint: Color
    let trailingTint: Color
    let trackColor: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shimmerPhase: CGFloat = -0.6

    var body: some View {
        GeometryReader { proxy in
            let safeFraction = fraction.isFinite ? min(max(fraction, 0), 1) : 0
            let fillWidth = min(proxy.size.width, max(safeFraction > 0 ? 6 : 0, proxy.size.width * safeFraction))

            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(trackColor)

                Capsule(style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [tint, trailingTint],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .overlay {
                        if !reduceMotion && fraction > 0.01 && fraction < 0.995 {
                            GeometryReader { fillProxy in
                                LinearGradient(
                                    colors: [.clear, .white.opacity(0.45), .clear],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                                .frame(width: max(28, fillProxy.size.width * 0.35))
                                .offset(x: shimmerPhase * fillProxy.size.width)
                            }
                            .clipped()
                        }
                    }
                    .overlay(alignment: .top) {
                        Capsule(style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [.white.opacity(0.48), .clear],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .padding(.horizontal, 1)
                            .frame(height: max(1.5, proxy.size.height * 0.45))
                    }
                    .frame(width: fillWidth)
                    .clipShape(Capsule(style: .continuous))
            }
            .clipShape(Capsule(style: .continuous))
        }
        .onAppear {
            guard !reduceMotion else { return }
            shimmerPhase = -0.6
            withAnimation(.linear(duration: 1.5).repeatForever(autoreverses: false)) {
                shimmerPhase = 1.4
            }
        }
    }
}

extension ContentViewModel.SelectedFileListState.RowStatus {
    var showsProgressBar: Bool {
        if case .converting = self {
            return true
        }
        return false
    }

    var isCompleted: Bool {
        if case .completed = self {
            return true
        }
        return false
    }

    var progressValue: Double {
        switch self {
        case .pending:
            0
        case .converting(let progress):
            progress
        case .completed, .skipped:
            1
        }
    }

    var progressPercentageText: String {
        let safeProgress = progressValue.isFinite ? min(max(progressValue, 0), 1) : 0
        return "\(max(0, min(Int((safeProgress * 100).rounded()), 100)))%"
    }

    var completedOutputURL: URL? {
        guard case .completed(let outputURL, _) = self else {
            return nil
        }

        return outputURL
    }

    var completedOutputSizeBytes: Int64? {
        guard case .completed(_, let outputSizeBytes) = self else {
            return nil
        }

        return outputSizeBytes
    }

    var statusAppearance: SelectedFileRowStatusAppearance {
        switch self {
        case .pending:
            SelectedFileRowStatusAppearance(
                symbolName: "circle",
                color: .secondary.opacity(0.28)
            )
        case .converting:
            SelectedFileRowStatusAppearance(
                symbolName: "circle.fill",
                color: .accentColor
            )
        case .completed:
            SelectedFileRowStatusAppearance(
                symbolName: "checkmark.circle.fill",
                color: .green
            )
        case .skipped:
            SelectedFileRowStatusAppearance(
                symbolName: "exclamationmark.triangle.fill",
                color: .orange
            )
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .pending:
            String(localized: "Pending")
        case .converting(let progress):
            String(localized: "Converting, \(max(0, min(Int(((progress.isFinite ? min(max(progress, 0), 1) : 0) * 100).rounded()), 100)))%")
        case .completed:
            String(localized: "Completed")
        case .skipped:
            String(localized: "Skipped")
        }
    }
}
