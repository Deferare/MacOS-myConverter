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
    private enum Kind: Hashable {
        case pending
        case converting
        case completed
        case skipped

        private static let kindMatchers: [(kind: Self, matches: (ContentViewModel.SelectedFileListState.RowStatus) -> Bool)] = [
            (.pending, {
                if case .pending = $0 { return true }
                return false
            }),
            (.converting, {
                if case .converting = $0 { return true }
                return false
            }),
            (.completed, {
                if case .completed = $0 { return true }
                return false
            }),
            (.skipped, {
                if case .skipped = $0 { return true }
                return false
            })
        ]

        private static let appearanceByKind: [Self: SelectedFileRowStatusAppearance] = [
            .pending: SelectedFileRowStatusAppearance(
                symbolName: "circle.dashed",
                color: .secondary.opacity(0.45)
            ),
            .converting: SelectedFileRowStatusAppearance(
                symbolName: "circle.fill",
                color: .accentColor
            ),
            .completed: SelectedFileRowStatusAppearance(
                symbolName: "checkmark.circle.fill",
                color: .green
            ),
            .skipped: SelectedFileRowStatusAppearance(
                symbolName: "exclamationmark.triangle.fill",
                color: .orange
            )
        ]

        private static let progressByKind: [Self: Double] = [
            .pending: 0,
            .completed: 1,
            .skipped: 1
        ]

        var appearance: SelectedFileRowStatusAppearance {
            Self.appearanceByKind[self] ?? Self.appearanceByKind[.pending]!
        }

        var defaultProgressValue: Double {
            Self.progressByKind[self] ?? 0
        }

        static func resolve(from status: ContentViewModel.SelectedFileListState.RowStatus) -> Self {
            Self.kindMatchers.first(where: { $0.matches(status) })?.kind ?? .pending
        }
    }

    private var kind: Kind {
        Kind.resolve(from: self)
    }

    var showsProgressBar: Bool {
        kind == .converting
    }

    var progressValue: Double {
        if case .converting(let progress) = self {
            return progress
        }

        return kind.defaultProgressValue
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
        kind.appearance
    }

    var accessibilityLabel: String {
        switch self {
        case .pending:
            return String(localized: "Pending")
        case .converting(let progress):
            let percent = max(0, min(Int((progress * 100).rounded()), 100))
            return String(localized: "Converting, \(percent)%")
        case .completed:
            return String(localized: "Completed")
        case .skipped:
            return String(localized: "Skipped")
        }
    }
}
