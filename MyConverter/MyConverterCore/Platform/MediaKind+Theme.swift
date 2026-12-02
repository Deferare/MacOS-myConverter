import SwiftUI

extension ContentViewModel.MediaKind {
    var liquidGlassTint: Color {
        switch self {
        case .video: .blue
        case .image: .orange
        case .audio: .teal
        }
    }
}
