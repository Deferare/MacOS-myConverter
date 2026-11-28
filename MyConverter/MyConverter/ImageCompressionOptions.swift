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
        return max(2, min(31, 32 - Int((Double(clamped) / 100.0) * 30.0)))
    }

    nonisolated static func ffmpegCRF(fromPercent percent: Int) -> Int {
        let clamped = max(1, min(percent, 100))
        // Map 100% -> 18 (high quality), 90% -> 22, 75% -> 28, 60% -> 34, 1% -> 51
        let normalized = Double(100 - clamped) / 99.0
        return max(0, min(51, Int((18.0 + normalized * 33.0).rounded())))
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
