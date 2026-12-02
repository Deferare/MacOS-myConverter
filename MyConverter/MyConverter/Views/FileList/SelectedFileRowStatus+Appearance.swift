import Foundation
import SwiftUI

struct SelectedFileRowStatusAppearance {
    let symbolName: String
    let color: Color
}

struct ExactLinearProgressViewStyle: ProgressViewStyle {
    var tint: Color
    var trackColor: Color = Color.primary.opacity(0.12)

    func makeBody(configuration: Configuration) -> some View {
        let fraction = min(max(configuration.fractionCompleted ?? 0, 0), 1)

        GeometryReader { proxy in
            let fillWidth = proxy.size.width * fraction

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(trackColor)

                Capsule()
                    .fill(tint)
                    .frame(width: fillWidth)
            }
            .clipShape(Capsule())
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
                symbolName: "circle.dashed",
                color: .secondary.opacity(0.45)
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
            String(localized: "Converting, \(max(0, min(Int((progress * 100).rounded()), 100)))%")
        case .completed:
            String(localized: "Completed")
        case .skipped:
            String(localized: "Skipped")
        }
    }
}
