import Foundation

enum ImageQualityOption: String, CaseIterable, Identifiable {
    case best = "Best (100%)"
    case high = "High (90%)"
    case medium = "Medium (75%)"
    case low = "Low (60%)"

    nonisolated var id: String { rawValue }

    nonisolated var compressionQuality: Double {
        Double(parsedParenthesizedInteger(in: rawValue) ?? 100) / 100.0
    }

    nonisolated var percent: Int {
        Int((compressionQuality * 100).rounded())
    }

    nonisolated static func ffmpegQScale(fromPercent percent: Int) -> Int {
        let clamped = max(1, min(percent, 100))
        // MJPEG q:v is perceptually non-linear: 100% -> 2, 90% -> 3, 75% -> 5, 60% -> 9, 1% -> 31.
        let normalized = Double(100 - clamped) / 99.0
        let curved = pow(normalized, 1.6)
        return max(2, min(31, Int((2.0 + curved * 29.0).rounded())))
    }

    nonisolated static func ffmpegCRF(fromPercent percent: Int) -> Int {
        let clamped = max(1, min(percent, 100))
        // Map 100% -> 12 (near-lossless), 90% -> 16 (visually transparent), 75% -> 22, 60% -> 28, 1% -> 51
        let normalized = Double(100 - clamped) / 99.0
        return max(0, min(51, Int((12.0 + normalized * 39.0).rounded())))
    }

    nonisolated static func ffmpegRav1eQP(fromPercent percent: Int) -> Int {
        let clamped = max(1, min(percent, 100))
        // librav1e quantizer range is 0..255 (lower is higher quality).
        // Map 100% -> 50, 90% -> 71, 75% -> 102, 60% -> 133, 1% -> 255
        let normalized = Double(100 - clamped) / 99.0
        return max(0, min(255, Int((50.0 + normalized * 205.0).rounded())))
    }

    nonisolated static func ffmpegWebPQuality(fromPercent percent: Int) -> Int {
        max(1, min(percent, 100))
    }
}

enum PNGCompressionLevelOption: String, CaseIterable, Identifiable {
    case fastest = "Fastest (1)"
    case balanced = "Balanced (6)"
    case smallest = "Smallest File (9)"

    nonisolated var id: String { rawValue }

    nonisolated var level: Int {
        parsedParenthesizedInteger(in: rawValue) ?? 6
    }
}
