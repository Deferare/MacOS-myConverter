import Accelerate
import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia
import CryptoKit
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers
#if canImport(JavaScriptCore)
import JavaScriptCore
#endif
#if canImport(TabularData)
import TabularData
#endif
#if canImport(ShazamKit)
import ShazamKit
#endif
#if canImport(MediaIntelligence)
import MediaIntelligence
#endif
#if canImport(Vision)
import Vision
#endif
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Studio Sirius Engine Errors

nonisolated enum StudioSiriusEngineError: LocalizedError, Sendable {
    case codeForgeFailed(String)
    case dataScopeFailed
    case faceCastFailed
    case videoHighlightsFailed
    case audioIDFailed

    var errorDescription: String? {
        switch self {
        case .codeForgeFailed(let detail):
            detail.isEmpty
                ? String(localized: "Unable to execute sandboxed JavaScript transform.")
                : detail
        case .dataScopeFailed:
            String(localized: "Unable to profile tabular dataset with TabularData.")
        case .faceCastFailed:
            String(localized: "Unable to detect and group faces across media.")
        case .videoHighlightsFailed:
            String(localized: "Unable to analyze video highlights and keyframes.")
        case .audioIDFailed:
            String(localized: "Unable to generate ShazamKit acoustic fingerprint.")
        }
    }
}

// MARK: - Shared Result Type

nonisolated struct StudioSiriusEngineResult: Sendable {
    let output: StudioOutputFile
    let summaryText: String
    let companionText: String?
}

// MARK: - 1. Live Code Forge & Data Sandbox (.codelab.json)

nonisolated struct StudioCodeForgeFileInput: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let filename: String
    let fileExtension: String
    let byteCount: Int
    let content: String
    let wasTruncated: Bool
}

nonisolated struct StudioCodeForgeRunResult: Codable, Hashable, Sendable {
    let succeeded: Bool
    let outputText: String
    let outputFormat: String // "json", "csv", "markdown", "svg", "text"
    let consoleLogs: [String]
    let errorMessage: String?
    let elapsedMilliseconds: Double
    let outputBytes: Int
    let outputLineCount: Int
    let inputLineCount: Int
    let detectedRows: [[String]]?
}

nonisolated struct StudioCodeForgeDocument: Codable, Sendable {
    let schemaVersion: Int
    let title: String
    let prompt: String
    let summary: String
    let engineLabel: String
    let accentHex: String
    let secondaryHex: String
    let suggestedOutputFilename: String
    let suggestedOutputExtension: String
    let repairAttempts: Int
    let notes: [String]
    let script: String
    let inputs: [StudioCodeForgeFileInput]
    let runResult: StudioCodeForgeRunResult
}

// MARK: - 2. DataScope Statistical DataFrame Profiler (.datascope.json)

nonisolated struct StudioDataScopeBin: Codable, Identifiable, Hashable, Sendable {
    let id: Int
    let label: String
    let lowerBound: Double
    let upperBound: Double
    let count: Int
}

nonisolated struct StudioDataScopeCategoryFreq: Codable, Identifiable, Hashable, Sendable {
    let id: Int
    let value: String
    let count: Int
    let share: Double // 0...1
}

nonisolated struct StudioDataScopeColumn: Codable, Identifiable, Hashable, Sendable {
    let id: Int
    let name: String
    let inferredType: String // "integer", "decimal", "boolean", "date", "text"
    let nonNullCount: Int
    let nullCount: Int
    let nullPercent: Double
    let uniqueCount: Int
    let mean: Double?
    let median: Double?
    let stdDev: Double?
    let minVal: Double?
    let q1: Double?
    let q3: Double?
    let maxVal: Double?
    let skewness: Double?
    let histogram: [StudioDataScopeBin]
    let topCategories: [StudioDataScopeCategoryFreq]
    let sampleValues: [String]
}

nonisolated struct StudioDataScopeCorrelation: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let columnA: String
    let columnB: String
    let rValue: Double // -1...1
    let strength: String // "strong", "moderate", "weak"
}

nonisolated struct StudioDataScopeAnomaly: Codable, Identifiable, Hashable, Sendable {
    let id: Int
    let rowIndex: Int // 1-based data row
    let columnName: String
    let rawValue: String
    let numericValue: Double
    let zScore: Double
    let expectedRange: String
    let severity: String // "high", "medium"
}

nonisolated struct StudioDataScopeDocument: Codable, Sendable {
    let schemaVersion: Int
    let title: String
    let sourceFilename: String
    let engineLabel: String
    let delimiterLabel: String
    let accentHex: String
    let secondaryHex: String
    let rowCount: Int
    let columnCount: Int
    let duplicateRowCount: Int
    let missingCellCount: Int
    let completenessScore: Int // 0...100
    let healthScore: Int // 0...100
    let estimatedMemoryBytes: Int
    let headline: String
    let insights: [String]
    let cleanupSuggestions: [String]
    let columns: [StudioDataScopeColumn]
    let numericColumnNames: [String]
    let correlationMatrix: [[Double]]
    let topCorrelations: [StudioDataScopeCorrelation]
    let anomalies: [StudioDataScopeAnomaly]
    let previewHeaders: [String]
    let previewRows: [[String]]
}

// MARK: - 3. Face Cast & People Cluster Studio (.facecast.json)

nonisolated struct StudioFaceBox: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let personID: String
    let x: Double      // normalized 0...1 top-left UI coordinates
    let y: Double
    let width: Double
    let height: Double
    let qualityScore: Int // 0...100
}

nonisolated struct StudioFaceAssetFrame: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let filename: String
    let timestampLabel: String?
    let faceCount: Int
    let previewJPEGBase64: String?
    let faces: [StudioFaceBox]
}

nonisolated struct StudioFacePersonCluster: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let defaultName: String
    let appearanceCount: Int
    let averageQuality: Int
    let bestAssetFilename: String
    let accentHex: String
    let avatarJPEGBase64: String?
    let assetIDs: [String]
    let coAppearsWithIDs: [String]
}

nonisolated struct StudioFaceCoAppearance: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let personAID: String
    let personBID: String
    let sharedPhotoCount: Int
}

nonisolated struct StudioFaceCastDocument: Codable, Sendable {
    let schemaVersion: Int
    let title: String
    let sourceLabel: String
    let engineLabel: String
    let accentHex: String
    let secondaryHex: String
    let totalAssetsAnalyzed: Int
    let totalFacesDetected: Int
    let uniquePeopleCount: Int
    let groupShotCount: Int
    let headline: String
    let tips: [String]
    let people: [StudioFacePersonCluster]
    let assets: [StudioFaceAssetFrame]
    let coAppearances: [StudioFaceCoAppearance]
}

// MARK: - 4. Neural Video Highlight & Keyframe Director (.highlights.json)

nonisolated struct StudioHighlightEnergyPoint: Codable, Identifiable, Hashable, Sendable {
    let id: Int
    let timeSeconds: Double
    let energy: Double // 0...1
    let isInsideHighlight: Bool
}

nonisolated struct StudioHighlightClip: Codable, Identifiable, Hashable, Sendable {
    let id: Int
    let rank: Int
    let label: String
    let captionHook: String
    let startSeconds: Double
    let endSeconds: Double
    let durationSeconds: Double
    let score: Int // 0...100
    let energyPeak: Double // 0...1
    let thumbnailJPEGBase64: String?
}

nonisolated struct StudioVideoHighlightsDocument: Codable, Sendable {
    let schemaVersion: Int
    let title: String
    let sourceFilename: String
    let engineLabel: String
    let accentHex: String
    let secondaryHex: String
    let durationSeconds: Double
    let width: Int
    let height: Int
    let fps: Double
    let heroKeyFrameSeconds: Double
    let heroPosterJPEGBase64: String?
    let totalHighlightDurationSeconds: Double
    let headline: String
    let editingNotes: [String]
    let energyCurve: [StudioHighlightEnergyPoint]
    let clips: [StudioHighlightClip]
}

// MARK: - 5. ShazamKit Acoustic ID & Audio Fingerprint Lab (.audioid.json)

nonisolated struct StudioAudioIDTrack: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let filename: String
    let durationSeconds: Double
    let sampleRate: Int
    let channels: Int
    let fileSizeBytes: Int64
    let fileSHA256Short: String
    let fileSHA256Full: String
    let signatureSHA256Short: String
    let signatureByteCount: Int
    let signatureDurationSeconds: Double
    let shazamSignatureBase64: String?
    let peakDBFS: Double
    let rmsDBFS: Double
    let crestFactorDB: Double
    let silenceRatio: Double // 0...1
    let warmthPercent: Int   // 0...100
    let brightnessPercent: Int // 0...100
    let spectralBands: [Double] // 8 normalized bands 0...1
    let glyphPoints: [Double]   // 24 deterministic radial points 0...1 derived from SHSignature bytes
    let accentHex: String
}

nonisolated struct StudioAudioIDMatch: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let queryTrackID: String
    let queryFilename: String
    let referenceTrackID: String
    let referenceFilename: String
    let matchKind: String // "shazam_exact", "shazam_segment", "spectral_similar", "internal_loop"
    let confidencePercent: Int // 0...100
    let queryOffsetSeconds: Double
    let referenceOffsetSeconds: Double
    let frequencySkew: Double
    let note: String
}

nonisolated struct StudioAudioIDDocument: Codable, Sendable {
    let schemaVersion: Int
    let title: String
    let sourceLabel: String
    let engineLabel: String
    let accentHex: String
    let secondaryHex: String
    let totalTracks: Int
    let shazamMatchCount: Int
    let duplicateRiskLabel: String // "Unique", "Shared Segment", "Duplicate Found", "Loop Detected"
    let headline: String
    let tips: [String]
    let tracks: [StudioAudioIDTrack]
    let matches: [StudioAudioIDMatch]
    let similarityMatrix: [[Int]] // 0...100 percentages
}

// MARK: - Studio Sirius Apple Engines

nonisolated enum StudioSiriusAppleEngines {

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
    private static let tabularExtensions: Set<String> = [
        "csv", "tsv", "json", "ndjson", "jsonl"
    ]

    private static let paletteHexPairs: [(String, String)] = [
        ("#3B82F6", "#06B6D4"),
        ("#8B5CF6", "#EC4899"),
        ("#10B981", "#14B8A6"),
        ("#F59E0B", "#F97316"),
        ("#F43F5E", "#A855F7"),
        ("#0EA5E9", "#6366F1"),
        ("#22C55E", "#06B6D4"),
        ("#EC4899", "#F59E0B")
    ]

    // MARK: - Shared Helpers

    private static func prefersKorean(topic: String?, sampleText: String = "") -> Bool {
        let combined = "\(topic ?? "") \(sampleText.prefix(240))"
        if combined.unicodeScalars.contains(where: {
            (0xAC00...0xD7A3).contains($0.value) || (0x3131...0x318E).contains($0.value)
        }) {
            return true
        }
        return Locale.preferredLanguages.first?.lowercased().hasPrefix("ko") == true
            && (topic?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    private static func makeTempOutputURL(baseName: String, ext: String) -> URL {
        let cleaned = baseName
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let safeBase = cleaned.isEmpty ? "StudioSirius" : String(cleaned.prefix(44))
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

    private static func writeEncodedJSON<T: Encodable>(
        _ value: T,
        baseName: String,
        compoundSuffix: String
    ) throws -> StudioOutputFile {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(value)
        let url = makeTempOutputURL(baseName: baseName, ext: "\(compoundSuffix).json")
        try data.write(to: url, options: .atomic)
        let display = "\(baseName.isEmpty ? "Studio" : String(baseName.prefix(40))).\(compoundSuffix).json"
        return makeOutputFile(url: url, displayFilename: display)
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
        ) else {
            return cgImage
        }
        ctx.interpolationQuality = .high
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: nw, height: nh))
        return ctx.makeImage() ?? cgImage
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

    private static func encodeCGImageToPNG(_ cgImage: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data as CFMutableData, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    static func formatTimecode(_ seconds: Double) -> String {
        let clamped = max(0, seconds)
        let totalSecs = Int(clamped.rounded(.down))
        let mins = totalSecs / 60
        let secs = totalSecs % 60
        let hrs = mins / 60
        let remMins = mins % 60
        if hrs > 0 {
            return String(format: "%d:%02d:%02d", hrs, remMins, secs)
        }
        return String(format: "%d:%02d", mins, secs)
    }

    private static func formatSMPTE(_ seconds: Double, fps: Double) -> String {
        let rate = max(1, Int(fps.rounded()))
        let totalFrames = max(0, Int((seconds * Double(rate)).rounded()))
        let frames = totalFrames % rate
        let totalSeconds = totalFrames / rate
        let secs = totalSeconds % 60
        let mins = (totalSeconds / 60) % 60
        let hrs = totalSeconds / 3600
        return String(format: "%02d:%02d:%02d:%02d", hrs, mins, secs, frames)
    }

    private static func sha256Hex(of data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func dominantHexColor(for cgImage: CGImage) -> (primary: String, secondary: String) {
        let tiny = resizeCGImage(cgImage, maxDimension: 18)
        guard let provider = tiny.dataProvider,
              let cfData = provider.data,
              let ptr = CFDataGetBytePtr(cfData) else {
            return ("#3B82F6", "#06B6D4")
        }
        let bpp = max(1, tiny.bitsPerPixel / 8)
        let bpr = tiny.bytesPerRow
        var bestSat: Double = -1
        var bestR = 59, bestG = 130, bestB = 246
        var rSum = 0.0, gSum = 0.0, bSum = 0.0, count = 0.0
        for y in 0..<tiny.height {
            for x in 0..<tiny.width {
                let offset = y * bpr + x * bpp
                guard offset + 2 < CFDataGetLength(cfData) else { continue }
                let r = Double(ptr[offset]) / 255.0
                let g = Double(ptr[offset + 1]) / 255.0
                let b = Double(ptr[offset + 2]) / 255.0
                rSum += r; gSum += g; bSum += b; count += 1
                let maxC = max(r, max(g, b))
                let minC = min(r, min(g, b))
                let sat = maxC > 0.08 ? (maxC - minC) / maxC : 0
                let lum = 0.299 * r + 0.587 * g + 0.114 * b
                let score = sat * (1.0 - abs(lum - 0.52))
                if score > bestSat && maxC > 0.22 {
                    bestSat = score
                    bestR = Int((r * 255).rounded())
                    bestG = Int((g * 255).rounded())
                    bestB = Int((b * 255).rounded())
                }
            }
        }
        if bestSat < 0.14 {
            return ("#3B82F6", "#06B6D4")
        }
        let avgR = count > 0 ? min(255, max(40, Int(((rSum / count) * 0.7 + 0.25) * 255))) : 99
        let avgG = count > 0 ? min(255, max(40, Int(((gSum / count) * 0.7 + 0.25) * 255))) : 102
        let avgB = count > 0 ? min(255, max(40, Int(((bSum / count) * 0.7 + 0.25) * 255))) : 241
        return (
            String(format: "#%02X%02X%02X", bestR, bestG, bestB),
            String(format: "#%02X%02X%02X", avgR, avgG, avgB)
        )
    }

    // MARK: - ================================================================
    // MARK: 1. LIVE CODE FORGE & DATA SANDBOX (.codelab.json) — JavaScriptCore
    // MARK: ================================================================

    static func parseCodeForge(from data: Data) -> StudioCodeForgeDocument? {
        try? JSONDecoder().decode(StudioCodeForgeDocument.self, from: data)
    }

    /// Saves the transformed text output of a `.codelab.json` run to a real standalone file ready for export.
    static func writeCodeForgeTransformedArtifact(
        outputText: String,
        suggestedFilename: String,
        suggestedExtension: String
    ) throws -> URL {
        let base = URL(fileURLWithPath: suggestedFilename).deletingPathExtension().lastPathComponent
        let cleanExt = suggestedExtension
            .trimmingCharacters(in: CharacterSet(charactersIn: ". \t\n"))
            .lowercased()
        let ext = cleanExt.isEmpty ? "txt" : String(cleanExt.prefix(10))
        let outURL = makeTempOutputURL(baseName: base.isEmpty ? "transformed" : base, ext: ext)
        try outputText.write(to: outURL, atomically: true, encoding: .utf8)
        return outURL
    }

    /// Instruments basic JS loop constructs (`for (...) {`, `while (...) {`, `do {`) with a lightweight
    /// iteration & wall-clock watchdog call (`__studioGuard();`) using only public, App-Store-safe JS.
    private static func instrumentLoopGuards(_ source: String) -> String {
        guard let regex = try? NSRegularExpression(
            pattern: #"\b(for\s*\([^;{}]*;[^;{}]*;[^;{}]*\)|for\s*\([^;{}]*\b(?:of|in)\b[^;{}]*\)|while\s*\([^{}]*\)|do)\s*\{"#,
            options: []
        ) else {
            return source
        }
        let ns = source as NSString
        let matches = regex.matches(in: source, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return source }
        let mutable = NSMutableString(string: source)
        for match in matches.reversed() {
            let insertAt = match.range.location + match.range.length
            mutable.insert(" __studioGuard(); ", at: insertAt)
        }
        return mutable as String
    }

    private static let jsSandboxPrelude: String = #"""
    const __studioLogs = [];
    const console = Object.freeze({
        log: (...args) => {
            if (__studioLogs.length < 80) {
                __studioLogs.push(args.map(v => typeof v === 'string' ? v : JSON.stringify(v)).join(' '));
            }
        },
        warn: (...args) => console.log('[warn]', ...args),
        error: (...args) => console.log('[error]', ...args),
        info: (...args) => console.log(...args)
    });

    function __splitDelimitedLine(line, sep) {
        const out = [];
        let cur = '';
        let inQuotes = false;
        for (let i = 0; i < line.length; i++) {
            const ch = line[i];
            if (ch === '"') {
                if (inQuotes && line[i + 1] === '"') {
                    cur += '"';
                    i++;
                } else {
                    inQuotes = !inQuotes;
                }
            } else if (ch === sep && !inQuotes) {
                out.push(cur.trim());
                cur = '';
            } else {
                cur += ch;
            }
        }
        out.push(cur.trim());
        return out;
    }

    const Studio = Object.freeze({
        parseCSV: (text, sep) => {
            const raw = String(text || '').replace(/\r\n/g, '\n').replace(/\r/g, '\n').trim();
            if (!raw) return [];
            const lines = raw.split('\n').filter(l => l.trim().length > 0);
            if (!lines.length) return [];
            const delimiter = sep || (lines[0].includes('\t') ? '\t' : ((lines[0].match(/;/g) || []).length > (lines[0].match(/,/g) || []).length ? ';' : ','));
            const headers = __splitDelimitedLine(lines[0], delimiter).map((h, i) => h || `col_${i + 1}`);
            const rows = [];
            for (let i = 1; i < lines.length; i++) {
                __studioGuard();
                const vals = __splitDelimitedLine(lines[i], delimiter);
                const obj = {};
                headers.forEach((h, idx) => {
                    const v = vals[idx] ?? '';
                    const num = v !== '' && !isNaN(Number(v.replace(/[,$%]/g, ''))) && /^[+-]?[$€£¥₩]?[\d,.]+%?$/.test(v)
                        ? Number(v.replace(/[,$€£¥₩%]/g, ''))
                        : v;
                    obj[h] = num;
                });
                rows.push(obj);
            }
            return rows;
        },
        parseTSV: (text) => Studio.parseCSV(text, '\t'),
        toCSV: (rows) => {
            if (!Array.isArray(rows) || rows.length === 0) return '';
            const first = rows[0];
            if (Array.isArray(first)) {
                return rows.map(r => r.map(c => {
                    const s = c == null ? '' : String(c);
                    return /[,"\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
                }).join(',')).join('\n');
            }
            const keySet = [];
            rows.forEach(r => {
                if (r && typeof r === 'object') {
                    Object.keys(r).forEach(k => { if (!keySet.includes(k)) keySet.push(k); });
                }
            });
            const esc = v => {
                const s = v == null ? '' : (typeof v === 'object' ? JSON.stringify(v) : String(v));
                return /[,"\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
            };
            return [keySet.map(esc).join(','), ...rows.map(r => keySet.map(k => esc(r ? r[k] : '')).join(','))].join('\n');
        },
        parseJSON: (text) => JSON.parse(String(text || 'null')),
        parseJSONL: (text) => String(text || '').split(/\r?\n/).filter(l => l.trim()).map(l => JSON.parse(l)),
        toJSON: (val, indent = 2) => JSON.stringify(val, null, indent),
        groupBy: (arr, keyOrFn) => {
            const fn = typeof keyOrFn === 'function' ? keyOrFn : (item => item?.[keyOrFn]);
            return (arr || []).reduce((acc, item) => {
                const k = String(fn(item) ?? 'unknown');
                (acc[k] = acc[k] || []).push(item);
                return acc;
            }, {});
        },
        sortBy: (arr, keyOrFn, desc = false) => {
            const fn = typeof keyOrFn === 'function' ? keyOrFn : (item => item?.[keyOrFn]);
            return [...(arr || [])].sort((a, b) => {
                const va = fn(a), vb = fn(b);
                const cmp = (typeof va === 'number' && typeof vb === 'number')
                    ? va - vb
                    : String(va ?? '').localeCompare(String(vb ?? ''));
                return desc ? -cmp : cmp;
            });
        },
        unique: (arr, keyOrFn) => {
            if (!keyOrFn) return [...new Set(arr || [])];
            const fn = typeof keyOrFn === 'function' ? keyOrFn : (item => item?.[keyOrFn]);
            const seen = new Set();
            return (arr || []).filter(item => {
                const k = JSON.stringify(fn(item));
                if (seen.has(k)) return false;
                seen.add(k);
                return true;
            });
        },
        countBy: (arr, keyOrFn) => {
            const fn = typeof keyOrFn === 'function' ? keyOrFn : (item => item?.[keyOrFn]);
            const map = {};
            (arr || []).forEach(item => {
                const k = String(fn(item) ?? 'unknown');
                map[k] = (map[k] || 0) + 1;
            });
            return Object.entries(map).map(([key, count]) => ({ key, count })).sort((a, b) => b.count - a.count);
        },
        stats: (values) => {
            const nums = (values || []).map(Number).filter(n => Number.isFinite(n)).sort((a, b) => a - b);
            if (!nums.length) return { count: 0, sum: 0, mean: 0, median: 0, min: 0, max: 0, stdDev: 0 };
            const sum = nums.reduce((a, b) => a + b, 0);
            const mean = sum / nums.length;
            const mid = Math.floor(nums.length / 2);
            const median = nums.length % 2 ? nums[mid] : (nums[mid - 1] + nums[mid]) / 2;
            const variance = nums.reduce((a, b) => a + (b - mean) ** 2, 0) / nums.length;
            return {
                count: nums.length,
                sum: Number(sum.toFixed(4)),
                mean: Number(mean.toFixed(4)),
                median: Number(median.toFixed(4)),
                min: nums[0],
                max: nums[nums.length - 1],
                stdDev: Number(Math.sqrt(variance).toFixed(4))
            };
        },
        flatten: (obj, prefix = '', out = {}) => {
            if (!obj || typeof obj !== 'object') return out;
            for (const [k, v] of Object.entries(obj)) {
                const key = prefix ? `${prefix}.${k}` : k;
                if (v && typeof v === 'object' && !Array.isArray(v)) {
                    Studio.flatten(v, key, out);
                } else {
                    out[key] = Array.isArray(v) ? JSON.stringify(v) : v;
                }
            }
            return out;
        },
        slugify: (s) => String(s || '').toLowerCase().trim().replace(/[^a-z0-9가-힣]+/g, '-').replace(/^-|-$/g, '')
    });
    """#

    /// Executes user/AI-authored ES6 JavaScript inside an isolated `JavaScriptCore` VM with zero FS/network access,
    /// loop-iteration guardrails, output size capping, and a strict async timeout race.
    static func executeSandboxedJavaScript(
        script: String,
        files: [StudioCodeForgeFileInput],
        timeoutSeconds: Double = 2.8
    ) async -> StudioCodeForgeRunResult {
        let inputLines = files.reduce(0) { acc, item in
            acc + (item.content.isEmpty ? 0 : item.content.components(separatedBy: .newlines).count)
        }
        #if canImport(JavaScriptCore)
        let clampedTimeout = min(max(timeoutSeconds, 0.5), 6.0)
        return await withTaskGroup(of: StudioCodeForgeRunResult?.self) { group in
            group.addTask {
                await withCheckedContinuation { continuation in
                    DispatchQueue.global(qos: .userInitiated).async {
                        let result = runJSContextSynchronously(
                            script: script,
                            files: files,
                            inputLines: inputLines,
                            deadlineSeconds: clampedTimeout
                        )
                        continuation.resume(returning: result)
                    }
                }
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(clampedTimeout + 0.45))
                return nil
            }
            for await maybe in group {
                group.cancelAll()
                if let res = maybe {
                    return res
                }
                return StudioCodeForgeRunResult(
                    succeeded: false,
                    outputText: "",
                    outputFormat: "text",
                    consoleLogs: [],
                    errorMessage: String(localized: "Script exceeded the sandbox time limit (\(String(format: "%.1fs", clampedTimeout)))."),
                    elapsedMilliseconds: clampedTimeout * 1000.0,
                    outputBytes: 0,
                    outputLineCount: 0,
                    inputLineCount: inputLines,
                    detectedRows: nil
                )
            }
            return StudioCodeForgeRunResult(
                succeeded: false,
                outputText: "",
                outputFormat: "text",
                consoleLogs: [],
                errorMessage: String(localized: "Sandbox execution was cancelled."),
                elapsedMilliseconds: 0,
                outputBytes: 0,
                outputLineCount: 0,
                inputLineCount: inputLines,
                detectedRows: nil
            )
        }
        #else
        return StudioCodeForgeRunResult(
            succeeded: false,
            outputText: "",
            outputFormat: "text",
            consoleLogs: [],
            errorMessage: String(localized: "JavaScriptCore is unavailable on this platform."),
            elapsedMilliseconds: 0,
            outputBytes: 0,
            outputLineCount: 0,
            inputLineCount: inputLines,
            detectedRows: nil
        )
        #endif
    }

    #if canImport(JavaScriptCore)
    private static func runJSContextSynchronously(
        script: String,
        files: [StudioCodeForgeFileInput],
        inputLines: Int,
        deadlineSeconds: Double
    ) -> StudioCodeForgeRunResult {
        let start = CFAbsoluteTimeGetCurrent()
        let deadline = start + deadlineSeconds
        var opCount = 0
        let maxOps = 1_500_000

        guard let vm = JSVirtualMachine(), let ctx = JSContext(virtualMachine: vm) else {
            return StudioCodeForgeRunResult(
                succeeded: false,
                outputText: "",
                outputFormat: "text",
                consoleLogs: [],
                errorMessage: "Failed to initialize JSVirtualMachine.",
                elapsedMilliseconds: 0,
                outputBytes: 0,
                outputLineCount: 0,
                inputLineCount: inputLines,
                detectedRows: nil
            )
        }

        var capturedError: String?
        ctx.exceptionHandler = { _, exception in
            if let exception {
                let line = exception.objectForKeyedSubscript("line")?.toInt32() ?? 0
                let msg = exception.toString() ?? "JavaScript runtime error"
                capturedError = line > 0 ? "Line \(line): \(msg)" : msg
            }
        }

        // Remove unsafe/dynamic eval hooks inside the sandboxed realm
        ctx.evaluateScript("Object.defineProperty(globalThis, 'eval', { value: () => { throw new Error('eval is disabled in Studio Sandbox'); }, configurable: false });")

        let guardBlock: @convention(block) () -> Bool = {
            opCount += 1
            if opCount > maxOps {
                return false
            }
            if opCount & 1023 == 0 && CFAbsoluteTimeGetCurrent() > deadline {
                return false
            }
            return true
        }
        ctx.setObject(unsafeBitCast(guardBlock, to: AnyObject.self), forKeyedSubscript: "__nativeGuard" as NSString)
        ctx.evaluateScript("function __studioGuard() { if (!__nativeGuard()) { throw new Error('Sandbox execution budget exceeded (infinite loop or timeout).'); } }")
        ctx.evaluateScript(jsSandboxPrelude)

        let payload: [[String: Any]] = files.map { f in
            [
                "name": f.filename,
                "filename": f.filename,
                "ext": f.fileExtension,
                "size": f.byteCount,
                "content": f.content,
                "text": f.content
            ]
        }
        ctx.setObject(payload, forKeyedSubscript: "files" as NSString)
        ctx.setObject(files.first?.content ?? "", forKeyedSubscript: "input" as NSString)

        let instrumented = instrumentLoopGuards(script)
        let runnerSource = """
        (function() {
            \(instrumented)
            if (typeof transform === 'function') {
                return transform(files);
            }
            if (typeof run === 'function') {
                return run(files);
            }
            if (typeof main === 'function') {
                return main(files);
            }
            return undefined;
        })();
        """

        let rawResult = ctx.evaluateScript(runnerSource)
        let elapsedMs = max(0.01, (CFAbsoluteTimeGetCurrent() - start) * 1000.0)

        let logs: [String] = (ctx.objectForKeyedSubscript("__studioLogs")?.toArray() as? [String]) ?? []

        if let capturedError {
            return StudioCodeForgeRunResult(
                succeeded: false,
                outputText: "",
                outputFormat: "text",
                consoleLogs: logs,
                errorMessage: capturedError,
                elapsedMilliseconds: (elapsedMs * 100).rounded() / 100,
                outputBytes: 0,
                outputLineCount: 0,
                inputLineCount: inputLines,
                detectedRows: nil
            )
        }

        let maxBytes = 2_500_000
        var rendered = ""
        var format = "text"

        if let val = rawResult, !val.isUndefined, !val.isNull {
            if val.isString {
                rendered = val.toString() ?? ""
            } else if val.isNumber || val.isBoolean {
                rendered = val.toString() ?? ""
            } else if let jsonStr = ctx.evaluateScript("(v => JSON.stringify(v, null, 2))")?.call(withArguments: [val])?.toString(),
                      jsonStr != "undefined" {
                rendered = jsonStr
                format = "json"
            } else {
                rendered = val.toString() ?? ""
            }
        } else if !logs.isEmpty {
            rendered = logs.joined(separator: "\n")
        }

        if rendered.utf8.count > maxBytes {
            rendered = String(rendered.prefix(400_000)) + "\n… [truncated at sandbox output limit]"
        }

        let trimmed = rendered.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            if let d = trimmed.data(using: .utf8), (try? JSONSerialization.jsonObject(with: d)) != nil {
                format = "json"
            }
        } else if trimmed.lowercased().hasPrefix("<svg") {
            format = "svg"
        } else if trimmed.hasPrefix("# ") || trimmed.contains("\n## ") || trimmed.contains("\n| ") {
            format = "markdown"
        } else {
            let lines = trimmed.components(separatedBy: .newlines).filter { !$0.isEmpty }
            if lines.count >= 2 {
                let c0 = lines[0].filter { $0 == "," }.count
                let c1 = lines[1].filter { $0 == "," }.count
                if c0 >= 1 && c0 == c1 {
                    format = "csv"
                }
            }
        }

        let detectedRows = extractPreviewTableRows(from: rendered, format: format)
        let outLines = rendered.isEmpty ? 0 : rendered.components(separatedBy: .newlines).count

        return StudioCodeForgeRunResult(
            succeeded: true,
            outputText: rendered,
            outputFormat: format,
            consoleLogs: logs,
            errorMessage: nil,
            elapsedMilliseconds: (elapsedMs * 100).rounded() / 100,
            outputBytes: rendered.utf8.count,
            outputLineCount: outLines,
            inputLineCount: inputLines,
            detectedRows: detectedRows
        )
    }
    #endif

    private static func extractPreviewTableRows(from text: String, format: String) -> [[String]]? {
        if format == "json",
           let data = text.data(using: .utf8),
           let array = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]],
           !array.isEmpty {
            var keys: [String] = []
            for row in array.prefix(40) {
                for key in row.keys.sorted() where !keys.contains(key) {
                    keys.append(key)
                    if keys.count >= 12 { break }
                }
            }
            guard !keys.isEmpty else { return nil }
            var rows: [[String]] = [keys]
            for item in array.prefix(60) {
                rows.append(keys.map { key in
                    guard let val = item[key], !(val is NSNull) else { return "" }
                    if let d = val as? Double, d.rounded() != d {
                        return String(format: "%.3g", d)
                    }
                    return "\(val)"
                })
            }
            return rows
        }
        if format == "csv" {
            let lines = text.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            guard lines.count >= 2 else { return nil }
            let parsed = lines.prefix(61).map { parseCSVLine($0, delimiter: ",") }
            let width = parsed[0].count
            guard width >= 2 else { return nil }
            return parsed.map { row in
                if row.count == width { return row }
                if row.count > width { return Array(row.prefix(width)) }
                return row + Array(repeating: "", count: width - row.count)
            }
        }
        return nil
    }

    private static func parseCSVLine(_ line: String, delimiter: Character) -> [String] {
        var result: [String] = []
        var current = ""
        var inQuotes = false
        var iterator = line.makeIterator()
        while let ch = iterator.next() {
            if ch == "\"" {
                if inQuotes {
                    inQuotes = false
                } else {
                    inQuotes = true
                }
            } else if ch == delimiter && !inQuotes {
                result.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(ch)
            }
        }
        result.append(current.trimmingCharacters(in: .whitespaces))
        return result
    }

    #if canImport(FoundationModels)
    @Generable
    fileprivate struct SiriusCodeForgePlan {
        @Guide(description: "Short descriptive title for the transformation (2-6 words)")
        let title: String
        @Guide(description: "Concise one-sentence summary of what the script computes")
        let summary: String
        @Guide(description: "Target output filename with extension, e.g. summary.json or cleaned.csv or report.md")
        let outputFilename: String
        @Guide(description: "2 to 3 crisp explanation notes")
        let notes: [String]
        @Guide(description: "Pure ES6 JavaScript defining `function transform(files) { ... }` using `files[0].content` and optional `Studio` helpers (parseCSV, toCSV, parseJSON, toJSON, parseJSONL, groupBy, sortBy, unique, countBy, stats, flatten). Return a string, array, or object. No imports, no fetch, no markdown fences.")
        let script: String
    }

    @Generable
    fileprivate struct SiriusCodeForgeRepair {
        @Guide(description: "Corrected pure ES6 JavaScript defining `function transform(files) { ... }`. No markdown fences.")
        let fixedScript: String
    }
    #endif

    private static func stripMarkdownCodeFences(_ code: String) -> String {
        var s = code.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("```") {
            if let nl = s.firstIndex(of: "\n") {
                s = String(s[s.index(after: nl)...])
            }
        }
        if s.hasSuffix("```") {
            s = String(s.dropLast(3))
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func fallbackCodeForgeScript(
        for inputs: [StudioCodeForgeFileInput],
        prompt: String,
        korean: Bool
    ) -> (title: String, summary: String, outputFilename: String, notes: [String], script: String) {
        let lower = prompt.lowercased()
        let firstExt = inputs.first?.fileExtension.lowercased() ?? ""

        if firstExt == "csv" || firstExt == "tsv" {
            let wantsJSON = lower.contains("json")
            let wantsDedupe = lower.contains("dedup") || lower.contains("unique") || lower.contains("중복")
            if wantsDedupe {
                return (
                    korean ? "중복 제거 및 정제 CSV" : "Deduplicate & Clean CSV",
                    korean ? "중복 행을 제거하고 공백을 정리한 CSV를 생성했습니다." : "Removed duplicate rows and normalized whitespace across all columns.",
                    "cleaned.csv",
                    [
                        korean ? "Studio.parseCSV로 열 타입을 자동 인식합니다." : "Auto-detects delimiter and numeric values via Studio.parseCSV.",
                        korean ? "Studio.unique로 완전 중복 행을 제거합니다." : "Deduplicates exact matching rows using Studio.unique.",
                        korean ? "스크립트 탭에서 필터 조건을 바로 수정하고 재실행할 수 있습니다." : "Edit the script inline and tap Run to customize filters."
                    ],
                    """
                    function transform(files) {
                      const rows = Studio.parseCSV(files[0].content);
                      const cleaned = Studio.unique(rows, r => r);
                      console.log(`Input rows: ${rows.length}, unique rows: ${cleaned.length}`);
                      return Studio.toCSV(cleaned);
                    }
                    """
                )
            }
            if wantsJSON {
                return (
                    korean ? "CSV → 구조화 JSON 변환" : "CSV to Structured JSON",
                    korean ? "CSV 행을 타입이 보존된 JSON 배열로 변환했습니다." : "Converted CSV rows into a typed JSON array ready for APIs.",
                    "transformed.json",
                    [
                        korean ? "숫자 열은 자동으로 JSON Number 타입으로 변환됩니다." : "Numeric columns are automatically parsed as JSON numbers.",
                        korean ? "원하는 필터·그룹 집계를 코드에 추가해 즉시 재실행하세요." : "Add `.filter(...)` or `Studio.groupBy(...)` and re-run instantly."
                    ],
                    """
                    function transform(files) {
                      const rows = Studio.parseCSV(files[0].content);
                      console.log(`Parsed ${rows.length} rows from ${files[0].name}`);
                      return rows;
                    }
                    """
                )
            }
            return (
                korean ? "CSV 자동 요약 & 통계" : "CSV Instant Rollup & Stats",
                korean ? "모든 수치 열의 합계·평균·중앙값·표준편차를 JavaScriptCore에서 계산했습니다." : "Computed count, sum, mean, median, and stdDev for every numeric column.",
                "summary.json",
                [
                    korean ? "첫 번째 범주형 열 기준 상위 빈도도 함께 집계합니다." : "Includes top value frequencies for the leading categorical column.",
                    korean ? "스크립트를 직접 편집해 원하는 피벗·필터를 실행할 수 있습니다." : "Edit the script live to group, pivot, or export custom CSV."
                ],
                """
                function transform(files) {
                  const rows = Studio.parseCSV(files[0].content);
                  const keys = rows.length ? Object.keys(rows[0]) : [];
                  const numericSummary = {};
                  const topCategories = {};
                  for (const key of keys) {
                    const nums = rows.map(r => r[key]).filter(v => typeof v === 'number' && Number.isFinite(v));
                    if (nums.length >= Math.max(1, rows.length * 0.5)) {
                      numericSummary[key] = Studio.stats(nums);
                    } else if (Object.keys(topCategories).length < 3) {
                      topCategories[key] = Studio.countBy(rows, key).slice(0, 6);
                    }
                  }
                  console.log(`Profiled ${rows.length} rows x ${keys.length} columns`);
                  return { rowCount: rows.length, columnCount: keys.length, numericSummary, topCategories };
                }
                """
            )
        }

        if firstExt == "json" || firstExt == "ndjson" || firstExt == "jsonl" {
            let wantsCSV = lower.contains("csv") || lower.contains("flatten") || lower.contains("표") || lower.contains("평탄")
            if wantsCSV {
                return (
                    korean ? "중첩 JSON → 평탄화 CSV" : "Flatten JSON to CSV",
                    korean ? "중첩 JSON 객체를 점(.) 표기 키로 평탄화해 CSV로 변환했습니다." : "Flattened nested JSON objects with dot-notation keys into CSV.",
                    "flattened.csv",
                    [
                        korean ? "배열 루트 또는 첫 번째 배열 속성을 자동 탐색합니다." : "Automatically finds root arrays or the first nested record array.",
                        korean ? "Studio.flatten으로 깊은 중첩 객체를 단일 열로 전개합니다." : "Expands nested objects into clean columns with Studio.flatten."
                    ],
                    """
                    function transform(files) {
                      const raw = files[0].ext === 'json' ? Studio.parseJSON(files[0].content) : Studio.parseJSONL(files[0].content);
                      const list = Array.isArray(raw) ? raw : (Object.values(raw || {}).find(Array.isArray) || [raw]);
                      const flat = list.map(item => (item && typeof item === 'object') ? Studio.flatten(item) : { value: item });
                      console.log(`Flattened ${flat.length} records`);
                      return Studio.toCSV(flat);
                    }
                    """
                )
            }
            return (
                korean ? "JSON 구조 분석 & 정리" : "JSON Schema & Record Summary",
                korean ? "JSON 키 구조, 레코드 수, 고유 값 요약을 계산했습니다." : "Inspected JSON structure, key coverage, and record counts.",
                "inspected.json",
                [
                    korean ? "배열/객체 JSON과 NDJSON/JSONL을 모두 지원합니다." : "Supports JSON arrays, objects, and line-delimited JSONL.",
                    korean ? "스크립트 탭에서 원하는 키 추출/필터링으로 바로 확장하세요." : "Tweak `transform(files)` inline to reshape or filter fields."
                ],
                """
                function transform(files) {
                  const data = files[0].ext === 'json' ? Studio.parseJSON(files[0].content) : Studio.parseJSONL(files[0].content);
                  const records = Array.isArray(data) ? data : [data];
                  const keys = Studio.unique(records.flatMap(r => (r && typeof r === 'object') ? Object.keys(r) : []));
                  console.log(`Loaded ${records.length} record(s), ${keys.length} unique keys`);
                  return {
                    source: files[0].name,
                    rootType: Array.isArray(data) ? 'array' : typeof data,
                    recordCount: records.length,
                    keys,
                    sample: records.slice(0, 5).map(r => (r && typeof r === 'object') ? Studio.flatten(r) : r)
                  };
                }
                """
            )
        }

        if firstExt == "log" || lower.contains("log") || lower.contains("로그") || lower.contains("ip") || lower.contains("error") {
            return (
                korean ? "로그 패턴 & 오류 분석기" : "Log Level & Pattern Extractor",
                korean ? "로그 심각도, IP/URL, 최다 반복 메시지를 추출했습니다." : "Extracted log severity counts, unique IPs/URLs, and top messages.",
                "log-report.json",
                [
                    korean ? "ERROR/WARN/INFO 라인을 자동 분류하고 IP를 추출합니다." : "Classifies ERROR/WARN/INFO lines and extracts unique IPv4 addresses.",
                    korean ? "정규식 패턴을 편집해 커스텀 로그 포맷에 맞출 수 있습니다." : "Customize the regex inside Script to match custom log fields."
                ],
                #"""
                function transform(files) {
                  const lines = files[0].content.split(/\r?\n/).filter(Boolean);
                  const levels = { ERROR: 0, WARN: 0, INFO: 0, DEBUG: 0, OTHER: 0 };
                  const ips = [];
                  for (const line of lines) {
                    if (/\b(error|fatal|exception|fail|5\d\d)\b/i.test(line)) levels.ERROR++;
                    else if (/\b(warn|warning|4\d\d)\b/i.test(line)) levels.WARN++;
                    else if (/\binfo\b/i.test(line)) levels.INFO++;
                    else if (/\bdebug\b/i.test(line)) levels.DEBUG++;
                    else levels.OTHER++;
                    const found = line.match(/\b\d{1,3}(?:\.\d{1,3}){3}\b/g);
                    if (found) ips.push(...found);
                  }
                  const uniqueIPs = Studio.countBy(ips, x => x).slice(0, 12);
                  const errors = lines.filter(l => /\b(error|fatal|exception)\b/i.test(l)).slice(0, 10);
                  console.log(`Scanned ${lines.length} log lines`);
                  return { totalLines: lines.length, levels, topIPs: uniqueIPs, sampleErrors: errors };
                }
                """#
            )
        }

        if inputs.isEmpty {
            return (
                korean ? "JavaScriptCore 라이브 샌드박스" : "JavaScriptCore Live Sandbox",
                korean ? "온디바이스 JavaScriptCore 샌드박스에서 샘플 데이터셋과 통계를 생성했습니다." : "Generated a sample dataset and summary statistics inside JavaScriptCore.",
                "sandbox-output.json",
                [
                    korean ? "네트워크·파일시스템이 차단된 순수 ES6 샌드박스입니다." : "Runs completely offline with zero network or filesystem access.",
                    korean ? "Script 탭에서 코드를 수정하고 Run 버튼으로 즉시 실행하세요." : "Edit the script in the Script tab and press Run anytime."
                ],
                """
                function transform(files) {
                  const quarters = [
                    { quarter: 'Q1', revenue: 128400, users: 4120 },
                    { quarter: 'Q2', revenue: 154900, users: 5310 },
                    { quarter: 'Q3', revenue: 182300, users: 6890 },
                    { quarter: 'Q4', revenue: 219600, users: 8420 }
                  ];
                  console.log('Prompt:', \(jsonEscapedString(prompt.isEmpty ? "Interactive sandbox" : prompt)));
                  return quarters.map(q => ({
                    ...q,
                    arpu: Number((q.revenue / q.users).toFixed(2))
                  }));
                }
                """
            )
        }

        return (
            korean ? "텍스트 키워드 & 구조 변환" : "Text Metrics & Token Transform",
            korean ? "문서의 행·단어·고유 토큰·링크·이메일 빈도를 추출했습니다." : "Extracted lines, word frequency, emails, URLs, and numeric metrics.",
            "text-analysis.json",
            [
                korean ? "모든 첨부 파일(\(inputs.count)개)을 `files` 배열로 전달합니다." : "All \(inputs.count) attached file(s) are exposed via `files`.",
                korean ? "원하는 정규식 치환이나 포맷 변환 코드를 바로 실행할 수 있습니다." : "Edit `transform(files)` to apply custom regex or formatting."
            ],
            #"""
            function transform(files) {
              const combined = files.map(f => f.content).join('\n');
              const lines = combined.split(/\r?\n/);
              const words = (combined.toLowerCase().match(/[a-z0-9가-힣_-]{2,}/g) || []);
              const urls = Studio.unique(combined.match(/https?:\/\/[^\s)>"']+/g) || []);
              const emails = Studio.unique(combined.match(/[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}/gi) || []);
              const topWords = Studio.countBy(words, w => w).slice(0, 15);
              console.log(`Processed ${files.length} file(s), ${words.length} tokens`);
              return { fileCount: files.length, lineCount: lines.length, wordCount: words.length, uniqueWords: new Set(words).size, urls, emails, topWords };
            }
            """#
        )
    }

    private static func jsonEscapedString(_ value: String) -> String {
        if let data = try? JSONEncoder().encode(value), let str = String(data: data, encoding: .utf8) {
            return str
        }
        return "\"\""
    }

    private static func readCodeForgeInputs(from urls: [URL]) -> [StudioCodeForgeFileInput] {
        var result: [StudioCodeForgeFileInput] = []
        let maxCharsPerFile = 240_000
        for (idx, url) in urls.prefix(6).enumerated() {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }

            let ext = url.pathExtension.lowercased()
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
            var rawText: String?

            if ext == "pdf", let doc = PDFDocument(url: url) {
                var pages: [String] = []
                for p in 0..<min(doc.pageCount, 30) {
                    if let t = doc.page(at: p)?.string, !t.isEmpty {
                        pages.append(t)
                    }
                }
                rawText = pages.joined(separator: "\n\n")
            } else if let data = try? Data(contentsOf: url, options: .mappedIfSafe) {
                let slice = data.count > 1_200_000 ? data.prefix(1_200_000) : data
                rawText = String(data: slice, encoding: .utf8)
                    ?? String(data: slice, encoding: .utf16)
                    ?? String(data: slice, encoding: .isoLatin1)
            }

            guard let text = rawText else { continue }
            let truncated = text.count > maxCharsPerFile
            let stored = truncated ? String(text.prefix(maxCharsPerFile)) : text
            result.append(StudioCodeForgeFileInput(
                id: "f\(idx)",
                filename: url.lastPathComponent,
                fileExtension: ext,
                byteCount: size > 0 ? size : text.utf8.count,
                content: stored,
                wasTruncated: truncated
            ))
        }
        return result
    }

    static func createOrInspectCodeForge(
        _ urls: [URL],
        promptTopic: String?
    ) async throws -> StudioSiriusEngineResult {
        // Re-inspect existing .codelab.json directly
        if let existing = urls.first(where: { $0.lastPathComponent.lowercased().hasSuffix(".codelab.json") }),
           let data = try? Data(contentsOf: existing),
           let doc = parseCodeForge(from: data) {
            let out = try writeEncodedJSON(doc, baseName: existing.deletingPathExtension().deletingPathExtension().lastPathComponent, compoundSuffix: "codelab")
            return StudioSiriusEngineResult(output: out, summaryText: doc.summary, companionText: nil)
        }

        let prompt = (promptTopic ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let inputs = readCodeForgeInputs(from: urls)
        let korean = prefersKorean(topic: prompt, sampleText: inputs.first?.content ?? "")

        var title = ""
        var summary = ""
        var outputFilename = "output.json"
        var notes: [String] = []
        var script = ""
        var engineLabel = "JavaScriptCore Sandbox"
        var repairAttempts = 0

        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability, !prompt.isEmpty {
            let filePreview = inputs.prefix(3).enumerated().map { idx, file in
                let sample = String(file.content.prefix(1_400))
                return "File[\(idx)]: \(file.filename) (\(file.byteCount) bytes, ext: \(file.fileExtension))\nSample:\n\(sample)"
            }.joined(separator: "\n---\n")

            let fmInstructions = """
            You are an expert JavaScript data engineer inside MyConverter Studio's offline JavaScriptCore sandbox.
            Write a clean, safe, deterministic ES6 function `function transform(files) { ... }` to fulfill the user's request.
            Each entry in `files` has `{ name, ext, size, content }`.
            Preloaded helper `Studio` provides:
            - `Studio.parseCSV(text, sep?)` -> array of objects (numbers auto-parsed)
            - `Studio.toCSV(rows)` -> CSV string
            - `Studio.parseTSV(text)` -> array of objects
            - `Studio.parseJSON(text)`, `Studio.parseJSONL(text)`, `Studio.toJSON(val, indent=2)`
            - `Studio.groupBy(arr, keyOrFn)`, `Studio.sortBy(arr, keyOrFn, desc?)`, `Studio.unique(arr, keyOrFn?)`, `Studio.countBy(arr, keyOrFn)`
            - `Studio.stats(nums)` -> `{ count, sum, mean, median, min, max, stdDev }`
            - `Studio.flatten(obj)`, `Studio.slugify(str)`
            Return a string (CSV/Markdown/SVG/text) or a JSON-serializable array/object.
            NEVER use `import`, `require`, `fetch`, `eval`, DOM APIs, or async/Promise.
            Write title, summary, and notes in \(korean ? "Korean" : "English").
            """
            let fmPrompt = """
            User request: "\(prompt)"
            Attached files (\(inputs.count)):
            \(filePreview.isEmpty ? "(No files attached — compute or generate data directly)" : filePreview)
            """
            let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(instructions: fmInstructions)
            if let plan = try? await session.respond(
                to: fmPrompt,
                generating: SiriusCodeForgePlan.self,
                options: GenerationOptions(samplingMode: .greedy)
            ).content {
                let candidate = stripMarkdownCodeFences(plan.script)
                if !candidate.isEmpty {
                    title = plan.title
                    summary = plan.summary
                    outputFilename = plan.outputFilename.isEmpty ? "output.json" : plan.outputFilename
                    notes = Array(plan.notes.prefix(4))
                    script = candidate
                    engineLabel = "FoundationModels · JavaScriptCore"
                }
            }
        }
        #endif

        if script.isEmpty {
            let fb = fallbackCodeForgeScript(for: inputs, prompt: prompt, korean: korean)
            title = fb.title
            summary = fb.summary
            outputFilename = fb.outputFilename
            notes = fb.notes
            script = fb.script
        }

        var runResult = await executeSandboxedJavaScript(script: script, files: inputs)

        // Codex-style automatic self-repair loop (up to 2 iterations) if generated JS throws at runtime
        #if canImport(FoundationModels)
        if !runResult.succeeded,
           case .available = SystemLanguageModel.default.availability,
           let err = runResult.errorMessage {
            let repairSession = StudioOnDeviceModelProvider.makePermissiveLocalSession(instructions: "Fix the ES6 JavaScript `transform(files)` function so it runs cleanly in JavaScriptCore with no runtime errors. Do not use import/require/fetch/eval/async.")
            for attempt in 1...2 {
                let repairQuery = """
                User goal: \(prompt)
                Runtime error: \(err)
                Broken script:
                \(script)
                First 400 chars of files[0].content:
                \(String((inputs.first?.content ?? "").prefix(400)))
                """
                if let repaired = try? await repairSession.respond(
                    to: repairQuery,
                    generating: SiriusCodeForgeRepair.self,
                    options: GenerationOptions(samplingMode: .greedy)
                ).content {
                    let fixed = stripMarkdownCodeFences(repaired.fixedScript)
                    if !fixed.isEmpty {
                        repairAttempts = attempt
                        script = fixed
                        runResult = await executeSandboxedJavaScript(script: script, files: inputs)
                        if runResult.succeeded { break }
                    }
                }
            }
        }
        #endif

        // If AI script still errored, gracefully fall back to deterministic recipe so user always gets a working result
        if !runResult.succeeded && engineLabel.contains("FoundationModels") {
            let fb = fallbackCodeForgeScript(for: inputs, prompt: prompt, korean: korean)
            let fbRun = await executeSandboxedJavaScript(script: fb.script, files: inputs)
            if fbRun.succeeded {
                script = fb.script
                runResult = fbRun
                notes.append(korean ? "AI 스크립트 오류로 검증된 기본 레시피로 전환했습니다." : "Switched to a verified fallback transform after runtime check.")
            }
        }

        let extFromFilename = URL(fileURLWithPath: outputFilename).pathExtension.lowercased()
        let inferredExt: String = {
            if !extFromFilename.isEmpty { return extFromFilename }
            switch runResult.outputFormat {
            case "json": return "json"
            case "csv": return "csv"
            case "markdown": return "md"
            case "svg": return "svg"
            default: return "txt"
            }
        }()
        let finalFilename = extFromFilename.isEmpty ? "\(outputFilename).\(inferredExt)" : outputFilename

        let doc = StudioCodeForgeDocument(
            schemaVersion: 1,
            title: title,
            prompt: prompt.isEmpty ? title : prompt,
            summary: summary,
            engineLabel: engineLabel,
            accentHex: "#6366F1",
            secondaryHex: "#06B6D4",
            suggestedOutputFilename: finalFilename,
            suggestedOutputExtension: inferredExt,
            repairAttempts: repairAttempts,
            notes: notes,
            script: script,
            inputs: inputs,
            runResult: runResult
        )

        let base = inputs.first.map { URL(fileURLWithPath: $0.filename).deletingPathExtension().lastPathComponent } ?? "CodeForge"
        let outFile = try writeEncodedJSON(doc, baseName: base, compoundSuffix: "codelab")

        let summaryLine = runResult.succeeded
            ? (korean
                ? "\(title) · \(String(format: "%.1f", runResult.elapsedMilliseconds))ms 만에 \(runResult.outputLineCount)줄 생성"
                : "\(title) · Ran in \(String(format: "%.1f", runResult.elapsedMilliseconds))ms (\(runResult.outputLineCount) lines)")
            : (korean
                ? "샌드박스 실행 중 오류가 발생했습니다. Script 탭에서 바로 수정하세요."
                : "Sandbox reported an error — edit and re-run inside the Script tab.")

        return StudioSiriusEngineResult(output: outFile, summaryText: summaryLine, companionText: nil)
    }

    // MARK: - ================================================================
    // MARK: 2. DATASCOPE STATISTICAL DATAFRAME PROFILER (.datascope.json)
    // MARK:    Powered by Apple TabularData + Accelerate vDSP
    // MARK: ================================================================

    static func parseDataScope(from data: Data) -> StudioDataScopeDocument? {
        try? JSONDecoder().decode(StudioDataScopeDocument.self, from: data)
    }

    static func generateDataScopeMarkdown(for doc: StudioDataScopeDocument) -> String {
        var md = "# \(doc.title)\n\n"
        md += "> \(doc.headline)\n\n"
        md += "- **Source**: `\(doc.sourceFilename)` (\(doc.engineLabel))\n"
        md += "- **Shape**: \(doc.rowCount.formatted()) rows × \(doc.columnCount) columns\n"
        md += "- **Health Score**: \(doc.healthScore)/100 · Completeness \(doc.completenessScore)% · Duplicates \(doc.duplicateRowCount)\n\n"
        if !doc.insights.isEmpty {
            md += "## Key Insights\n"
            for item in doc.insights { md += "- \(item)\n" }
            md += "\n"
        }
        md += "## Column Summary\n| Column | Type | Unique | Null % | Mean | Median | Min | Max |\n|---|---|---:|---:|---:|---:|---:|---:|\n"
        for col in doc.columns {
            let fmt: (Double?) -> String = { v in v.map { String(format: "%.3g", $0) } ?? "—" }
            md += "| \(col.name) | \(col.inferredType) | \(col.uniqueCount) | \(String(format: "%.1f%%", col.nullPercent)) | \(fmt(col.mean)) | \(fmt(col.median)) | \(fmt(col.minVal)) | \(fmt(col.maxVal)) |\n"
        }
        if !doc.topCorrelations.isEmpty {
            md += "\n## Top Correlations (Pearson r)\n"
            for c in doc.topCorrelations.prefix(8) {
                md += "- **\(c.columnA) ↔ \(c.columnB)**: `r = \(String(format: "%+.3f", c.rValue))` (\(c.strength))\n"
            }
        }
        if !doc.anomalies.isEmpty {
            md += "\n## Detected Outliers\n"
            for a in doc.anomalies.prefix(12) {
                md += "- Row \(a.rowIndex) · `\(a.columnName)` = `\(a.rawValue)` (z = \(String(format: "%+.2fσ", a.zScore)), expected \(a.expectedRange))\n"
            }
        }
        return md
    }

    static func generateCleanedCSV(for doc: StudioDataScopeDocument) -> String {
        func escape(_ s: String) -> String {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.contains(",") || trimmed.contains("\"") || trimmed.contains("\n") {
                return "\"\(trimmed.replacingOccurrences(of: "\"", with: "\"\""))\""
            }
            return trimmed
        }
        var seen = Set<String>()
        var lines: [String] = [doc.previewHeaders.map(escape).joined(separator: ",")]
        for row in doc.previewRows {
            let line = row.map(escape).joined(separator: ",")
            if seen.insert(line).inserted {
                lines.append(line)
            }
        }
        return lines.joined(separator: "\n")
    }

    #if canImport(FoundationModels)
    @Generable
    fileprivate struct SiriusDataScopeNarrative {
        @Guide(description: "Concise dataset profile headline (1 sentence)")
        let headline: String
        @Guide(description: "3 to 4 concrete analytical findings backed by the statistics")
        let insights: [String]
        @Guide(description: "2 to 3 actionable data cleaning recommendations")
        let cleanupSuggestions: [String]
    }
    #endif

    private static func numericDouble(from anyValue: Any?) -> Double? {
        guard let v = anyValue else { return nil }
        switch v {
        case let d as Double: return d.isFinite ? d : nil
        case let f as Float: return f.isFinite ? Double(f) : nil
        case let i as Int: return Double(i)
        case let i as Int64: return Double(i)
        case let i as Int32: return Double(i)
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
            let d = n.doubleValue
            return d.isFinite ? d : nil
        case let s as String:
            let cleaned = s.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: ",", with: "")
                .replacingOccurrences(of: "$", with: "")
                .replacingOccurrences(of: "₩", with: "")
                .replacingOccurrences(of: "€", with: "")
                .replacingOccurrences(of: "%", with: "")
            guard !cleaned.isEmpty, let d = Double(cleaned), d.isFinite else { return nil }
            return d
        default:
            return nil
        }
    }

    private static func stringDisplay(from anyValue: Any?) -> String {
        guard let v = anyValue else { return "" }
        if v is NSNull { return "" }
        if let d = v as? Double {
            return d.rounded() == d && abs(d) < 1e12 ? String(Int64(d)) : String(format: "%.4g", d)
        }
        if let date = v as? Date {
            return ISO8601DateFormatter().string(from: date)
        }
        return "\(v)".trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func pearsonCorrelation(_ xs: [Double], _ ys: [Double]) -> Double {
        let n = min(xs.count, ys.count)
        guard n >= 3 else { return 0 }
        var meanX = 0.0
        var meanY = 0.0
        vDSP_meanvD(xs, 1, &meanX, vDSP_Length(n))
        vDSP_meanvD(ys, 1, &meanY, vDSP_Length(n))
        var dx = [Double](repeating: 0, count: n)
        var dy = [Double](repeating: 0, count: n)
        var negX = -meanX
        var negY = -meanY
        vDSP_vsaddD(xs, 1, &negX, &dx, 1, vDSP_Length(n))
        vDSP_vsaddD(ys, 1, &negY, &dy, 1, vDSP_Length(n))
        var num = 0.0, denX = 0.0, denY = 0.0
        vDSP_dotprD(dx, 1, dy, 1, &num, vDSP_Length(n))
        vDSP_dotprD(dx, 1, dx, 1, &denX, vDSP_Length(n))
        vDSP_dotprD(dy, 1, dy, 1, &denY, vDSP_Length(n))
        let denom = sqrt(denX * denY)
        guard denom > 1e-12 else { return 0 }
        return min(max(num / denom, -1.0), 1.0)
    }

    private static func quantile(sorted: [Double], q: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        if sorted.count == 1 { return sorted[0] }
        let pos = q * Double(sorted.count - 1)
        let lo = Int(floor(pos))
        let hi = min(sorted.count - 1, lo + 1)
        let frac = pos - Double(lo)
        return sorted[lo] * (1.0 - frac) + sorted[hi] * frac
    }

    static func createOrInspectDataScope(
        _ urls: [URL],
        promptTopic: String?
    ) async throws -> StudioSiriusEngineResult {
        if let existing = urls.first(where: { $0.lastPathComponent.lowercased().hasSuffix(".datascope.json") }),
           let data = try? Data(contentsOf: existing),
           let doc = parseDataScope(from: data) {
            let out = try writeEncodedJSON(doc, baseName: existing.deletingPathExtension().deletingPathExtension().lastPathComponent, compoundSuffix: "datascope")
            return StudioSiriusEngineResult(output: out, summaryText: doc.headline, companionText: nil)
        }

        guard let sourceURL = urls.first(where: { tabularExtensions.contains($0.pathExtension.lowercased()) }) ?? urls.first else {
            throw StudioSiriusEngineError.dataScopeFailed
        }
        let scoped = sourceURL.startAccessingSecurityScopedResource()
        defer { if scoped { sourceURL.stopAccessingSecurityScopedResource() } }

        let rawData = try Data(contentsOf: sourceURL, options: .mappedIfSafe)
        let ext = sourceURL.pathExtension.lowercased()
        let filename = sourceURL.lastPathComponent
        let baseName = sourceURL.deletingPathExtension().lastPathComponent
        let sampleStr = String(data: rawData.prefix(2_048), encoding: .utf8) ?? ""
        let korean = prefersKorean(topic: promptTopic, sampleText: sampleStr)

        var columnNames: [String] = []
        var columnRawValues: [[Any?]] = []
        var engineLabel = "TabularData · vDSP"
        var delimiterLabel = ext.uppercased()

        #if canImport(TabularData)
        var loadedFrame: DataFrame?
        if ext == "json" {
            delimiterLabel = "JSON"
            loadedFrame = try? DataFrame(jsonData: rawData)
            if loadedFrame == nil,
               let obj = try? JSONSerialization.jsonObject(with: rawData) as? [String: Any],
               let firstArray = obj.values.first(where: { $0 is [[String: Any]] }),
               let nestedData = try? JSONSerialization.data(withJSONObject: firstArray) {
                loadedFrame = try? DataFrame(jsonData: nestedData)
            }
        } else if ext == "ndjson" || ext == "jsonl" {
            delimiterLabel = "JSONL"
            if let text = String(data: rawData, encoding: .utf8) {
                let objs: [Any] = text.components(separatedBy: .newlines).compactMap { line in
                    let t = line.trimmingCharacters(in: .whitespaces)
                    guard !t.isEmpty, let d = t.data(using: .utf8) else { return nil }
                    return try? JSONSerialization.jsonObject(with: d)
                }
                if let arrData = try? JSONSerialization.data(withJSONObject: objs) {
                    loadedFrame = try? DataFrame(jsonData: arrData)
                }
            }
        } else {
            let firstLine = sampleStr.components(separatedBy: .newlines).first ?? ""
            let sepChar: Character = (ext == "tsv" || firstLine.contains("\t"))
                ? "\t"
                : (firstLine.filter { $0 == ";" }.count > firstLine.filter { $0 == "," }.count ? ";" : ",")
            delimiterLabel = sepChar == "\t" ? "TSV" : (sepChar == ";" ? "CSV (;)" : "CSV")
            var opts = CSVReadingOptions(hasHeaderRow: true, delimiter: sepChar)
            opts.nilEncodings = ["", "null", "NULL", "nil", "NA", "N/A", "nan", "NaN", "-"]
            loadedFrame = try? DataFrame(csvData: rawData, options: opts)
        }

        if let df = loadedFrame, !df.columns.isEmpty {
            let maxRows = min(df.rows.count, 50_000)
            for col in df.columns.prefix(32) {
                columnNames.append(col.name)
                var vals: [Any?] = []
                vals.reserveCapacity(maxRows)
                for r in 0..<maxRows {
                    vals.append(col[r])
                }
                columnRawValues.append(vals)
            }
        }
        #endif

        // Fallback delimited parser if TabularData rejected malformed quotes
        if columnNames.isEmpty, let text = String(data: rawData, encoding: .utf8) {
            engineLabel = "Accelerate vDSP"
            let lines = text.replacingOccurrences(of: "\r\n", with: "\n")
                .components(separatedBy: "\n")
                .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            guard lines.count >= 2 else { throw StudioSiriusEngineError.dataScopeFailed }
            let sep: Character = lines[0].contains("\t") ? "\t" : (lines[0].filter { $0 == ";" }.count > lines[0].filter { $0 == "," }.count ? ";" : ",")
            let headers = parseCSVLine(lines[0], delimiter: sep)
            columnNames = headers.enumerated().map { $1.isEmpty ? "col_\($0 + 1)" : $1 }
            columnRawValues = Array(repeating: [], count: columnNames.count)
            for line in lines.dropFirst().prefix(25_000) {
                let cells = parseCSVLine(line, delimiter: sep)
                for i in 0..<columnNames.count {
                    let s = i < cells.count ? cells[i] : ""
                    columnRawValues[i].append(s.isEmpty ? nil : s)
                }
            }
        }

        let rowCount = columnRawValues.first?.count ?? 0
        let colCount = columnNames.count
        guard rowCount > 0 && colCount > 0 else {
            throw StudioSiriusEngineError.dataScopeFailed
        }

        // Duplicate row count & preview rows
        var seenSignatures = Set<Int>()
        var duplicateRows = 0
        var previewRows: [[String]] = []
        previewRows.reserveCapacity(min(100, rowCount))
        for r in 0..<rowCount {
            var hasher = Hasher()
            var rowStrings: [String] = []
            if r < 100 { rowStrings.reserveCapacity(colCount) }
            for c in 0..<colCount {
                let s = stringDisplay(from: columnRawValues[c][r])
                hasher.combine(s)
                hasher.combine("\u{1F}")
                if r < 100 { rowStrings.append(s) }
            }
            if !seenSignatures.insert(hasher.finalize()).inserted {
                duplicateRows += 1
            }
            if r < 100 {
                previewRows.append(rowStrings)
            }
        }

        var profiledColumns: [StudioDataScopeColumn] = []
        var numericVectors: [(name: String, values: [Double?])] = []
        var totalMissing = 0
        var anomalies: [StudioDataScopeAnomaly] = []

        for c in 0..<colCount {
            let name = columnNames[c]
            let raw = columnRawValues[c]
            var nonNullStrings: [String] = []
            var parsedNums: [Double?] = Array(repeating: nil, count: rowCount)
            var validNums: [Double] = []
            var boolCount = 0
            var dateCount = 0
            var allInts = true
            var freqMap: [String: Int] = [:]

            for r in 0..<rowCount {
                let s = stringDisplay(from: raw[r])
                if s.isEmpty || s.lowercased() == "null" || s.lowercased() == "n/a" || s.lowercased() == "nan" {
                    continue
                }
                nonNullStrings.append(s)
                freqMap[s, default: 0] += 1
                let lower = s.lowercased()
                if raw[r] is Bool || lower == "true" || lower == "false" || lower == "yes" || lower == "no" {
                    boolCount += 1
                } else if raw[r] is Date || (s.count >= 8 && s.range(of: #"^\d{4}[-/]\d{1,2}[-/]\d{1,2}"#, options: .regularExpression) != nil) {
                    dateCount += 1
                } else if let d = numericDouble(from: raw[r]) {
                    parsedNums[r] = d
                    validNums.append(d)
                    if d.rounded() != d { allInts = false }
                }
            }

            let nonNull = nonNullStrings.count
            let nullCount = rowCount - nonNull
            totalMissing += nullCount
            let nullPct = rowCount > 0 ? (Double(nullCount) / Double(rowCount)) * 100.0 : 0
            let uniqueCount = freqMap.count

            let isNumeric = nonNull > 0 && Double(validNums.count) / Double(nonNull) >= 0.80
            let inferredType: String = {
                if nonNull == 0 { return "text" }
                if Double(boolCount) / Double(nonNull) >= 0.85 { return "boolean" }
                if Double(dateCount) / Double(nonNull) >= 0.80 { return "date" }
                if isNumeric { return allInts ? "integer" : "decimal" }
                return "text"
            }()

            var meanVal: Double?
            var medianVal: Double?
            var stdVal: Double?
            var minVal: Double?
            var q1Val: Double?
            var q3Val: Double?
            var maxVal: Double?
            var skewVal: Double?
            var histogram: [StudioDataScopeBin] = []

            if isNumeric && !validNums.isEmpty {
                numericVectors.append((name, parsedNums))
                let sorted = validNums.sorted()
                var mean = 0.0
                vDSP_meanvD(validNums, 1, &mean, vDSP_Length(validNums.count))
                var centered = [Double](repeating: 0, count: validNums.count)
                var negMean = -mean
                vDSP_vsaddD(validNums, 1, &negMean, &centered, 1, vDSP_Length(validNums.count))
                var sumSq = 0.0
                vDSP_dotprD(centered, 1, centered, 1, &sumSq, vDSP_Length(validNums.count))
                let std = sqrt(sumSq / Double(validNums.count))

                let lo = sorted.first ?? 0
                let hi = sorted.last ?? 0
                let q1 = quantile(sorted: sorted, q: 0.25)
                let med = quantile(sorted: sorted, q: 0.50)
                let q3 = quantile(sorted: sorted, q: 0.75)

                if std > 1e-12 && validNums.count >= 3 {
                    let m3 = centered.reduce(0.0) { $0 + ($1 * $1 * $1) } / Double(validNums.count)
                    skewVal = (m3 / (std * std * std) * 100).rounded() / 100
                }

                meanVal = mean; medianVal = med; stdVal = std
                minVal = lo; q1Val = q1; q3Val = q3; maxVal = hi

                // 10-bin histogram
                let binCount = hi > lo ? min(10, max(4, uniqueCount)) : 1
                var counts = [Int](repeating: 0, count: binCount)
                let span = max(hi - lo, 1e-9)
                for v in validNums {
                    let rawIdx = Int(((v - lo) / span) * Double(binCount))
                    counts[min(binCount - 1, max(0, rawIdx))] += 1
                }
                for b in 0..<binCount {
                    let bLo = lo + span * Double(b) / Double(binCount)
                    let bHi = lo + span * Double(b + 1) / Double(binCount)
                    let label = binCount == 1 ? String(format: "%.3g", lo) : String(format: "%.2g", bLo)
                    histogram.append(StudioDataScopeBin(id: b, label: label, lowerBound: bLo, upperBound: bHi, count: counts[b]))
                }

                // Outlier detection via Z-score + IQR
                if std > 1e-9 && validNums.count >= 6 {
                    let iqr = q3 - q1
                    let fenceLo = q1 - 1.5 * iqr
                    let fenceHi = q3 + 1.5 * iqr
                    let expected = "\(String(format: "%.3g", fenceLo)) – \(String(format: "%.3g", fenceHi))"
                    for r in 0..<rowCount {
                        guard let v = parsedNums[r] else { continue }
                        let z = (v - mean) / std
                        let isExtreme = abs(z) >= 2.6 || (iqr > 1e-9 && (v < q1 - 2.5 * iqr || v > q3 + 2.5 * iqr))
                        if isExtreme {
                            anomalies.append(StudioDataScopeAnomaly(
                                id: anomalies.count,
                                rowIndex: r + 1,
                                columnName: name,
                                rawValue: stringDisplay(from: raw[r]),
                                numericValue: v,
                                zScore: (z * 100).rounded() / 100,
                                expectedRange: expected,
                                severity: abs(z) >= 3.5 ? "high" : "medium"
                            ))
                        }
                    }
                }
            }

            let topCats = freqMap
                .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
                .prefix(8)
                .enumerated()
                .map { idx, kv in
                    StudioDataScopeCategoryFreq(
                        id: idx,
                        value: String(kv.key.prefix(40)),
                        count: kv.value,
                        share: nonNull > 0 ? Double(kv.value) / Double(nonNull) : 0
                    )
                }

            let samples = Array(nonNullStrings.prefix(4)).map { String($0.prefix(36)) }
            profiledColumns.append(StudioDataScopeColumn(
                id: c,
                name: name,
                inferredType: inferredType,
                nonNullCount: nonNull,
                nullCount: nullCount,
                nullPercent: (nullPct * 10).rounded() / 10,
                uniqueCount: uniqueCount,
                mean: meanVal,
                median: medianVal,
                stdDev: stdVal,
                minVal: minVal,
                q1: q1Val,
                q3: q3Val,
                maxVal: maxVal,
                skewness: skewVal,
                histogram: histogram,
                topCategories: topCats,
                sampleValues: samples
            ))
        }

        // Rank & cap anomalies
        anomalies.sort { abs($0.zScore) > abs($1.zScore) }
        anomalies = Array(anomalies.prefix(36)).enumerated().map { idx, a in
            StudioDataScopeAnomaly(
                id: idx,
                rowIndex: a.rowIndex,
                columnName: a.columnName,
                rawValue: a.rawValue,
                numericValue: a.numericValue,
                zScore: a.zScore,
                expectedRange: a.expectedRange,
                severity: a.severity
            )
        }

        // Pearson correlation matrix for up to 10 numeric columns
        let corrCols = Array(numericVectors.prefix(10))
        let corrNames = corrCols.map(\.name)
        var matrix = Array(repeating: Array(repeating: 0.0, count: corrCols.count), count: corrCols.count)
        var topCorrs: [StudioDataScopeCorrelation] = []
        for i in 0..<corrCols.count {
            matrix[i][i] = 1.0
            for j in (i + 1)..<corrCols.count {
                var xs: [Double] = []
                var ys: [Double] = []
                for r in 0..<rowCount {
                    if let a = corrCols[i].values[r], let b = corrCols[j].values[r] {
                        xs.append(a); ys.append(b)
                    }
                }
                let rVal = (pearsonCorrelation(xs, ys) * 1000).rounded() / 1000
                matrix[i][j] = rVal
                matrix[j][i] = rVal
                let absR = abs(rVal)
                if absR >= 0.25 {
                    let strength = absR >= 0.70 ? "strong" : (absR >= 0.45 ? "moderate" : "weak")
                    topCorrs.append(StudioDataScopeCorrelation(
                        id: "\(i)-\(j)",
                        columnA: corrCols[i].name,
                        columnB: corrCols[j].name,
                        rValue: rVal,
                        strength: strength
                    ))
                }
            }
        }
        topCorrs.sort { abs($0.rValue) > abs($1.rValue) }
        topCorrs = Array(topCorrs.prefix(12))

        let totalCells = max(1, rowCount * colCount)
        let completeness = Int(((1.0 - Double(totalMissing) / Double(totalCells)) * 100.0).rounded())
        let dupPenalty = min(20, Int((Double(duplicateRows) / Double(max(1, rowCount))) * 100.0))
        let anomPenalty = min(15, Int((Double(anomalies.count) / Double(max(1, rowCount))) * 60.0))
        let health = max(12, min(100, completeness - dupPenalty - anomPenalty))

        // Default deterministic narrative
        var headline = korean
            ? "\(rowCount.formatted())행 × \(colCount)열 데이터셋 · 품질 점수 \(health)/100, 이상치 \(anomalies.count)건 감지"
            : "\(rowCount.formatted()) rows × \(colCount) columns · Health \(health)/100 with \(anomalies.count) outlier(s) flagged"
        var insights: [String] = []
        if let strongest = topCorrs.first {
            insights.append(korean
                ? "가장 강한 상관관계: \(strongest.columnA) ↔ \(strongest.columnB) (r = \(String(format: "%+.2f", strongest.rValue)))."
                : "Strongest correlation: \(strongest.columnA) ↔ \(strongest.columnB) (r = \(String(format: "%+.2f", strongest.rValue))).")
        }
        if let topAnom = anomalies.first {
            insights.append(korean
                ? "\(topAnom.rowIndex)행 `\(topAnom.columnName)` 값(\(topAnom.rawValue))이 평균 대비 \(String(format: "%+.1fσ", topAnom.zScore)) 벗어났습니다."
                : "Row \(topAnom.rowIndex) `\(topAnom.columnName)` (\(topAnom.rawValue)) deviates \(String(format: "%+.1fσ", topAnom.zScore)) from the mean.")
        }
        if let mostMissing = profiledColumns.max(by: { $0.nullCount < $1.nullCount }), mostMissing.nullCount > 0 {
            insights.append(korean
                ? "결측치가 가장 많은 열은 `\(mostMissing.name)` (\(String(format: "%.1f%%", mostMissing.nullPercent)))입니다."
                : "Highest missingness is in `\(mostMissing.name)` (\(String(format: "%.1f%%", mostMissing.nullPercent)) missing).")
        } else {
            insights.append(korean ? "모든 셀에 결측치가 없는 완전한 테이블입니다." : "Zero missing values across every profiled column.")
        }
        var cleanups: [String] = []
        if duplicateRows > 0 {
            cleanups.append(korean ? "중복 행 \(duplicateRows)개를 제거해 집계를 정규화하세요." : "Deduplicate \(duplicateRows) repeated row(s) before aggregation.")
        }
        if !anomalies.isEmpty {
            cleanups.append(korean ? "상위 이상치 \(min(5, anomalies.count))건의 입력 오류 여부를 검토하세요." : "Inspect the top \(min(5, anomalies.count)) extreme Z-score outliers for entry errors.")
        }
        if cleanups.isEmpty {
            cleanups.append(korean ? "데이터가 매우 정갈합니다. 바로 차트나 Excel(.xlsx)로 내보내세요." : "Dataset is clean and ready for visualization or Excel export.")
        }

        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            let briefCols = profiledColumns.prefix(10).map { col in
                if let mean = col.mean, let med = col.median {
                    return "\(col.name)(\(col.inferredType), null:\(col.nullPercent)%, mean:\(String(format: "%.3g", mean)), med:\(String(format: "%.3g", med)))"
                }
                return "\(col.name)(\(col.inferredType), uniq:\(col.uniqueCount), null:\(col.nullPercent)%)"
            }.joined(separator: "; ")
            let briefCorr = topCorrs.prefix(4).map { "\($0.columnA)<->\($0.columnB):\(String(format: "%+.2f", $0.rValue))" }.joined(separator: ", ")
            let fmPrompt = """
            Language: \(korean ? "Korean" : "English")
            File: \(filename), \(rowCount) rows x \(colCount) cols, health \(health)/100, completeness \(completeness)%, duplicates \(duplicateRows), outliers \(anomalies.count).
            Columns: \(briefCols)
            Top correlations: \(briefCorr.isEmpty ? "none" : briefCorr)
            Top anomaly: \(anomalies.first.map { "row \($0.rowIndex) \($0.columnName)=\($0.rawValue) (z=\($0.zScore))" } ?? "none")
            Focus: \(promptTopic ?? "general statistical profiling")
            """
            let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(instructions: "You are a crisp quantitative data analyst. Write insightful, accurate observations based strictly on the provided TabularData profile.")
            if let narrative = try? await session.respond(
                to: fmPrompt,
                generating: SiriusDataScopeNarrative.self,
                options: GenerationOptions(samplingMode: .greedy)
            ).content {
                if !narrative.headline.isEmpty { headline = narrative.headline }
                if !narrative.insights.isEmpty { insights = Array(narrative.insights.prefix(4)) }
                if !narrative.cleanupSuggestions.isEmpty { cleanups = Array(narrative.cleanupSuggestions.prefix(3)) }
            }
        }
        #endif

        let doc = StudioDataScopeDocument(
            schemaVersion: 1,
            title: korean ? "\(baseName) 데이터 프로파일" : "\(baseName) DataScope",
            sourceFilename: filename,
            engineLabel: engineLabel,
            delimiterLabel: delimiterLabel,
            accentHex: "#0EA5E9",
            secondaryHex: "#8B5CF6",
            rowCount: rowCount,
            columnCount: colCount,
            duplicateRowCount: duplicateRows,
            missingCellCount: totalMissing,
            completenessScore: completeness,
            healthScore: health,
            estimatedMemoryBytes: rawData.count,
            headline: headline,
            insights: insights,
            cleanupSuggestions: cleanups,
            columns: profiledColumns,
            numericColumnNames: corrNames,
            correlationMatrix: matrix,
            topCorrelations: topCorrs,
            anomalies: anomalies,
            previewHeaders: columnNames,
            previewRows: previewRows
        )

        let out = try writeEncodedJSON(doc, baseName: baseName, compoundSuffix: "datascope")
        return StudioSiriusEngineResult(output: out, summaryText: headline, companionText: nil)
    }

    // MARK: - ================================================================
    // MARK: 3. FACE CAST & PEOPLE CLUSTER STUDIO (.facecast.json)
    // MARK:    Powered by MediaIntelligence 27 FaceGroupAnalyzer (+ Vision 26 fallback)
    // MARK: ================================================================

    static func parseFaceCast(from data: Data) -> StudioFaceCastDocument? {
        try? JSONDecoder().decode(StudioFaceCastDocument.self, from: data)
    }

    static func generateFaceCastMarkdown(for doc: StudioFaceCastDocument, customNames: [String: String]) -> String {
        var md = "# \(doc.title)\n\n"
        md += "> \(doc.headline)\n\n"
        md += "- **Engine**: \(doc.engineLabel)\n"
        md += "- **Analyzed**: \(doc.totalAssetsAnalyzed) frames · \(doc.totalFacesDetected) faces · **\(doc.uniquePeopleCount) people**\n\n"
        md += "## Cast List\n"
        for person in doc.people {
            let label = customNames[person.id]?.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = (label?.isEmpty == false) ? label! : person.defaultName
            md += "- **\(name)** — \(person.appearanceCount) photo(s) · Avg quality \(person.averageQuality)/100 · Best: `\(person.bestAssetFilename)`\n"
        }
        return md
    }

    private struct PreparedFaceFrame {
        let id: String
        let filename: String
        let fileURL: URL
        let isTemporaryFile: Bool
        let timestampLabel: String?
        let cgImage: CGImage
    }

    private struct RawFaceDetection {
        let id: String
        let assetID: String
        let entityKey: String
        let topLeftBounds: CGRect // normalized 0...1 top-left UI coordinates
        let qualityScore: Int
    }

    private static func cropFaceAvatarBase64(from image: CGImage, topLeftNormalized: CGRect) -> String? {
        let iw = CGFloat(image.width)
        let ih = CGFloat(image.height)
        guard iw > 4, ih > 4 else { return nil }
        let padW = topLeftNormalized.width * 0.34
        let padH = topLeftNormalized.height * 0.38
        let rect = CGRect(
            x: max(0, (topLeftNormalized.origin.x - padW) * iw),
            y: max(0, (topLeftNormalized.origin.y - padH) * ih),
            width: min(iw, (topLeftNormalized.width + padW * 2) * iw),
            height: min(ih, (topLeftNormalized.height + padH * 2) * ih)
        ).intersection(CGRect(x: 0, y: 0, width: iw, height: ih))
        guard rect.width >= 12, rect.height >= 12, let cropped = image.cropping(to: rect) else {
            return nil
        }
        return encodeCGImageToJPEG(cropped, maxDimension: 160, quality: 0.78)?.base64EncodedString()
    }

    private static func faceQualityScore(for image: CGImage, targetTopLeft: CGRect) async -> Int {
        #if canImport(Vision)
        let req = DetectFaceCaptureQualityRequest()
        if let obs = try? await req.perform(on: image), !obs.isEmpty {
            let bestMatch = obs.min { a, b in
                let aRect = visionToTopLeft(a.boundingBox.cgRect)
                let bRect = visionToTopLeft(b.boundingBox.cgRect)
                return hypot(aRect.midX - targetTopLeft.midX, aRect.midY - targetTopLeft.midY)
                    < hypot(bRect.midX - targetTopLeft.midX, bRect.midY - targetTopLeft.midY)
            }
            if let q = bestMatch?.captureQuality?.score {
                return max(10, min(100, Int((Double(q) * 100.0).rounded())))
            }
        }
        #endif
        return 72
    }

    private static func visionToTopLeft(_ rect: CGRect) -> CGRect {
        CGRect(
            x: max(0, min(1, rect.origin.x)),
            y: max(0, min(1, 1.0 - rect.origin.y - rect.size.height)),
            width: max(0.01, min(1, rect.size.width)),
            height: max(0.01, min(1, rect.size.height))
        )
    }

    #if canImport(FoundationModels)
    @Generable
    fileprivate struct SiriusFaceCastNarrative {
        @Guide(description: "Concise one-sentence summary of the detected cast and shoot")
        let headline: String
        @Guide(description: "2 to 3 crisp curation tips for organizing or picking portraits")
        let tips: [String]
    }
    #endif

    static func createOrInspectFaceCast(
        _ urls: [URL],
        promptTopic: String?
    ) async throws -> StudioSiriusEngineResult {
        if let existing = urls.first(where: { $0.lastPathComponent.lowercased().hasSuffix(".facecast.json") }),
           let data = try? Data(contentsOf: existing),
           let doc = parseFaceCast(from: data) {
            let out = try writeEncodedJSON(doc, baseName: existing.deletingPathExtension().deletingPathExtension().lastPathComponent, compoundSuffix: "facecast")
            return StudioSiriusEngineResult(output: out, summaryText: doc.headline, companionText: nil)
        }

        let korean = prefersKorean(topic: promptTopic)
        let imageURLs = urls.filter { imageExtensions.contains($0.pathExtension.lowercased()) }
        let videoURL = urls.first { videoExtensions.contains($0.pathExtension.lowercased()) }

        var scopedURLs: [URL] = []
        defer {
            for u in scopedURLs { u.stopAccessingSecurityScopedResource() }
        }

        var frames: [PreparedFaceFrame] = []
        var tempFilesToClean: [URL] = []
        defer {
            for tmp in tempFilesToClean { try? FileManager.default.removeItem(at: tmp) }
        }

        if !imageURLs.isEmpty {
            for (idx, url) in imageURLs.prefix(20).enumerated() {
                if url.startAccessingSecurityScopedResource() { scopedURLs.append(url) }
                guard let img = loadCGImageThumbnail(from: url, maxPixelSize: 1280) else { continue }
                frames.append(PreparedFaceFrame(
                    id: "asset_\(idx)",
                    filename: url.lastPathComponent,
                    fileURL: url,
                    isTemporaryFile: false,
                    timestampLabel: nil,
                    cgImage: img
                ))
            }
        } else if let vURL = videoURL {
            if vURL.startAccessingSecurityScopedResource() { scopedURLs.append(vURL) }
            let asset = AVURLAsset(url: vURL)
            let dur = (try? await asset.load(.duration).seconds) ?? 0
            guard dur > 0.2 else { throw StudioSiriusEngineError.faceCastFailed }
            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 1280, height: 1280)
            let count = min(12, max(4, Int(dur / 3.0)))
            for i in 0..<count {
                let t = dur * (Double(i) + 0.5) / Double(count)
                let cm = CMTime(seconds: t, preferredTimescale: 600)
                if let res = try? await gen.image(at: cm),
                   let jpeg = encodeCGImageToJPEG(res.image, maxDimension: 1280, quality: 0.85) {
                    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("sirius_fc_\(UUID().uuidString.prefix(8)).jpg")
                    try? jpeg.write(to: tmp)
                    tempFilesToClean.append(tmp)
                    frames.append(PreparedFaceFrame(
                        id: "frame_\(i)",
                        filename: "\(vURL.deletingPathExtension().lastPathComponent) @ \(formatTimecode(t))",
                        fileURL: tmp,
                        isTemporaryFile: true,
                        timestampLabel: formatTimecode(t),
                        cgImage: res.image
                    ))
                }
            }
        }

        guard !frames.isEmpty else { throw StudioSiriusEngineError.faceCastFailed }

        var rawDetections: [RawFaceDetection] = []
        var engineLabel = "Vision 26 FeaturePrint"

        // Primary path: Apple MediaIntelligence 27 FaceGroupAnalyzer (iOS 27 / macOS 27+)
        #if canImport(MediaIntelligence)
        if #available(iOS 27.0, macOS 27.0, *) {
            let workDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("StudioSiriusFaceGroup_\(UUID().uuidString.prefix(8))", isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
                let analyzer = try FaceGroupAnalyzer(workingDirectory: workDir)
                let miAssets = frames.map { frame in
                    MediaIntelligenceImageAsset(
                        id: .init(frame.id),
                        kind: .url(frame.fileURL)
                    )
                }
                let insertSeq = try await analyzer.insertOrUpdateAssets(miAssets)
                for try await _ in insertSeq {}
                try await analyzer.update()

                var miFaces: [RawFaceDetection] = []
                let frameMap = Dictionary(uniqueKeysWithValues: frames.map { ($0.id, $0) })
                for try await (entityID, entityFaces) in analyzer.allFacesByEntityID {
                    for f in entityFaces {
                        let aID = f.assetID.rawValue
                        guard let frame = frameMap[aID] else { continue }
                        let b = f.bounds
                        // Normalize if bounds are already 0...1 Vision coords (origin bottom-left) or pixel coords
                        let normalized: CGRect
                        if b.width > 1.5 || b.height > 1.5 {
                            let iw = max(1, CGFloat(frame.cgImage.width))
                            let ih = max(1, CGFloat(frame.cgImage.height))
                            normalized = CGRect(x: b.origin.x / iw, y: b.origin.y / ih, width: b.width / iw, height: b.height / ih)
                        } else {
                            normalized = visionToTopLeft(b)
                        }
                        let q = await faceQualityScore(for: frame.cgImage, targetTopLeft: normalized)
                        miFaces.append(RawFaceDetection(
                            id: f.id.rawValue,
                            assetID: aID,
                            entityKey: entityID.rawValue,
                            topLeftBounds: normalized,
                            qualityScore: q
                        ))
                    }
                }
                // Include unclustered singleton faces too
                let clusteredIDs = Set(miFaces.map(\.id))
                var singletonIdx = 0
                for try await f in analyzer.allFaces where !clusteredIDs.contains(f.id.rawValue) {
                    let aID = f.assetID.rawValue
                    guard let frame = frameMap[aID] else { continue }
                    let b = f.bounds
                    let normalized = (b.width > 1.5 || b.height > 1.5)
                        ? CGRect(x: b.origin.x / max(1, CGFloat(frame.cgImage.width)),
                                 y: b.origin.y / max(1, CGFloat(frame.cgImage.height)),
                                 width: b.width / max(1, CGFloat(frame.cgImage.width)),
                                 height: b.height / max(1, CGFloat(frame.cgImage.height)))
                        : visionToTopLeft(b)
                    let q = await faceQualityScore(for: frame.cgImage, targetTopLeft: normalized)
                    singletonIdx += 1
                    miFaces.append(RawFaceDetection(
                        id: f.id.rawValue,
                        assetID: aID,
                        entityKey: f.entityID?.rawValue ?? "solo_\(singletonIdx)",
                        topLeftBounds: normalized,
                        qualityScore: q
                    ))
                }
                if !miFaces.isEmpty {
                    rawDetections = miFaces
                    engineLabel = "MediaIntelligence 27"
                }
                try? await FaceGroupAnalyzer.purge(workingDirectory: workDir)
                try? FileManager.default.removeItem(at: workDir)
            } catch {
                try? FileManager.default.removeItem(at: workDir)
            }
        }
        #endif

        // Graceful Vision 26 FeaturePrint fallback when OS 26 or MediaIntelligence returned no faces
        #if canImport(Vision)
        if rawDetections.isEmpty {
            var prints: [(det: RawFaceDetection, feature: FeaturePrintObservation?)] = []
            for frame in frames {
                let qReq = DetectFaceCaptureQualityRequest()
                let faceObs = (try? await qReq.perform(on: frame.cgImage)) ?? []
                for (fIdx, obs) in faceObs.enumerated() {
                    let tl = visionToTopLeft(obs.boundingBox.cgRect)
                    let q = obs.captureQuality.map { max(10, min(100, Int((Double($0.score) * 100.0).rounded()))) } ?? 70
                    let iw = CGFloat(frame.cgImage.width)
                    let ih = CGFloat(frame.cgImage.height)
                    let cropRect = CGRect(
                        x: max(0, (tl.origin.x - tl.width * 0.12) * iw),
                        y: max(0, (tl.origin.y - tl.height * 0.12) * ih),
                        width: min(iw, tl.width * 1.24 * iw),
                        height: min(ih, tl.height * 1.24 * ih)
                    ).intersection(CGRect(x: 0, y: 0, width: iw, height: ih))
                    var fp: FeaturePrintObservation?
                    if cropRect.width >= 16, cropRect.height >= 16, let cropped = frame.cgImage.cropping(to: cropRect) {
                        fp = try? await GenerateImageFeaturePrintRequest().perform(on: cropped)
                    }
                    prints.append((
                        RawFaceDetection(
                            id: "\(frame.id)_f\(fIdx)",
                            assetID: frame.id,
                            entityKey: "",
                            topLeftBounds: tl,
                            qualityScore: q
                        ),
                        fp
                    ))
                }
            }
            var centroids: [(key: String, feature: FeaturePrintObservation?, assetsUsed: Set<String>)] = []
            for entry in prints {
                var matchedIdx: Int?
                var bestDist: Double = 0.56
                if let fp = entry.feature {
                    for (cIdx, cent) in centroids.enumerated() {
                        guard !cent.assetsUsed.contains(entry.det.assetID),
                              let cfp = cent.feature,
                              let d = try? fp.distance(to: cfp) else { continue }
                        if d < bestDist {
                            bestDist = d
                            matchedIdx = cIdx
                        }
                    }
                }
                let assignedKey: String
                if let idx = matchedIdx {
                    assignedKey = centroids[idx].key
                    centroids[idx].assetsUsed.insert(entry.det.assetID)
                } else {
                    assignedKey = "person_\(centroids.count + 1)"
                    centroids.append((assignedKey, entry.feature, [entry.det.assetID]))
                }
                rawDetections.append(RawFaceDetection(
                    id: entry.det.id,
                    assetID: entry.det.assetID,
                    entityKey: assignedKey,
                    topLeftBounds: entry.det.topLeftBounds,
                    qualityScore: entry.det.qualityScore
                ))
            }
        }
        #endif

        // Map entity keys -> ordered friendly clusters (most appearances first)
        let grouped = Dictionary(grouping: rawDetections, by: \.entityKey)
        let sortedKeys = grouped.keys.sorted { a, b in
            let ca = grouped[a]?.count ?? 0
            let cb = grouped[b]?.count ?? 0
            if ca != cb { return ca > cb }
            let qa = grouped[a]?.map(\.qualityScore).max() ?? 0
            let qb = grouped[b]?.map(\.qualityScore).max() ?? 0
            return qa > qb
        }
        var canonicalIDMap: [String: String] = [:]
        for (idx, k) in sortedKeys.enumerated() {
            canonicalIDMap[k] = "p\(idx + 1)"
        }

        let frameMap = Dictionary(uniqueKeysWithValues: frames.map { ($0.id, $0) })

        // Build asset frames with compact preview thumbnails
        var assetFrames: [StudioFaceAssetFrame] = []
        var pairCounts: [String: Int] = [:]
        var groupShotCount = 0

        for (idx, frame) in frames.enumerated() {
            let dets = rawDetections.filter { $0.assetID == frame.id }
            let boxes = dets.map { d in
                StudioFaceBox(
                    id: d.id,
                    personID: canonicalIDMap[d.entityKey] ?? "p1",
                    x: (d.topLeftBounds.origin.x * 1000).rounded() / 1000,
                    y: (d.topLeftBounds.origin.y * 1000).rounded() / 1000,
                    width: (d.topLeftBounds.width * 1000).rounded() / 1000,
                    height: (d.topLeftBounds.height * 1000).rounded() / 1000,
                    qualityScore: d.qualityScore
                )
            }
            let uniquePeopleInAsset = Array(Set(boxes.map(\.personID))).sorted()
            if uniquePeopleInAsset.count >= 2 {
                groupShotCount += 1
                for i in 0..<uniquePeopleInAsset.count {
                    for j in (i + 1)..<uniquePeopleInAsset.count {
                        pairCounts["\(uniquePeopleInAsset[i])|\(uniquePeopleInAsset[j])", default: 0] += 1
                    }
                }
            }
            let previewB64 = idx < 12
                ? encodeCGImageToJPEG(frame.cgImage, maxDimension: 420, quality: 0.65)?.base64EncodedString()
                : nil
            assetFrames.append(StudioFaceAssetFrame(
                id: frame.id,
                filename: frame.filename,
                timestampLabel: frame.timestampLabel,
                faceCount: boxes.count,
                previewJPEGBase64: previewB64,
                faces: boxes
            ))
        }

        let coApps: [StudioFaceCoAppearance] = pairCounts
            .sorted { $0.value > $1.value }
            .prefix(16)
            .compactMap { kv in
                let parts = kv.key.split(separator: "|").map(String.init)
                guard parts.count == 2 else { return nil }
                return StudioFaceCoAppearance(id: kv.key, personAID: parts[0], personBID: parts[1], sharedPhotoCount: kv.value)
            }

        var people: [StudioFacePersonCluster] = []
        for (idx, key) in sortedKeys.enumerated() {
            guard let dets = grouped[key], !dets.isEmpty else { continue }
            let pid = canonicalIDMap[key] ?? "p\(idx + 1)"
            let bestDet = dets.max(by: { $0.qualityScore < $1.qualityScore }) ?? dets[0]
            let avgQ = dets.map(\.qualityScore).reduce(0, +) / max(1, dets.count)
            let bestFrame = frameMap[bestDet.assetID]
            let avatar = bestFrame.flatMap { cropFaceAvatarBase64(from: $0.cgImage, topLeftNormalized: bestDet.topLeftBounds) }
            let assetIDs = Array(Set(dets.map(\.assetID))).sorted()
            let coIDs = coApps.compactMap { link -> String? in
                if link.personAID == pid { return link.personBID }
                if link.personBID == pid { return link.personAID }
                return nil
            }
            let hex = paletteHexPairs[idx % paletteHexPairs.count].0
            people.append(StudioFacePersonCluster(
                id: pid,
                defaultName: korean ? "인물 \(idx + 1)" : "Person \(idx + 1)",
                appearanceCount: assetIDs.count,
                averageQuality: avgQ,
                bestAssetFilename: bestFrame?.filename ?? "",
                accentHex: hex,
                avatarJPEGBase64: avatar,
                assetIDs: assetIDs,
                coAppearsWithIDs: coIDs
            ))
        }

        var headline: String = {
            if people.isEmpty {
                return korean
                    ? "\(frames.count)개 프레임에서 감지된 얼굴이 없습니다."
                    : "No faces detected across \(frames.count) analyzed frame(s)."
            }
            return korean
                ? "\(frames.count)개 장면에서 총 \(rawDetections.count)개 얼굴 · \(people.count)명의 인물을 그룹화했습니다."
                : "Clustered \(rawDetections.count) face(s) into \(people.count) person group(s) across \(frames.count) frame(s)."
        }()
        var tips: [String] = people.isEmpty
            ? [korean ? "인물이 정면 또는 측면으로 선명히 보이는 사진을 첨부해 보세요." : "Try attaching portraits or group photos with visible faces."]
            : [
                korean ? "인물 아바타를 눌러 이름을 지정하고 출연 사진만 모아볼 수 있습니다." : "Tap any person ring to rename them and filter their appearances.",
                korean ? "평균 포착 품질이 가장 높은 베스트 컷이 대표 아바타로 선택되었습니다." : "Each avatar automatically picks the highest Vision capture-quality shot."
            ]

        #if canImport(FoundationModels)
        if !people.isEmpty, case .available = SystemLanguageModel.default.availability {
            let castSummary = people.prefix(6).map { "\($0.defaultName): \($0.appearanceCount) shots, avgQ \($0.averageQuality)" }.joined(separator: "; ")
            let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(instructions: "You are a concise photo editor summarizing on-device face grouping results. Respond in \(korean ? "Korean" : "English").")
            if let narrative = try? await session.respond(
                to: "Engine: \(engineLabel), Frames: \(frames.count), Faces: \(rawDetections.count), Unique people: \(people.count), Group shots: \(groupShotCount). Cast: \(castSummary).",
                generating: SiriusFaceCastNarrative.self,
                options: GenerationOptions(samplingMode: .greedy)
            ).content {
                if !narrative.headline.isEmpty { headline = narrative.headline }
                if !narrative.tips.isEmpty { tips = Array(narrative.tips.prefix(3)) }
            }
        }
        #endif

        let palette = frames.first.map { dominantHexColor(for: $0.cgImage) } ?? (primary: "#EC4899", secondary: "#8B5CF6")
        let sourceLabel = videoURL?.lastPathComponent ?? (frames.count == 1 ? frames[0].filename : "\(frames.count) photos")
        let baseName = videoURL?.deletingPathExtension().lastPathComponent
            ?? URL(fileURLWithPath: frames[0].filename).deletingPathExtension().lastPathComponent

        let doc = StudioFaceCastDocument(
            schemaVersion: 1,
            title: korean ? "페이스 캐스트 · 인물 그룹" : "Face Cast & People Groups",
            sourceLabel: sourceLabel,
            engineLabel: engineLabel,
            accentHex: palette.primary,
            secondaryHex: palette.secondary,
            totalAssetsAnalyzed: frames.count,
            totalFacesDetected: rawDetections.count,
            uniquePeopleCount: people.count,
            groupShotCount: groupShotCount,
            headline: headline,
            tips: tips,
            people: people,
            assets: assetFrames,
            coAppearances: coApps
        )

        let out = try writeEncodedJSON(doc, baseName: baseName, compoundSuffix: "facecast")
        return StudioSiriusEngineResult(output: out, summaryText: headline, companionText: nil)
    }

    // MARK: - ================================================================
    // MARK: 4. NEURAL VIDEO HIGHLIGHT & KEYFRAME DIRECTOR (.highlights.json)
    // MARK:    Powered by MediaIntelligence 27 VideoAnalyzer (+ Vision/vDSP fallback)
    // MARK: ================================================================

    static func parseVideoHighlights(from data: Data) -> StudioVideoHighlightsDocument? {
        try? JSONDecoder().decode(StudioVideoHighlightsDocument.self, from: data)
    }

    static func generateYouTubeChapters(for doc: StudioVideoHighlightsDocument, selectedClipIDs: Set<Int>) -> String {
        let active = doc.clips.filter { selectedClipIDs.isEmpty || selectedClipIDs.contains($0.id) }
            .sorted { $0.startSeconds < $1.startSeconds }
        var lines: [String] = ["0:00 Intro"]
        for clip in active {
            lines.append("\(formatTimecode(clip.startSeconds)) \(clip.label) — \(clip.captionHook)")
        }
        return lines.joined(separator: "\n")
    }

    static func generateCMX3600EDL(for doc: StudioVideoHighlightsDocument, selectedClipIDs: Set<Int>) -> String {
        let active = doc.clips.filter { selectedClipIDs.isEmpty || selectedClipIDs.contains($0.id) }
            .sorted { $0.startSeconds < $1.startSeconds }
        var edl = "TITLE: \(doc.title.uppercased())\nFCM: NON-DROP FRAME\n\n"
        var recCursor = 0.0
        for (idx, clip) in active.enumerated() {
            let srcIn = formatSMPTE(clip.startSeconds, fps: doc.fps)
            let srcOut = formatSMPTE(clip.endSeconds, fps: doc.fps)
            let recIn = formatSMPTE(recCursor, fps: doc.fps)
            let recOut = formatSMPTE(recCursor + clip.durationSeconds, fps: doc.fps)
            edl += String(format: "%03d  AX       V     C        %@ %@ %@ %@\n", idx + 1, srcIn, srcOut, recIn, recOut)
            edl += "* FROM CLIP NAME: \(doc.sourceFilename)\n"
            edl += "* COMMENT: \(clip.label) (Score \(clip.score)/100)\n\n"
            recCursor += clip.durationSeconds
        }
        return edl
    }

    static func exportHeroPosterPNG(
        companionVideoURL: URL?,
        keyFrameSeconds: Double,
        fallbackJPEGBase64: String?,
        baseName: String
    ) async throws -> URL {
        if let vURL = companionVideoURL {
            let scoped = vURL.startAccessingSecurityScopedResource()
            defer { if scoped { vURL.stopAccessingSecurityScopedResource() } }
            let asset = AVURLAsset(url: vURL)
            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            let cm = CMTime(seconds: max(0, keyFrameSeconds), preferredTimescale: 600)
            if let img = try? await gen.image(at: cm).image,
               let png = encodeCGImageToPNG(img) {
                let out = makeTempOutputURL(baseName: "\(baseName)_keyframe", ext: "png")
                try png.write(to: out, options: .atomic)
                return out
            }
        }
        if let b64 = fallbackJPEGBase64, let data = Data(base64Encoded: b64) {
            let out = makeTempOutputURL(baseName: "\(baseName)_keyframe", ext: "jpg")
            try data.write(to: out, options: .atomic)
            return out
        }
        throw StudioSiriusEngineError.videoHighlightsFailed
    }

    #if canImport(FoundationModels)
    @Generable
    fileprivate struct SiriusHighlightsNarrative {
        @Guide(description: "Punchy reel title (3-7 words)")
        let title: String
        @Guide(description: "Concise one-sentence overview of the best moments")
        let headline: String
        @Guide(description: "Short catchy label for each highlight clip in order (2-4 words each)")
        let clipLabels: [String]
        @Guide(description: "Short social hook caption for each highlight clip in order (5-10 words each)")
        let clipHooks: [String]
        @Guide(description: "2 to 3 crisp editing notes")
        let editingNotes: [String]
    }
    #endif

    private static func sampleAudioEnergyBuckets(from asset: AVAsset, duration: Double, bucketCount: Int) async -> [Double] {
        guard bucketCount > 0, duration > 0.1 else { return [] }
        guard let audioTrack = (try? await asset.loadTracks(withMediaType: .audio))?.first,
              let reader = try? AVAssetReader(asset: asset) else {
            return Array(repeating: 0.35, count: bucketCount)
        }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
            AVNumberOfChannelsKey: 1,
            AVSampleRateKey: 16_000
        ]
        let output = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: settings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return Array(repeating: 0.35, count: bucketCount) }
        reader.add(output)
        guard reader.startReading() else { return Array(repeating: 0.35, count: bucketCount) }

        var sumSq = [Double](repeating: 0, count: bucketCount)
        var counts = [Int](repeating: 0, count: bucketCount)
        var sampleIndex = 0
        let totalExpected = max(1, Int(duration * 16_000))

        while reader.status == .reading, let sbuf = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sbuf) else { continue }
            let byteLen = CMBlockBufferGetDataLength(block)
            let floatCount = byteLen / MemoryLayout<Float>.size
            guard floatCount > 0 else { continue }
            var floats = [Float](repeating: 0, count: floatCount)
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: byteLen, destination: &floats)
            var rms: Float = 0
            vDSP_rmsqv(floats, 1, &rms, vDSP_Length(floatCount))
            let midSample = sampleIndex + floatCount / 2
            let bIdx = min(bucketCount - 1, max(0, (midSample * bucketCount) / totalExpected))
            sumSq[bIdx] += Double(rms * rms)
            counts[bIdx] += 1
            sampleIndex += floatCount
            if sampleIndex > 16_000 * 600 { break } // cap at 10 minutes scan
        }
        reader.cancelReading()

        let rawRMS = (0..<bucketCount).map { i -> Double in
            counts[i] > 0 ? sqrt(sumSq[i] / Double(counts[i])) : 0
        }
        let peak = max(rawRMS.max() ?? 0.001, 1e-5)
        return rawRMS.map { min(1.0, max(0.05, $0 / peak)) }
    }

    static func createOrInspectVideoHighlights(
        _ urls: [URL],
        promptTopic: String?
    ) async throws -> StudioSiriusEngineResult {
        if let existing = urls.first(where: { $0.lastPathComponent.lowercased().hasSuffix(".highlights.json") }),
           let data = try? Data(contentsOf: existing),
           let doc = parseVideoHighlights(from: data) {
            let out = try writeEncodedJSON(doc, baseName: existing.deletingPathExtension().deletingPathExtension().lastPathComponent, compoundSuffix: "highlights")
            return StudioSiriusEngineResult(output: out, summaryText: doc.headline, companionText: nil)
        }

        guard let videoURL = urls.first(where: { videoExtensions.contains($0.pathExtension.lowercased()) }) ?? urls.first else {
            throw StudioSiriusEngineError.videoHighlightsFailed
        }
        let scoped = videoURL.startAccessingSecurityScopedResource()
        defer { if scoped { videoURL.stopAccessingSecurityScopedResource() } }

        let korean = prefersKorean(topic: promptTopic)
        let asset = AVURLAsset(url: videoURL)
        let duration = (try? await asset.load(.duration).seconds) ?? 0
        guard duration > 0.4 else { throw StudioSiriusEngineError.videoHighlightsFailed }

        let vTrack = (try? await asset.loadTracks(withMediaType: .video))?.first
        let natSize = (try? await vTrack?.load(.naturalSize)) ?? CGSize(width: 1920, height: 1080)
        let transform = (try? await vTrack?.load(.preferredTransform)) ?? .identity
        let transformed = natSize.applying(transform)
        let width = max(1, Int(abs(transformed.width).rounded()))
        let height = max(1, Int(abs(transformed.height).rounded()))
        let fps = Double((try? await vTrack?.load(.nominalFrameRate)) ?? 30.0)

        var engineLabel = "AVFoundation · Vision Aesthetics · vDSP"
        var rawRanges: [(start: Double, end: Double, score: Double)] = []
        var rawLevels: [(time: Double, energy: Double)] = []
        var heroKeyFrameSec: Double?

        // Primary path: Apple MediaIntelligence 27 VideoAnalyzer (HighlightAnalysisRequest + KeyFrameAnalysisRequest)
        #if canImport(MediaIntelligence)
        if #available(iOS 27.0, macOS 27.0, *) {
            do {
                let miVideo = MediaIntelligenceVideoAsset(id: .init(videoURL.lastPathComponent), kind: .url(videoURL))
                let (hlRes, kfRes) = try await VideoAnalyzer.shared.analyze(
                    miVideo,
                    for: HighlightAnalysisRequest(),
                    KeyFrameAnalysisRequest()
                )
                var usedMI = false
                if case .success(let kf) = kfRes {
                    let s = kf.timestamp.seconds
                    if s.isFinite && s >= 0 && s <= duration {
                        heroKeyFrameSec = s
                        usedMI = true
                    }
                }
                if case .success(let hl) = hlRes {
                    if !hl.levels.isEmpty {
                        let maxLvl = max(hl.levels.map { Double($0.level) }.max() ?? 1.0, 0.001)
                        let strideStep = max(1, hl.levels.count / 48)
                        for idx in stride(from: 0, to: hl.levels.count, by: strideStep) {
                            let item = hl.levels[idx]
                            let mid = item.timeRange.start.seconds + item.timeRange.duration.seconds * 0.5
                            rawLevels.append((max(0, min(duration, mid)), min(1.0, max(0.05, Double(item.level) / maxLvl))))
                        }
                        usedMI = true
                    }
                    if !hl.highlights.isEmpty {
                        for range in hl.highlights.prefix(8) {
                            let st = max(0, range.start.seconds)
                            let en = min(duration, range.end.seconds)
                            guard en - st >= 0.4 else { continue }
                            let matchingLvls = hl.levels.filter {
                                $0.timeRange.start.seconds < en && $0.timeRange.end.seconds > st
                            }.map { Double($0.level) }
                            let avgLvl = matchingLvls.isEmpty ? 0.85 : (matchingLvls.reduce(0, +) / Double(matchingLvls.count))
                            rawRanges.append((st, en, min(1.0, max(0.45, avgLvl))))
                        }
                        usedMI = true
                    }
                }
                if usedMI {
                    engineLabel = "MediaIntelligence 27 · VideoAnalyzer"
                }
            } catch {
                // Fall back seamlessly to Vision + vDSP below
            }
        }
        #endif

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 960, height: 960)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.2, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.2, preferredTimescale: 600)

        // Fallback energy & highlights using Vision Aesthetics + vDSP audio envelope
        if rawLevels.isEmpty || rawRanges.isEmpty {
            let bucketCount = 36
            let audioBuckets = await sampleAudioEnergyBuckets(from: asset, duration: duration, bucketCount: bucketCount)
            let probeCount = min(14, max(5, Int(duration / 2.5)))
            var visualScores: [(t: Double, score: Double)] = []
            var bestFrameT = duration * 0.25
            var bestFrameScore = -1.0

            for i in 0..<probeCount {
                let t = duration * (Double(i) + 0.5) / Double(probeCount)
                var aesthetic = 0.55
                if let img = try? await generator.image(at: CMTime(seconds: t, preferredTimescale: 600)).image {
                    #if canImport(Vision)
                    if let res = try? await CalculateImageAestheticsScoresRequest().perform(on: img) {
                        // overallScore is roughly -1...1
                        aesthetic = min(1.0, max(0.05, (Double(res.overallScore) + 1.0) * 0.5))
                    }
                    #endif
                }
                visualScores.append((t, aesthetic))
                if aesthetic > bestFrameScore {
                    bestFrameScore = aesthetic
                    bestFrameT = t
                }
            }
            if heroKeyFrameSec == nil { heroKeyFrameSec = bestFrameT }

            if rawLevels.isEmpty {
                for b in 0..<bucketCount {
                    let t = duration * (Double(b) + 0.5) / Double(bucketCount)
                    let aEnergy = b < audioBuckets.count ? audioBuckets[b] : 0.4
                    let nearestVis = visualScores.min(by: { abs($0.t - t) < abs($1.t - t) })?.score ?? 0.5
                    let blended = min(1.0, max(0.06, aEnergy * 0.62 + nearestVis * 0.38))
                    rawLevels.append((t, blended))
                }
            }

            if rawRanges.isEmpty {
                let clipLen = min(max(duration * 0.16, 2.5), min(12.0, duration * 0.45))
                let sortedPeaks = rawLevels.sorted { $0.energy > $1.energy }
                for peak in sortedPeaks {
                    let st = max(0, peak.time - clipLen * 0.4)
                    let en = min(duration, st + clipLen)
                    let overlaps = rawRanges.contains { r in
                        max(r.start, st) < min(r.end, en) - 0.3
                    }
                    if !overlaps {
                        rawRanges.append((st, en, peak.energy))
                    }
                    if rawRanges.count >= min(5, max(2, Int(duration / max(clipLen * 1.4, 2.0)))) {
                        break
                    }
                }
                if rawRanges.isEmpty {
                    rawRanges.append((0, min(duration, 6.0), 0.82))
                }
            }
        }

        let finalHeroSec = heroKeyFrameSec ?? (rawRanges.first.map { ($0.start + $0.end) * 0.5 } ?? duration * 0.2)
        var heroPosterB64: String?
        var palette = (primary: "#F43F5E", secondary: "#F59E0B")
        if let heroCG = try? await generator.image(at: CMTime(seconds: finalHeroSec, preferredTimescale: 600)).image {
            heroPosterB64 = encodeCGImageToJPEG(heroCG, maxDimension: 720, quality: 0.76)?.base64EncodedString()
            palette = dominantHexColor(for: heroCG)
        }

        // Build ranked highlight clips with real thumbnails
        let rankedRanges = rawRanges.sorted { $0.score > $1.score }
        var clips: [StudioHighlightClip] = []
        for (idx, r) in rankedRanges.enumerated() {
            let mid = (r.start + r.end) * 0.5
            let thumb = (try? await generator.image(at: CMTime(seconds: mid, preferredTimescale: 600)).image)
                .flatMap { encodeCGImageToJPEG($0, maxDimension: 360, quality: 0.68)?.base64EncodedString() }
            let sc = max(52, min(99, Int((r.score * 100.0).rounded())))
            let dur = max(0.2, r.end - r.start)
            clips.append(StudioHighlightClip(
                id: idx + 1,
                rank: idx + 1,
                label: korean ? "하이라이트 #\(idx + 1)" : "Highlight #\(idx + 1)",
                captionHook: korean
                    ? "\(formatTimecode(r.start)) 구간 핵심 피크 (\(sc)점)"
                    : "Peak moment at \(formatTimecode(r.start)) (\(sc)/100)",
                startSeconds: (r.start * 10).rounded() / 10,
                endSeconds: (r.end * 10).rounded() / 10,
                durationSeconds: (dur * 10).rounded() / 10,
                score: sc,
                energyPeak: (r.score * 100).rounded() / 100,
                thumbnailJPEGBase64: thumb
            ))
        }

        let curve: [StudioHighlightEnergyPoint] = rawLevels.enumerated().map { idx, pt in
            let inside = clips.contains { pt.time >= $0.startSeconds && pt.time <= $0.endSeconds }
            return StudioHighlightEnergyPoint(
                id: idx,
                timeSeconds: (pt.time * 10).rounded() / 10,
                energy: (pt.energy * 1000).rounded() / 1000,
                isInsideHighlight: inside
            )
        }

        let totalHL = clips.reduce(0.0) { $0 + $1.durationSeconds }
        let baseName = videoURL.deletingPathExtension().lastPathComponent
        var title = korean ? "\(baseName) 하이라이트 릴" : "\(baseName) Highlight Reel"
        var headline = korean
            ? "\(formatTimecode(duration)) 영상에서 \(clips.count)개 핵심 구간(\(String(format: "%.1fs", totalHL)))과 대표 키프레임(\(formatTimecode(finalHeroSec)))을 포착했습니다."
            : "Found \(clips.count) highlight clip(s) (\(String(format: "%.1fs", totalHL))) and hero keyframe at \(formatTimecode(finalHeroSec))."
        var notes = [
            korean ? "원하는 클립을 선택해 릴 길이를 맞추고 EDL/YouTube 챕터를 복사하세요." : "Toggle clips to build your target cut length and copy EDL or YouTube chapters.",
            korean ? "대표 키프레임은 포스터 PNG로 바로 저장할 수 있습니다." : "Export the recommended KeyFrame directly as a full-res PNG poster."
        ]

        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            let clipDesc = clips.map { "#\($0.rank) \(formatTimecode($0.startSeconds))-\(formatTimecode($0.endSeconds)) (score \($0.score))" }.joined(separator: ", ")
            let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(instructions: "You are an energetic short-form video director naming neural highlight clips. Respond in \(korean ? "Korean" : "English").")
            if let narrative = try? await session.respond(
                to: "Video: \(videoURL.lastPathComponent), duration \(formatTimecode(duration)), \(width)x\(height) @ \(Int(fps.rounded()))fps, hero keyframe \(formatTimecode(finalHeroSec)), focus: \(promptTopic ?? "best reel"). Clips: \(clipDesc). Provide exactly \(clips.count) clipLabels and \(clips.count) clipHooks.",
                generating: SiriusHighlightsNarrative.self,
                options: GenerationOptions(samplingMode: .greedy)
            ).content {
                if !narrative.title.isEmpty { title = narrative.title }
                if !narrative.headline.isEmpty { headline = narrative.headline }
                if !narrative.editingNotes.isEmpty { notes = Array(narrative.editingNotes.prefix(3)) }
                clips = clips.enumerated().map { idx, c in
                    StudioHighlightClip(
                        id: c.id,
                        rank: c.rank,
                        label: idx < narrative.clipLabels.count && !narrative.clipLabels[idx].isEmpty ? narrative.clipLabels[idx] : c.label,
                        captionHook: idx < narrative.clipHooks.count && !narrative.clipHooks[idx].isEmpty ? narrative.clipHooks[idx] : c.captionHook,
                        startSeconds: c.startSeconds,
                        endSeconds: c.endSeconds,
                        durationSeconds: c.durationSeconds,
                        score: c.score,
                        energyPeak: c.energyPeak,
                        thumbnailJPEGBase64: c.thumbnailJPEGBase64
                    )
                }
            }
        }
        #endif

        let doc = StudioVideoHighlightsDocument(
            schemaVersion: 1,
            title: title,
            sourceFilename: videoURL.lastPathComponent,
            engineLabel: engineLabel,
            accentHex: palette.primary,
            secondaryHex: palette.secondary,
            durationSeconds: (duration * 10).rounded() / 10,
            width: width,
            height: height,
            fps: (fps * 10).rounded() / 10,
            heroKeyFrameSeconds: (finalHeroSec * 10).rounded() / 10,
            heroPosterJPEGBase64: heroPosterB64,
            totalHighlightDurationSeconds: (totalHL * 10).rounded() / 10,
            headline: headline,
            editingNotes: notes,
            energyCurve: curve,
            clips: clips
        )

        let out = try writeEncodedJSON(doc, baseName: baseName, compoundSuffix: "highlights")
        return StudioSiriusEngineResult(output: out, summaryText: headline, companionText: nil)
    }

    // MARK: - ================================================================
    // MARK: 5. SHAZAMKIT ACOUSTIC ID & AUDIO FINGERPRINT LAB (.audioid.json)
    // MARK:    Powered by ShazamKit + AVFoundation + Accelerate vDSP + CryptoKit
    // MARK: ================================================================

    static func parseAudioID(from data: Data) -> StudioAudioIDDocument? {
        try? JSONDecoder().decode(StudioAudioIDDocument.self, from: data)
    }

    static func exportShazamSignatureFile(for track: StudioAudioIDTrack) throws -> URL {
        guard let b64 = track.shazamSignatureBase64,
              let data = Data(base64Encoded: b64) else {
            throw StudioSiriusEngineError.audioIDFailed
        }
        let base = URL(fileURLWithPath: track.filename).deletingPathExtension().lastPathComponent
        let out = makeTempOutputURL(baseName: base, ext: "shazamsignature")
        try data.write(to: out, options: .atomic)
        return out
    }

    static func generateAudioIDReceipt(for doc: StudioAudioIDDocument) -> String {
        var md = "# \(doc.title)\n\n"
        md += "> \(doc.headline)\n\n"
        md += "- **Engine**: \(doc.engineLabel) · Status: **\(doc.duplicateRiskLabel)**\n\n"
        md += "## Fingerprinted Tracks\n"
        for t in doc.tracks {
            md += "- **\(t.filename)** (\(formatTimecode(t.durationSeconds)) · \(t.sampleRate / 1000)kHz \(t.channels)ch)\n"
            md += "  - File SHA-256: `\(t.fileSHA256Full)`\n"
            md += "  - ShazamKit Sig SHA-256: `\(t.signatureSHA256Short)` (\(t.signatureByteCount.formatted()) bytes)\n"
            md += "  - Peak `\(String(format: "%.1f", t.peakDBFS)) dBFS` · RMS `\(String(format: "%.1f", t.rmsDBFS)) dBFS` · Crest `\(String(format: "%.1f", t.crestFactorDB)) dB`\n"
        }
        if !doc.matches.isEmpty {
            md += "\n## Acoustic Matches & Loops\n"
            for m in doc.matches {
                md += "- **\(m.queryFilename)** ↔ **\(m.referenceFilename)** — \(m.confidencePercent)% (`\(m.matchKind)`) @ \(formatTimecode(m.queryOffsetSeconds)) → \(formatTimecode(m.referenceOffsetSeconds))\n"
            }
        }
        return md
    }

    private struct TrackAcousticMetrics {
        let peakDBFS: Double
        let rmsDBFS: Double
        let crestDB: Double
        let silenceRatio: Double
        let bands8: [Double]
        let warmth: Int
        let brightness: Int
        let windowEnvelopes: [[Double]] // 2-second spectral windows for internal loop detection
    }

    private static func computeAcousticMetrics(for asset: AVAsset) async -> TrackAcousticMetrics {
        guard let track = (try? await asset.loadTracks(withMediaType: .audio))?.first,
              let reader = try? AVAssetReader(asset: asset) else {
            return TrackAcousticMetrics(peakDBFS: -12, rmsDBFS: -20, crestDB: 8, silenceRatio: 0, bands8: Array(repeating: 0.4, count: 8), warmth: 50, brightness: 50, windowEnvelopes: [])
        }
        let sampleRate = 16_000.0
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
            AVNumberOfChannelsKey: 1,
            AVSampleRateKey: sampleRate
        ]
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        out.alwaysCopiesSampleData = false
        guard reader.canAdd(out) else {
            return TrackAcousticMetrics(peakDBFS: -12, rmsDBFS: -20, crestDB: 8, silenceRatio: 0, bands8: Array(repeating: 0.4, count: 8), warmth: 50, brightness: 50, windowEnvelopes: [])
        }
        reader.add(out)
        guard reader.startReading() else {
            return TrackAcousticMetrics(peakDBFS: -12, rmsDBFS: -20, crestDB: 8, silenceRatio: 0, bands8: Array(repeating: 0.4, count: 8), warmth: 50, brightness: 50, windowEnvelopes: [])
        }

        var monoSamples: [Float] = []
        let maxSamples = Int(sampleRate * 90) // analyze up to 90s for snappy FFT
        monoSamples.reserveCapacity(min(maxSamples, Int(sampleRate * 30)))

        while reader.status == .reading, let sbuf = out.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sbuf) else { continue }
            let byteLen = CMBlockBufferGetDataLength(block)
            let count = byteLen / MemoryLayout<Float>.size
            guard count > 0 else { continue }
            let take = min(count, maxSamples - monoSamples.count)
            guard take > 0 else { break }
            var chunk = [Float](repeating: 0, count: take)
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: take * MemoryLayout<Float>.size, destination: &chunk)
            monoSamples.append(contentsOf: chunk)
            if monoSamples.count >= maxSamples { break }
        }
        reader.cancelReading()

        guard !monoSamples.isEmpty else {
            return TrackAcousticMetrics(peakDBFS: -60, rmsDBFS: -60, crestDB: 0, silenceRatio: 1, bands8: Array(repeating: 0.05, count: 8), warmth: 50, brightness: 50, windowEnvelopes: [])
        }

        var peak: Float = 0
        var rms: Float = 0
        vDSP_maxmgv(monoSamples, 1, &peak, vDSP_Length(monoSamples.count))
        vDSP_rmsqv(monoSamples, 1, &rms, vDSP_Length(monoSamples.count))
        let peakDB = max(-60.0, 20.0 * log10(max(Double(peak), 1e-6)))
        let rmsDB = max(-60.0, 20.0 * log10(max(Double(rms), 1e-6)))
        let crestDB = max(0, peakDB - rmsDB)

        // Silence ratio in 100ms hops
        let hop = 1_600
        var silentHops = 0
        var totalHops = 0
        for i in stride(from: 0, to: monoSamples.count - hop, by: hop) {
            var hRms: Float = 0
            monoSamples.withUnsafeBufferPointer { buf in
                if let base = buf.baseAddress {
                    vDSP_rmsqv(base.advanced(by: i), 1, &hRms, vDSP_Length(hop))
                }
            }
            if hRms < 0.012 { silentHops += 1 }
            totalHops += 1
        }
        let silenceRatio = totalHops > 0 ? Double(silentHops) / Double(totalHops) : 0

        // 8-band logarithmic FFT spectrum via vDSP
        let fftSize = 1024
        let log2n = vDSP_Length(10)
        var bandAccum = [Double](repeating: 0, count: 8)
        var windowEnvelopes: [[Double]] = []
        let bandEdges = [1, 4, 8, 16, 32, 64, 128, 256, 512] // ~15Hz .. 8kHz

        if let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) {
            defer { vDSP_destroy_fftsetup(setup) }
            var window = [Float](repeating: 0, count: fftSize)
            vDSP_hann_window(&window, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))

            let frameStride = max(fftSize * 2, monoSamples.count / 120)
            var frameCount = 0
            var twoSecAccum = [Double](repeating: 0, count: 8)
            var twoSecCount = 0
            let twoSecSamples = Int(sampleRate * 2.0)
            var nextBoundary = twoSecSamples

            for offset in stride(from: 0, to: max(0, monoSamples.count - fftSize), by: frameStride) {
                var windowed = [Float](repeating: 0, count: fftSize)
                for k in 0..<fftSize { windowed[k] = monoSamples[offset + k] * window[k] }
                var real = [Float](repeating: 0, count: fftSize / 2)
                var imag = [Float](repeating: 0, count: fftSize / 2)
                var mags = [Float](repeating: 0, count: fftSize / 2)
                real.withUnsafeMutableBufferPointer { rBuf in
                    imag.withUnsafeMutableBufferPointer { iBuf in
                        var split = DSPSplitComplex(realp: rBuf.baseAddress!, imagp: iBuf.baseAddress!)
                        windowed.withUnsafeBufferPointer { wBuf in
                            wBuf.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: fftSize / 2) { cPtr in
                                vDSP_ctoz(cPtr, 2, &split, 1, vDSP_Length(fftSize / 2))
                            }
                        }
                        vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                        vDSP_zvabs(&split, 1, &mags, 1, vDSP_Length(fftSize / 2))
                    }
                }
                for b in 0..<8 {
                    let lo = bandEdges[b]
                    let hi = min(mags.count, bandEdges[b + 1])
                    guard hi > lo else { continue }
                    let avg = Double(mags[lo..<hi].reduce(0, +)) / Double(hi - lo)
                    bandAccum[b] += avg
                    twoSecAccum[b] += avg
                }
                frameCount += 1
                twoSecCount += 1
                if offset >= nextBoundary && twoSecCount > 0 {
                    windowEnvelopes.append(twoSecAccum.map { $0 / Double(twoSecCount) })
                    twoSecAccum = [Double](repeating: 0, count: 8)
                    twoSecCount = 0
                    nextBoundary += twoSecSamples
                }
            }
            if twoSecCount > 0 {
                windowEnvelopes.append(twoSecAccum.map { $0 / Double(twoSecCount) })
            }
            if frameCount > 0 {
                bandAccum = bandAccum.map { $0 / Double(frameCount) }
            }
        }

        let logBands = bandAccum.map { log1p($0 * 2.5) }
        let maxBand = max(logBands.max() ?? 1.0, 1e-6)
        let normBands = logBands.map { min(1.0, max(0.06, ($0 / maxBand * 1000).rounded() / 1000)) }
        let lowSum = normBands[0] + normBands[1] + normBands[2]
        let highSum = normBands[5] + normBands[6] + normBands[7]
        let totalSum = max(normBands.reduce(0, +), 1e-6)
        let warmth = max(5, min(98, Int(((lowSum / totalSum) * 165.0).rounded())))
        let brightness = max(5, min(98, Int(((highSum / totalSum) * 175.0).rounded())))

        return TrackAcousticMetrics(
            peakDBFS: (peakDB * 10).rounded() / 10,
            rmsDBFS: (rmsDB * 10).rounded() / 10,
            crestDB: (crestDB * 10).rounded() / 10,
            silenceRatio: (silenceRatio * 100).rounded() / 100,
            bands8: normBands,
            warmth: warmth,
            brightness: brightness,
            windowEnvelopes: windowEnvelopes
        )
    }

    private static func cosineSimilarity(_ a: [Double], _ b: [Double]) -> Double {
        let n = min(a.count, b.count)
        guard n > 0 else { return 0 }
        var dot = 0.0, na = 0.0, nb = 0.0
        vDSP_dotprD(a, 1, b, 1, &dot, vDSP_Length(n))
        vDSP_dotprD(a, 1, a, 1, &na, vDSP_Length(n))
        vDSP_dotprD(b, 1, b, 1, &nb, vDSP_Length(n))
        let denom = sqrt(na * nb)
        return denom > 1e-9 ? min(1.0, max(0.0, dot / denom)) : 0
    }

    private static func deriveConstellationGlyph(from seedData: Data) -> [Double] {
        let hash = SHA256.hash(data: seedData)
        let bytes = Array(hash)
        return (0..<24).map { i in
            let b = Double(bytes[i % bytes.count])
            let b2 = seedData.isEmpty ? b : Double(seedData[(i * 17) % seedData.count])
            return (((b * 0.45 + b2 * 0.55) / 255.0) * 0.72 + 0.24)
        }
    }

    #if canImport(FoundationModels)
    @Generable
    fileprivate struct SiriusAudioIDNarrative {
        @Guide(description: "Concise one-sentence summary of the acoustic fingerprinting & match audit")
        let headline: String
        @Guide(description: "2 to 3 crisp audio engineering or archive tips")
        let tips: [String]
    }
    #endif

    static func createOrInspectAudioID(
        _ urls: [URL],
        promptTopic: String?
    ) async throws -> StudioSiriusEngineResult {
        if let existing = urls.first(where: { $0.lastPathComponent.lowercased().hasSuffix(".audioid.json") }),
           let data = try? Data(contentsOf: existing),
           let doc = parseAudioID(from: data) {
            let out = try writeEncodedJSON(doc, baseName: existing.deletingPathExtension().deletingPathExtension().lastPathComponent, compoundSuffix: "audioid")
            return StudioSiriusEngineResult(output: out, summaryText: doc.headline, companionText: nil)
        }

        let mediaURLs = urls.filter {
            let ext = $0.pathExtension.lowercased()
            return audioExtensions.contains(ext) || videoExtensions.contains(ext)
        }
        guard !mediaURLs.isEmpty else { throw StudioSiriusEngineError.audioIDFailed }
        let korean = prefersKorean(topic: promptTopic)

        var tracks: [StudioAudioIDTrack] = []
        var windowCache: [String: [[Double]]] = [:]
        #if canImport(ShazamKit)
        var signatures: [(id: String, filename: String, sig: SHSignature)] = []
        #endif

        for (idx, url) in mediaURLs.prefix(10).enumerated() {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }

            let asset = AVURLAsset(url: url)
            let duration = (try? await asset.load(.duration).seconds) ?? 0
            let aTrack = (try? await asset.loadTracks(withMediaType: .audio))?.first
            var sr = 44_100
            var ch = 2
            if let descAny = (try? await aTrack?.load(.formatDescriptions))?.first {
                let desc = descAny
                if let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee {
                    sr = Int(asbd.mSampleRate.rounded())
                    ch = Int(asbd.mChannelsPerFrame)
                }
            }
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
            let fileDataForHash = (try? Data(contentsOf: url, options: .mappedIfSafe)) ?? Data()
            let fullHash = sha256Hex(of: fileDataForHash.count > 24_000_000 ? Data(fileDataForHash.prefix(24_000_000)) : fileDataForHash)

            let metrics = await computeAcousticMetrics(for: asset)
            let trackID = "trk_\(idx + 1)"
            windowCache[trackID] = metrics.windowEnvelopes

            var sigData = Data()
            var sigDur = 0.0
            #if canImport(ShazamKit)
            if duration >= 1.0, let sig = try? await SHSignatureGenerator.signature(from: asset) {
                sigData = sig.dataRepresentation
                sigDur = sig.duration
                signatures.append((trackID, url.lastPathComponent, sig))
            }
            #endif

            let sigHash = sigData.isEmpty ? String(fullHash.prefix(12)) : String(sha256Hex(of: sigData).prefix(12))
            let glyph = deriveConstellationGlyph(from: sigData.isEmpty ? Data(fullHash.utf8) : sigData)
            let b64 = (!sigData.isEmpty && sigData.count <= 900_000) ? sigData.base64EncodedString() : nil

            tracks.append(StudioAudioIDTrack(
                id: trackID,
                filename: url.lastPathComponent,
                durationSeconds: (duration * 10).rounded() / 10,
                sampleRate: sr,
                channels: max(1, ch),
                fileSizeBytes: size,
                fileSHA256Short: String(fullHash.prefix(12)),
                fileSHA256Full: fullHash,
                signatureSHA256Short: sigHash,
                signatureByteCount: sigData.count,
                signatureDurationSeconds: (sigDur * 10).rounded() / 10,
                shazamSignatureBase64: b64,
                peakDBFS: metrics.peakDBFS,
                rmsDBFS: metrics.rmsDBFS,
                crestFactorDB: metrics.crestDB,
                silenceRatio: metrics.silenceRatio,
                warmthPercent: metrics.warmth,
                brightnessPercent: metrics.brightness,
                spectralBands: metrics.bands8,
                glyphPoints: glyph,
                accentHex: paletteHexPairs[idx % paletteHexPairs.count].0
            ))
        }

        guard !tracks.isEmpty else { throw StudioSiriusEngineError.audioIDFailed }

        var matches: [StudioAudioIDMatch] = []
        var shazamMatchCount = 0

        // Cross-match tracks using Apple ShazamKit SHCustomCatalog + SHSession
        #if canImport(ShazamKit)
        if signatures.count >= 2 {
            for i in 0..<signatures.count {
                let ref = signatures[i]
                let catalog = SHCustomCatalog()
                let mediaItem = SHMediaItem(properties: [.title: ref.filename, .subtitle: ref.id])
                guard (try? catalog.addReferenceSignature(ref.sig, representing: [mediaItem])) != nil else { continue }
                let session = SHSession(catalog: catalog)
                for j in (i + 1)..<signatures.count {
                    let query = signatures[j]
                    let result = await session.result(from: query.sig)
                    if case .match(let shMatch) = result, let item = shMatch.mediaItems.first {
                        shazamMatchCount += 1
                        let conf: Int = {
                            if #available(iOS 18.4, macOS 15.4, *) {
                                return max(55, min(100, Int((Double(item.confidence) * 100.0).rounded())))
                            }
                            return 92
                        }()
                        let isExact = tracks[i].fileSHA256Full == tracks[j].fileSHA256Full || (abs(item.matchOffset) < 0.35 && conf >= 92)
                        matches.append(StudioAudioIDMatch(
                            id: "sh_\(i)_\(j)",
                            queryTrackID: query.id,
                            queryFilename: query.filename,
                            referenceTrackID: ref.id,
                            referenceFilename: ref.filename,
                            matchKind: isExact ? "shazam_exact" : "shazam_segment",
                            confidencePercent: conf,
                            queryOffsetSeconds: 0,
                            referenceOffsetSeconds: max(0, (item.matchOffset * 10).rounded() / 10),
                            frequencySkew: (Double(item.frequencySkew) * 1000).rounded() / 1000,
                            note: isExact
                                ? (korean ? "ShazamKit 음향 지문 동일/중복 트랙" : "ShazamKit acoustic fingerprint exact/near-duplicate")
                                : (korean ? "ShazamKit 공유 오디오 구간 감지" : "ShazamKit matched shared audio segment")
                        ))
                    }
                }
            }
        }
        #endif

        // Build spectral similarity matrix across tracks
        var simMatrix = Array(repeating: Array(repeating: 0, count: tracks.count), count: tracks.count)
        for i in 0..<tracks.count {
            simMatrix[i][i] = 100
            for j in (i + 1)..<tracks.count {
                let isShazamHit = matches.contains {
                    ($0.referenceTrackID == tracks[i].id && $0.queryTrackID == tracks[j].id)
                    || ($0.referenceTrackID == tracks[j].id && $0.queryTrackID == tracks[i].id)
                }
                let specSim = Int((cosineSimilarity(tracks[i].spectralBands, tracks[j].spectralBands) * 100.0).rounded())
                let blended = isShazamHit ? max(specSim, 94) : specSim
                simMatrix[i][j] = blended
                simMatrix[j][i] = blended
                if !isShazamHit && specSim >= 93 {
                    matches.append(StudioAudioIDMatch(
                        id: "spec_\(i)_\(j)",
                        queryTrackID: tracks[j].id,
                        queryFilename: tracks[j].filename,
                        referenceTrackID: tracks[i].id,
                        referenceFilename: tracks[i].filename,
                        matchKind: "spectral_similar",
                        confidencePercent: specSim,
                        queryOffsetSeconds: 0,
                        referenceOffsetSeconds: 0,
                        frequencySkew: 0,
                        note: korean ? "8밴드 스펙트럼 음색 유사도 매우 높음" : "Very high 8-band spectral timbre similarity"
                    ))
                }
            }
        }

        // Single-track (or per-track) internal repeated loop / chorus radar
        if tracks.count == 1, let only = tracks.first, let windows = windowCache[only.id], windows.count >= 6 {
            var loopHits: [(a: Int, b: Int, sim: Double)] = []
            for i in 0..<windows.count {
                for j in (i + 3)..<windows.count {
                    let s = cosineSimilarity(windows[i], windows[j])
                    if s >= 0.965 {
                        let nearExisting = loopHits.contains { abs($0.a - i) <= 2 && abs($0.b - j) <= 2 }
                        if !nearExisting {
                            loopHits.append((i, j, s))
                        }
                    }
                }
            }
            for (idx, hit) in loopHits.sorted(by: { $0.sim > $1.sim }).prefix(4).enumerated() {
                matches.append(StudioAudioIDMatch(
                    id: "loop_\(idx)",
                    queryTrackID: only.id,
                    queryFilename: only.filename,
                    referenceTrackID: only.id,
                    referenceFilename: only.filename,
                    matchKind: "internal_loop",
                    confidencePercent: min(99, Int((hit.sim * 100.0).rounded())),
                    queryOffsetSeconds: Double(hit.a * 2),
                    referenceOffsetSeconds: Double(hit.b * 2),
                    frequencySkew: 0,
                    note: korean
                        ? "\(formatTimecode(Double(hit.a * 2))) ↔ \(formatTimecode(Double(hit.b * 2))) 반복 루프/후렴구 패턴"
                        : "Repeated acoustic motif \(formatTimecode(Double(hit.a * 2))) ↔ \(formatTimecode(Double(hit.b * 2)))"
                ))
            }
        }

        let riskLabel: String = {
            if matches.contains(where: { $0.matchKind == "shazam_exact" }) { return "Duplicate Found" }
            if matches.contains(where: { $0.matchKind == "shazam_segment" }) { return "Shared Segment" }
            if matches.contains(where: { $0.matchKind == "internal_loop" }) { return "Loop Detected" }
            return "Unique"
        }()

        let engineLabel = tracks.contains(where: { $0.signatureByteCount > 0 })
            ? "ShazamKit · vDSP · CryptoKit"
            : "AVFoundation · vDSP · CryptoKit"

        var headline: String = {
            if tracks.count == 1, let t = tracks.first {
                let sigStr = t.signatureByteCount > 0
                    ? "\(t.signatureByteCount.formatted())B .shazamsignature"
                    : "SHA-256 \(t.fileSHA256Short)"
                return korean
                    ? "\(t.filename) 음향 지문 생성 완료 (\(sigStr)) · 반복 구간 \(matches.count)개"
                    : "Fingerprinted \(t.filename) (\(sigStr)) · \(matches.count) repeated motif(s)"
            }
            return korean
                ? "\(tracks.count)개 트랙 ShazamKit 교차 분석 · 일치 \(shazamMatchCount)건, 유사 \(matches.count - shazamMatchCount)건"
                : "Cross-matched \(tracks.count) tracks with ShazamKit · \(shazamMatchCount) acoustic match(es)"
        }()
        var tips = [
            korean ? "원본 증명용 .shazamsignature 바이너리 파일을 원탭으로 저장할 수 있습니다." : "Export the native .shazamsignature file for Apple ShazamKit custom catalogs.",
            korean ? "일치 항목을 탭하면 해당 타임코드로 즉시 이동해 청음할 수 있습니다." : "Tap any detected match or loop to audition from that exact timecode."
        ]

        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            let tSummary = tracks.prefix(5).map { "\($0.filename)(rms:\($0.rmsDBFS)dB, crest:\($0.crestFactorDB)dB, warmth:\($0.warmthPercent)%)" }.joined(separator: "; ")
            let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(instructions: "You are an audio mastering & forensic analyst. Respond concisely in \(korean ? "Korean" : "English").")
            if let narrative = try? await session.respond(
                to: "Tracks(\(tracks.count)): \(tSummary). Shazam matches: \(shazamMatchCount). Total flags: \(matches.count). Status: \(riskLabel).",
                generating: SiriusAudioIDNarrative.self,
                options: GenerationOptions(samplingMode: .greedy)
            ).content {
                if !narrative.headline.isEmpty { headline = narrative.headline }
                if !narrative.tips.isEmpty { tips = Array(narrative.tips.prefix(3)) }
            }
        }
        #endif

        let baseName = URL(fileURLWithPath: tracks[0].filename).deletingPathExtension().lastPathComponent
        let doc = StudioAudioIDDocument(
            schemaVersion: 1,
            title: korean ? "ShazamKit 어쿠스틱 ID" : "ShazamKit Acoustic ID",
            sourceLabel: tracks.count == 1 ? tracks[0].filename : "\(tracks.count) tracks",
            engineLabel: engineLabel,
            accentHex: "#06B6D4",
            secondaryHex: "#6366F1",
            totalTracks: tracks.count,
            shazamMatchCount: shazamMatchCount,
            duplicateRiskLabel: riskLabel,
            headline: headline,
            tips: tips,
            tracks: tracks,
            matches: matches,
            similarityMatrix: simMatrix
        )

        let out = try writeEncodedJSON(doc, baseName: baseName, compoundSuffix: "audioid")
        return StudioSiriusEngineResult(output: out, summaryText: headline, companionText: nil)
    }
}
