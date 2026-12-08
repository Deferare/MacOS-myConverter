import Accelerate
import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia
import CryptoKit
import Foundation
import ImageIO
import NaturalLanguage
import PDFKit
import UniformTypeIdentifiers
#if canImport(SoundAnalysis)
import SoundAnalysis
#endif
#if canImport(Vision)
import Vision
#endif
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Studio Vega Engine Errors

nonisolated enum StudioVegaEngineError: LocalizedError, Sendable {
    case bestShotFailed
    case soundRadarFailed
    case privacyShieldFailed
    case paceDirectorFailed
    case semanticAtlasFailed

    var errorDescription: String? {
        switch self {
        case .bestShotFailed:
            String(localized: "Unable to analyze burst photos and lens clarity.")
        case .soundRadarFailed:
            String(localized: "Unable to classify acoustic sound events.")
        case .privacyShieldFailed:
            String(localized: "Unable to complete privacy and metadata scan.")
        case .paceDirectorFailed:
            String(localized: "Unable to analyze video hook and pacing rhythm.")
        case .semanticAtlasFailed:
            String(localized: "Unable to map semantic document similarity.")
        }
    }
}

// MARK: - Shared Result Type

nonisolated struct StudioVegaEngineResult: Sendable {
    let output: StudioOutputFile
    let summaryText: String
    let companionText: String?
}

// MARK: - 1. Best-Shot Burst Curator & Lens Doctor (.bestshot.json)

nonisolated struct StudioBestShotCandidate: Identifiable, Hashable, Sendable {
    let id: String
    let rank: Int
    let filename: String
    let overallScore: Int // 0...100
    let aestheticScore: Int // 0...100
    let sharpnessScore: Int // 0...100
    let lensClarityScore: Int // 0...100
    let smudgeDetected: Bool
    let faceCount: Int
    let faceQualityScore: Int? // 0...100
    let isUtility: Bool
    let clusterID: Int
    let similarityToWinner: Int // 0...100
    let cameraSummary: String
    let accentHex: String
    let secondaryHex: String
    let badgeText: String
    let verdictNote: String
    let recommendedKeep: Bool
    let previewJPEGBase64: String?
}

nonisolated struct StudioBestShotDocument: Sendable {
    let title: String
    let sourceLabel: String
    let totalAnalyzed: Int
    let recommendedKeepCount: Int
    let duplicateCount: Int
    let smudgeWarningCount: Int
    let accentHex: String
    let secondaryHex: String
    let headline: String
    let tips: [String]
    let candidates: [StudioBestShotCandidate]
}

// MARK: - 2. Sound Event Radar & Acoustic Timeline (.soundradar.json)

nonisolated struct StudioSoundRadarEvent: Identifiable, Hashable, Sendable {
    let id: Int
    let label: String
    let identifier: String
    let category: String // "voice", "music", "ambient", "fx"
    let startSeconds: Double
    let endSeconds: Double
    let confidence: Double // 0...1
    let colorHex: String
}

nonisolated struct StudioSoundRadarSignature: Identifiable, Hashable, Sendable {
    let id: String
    let label: String
    let category: String
    let count: Int
    let totalSeconds: Double
    let peakConfidence: Double
    let colorHex: String
}

nonisolated struct StudioSoundRadarDocument: Sendable {
    let title: String
    let sourceLabel: String
    let durationSeconds: Double
    let environmentLabel: String
    let accentHex: String
    let secondaryHex: String
    let headline: String
    let summary: String
    let waveformBars: [Double] // 0...1
    let events: [StudioSoundRadarEvent]
    let signatures: [StudioSoundRadarSignature]
}

// MARK: - 3. Privacy & Forensics Shield (.privacyshield.json)

nonisolated struct StudioPrivacyFinding: Identifiable, Hashable, Sendable {
    let id: String
    let category: String // "location", "metadata", "pii", "visual"
    let severity: String // "high", "medium", "low"
    let label: String
    let maskedValue: String
    let rawValue: String
    let detail: String
    let scrubRecommended: Bool
}

nonisolated struct StudioPrivacyShieldDocument: Sendable {
    let title: String
    let fileKindLabel: String
    let fileSizeLabel: String
    let sha256Short: String
    let sourceLabel: String
    let safetyScore: Int // 0...100 (100 = cleanest)
    let riskLevel: String // "safe", "review", "sensitive"
    let hasGPS: Bool
    let latitude: Double?
    let longitude: Double?
    let faceCount: Int
    let barcodeCount: Int
    let accentHex: String
    let secondaryHex: String
    let headline: String
    let advice: String
    let recommendedScrubPrompt: String
    let findings: [StudioPrivacyFinding]
}

// MARK: - 4. Video Hook & Pacing Director (.pacedirector.json)

nonisolated struct StudioPaceFrameBeat: Identifiable, Hashable, Sendable {
    let id: Int
    let timeSeconds: Double
    let aestheticScore: Int // 0...100
    let visualChange: Double // 0...1 (normalized FeaturePrint delta)
    let audioEnergy: Double // 0...1
    let isSceneCut: Bool
    let isBestThumbnail: Bool
    let hasFace: Bool
    let hasTextOverlay: Bool
    let note: String
    let thumbnailJPEGBase64: String?
}

nonisolated struct StudioPaceDirectorDocument: Sendable {
    let title: String
    let sourceLabel: String
    let durationSeconds: Double
    let resolutionLabel: String
    let fpsLabel: String
    let isHDR: Bool
    let hookScore: Int // 0...100
    let pacingScore: Int // 0...100
    let pacingStyle: String // "Dynamic", "Balanced", "Cinematic", "Steady"
    let avgCutSeconds: Double
    let sceneCutCount: Int
    let bestThumbnailIndex: Int
    let accentHex: String
    let secondaryHex: String
    let headline: String
    let titleHooks: [String]
    let coachingTips: [String]
    let beats: [StudioPaceFrameBeat]
}

// MARK: - 5. Semantic Vault & Multi-Doc Atlas (.semanticatlas.json)

nonisolated struct StudioSemanticNode: Identifiable, Hashable, Sendable {
    let id: Int
    let title: String
    let subtitle: String
    let clusterID: Int
    let clusterName: String
    let clusterHex: String
    let wordCount: Int
    let languageCode: String
    let keywords: [String]
    let excerpt: String
    let x: Double // 0.12...0.88
    let y: Double // 0.12...0.88
}

nonisolated struct StudioSemanticEdge: Identifiable, Hashable, Sendable {
    let id: String
    let sourceID: Int
    let targetID: Int
    let similarity: Double // 0...1
    let isNearDuplicate: Bool
}

nonisolated struct StudioSemanticAtlasDocument: Sendable {
    let title: String
    let sourceLabel: String
    let embeddingEngineLabel: String
    let nodeCount: Int
    let clusterCount: Int
    let avgSimilarityPercent: Int
    let accentHex: String
    let secondaryHex: String
    let headline: String
    let digest: String
    let themes: [String]
    let gapsAndConflicts: [String]
    let nodes: [StudioSemanticNode]
    let edges: [StudioSemanticEdge]
}

// MARK: - Foundation Models Guided Generation Schemas

#if canImport(FoundationModels)
@available(macOS 26.0, iOS 26.0, *)
@Generable
private nonisolated struct VegaBestShotInsight {
    @Guide(description: "One crisp headline summarizing the best photo pick and optical quality.")
    var headline: String
    @Guide(description: "Three concise, practical photo culling or camera tips.")
    var tips: [String]
}

@available(macOS 26.0, iOS 26.0, *)
@Generable
private nonisolated struct VegaSoundRadarInsight {
    @Guide(description: "Short 2-3 word environment label like 'Acoustic Studio' or 'Street Cafe'.")
    var environment: String
    @Guide(description: "One evocative sentence describing the audio soundscape.")
    var headline: String
    @Guide(description: "Two concise sentences summarizing sound events and editorial cues.")
    var summary: String
}

@available(macOS 26.0, iOS 26.0, *)
@Generable
private nonisolated struct VegaPrivacyInsight {
    @Guide(description: "One crisp sharing-safety verdict headline.")
    var headline: String
    @Guide(description: "One to two practical sentences advising what to strip before sharing.")
    var advice: String
}

@available(macOS 26.0, iOS 26.0, *)
@Generable
private nonisolated struct VegaPaceInsight {
    @Guide(description: "One crisp coaching headline evaluating the opening 3-second hook and rhythm.")
    var headline: String
    @Guide(description: "Three catchy, short title or opening-hook ideas.")
    var titleHooks: [String]
    @Guide(description: "Three concrete pacing or editing recommendations.")
    var tips: [String]
}

@available(macOS 26.0, iOS 26.0, *)
@Generable
private nonisolated struct VegaAtlasInsight {
    @Guide(description: "One concise headline synthesizing the document collection.")
    var headline: String
    @Guide(description: "Two-sentence executive digest highlighting how the documents connect.")
    var digest: String
    @Guide(description: "Two to four short cross-cutting theme labels.")
    var themes: [String]
    @Guide(description: "Two to three notable overlaps, gaps, or potential contradictions across sources.")
    var gaps: [String]
}
#endif

// MARK: - Studio Vega Apple Engines

nonisolated enum StudioVegaAppleEngines {

    // MARK: - Shared Utilities

    private static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "heic", "heif", "webp", "tif", "tiff", "bmp", "gif",
        "dng", "cr2", "cr3", "nef", "arw", "raf", "orf", "rw2"
    ]
    private static let videoExtensions: Set<String> = [
        "mp4", "mov", "m4v", "mkv", "webm", "avi", "mts", "m2ts", "ts", "3gp"
    ]
    private static let audioExtensions: Set<String> = [
        "m4a", "mp3", "wav", "aif", "aiff", "flac", "caf", "aac", "ogg", "opus", "m4r"
    ]
    private static let textExtensions: Set<String> = [
        "txt", "md", "markdown", "json", "csv", "tsv", "xml", "yaml", "yml", "html", "htm",
        "swift", "py", "js", "ts", "tsx", "jsx", "rs", "go", "java", "kt", "c", "cpp", "h",
        "sql", "srt", "vtt", "lrc", "log", "rtf", "toml", "ini", "css", "sh", "graphql", "proto"
    ]

    private static func prefersKorean(topic: String?, sampleText: String = "") -> Bool {
        let combined = "\(topic ?? "") \(sampleText.prefix(200))"
        if combined.unicodeScalars.contains(where: { (0xAC00...0xD7A3).contains($0.value) || (0x3131...0x318E).contains($0.value) }) {
            return true
        }
        return Locale.preferredLanguages.first?.lowercased().hasPrefix("ko") == true && (topic?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    private static func makeTempOutputURL(baseName: String, ext: String) -> URL {
        let cleaned = baseName
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let safeBase = cleaned.isEmpty ? "StudioVega" : String(cleaned.prefix(44))
        let unique = "\(safeBase)_\(UUID().uuidString.prefix(6)).\(ext)"
        return FileManager.default.temporaryDirectory.appendingPathComponent(unique)
    }

    private static func makeOutputFile(url: URL, displayFilename: String) -> StudioOutputFile {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
        return StudioOutputFile(
            url: url,
            filename: displayFilename,
            sizeBytes: size,
            fileExtension: url.pathExtension.lowercased()
        )
    }

    private static func loadCGImageThumbnail(from url: URL, maxPixelSize: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
            ?? CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    private static func encodeCGImageToJPEG(_ cgImage: CGImage, maxDimension: CGFloat, quality: CGFloat = 0.72) -> Data? {
        let resized = resizeCGImage(cgImage, maxDimension: maxDimension)
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        let opts: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        CGImageDestinationAddImage(dest, resized, opts as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    private static func resizeCGImage(_ cgImage: CGImage, maxDimension: CGFloat) -> CGImage {
        let w = CGFloat(cgImage.width)
        let h = CGFloat(cgImage.height)
        let maxSide = max(w, h)
        guard maxSide > maxDimension, maxSide > 0 else { return cgImage }
        let scale = maxDimension / maxSide
        let nw = max(1, Int((w * scale).rounded()))
        let nh = max(1, Int((h * scale).rounded()))
        guard let ctx = CGContext(
            data: nil,
            width: nw,
            height: nh,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return cgImage }
        ctx.interpolationQuality = .high
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: nw, height: nh))
        return ctx.makeImage() ?? cgImage
    }

    private static func extractDominantHexPair(from cgImage: CGImage, fallbackPrimary: String, fallbackSecondary: String) -> (primary: String, secondary: String) {
        let side = 24
        var rgba = [UInt8](repeating: 0, count: side * side * 4)
        guard let ctx = CGContext(
            data: &rgba,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return (fallbackPrimary, fallbackSecondary)
        }
        ctx.interpolationQuality = .medium
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))

        var buckets: [Int: (r: Double, g: Double, b: Double, weight: Double)] = [:]
        for i in stride(from: 0, to: rgba.count, by: 4) {
            let a = Double(rgba[i + 3]) / 255.0
            guard a > 0.4 else { continue }
            let r = Double(rgba[i]) / 255.0
            let g = Double(rgba[i + 1]) / 255.0
            let b = Double(rgba[i + 2]) / 255.0
            let maxC = max(r, max(g, b))
            let minC = min(r, min(g, b))
            let sat = maxC > 0 ? (maxC - minC) / maxC : 0
            let luma = 0.299 * r + 0.587 * g + 0.114 * b
            guard luma > 0.10 && luma < 0.92 else { continue }
            let weight = 0.35 + sat * 2.4
            let key = (Int(r * 5) << 8) | (Int(g * 5) << 4) | Int(b * 5)
            let cur = buckets[key] ?? (0, 0, 0, 0)
            buckets[key] = (cur.r + r * weight, cur.g + g * weight, cur.b + b * weight, cur.weight + weight)
        }

        let ranked = buckets.values
            .filter { $0.weight > 0 }
            .sorted { $0.weight > $1.weight }
            .map { (r: $0.r / $0.weight, g: $0.g / $0.weight, b: $0.b / $0.weight) }

        func toHex(_ c: (r: Double, g: Double, b: Double)) -> String {
            let ri = min(255, max(0, Int((c.r * 255).rounded())))
            let gi = min(255, max(0, Int((c.g * 255).rounded())))
            let bi = min(255, max(0, Int((c.b * 255).rounded())))
            return String(format: "#%02X%02X%02X", ri, gi, bi)
        }

        guard let first = ranked.first else {
            return (fallbackPrimary, fallbackSecondary)
        }
        let second = ranked.dropFirst().first { c in
            let dr = c.r - first.r, dg = c.g - first.g, db = c.b - first.b
            return sqrt(dr * dr + dg * dg + db * db) > 0.24
        } ?? ranked.dropFirst().first

        return (toHex(first), second.map(toHex) ?? fallbackSecondary)
    }

    /// Computes normalized sharpness (0...100) using Accelerate vDSP Laplacian variance on a 128×128 luminance grid.
    private static func computeLaplacianSharpness(from cgImage: CGImage) -> Int {
        let w = 128
        let h = 128
        var gray = [UInt8](repeating: 0, count: w * h)
        guard let ctx = CGContext(
            data: &gray,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return 68 }
        ctx.interpolationQuality = .high
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))

        var floats = [Float](repeating: 0, count: w * h)
        vDSP_vfltu8(gray, 1, &floats, 1, vDSP_Length(w * h))

        var lap = [Float](repeating: 0, count: (w - 2) * (h - 2))
        var outIdx = 0
        for y in 1..<(h - 1) {
            let row = y * w
            for x in 1..<(w - 1) {
                let c = floats[row + x]
                let sumN = floats[row + x - 1] + floats[row + x + 1] + floats[row - w + x] + floats[row + w + x]
                lap[outIdx] = sumN - 4.0 * c
                outIdx += 1
            }
        }
        var mean: Float = 0
        var meanSq: Float = 0
        vDSP_meanv(lap, 1, &mean, vDSP_Length(lap.count))
        vDSP_measqv(lap, 1, &meanSq, vDSP_Length(lap.count))
        let variance = max(0, Double(meanSq - mean * mean))
        let normalized = log10(1.0 + variance) / 3.45
        return min(99, max(18, Int((normalized * 100.0).rounded())))
    }

    private static func extractEXIFSummary(from url: URL) -> String {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else {
            return ""
        }
        var parts: [String] = []
        if let pw = props[kCGImagePropertyPixelWidth] as? Int,
           let ph = props[kCGImagePropertyPixelHeight] as? Int {
            parts.append("\(pw)×\(ph)")
        }
        if let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            if let fNum = exif[kCGImagePropertyExifFNumber] as? Double, fNum > 0 {
                parts.append(String(format: "ƒ/%.1f", fNum))
            }
            if let exp = exif[kCGImagePropertyExifExposureTime] as? Double, exp > 0 {
                if exp < 1 {
                    parts.append("1/\(max(1, Int((1.0 / exp).rounded())))s")
                } else {
                    parts.append(String(format: "%.1fs", exp))
                }
            }
            if let isos = exif[kCGImagePropertyExifISOSpeedRatings] as? [Int], let iso = isos.first {
                parts.append("ISO \(iso)")
            }
        }
        return parts.joined(separator: " · ")
    }

    /// Reads an array of normalized audio RMS bars (0...1) from any audio or video URL using AVAssetReader + Accelerate vDSP.
    private static func readAudioWaveformBars(from url: URL, barCount: Int) async -> (bars: [Double], duration: Double) {
        let asset = AVURLAsset(url: url)
        let durSec = (try? await asset.load(.duration).seconds).flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? 0
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first else {
            return (Array(repeating: 0.18, count: barCount), durSec)
        }
        return await Task.detached(priority: .userInitiated) {
            guard let reader = try? AVAssetReader(asset: asset) else {
                return (Array(repeating: 0.25, count: barCount), durSec)
            }
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 16_000,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsNonInterleaved: false
            ]
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else {
                return (Array(repeating: 0.25, count: barCount), durSec)
            }
            reader.add(output)
            guard reader.startReading() else {
                return (Array(repeating: 0.25, count: barCount), durSec)
            }

            var bucketSumSq = [Double](repeating: 0, count: barCount)
            var bucketCount = [Int](repeating: 0, count: barCount)
            let estTotalSamples = max(16_000, Int(max(durSec, 1.0) * 16_000))
            let maxSamplesToRead = 16_000 * 300 // Cap at 5 minutes for snappy UX
            var sampleOffset = 0

            while reader.status == .reading && sampleOffset < maxSamplesToRead {
                guard let sampleBuffer = output.copyNextSampleBuffer(),
                      let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else {
                    break
                }
                let byteLen = CMBlockBufferGetDataLength(blockBuffer)
                let floatCount = byteLen / MemoryLayout<Float>.size
                guard floatCount > 0 else { continue }
                var chunk = [Float](repeating: 0, count: floatCount)
                CMBlockBufferCopyDataBytes(blockBuffer, atOffset: 0, dataLength: floatCount * MemoryLayout<Float>.size, destination: &chunk)

                var rms: Float = 0
                vDSP_rmsqv(chunk, 1, &rms, vDSP_Length(floatCount))
                let denom = max(1, min(estTotalSamples, maxSamplesToRead))
                let midSample = sampleOffset + floatCount / 2
                let bIdx = min(barCount - 1, max(0, (midSample * barCount) / denom))
                bucketSumSq[bIdx] += Double(rms * rms)
                bucketCount[bIdx] += 1
                sampleOffset += floatCount
            }
            reader.cancelReading()

            var rawBars = [Double](repeating: 0, count: barCount)
            for i in 0..<barCount {
                if bucketCount[i] > 0 {
                    rawBars[i] = sqrt(bucketSumSq[i] / Double(bucketCount[i]))
                } else if i > 0 {
                    rawBars[i] = rawBars[i - 1] * 0.6
                }
            }
            let peak = max(rawBars.max() ?? 0.001, 0.001)
            let normalized = rawBars.map { min(1.0, max(0.08, pow($0 / peak, 0.72))) }
            let actualDur = durSec > 0 ? durSec : Double(sampleOffset) / 16_000.0
            return (normalized, actualDur)
        }.value
    }

    private static func extractPlainText(from url: URL, maxChars: Int = 18_000) async -> String {
        let ext = url.pathExtension.lowercased()
        if ext == "pdf" {
            let directText: String = await Task.detached(priority: .utility) {
                guard let doc = PDFDocument(url: url) else { return "" }
                var buffer = ""
                let limit = min(doc.pageCount, 18)
                for idx in 0..<limit {
                    if let s = doc.page(at: idx)?.string {
                        buffer.append(s)
                        buffer.append("\n")
                    }
                    if buffer.count >= maxChars { break }
                }
                return buffer.trimmingCharacters(in: .whitespacesAndNewlines)
            }.value
            if directText.count >= 40 {
                return String(directText.prefix(maxChars))
            }
            // Fallback: Vision OCR on first 2 scanned PDF pages
            #if canImport(Vision)
            return await Task.detached(priority: .utility) {
                guard let doc = PDFDocument(url: url) else { return "" }
                var out = ""
                for idx in 0..<min(doc.pageCount, 2) {
                    guard let page = doc.page(at: idx) else { continue }
                    let bounds = page.bounds(for: .mediaBox)
                    let scale = min(1400 / max(bounds.width, 1), 1400 / max(bounds.height, 1), 2.0)
                    let w = max(1, Int(bounds.width * scale))
                    let h = max(1, Int(bounds.height * scale))
                    guard let ctx = CGContext(
                        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                    ) else { continue }
                    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
                    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
                    ctx.scaleBy(x: scale, y: scale)
                    page.draw(with: .mediaBox, to: ctx)
                    guard let cg = ctx.makeImage() else { continue }
                    let req = VNRecognizeTextRequest()
                    req.recognitionLevel = .accurate
                    let handler = VNImageRequestHandler(cgImage: cg, options: [:])
                    try? handler.perform([req])
                    let lines = (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                    out.append(lines.joined(separator: "\n") + "\n")
                }
                return String(out.prefix(maxChars)).trimmingCharacters(in: .whitespacesAndNewlines)
            }.value
            #else
            return directText
            #endif
        }

        if imageExtensions.contains(ext) {
            #if canImport(Vision)
            guard let cg = loadCGImageThumbnail(from: url, maxPixelSize: 1400) else { return "" }
            return await Task.detached(priority: .utility) {
                let req = VNRecognizeTextRequest()
                req.recognitionLevel = .accurate
                let handler = VNImageRequestHandler(cgImage: cg, options: [:])
                try? handler.perform([req])
                let text = (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
                return String(text.prefix(maxChars)).trimmingCharacters(in: .whitespacesAndNewlines)
            }.value
            #else
            return ""
            #endif
        }

        if let data = try? Data(contentsOf: url, options: .mappedIfSafe),
           let s = String(data: data.prefix(maxChars * 4), encoding: .utf8) ?? String(data: data.prefix(maxChars * 4), encoding: .utf16) {
            return String(s.prefix(maxChars)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ""
    }

    private static func formatTimestamp(_ seconds: Double) -> String {
        let clamped = max(0, Int(seconds.rounded(.down)))
        let m = clamped / 60
        let s = clamped % 60
        return String(format: "%d:%02d", m, s)
    }

    private static func formatSRTTime(_ seconds: Double) -> String {
        let clamped = max(0, seconds)
        let totalMS = Int((clamped * 1000).rounded())
        let h = totalMS / 3_600_000
        let m = (totalMS % 3_600_000) / 60_000
        let s = (totalMS % 60_000) / 1000
        let ms = totalMS % 1000
        return String(format: "%02d:%02d:%02d,%03d", h, m, s, ms)
    }

    // MARK: - 1. Best-Shot Burst Curator & Lens Doctor (.bestshot.json)

    static func parseBestShot(from url: URL) -> StudioBestShotDocument? {
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (root["schema"] as? String) == "studio.vega.bestshot.v1" else {
            return nil
        }
        let rawList = root["candidates"] as? [[String: Any]] ?? []
        let candidates: [StudioBestShotCandidate] = rawList.enumerated().map { idx, item in
            StudioBestShotCandidate(
                id: item["id"] as? String ?? "shot-\(idx)",
                rank: item["rank"] as? Int ?? (idx + 1),
                filename: item["filename"] as? String ?? "Shot \(idx + 1)",
                overallScore: item["overallScore"] as? Int ?? 75,
                aestheticScore: item["aestheticScore"] as? Int ?? 75,
                sharpnessScore: item["sharpnessScore"] as? Int ?? 75,
                lensClarityScore: item["lensClarityScore"] as? Int ?? 92,
                smudgeDetected: item["smudgeDetected"] as? Bool ?? false,
                faceCount: item["faceCount"] as? Int ?? 0,
                faceQualityScore: item["faceQualityScore"] as? Int,
                isUtility: item["isUtility"] as? Bool ?? false,
                clusterID: item["clusterID"] as? Int ?? 1,
                similarityToWinner: item["similarityToWinner"] as? Int ?? (idx == 0 ? 100 : 60),
                cameraSummary: item["cameraSummary"] as? String ?? "",
                accentHex: item["accentHex"] as? String ?? "#F59E0B",
                secondaryHex: item["secondaryHex"] as? String ?? "#06B6D4",
                badgeText: item["badgeText"] as? String ?? "",
                verdictNote: item["verdictNote"] as? String ?? "",
                recommendedKeep: item["recommendedKeep"] as? Bool ?? (idx == 0),
                previewJPEGBase64: item["previewJPEGBase64"] as? String
            )
        }
        guard !candidates.isEmpty else { return nil }
        return StudioBestShotDocument(
            title: root["title"] as? String ?? "Best-Shot Curator",
            sourceLabel: root["sourceLabel"] as? String ?? "Vision 26 · Lens Doctor",
            totalAnalyzed: root["totalAnalyzed"] as? Int ?? candidates.count,
            recommendedKeepCount: root["recommendedKeepCount"] as? Int ?? candidates.filter(\.recommendedKeep).count,
            duplicateCount: root["duplicateCount"] as? Int ?? 0,
            smudgeWarningCount: root["smudgeWarningCount"] as? Int ?? candidates.filter(\.smudgeDetected).count,
            accentHex: root["accentHex"] as? String ?? "#F59E0B",
            secondaryHex: root["secondaryHex"] as? String ?? "#EC4899",
            headline: root["headline"] as? String ?? "",
            tips: root["tips"] as? [String] ?? [],
            candidates: candidates
        )
    }

    static func generateBestShotMarkdown(for doc: StudioBestShotDocument, keptIDs: Set<String>) -> String {
        var lines: [String] = [
            "# \(doc.title)",
            "",
            "> \(doc.headline)",
            "",
            "| Rank | Photo | Score | Aesthetics | Sharpness | Lens Clarity | Status |",
            "|---:|---|---:|---:|---:|---:|---|"
        ]
        for c in doc.candidates {
            let kept = keptIDs.contains(c.id) ? "Keep" : "Cull"
            let smudgeTag = c.smudgeDetected ? " (Smudge)" : ""
            lines.append("| #\(c.rank) | \(c.filename) | \(c.overallScore) | \(c.aestheticScore) | \(c.sharpnessScore) | \(c.lensClarityScore)\(smudgeTag) | \(kept) |")
        }
        if !doc.tips.isEmpty {
            lines.append("")
            lines.append("## Optical Tips")
            for tip in doc.tips {
                lines.append("- \(tip)")
            }
        }
        return lines.joined(separator: "\n")
    }

    static func createOrInspectBestShot(_ files: [URL], promptTopic: String?) async throws -> StudioVegaEngineResult {
        if let existing = files.first(where: { $0.lastPathComponent.lowercased().hasSuffix(".bestshot.json") }),
           let parsed = parseBestShot(from: existing) {
            return StudioVegaEngineResult(
                output: makeOutputFile(url: existing, displayFilename: existing.lastPathComponent),
                summaryText: String(localized: "Loaded Best-Shot Curator: \(parsed.totalAnalyzed) photo(s), \(parsed.recommendedKeepCount) top pick(s)."),
                companionText: nil
            )
        }

        let isKorean = prefersKorean(topic: promptTopic)
        let imageURLs = Array(files.filter { imageExtensions.contains($0.pathExtension.lowercased()) }.prefix(12))

        struct RawScoredShot: Sendable {
            let id: String
            let filename: String
            let overall: Int
            let aesthetic: Int
            let sharpness: Int
            let lensClarity: Int
            let smudgeDetected: Bool
            let faceCount: Int
            let faceQuality: Int?
            let isUtility: Bool
            let cameraSummary: String
            let accentHex: String
            let secondaryHex: String
            let previewB64: String?
            #if canImport(Vision)
            let featurePrint: FeaturePrintObservation?
            #endif
        }

        var scored: [RawScoredShot] = []

        for (index, imgURL) in imageURLs.enumerated() {
            guard let cg = loadCGImageThumbnail(from: imgURL, maxPixelSize: 720) else { continue }
            let sharpness = computeLaplacianSharpness(from: cg)
            let palette = extractDominantHexPair(from: cg, fallbackPrimary: "#F59E0B", fallbackSecondary: "#06B6D4")
            let exifSummary = extractEXIFSummary(from: imgURL)
            let jpegB64 = encodeCGImageToJPEG(cg, maxDimension: 420, quality: 0.72)?.base64EncodedString()

            var aesthetic = sharpness
            var isUtility = false
            var lensClarity = 94
            var smudgeDetected = false
            var faceCount = 0
            var faceQuality: Int? = nil
            #if canImport(Vision)
            var featurePrint: FeaturePrintObservation? = nil

            do {
                let aesObs = try await CalculateImageAestheticsScoresRequest().perform(on: cg)
                aesthetic = min(99, max(18, Int((((Double(aesObs.overallScore) + 1.0) * 0.5) * 100.0).rounded())))
                isUtility = aesObs.isUtility
            } catch {
                aesthetic = min(94, max(42, sharpness))
            }

            do {
                let smudgeObs = try await DetectLensSmudgeRequest().perform(on: cg)
                let conf = min(1.0, max(0.0, Double(smudgeObs.confidence)))
                lensClarity = min(99, max(12, Int(((1.0 - conf) * 100.0).rounded())))
                smudgeDetected = conf >= 0.42
            } catch {
                lensClarity = 92
            }

            do {
                let faces = try await DetectFaceCaptureQualityRequest().perform(on: cg)
                faceCount = faces.count
                let scores = faces.compactMap { $0.captureQuality?.score }
                if !scores.isEmpty {
                    let avg = Double(scores.reduce(0, +)) / Double(scores.count)
                    faceQuality = min(99, max(15, Int((avg * 100.0).rounded())))
                }
            } catch {
                faceCount = 0
            }

            featurePrint = try? await GenerateImageFeaturePrintRequest().perform(on: cg)
            #endif

            let rawScore: Double
            if let fq = faceQuality, faceCount > 0 {
                rawScore = Double(aesthetic) * 0.36 + Double(fq) * 0.28 + Double(sharpness) * 0.22 + Double(lensClarity) * 0.14
            } else {
                rawScore = Double(aesthetic) * 0.46 + Double(sharpness) * 0.34 + Double(lensClarity) * 0.20
            }
            let utilityPenalty = isUtility ? 12.0 : 0.0
            let overall = min(99, max(15, Int((rawScore - utilityPenalty).rounded())))

            #if canImport(Vision)
            scored.append(RawScoredShot(
                id: "shot-\(index + 1)",
                filename: imgURL.lastPathComponent,
                overall: overall,
                aesthetic: aesthetic,
                sharpness: sharpness,
                lensClarity: lensClarity,
                smudgeDetected: smudgeDetected,
                faceCount: faceCount,
                faceQuality: faceQuality,
                isUtility: isUtility,
                cameraSummary: exifSummary,
                accentHex: palette.primary,
                secondaryHex: palette.secondary,
                previewB64: jpegB64,
                featurePrint: featurePrint
            ))
            #else
            scored.append(RawScoredShot(
                id: "shot-\(index + 1)",
                filename: imgURL.lastPathComponent,
                overall: overall,
                aesthetic: aesthetic,
                sharpness: sharpness,
                lensClarity: lensClarity,
                smudgeDetected: smudgeDetected,
                faceCount: faceCount,
                faceQuality: faceQuality,
                isUtility: isUtility,
                cameraSummary: exifSummary,
                accentHex: palette.primary,
                secondaryHex: palette.secondary,
                previewB64: jpegB64
            ))
            #endif
        }

        var candidates: [StudioBestShotCandidate] = []
        var duplicateCount = 0
        var sourceLabel = "Vision 26 · Lens Smudge · FeaturePrint"
        let title: String

        if !scored.isEmpty {
            let sorted = scored.sorted { $0.overall > $1.overall }
            #if canImport(Vision)
            var clusterReps: [(id: Int, fp: FeaturePrintObservation?)] = []
            let winnerFP = sorted.first?.featurePrint
            #endif

            for (idx, shot) in sorted.enumerated() {
                var clusterID = idx + 1
                var simToWinner = idx == 0 ? 100 : 52

                #if canImport(Vision)
                if let fp = shot.featurePrint {
                    if let wfp = winnerFP, idx > 0, let dist = try? wfp.distance(to: fp) {
                        simToWinner = min(99, max(10, Int(((1.0 - min(dist / 1.45, 0.90)) * 100.0).rounded())))
                    }
                    if let match = clusterReps.first(where: { rep in
                        guard let rfp = rep.fp, let d = try? rfp.distance(to: fp) else { return false }
                        return d < 0.48
                    }) {
                        clusterID = match.id
                        duplicateCount += 1
                    } else {
                        let newID = clusterReps.count + 1
                        clusterID = newID
                        clusterReps.append((newID, fp))
                    }
                }
                #endif

                let isClusterLeader = !candidates.contains(where: { $0.clusterID == clusterID })
                let keep = idx == 0 || (isClusterLeader && shot.overall >= 65 && !shot.smudgeDetected)
                let badge: String
                if idx == 0 {
                    badge = isKorean ? "베스트 샷" : "Top Pick"
                } else if shot.smudgeDetected {
                    badge = isKorean ? "렌즈 얼룩" : "Lens Smudge"
                } else if !isClusterLeader {
                    badge = isKorean ? "유사 중복" : "Near Duplicate"
                } else if shot.sharpness < 42 {
                    badge = isKorean ? "약간 흔들림" : "Soft Focus"
                } else {
                    badge = isKorean ? "보관 추천" : "Alternate"
                }

                let note: String
                if idx == 0 {
                    note = isKorean
                        ? "미학 \(shot.aesthetic) · 선명도 \(shot.sharpness) · 렌즈 청결도 \(shot.lensClarity)%로 가장 균형이 뛰어납니다."
                        : "Balanced standout with \(shot.aesthetic) aesthetics, \(shot.sharpness) sharpness, and \(shot.lensClarity)% lens clarity."
                } else if shot.smudgeDetected {
                    note = isKorean
                        ? "Vision 26이 렌즈 얼룩/흐림을 감지했습니다(\(shot.lensClarity)%). 촬영 전 렌즈를 닦는 것이 좋습니다."
                        : "Vision 26 detected optical haze or lens smudge (\(shot.lensClarity)% clarity)."
                } else if !isClusterLeader {
                    note = isKorean
                        ? "그룹 #\(clusterID)의 유사 컷입니다(1위 대비 유사도 \(simToWinner)%). 용량 절약을 위해 정리해 보세요."
                        : "Similar frame in cluster #\(clusterID) (\(simToWinner)% similarity to winner)."
                } else {
                    note = isKorean
                        ? "독립적인 구도의 대안 컷입니다. 선명도 \(shot.sharpness), 렌즈 청결도 \(shot.lensClarity)%."
                        : "Distinct alternate angle with \(shot.sharpness) sharpness and \(shot.lensClarity)% lens clarity."
                }

                candidates.append(StudioBestShotCandidate(
                    id: shot.id,
                    rank: idx + 1,
                    filename: shot.filename,
                    overallScore: shot.overall,
                    aestheticScore: shot.aesthetic,
                    sharpnessScore: shot.sharpness,
                    lensClarityScore: shot.lensClarity,
                    smudgeDetected: shot.smudgeDetected,
                    faceCount: shot.faceCount,
                    faceQualityScore: shot.faceQuality,
                    isUtility: shot.isUtility,
                    clusterID: clusterID,
                    similarityToWinner: simToWinner,
                    cameraSummary: shot.cameraSummary,
                    accentHex: shot.accentHex,
                    secondaryHex: shot.secondaryHex,
                    badgeText: badge,
                    verdictNote: note,
                    recommendedKeep: keep,
                    previewJPEGBase64: shot.previewB64
                ))
            }
            title = sorted.count == 1
                ? sorted[0].filename
                : (isKorean ? "연사 베스트 샷 선별 (\(sorted.count)장)" : "Burst Best-Shot Review (\(sorted.count))")
        } else {
            sourceLabel = "Vision 26 Preview · Attach Photos"
            title = isKorean ? "연사 베스트 샷 · 렌즈 닥터" : "Best-Shot Burst Curator"
            duplicateCount = 1
            candidates = [
                StudioBestShotCandidate(
                    id: "demo-1", rank: 1, filename: "IMG_4821_GoldenHour.HEIC",
                    overallScore: 94, aestheticScore: 95, sharpnessScore: 92, lensClarityScore: 98,
                    smudgeDetected: false, faceCount: 1, faceQualityScore: 93, isUtility: false,
                    clusterID: 1, similarityToWinner: 100, cameraSummary: "4032×3024 · ƒ/1.8 · 1/1200s · ISO 64",
                    accentHex: "#F59E0B", secondaryHex: "#EC4899",
                    badgeText: isKorean ? "베스트 샷" : "Top Pick",
                    verdictNote: isKorean ? "가장 또렷한 시선과 깨끗한 렌즈 투과도를 기록한 대표 컷입니다." : "Crispest expression, balanced exposure, and spotless lens optics.",
                    recommendedKeep: true, previewJPEGBase64: nil
                ),
                StudioBestShotCandidate(
                    id: "demo-2", rank: 2, filename: "IMG_4822_GoldenHour.HEIC",
                    overallScore: 81, aestheticScore: 84, sharpnessScore: 76, lensClarityScore: 97,
                    smudgeDetected: false, faceCount: 1, faceQualityScore: 78, isUtility: false,
                    clusterID: 1, similarityToWinner: 91, cameraSummary: "4032×3024 · ƒ/1.8 · 1/1000s · ISO 64",
                    accentHex: "#FB923C", secondaryHex: "#6366F1",
                    badgeText: isKorean ? "유사 중복" : "Near Duplicate",
                    verdictNote: isKorean ? "1위 컷과 91% 유사한 연사 컷입니다. 정리 대상으로 추천됩니다." : "91% visually similar to Top Pick; safe candidate to cull.",
                    recommendedKeep: false, previewJPEGBase64: nil
                ),
                StudioBestShotCandidate(
                    id: "demo-3", rank: 3, filename: "IMG_4829_StreetCafe.HEIC",
                    overallScore: 74, aestheticScore: 82, sharpnessScore: 78, lensClarityScore: 51,
                    smudgeDetected: true, faceCount: 0, faceQualityScore: nil, isUtility: false,
                    clusterID: 2, similarityToWinner: 38, cameraSummary: "4032×3024 · ƒ/2.2 · 1/120s · ISO 250",
                    accentHex: "#06B6D4", secondaryHex: "#8B5CF6",
                    badgeText: isKorean ? "렌즈 얼룩" : "Lens Smudge",
                    verdictNote: isKorean ? "하이라이트 주변 지문 번짐이 감지되었습니다. 사진 첨부 시 실제 측정됩니다." : "Simulated optical smudge alert — attach real photos for live Vision 26 scoring.",
                    recommendedKeep: false, previewJPEGBase64: nil
                )
            ]
        }

        let keepCount = candidates.filter(\.recommendedKeep).count
        let smudgeCount = candidates.filter(\.smudgeDetected).count
        let winner = candidates[0]
        var headline = isKorean
            ? "'\(winner.filename)'이(가) \(winner.overallScore)점으로 1위입니다 · 보관 추천 \(keepCount)/\(candidates.count)장"
            : "\(winner.filename) leads at \(winner.overallScore)/100 · Keep \(keepCount) of \(candidates.count)"
        var tips: [String] = isKorean ? [
            smudgeCount > 0 ? "렌즈 얼룩 의심 컷 \(smudgeCount)장 감지: 극세사 천으로 렌즈를 닦으면 야간 플레어가 줄어듭니다." : "모든 컷의 렌즈 청결도가 우수합니다(평균 \(candidates.map(\.lensClarityScore).reduce(0, +) / max(1, candidates.count))%).",
            duplicateCount > 0 ? "FeaturePrint 유사 컷 \(duplicateCount)장을 정리하면 저장 공간을 깔끔하게 확보할 수 있습니다." : "각 컷이 서로 다른 구도를 담아 독립적인 보관 가치가 있습니다.",
            "1위 컷을 'Studio에서 계속하기'로 넘겨 WebP/HEIC 최적화나 3D LUT 보정을 이어가세요."
        ] : [
            smudgeCount > 0 ? "\(smudgeCount) shot(s) flagged for optical lens smudge — wipe the camera glass to recover micro-contrast." : "Clean optics across all frames (avg \(candidates.map(\.lensClarityScore).reduce(0, +) / max(1, candidates.count))% clarity).",
            duplicateCount > 0 ? "Cull \(duplicateCount) near-duplicate frame(s) detected by Vision FeaturePrint to reclaim storage." : "Each frame captures a distinct composition with low redundancy.",
            "Compare any alternate shot side-by-side or refine the winner directly inside Studio."
        ]

        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            do {
                let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(
                    instructions: "You are an Apple photography editor. Respond in \(isKorean ? "Korean" : "English") with a crisp, friendly tone."
                )
                let telemetry = candidates.prefix(6).map {
                    "#\($0.rank) \($0.filename): overall \($0.overallScore), aes \($0.aestheticScore), sharp \($0.sharpnessScore), lens \($0.lensClarityScore)%, smudge=\($0.smudgeDetected), faces=\($0.faceCount), simToWinner=\($0.similarityToWinner)%"
                }.joined(separator: "\n")
                let response = try await session.respond(
                    to: "Summarize this Vision 26 burst photo curation:\n\(telemetry)\nDuplicates: \(duplicateCount), Smudge warnings: \(smudgeCount)",
                    generating: VegaBestShotInsight.self
                )
                if !response.content.headline.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    headline = response.content.headline.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                let cleanedTips = response.content.tips.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                if !cleanedTips.isEmpty { tips = Array(cleanedTips.prefix(3)) }
            } catch {
                // Keep deterministic Vision verdict
            }
        }
        #endif

        let payload: [String: Any] = [
            "schema": "studio.vega.bestshot.v1",
            "title": title,
            "sourceLabel": sourceLabel,
            "totalAnalyzed": candidates.count,
            "recommendedKeepCount": keepCount,
            "duplicateCount": duplicateCount,
            "smudgeWarningCount": smudgeCount,
            "accentHex": winner.accentHex,
            "secondaryHex": winner.secondaryHex,
            "headline": headline,
            "tips": tips,
            "candidates": candidates.map { c in
                var dict: [String: Any] = [
                    "id": c.id,
                    "rank": c.rank,
                    "filename": c.filename,
                    "overallScore": c.overallScore,
                    "aestheticScore": c.aestheticScore,
                    "sharpnessScore": c.sharpnessScore,
                    "lensClarityScore": c.lensClarityScore,
                    "smudgeDetected": c.smudgeDetected,
                    "faceCount": c.faceCount,
                    "isUtility": c.isUtility,
                    "clusterID": c.clusterID,
                    "similarityToWinner": c.similarityToWinner,
                    "cameraSummary": c.cameraSummary,
                    "accentHex": c.accentHex,
                    "secondaryHex": c.secondaryHex,
                    "badgeText": c.badgeText,
                    "verdictNote": c.verdictNote,
                    "recommendedKeep": c.recommendedKeep
                ]
                if let fq = c.faceQualityScore { dict["faceQualityScore"] = fq }
                if let b64 = c.previewJPEGBase64 { dict["previewJPEGBase64"] = b64 }
                return dict
            }
        ]

        let jsonData = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted])
        let base = imageURLs.first?.deletingPathExtension().lastPathComponent ?? "BestShotCurator"
        let outURL = makeTempOutputURL(baseName: base, ext: "bestshot.json")
        try jsonData.write(to: outURL, options: .atomic)

        return StudioVegaEngineResult(
            output: makeOutputFile(url: outURL, displayFilename: "\(base).bestshot.json"),
            summaryText: headline,
            companionText: nil
        )
    }

    // MARK: - 2. Sound Event Radar & Acoustic Timeline (.soundradar.json)

    private static func soundCategory(for identifier: String) -> (category: String, colorHex: String) {
        let lower = identifier.lowercased()
        let voiceKeys = ["speech", "talk", "voice", "sing", "laughter", "giggle", "chuckle", "whisper", "scream", "shout", "cough", "sneeze", "applause", "cheer", "crowd", "chatter", "cry", "baby", "conversation", "narration"]
        if voiceKeys.contains(where: { lower.contains($0) }) {
            return ("voice", "#EC4899")
        }
        let musicKeys = ["music", "guitar", "piano", "drum", "bass", "violin", "synth", "orchestra", "melody", "chord", "beat", "flute", "saxophone", "trumpet", "cello", "harp", "song", "jazz", "rock", "pop", "classical", "hip_hop", "electronic"]
        if musicKeys.contains(where: { lower.contains($0) }) {
            return ("music", "#8B5CF6")
        }
        let ambientKeys = ["rain", "wind", "thunder", "water", "stream", "ocean", "wave", "bird", "cricket", "frog", "nature", "traffic", "car", "engine", "train", "aircraft", "air_condition", "fan", "hum", "noise", "fire", "crackle", "dog", "cat", "animal"]
        if ambientKeys.contains(where: { lower.contains($0) }) {
            return ("ambient", "#10B981")
        }
        return ("fx", "#06B6D4")
    }

    static func parseSoundRadar(from url: URL) -> StudioSoundRadarDocument? {
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (root["schema"] as? String) == "studio.vega.soundradar.v1" else {
            return nil
        }
        let events: [StudioSoundRadarEvent] = (root["events"] as? [[String: Any]] ?? []).enumerated().map { idx, item in
            StudioSoundRadarEvent(
                id: item["id"] as? Int ?? idx,
                label: item["label"] as? String ?? "Sound",
                identifier: item["identifier"] as? String ?? "sound",
                category: item["category"] as? String ?? "fx",
                startSeconds: item["startSeconds"] as? Double ?? 0,
                endSeconds: item["endSeconds"] as? Double ?? 1,
                confidence: item["confidence"] as? Double ?? 0.6,
                colorHex: item["colorHex"] as? String ?? "#06B6D4"
            )
        }
        let signatures: [StudioSoundRadarSignature] = (root["signatures"] as? [[String: Any]] ?? []).map { item in
            StudioSoundRadarSignature(
                id: item["id"] as? String ?? UUID().uuidString,
                label: item["label"] as? String ?? "Sound",
                category: item["category"] as? String ?? "fx",
                count: item["count"] as? Int ?? 1,
                totalSeconds: item["totalSeconds"] as? Double ?? 1,
                peakConfidence: item["peakConfidence"] as? Double ?? 0.6,
                colorHex: item["colorHex"] as? String ?? "#06B6D4"
            )
        }
        return StudioSoundRadarDocument(
            title: root["title"] as? String ?? "Sound Event Radar",
            sourceLabel: root["sourceLabel"] as? String ?? "Apple SoundAnalysis",
            durationSeconds: max(1, root["durationSeconds"] as? Double ?? 30),
            environmentLabel: root["environmentLabel"] as? String ?? "Acoustic Scene",
            accentHex: root["accentHex"] as? String ?? "#06B6D4",
            secondaryHex: root["secondaryHex"] as? String ?? "#8B5CF6",
            headline: root["headline"] as? String ?? "",
            summary: root["summary"] as? String ?? "",
            waveformBars: root["waveformBars"] as? [Double] ?? Array(repeating: 0.3, count: 48),
            events: events,
            signatures: signatures
        )
    }

    static func generateSoundRadarMarkers(for doc: StudioSoundRadarDocument) -> String {
        var lines = ["# \(doc.title) — Sound Markers", ""]
        for ev in doc.events.prefix(50) {
            lines.append("\(formatTimestamp(ev.startSeconds)) [\(ev.label)] (\(Int((ev.confidence * 100).rounded()))%)")
        }
        return lines.joined(separator: "\n")
    }

    static func generateSoundRadarSDH(for doc: StudioSoundRadarDocument) -> String {
        doc.events.prefix(60).enumerated().map { idx, ev in
            """
            \(idx + 1)
            \(formatSRTTime(ev.startSeconds)) --> \(formatSRTTime(max(ev.endSeconds, ev.startSeconds + 1.0)))
            [\(ev.label)]
            """
        }.joined(separator: "\n\n")
    }

    static func createOrInspectSoundRadar(_ files: [URL], promptTopic: String?) async throws -> StudioVegaEngineResult {
        if let existing = files.first(where: { $0.lastPathComponent.lowercased().hasSuffix(".soundradar.json") }),
           let parsed = parseSoundRadar(from: existing) {
            return StudioVegaEngineResult(
                output: makeOutputFile(url: existing, displayFilename: existing.lastPathComponent),
                summaryText: String(localized: "Loaded Sound Radar: \(parsed.events.count) acoustic event(s) mapped."),
                companionText: nil
            )
        }

        let isKorean = prefersKorean(topic: promptTopic)
        let mediaURL = files.first {
            let ext = $0.pathExtension.lowercased()
            return audioExtensions.contains(ext) || videoExtensions.contains(ext)
        }

        var waveformBars: [Double] = []
        var durationSeconds: Double = 42.0
        var events: [StudioSoundRadarEvent] = []
        var sourceLabel = "Apple SoundAnalysis · 300+ Classes"
        let title: String

        if let mediaURL {
            title = mediaURL.deletingPathExtension().lastPathComponent
            let wave = await readAudioWaveformBars(from: mediaURL, barCount: 56)
            waveformBars = wave.bars
            durationSeconds = max(1.0, wave.duration)

            #if canImport(SoundAnalysis)
            let detected: [StudioSoundRadarEvent] = await {
                do {
                    var targetURL = mediaURL
                    var tempExtractedURL: URL? = nil
                    if videoExtensions.contains(mediaURL.pathExtension.lowercased()) {
                        let asset = AVURLAsset(url: mediaURL)
                        if let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) {
                            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("vega_radar_\(UUID().uuidString.prefix(6)).m4a")
                            try? await exporter.export(to: tmp, as: .m4a)
                            if FileManager.default.fileExists(atPath: tmp.path) {
                                targetURL = tmp
                                tempExtractedURL = tmp
                            }
                        }
                    }
                    defer {
                        if let tempExtractedURL { try? FileManager.default.removeItem(at: tempExtractedURL) }
                    }

                    let analyzer = try SNAudioFileAnalyzer(url: targetURL)
                    let request = try SNClassifySoundRequest(classifierIdentifier: .version1)
                    request.windowDuration = CMTime(seconds: 1.5, preferredTimescale: 600)
                    request.overlapFactor = 0.5

                    final class RadarObserver: NSObject, SNResultsObserving, @unchecked Sendable {
                        var raw: [(id: String, label: String, cat: String, hex: String, start: Double, end: Double, conf: Double)] = []

                        func request(_ request: SNRequest, didProduce result: SNResult) {
                            guard let cr = result as? SNClassificationResult else { return }
                            guard let top = cr.classifications.first(where: { $0.identifier.lowercased() != "silence" && $0.confidence >= 0.34 }) else {
                                return
                            }
                            let id = top.identifier
                            let pretty = id.replacingOccurrences(of: "_", with: " ").capitalized
                            let start = max(0, cr.timeRange.start.seconds)
                            let end = start + max(1.0, cr.timeRange.duration.seconds)
                            let conf = Double(top.confidence)
                            let meta = StudioVegaAppleEngines.soundCategory(for: id)

                            if let last = raw.last, last.id == id, start - last.end <= 1.8 {
                                raw[raw.count - 1].end = max(last.end, end)
                                raw[raw.count - 1].conf = max(last.conf, conf)
                            } else {
                                raw.append((id, pretty, meta.category, meta.colorHex, start, end, conf))
                            }
                        }
                    }

                    let observer = RadarObserver()
                    try analyzer.add(request, withObserver: observer)
                    await analyzer.analyze()

                    return observer.raw.prefix(64).enumerated().map { idx, item in
                        StudioSoundRadarEvent(
                            id: idx,
                            label: item.label,
                            identifier: item.id,
                            category: item.cat,
                            startSeconds: item.start,
                            endSeconds: min(durationSeconds, item.end),
                            confidence: item.conf,
                            colorHex: item.hex
                        )
                    }
                } catch {
                    return []
                }
            }()
            events = detected
            #endif

            // If silent/minimal file produced 0 classified sounds, build energy-peak acoustic markers so timeline stays informative
            if events.isEmpty && !waveformBars.isEmpty {
                let segDur = durationSeconds / Double(waveformBars.count)
                var built: [StudioSoundRadarEvent] = []
                for (i, amp) in waveformBars.enumerated() where amp >= 0.62 {
                    let s = Double(i) * segDur
                    if let last = built.last, s - last.endSeconds < max(1.5, segDur * 2) {
                        built[built.count - 1] = StudioSoundRadarEvent(
                            id: last.id, label: last.label, identifier: last.identifier, category: last.category,
                            startSeconds: last.startSeconds, endSeconds: min(durationSeconds, s + segDur),
                            confidence: max(last.confidence, amp), colorHex: last.colorHex
                        )
                    } else {
                        built.append(StudioSoundRadarEvent(
                            id: built.count, label: isKorean ? "에너지 피크" : "Acoustic Peak",
                            identifier: "acoustic_peak", category: "fx",
                            startSeconds: s, endSeconds: min(durationSeconds, s + max(1.0, segDur)),
                            confidence: amp, colorHex: "#06B6D4"
                        ))
                    }
                }
                events = Array(built.prefix(16))
                sourceLabel = "AVFoundation · Accelerate vDSP"
            }
        } else {
            sourceLabel = "SoundAnalysis Preview · Attach Audio/Video"
            title = isKorean ? "사운드 이벤트 레이더" : "Sound Event Radar"
            durationSeconds = 48.0
            waveformBars = (0..<56).map { i in
                let x = Double(i) / 55.0
                let v = 0.28 + 0.35 * abs(sin(x * .pi * 5.2)) + 0.25 * abs(cos(x * .pi * 11.4))
                return min(0.96, max(0.12, v))
            }
            events = [
                StudioSoundRadarEvent(id: 0, label: "Acoustic Guitar", identifier: "acoustic_guitar", category: "music", startSeconds: 0.0, endSeconds: 11.5, confidence: 0.91, colorHex: "#8B5CF6"),
                StudioSoundRadarEvent(id: 1, label: "Speech", identifier: "speech", category: "voice", startSeconds: 8.2, endSeconds: 22.0, confidence: 0.95, colorHex: "#EC4899"),
                StudioSoundRadarEvent(id: 2, label: "Rain", identifier: "rain", category: "ambient", startSeconds: 14.0, endSeconds: 31.0, confidence: 0.78, colorHex: "#10B981"),
                StudioSoundRadarEvent(id: 3, label: "Laughter", identifier: "laughter", category: "voice", startSeconds: 22.4, endSeconds: 26.2, confidence: 0.87, colorHex: "#EC4899"),
                StudioSoundRadarEvent(id: 4, label: "Applause", identifier: "applause", category: "voice", startSeconds: 33.0, endSeconds: 39.5, confidence: 0.93, colorHex: "#EC4899"),
                StudioSoundRadarEvent(id: 5, label: "Piano", identifier: "piano", category: "music", startSeconds: 38.0, endSeconds: 47.5, confidence: 0.89, colorHex: "#8B5CF6"),
                StudioSoundRadarEvent(id: 6, label: "Bell Chime", identifier: "bell", category: "fx", startSeconds: 44.5, endSeconds: 47.8, confidence: 0.74, colorHex: "#06B6D4")
            ]
        }

        // Aggregate unique signatures
        var sigMap: [String: (label: String, cat: String, count: Int, total: Double, peak: Double, hex: String)] = [:]
        for ev in events {
            let cur = sigMap[ev.identifier] ?? (ev.label, ev.category, 0, 0, 0, ev.colorHex)
            sigMap[ev.identifier] = (
                ev.label, ev.category,
                cur.count + 1,
                cur.total + max(0.4, ev.endSeconds - ev.startSeconds),
                max(cur.peak, ev.confidence),
                ev.colorHex
            )
        }
        let signatures = sigMap.map { key, val in
            StudioSoundRadarSignature(
                id: key, label: val.label, category: val.cat,
                count: val.count, totalSeconds: val.total, peakConfidence: val.peak, colorHex: val.hex
            )
        }.sorted { ($0.totalSeconds * $0.peakConfidence) > ($1.totalSeconds * $1.peakConfidence) }

        let primaryHex = signatures.first?.colorHex ?? "#06B6D4"
        let secondaryHex = signatures.dropFirst().first(where: { $0.colorHex != primaryHex })?.colorHex ?? "#8B5CF6"
        let topNames = signatures.prefix(3).map(\.label).joined(separator: ", ")

        var environmentLabel = isKorean ? "복합 음향 장면" : "Layered Soundscape"
        if let firstCat = signatures.first?.category {
            switch firstCat {
            case "voice": environmentLabel = isKorean ? "보이스 · 대화 중심" : "Voice & Dialogue"
            case "music": environmentLabel = isKorean ? "뮤직 · 연주 중심" : "Musical Performance"
            case "ambient": environmentLabel = isKorean ? "앰비언트 · 환경음" : "Ambient Field"
            default: environmentLabel = isKorean ? "효과음 · 사운드 FX" : "Acoustic Effects"
            }
        }
        var headline = isKorean
            ? "총 \(events.count)개 소리 이벤트 포착 (\(signatures.count)종) · 핵심: \(topNames.isEmpty ? "음향 피크" : topNames)"
            : "Detected \(events.count) sound events across \(signatures.count) classes · Top: \(topNames.isEmpty ? "Acoustic peaks" : topNames)"
        var summary = isKorean
            ? "\(formatTimestamp(durationSeconds)) 구간에서 Apple SoundAnalysis로 타임스탬프와 신뢰도를 매핑했습니다. 타임라인 핀을 탭해 구간별 소리를 확인하고 챕터 마커나 SDH 자막으로 복사하세요."
            : "Mapped acoustic signatures across \(formatTimestamp(durationSeconds)) on-device. Tap any radar pin to inspect timestamps or copy SDH accessibility cues."

        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability, !signatures.isEmpty {
            do {
                let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(
                    instructions: "You are a sound designer summarizing Apple SoundAnalysis telemetry. Respond concisely in \(isKorean ? "Korean" : "English")."
                )
                let sigText = signatures.prefix(6).map {
                    "\($0.label) [\($0.category)]: \($0.count)x, \(String(format: "%.1fs", $0.totalSeconds)), peak \(Int($0.peakConfidence * 100))%"
                }.joined(separator: "; ")
                let reply = try await session.respond(
                    to: "Duration: \(String(format: "%.1fs", durationSeconds)). Top sounds: \(sigText)",
                    generating: VegaSoundRadarInsight.self
                )
                let env = reply.content.environment.trimmingCharacters(in: .whitespacesAndNewlines)
                let h = reply.content.headline.trimmingCharacters(in: .whitespacesAndNewlines)
                let s = reply.content.summary.trimmingCharacters(in: .whitespacesAndNewlines)
                if !env.isEmpty { environmentLabel = env }
                if !h.isEmpty { headline = h }
                if !s.isEmpty { summary = s }
            } catch {
                // Keep deterministic summary
            }
        }
        #endif

        let payload: [String: Any] = [
            "schema": "studio.vega.soundradar.v1",
            "title": title,
            "sourceLabel": sourceLabel,
            "durationSeconds": durationSeconds,
            "environmentLabel": environmentLabel,
            "accentHex": primaryHex,
            "secondaryHex": secondaryHex,
            "headline": headline,
            "summary": summary,
            "waveformBars": waveformBars,
            "events": events.map { ev in
                [
                    "id": ev.id,
                    "label": ev.label,
                    "identifier": ev.identifier,
                    "category": ev.category,
                    "startSeconds": ev.startSeconds,
                    "endSeconds": ev.endSeconds,
                    "confidence": ev.confidence,
                    "colorHex": ev.colorHex
                ] as [String: Any]
            },
            "signatures": signatures.prefix(10).map { sig in
                [
                    "id": sig.id,
                    "label": sig.label,
                    "category": sig.category,
                    "count": sig.count,
                    "totalSeconds": sig.totalSeconds,
                    "peakConfidence": sig.peakConfidence,
                    "colorHex": sig.colorHex
                ] as [String: Any]
            }
        ]

        let jsonData = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted])
        let base = mediaURL?.deletingPathExtension().lastPathComponent ?? "SoundEventRadar"
        let outURL = makeTempOutputURL(baseName: base, ext: "soundradar.json")
        try jsonData.write(to: outURL, options: .atomic)

        return StudioVegaEngineResult(
            output: makeOutputFile(url: outURL, displayFilename: "\(base).soundradar.json"),
            summaryText: headline,
            companionText: nil
        )
    }

    // MARK: - 3. Privacy & Forensics Shield (.privacyshield.json)

    private static func maskSensitive(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 4 else { return String(repeating: "•", count: max(3, trimmed.count)) }
        if let at = trimmed.firstIndex(of: "@") {
            let prefix = String(trimmed[..<at].prefix(2))
            let domain = String(trimmed[at...])
            return "\(prefix)•••\(domain)"
        }
        let head = String(trimmed.prefix(2))
        let tail = String(trimmed.suffix(2))
        return "\(head)••••\(tail)"
    }

    private static func parseISO6709(_ raw: String) -> (lat: Double, lon: Double)? {
        let pattern = #"([+-]\d+(?:\.\d+)?)([+-]\d+(?:\.\d+)?)"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)),
              let r1 = Range(match.range(at: 1), in: raw),
              let r2 = Range(match.range(at: 2), in: raw),
              let lat = Double(raw[r1]),
              let lon = Double(raw[r2]) else {
            return nil
        }
        return (lat, lon)
    }

    static func parsePrivacyShield(from url: URL) -> StudioPrivacyShieldDocument? {
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (root["schema"] as? String) == "studio.vega.privacyshield.v1" else {
            return nil
        }
        let findings: [StudioPrivacyFinding] = (root["findings"] as? [[String: Any]] ?? []).enumerated().map { idx, item in
            StudioPrivacyFinding(
                id: item["id"] as? String ?? "f-\(idx)",
                category: item["category"] as? String ?? "metadata",
                severity: item["severity"] as? String ?? "low",
                label: item["label"] as? String ?? "Item",
                maskedValue: item["maskedValue"] as? String ?? "•••",
                rawValue: item["rawValue"] as? String ?? "",
                detail: item["detail"] as? String ?? "",
                scrubRecommended: item["scrubRecommended"] as? Bool ?? false
            )
        }
        return StudioPrivacyShieldDocument(
            title: root["title"] as? String ?? "Privacy Shield",
            fileKindLabel: root["fileKindLabel"] as? String ?? "FILE",
            fileSizeLabel: root["fileSizeLabel"] as? String ?? "",
            sha256Short: root["sha256Short"] as? String ?? "",
            sourceLabel: root["sourceLabel"] as? String ?? "ImageIO · Vision · CryptoKit",
            safetyScore: root["safetyScore"] as? Int ?? 85,
            riskLevel: root["riskLevel"] as? String ?? "safe",
            hasGPS: root["hasGPS"] as? Bool ?? false,
            latitude: root["latitude"] as? Double,
            longitude: root["longitude"] as? Double,
            faceCount: root["faceCount"] as? Int ?? 0,
            barcodeCount: root["barcodeCount"] as? Int ?? 0,
            accentHex: root["accentHex"] as? String ?? "#10B981",
            secondaryHex: root["secondaryHex"] as? String ?? "#06B6D4",
            headline: root["headline"] as? String ?? "",
            advice: root["advice"] as? String ?? "",
            recommendedScrubPrompt: root["recommendedScrubPrompt"] as? String ?? "Scrub GPS & EXIF metadata from this file",
            findings: findings
        )
    }

    static func generatePrivacyReportMarkdown(for doc: StudioPrivacyShieldDocument, selectedIDs: Set<String>) -> String {
        var lines: [String] = [
            "# Privacy & Forensics Audit — \(doc.title)",
            "",
            "- **Safety Score:** \(doc.safetyScore)/100 (\(doc.riskLevel.uppercased()))",
            "- **SHA-256:** `\(doc.sha256Short)`",
            "- **Verdict:** \(doc.headline)",
            ""
        ]
        if doc.findings.isEmpty {
            lines.append("No sensitive metadata, GPS coordinates, or PII patterns were found.")
        } else {
            lines.append("## Findings")
            for f in doc.findings {
                let mark = selectedIDs.contains(f.id) ? "[x]" : "[ ]"
                lines.append("- \(mark) **[\(f.severity.uppercased())] \(f.label)** (`\(f.category)`): `\(f.maskedValue)` — \(f.detail)")
            }
        }
        return lines.joined(separator: "\n")
    }

    static func createOrInspectPrivacyShield(_ files: [URL], promptTopic: String?) async throws -> StudioVegaEngineResult {
        if let existing = files.first(where: { $0.lastPathComponent.lowercased().hasSuffix(".privacyshield.json") }),
           let parsed = parsePrivacyShield(from: existing) {
            return StudioVegaEngineResult(
                output: makeOutputFile(url: existing, displayFilename: existing.lastPathComponent),
                summaryText: String(localized: "Loaded Privacy Shield: safety score \(parsed.safetyScore)/100 (\(parsed.findings.count) finding(s))."),
                companionText: nil
            )
        }

        let isKorean = prefersKorean(topic: promptTopic)
        let targetURL = files.first
        var findings: [StudioPrivacyFinding] = []
        var penalty = 0
        var lat: Double? = nil
        var lon: Double? = nil
        var faceCount = 0
        var barcodeCount = 0
        var shaShort = "e3b0c442…98fc1c14"
        var fileKindLabel = "FILE"
        var fileSizeLabel = ""
        var title = isKorean ? "프라이버시 포렌식 쉴드" : "Privacy & Forensics Shield"
        var sourceLabel = "ImageIO · Vision · NaturalLanguage · CryptoKit"
        var textToScan = promptTopic ?? ""
        var recommendedScrubPrompt = String(localized: "Scrub GPS & EXIF metadata from this photo")

        func appendFinding(category: String, severity: String, label: String, raw: String, masked: String? = nil, detail: String, scrub: Bool, cost: Int) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            let id = "pf-\(findings.count + 1)"
            findings.append(StudioPrivacyFinding(
                id: id, category: category, severity: severity, label: label,
                maskedValue: masked ?? maskSensitive(trimmed), rawValue: trimmed,
                detail: detail, scrubRecommended: scrub
            ))
            penalty += cost
        }

        if let targetURL {
            title = targetURL.lastPathComponent
            let ext = targetURL.pathExtension.lowercased()
            fileKindLabel = ext.isEmpty ? "FILE" : ext.uppercased()
            let bytes = (try? FileManager.default.attributesOfItem(atPath: targetURL.path)[.size] as? NSNumber)?.int64Value ?? 0
            fileSizeLabel = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)

            // SHA-256 fingerprint (stream first 16 MB for instant performance on huge videos)
            if let handle = try? FileHandle(forReadingFrom: targetURL) {
                defer { try? handle.close() }
                var hasher = SHA256()
                var readTotal = 0
                while readTotal < 16 * 1024 * 1024, let chunk = try? handle.read(upToCount: 512 * 1024), !chunk.isEmpty {
                    hasher.update(data: chunk)
                    readTotal += chunk.count
                }
                let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
                shaShort = "\(digest.prefix(10))…\(digest.suffix(6))"
            }

            if imageExtensions.contains(ext) {
                recommendedScrubPrompt = String(localized: "Scrub all GPS & EXIF metadata from this image")
                if let src = CGImageSourceCreateWithURL(targetURL as CFURL, nil),
                   let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] {
                    if let gps = props[kCGImagePropertyGPSDictionary] as? [CFString: Any],
                       var glat = gps[kCGImagePropertyGPSLatitude] as? Double,
                       var glon = gps[kCGImagePropertyGPSLongitude] as? Double {
                        if (gps[kCGImagePropertyGPSLatitudeRef] as? String)?.uppercased() == "S" { glat = -abs(glat) }
                        if (gps[kCGImagePropertyGPSLongitudeRef] as? String)?.uppercased() == "W" { glon = -abs(glon) }
                        lat = glat; lon = glon
                        let coordStr = String(format: "%.5f, %.5f", glat, glon)
                        let maskedCoord = String(format: "%.1f••, %.1f••", glat, glon)
                        appendFinding(
                            category: "location", severity: "high",
                            label: isKorean ? "정밀 GPS 좌표" : "Exact GPS Coordinates",
                            raw: coordStr, masked: maskedCoord,
                            detail: isKorean ? "촬영 위치가 수 미터 단위로 노출될 수 있습니다." : "Reveals exact shooting location down to meters.",
                            scrub: true, cost: 34
                        )
                    }
                    if let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
                        let make = tiff[kCGImagePropertyTIFFMake] as? String ?? ""
                        let model = tiff[kCGImagePropertyTIFFModel] as? String ?? ""
                        let device = [make, model].filter { !$0.isEmpty }.joined(separator: " ")
                        if !device.isEmpty {
                            appendFinding(
                                category: "metadata", severity: "low",
                                label: isKorean ? "카메라 기기 정보" : "Camera Hardware",
                                raw: device, masked: device,
                                detail: isKorean ? "TIFF 제조사/모델 태그가 포함되어 있습니다." : "Embedded TIFF device make and model.",
                                scrub: true, cost: 6
                            )
                        }
                        if let software = tiff[kCGImagePropertyTIFFSoftware] as? String, !software.isEmpty {
                            appendFinding(
                                category: "metadata", severity: "low",
                                label: isKorean ? "OS · 편집 소프트웨어" : "Software Version",
                                raw: software, masked: software,
                                detail: isKorean ? "OS 버전 또는 편집 앱 기록이 남아 있습니다." : "Exposes OS build or editing app version.",
                                scrub: true, cost: 5
                            )
                        }
                        if let artist = tiff[kCGImagePropertyTIFFArtist] as? String, !artist.isEmpty {
                            appendFinding(
                                category: "pii", severity: "medium",
                                label: isKorean ? "작성자(Artist) 태그" : "Artist / Owner Tag",
                                raw: artist,
                                detail: isKorean ? "실명 또는 저작권자 정보가 들어 있습니다." : "Embedded owner or photographer identity.",
                                scrub: true, cost: 14
                            )
                        }
                    }
                    if let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] {
                        if let serial = exif[kCGImagePropertyExifBodySerialNumber] as? String, !serial.isEmpty {
                            appendFinding(
                                category: "metadata", severity: "high",
                                label: isKorean ? "카메라 시리얼 번호" : "Body Serial Number",
                                raw: serial,
                                detail: isKorean ? "고유 기기 식별자로 다른 사진과 추적·연결될 수 있습니다." : "Unique hardware serial can correlate photos.",
                                scrub: true, cost: 20
                            )
                        }
                        if let dt = exif[kCGImagePropertyExifDateTimeOriginal] as? String, !dt.isEmpty {
                            appendFinding(
                                category: "metadata", severity: "low",
                                label: isKorean ? "원본 촬영 시각" : "Capture Timestamp",
                                raw: dt, masked: dt,
                                detail: isKorean ? "정확한 촬영 날짜와 시간이 기록되어 있습니다." : "Exact original capture date and time.",
                                scrub: true, cost: 6
                            )
                        }
                        if let lens = exif[kCGImagePropertyExifLensModel] as? String, !lens.isEmpty {
                            appendFinding(
                                category: "metadata", severity: "low",
                                label: isKorean ? "렌즈 모델" : "Lens Model",
                                raw: lens, masked: lens,
                                detail: isKorean ? "EXIF 렌즈 사양 메타데이터." : "Embedded EXIF lens specification.",
                                scrub: false, cost: 3
                            )
                        }
                    }
                    if props[kCGImagePropertyMakerAppleDictionary] != nil {
                        appendFinding(
                            category: "metadata", severity: "low",
                            label: isKorean ? "Apple MakerNote 데이터" : "Apple MakerNote Block",
                            raw: "Present", masked: "Embedded binary dict",
                            detail: isKorean ? "기기 센서·처리 파라미터 보조 태그가 포함됨." : "Proprietary sensor/ISP metadata dictionary.",
                            scrub: true, cost: 4
                        )
                    }
                }

                #if canImport(Vision)
                if let cg = loadCGImageThumbnail(from: targetURL, maxPixelSize: 1200) {
                    let visionScan: (faces: Int, codes: [String], ocr: String) = await Task.detached(priority: .userInitiated) {
                        let faceReq = VNDetectFaceRectanglesRequest()
                        let barcodeReq = VNDetectBarcodesRequest()
                        let textReq = VNRecognizeTextRequest()
                        textReq.recognitionLevel = .accurate
                        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
                        try? handler.perform([faceReq, barcodeReq, textReq])
                        let fCount = faceReq.results?.count ?? 0
                        let codes = (barcodeReq.results ?? []).compactMap(\.payloadStringValue)
                        let ocr = (textReq.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
                        return (fCount, codes, ocr)
                    }.value
                    faceCount = visionScan.faces
                    barcodeCount = visionScan.codes.count
                    if faceCount > 0 {
                        appendFinding(
                            category: "visual", severity: "medium",
                            label: isKorean ? "식별 가능한 얼굴" : "Visible Face(s)",
                            raw: "\(faceCount)", masked: isKorean ? "\(faceCount)명 감지" : "\(faceCount) detected",
                            detail: isKorean ? "공개 공유 전 얼굴 블러/익명화 여부를 확인하세요." : "Consider blurring faces before public sharing.",
                            scrub: false, cost: min(16, faceCount * 6)
                        )
                    }
                    for code in visionScan.codes.prefix(3) {
                        appendFinding(
                            category: "visual", severity: "medium",
                            label: isKorean ? "QR · 바코드 페이로드" : "QR / Barcode Payload",
                            raw: code,
                            detail: isKorean ? "이미지 내 스캔 가능한 코드가 포함되어 있습니다." : "Scannable barcode payload visible inside image.",
                            scrub: true, cost: 12
                        )
                    }
                    textToScan = visionScan.ocr
                }
                #endif
            } else if ext == "pdf" {
                recommendedScrubPrompt = String(localized: "Scrub hidden metadata from this PDF")
                let pdfAudit: (attrs: [(String, String, String, Int)], text: String) = await Task.detached(priority: .utility) {
                    guard let doc = PDFDocument(url: targetURL) else { return ([], "") }
                    var found: [(String, String, String, Int)] = []
                    if let attrs = doc.documentAttributes {
                        if let author = attrs[PDFDocumentAttribute.authorAttribute] as? String, !author.isEmpty {
                            found.append((isKorean ? "PDF 작성자" : "PDF Author", author, "medium", 15))
                        }
                        if let creator = attrs[PDFDocumentAttribute.creatorAttribute] as? String, !creator.isEmpty {
                            found.append((isKorean ? "생성 앱(Creator)" : "PDF Creator App", creator, "low", 5))
                        }
                        if let producer = attrs[PDFDocumentAttribute.producerAttribute] as? String, !producer.isEmpty {
                            found.append((isKorean ? "변환 엔진(Producer)" : "PDF Producer", producer, "low", 4))
                        }
                    }
                    var annotCount = 0
                    for i in 0..<min(doc.pageCount, 30) {
                        annotCount += doc.page(at: i)?.annotations.count ?? 0
                    }
                    if annotCount > 0 {
                        found.append((isKorean ? "숨김 주석 · 링크" : "Annotations / Comments", "\(annotCount)", "low", 6))
                    }
                    return (found, String((doc.string ?? "").prefix(14_000)))
                }.value
                for item in pdfAudit.attrs {
                    appendFinding(
                        category: item.2 == "medium" ? "pii" : "metadata",
                        severity: item.2,
                        label: item.0,
                        raw: item.1,
                        masked: item.2 == "medium" ? maskSensitive(item.1) : item.1,
                        detail: isKorean ? "PDF 문서 속성에 기록된 정보입니다." : "Stored in embedded PDF document properties.",
                        scrub: true, cost: item.3
                    )
                }
                textToScan = pdfAudit.text
            } else if videoExtensions.contains(ext) || audioExtensions.contains(ext) {
                recommendedScrubPrompt = String(localized: "Strip metadata and re-wrap this media cleanly")
                let asset = AVURLAsset(url: targetURL)
                let commonMeta = (try? await asset.load(.commonMetadata)) ?? []
                for item in commonMeta {
                    guard let key = item.commonKey, let val = try? await item.load(.stringValue), !val.isEmpty else { continue }
                    if key == .commonKeyLocation {
                        if let coord = parseISO6709(val) {
                            lat = coord.lat; lon = coord.lon
                        }
                        appendFinding(
                            category: "location", severity: "high",
                            label: isKorean ? "미디어 GPS 위치(ISO 6709)" : "Embedded Media Location",
                            raw: val,
                            detail: isKorean ? "영상/오디오 컨테이너에 촬영 좌표가 내장되어 있습니다." : "Container metadata stores exact recording coordinates.",
                            scrub: true, cost: 32
                        )
                    } else if key == .commonKeyAuthor || key == .commonKeyArtist || key == .commonKeyCreator {
                        appendFinding(
                            category: "pii", severity: "medium",
                            label: isKorean ? "제작자 · 아티스트 태그" : "Creator / Author Tag",
                            raw: val,
                            detail: isKorean ? "파일 헤더에 작성자 정보가 기록되어 있습니다." : "Stored inside media container header.",
                            scrub: true, cost: 12
                        )
                    } else if key == .commonKeySoftware || key == .commonKeyModel || key == .commonKeyMake {
                        appendFinding(
                            category: "metadata", severity: "low",
                            label: isKorean ? "녹화 기기 · 소프트웨어" : "Recording Device / Software",
                            raw: val, masked: val,
                            detail: isKorean ? "녹화 기기 또는 인코더 정보." : "Container encoder or hardware identifier.",
                            scrub: true, cost: 6
                        )
                    }
                }
                textToScan = ""
            } else {
                recommendedScrubPrompt = String(localized: "Redact emails, phone numbers, and personal info safely")
                textToScan = await extractPlainText(from: targetURL, maxChars: 16_000)
            }

            // NSDataDetector + NLTagger PII pass
            if !textToScan.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let sample = String(textToScan.prefix(12_000))
                let nsRange = NSRange(sample.startIndex..., in: sample)

                // Emails via regex
                if let emailRegex = try? NSRegularExpression(pattern: #"[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}"#, options: .caseInsensitive) {
                    var seen = Set<String>()
                    for m in emailRegex.matches(in: sample, range: nsRange) {
                        guard let r = Range(m.range, in: sample) else { continue }
                        let email = String(sample[r])
                        if seen.insert(email.lowercased()).inserted && seen.count <= 4 {
                            appendFinding(
                                category: "pii", severity: "high",
                                label: isKorean ? "이메일 주소" : "Email Address",
                                raw: email,
                                detail: isKorean ? "본문/OCR에서 감지된 개인 연락처입니다." : "Contact email detected inside document text.",
                                scrub: true, cost: 14
                            )
                        }
                    }
                }

                // Phones & addresses via NSDataDetector
                if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.phoneNumber.rawValue | NSTextCheckingResult.CheckingType.address.rawValue) {
                    var phoneCount = 0
                    var addrCount = 0
                    for m in detector.matches(in: sample, range: nsRange) {
                        if m.resultType == .phoneNumber, let phone = m.phoneNumber, phoneCount < 3 {
                            phoneCount += 1
                            appendFinding(
                                category: "pii", severity: "high",
                                label: isKorean ? "전화번호" : "Phone Number",
                                raw: phone,
                                detail: isKorean ? "NSDataDetector가 감지한 전화번호입니다." : "Phone number detected via Apple NSDataDetector.",
                                scrub: true, cost: 15
                            )
                        } else if m.resultType == .address, let r = Range(m.range, in: sample), addrCount < 2 {
                            addrCount += 1
                            let addr = String(sample[r]).replacingOccurrences(of: "\n", with: " ")
                            appendFinding(
                                category: "location", severity: "medium",
                                label: isKorean ? "도로명 · 주소" : "Street Address",
                                raw: addr,
                                detail: isKorean ? "문서 내 물리적 주소가 포함되어 있습니다." : "Physical address string detected in text.",
                                scrub: true, cost: 12
                            )
                        }
                    }
                }

                // Card / secret token lookalike
                if let cardRegex = try? NSRegularExpression(pattern: #"\b(?:\d[ -]*?){13,16}\b"#) {
                    let hits = cardRegex.matches(in: sample, range: nsRange)
                    if let first = hits.first, let r = Range(first.range, in: sample) {
                        let digits = String(sample[r]).filter(\.isNumber)
                        if digits.count >= 13 && digits.count <= 16 {
                            appendFinding(
                                category: "pii", severity: "high",
                                label: isKorean ? "카드 · 계좌 번호 패턴" : "Card / Account Number",
                                raw: String(sample[r]),
                                masked: "••••-••••-••••-\(digits.suffix(4))",
                                detail: isKorean ? "민감한 장기 숫자 시퀀스가 감지되었습니다." : "Potential financial number sequence detected.",
                                scrub: true, cost: 24
                            )
                        }
                    }
                }

                // Personal names via NaturalLanguage NLTagger
                let tagger = NLTagger(tagSchemes: [.nameType])
                tagger.string = String(sample.prefix(4000))
                var names: [String] = []
                tagger.enumerateTags(in: tagger.string!.startIndex..<tagger.string!.endIndex, unit: .word, scheme: .nameType, options: [.omitWhitespace, .omitPunctuation, .joinNames]) { tag, range in
                    if tag == .personalName {
                        let name = String(tagger.string![range]).trimmingCharacters(in: .whitespacesAndNewlines)
                        if name.count >= 2 && !names.contains(name) { names.append(name) }
                    }
                    return names.count < 4
                }
                if !names.isEmpty {
                    appendFinding(
                        category: "pii", severity: "low",
                        label: isKorean ? "인물 이름 (\(names.count)건)" : "Personal Names (\(names.count))",
                        raw: names.joined(separator: ", "),
                        masked: names.map { maskSensitive($0) }.joined(separator: ", "),
                        detail: isKorean ? "NaturalLanguage 개체명 인식으로 감지됨." : "Identified by Apple NaturalLanguage NER.",
                        scrub: false, cost: 5
                    )
                }
            }
        } else {
            sourceLabel = "Privacy Shield Preview · Attach Any File"
            fileKindLabel = "HEIC"
            fileSizeLabel = "4.2 MB"
            lat = 37.5665
            lon = 126.9780
            faceCount = 2
            barcodeCount = 1
            findings = [
                StudioPrivacyFinding(
                    id: "pf-1", category: "location", severity: "high",
                    label: isKorean ? "정밀 GPS 좌표" : "Exact GPS Coordinates",
                    maskedValue: "37.5••, 126.9••", rawValue: "37.56650, 126.97800",
                    detail: isKorean ? "SNS 업로드 전 위치 태그 제거를 강력히 권장합니다." : "Strip embedded shooting location before posting publicly.",
                    scrubRecommended: true
                ),
                StudioPrivacyFinding(
                    id: "pf-2", category: "pii", severity: "high",
                    label: isKorean ? "이메일 주소 (OCR)" : "Email Address (OCR)",
                    maskedValue: "al•••@studio.example", rawValue: "alex.kim@studio.example",
                    detail: isKorean ? "사진 속 문서/명함에서 감지된 예시 연락처입니다." : "Example contact detected via Vision OCR.",
                    scrubRecommended: true
                ),
                StudioPrivacyFinding(
                    id: "pf-3", category: "visual", severity: "medium",
                    label: isKorean ? "식별 가능한 얼굴" : "Visible Face(s)",
                    maskedValue: isKorean ? "2명 감지" : "2 detected", rawValue: "2",
                    detail: isKorean ? "인물 2명의 얼굴이 포착되었습니다." : "Two faces detected inside frame.",
                    scrubRecommended: false
                ),
                StudioPrivacyFinding(
                    id: "pf-4", category: "metadata", severity: "low",
                    label: isKorean ? "카메라 기기 · 촬영 시각" : "Camera Hardware & Date",
                    maskedValue: "iPhone 17 Pro · 2026:12:07", rawValue: "iPhone 17 Pro · 2026:12:07 10:15:22",
                    detail: isKorean ? "EXIF 기기명 및 원본 타임스탬프." : "Embedded EXIF hardware tag and capture time.",
                    scrubRecommended: true
                )
            ]
            penalty = 54
        }

        let safetyScore = min(100, max(8, 100 - penalty))
        let riskLevel: String
        let accentHex: String
        let secondaryHex: String
        if safetyScore >= 80 {
            riskLevel = "safe"
            accentHex = "#10B981"
            secondaryHex = "#06B6D4"
        } else if safetyScore >= 50 {
            riskLevel = "review"
            accentHex = "#F59E0B"
            secondaryHex = "#F97316"
        } else {
            riskLevel = "sensitive"
            accentHex = "#EF4444"
            secondaryHex = "#EC4899"
        }

        var headline: String = {
            if findings.isEmpty {
                return isKorean ? "숨겨진 GPS · 개인정보 없음 — 바로 공유해도 안전합니다" : "Clean file — no GPS, PII, or risky metadata detected"
            }
            let highCount = findings.filter { $0.severity == "high" }.count
            if highCount > 0 {
                return isKorean ? "고위험 항목 \(highCount)건 포함 총 \(findings.count)건 감지 · 공유 전 정리 권장" : "\(highCount) high-risk item(s) across \(findings.count) findings — scrub before sharing"
            }
            return isKorean ? "경미한 메타데이터 \(findings.count)건 감지 · 안전 점수 \(safetyScore)/100" : "\(findings.count) minor metadata tag(s) detected · Safety \(safetyScore)/100"
        }()
        var advice = isKorean
            ? "아래 원탭 정리 버튼을 누르면 원본은 그대로 두고 메타데이터/민감 정보가 정리된 사본을 즉시 생성합니다."
            : "Use the one-tap scrub action below to export a clean, share-safe copy while keeping your original untouched."

        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability, !findings.isEmpty {
            do {
                let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(
                    instructions: "You are a privacy security advisor. Be crisp, reassuring, and factual. Respond in \(isKorean ? "Korean" : "English"). Never invent findings."
                )
                let digest = findings.prefix(6).map { "[\($0.severity)] \($0.label) (\($0.category))" }.joined(separator: ", ")
                let reply = try await session.respond(
                    to: "File: \(fileKindLabel), Safety score: \(safetyScore)/100, HasGPS: \(lat != nil), Faces: \(faceCount), Findings: \(digest)",
                    generating: VegaPrivacyInsight.self
                )
                let h = reply.content.headline.trimmingCharacters(in: .whitespacesAndNewlines)
                let a = reply.content.advice.trimmingCharacters(in: .whitespacesAndNewlines)
                if !h.isEmpty { headline = h }
                if !a.isEmpty { advice = a }
            } catch {
                // Keep deterministic privacy verdict
            }
        }
        #endif

        var payload: [String: Any] = [
            "schema": "studio.vega.privacyshield.v1",
            "title": title,
            "fileKindLabel": fileKindLabel,
            "fileSizeLabel": fileSizeLabel,
            "sha256Short": shaShort,
            "sourceLabel": sourceLabel,
            "safetyScore": safetyScore,
            "riskLevel": riskLevel,
            "hasGPS": lat != nil && lon != nil,
            "faceCount": faceCount,
            "barcodeCount": barcodeCount,
            "accentHex": accentHex,
            "secondaryHex": secondaryHex,
            "headline": headline,
            "advice": advice,
            "recommendedScrubPrompt": recommendedScrubPrompt,
            "findings": findings.map { f in
                [
                    "id": f.id,
                    "category": f.category,
                    "severity": f.severity,
                    "label": f.label,
                    "maskedValue": f.maskedValue,
                    "rawValue": f.rawValue,
                    "detail": f.detail,
                    "scrubRecommended": f.scrubRecommended
                ] as [String: Any]
            }
        ]
        if let lat, let lon {
            payload["latitude"] = lat
            payload["longitude"] = lon
        }

        let jsonData = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted])
        let base = targetURL?.deletingPathExtension().lastPathComponent ?? "PrivacyShield"
        let outURL = makeTempOutputURL(baseName: base, ext: "privacyshield.json")
        try jsonData.write(to: outURL, options: .atomic)

        return StudioVegaEngineResult(
            output: makeOutputFile(url: outURL, displayFilename: "\(base).privacyshield.json"),
            summaryText: headline,
            companionText: nil
        )
    }

    // MARK: - 4. Video Hook & Pacing Director (.pacedirector.json)

    static func parsePaceDirector(from url: URL) -> StudioPaceDirectorDocument? {
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (root["schema"] as? String) == "studio.vega.pacedirector.v1" else {
            return nil
        }
        let beats: [StudioPaceFrameBeat] = (root["beats"] as? [[String: Any]] ?? []).enumerated().map { idx, item in
            StudioPaceFrameBeat(
                id: item["id"] as? Int ?? idx,
                timeSeconds: item["timeSeconds"] as? Double ?? Double(idx),
                aestheticScore: item["aestheticScore"] as? Int ?? 75,
                visualChange: item["visualChange"] as? Double ?? 0.3,
                audioEnergy: item["audioEnergy"] as? Double ?? 0.4,
                isSceneCut: item["isSceneCut"] as? Bool ?? false,
                isBestThumbnail: item["isBestThumbnail"] as? Bool ?? false,
                hasFace: item["hasFace"] as? Bool ?? false,
                hasTextOverlay: item["hasTextOverlay"] as? Bool ?? false,
                note: item["note"] as? String ?? "",
                thumbnailJPEGBase64: item["thumbnailJPEGBase64"] as? String
            )
        }
        guard !beats.isEmpty else { return nil }
        return StudioPaceDirectorDocument(
            title: root["title"] as? String ?? "Pace Director",
            sourceLabel: root["sourceLabel"] as? String ?? "AVFoundation · Vision FeaturePrint",
            durationSeconds: max(1, root["durationSeconds"] as? Double ?? 15),
            resolutionLabel: root["resolutionLabel"] as? String ?? "1080×1920",
            fpsLabel: root["fpsLabel"] as? String ?? "30 fps",
            isHDR: root["isHDR"] as? Bool ?? false,
            hookScore: root["hookScore"] as? Int ?? 80,
            pacingScore: root["pacingScore"] as? Int ?? 80,
            pacingStyle: root["pacingStyle"] as? String ?? "Balanced",
            avgCutSeconds: root["avgCutSeconds"] as? Double ?? 3.0,
            sceneCutCount: root["sceneCutCount"] as? Int ?? 0,
            bestThumbnailIndex: root["bestThumbnailIndex"] as? Int ?? 0,
            accentHex: root["accentHex"] as? String ?? "#F43F5E",
            secondaryHex: root["secondaryHex"] as? String ?? "#8B5CF6",
            headline: root["headline"] as? String ?? "",
            titleHooks: root["titleHooks"] as? [String] ?? [],
            coachingTips: root["coachingTips"] as? [String] ?? [],
            beats: beats
        )
    }

    static func generatePaceDirectorMarkdown(for doc: StudioPaceDirectorDocument) -> String {
        var lines = [
            "# \(doc.title) — Hook & Pacing Audit",
            "",
            "- **Hook Score (First 3s):** \(doc.hookScore)/100",
            "- **Pacing Score:** \(doc.pacingScore)/100 (\(doc.pacingStyle))",
            "- **Avg Cut Length:** \(String(format: "%.1fs", doc.avgCutSeconds)) (\(doc.sceneCutCount) cuts)",
            "- **Specs:** \(doc.resolutionLabel) · \(doc.fpsLabel)\(doc.isHDR ? " · HDR" : "")",
            "",
            "> \(doc.headline)",
            ""
        ]
        if !doc.titleHooks.isEmpty {
            lines.append("## Title & Opening Hook Ideas")
            for h in doc.titleHooks { lines.append("- \(h)") }
            lines.append("")
        }
        if !doc.coachingTips.isEmpty {
            lines.append("## Editing Notes")
            for t in doc.coachingTips { lines.append("- \(t)") }
        }
        return lines.joined(separator: "\n")
    }

    static func createOrInspectPaceDirector(_ files: [URL], promptTopic: String?) async throws -> StudioVegaEngineResult {
        if let existing = files.first(where: { $0.lastPathComponent.lowercased().hasSuffix(".pacedirector.json") }),
           let parsed = parsePaceDirector(from: existing) {
            return StudioVegaEngineResult(
                output: makeOutputFile(url: existing, displayFilename: existing.lastPathComponent),
                summaryText: String(localized: "Loaded Pace Director: Hook \(parsed.hookScore)/100 · Pacing \(parsed.pacingScore)/100."),
                companionText: nil
            )
        }

        let isKorean = prefersKorean(topic: promptTopic)
        let videoURL = files.first { videoExtensions.contains($0.pathExtension.lowercased()) }

        var duration = 24.0
        var resolutionLabel = "1080×1920"
        var fpsLabel = "60 fps"
        var isHDR = false
        var accentHex = "#F43F5E"
        var secondaryHex = "#8B5CF6"
        var sourceLabel = "AVFoundation · Vision · Accelerate"
        let title: String
        var beats: [StudioPaceFrameBeat] = []

        if let videoURL {
            title = videoURL.deletingPathExtension().lastPathComponent
            let asset = AVURLAsset(url: videoURL)
            duration = max(1.0, (try? await asset.load(.duration).seconds) ?? 10.0)
            if let vTrack = try? await asset.loadTracks(withMediaType: .video).first {
                let nat = (try? await vTrack.load(.naturalSize)) ?? CGSize(width: 1920, height: 1080)
                let transform = (try? await vTrack.load(.preferredTransform)) ?? .identity
                let oriented = nat.applying(transform)
                resolutionLabel = "\(max(1, Int(abs(oriented.width).rounded())))×\(max(1, Int(abs(oriented.height).rounded())))"
                let fps = (try? await vTrack.load(.nominalFrameRate)) ?? 30
                fpsLabel = String(format: "%.0f fps", max(1, fps))
                if let chars = try? await vTrack.load(.mediaCharacteristics) {
                    isHDR = chars.contains(.containsHDRVideo)
                }
            }

            let sampleCount = 10
            let wave = await readAudioWaveformBars(from: videoURL, barCount: sampleCount)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 480, height: 480)
            generator.requestedTimeToleranceBefore = CMTime(seconds: 0.35, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 0.35, preferredTimescale: 600)

            // Extra sampling density in the opening 3 seconds for authentic Hook auditing
            var timestamps: [Double] = []
            if duration >= 6.0 {
                timestamps = [0.2, 1.4, 2.8]
                let remCount = sampleCount - 3
                let remSpan = max(1.0, duration - 3.2)
                for i in 0..<remCount {
                    let frac = Double(i + 1) / Double(remCount + 1)
                    timestamps.append(min(duration - 0.1, 3.0 + remSpan * frac))
                }
            } else {
                for i in 0..<sampleCount {
                    let frac = Double(i) / Double(max(1, sampleCount - 1))
                    timestamps.append(min(duration - 0.05, max(0.05, duration * frac)))
                }
            }

            #if canImport(Vision)
            var prevFP: FeaturePrintObservation? = nil
            #endif
            var bestAes = -1
            var bestIdx = 0

            for (idx, sec) in timestamps.enumerated() {
                let cm = CMTime(seconds: sec, preferredTimescale: 600)
                let cgImage = try? await generator.image(at: cm).image
                let audioAmp = idx < wave.bars.count ? wave.bars[idx] : 0.35
                var aes = 70
                var delta = idx == 0 ? 0.42 : 0.25
                var isCut = false
                var hasFace = false
                var hasText = false
                var thumbB64: String? = nil

                if let cg = cgImage {
                    if idx == 0 {
                        let pal = extractDominantHexPair(from: cg, fallbackPrimary: "#F43F5E", fallbackSecondary: "#8B5CF6")
                        accentHex = pal.primary
                        secondaryHex = pal.secondary
                    }
                    thumbB64 = encodeCGImageToJPEG(cg, maxDimension: 300, quality: 0.68)?.base64EncodedString()

                    #if canImport(Vision)
                    if let obs = try? await CalculateImageAestheticsScoresRequest().perform(on: cg) {
                        aes = min(99, max(20, Int((((Double(obs.overallScore) + 1.0) * 0.5) * 100.0).rounded())))
                    }
                    if let fp = try? await GenerateImageFeaturePrintRequest().perform(on: cg) {
                        if let prev = prevFP, let d = try? prev.distance(to: fp) {
                            delta = min(1.0, max(0.04, d / 1.15))
                            isCut = d >= 0.62
                        }
                        prevFP = fp
                    }
                    let faceAndText: (Bool, Bool) = await Task.detached(priority: .utility) {
                        let fReq = VNDetectFaceRectanglesRequest()
                        let tReq = VNRecognizeTextRequest()
                        tReq.recognitionLevel = .fast
                        let h = VNImageRequestHandler(cgImage: cg, options: [:])
                        try? h.perform([fReq, tReq])
                        let f = !(fReq.results?.isEmpty ?? true)
                        let t = (tReq.results?.count ?? 0) >= 1
                        return (f, t)
                    }.value
                    hasFace = faceAndText.0
                    hasText = faceAndText.1
                    #endif
                }

                if aes > bestAes {
                    bestAes = aes
                    bestIdx = idx
                }

                let note: String
                if sec <= 3.0 {
                    if hasFace && hasText {
                        note = isKorean ? "인물 + 자막 훅 동시 포착" : "Strong face + caption hook"
                    } else if hasFace {
                        note = isKorean ? "오프닝 인물 시선 포착" : "Opening human presence"
                    } else if isCut {
                        note = isKorean ? "빠른 초반 장면 전환" : "Early visual pattern interrupt"
                    } else {
                        note = isKorean ? "오프닝 3초 도입부" : "Opening 3s hook window"
                    }
                } else if isCut {
                    note = isKorean ? "장면 컷 전환 감지" : "Scene cut transition"
                } else if audioAmp > 0.72 {
                    note = isKorean ? "오디오 에너지 피크" : "Audio energy peak"
                } else {
                    note = isKorean ? "안정적 전개 구간" : "Steady narrative beat"
                }

                beats.append(StudioPaceFrameBeat(
                    id: idx, timeSeconds: sec, aestheticScore: aes,
                    visualChange: delta, audioEnergy: audioAmp,
                    isSceneCut: isCut, isBestThumbnail: false,
                    hasFace: hasFace, hasTextOverlay: hasText,
                    note: note, thumbnailJPEGBase64: thumbB64
                ))
            }

            if beats.indices.contains(bestIdx) {
                let b = beats[bestIdx]
                beats[bestIdx] = StudioPaceFrameBeat(
                    id: b.id, timeSeconds: b.timeSeconds, aestheticScore: b.aestheticScore,
                    visualChange: b.visualChange, audioEnergy: b.audioEnergy,
                    isSceneCut: b.isSceneCut, isBestThumbnail: true,
                    hasFace: b.hasFace, hasTextOverlay: b.hasTextOverlay,
                    note: isKorean ? "추천 히어로 썸네일 프레임" : "Recommended hero cover frame",
                    thumbnailJPEGBase64: b.thumbnailJPEGBase64
                )
            }
        } else {
            sourceLabel = "Pace Director Preview · Attach Video"
            title = isKorean ? "영상 훅 · 페이싱 디렉터" : "Video Hook & Pacing Director"
            let sampleDeltas = [0.68, 0.74, 0.52, 0.28, 0.81, 0.34, 0.66, 0.42, 0.79, 0.58]
            let sampleAudio = [0.78, 0.85, 0.64, 0.48, 0.91, 0.52, 0.74, 0.60, 0.88, 0.70]
            let sampleAes = [86, 93, 82, 76, 89, 78, 85, 81, 88, 84]
            beats = (0..<10).map { i in
                let t = i < 3 ? [0.2, 1.4, 2.7][i] : Double(i) * 2.5
                return StudioPaceFrameBeat(
                    id: i, timeSeconds: t, aestheticScore: sampleAes[i],
                    visualChange: sampleDeltas[i], audioEnergy: sampleAudio[i],
                    isSceneCut: [1, 4, 6, 8].contains(i),
                    isBestThumbnail: i == 1,
                    hasFace: [0, 1, 4, 8].contains(i),
                    hasTextOverlay: [0, 1, 9].contains(i),
                    note: i == 1
                        ? (isKorean ? "추천 히어로 썸네일 프레임" : "Recommended hero cover frame")
                        : ([4, 6, 8].contains(i) ? (isKorean ? "장면 컷 전환 감지" : "Scene cut transition") : (isKorean ? "리듬 유지 구간" : "Balanced beat")),
                    thumbnailJPEGBase64: nil
                )
            }
        }

        let openingBeats = beats.filter { $0.timeSeconds <= 3.1 }
        let openAes = openingBeats.map(\.aestheticScore).reduce(0, +) / max(1, openingBeats.count)
        let openDelta = openingBeats.map(\.visualChange).reduce(0, +) / Double(max(1, openingBeats.count))
        let openAudio = openingBeats.map(\.audioEnergy).reduce(0, +) / Double(max(1, openingBeats.count))
        let openBonus = (openingBeats.contains(where: \.hasFace) ? 8 : 0) + (openingBeats.contains(where: \.hasTextOverlay) ? 6 : 0)
        let hookScore = min(99, max(28, Int((Double(openAes) * 0.48 + openDelta * 26.0 + openAudio * 20.0).rounded()) + openBonus))

        let cutCount = beats.filter(\.isSceneCut).count
        let avgCut = duration / Double(max(1, cutCount + 1))
        let avgDelta = beats.map(\.visualChange).reduce(0, +) / Double(max(1, beats.count))
        let pacingScore = min(99, max(32, Int((54.0 + avgDelta * 44.0).rounded())))
        let pacingStyle: String
        if avgCut <= 2.8 || avgDelta >= 0.62 {
            pacingStyle = isKorean ? "다이나믹 숏폼" : "Dynamic"
        } else if avgCut <= 5.5 || avgDelta >= 0.40 {
            pacingStyle = isKorean ? "밸런스 리듬" : "Balanced"
        } else if avgDelta >= 0.25 {
            pacingStyle = isKorean ? "시네마틱" : "Cinematic"
        } else {
            pacingStyle = isKorean ? "차분한 원테이크" : "Steady"
        }
        let bestThumbIdx = beats.firstIndex(where: \.isBestThumbnail) ?? 0

        var headline = isKorean
            ? "첫 3초 훅 \(hookScore)점 · 평균 컷 \(String(format: "%.1f", avgCut))초 (\(pacingStyle))"
            : "Opening 3s Hook \(hookScore)/100 · Avg cut \(String(format: "%.1fs", avgCut)) (\(pacingStyle))"
        var titleHooks: [String] = isKorean ? [
            "단 3초 만에 시선을 사로잡는 핵심 장면",
            "아직도 모르면 손해인 비하인드 디테일",
            "결과부터 공개합니다 — 전후 비교 하이라이트"
        ] : [
            "Watch what happens in the first 3 seconds",
            "The one detail that changed the whole result",
            "Start with the payoff — full breakdown"
        ]
        var coachingTips: [String] = isKorean ? [
            openingBeats.contains(where: \.hasTextOverlay) ? "초반 3초 자막 훅이 잘 배치되어 무음 자동재생에 유리합니다." : "첫 1.5초 안에 짧은 핵심 키워드 자막을 넣으면 무음 시청 유지율이 크게 올라갑니다.",
            cutCount >= 2 ? "시각적 컷 전환 \(cutCount)회가 리듬감을 만들어 줍니다. 피크 프레임(\(formatTimestamp(beats[bestThumbIdx].timeSeconds)))을 커버로 활용해 보세요." : "중반부(\(formatTimestamp(duration * 0.45)))에 줌인이나 B-롤 컷 전환을 1회 추가하면 이탈을 줄일 수 있습니다.",
            "하단 원탭 버튼으로 무음 점프컷 정리 또는 베스트 썸네일 추출을 바로 실행할 수 있습니다."
        ] : [
            openingBeats.contains(where: \.hasTextOverlay) ? "Opening text overlay detected — strong fit for muted autoplay feeds." : "Add a bold 3–5 word caption inside the first 1.5s to win muted autoplay viewers.",
            cutCount >= 2 ? "\(cutCount) visual cuts keep retention brisk. Use \(formatTimestamp(beats[bestThumbIdx].timeSeconds)) as your hero cover thumbnail." : "Insert a subtle push-in or B-roll cut around \(formatTimestamp(duration * 0.45)) to refresh viewer attention.",
            "Trigger jump-cut silence removal or 9:16 reframing directly from the follow-up pills below."
        ]

        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            do {
                let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(
                    instructions: "You are a sharp short-form & YouTube video director. Respond in \(isKorean ? "Korean" : "English")."
                )
                let prompt = """
                Video: \(title), duration \(String(format: "%.1fs", duration)), \(resolutionLabel), \(fpsLabel), HDR=\(isHDR).
                First 3s Hook Score: \(hookScore)/100, Pacing: \(pacingScore)/100 (\(pacingStyle)), Cuts: \(cutCount), Avg cut: \(String(format: "%.1fs", avgCut)).
                Face in first 3s: \(openingBeats.contains(where: \.hasFace)), Text in first 3s: \(openingBeats.contains(where: \.hasTextOverlay)).
                Best thumbnail timestamp: \(formatTimestamp(beats[bestThumbIdx].timeSeconds)).
                User note: \(promptTopic ?? "")
                """
                let reply = try await session.respond(to: prompt, generating: VegaPaceInsight.self)
                let h = reply.content.headline.trimmingCharacters(in: .whitespacesAndNewlines)
                if !h.isEmpty { headline = h }
                let hooks = reply.content.titleHooks.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                if !hooks.isEmpty { titleHooks = Array(hooks.prefix(3)) }
                let tips = reply.content.tips.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                if !tips.isEmpty { coachingTips = Array(tips.prefix(3)) }
            } catch {
                // Keep deterministic coaching
            }
        }
        #endif

        let payload: [String: Any] = [
            "schema": "studio.vega.pacedirector.v1",
            "title": title,
            "sourceLabel": sourceLabel,
            "durationSeconds": duration,
            "resolutionLabel": resolutionLabel,
            "fpsLabel": fpsLabel,
            "isHDR": isHDR,
            "hookScore": hookScore,
            "pacingScore": pacingScore,
            "pacingStyle": pacingStyle,
            "avgCutSeconds": avgCut,
            "sceneCutCount": cutCount,
            "bestThumbnailIndex": bestThumbIdx,
            "accentHex": accentHex,
            "secondaryHex": secondaryHex,
            "headline": headline,
            "titleHooks": titleHooks,
            "coachingTips": coachingTips,
            "beats": beats.map { b in
                var dict: [String: Any] = [
                    "id": b.id,
                    "timeSeconds": b.timeSeconds,
                    "aestheticScore": b.aestheticScore,
                    "visualChange": b.visualChange,
                    "audioEnergy": b.audioEnergy,
                    "isSceneCut": b.isSceneCut,
                    "isBestThumbnail": b.isBestThumbnail,
                    "hasFace": b.hasFace,
                    "hasTextOverlay": b.hasTextOverlay,
                    "note": b.note
                ]
                if let tb = b.thumbnailJPEGBase64 { dict["thumbnailJPEGBase64"] = tb }
                return dict
            }
        ]

        let jsonData = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted])
        let base = videoURL?.deletingPathExtension().lastPathComponent ?? "PaceDirector"
        let outURL = makeTempOutputURL(baseName: base, ext: "pacedirector.json")
        try jsonData.write(to: outURL, options: .atomic)

        return StudioVegaEngineResult(
            output: makeOutputFile(url: outURL, displayFilename: "\(base).pacedirector.json"),
            summaryText: headline,
            companionText: nil
        )
    }

    // MARK: - 5. Semantic Vault & Multi-Doc Atlas (.semanticatlas.json)

    private static func extractTopKeywords(from text: String, limit: Int = 5) -> [String] {
        let stopWords: Set<String> = [
            "the", "and", "for", "with", "that", "this", "from", "are", "was", "were", "have", "has",
            "will", "can", "into", "about", "your", "their", "they", "them", "been", "being", "also",
            "more", "than", "when", "what", "which", "there", "these", "those", "only", "such", "some",
            "그리고", "하지만", "그러나", "대한", "위해", "통해", "있는", "없는", "하는", "되는", "입니다", "있습니다", "에서", "으로"
        ]
        var freq: [String: Int] = [:]
        let tagger = NLTagger(tagSchemes: [.lexicalClass])
        let sample = String(text.prefix(4000))
        tagger.string = sample
        tagger.enumerateTags(in: sample.startIndex..<sample.endIndex, unit: .word, scheme: .lexicalClass, options: [.omitWhitespace, .omitPunctuation, .omitOther]) { tag, range in
            if tag == .noun || tag == .organizationName || tag == .personalName || tag == .placeName || tag == .otherWord {
                let raw = String(sample[range]).trimmingCharacters(in: .whitespacesAndNewlines)
                let key = raw.lowercased()
                if key.count >= 2 && !stopWords.contains(key) && key.rangeOfCharacter(from: .letters) != nil {
                    freq[key, default: 0] += 1
                }
            }
            return true
        }
        return freq.sorted { $0.value > $1.value }.prefix(limit).map(\.key)
    }

    private static func tfidfCosine(_ a: [String: Double], _ b: [String: Double]) -> Double {
        guard !a.isEmpty && !b.isEmpty else { return 0 }
        var dot = 0.0
        for (k, v) in a {
            if let bv = b[k] { dot += v * bv }
        }
        let na = sqrt(a.values.reduce(0) { $0 + $1 * $1 })
        let nb = sqrt(b.values.reduce(0) { $0 + $1 * $1 })
        guard na > 0 && nb > 0 else { return 0 }
        return min(1.0, max(0.0, dot / (na * nb)))
    }

    private static func denseCosine(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count == b.count && !a.isEmpty else { return 0 }
        var dot = 0.0, na = 0.0, nb = 0.0
        vDSP_dotprD(a, 1, b, 1, &dot, vDSP_Length(a.count))
        vDSP_svesqD(a, 1, &na, vDSP_Length(a.count))
        vDSP_svesqD(b, 1, &nb, vDSP_Length(b.count))
        let denom = sqrt(na) * sqrt(nb)
        guard denom > 0 else { return 0 }
        return min(1.0, max(0.0, (dot / denom + 1.0) * 0.5))
    }

    static func parseSemanticAtlas(from url: URL) -> StudioSemanticAtlasDocument? {
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (root["schema"] as? String) == "studio.vega.semanticatlas.v1" else {
            return nil
        }
        let nodes: [StudioSemanticNode] = (root["nodes"] as? [[String: Any]] ?? []).enumerated().map { idx, item in
            StudioSemanticNode(
                id: item["id"] as? Int ?? idx,
                title: item["title"] as? String ?? "Node \(idx + 1)",
                subtitle: item["subtitle"] as? String ?? "",
                clusterID: item["clusterID"] as? Int ?? 0,
                clusterName: item["clusterName"] as? String ?? "Cluster",
                clusterHex: item["clusterHex"] as? String ?? "#6366F1",
                wordCount: item["wordCount"] as? Int ?? 0,
                languageCode: item["languageCode"] as? String ?? "en",
                keywords: item["keywords"] as? [String] ?? [],
                excerpt: item["excerpt"] as? String ?? "",
                x: item["x"] as? Double ?? 0.5,
                y: item["y"] as? Double ?? 0.5
            )
        }
        let edges: [StudioSemanticEdge] = (root["edges"] as? [[String: Any]] ?? []).enumerated().map { idx, item in
            StudioSemanticEdge(
                id: item["id"] as? String ?? "e-\(idx)",
                sourceID: item["sourceID"] as? Int ?? 0,
                targetID: item["targetID"] as? Int ?? 0,
                similarity: item["similarity"] as? Double ?? 0.3,
                isNearDuplicate: item["isNearDuplicate"] as? Bool ?? false
            )
        }
        guard !nodes.isEmpty else { return nil }
        return StudioSemanticAtlasDocument(
            title: root["title"] as? String ?? "Semantic Atlas",
            sourceLabel: root["sourceLabel"] as? String ?? "NaturalLanguage NLEmbedding",
            embeddingEngineLabel: root["embeddingEngineLabel"] as? String ?? "NLEmbedding",
            nodeCount: root["nodeCount"] as? Int ?? nodes.count,
            clusterCount: root["clusterCount"] as? Int ?? 1,
            avgSimilarityPercent: root["avgSimilarityPercent"] as? Int ?? 45,
            accentHex: root["accentHex"] as? String ?? "#6366F1",
            secondaryHex: root["secondaryHex"] as? String ?? "#06B6D4",
            headline: root["headline"] as? String ?? "",
            digest: root["digest"] as? String ?? "",
            themes: root["themes"] as? [String] ?? [],
            gapsAndConflicts: root["gapsAndConflicts"] as? [String] ?? [],
            nodes: nodes,
            edges: edges
        )
    }

    static func generateSemanticAtlasMarkdown(for doc: StudioSemanticAtlasDocument) -> String {
        var lines = [
            "# \(doc.title)",
            "",
            "> \(doc.headline)",
            "",
            doc.digest,
            ""
        ]
        if !doc.themes.isEmpty {
            lines.append("**Themes:** " + doc.themes.joined(separator: " · "))
            lines.append("")
        }
        lines.append("## Nodes (\(doc.nodeCount))")
        for n in doc.nodes {
            lines.append("- **\(n.title)** (`\(n.clusterName)`, \(n.wordCount)w) — \(n.keywords.prefix(4).joined(separator: ", "))")
        }
        if !doc.gapsAndConflicts.isEmpty {
            lines.append("")
            lines.append("## Overlaps & Knowledge Gaps")
            for g in doc.gapsAndConflicts {
                lines.append("- \(g)")
            }
        }
        return lines.joined(separator: "\n")
    }

    static func createOrInspectSemanticAtlas(_ files: [URL], promptTopic: String?) async throws -> StudioVegaEngineResult {
        if let existing = files.first(where: { $0.lastPathComponent.lowercased().hasSuffix(".semanticatlas.json") }),
           let parsed = parseSemanticAtlas(from: existing) {
            return StudioVegaEngineResult(
                output: makeOutputFile(url: existing, displayFilename: existing.lastPathComponent),
                summaryText: String(localized: "Loaded Semantic Atlas: \(parsed.nodeCount) nodes across \(parsed.clusterCount) cluster(s)."),
                companionText: nil
            )
        }

        let readableFiles = Array(files.filter {
            let ext = $0.pathExtension.lowercased()
            return ext == "pdf" || textExtensions.contains(ext) || imageExtensions.contains(ext)
        }.prefix(10))

        struct RawDocSlice {
            let title: String
            let subtitle: String
            let text: String
        }

        var slices: [RawDocSlice] = []
        if readableFiles.count >= 2 {
            for url in readableFiles {
                let txt = await extractPlainText(from: url, maxChars: 10_000)
                let body = txt.isEmpty ? url.deletingPathExtension().lastPathComponent : txt
                slices.append(RawDocSlice(
                    title: url.deletingPathExtension().lastPathComponent,
                    subtitle: url.pathExtension.uppercased(),
                    text: body
                ))
            }
        } else if let single = readableFiles.first {
            let full = await extractPlainText(from: single, maxChars: 18_000)
            let paragraphs = full
                .components(separatedBy: "\n\n")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { $0.count >= 30 }
            if paragraphs.count >= 3 {
                let bucketTarget = min(6, max(3, paragraphs.count))
                let chunkSize = max(1, Int(ceil(Double(paragraphs.count) / Double(bucketTarget))))
                for (i, start) in stride(from: 0, to: paragraphs.count, by: chunkSize).enumerated() {
                    let end = min(paragraphs.count, start + chunkSize)
                    let joined = paragraphs[start..<end].joined(separator: "\n\n")
                    let firstLine = joined.components(separatedBy: .newlines).first?.trimmingCharacters(in: CharacterSet(charactersIn: "#-*• ")) ?? "Section \(i + 1)"
                    let label = firstLine.count > 28 ? String(firstLine.prefix(26)) + "…" : firstLine
                    slices.append(RawDocSlice(
                        title: label.isEmpty ? "Section \(i + 1)" : label,
                        subtitle: "§\(i + 1)",
                        text: joined
                    ))
                }
            } else if !full.isEmpty {
                slices.append(RawDocSlice(title: single.deletingPathExtension().lastPathComponent, subtitle: single.pathExtension.uppercased(), text: full))
            }
        }

        let sampleCombined = slices.prefix(3).map(\.text).joined(separator: " ")
        let isKorean = prefersKorean(topic: promptTopic, sampleText: sampleCombined)
        var sourceLabel = "NaturalLanguage · NLEmbedding"

        if slices.isEmpty {
            sourceLabel = "Semantic Atlas Preview · Attach 2+ Docs"
            slices = isKorean ? [
                RawDocSlice(title: "제품 로드맵 Q1", subtitle: "MD", text: "Apple Intelligence 온디바이스 모델과 리퀴드 글래스 UI를 Studio 탭에 통합합니다. macOS와 iPadOS 동기화 성능을 40% 개선하고 지연 시간을 단축합니다."),
                RawDocSlice(title: "디자인 시스템 가이드", subtitle: "PDF", text: "리퀴드 글래스 굴절 림, 스프링 인터랙션, 다크모드 대비 기준 및 iPhone 컴팩트 레이아웃 토큰을 정의합니다."),
                RawDocSlice(title: "성능 벤치마크 메모", subtitle: "TXT", text: "Vision 26과 Accelerate vDSP 병렬 파이프라인으로 이미지 선별 속도가 2.4배 빨라졌고 메모리 사용량이 30% 감소했습니다."),
                RawDocSlice(title: "보안 · 프라이버시 정책", subtitle: "PDF", text: "모든 파일 변환, OCR, 음향 분석 및 임베딩 계산은 외부 서버 전송 없이 100% 온디바이스 Apple Silicon에서 실행됩니다."),
                RawDocSlice(title: "출시 마케팅 브리프", subtitle: "MD", text: "크리에이터와 개발자를 위한 원탭 지능형 스튜디오. 리퀴드 글래스 미학과 강력한 프라이버시 보장을 핵심 메시지로 전달합니다.")
            ] : [
                RawDocSlice(title: "Q1 Product Roadmap", subtitle: "MD", text: "Integrate on-device Apple Intelligence models and Liquid Glass UI across the Studio tab. Cut conversion latency by 40% across macOS and iPadOS."),
                RawDocSlice(title: "Design System Spec", subtitle: "PDF", text: "Defines Liquid Glass specular rims, tactile spring curves, dark mode contrast ratios, and compact iPhone adaptive stage tokens."),
                RawDocSlice(title: "Engine Benchmarks", subtitle: "TXT", text: "Vision 26 paired with Accelerate vDSP boosts burst photo ranking by 2.4x while trimming peak memory usage by 30%."),
                RawDocSlice(title: "Privacy Architecture", subtitle: "PDF", text: "All conversions, OCR, SoundAnalysis, and NLEmbedding math stay 100% on-device with zero cloud uploads."),
                RawDocSlice(title: "Launch Messaging", subtitle: "MD", text: "Position Studio as an intelligent native workspace combining Liquid Glass craft with private on-device Apple Silicon speed.")
            ]
        }

        let n = slices.count
        let recognizer = NLLanguageRecognizer()
        var langCodes: [String] = []
        var keywordsList: [[String]] = []
        var wordCounts: [Int] = []

        for s in slices {
            recognizer.reset()
            recognizer.processString(String(s.text.prefix(1200)))
            let lang = recognizer.dominantLanguage ?? (isKorean ? .korean : .english)
            langCodes.append(lang.rawValue)
            keywordsList.append(extractTopKeywords(from: s.text, limit: 5))
            wordCounts.append(max(1, s.text.split { $0.isWhitespace || $0.isNewline }.count))
        }

        // Try Apple NLEmbedding.sentenceEmbedding first; blend with TF-IDF for robust cross-domain accuracy
        let dominantNL = NLLanguage(rawValue: langCodes.first ?? (isKorean ? "ko" : "en"))
        let sentenceEmbedding = NLEmbedding.sentenceEmbedding(for: dominantNL) ?? NLEmbedding.sentenceEmbedding(for: .english)
        var denseVectors: [[Double]?] = Array(repeating: nil, count: n)
        var usedDense = false
        if let sentenceEmbedding {
            for i in 0..<n {
                let snippet = String(slices[i].text.prefix(600)).replacingOccurrences(of: "\n", with: " ")
                if let vec = sentenceEmbedding.vector(for: snippet) {
                    denseVectors[i] = vec
                    usedDense = true
                }
            }
        }
        let embeddingLabel = usedDense ? "Apple NLEmbedding" : "NaturalLanguage TF-IDF"

        // Build TF-IDF token maps
        var docTF: [[String: Double]] = []
        var df: [String: Int] = [:]
        for i in 0..<n {
            var counts: [String: Double] = [:]
            let tok = NLTokenizer(unit: .word)
            let sample = String(slices[i].text.prefix(4000)).lowercased()
            tok.string = sample
            tok.enumerateTokens(in: sample.startIndex..<sample.endIndex) { range, _ in
                let w = String(sample[range])
                if w.count >= 2 && w.rangeOfCharacter(from: .letters) != nil {
                    counts[w, default: 0] += 1
                }
                return true
            }
            for k in counts.keys { df[k, default: 0] += 1 }
            docTF.append(counts)
        }
        let tfidfMaps: [[String: Double]] = docTF.map { tf in
            var m: [String: Double] = [:]
            for (k, v) in tf {
                let idf = log(Double(n + 1) / Double((df[k] ?? 1))) + 1.0
                m[k] = v * idf
            }
            return m
        }

        var simMatrix = Array(repeating: Array(repeating: 0.0, count: n), count: n)
        var allPairSims: [Double] = []
        for i in 0..<n {
            simMatrix[i][i] = 1.0
            for j in (i + 1)..<n {
                let lexical = tfidfCosine(tfidfMaps[i], tfidfMaps[j])
                let sim: Double
                if let va = denseVectors[i], let vb = denseVectors[j] {
                    let dense = denseCosine(va, vb)
                    sim = min(0.99, max(0.05, dense * 0.65 + lexical * 0.35))
                } else {
                    sim = min(0.99, max(0.06, lexical))
                }
                simMatrix[i][j] = sim
                simMatrix[j][i] = sim
                allPairSims.append(sim)
            }
        }

        // Greedy similarity clustering
        let palette = ["#6366F1", "#06B6D4", "#EC4899", "#10B981", "#F59E0B", "#8B5CF6"]
        var clusterAssign = Array(repeating: -1, count: n)
        var nextCluster = 0
        let avgSim = allPairSims.isEmpty ? 0.5 : (allPairSims.reduce(0, +) / Double(allPairSims.count))
        let threshold = max(0.46, min(0.76, avgSim + 0.10))
        for i in 0..<n where clusterAssign[i] == -1 {
            clusterAssign[i] = nextCluster
            for j in (i + 1)..<n where clusterAssign[j] == -1 && simMatrix[i][j] >= threshold {
                clusterAssign[j] = nextCluster
            }
            nextCluster += 1
        }
        let clusterCount = max(1, nextCluster)

        // Deterministic circular init + spring-force 2D relaxation
        var px = (0..<n).map { i in 0.5 + 0.31 * cos(2.0 * .pi * Double(i) / Double(max(1, n)) - .pi / 2) }
        var py = (0..<n).map { i in 0.5 + 0.30 * sin(2.0 * .pi * Double(i) / Double(max(1, n)) - .pi / 2) }
        if n == 1 { px = [0.5]; py = [0.5] }
        if n >= 3 {
            for _ in 0..<36 {
                var fx = [Double](repeating: 0, count: n)
                var fy = [Double](repeating: 0, count: n)
                for i in 0..<n {
                    for j in (i + 1)..<n {
                        let dx = px[j] - px[i]
                        let dy = py[j] - py[i]
                        let dist = max(0.06, sqrt(dx * dx + dy * dy))
                        let ideal = 0.58 - simMatrix[i][j] * 0.36
                        let force = (dist - ideal) * 0.045
                        let ux = dx / dist, uy = dy / dist
                        fx[i] += ux * force; fy[i] += uy * force
                        fx[j] -= ux * force; fy[j] -= uy * force
                        if dist < 0.22 {
                            let rep = (0.22 - dist) * 0.14
                            fx[i] -= ux * rep; fy[i] -= uy * rep
                            fx[j] += ux * rep; fy[j] += uy * rep
                        }
                    }
                    // Gentle center gravity
                    fx[i] += (0.5 - px[i]) * 0.02
                    fy[i] += (0.5 - py[i]) * 0.02
                }
                for i in 0..<n {
                    px[i] = min(0.84, max(0.16, px[i] + fx[i]))
                    py[i] = min(0.82, max(0.18, py[i] + fy[i]))
                }
            }
        }

        // Cluster display names derived from top shared keyword
        var clusterNames: [Int: String] = [:]
        for cid in 0..<clusterCount {
            let memberKeys = (0..<n).filter { clusterAssign[$0] == cid }.flatMap { keywordsList[$0] }
            let bestKey = Dictionary(grouping: memberKeys, by: { $0 }).max(by: { $0.value.count < $1.value.count })?.key
            clusterNames[cid] = bestKey?.capitalized ?? (isKorean ? "그룹 \(cid + 1)" : "Cluster \(cid + 1)")
        }

        let nodes: [StudioSemanticNode] = (0..<n).map { i in
            let cid = clusterAssign[i]
            let cleanExcerpt = slices[i].text
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return StudioSemanticNode(
                id: i,
                title: slices[i].title,
                subtitle: slices[i].subtitle,
                clusterID: cid,
                clusterName: clusterNames[cid] ?? "Cluster",
                clusterHex: palette[cid % palette.count],
                wordCount: wordCounts[i],
                languageCode: langCodes[i],
                keywords: keywordsList[i],
                excerpt: String(cleanExcerpt.prefix(220)),
                x: px[i],
                y: py[i]
            )
        }

        var edges: [StudioSemanticEdge] = []
        for i in 0..<n {
            for j in (i + 1)..<n {
                let s = simMatrix[i][j]
                edges.append(StudioSemanticEdge(
                    id: "\(i)-\(j)",
                    sourceID: i,
                    targetID: j,
                    similarity: s,
                    isNearDuplicate: s >= 0.72
                ))
            }
        }
        edges.sort { $0.similarity > $1.similarity }

        let avgPct = Int((avgSim * 100.0).rounded())
        let title = readableFiles.count >= 2
            ? (isKorean ? "시맨틱 문서 아틀라스 (\(n)개)" : "Semantic Atlas (\(n) Docs)")
            : (readableFiles.first?.deletingPathExtension().lastPathComponent ?? (isKorean ? "시맨틱 문서 아틀라스" : "Semantic Document Atlas"))

        let topThemes = Array(Set(keywordsList.flatMap { $0.prefix(2) })).prefix(4).map { $0.capitalized }
        var headline = isKorean
            ? "\(n)개 노드를 \(clusterCount)개 의미 클러스터로 매핑 · 평균 유사도 \(avgPct)%"
            : "Mapped \(n) nodes into \(clusterCount) semantic cluster(s) · \(avgPct)% avg similarity"
        var digest = isKorean
            ? "\(embeddingLabel) 벡터로 문서 간 의미적 거리를 계산했습니다. 별자리 지도의 노드를 탭하거나 검색창에 키워드를 입력해 연관 내용을 즉시 탐색하세요."
            : "Computed pairwise semantic distances on-device with \(embeddingLabel). Tap any constellation node or search live to filter matching sources."
        var themes = topThemes.isEmpty ? [isKorean ? "핵심 개념" : "Core Concepts"] : Array(topThemes)
        var gaps: [String] = {
            var list: [String] = []
            if let strongest = edges.first {
                let a = nodes[strongest.sourceID].title
                let b = nodes[strongest.targetID].title
                let pct = Int((strongest.similarity * 100).rounded())
                list.append(isKorean
                    ? "가장 강한 연관: '\(a)' ↔ '\(b)' (유사도 \(pct)%)"
                    : "Strongest semantic link: '\(a)' ↔ '\(b)' (\(pct)% match)")
            }
            if let weakest = edges.last, edges.count >= 2 {
                let a = nodes[weakest.sourceID].title
                let b = nodes[weakest.targetID].title
                let pct = Int((weakest.similarity * 100).rounded())
                list.append(isKorean
                    ? "독립 주제 간극: '\(a)' ↔ '\(b)' (\(pct)%) — 연결 브리지 보강 검토"
                    : "Widest topic gap: '\(a)' ↔ '\(b)' (\(pct)%) — consider adding a bridge summary")
            }
            return list
        }()

        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            do {
                let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(
                    instructions: "You are a knowledge architect synthesizing a multi-document semantic map. Respond concisely in \(isKorean ? "Korean" : "English")."
                )
                let nodeBriefs = nodes.prefix(7).map {
                    "- \($0.title) [\($0.clusterName)]: \($0.keywords.joined(separator: ", ")) | \($0.excerpt.prefix(110))"
                }.joined(separator: "\n")
                let reply = try await session.respond(
                    to: "Nodes (\(n), \(clusterCount) clusters, avg similarity \(avgPct)%):\n\(nodeBriefs)",
                    generating: VegaAtlasInsight.self
                )
                let h = reply.content.headline.trimmingCharacters(in: .whitespacesAndNewlines)
                let d = reply.content.digest.trimmingCharacters(in: .whitespacesAndNewlines)
                if !h.isEmpty { headline = h }
                if !d.isEmpty { digest = d }
                let th = reply.content.themes.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                if !th.isEmpty { themes = Array(th.prefix(4)) }
                let gp = reply.content.gaps.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                if !gp.isEmpty { gaps = Array(gp.prefix(3)) }
            } catch {
                // Keep deterministic synthesis
            }
        }
        #endif

        let payload: [String: Any] = [
            "schema": "studio.vega.semanticatlas.v1",
            "title": title,
            "sourceLabel": sourceLabel,
            "embeddingEngineLabel": embeddingLabel,
            "nodeCount": nodes.count,
            "clusterCount": clusterCount,
            "avgSimilarityPercent": avgPct,
            "accentHex": palette[0],
            "secondaryHex": palette[1],
            "headline": headline,
            "digest": digest,
            "themes": themes,
            "gapsAndConflicts": gaps,
            "nodes": nodes.map { node in
                [
                    "id": node.id,
                    "title": node.title,
                    "subtitle": node.subtitle,
                    "clusterID": node.clusterID,
                    "clusterName": node.clusterName,
                    "clusterHex": node.clusterHex,
                    "wordCount": node.wordCount,
                    "languageCode": node.languageCode,
                    "keywords": node.keywords,
                    "excerpt": node.excerpt,
                    "x": node.x,
                    "y": node.y
                ] as [String: Any]
            },
            "edges": edges.map { e in
                [
                    "id": e.id,
                    "sourceID": e.sourceID,
                    "targetID": e.targetID,
                    "similarity": e.similarity,
                    "isNearDuplicate": e.isNearDuplicate
                ] as [String: Any]
            }
        ]

        let jsonData = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted])
        let base = readableFiles.first?.deletingPathExtension().lastPathComponent ?? "SemanticAtlas"
        let outURL = makeTempOutputURL(baseName: base, ext: "semanticatlas.json")
        try jsonData.write(to: outURL, options: .atomic)

        return StudioVegaEngineResult(
            output: makeOutputFile(url: outURL, displayFilename: "\(base).semanticatlas.json"),
            summaryText: headline,
            companionText: nil
        )
    }
}
