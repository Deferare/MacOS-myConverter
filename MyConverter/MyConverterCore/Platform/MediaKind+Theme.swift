import SwiftUI

extension ContentViewModel.MediaKind {
    /// Primary optical tint harmonized with the Morphing Lens Liquid Glass app icon.
    var liquidGlassTint: Color {
        switch self {
        case .video:
            Color(red: 0.12, green: 0.48, blue: 1.00)
        case .audio:
            Color(red: 0.00, green: 0.72, blue: 0.74)
        case .image:
            Color(red: 0.44, green: 0.36, blue: 0.96)
        }
    }

    /// Secondary refractive caustic accent paired with `liquidGlassTint`.
    var secondaryGlassTint: Color {
        switch self {
        case .video:
            Color(red: 0.00, green: 0.78, blue: 0.80)
        case .audio:
            Color(red: 0.12, green: 0.54, blue: 0.98)
        case .image:
            Color(red: 0.06, green: 0.72, blue: 0.92)
        }
    }

    /// Accessible text/control tint calibrated for Light and Dark mode contrast.
    func accessibleTint(for colorScheme: ColorScheme) -> Color {
        switch (self, colorScheme) {
        case (.video, .light):
            Color(red: 0.06, green: 0.38, blue: 0.92)
        case (.video, .dark):
            Color(red: 0.30, green: 0.64, blue: 1.00)
        case (.audio, .light):
            Color(red: 0.00, green: 0.54, blue: 0.58)
        case (.audio, .dark):
            Color(red: 0.14, green: 0.84, blue: 0.78)
        case (.image, .light):
            Color(red: 0.38, green: 0.28, blue: 0.88)
        case (.image, .dark):
            Color(red: 0.60, green: 0.52, blue: 1.00)
        @unknown default:
            liquidGlassTint
        }
    }

    var opticalGradient: LinearGradient {
        LinearGradient(
            colors: [liquidGlassTint, secondaryGlassTint],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    /// Concise curated format labels shown on the empty Morphing Lens drop stage.
    var supportedFormatBadges: [String] {
        switch self {
        case .video:
            ["MP4", "MOV", "MKV", "WebM", "GIF"]
        case .audio:
            ["M4A", "MP3", "WAV", "FLAC", "Opus"]
        case .image:
            ["PNG", "JPEG", "HEIC", "WebP", "AVIF"]
        }
    }
}
