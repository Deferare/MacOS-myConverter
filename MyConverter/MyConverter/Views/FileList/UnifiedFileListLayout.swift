#if os(macOS)
import AppKit
import SwiftUI

struct UnifiedFileListRowDescriptor: Identifiable {
    let url: URL
    let rowStatus: ContentViewModel.SelectedFileListState.RowStatus

    var id: String {
        url.path(percentEncoded: false)
    }
}

struct UnifiedFileListLayout {
    private enum Metrics {
        static let rowSpacing: CGFloat = 10
        static let contentPadding: CGFloat = 20
    }

    let fileDropAreaHeight: CGFloat
    let rowDescriptors: [UnifiedFileListRowDescriptor]

    static var rowSpacing: CGFloat {
        Metrics.rowSpacing
    }

    static var contentPadding: CGFloat {
        Metrics.contentPadding
    }

    var visibleRowsHeight: CGFloat {
        min(totalRowsHeight, maximumScrollHeight)
    }

    var populatedListHeight: CGFloat {
        min(fileDropAreaHeight, (Metrics.contentPadding * 2) + visibleRowsHeight)
    }

    private var maximumScrollHeight: CGFloat {
        max(120, fileDropAreaHeight - (Metrics.contentPadding * 2))
    }

    private var totalRowsHeight: CGFloat {
        guard !rowDescriptors.isEmpty else {
            return 0
        }

        let rowHeights = rowDescriptors.map { descriptor in
            UnifiedFileRowView.estimatedHeight(for: descriptor.rowStatus)
        }

        return rowHeights.reduce(0, +) + (CGFloat(rowDescriptors.count - 1) * Metrics.rowSpacing)
    }
}
#endif
