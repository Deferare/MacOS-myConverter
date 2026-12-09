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
#if canImport(Speech)
import Speech
#endif
#if canImport(TabularData)
import TabularData
#endif
#if canImport(Vision)
import Vision
#endif
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Studio Polaris Engine Errors

nonisolated enum StudioPolarisEngineError: LocalizedError, Sendable {
    case tableForgeFailed
    case speechDiarizeFailed
    case relightStudioFailed
    case exifForensicsFailed
    case spatialStageFailed

    var errorDescription: String? {
        switch self {
        case .tableForgeFailed:
            String(localized: "Unable to extract structured table data from the attached document or image.")
        case .speechDiarizeFailed:
            String(localized: "Unable to analyze speech and speaker turns from the attached audio or video.")
        case .relightStudioFailed:
            String(localized: "Unable to build the Vision + CoreImage Relight Studio for this image.")
        case .exifForensicsFailed:
            String(localized: "Unable to inspect camera telemetry and metadata for this file.")
        case .spatialStageFailed:
            String(localized: "Unable to construct the 3D AVAudioEnvironmentNode spatial soundstage.")
        }
    }
}

// MARK: - Shared Result Type

nonisolated struct StudioPolarisEngineResult: Sendable {
    let output: StudioOutputFile
    let summaryText: String
    let companionText: String?
}

// MARK: - 1. Live Vision Document & Table Forge (.tableforge.json)

nonisolated struct StudioTableForgeColumn: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let dataType: String // "text", "number", "currency", "date"
    let sum: Double?
    let average: Double?
    let nonEmptyCount: Int
}

nonisolated struct StudioTableForgeDocument: Codable, Sendable {
    let schemaVersion: Int
    let title: String
    let subtitle: String
    let sourceFilename: String
    let extractionEngine: String
    let headers: [String]
    let rows: [[String]]
    let columns: [StudioTableForgeColumn]
    let totalRowCount: Int
    let totalColumnCount: Int
    let insights: [String]
    let previewImageBase64: String?
    let accentHex: String
    let secondaryHex: String
}

// MARK: - 2. On-Device Speech Diarization & Transcript Lab (.diarize.json)

nonisolated struct StudioDiarizeSpeaker: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let label: String
    let roleHint: String
    let colorHex: String
    let totalSeconds: Double
    let sharePercent: Int
    let turnCount: Int
}

nonisolated struct StudioDiarizeSegment: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let speakerId: String
    let startSeconds: Double
    let endSeconds: Double
    let text: String
    let energyLevel: Double // 0...1
    let pitchHz: Double
}

nonisolated struct StudioDiarizeChapter: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let startSeconds: Double
}

nonisolated struct StudioDiarizeDocument: Codable, Sendable {
    let schemaVersion: Int
    let title: String
    let subtitle: String
    let sourceFilename: String
    let sourcePath: String?
    let durationSeconds: Double
    let engineBadge: String
    let speakers: [StudioDiarizeSpeaker]
    let segments: [StudioDiarizeSegment]
    let chapters: [StudioDiarizeChapter]
    let waveformPeaks: [Double]
    let keyTakeaways: [String]
    let accentHex: String
    let secondaryHex: String
}

// MARK: - 3. Neural Photo Relight & Depth Bokeh Studio (.relight.json)

nonisolated struct StudioRelightPreset: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let lightX: Double // 0...1 normalized
    let lightY: Double // 0...1 normalized
    let intensity: Double // 0...1
    let bokehRadius: Double // 0...28
    let warmth: Double // -1...1
    let rimGlow: Double // 0...1
    let tintHex: String
}

nonisolated struct StudioRelightDocument: Codable, Sendable {
    let schemaVersion: Int
    let title: String
    let subtitle: String
    let sourceFilename: String
    let sourcePath: String?
    let imageWidth: Int
    let imageHeight: Int
    let hasSubjectMask: Bool
    let previewBase64: String
    let maskBase64: String?
    let presets: [StudioRelightPreset]
    let directorNote: String
    let accentHex: String
    let secondaryHex: String
}

// MARK: - 4. Media Authenticity, EXIF Forensics & Privacy Scrub Lab (.exiflab.json)

nonisolated struct StudioExifTelemetryItem: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let group: String // "Camera", "Optical", "Color", "Location", "File"
    let label: String
    let value: String
    let isPrivacySensitive: Bool
}

nonisolated struct StudioExifForensicsDocument: Codable, Sendable {
    let schemaVersion: Int
    let title: String
    let subtitle: String
    let sourceFilename: String
    let sourcePath: String?
    let mediaKind: String // "photo", "video", "audio", "document"
    let fileSizeBytes: Int64
    let sha256Hex: String
    let cameraModel: String?
    let lensModel: String?
    let aperture: String?
    let shutterSpeed: String?
    let isoValue: String?
    let focalLength: String?
    let dimensionsText: String?
    let colorProfile: String?
    let hasHDRGainMap: Bool
    let captureDateText: String?
    let softwareTrail: String?
    let gpsLatitude: Double?
    let gpsLongitude: Double?
    let privacyRiskScore: Int // 0...100
    let privacyFindings: [String]
    let authenticityVerdict: String
    let telemetry: [StudioExifTelemetryItem]
    let previewImageBase64: String?
    let accentHex: String
    let secondaryHex: String
}

// MARK: - 5. Interactive Spatial Audio 3D Soundstage & Binaural Mixer (.spatialstage.json)

nonisolated struct StudioSpatialSourceNode: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let label: String
    let filename: String
    let sourcePath: String?
    let durationSeconds: Double
    let x: Double // -1...1 (left...right)
    let z: Double // -1...1 (front...back; negative is front)
    let elevation: Double // -0.5...0.5
    let gain: Double // 0...1.2
    let colorHex: String
    let rmsLevel: Double
    let brightnessHz: Double
}

nonisolated struct StudioSpatialRoomPreset: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let reverbWetDry: Double // 0...100
    let reverbKind: String // "smallRoom", "mediumHall", "cathedral", "plate"
    let description: String
}

nonisolated struct StudioSpatialStageDocument: Codable, Sendable {
    let schemaVersion: Int
    let title: String
    let subtitle: String
    let nodes: [StudioSpatialSourceNode]
    let roomPresets: [StudioSpatialRoomPreset]
    let defaultPresetId: String
    let acousticSummary: String
    let accentHex: String
    let secondaryHex: String
}

// MARK: - FoundationModels @Generable Schemas

#if canImport(FoundationModels)
@available(macOS 26.0, iOS 26.0, *)
@Generable
private struct PolarisTableForgeBrief {
    @Guide(description: "Concise 2-5 word title for this extracted table.")
    var title: String
    @Guide(description: "One-line summary describing what the table represents.")
    var subtitle: String
    @Guide(description: "2 to 3 crisp, actionable insights about totals, trends, or anomalies.", .count(2...3))
    var insights: [String]
}

@available(macOS 26.0, iOS 26.0, *)
@Generable
private struct PolarisDiarizeBrief {
    @Guide(description: "Concise 2-5 word title for this conversation or recording.")
    var title: String
    @Guide(description: "One-line summary of the speaker dynamics and topic.")
    var subtitle: String
    @Guide(description: "2 to 3 short key takeaways or action highlights.", .count(2...3))
    var keyTakeaways: [String]
}

@available(macOS 26.0, iOS 26.0, *)
@Generable
private struct PolarisRelightBrief {
    @Guide(description: "Short studio lighting title, 2-4 words.")
    var title: String
    @Guide(description: "One-line photographic lighting note tailored to this subject.")
    var directorNote: String
}

@available(macOS 26.0, iOS 26.0, *)
@Generable
private struct PolarisExifBrief {
    @Guide(description: "Concise 2-4 word forensic verdict, e.g. 'Original Camera Capture' or 'Edited Export'.")
    var authenticityVerdict: String
    @Guide(description: "One-line summary of optical characteristics and privacy posture.")
    var subtitle: String
}

@available(macOS 26.0, iOS 26.0, *)
@Generable
private struct PolarisSpatialBrief {
    @Guide(description: "Short evocative soundstage title, 2-4 words.")
    var title: String
    @Guide(description: "One-line acoustic staging recommendation for 3D HRTF playback.")
    var acousticSummary: String
}
#endif

// MARK: - Studio Polaris Apple Engines

nonisolated enum StudioPolarisAppleEngines {

    // MARK: - Shared Helpers

    private static let ciContext: CIContext = {
        CIContext(options: [.useSoftwareRenderer: false, .cacheIntermediates: false])
    }()

    private static func prefersKorean(topic: String?, sampleText: String = "") -> Bool {
        let combined = "\(topic ?? "") \(sampleText)"
        if combined.unicodeScalars.contains(where: { (0xAC00...0xD7A3).contains($0.value) }) {
            return true
        }
        return Locale.preferredLanguages.first?.lowercased().hasPrefix("ko") == true
    }

    private static func makeTempOutputURL(baseName: String, ext: String) -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("StudioPolaris", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let sanitized = baseName
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let stem = sanitized.isEmpty ? "StudioOutput" : String(sanitized.prefix(48))
        let unique = String(UUID().uuidString.prefix(6)).lowercased()
        return dir.appendingPathComponent("\(stem)-\(unique).\(ext)")
    }

    private static func makeOutputFile(url: URL, displayFilename: String) -> StudioOutputFile {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))
        let size = (attrs?[.size] as? NSNumber)?.int64Value
        let ext = url.pathExtension.lowercased()
        return StudioOutputFile(
            url: url,
            filename: displayFilename,
            sizeBytes: size,
            fileExtension: ext
        )
    }

    private static func writeEncodedJSON<T: Encodable>(
        _ value: T,
        baseName: String,
        compoundExt: String
    ) throws -> StudioOutputFile {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(value)
        let url = makeTempOutputURL(baseName: baseName, ext: compoundExt)
        try data.write(to: url, options: .atomic)
        return makeOutputFile(url: url, displayFilename: url.lastPathComponent)
    }

    private static func loadCGImage(from url: URL, maxPixelSize: Int = 1440) -> CGImage? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let ext = url.pathExtension.lowercased()
        if ext == "pdf", let pdf = PDFDocument(url: url), let page = pdf.page(at: 0) {
            let bounds = page.bounds(for: .mediaBox)
            let scale = min(CGFloat(maxPixelSize) / max(bounds.width, 1), CGFloat(maxPixelSize) / max(bounds.height, 1), 2.5)
            let w = max(64, Int(bounds.width * scale))
            let h = max(64, Int(bounds.height * scale))
            let cs = CGColorSpaceCreateDeviceRGB()
            guard let ctx = CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return nil }
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.scaleBy(x: scale, y: scale)
            page.draw(with: .mediaBox, to: ctx)
            return ctx.makeImage()
        }

        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary)
            ?? CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private static func encodeCGImageJPEG(_ image: CGImage, quality: CGFloat = 0.78) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    private static func encodeCGImagePNG(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data as CFMutableData, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    private static func formatTimecode(_ seconds: Double) -> String {
        let clamped = max(0, seconds)
        let mins = Int(clamped) / 60
        let secs = Int(clamped) % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    private static func formatSRTTimestamp(_ seconds: Double) -> String {
        let totalMs = max(0, Int((seconds * 1000.0).rounded()))
        let hrs = totalMs / 3_600_000
        let mins = (totalMs % 3_600_000) / 60_000
        let secs = (totalMs % 60_000) / 1000
        let ms = totalMs % 1000
        return String(format: "%02d:%02d:%02d,%03d", hrs, mins, secs, ms)
    }

    // MARK: - 1. Live Vision Document & Table Forge (.tableforge.json)

    static func parseTableForge(from data: Data) -> StudioTableForgeDocument? {
        try? JSONDecoder().decode(StudioTableForgeDocument.self, from: data)
    }

    static func exportTableCSV(headers: [String], rows: [[String]], baseName: String) throws -> URL {
        func escape(_ cell: String) -> String {
            if cell.contains(",") || cell.contains("\"") || cell.contains("\n") {
                return "\"\(cell.replacingOccurrences(of: "\"", with: "\"\""))\""
            }
            return cell
        }
        var lines: [String] = []
        if !headers.isEmpty {
            lines.append(headers.map(escape).joined(separator: ","))
        }
        for row in rows {
            lines.append(row.map(escape).joined(separator: ","))
        }
        let csv = lines.joined(separator: "\n")
        let url = makeTempOutputURL(baseName: baseName, ext: "csv")
        try csv.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    static func generateTableMarkdown(headers: [String], rows: [[String]], title: String) -> String {
        guard !headers.isEmpty else { return "# \(title)\n" }
        var lines: [String] = ["# \(title)", ""]
        lines.append("| " + headers.joined(separator: " | ") + " |")
        lines.append("| " + headers.map { _ in "---" }.joined(separator: " | ") + " |")
        for row in rows {
            let padded = (0..<headers.count).map { idx in
                idx < row.count ? row[idx].replacingOccurrences(of: "|", with: "\\|") : ""
            }
            lines.append("| " + padded.joined(separator: " | ") + " |")
        }
        return lines.joined(separator: "\n")
    }

    private static func parseNumericValue(_ raw: String) -> (Double, Bool)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let isCurrency = trimmed.contains("$") || trimmed.contains("₩") || trimmed.contains("€") || trimmed.contains("¥") || trimmed.contains("£")
        let cleaned = trimmed
            .replacingOccurrences(of: "$", with: "")
            .replacingOccurrences(of: "₩", with: "")
            .replacingOccurrences(of: "€", with: "")
            .replacingOccurrences(of: "¥", with: "")
            .replacingOccurrences(of: "£", with: "")
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "%", with: "")
            .trimmingCharacters(in: .whitespaces)
        if let val = Double(cleaned), val.isFinite {
            return (val, isCurrency)
        }
        return nil
    }

    private static func buildColumnStats(headers: [String], rows: [[String]]) -> [StudioTableForgeColumn] {
        headers.enumerated().map { colIdx, name in
            var numericValues: [Double] = []
            var currencyHits = 0
            var nonEmpty = 0
            for row in rows {
                guard colIdx < row.count else { continue }
                let cell = row[colIdx].trimmingCharacters(in: .whitespacesAndNewlines)
                if !cell.isEmpty {
                    nonEmpty += 1
                    if let (val, isCurr) = parseNumericValue(cell) {
                        numericValues.append(val)
                        if isCurr { currencyHits += 1 }
                    }
                }
            }
            let isMostlyNumeric = nonEmpty > 0 && Double(numericValues.count) / Double(nonEmpty) >= 0.6
            let dataType: String = {
                if isMostlyNumeric {
                    return currencyHits > 0 ? "currency" : "number"
                }
                return "text"
            }()
            let sum = isMostlyNumeric ? numericValues.reduce(0, +) : nil
            let avg = isMostlyNumeric && !numericValues.isEmpty ? (sum ?? 0) / Double(numericValues.count) : nil
            return StudioTableForgeColumn(
                id: "col-\(colIdx)",
                name: name.isEmpty ? "Column \(colIdx + 1)" : name,
                dataType: dataType,
                sum: sum,
                average: avg,
                nonEmptyCount: nonEmpty
            )
        }
    }

    static func createOrInspectTableForge(
        _ urls: [URL],
        promptTopic: String?
    ) async throws -> StudioPolarisEngineResult {
        guard let firstURL = urls.first else {
            throw StudioPolarisEngineError.tableForgeFailed
        }
        let ko = prefersKorean(topic: promptTopic)

        // If already a .tableforge.json, open directly
        if firstURL.lastPathComponent.lowercased().hasSuffix(".tableforge.json") {
            let scoped = firstURL.startAccessingSecurityScopedResource()
            defer { if scoped { firstURL.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: firstURL), let existing = parseTableForge(from: data) {
                let out = makeOutputFile(url: firstURL, displayFilename: firstURL.lastPathComponent)
                return StudioPolarisEngineResult(
                    output: out,
                    summaryText: existing.subtitle,
                    companionText: generateTableMarkdown(headers: existing.headers, rows: existing.rows, title: existing.title)
                )
            }
        }

        let ext = firstURL.pathExtension.lowercased()
        var headers: [String] = []
        var rows: [[String]] = []
        var previewB64: String? = nil
        var engineName = "Apple Vision Grid OCR"

        if ["csv", "tsv", "txt"].contains(ext) {
            let scoped = firstURL.startAccessingSecurityScopedResource()
            defer { if scoped { firstURL.stopAccessingSecurityScopedResource() } }
            if let text = try? String(contentsOf: firstURL, encoding: .utf8) {
                engineName = "Apple TabularData Parser"
                let delimiter: Character = ext == "tsv" ? "\t" : (text.contains("\t") && !text.contains(",") ? "\t" : ",")
                let rawLines = text.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                let parsed = rawLines.prefix(250).map { line in
                    line.split(separator: delimiter, omittingEmptySubsequences: false).map {
                        $0.trimmingCharacters(in: CharacterSet(charactersIn: " \""))
                    }
                }
                if let first = parsed.first, !first.isEmpty {
                    headers = first
                    rows = Array(parsed.dropFirst())
                }
            }
        } else if let cgImage = loadCGImage(from: firstURL, maxPixelSize: 1600) {
            if let thumb = loadCGImage(from: firstURL, maxPixelSize: 640),
               let jpeg = encodeCGImageJPEG(thumb, quality: 0.72) {
                previewB64 = jpeg.base64EncodedString()
            }

            #if canImport(Vision)
            struct OCRBox {
                let text: String
                let minX: CGFloat
                let midY: CGFloat
                let height: CGFloat
            }
            var boxes: [OCRBox] = []
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.recognitionLanguages = ["ko-KR", "en-US", "ja-JP", "zh-Hans"]
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            try? handler.perform([request])
            if let observations = request.results {
                for obs in observations {
                    guard let top = obs.topCandidates(1).first else { continue }
                    let cleaned = top.string.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !cleaned.isEmpty else { continue }
                    let box = obs.boundingBox
                    // Vision origin is bottom-left; flip Y to top-down
                    let topMidY = 1.0 - box.midY
                    boxes.append(OCRBox(text: cleaned, minX: box.minX, midY: topMidY, height: max(0.012, box.height)))
                }
            }

            if !boxes.isEmpty {
                // Sort top-to-bottom, cluster into rows
                let sortedY = boxes.sorted { $0.midY < $1.midY }
                var rowGroups: [[OCRBox]] = []
                for box in sortedY {
                    if var last = rowGroups.last,
                       let anchor = last.first,
                       abs(box.midY - anchor.midY) <= max(anchor.height, box.height) * 0.72 {
                        last.append(box)
                        rowGroups[rowGroups.count - 1] = last
                    } else {
                        rowGroups.append([box])
                    }
                }

                // Sort each row left-to-right and determine column anchors
                let sortedRows = rowGroups.map { $0.sorted { $0.minX < $1.minX } }
                let maxCols = min(10, max(2, sortedRows.map(\.count).max() ?? 2))

                // Build column x-centers from rows with >= 2 items
                let xSamples: [CGFloat] = sortedRows.flatMap { $0.map(\.minX) }.sorted()
                var anchors: [CGFloat] = []
                if !xSamples.isEmpty {
                    let step = max(1, xSamples.count / maxCols)
                    for i in stride(from: 0, to: xSamples.count, by: step) {
                        let x = xSamples[i]
                        if anchors.allSatisfy({ abs($0 - x) > 0.085 }) {
                            anchors.append(x)
                        }
                    }
                }
                if anchors.isEmpty { anchors = [0.05, 0.55] }
                let colCount = min(maxCols, max(2, anchors.count))

                var grid: [[String]] = []
                for group in sortedRows {
                    var rowCells = Array(repeating: "", count: colCount)
                    if group.count == colCount {
                        for (idx, item) in group.enumerated() {
                            rowCells[idx] = item.text
                        }
                    } else {
                        for item in group {
                            var bestCol = 0
                            var bestDist = CGFloat.greatestFiniteMagnitude
                            for c in 0..<colCount {
                                let d = abs(item.minX - anchors[c])
                                if d < bestDist {
                                    bestDist = d
                                    bestCol = c
                                }
                            }
                            if rowCells[bestCol].isEmpty {
                                rowCells[bestCol] = item.text
                            } else {
                                rowCells[bestCol] += " " + item.text
                            }
                        }
                    }
                    if rowCells.contains(where: { !$0.isEmpty }) {
                        grid.append(rowCells)
                    }
                }

                if let firstRow = grid.first {
                    let looksLikeHeader = firstRow.allSatisfy { parseNumericValue($0) == nil }
                    if looksLikeHeader && grid.count >= 2 {
                        headers = firstRow.enumerated().map { idx, val in
                            val.isEmpty ? (ko ? "열 \(idx + 1)" : "Column \(idx + 1)") : val
                        }
                        rows = Array(grid.dropFirst())
                    } else {
                        headers = (0..<colCount).map { ko ? "열 \($0 + 1)" : "Column \($0 + 1)" }
                        rows = grid
                    }
                }
            }
            #endif
        }

        if headers.isEmpty {
            headers = ko ? ["항목", "내용"] : ["Item", "Value"]
            rows = [[firstURL.lastPathComponent, ko ? "텍스트 표를 감지하지 못했습니다" : "No tabular text detected"]]
        }

        // Normalize row widths
        let normalizedRows = rows.map { row -> [String] in
            if row.count == headers.count { return row }
            if row.count > headers.count { return Array(row.prefix(headers.count)) }
            return row + Array(repeating: "", count: headers.count - row.count)
        }

        let columns = buildColumnStats(headers: headers, rows: normalizedRows)
        var title = ko ? "라이브 표 추출" : "Live Table Forge"
        var subtitle = ko
            ? "\(normalizedRows.count)행 × \(headers.count)열 · \(engineName)"
            : "\(normalizedRows.count) rows × \(headers.count) cols · \(engineName)"
        var insights: [String] = []
        for col in columns where col.sum != nil {
            if let s = col.sum, let a = col.average {
                insights.append(
                    ko
                    ? "\(col.name): 합계 \(String(format: "%.2f", s)) · 평균 \(String(format: "%.2f", a))"
                    : "\(col.name): Sum \(String(format: "%.2f", s)) · Avg \(String(format: "%.2f", a))"
                )
            }
        }
        if insights.isEmpty {
            insights = [
                ko ? "셀을 탭해 직접 수정하고 CSV로 즉시 내보낼 수 있습니다." : "Tap any cell to edit inline and export clean CSV immediately."
            ]
        }

        #if canImport(FoundationModels)
        if #available(macOS 26.0, iOS 26.0, *),
           SystemLanguageModel.default.isAvailable {
            let sampleLines = ([headers.joined(separator: " | ")] + normalizedRows.prefix(8).map { $0.joined(separator: " | ") }).joined(separator: "\n")
            let prompt = """
            Analyze this extracted table from \(firstURL.lastPathComponent).
            Respond in \(ko ? "Korean" : "English").
            Table sample:
            \(String(sampleLines.prefix(900)))
            """
            if let resp = try? await StudioOnDeviceModelProvider.makePermissiveLocalSession().respond(to: prompt, generating: PolarisTableForgeBrief.self) {
                if !resp.content.title.trimmingCharacters(in: .whitespaces).isEmpty {
                    title = resp.content.title
                }
                if !resp.content.subtitle.trimmingCharacters(in: .whitespaces).isEmpty {
                    subtitle = resp.content.subtitle
                }
                if !resp.content.insights.isEmpty {
                    insights = resp.content.insights
                }
            }
        }
        #endif

        let doc = StudioTableForgeDocument(
            schemaVersion: 1,
            title: title,
            subtitle: subtitle,
            sourceFilename: firstURL.lastPathComponent,
            extractionEngine: engineName,
            headers: headers,
            rows: normalizedRows,
            columns: columns,
            totalRowCount: normalizedRows.count,
            totalColumnCount: headers.count,
            insights: insights,
            previewImageBase64: previewB64,
            accentHex: "#0EA5E9",
            secondaryHex: "#14B8A6"
        )
        let out = try writeEncodedJSON(doc, baseName: "\(firstURL.deletingPathExtension().lastPathComponent)-table", compoundExt: "tableforge.json")
        return StudioPolarisEngineResult(
            output: out,
            summaryText: subtitle,
            companionText: generateTableMarkdown(headers: headers, rows: normalizedRows, title: title)
        )
    }

    // MARK: - 2. On-Device Speech Diarization & Transcript Lab (.diarize.json)

    static func parseDiarize(from data: Data) -> StudioDiarizeDocument? {
        try? JSONDecoder().decode(StudioDiarizeDocument.self, from: data)
    }

    static func exportDiarizeSRT(doc: StudioDiarizeDocument, customNames: [String: String]) throws -> URL {
        let nameMap: [String: String] = Dictionary(uniqueKeysWithValues: doc.speakers.map { sp in
            (sp.id, customNames[sp.id]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? customNames[sp.id]! : sp.label)
        })
        var blocks: [String] = []
        for (idx, seg) in doc.segments.enumerated() {
            let speaker = nameMap[seg.speakerId] ?? seg.speakerId
            blocks.append("""
            \(idx + 1)
            \(formatSRTTimestamp(seg.startSeconds)) --> \(formatSRTTimestamp(seg.endSeconds))
            [\(speaker)] \(seg.text)
            """)
        }
        let srt = blocks.joined(separator: "\n\n")
        let url = makeTempOutputURL(baseName: "\(doc.title)-diarized", ext: "srt")
        try srt.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    static func generateDiarizeMarkdown(doc: StudioDiarizeDocument, customNames: [String: String]) -> String {
        let nameMap: [String: String] = Dictionary(uniqueKeysWithValues: doc.speakers.map { sp in
            (sp.id, customNames[sp.id]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? customNames[sp.id]! : sp.label)
        })
        var lines: [String] = ["# \(doc.title)", doc.subtitle, ""]
        for seg in doc.segments {
            let speaker = nameMap[seg.speakerId] ?? seg.speakerId
            lines.append("- **[\(formatTimecode(seg.startSeconds))] \(speaker)**: \(seg.text)")
        }
        return lines.joined(separator: "\n")
    }

    private static func extractMonoPCM16k(from url: URL) async throws -> (samples: [Float], sampleRate: Double, duration: Double) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let asset = AVURLAsset(url: url)
        let durationCM = try await asset.load(.duration)
        let duration = max(0.1, CMTimeGetSeconds(durationCM))
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        guard let track = audioTracks.first else {
            throw StudioPolarisEngineError.speechDiarizeFailed
        }

        let reader = try AVAssetReader(asset: asset)
        let sampleRate: Double = 16_000
        let outputSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
        reader.add(output)
        guard reader.startReading() else {
            throw StudioPolarisEngineError.speechDiarizeFailed
        }

        var samples: [Float] = []
        let maxSamples = Int(sampleRate * 600) // Cap at 10 minutes for responsive on-device analysis
        while let buffer = output.copyNextSampleBuffer() {
            if samples.count >= maxSamples { break }
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            var length = 0
            var dataPtr: UnsafeMutablePointer<Int8>?
            if CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &dataPtr) == kCMBlockBufferNoErr,
               let ptr = dataPtr, length >= 4 {
                let count = length / 4
                ptr.withMemoryRebound(to: Float.self, capacity: count) { floatPtr in
                    let buf = UnsafeBufferPointer(start: floatPtr, count: count)
                    samples.append(contentsOf: buf)
                }
            }
        }
        guard !samples.isEmpty else {
            throw StudioPolarisEngineError.speechDiarizeFailed
        }
        return (samples, sampleRate, duration)
    }

    private static func recognizeSpeechSegments(from url: URL, ko: Bool) async -> [(start: Double, end: Double, text: String)] {
        #if canImport(Speech)
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else { return [] }
        let locale = Locale(identifier: ko ? "ko-KR" : "en-US")
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else { return [] }
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        request.shouldReportPartialResults = false

        return await withCheckedContinuation { continuation in
            final class SpeechResumeBox: @unchecked Sendable {
                private let lock = NSLock()
                private var resumed = false
                var task: SFSpeechRecognitionTask?
                func finish(with value: [(start: Double, end: Double, text: String)], using cont: CheckedContinuation<[(start: Double, end: Double, text: String)], Never>) {
                    lock.lock()
                    defer { lock.unlock() }
                    guard !resumed else { return }
                    resumed = true
                    task?.cancel()
                    task = nil
                    cont.resume(returning: value)
                }
            }
            let box = SpeechResumeBox()
            box.task = recognizer.recognitionTask(with: request) { result, error in
                if let result, result.isFinal {
                    let words = result.bestTranscription.segments
                    var phrases: [(start: Double, end: Double, text: String)] = []
                    var curStart: Double?
                    var curEnd: Double = 0
                    var curWords: [String] = []
                    for w in words {
                        let s = w.timestamp
                        let e = w.timestamp + max(0.08, w.duration)
                        if let prevStart = curStart, (s - curEnd > 0.65 || (e - prevStart) > 8.0) {
                            phrases.append((prevStart, curEnd, curWords.joined(separator: " ")))
                            curStart = s
                            curEnd = e
                            curWords = [w.substring]
                        } else {
                            if curStart == nil { curStart = s }
                            curEnd = e
                            curWords.append(w.substring)
                        }
                    }
                    if let st = curStart, !curWords.isEmpty {
                        phrases.append((st, curEnd, curWords.joined(separator: " ")))
                    }
                    box.finish(with: phrases, using: continuation)
                } else if error != nil {
                    box.finish(with: [], using: continuation)
                }
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 12.0) {
                box.finish(with: [], using: continuation)
            }
        }
        #else
        return []
        #endif
    }

    static func createOrInspectSpeechDiarize(
        _ urls: [URL],
        promptTopic: String?
    ) async throws -> StudioPolarisEngineResult {
        guard let firstURL = urls.first else {
            throw StudioPolarisEngineError.speechDiarizeFailed
        }
        let ko = prefersKorean(topic: promptTopic)

        if firstURL.lastPathComponent.lowercased().hasSuffix(".diarize.json") {
            let scoped = firstURL.startAccessingSecurityScopedResource()
            defer { if scoped { firstURL.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: firstURL), let existing = parseDiarize(from: data) {
                let out = makeOutputFile(url: firstURL, displayFilename: firstURL.lastPathComponent)
                return StudioPolarisEngineResult(
                    output: out,
                    summaryText: existing.subtitle,
                    companionText: generateDiarizeMarkdown(doc: existing, customNames: [:])
                )
            }
        }

        let (samples, sr, duration) = try await extractMonoPCM16k(from: firstURL)

        // Compute 64 waveform peaks for Liquid Glass scrub timeline
        let peakCount = 64
        let binSize = max(1, samples.count / peakCount)
        var waveformPeaks: [Double] = []
        for i in 0..<peakCount {
            let start = i * binSize
            let end = min(samples.count, start + binSize)
            guard start < end else { waveformPeaks.append(0.05); continue }
            var rms: Float = 0
            samples[start..<end].withUnsafeBufferPointer { buf in
                if let base = buf.baseAddress {
                    vDSP_rmsqv(base, 1, &rms, vDSP_Length(buf.count))
                }
            }
            waveformPeaks.append(min(1.0, max(0.04, Double(rms) * 3.8)))
        }

        // Try on-device Speech recognition first; fall back to vDSP VAD utterance detection
        let speechPhrases = await recognizeSpeechSegments(from: firstURL, ko: ko)
        let hasLiveSpeech = !speechPhrases.isEmpty

        struct RawTurn {
            let start: Double
            let end: Double
            let text: String
            let energy: Double
            let pitchHz: Double
            let zcr: Double
        }

        func acousticFeatures(startSec: Double, endSec: Double) -> (energy: Double, pitchHz: Double, zcr: Double) {
            let sIdx = max(0, min(samples.count - 1, Int(startSec * sr)))
            let eIdx = max(sIdx + 1, min(samples.count, Int(endSec * sr)))
            let slice = Array(samples[sIdx..<eIdx])
            guard slice.count > 16 else { return (0.2, 160, 0.05) }
            var rms: Float = 0
            vDSP_rmsqv(slice, 1, &rms, vDSP_Length(slice.count))
            var crossings = 0
            for i in 1..<slice.count {
                if (slice[i] >= 0 && slice[i - 1] < 0) || (slice[i] < 0 && slice[i - 1] >= 0) {
                    crossings += 1
                }
            }
            let zcr = Double(crossings) / Double(slice.count)
            // Estimate rough fundamental / spectral timbre proxy from zero-crossing & energy
            let estimatedPitch = max(85.0, min(340.0, zcr * sr * 0.42))
            return (min(1.0, Double(rms) * 4.0), estimatedPitch, zcr)
        }

        var rawTurns: [RawTurn] = []
        if hasLiveSpeech {
            for p in speechPhrases {
                let f = acousticFeatures(startSec: p.start, endSec: p.end)
                rawTurns.append(RawTurn(start: p.start, end: p.end, text: p.text, energy: f.energy, pitchHz: f.pitchHz, zcr: f.zcr))
            }
        } else {
            // VAD chunking in 0.5s frames
            let frameLen = Int(sr * 0.5)
            let frameCount = max(1, samples.count / frameLen)
            var frameRMS: [Float] = []
            for i in 0..<frameCount {
                let s = i * frameLen
                let e = min(samples.count, s + frameLen)
                var r: Float = 0
                samples[s..<e].withUnsafeBufferPointer { buf in
                    if let base = buf.baseAddress {
                        vDSP_rmsqv(base, 1, &r, vDSP_Length(buf.count))
                    }
                }
                frameRMS.append(r)
            }
            let avgRMS = frameRMS.reduce(0, +) / Float(max(1, frameRMS.count))
            let threshold = max(0.012, avgRMS * 0.45)

            var activeStart: Int? = nil
            for i in 0..<frameCount {
                let active = frameRMS[i] >= threshold
                if active && activeStart == nil {
                    activeStart = i
                } else if (!active || i == frameCount - 1 || (activeStart != nil && (i - activeStart!) >= 14)), let st = activeStart {
                    let endIdx = active ? i + 1 : i
                    if endIdx > st {
                        let startSec = Double(st) * 0.5
                        let endSec = min(duration, Double(endIdx) * 0.5)
                        let f = acousticFeatures(startSec: startSec, endSec: endSec)
                        let placeholder = ko
                            ? "음성 발화 구간 (\(String(format: "%.1f", endSec - startSec))초 · ~\(Int(f.pitchHz))Hz)"
                            : "Voice turn (\(String(format: "%.1f", endSec - startSec))s · ~\(Int(f.pitchHz))Hz)"
                        rawTurns.append(RawTurn(start: startSec, end: endSec, text: placeholder, energy: f.energy, pitchHz: f.pitchHz, zcr: f.zcr))
                    }
                    activeStart = nil
                }
            }
            if rawTurns.isEmpty {
                let f = acousticFeatures(startSec: 0, endSec: duration)
                rawTurns.append(RawTurn(
                    start: 0,
                    end: duration,
                    text: ko ? "전체 오디오 세그먼트" : "Full audio segment",
                    energy: f.energy,
                    pitchHz: f.pitchHz,
                    zcr: f.zcr
                ))
            }
        }

        // Cluster turns into 2 speakers (or 1 if very short / uniform pitch) using pitch + ZCR median split
        let pitches = rawTurns.map(\.pitchHz).sorted()
        let pitchSpread = (pitches.last ?? 160) - (pitches.first ?? 160)
        let speakerCount = (rawTurns.count >= 2 && pitchSpread > 22) ? (rawTurns.count >= 6 && pitchSpread > 75 ? 3 : 2) : 1
        let q1 = pitches[pitches.count / max(1, speakerCount)]
        let q2 = pitches[min(pitches.count - 1, (pitches.count * 2) / max(1, speakerCount))]

        let paletteHex = ["#0EA5E9", "#F43F5E", "#8B5CF6", "#10B981"]
        var segments: [StudioDiarizeSegment] = []
        var speakerDurations: [String: Double] = [:]
        var speakerTurns: [String: Int] = [:]

        for (idx, turn) in rawTurns.enumerated() {
            let spIdx: Int
            if speakerCount == 1 {
                spIdx = 0
            } else if speakerCount == 2 {
                spIdx = turn.pitchHz < q1 ? 0 : 1
            } else {
                spIdx = turn.pitchHz < q1 ? 0 : (turn.pitchHz < q2 ? 1 : 2)
            }
            let spId = "spk-\(spIdx + 1)"
            let dur = max(0.2, turn.end - turn.start)
            speakerDurations[spId, default: 0] += dur
            speakerTurns[spId, default: 0] += 1
            segments.append(StudioDiarizeSegment(
                id: "seg-\(idx)",
                speakerId: spId,
                startSeconds: turn.start,
                endSeconds: turn.end,
                text: turn.text,
                energyLevel: turn.energy,
                pitchHz: turn.pitchHz
            ))
        }

        let totalTalk = max(0.1, speakerDurations.values.reduce(0, +))
        let speakers: [StudioDiarizeSpeaker] = (0..<speakerCount).compactMap { idx in
            let id = "spk-\(idx + 1)"
            let sec = speakerDurations[id] ?? 0
            guard sec > 0 || idx == 0 else { return nil }
            let pct = Int(((sec / totalTalk) * 100.0).rounded())
            return StudioDiarizeSpeaker(
                id: id,
                label: ko ? "화자 \(idx + 1)" : "Speaker \(idx + 1)",
                roleHint: idx == 0 ? (ko ? "주 발화자" : "Primary Voice") : (ko ? "대화 참여자" : "Participant"),
                colorHex: paletteHex[idx % paletteHex.count],
                totalSeconds: sec,
                sharePercent: pct,
                turnCount: speakerTurns[id] ?? 0
            )
        }

        // Chapters (divide timeline into up to 3 semantic markers)
        var chapters: [StudioDiarizeChapter] = []
        if let firstSeg = segments.first {
            chapters.append(StudioDiarizeChapter(id: "ch-0", title: ko ? "오프닝" : "Opening", startSeconds: firstSeg.startSeconds))
        }
        if segments.count >= 4 {
            let mid = segments[segments.count / 2]
            chapters.append(StudioDiarizeChapter(id: "ch-1", title: ko ? "핵심 논의" : "Core Discussion", startSeconds: mid.startSeconds))
        }
        if segments.count >= 6 {
            let lastThird = segments[(segments.count * 3) / 4]
            chapters.append(StudioDiarizeChapter(id: "ch-2", title: ko ? "마무리" : "Wrap-Up", startSeconds: lastThird.startSeconds))
        }

        var title = ko ? "화자 분리 대본 스튜디오" : "Speaker Diarization Lab"
        var subtitle = ko
            ? "\(speakers.count)명 화자 · \(segments.count)개 발화 · \(formatTimecode(duration))"
            : "\(speakers.count) speaker(s) · \(segments.count) turns · \(formatTimecode(duration))"
        var keyTakeaways = [
            ko ? "화자 배지를 탭해 이름을 직접 수정하고 SRT 자막으로 내보낼 수 있습니다." : "Tap any speaker pill to rename inline and export timestamped SRT."
        ]

        #if canImport(FoundationModels)
        if #available(macOS 26.0, iOS 26.0, *),
           SystemLanguageModel.default.isAvailable,
           hasLiveSpeech {
            let transcriptSample = segments.prefix(12).map { "[\($0.speakerId)] \($0.text)" }.joined(separator: "\n")
            let prompt = """
            Summarize this diarized conversation from \(firstURL.lastPathComponent).
            Respond in \(ko ? "Korean" : "English").
            Transcript:
            \(String(transcriptSample.prefix(1000)))
            """
            if let resp = try? await StudioOnDeviceModelProvider.makePermissiveLocalSession().respond(to: prompt, generating: PolarisDiarizeBrief.self) {
                if !resp.content.title.trimmingCharacters(in: .whitespaces).isEmpty { title = resp.content.title }
                if !resp.content.subtitle.trimmingCharacters(in: .whitespaces).isEmpty { subtitle = resp.content.subtitle }
                if !resp.content.keyTakeaways.isEmpty { keyTakeaways = resp.content.keyTakeaways }
            }
        }
        #endif

        let doc = StudioDiarizeDocument(
            schemaVersion: 1,
            title: title,
            subtitle: subtitle,
            sourceFilename: firstURL.lastPathComponent,
            sourcePath: firstURL.path(percentEncoded: false),
            durationSeconds: duration,
            engineBadge: hasLiveSpeech ? "Speech + vDSP Diarization" : "vDSP Acoustic Diarization",
            speakers: speakers,
            segments: segments,
            chapters: chapters,
            waveformPeaks: waveformPeaks,
            keyTakeaways: keyTakeaways,
            accentHex: "#F43F5E",
            secondaryHex: "#0EA5E9"
        )
        let out = try writeEncodedJSON(doc, baseName: "\(firstURL.deletingPathExtension().lastPathComponent)-diarize", compoundExt: "diarize.json")
        return StudioPolarisEngineResult(
            output: out,
            summaryText: subtitle,
            companionText: generateDiarizeMarkdown(doc: doc, customNames: [:])
        )
    }

    // MARK: - 3. Neural Photo Relight & Depth Bokeh Studio (.relight.json)

    static func parseRelight(from data: Data) -> StudioRelightDocument? {
        try? JSONDecoder().decode(StudioRelightDocument.self, from: data)
    }

    /// Real-time Metal-backed CoreImage relighting & depth bokeh pipeline shared by the live stage and full-res export.
    static func renderRelitImage(
        source: CGImage,
        mask: CGImage?,
        lightX: Double,
        lightY: Double,
        intensity: Double,
        bokehRadius: Double,
        warmth: Double,
        rimGlow: Double,
        tintRGB: (Double, Double, Double) = (1.0, 0.92, 0.80)
    ) -> CGImage? {
        let baseCI = CIImage(cgImage: source)
        let extent = baseCI.extent
        guard extent.width > 0, extent.height > 0 else { return source }

        // 1. Apply directional 3D spotlight & warmth to the image
        var lit = baseCI
        if let spot = CIFilter(name: "CISpotLight") {
            let lx = CGFloat(lightX) * extent.width
            let ly = (1.0 - CGFloat(lightY)) * extent.height
            let zHeight = max(extent.width, extent.height) * 0.45
            spot.setValue(lit, forKey: kCIInputImageKey)
            spot.setValue(CIVector(x: lx, y: ly, z: zHeight), forKey: "inputLightPosition")
            spot.setValue(CIVector(x: extent.midX, y: extent.midY, z: 0), forKey: "inputLightPointsAt")
            spot.setValue(NSNumber(value: 0.9 + intensity * 2.2), forKey: "inputBrightness")
            spot.setValue(NSNumber(value: 0.25), forKey: "inputConcentration")
            spot.setValue(CIColor(red: tintRGB.0, green: tintRGB.1, blue: tintRGB.2), forKey: "inputColor")
            if let spotOut = spot.outputImage?.cropped(to: extent) {
                // Blend spotlight gently with original to keep highlights natural
                if let blend = CIFilter(name: "CISourceOverCompositing") {
                    let alpha = max(0.0, min(0.72, intensity * 0.65))
                    let tintedSpot = spotOut.applyingFilter("CIColorMatrix", parameters: [
                        "inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(alpha))
                    ])
                    blend.setValue(tintedSpot, forKey: kCIInputImageKey)
                    blend.setValue(lit, forKey: kCIInputBackgroundImageKey)
                    if let out = blend.outputImage?.cropped(to: extent) {
                        lit = out
                    }
                }
            }
        }

        if abs(warmth) > 0.02, let temp = CIFilter(name: "CITemperatureAndTint") {
            temp.setValue(lit, forKey: kCIInputImageKey)
            temp.setValue(CIVector(x: 6500, y: 0), forKey: "inputNeutral")
            temp.setValue(CIVector(x: CGFloat(6500 - warmth * 1800), y: CGFloat(warmth * 12)), forKey: "inputTargetNeutral")
            if let out = temp.outputImage?.cropped(to: extent) {
                lit = out
            }
        }

        var composed = lit
        // 2. If Vision foreground subject mask is available, apply depth bokeh to background & rim glow to subject
        if let maskCG = mask {
            let rawMask = CIImage(cgImage: maskCG)
            let sx = extent.width / max(rawMask.extent.width, 1)
            let sy = extent.height / max(rawMask.extent.height, 1)
            let scaledMask = rawMask.transformed(by: CGAffineTransform(scaleX: sx, y: sy)).cropped(to: extent)

            var background = baseCI
            if bokehRadius > 0.5 {
                let blurred = baseCI
                    .clampedToExtent()
                    .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: bokehRadius])
                    .cropped(to: extent)
                // Darken background slightly to make relit subject pop
                background = blurred.applyingFilter("CIColorControls", parameters: [
                    kCIInputBrightnessKey: -0.06 * intensity,
                    kCIInputContrastKey: 1.04
                ])
            }

            if rimGlow > 0.05 {
                lit = lit.applyingFilter("CIBloom", parameters: [
                    kCIInputRadiusKey: 8.0 + rimGlow * 14.0,
                    kCIInputIntensityKey: rimGlow * 0.45
                ]).cropped(to: extent)
            }

            if let blendMask = CIFilter(name: "CIBlendWithMask") {
                blendMask.setValue(lit, forKey: kCIInputImageKey)
                blendMask.setValue(background, forKey: kCIInputBackgroundImageKey)
                blendMask.setValue(scaledMask, forKey: kCIInputMaskImageKey)
                if let out = blendMask.outputImage?.cropped(to: extent) {
                    composed = out
                }
            }
        } else if bokehRadius > 0.5 {
            // Graceful radial focus falloff when no foreground mask was detected
            if let vig = CIFilter(name: "CIVignette") {
                vig.setValue(composed, forKey: kCIInputImageKey)
                vig.setValue(NSNumber(value: min(1.8, bokehRadius / 12.0)), forKey: kCIInputIntensityKey)
                vig.setValue(NSNumber(value: 1.6), forKey: kCIInputRadiusKey)
                if let out = vig.outputImage?.cropped(to: extent) {
                    composed = out
                }
            }
        }

        return ciContext.createCGImage(composed, from: extent)
    }

    static func exportRelitPNG(
        doc: StudioRelightDocument,
        lightX: Double,
        lightY: Double,
        intensity: Double,
        bokehRadius: Double,
        warmth: Double,
        rimGlow: Double,
        tintRGB: (Double, Double, Double)
    ) throws -> URL {
        // Prefer full-resolution source file if still accessible, else decode embedded preview
        var sourceCG: CGImage? = nil
        if let path = doc.sourcePath {
            sourceCG = loadCGImage(from: URL(fileURLWithPath: path), maxPixelSize: 2400)
        }
        if sourceCG == nil, let data = Data(base64Encoded: doc.previewBase64),
           let src = CGImageSourceCreateWithData(data as CFData, nil) {
            sourceCG = CGImageSourceCreateImageAtIndex(src, 0, nil)
        }
        guard let cg = sourceCG else { throw StudioPolarisEngineError.relightStudioFailed }

        var maskCG: CGImage? = nil
        if let b64 = doc.maskBase64, let mData = Data(base64Encoded: b64),
           let mSrc = CGImageSourceCreateWithData(mData as CFData, nil) {
            maskCG = CGImageSourceCreateImageAtIndex(mSrc, 0, nil)
        }

        guard let rendered = renderRelitImage(
            source: cg,
            mask: maskCG,
            lightX: lightX,
            lightY: lightY,
            intensity: intensity,
            bokehRadius: bokehRadius,
            warmth: warmth,
            rimGlow: rimGlow,
            tintRGB: tintRGB
        ), let png = encodeCGImagePNG(rendered) else {
            throw StudioPolarisEngineError.relightStudioFailed
        }
        let outURL = makeTempOutputURL(baseName: "\(doc.title)-relit", ext: "png")
        try png.write(to: outURL, options: .atomic)
        return outURL
    }

    static func createOrInspectRelightStudio(
        _ urls: [URL],
        promptTopic: String?
    ) async throws -> StudioPolarisEngineResult {
        guard let firstURL = urls.first else {
            throw StudioPolarisEngineError.relightStudioFailed
        }
        let ko = prefersKorean(topic: promptTopic)

        if firstURL.lastPathComponent.lowercased().hasSuffix(".relight.json") {
            let scoped = firstURL.startAccessingSecurityScopedResource()
            defer { if scoped { firstURL.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: firstURL), let existing = parseRelight(from: data) {
                let out = makeOutputFile(url: firstURL, displayFilename: firstURL.lastPathComponent)
                return StudioPolarisEngineResult(output: out, summaryText: existing.subtitle, companionText: existing.directorNote)
            }
        }

        guard let previewCG = loadCGImage(from: firstURL, maxPixelSize: 960),
              let previewJPEG = encodeCGImageJPEG(previewCG, quality: 0.84) else {
            throw StudioPolarisEngineError.relightStudioFailed
        }

        var maskBase64: String? = nil
        #if canImport(Vision)
        if #available(macOS 14.0, iOS 17.0, *) {
            let request = VNGenerateForegroundInstanceMaskRequest()
            let handler = VNImageRequestHandler(cgImage: previewCG, options: [:])
            try? handler.perform([request])
            if let result = request.results?.first, !result.allInstances.isEmpty {
                if let maskPixelBuf = try? result.generateScaledMaskForImage(forInstances: result.allInstances, from: handler) {
                    let maskCI = CIImage(cvPixelBuffer: maskPixelBuf)
                    if let maskCG = ciContext.createCGImage(maskCI, from: maskCI.extent),
                       let maskPNG = encodeCGImagePNG(maskCG) {
                        maskBase64 = maskPNG.base64EncodedString()
                    }
                }
            }
        }
        #endif

        let presets: [StudioRelightPreset] = [
            StudioRelightPreset(
                id: "golden",
                name: ko ? "골든 아워" : "Golden Hour",
                lightX: 0.22, lightY: 0.24, intensity: 0.68, bokehRadius: 10, warmth: 0.42, rimGlow: 0.35, tintHex: "#FFB347"
            ),
            StudioRelightPreset(
                id: "rembrandt",
                name: ko ? "렘브란트 스튜디오" : "Rembrandt",
                lightX: 0.78, lightY: 0.22, intensity: 0.76, bokehRadius: 14, warmth: 0.14, rimGlow: 0.25, tintHex: "#FFF1DC"
            ),
            StudioRelightPreset(
                id: "neon",
                name: ko ? "네온 림 라이트" : "Neon Rim",
                lightX: 0.84, lightY: 0.34, intensity: 0.82, bokehRadius: 16, warmth: -0.35, rimGlow: 0.72, tintHex: "#38BDF8"
            ),
            StudioRelightPreset(
                id: "softbox",
                name: ko ? "소프트박스" : "Softbox",
                lightX: 0.50, lightY: 0.16, intensity: 0.48, bokehRadius: 7, warmth: 0.0, rimGlow: 0.18, tintHex: "#FFFFFF"
            )
        ]

        var title = ko ? "뉴럴 리라이트 스튜디오" : "Neural Relight Studio"
        var directorNote = ko
            ? "사진 위 조명 오브를 직접 드래그해 3D 광원 각도와 배경 보케를 실시간 조절하세요."
            : "Drag the virtual light orb directly across the photo to sculpt 3D lighting and depth bokeh in real time."

        #if canImport(FoundationModels)
        if #available(macOS 26.0, iOS 26.0, *),
           SystemLanguageModel.default.isAvailable {
            let prompt = """
            Give a short studio lighting title and 1-sentence lighting tip for photo '\(firstURL.lastPathComponent)' (subject mask detected: \(maskBase64 != nil)).
            Respond in \(ko ? "Korean" : "English").
            """
            if let resp = try? await StudioOnDeviceModelProvider.makePermissiveLocalSession().respond(to: prompt, generating: PolarisRelightBrief.self) {
                if !resp.content.title.trimmingCharacters(in: .whitespaces).isEmpty { title = resp.content.title }
                if !resp.content.directorNote.trimmingCharacters(in: .whitespaces).isEmpty { directorNote = resp.content.directorNote }
            }
        }
        #endif

        let subtitle = ko
            ? "\(previewCG.width)×\(previewCG.height) · \(maskBase64 != nil ? "Vision 피사체 분리 완료" : "글로벌 스튜디오 라이트")"
            : "\(previewCG.width)×\(previewCG.height) · \(maskBase64 != nil ? "Vision Subject Mask Active" : "Global Studio Light")"

        let doc = StudioRelightDocument(
            schemaVersion: 1,
            title: title,
            subtitle: subtitle,
            sourceFilename: firstURL.lastPathComponent,
            sourcePath: firstURL.path(percentEncoded: false),
            imageWidth: previewCG.width,
            imageHeight: previewCG.height,
            hasSubjectMask: maskBase64 != nil,
            previewBase64: previewJPEG.base64EncodedString(),
            maskBase64: maskBase64,
            presets: presets,
            directorNote: directorNote,
            accentHex: "#F59E0B",
            secondaryHex: "#EC4899"
        )
        let out = try writeEncodedJSON(doc, baseName: "\(firstURL.deletingPathExtension().lastPathComponent)-relight", compoundExt: "relight.json")
        return StudioPolarisEngineResult(output: out, summaryText: subtitle, companionText: directorNote)
    }

    // MARK: - 4. Media Authenticity, EXIF Forensics & Privacy Scrub Lab (.exiflab.json)

    static func parseExifForensics(from data: Data) -> StudioExifForensicsDocument? {
        try? JSONDecoder().decode(StudioExifForensicsDocument.self, from: data)
    }

    /// Strips all EXIF, GPS, IPTC, and MakerApple metadata via ImageIO and writes a clean privacy-safe copy.
    static func exportScrubbedCleanCopy(sourcePath: String, baseName: String) throws -> URL {
        let sourceURL = URL(fileURLWithPath: sourcePath)
        let scoped = sourceURL.startAccessingSecurityScopedResource()
        defer { if scoped { sourceURL.stopAccessingSecurityScopedResource() } }

        guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw StudioPolarisEngineError.exifForensicsFailed
        }
        let ext = sourceURL.pathExtension.lowercased()
        let outExt = (ext == "png" || ext == "heic") ? ext : "jpg"
        let utType: UTType = outExt == "png" ? .png : (outExt == "heic" ? .heic : .jpeg)
        let outURL = makeTempOutputURL(baseName: "\(baseName)-clean", ext: outExt)

        guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, utType.identifier as CFString, 1, nil) else {
            throw StudioPolarisEngineError.exifForensicsFailed
        }
        // Re-encoding from a fresh CGImage already strips all EXIF, GPS, IPTC, and Apple MakerNotes.
        // Passing null metadata dictionaries to CGImageDestinationAddImage corrupts JPEG/PNG output on macOS 27.
        var cleanProps: [CFString: Any] = [:]
        if outExt != "png" {
            cleanProps[kCGImageDestinationLossyCompressionQuality] = 0.94
        }
        CGImageDestinationAddImage(dest, cgImage, cleanProps.isEmpty ? nil : (cleanProps as CFDictionary))
        guard CGImageDestinationFinalize(dest) else {
            throw StudioPolarisEngineError.exifForensicsFailed
        }
        return outURL
    }

    static func createOrInspectExifForensics(
        _ urls: [URL],
        promptTopic: String?
    ) async throws -> StudioPolarisEngineResult {
        guard let firstURL = urls.first else {
            throw StudioPolarisEngineError.exifForensicsFailed
        }
        let ko = prefersKorean(topic: promptTopic)

        if firstURL.lastPathComponent.lowercased().hasSuffix(".exiflab.json") {
            let scoped = firstURL.startAccessingSecurityScopedResource()
            defer { if scoped { firstURL.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: firstURL), let existing = parseExifForensics(from: data) {
                let out = makeOutputFile(url: firstURL, displayFilename: firstURL.lastPathComponent)
                return StudioPolarisEngineResult(output: out, summaryText: existing.subtitle, companionText: existing.authenticityVerdict)
            }
        }

        let scoped = firstURL.startAccessingSecurityScopedResource()
        defer { if scoped { firstURL.stopAccessingSecurityScopedResource() } }

        let attrs = try? FileManager.default.attributesOfItem(atPath: firstURL.path(percentEncoded: false))
        let fileSize = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        let rawData = (try? Data(contentsOf: firstURL, options: .mappedIfSafe)) ?? Data()
        let digest = SHA256.hash(data: rawData)
        let sha256Hex = digest.map { String(format: "%02x", $0) }.joined()

        var telemetry: [StudioExifTelemetryItem] = []
        var cameraModel: String?
        var lensModel: String?
        var aperture: String?
        var shutterSpeed: String?
        var isoValue: String?
        var focalLength: String?
        var dimensionsText: String?
        var colorProfile: String?
        var hasHDRGainMap = false
        var captureDateText: String?
        var softwareTrail: String?
        var gpsLat: Double?
        var gpsLon: Double?
        var privacyRisk = 0
        var privacyFindings: [String] = []
        var mediaKind = "document"
        var previewB64: String? = nil

        if let source = CGImageSourceCreateWithURL(firstURL as CFURL, nil),
           let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            mediaKind = "photo"
            if let thumb = loadCGImage(from: firstURL, maxPixelSize: 480),
               let jpeg = encodeCGImageJPEG(thumb, quality: 0.75) {
                previewB64 = jpeg.base64EncodedString()
            }

            if let w = props[kCGImagePropertyPixelWidth] as? Int,
               let h = props[kCGImagePropertyPixelHeight] as? Int {
                dimensionsText = "\(w) × \(h)"
                telemetry.append(.init(id: "dim", group: "Color", label: ko ? "해상도" : "Dimensions", value: "\(w) × \(h) px", isPrivacySensitive: false))
            }
            if let profile = props[kCGImagePropertyProfileName] as? String {
                colorProfile = profile
                telemetry.append(.init(id: "prof", group: "Color", label: ko ? "색상 프로파일" : "Color Profile", value: profile, isPrivacySensitive: false))
            }
            if let auxInfo = CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, kCGImageAuxiliaryDataTypeHDRGainMap),
               (auxInfo as NSDictionary).count > 0 {
                hasHDRGainMap = true
                telemetry.append(.init(id: "hdr", group: "Color", label: "HDR Gain Map", value: ko ? "감지됨 (EDR)" : "Detected (EDR)", isPrivacySensitive: false))
            }

            if let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
                let make = tiff[kCGImagePropertyTIFFMake] as? String
                let model = tiff[kCGImagePropertyTIFFModel] as? String
                if let m = model {
                    cameraModel = make != nil && !m.contains(make!) ? "\(make!) \(m)" : m
                    telemetry.append(.init(id: "cam", group: "Camera", label: ko ? "카메라" : "Camera", value: cameraModel!, isPrivacySensitive: true))
                    privacyRisk += 15
                    privacyFindings.append(ko ? "촬영 기기 모델(\(cameraModel!)) 포함" : "Contains device model (\(cameraModel!))")
                }
                if let sw = tiff[kCGImagePropertyTIFFSoftware] as? String {
                    softwareTrail = sw
                    telemetry.append(.init(id: "sw", group: "File", label: ko ? "소프트웨어" : "Software", value: sw, isPrivacySensitive: true))
                    privacyRisk += 10
                }
            }

            if let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] {
                if let lens = exif[kCGImagePropertyExifLensModel] as? String {
                    lensModel = lens
                    telemetry.append(.init(id: "lens", group: "Camera", label: ko ? "렌즈" : "Lens", value: lens, isPrivacySensitive: false))
                }
                if let fNum = exif[kCGImagePropertyExifFNumber] as? Double {
                    aperture = String(format: "ƒ/%.1f", fNum)
                    telemetry.append(.init(id: "fnum", group: "Optical", label: ko ? "조리개" : "Aperture", value: aperture!, isPrivacySensitive: false))
                }
                if let exp = exif[kCGImagePropertyExifExposureTime] as? Double, exp > 0 {
                    shutterSpeed = exp < 1 ? "1/\(Int((1.0 / exp).rounded()))s" : String(format: "%.1fs", exp)
                    telemetry.append(.init(id: "shutter", group: "Optical", label: ko ? "셔터" : "Shutter", value: shutterSpeed!, isPrivacySensitive: false))
                }
                if let isos = exif[kCGImagePropertyExifISOSpeedRatings] as? [Int], let firstISO = isos.first {
                    isoValue = "ISO \(firstISO)"
                    telemetry.append(.init(id: "iso", group: "Optical", label: "ISO", value: "\(firstISO)", isPrivacySensitive: false))
                }
                if let fl = exif[kCGImagePropertyExifFocalLength] as? Double {
                    focalLength = "\(Int(fl.rounded()))mm"
                    telemetry.append(.init(id: "fl", group: "Optical", label: ko ? "초점거리" : "Focal Length", value: focalLength!, isPrivacySensitive: false))
                }
                if let dt = exif[kCGImagePropertyExifDateTimeOriginal] as? String {
                    captureDateText = dt
                    telemetry.append(.init(id: "dt", group: "File", label: ko ? "촬영 시각" : "Captured", value: dt, isPrivacySensitive: true))
                    privacyRisk += 10
                }
            }

            if let gps = props[kCGImagePropertyGPSDictionary] as? [CFString: Any],
               let lat = gps[kCGImagePropertyGPSLatitude] as? Double,
               let lon = gps[kCGImagePropertyGPSLongitude] as? Double {
                let latRef = (gps[kCGImagePropertyGPSLatitudeRef] as? String) ?? "N"
                let lonRef = (gps[kCGImagePropertyGPSLongitudeRef] as? String) ?? "E"
                let signedLat = latRef == "S" ? -abs(lat) : abs(lat)
                let signedLon = lonRef == "W" ? -abs(lon) : abs(lon)
                gpsLat = signedLat
                gpsLon = signedLon
                privacyRisk += 55
                privacyFindings.insert(
                    ko ? "정밀 GPS 위치 좌표(\(String(format: "%.4f, %.4f", signedLat, signedLon))) 노출" : "Exact GPS coordinates exposed (\(String(format: "%.4f, %.4f", signedLat, signedLon)))",
                    at: 0
                )
                telemetry.append(.init(id: "gps", group: "Location", label: "GPS", value: String(format: "%.5f, %.5f", signedLat, signedLon), isPrivacySensitive: true))
            }
        } else {
            // Inspect AVAsset for video/audio
            let asset = AVURLAsset(url: firstURL)
            if let duration = try? await asset.load(.duration), CMTimeGetSeconds(duration).isFinite {
                let durSec = CMTimeGetSeconds(duration)
                let vTracks = (try? await asset.loadTracks(withMediaType: .video)) ?? []
                mediaKind = vTracks.isEmpty ? "audio" : "video"
                telemetry.append(.init(id: "dur", group: "File", label: ko ? "재생 길이" : "Duration", value: formatTimecode(durSec), isPrivacySensitive: false))
                if let vt = vTracks.first, let size = try? await vt.load(.naturalSize) {
                    dimensionsText = "\(Int(abs(size.width))) × \(Int(abs(size.height)))"
                    telemetry.append(.init(id: "vdim", group: "Optical", label: ko ? "해상도" : "Resolution", value: dimensionsText!, isPrivacySensitive: false))
                }
            }
        }

        privacyRisk = min(100, privacyRisk)
        if privacyFindings.isEmpty {
            privacyFindings.append(ko ? "민감한 GPS·기기 식별 메타데이터가 감지되지 않았습니다." : "No sensitive GPS or device metadata detected.")
        }

        var verdict: String = {
            if let sw = softwareTrail, !sw.isEmpty,
               (sw.localizedCaseInsensitiveContains("photoshop") || sw.localizedCaseInsensitiveContains("lightroom") || sw.localizedCaseInsensitiveContains("gimp")) {
                return ko ? "편집 소프트웨어 기록 감지" : "Edited Export Detected"
            }
            if cameraModel != nil {
                return ko ? "네이티브 카메라 원본 메타데이터" : "Native Camera Capture"
            }
            return ko ? "클린 메타데이터 파일" : "Clean / Stripped Metadata"
        }()

        var subtitle = ko
            ? "\(cameraModel ?? firstURL.pathExtension.uppercased()) · 개인정보 위험도 \(privacyRisk)%"
            : "\(cameraModel ?? firstURL.pathExtension.uppercased()) · Privacy Risk \(privacyRisk)%"

        #if canImport(FoundationModels)
        if #available(macOS 26.0, iOS 26.0, *),
           SystemLanguageModel.default.isAvailable {
            let prompt = """
            Assess media forensics for '\(firstURL.lastPathComponent)': camera=\(cameraModel ?? "none"), software=\(softwareTrail ?? "none"), gps=\(gpsLat != nil), hdr=\(hasHDRGainMap), privacyRisk=\(privacyRisk)%.
            Respond in \(ko ? "Korean" : "English").
            """
            if let resp = try? await StudioOnDeviceModelProvider.makePermissiveLocalSession().respond(to: prompt, generating: PolarisExifBrief.self) {
                if !resp.content.authenticityVerdict.trimmingCharacters(in: .whitespaces).isEmpty { verdict = resp.content.authenticityVerdict }
                if !resp.content.subtitle.trimmingCharacters(in: .whitespaces).isEmpty { subtitle = resp.content.subtitle }
            }
        }
        #endif

        let doc = StudioExifForensicsDocument(
            schemaVersion: 1,
            title: ko ? "카메라 텔레메트리 · 포렌식 랩" : "Camera & EXIF Forensics",
            subtitle: subtitle,
            sourceFilename: firstURL.lastPathComponent,
            sourcePath: firstURL.path(percentEncoded: false),
            mediaKind: mediaKind,
            fileSizeBytes: fileSize,
            sha256Hex: sha256Hex,
            cameraModel: cameraModel,
            lensModel: lensModel,
            aperture: aperture,
            shutterSpeed: shutterSpeed,
            isoValue: isoValue,
            focalLength: focalLength,
            dimensionsText: dimensionsText,
            colorProfile: colorProfile,
            hasHDRGainMap: hasHDRGainMap,
            captureDateText: captureDateText,
            softwareTrail: softwareTrail,
            gpsLatitude: gpsLat,
            gpsLongitude: gpsLon,
            privacyRiskScore: privacyRisk,
            privacyFindings: privacyFindings,
            authenticityVerdict: verdict,
            telemetry: telemetry,
            previewImageBase64: previewB64,
            accentHex: privacyRisk >= 50 ? "#F43F5E" : "#10B981",
            secondaryHex: "#0EA5E9"
        )
        let out = try writeEncodedJSON(doc, baseName: "\(firstURL.deletingPathExtension().lastPathComponent)-exif", compoundExt: "exiflab.json")
        return StudioPolarisEngineResult(output: out, summaryText: subtitle, companionText: "\(verdict)\nSHA-256: \(sha256Hex)")
    }

    // MARK: - 5. Interactive Spatial Audio 3D Soundstage & Binaural Mixer (.spatialstage.json)

    static func parseSpatialStage(from data: Data) -> StudioSpatialStageDocument? {
        try? JSONDecoder().decode(StudioSpatialStageDocument.self, from: data)
    }

    /// Offline-renders the 3D AVAudioEnvironmentNode HRTF spatial soundstage to a stereo binaural .m4a file.
    static func bounceSpatialBinauralM4A(
        nodes: [StudioSpatialSourceNode],
        reverbWetDry: Double,
        reverbKind: String,
        title: String
    ) throws -> URL {
        let validNodes = nodes.filter { $0.sourcePath != nil }
        guard !validNodes.isEmpty else {
            throw StudioPolarisEngineError.spatialStageFailed
        }

        let engine = AVAudioEngine()
        let env = AVAudioEnvironmentNode()
        env.listenerPosition = AVAudio3DPoint(x: 0, y: 0, z: 0)
        env.reverbParameters.enable = true
        env.reverbParameters.level = Float(max(-40, min(0, (reverbWetDry / 100.0) * 24.0 - 24.0)))
        switch reverbKind {
        case "cathedral": env.reverbParameters.loadFactoryReverbPreset(.cathedral)
        case "mediumHall": env.reverbParameters.loadFactoryReverbPreset(.mediumHall)
        case "plate": env.reverbParameters.loadFactoryReverbPreset(.plate)
        default: env.reverbParameters.loadFactoryReverbPreset(.smallRoom)
        }

        engine.attach(env)
        let stereoFormat = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
        engine.connect(env, to: engine.mainMixerNode, format: stereoFormat)

        var maxDuration: Double = 0
        var scheduledPlayers: [(AVAudioPlayerNode, AVAudioFile)] = []

        for node in validNodes {
            guard let path = node.sourcePath else { continue }
            let url = URL(fileURLWithPath: path)
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let audioFile = try? AVAudioFile(forReading: url) else { continue }

            let player = AVAudioPlayerNode()
            player.renderingAlgorithm = .HRTFHQ
            player.position = AVAudio3DPoint(
                x: Float(node.x * 5.0),
                y: Float(node.elevation * 3.0),
                z: Float(node.z * 5.0)
            )
            player.volume = Float(node.gain)
            engine.attach(player)

            // Mono input format is required for 3D HRTF spatialization
            let monoFormat = AVAudioFormat(standardFormatWithSampleRate: audioFile.processingFormat.sampleRate, channels: 1)!
            engine.connect(player, to: env, format: monoFormat)
            scheduledPlayers.append((player, audioFile))
            maxDuration = max(maxDuration, Double(audioFile.length) / audioFile.processingFormat.sampleRate)
        }

        guard !scheduledPlayers.isEmpty else {
            throw StudioPolarisEngineError.spatialStageFailed
        }

        let maxFrames: AVAudioFrameCount = 4096
        try engine.enableManualRenderingMode(.offline, format: stereoFormat, maximumFrameCount: maxFrames)
        try engine.start()

        for (player, file) in scheduledPlayers {
            player.scheduleFile(file, at: nil)
            player.play()
        }

        let outURL = makeTempOutputURL(baseName: "\(title)-binaural3d", ext: "m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 256_000
        ]
        let outputFile = try AVAudioFile(forWriting: outURL, settings: settings)
        let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: maxFrames)!
        let targetFrames = AVAudioFramePosition(min(maxDuration, 180.0) * 44_100.0)

        while engine.manualRenderingSampleTime < targetFrames {
            let remaining = targetFrames - engine.manualRenderingSampleTime
            let framesToRender = min(maxFrames, AVAudioFrameCount(remaining))
            let status = try engine.renderOffline(framesToRender, to: buffer)
            switch status {
            case .success:
                try outputFile.write(from: buffer)
            case .insufficientDataFromInputNode:
                break
            case .cannotDoInCurrentContext:
                continue
            case .error:
                throw StudioPolarisEngineError.spatialStageFailed
            @unknown default:
                break
            }
        }
        engine.stop()
        return outURL
    }

    static func createOrInspectSpatialSoundstage(
        _ urls: [URL],
        promptTopic: String?
    ) async throws -> StudioPolarisEngineResult {
        guard !urls.isEmpty else {
            throw StudioPolarisEngineError.spatialStageFailed
        }
        let ko = prefersKorean(topic: promptTopic)

        if let first = urls.first, first.lastPathComponent.lowercased().hasSuffix(".spatialstage.json") {
            let scoped = first.startAccessingSecurityScopedResource()
            defer { if scoped { first.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: first), let existing = parseSpatialStage(from: data) {
                let out = makeOutputFile(url: first, displayFilename: first.lastPathComponent)
                return StudioPolarisEngineResult(output: out, summaryText: existing.subtitle, companionText: existing.acousticSummary)
            }
        }

        let palette = ["#0EA5E9", "#F43F5E", "#8B5CF6", "#10B981"]
        let defaultPositions: [(Double, Double, Double)] = [
            (0.0, -0.55, 0.1),
            (-0.62, -0.25, 0.0),
            (0.62, -0.25, 0.0),
            (0.0, 0.52, 0.2)
        ]

        var nodes: [StudioSpatialSourceNode] = []
        for (idx, url) in urls.prefix(4).enumerated() {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }

            let asset = AVURLAsset(url: url)
            let durCM = (try? await asset.load(.duration)) ?? .zero
            let duration = max(1.0, CMTimeGetSeconds(durCM).isFinite ? CMTimeGetSeconds(durCM) : 10.0)
            let pos = defaultPositions[idx % defaultPositions.count]
            nodes.append(StudioSpatialSourceNode(
                id: "node-\(idx)",
                label: url.deletingPathExtension().lastPathComponent,
                filename: url.lastPathComponent,
                sourcePath: url.path(percentEncoded: false),
                durationSeconds: duration,
                x: pos.0,
                z: pos.1,
                elevation: pos.2,
                gain: 1.0,
                colorHex: palette[idx % palette.count],
                rmsLevel: 0.65,
                brightnessHz: 1850
            ))
        }

        guard !nodes.isEmpty else {
            throw StudioPolarisEngineError.spatialStageFailed
        }

        let roomPresets: [StudioSpatialRoomPreset] = [
            .init(id: "studio", name: ko ? "스튜디오" : "Intimate Studio", reverbWetDry: 18, reverbKind: "smallRoom", description: ko ? "선명한 근거리 모니터링" : "Crisp near-field acoustics"),
            .init(id: "hall", name: ko ? "콘서트 홀" : "Concert Hall", reverbWetDry: 48, reverbKind: "mediumHall", description: ko ? "풍부한 홀 잔향과 공간감" : "Lush orchestral spaciousness"),
            .init(id: "cathedral", name: ko ? "대성당" : "Cathedral", reverbWetDry: 74, reverbKind: "cathedral", description: ko ? "웅장한 롱 테일 리버브" : "Expansive long-tail shimmer"),
            .init(id: "plate", name: ko ? "빈티지 플레이트" : "Vintage Plate", reverbWetDry: 36, reverbKind: "plate", description: ko ? "부드러운 보컬·신스 플레이트" : "Silky studio plate tail")
        ]

        var title = ko ? "3D 공간 음향 사운드스테이지" : "3D Spatial Soundstage"
        var acousticSummary = ko
            ? "음원 오브를 리스너 주변으로 직접 드래그해 실시간 HRTF 3D 공간 음향을 체험하고 바이노럴 M4A로 바운스하세요."
            : "Drag sound orbs around the listener for live HRTF 3D spatialization, then bounce to binaural M4A."

        #if canImport(FoundationModels)
        if #available(macOS 26.0, iOS 26.0, *),
           SystemLanguageModel.default.isAvailable {
            let names = nodes.map(\.filename).joined(separator: ", ")
            let prompt = """
            Create a short 3D spatial audio soundstage title and 1-sentence acoustic staging tip for: \(names).
            Respond in \(ko ? "Korean" : "English").
            """
            if let resp = try? await StudioOnDeviceModelProvider.makePermissiveLocalSession().respond(to: prompt, generating: PolarisSpatialBrief.self) {
                if !resp.content.title.trimmingCharacters(in: .whitespaces).isEmpty { title = resp.content.title }
                if !resp.content.acousticSummary.trimmingCharacters(in: .whitespaces).isEmpty { acousticSummary = resp.content.acousticSummary }
            }
        }
        #endif

        let subtitle = ko
            ? "\(nodes.count)개 음원 · AVAudioEnvironmentNode HRTF"
            : "\(nodes.count) source(s) · AVAudioEnvironmentNode HRTF"

        let doc = StudioSpatialStageDocument(
            schemaVersion: 1,
            title: title,
            subtitle: subtitle,
            nodes: nodes,
            roomPresets: roomPresets,
            defaultPresetId: "hall",
            acousticSummary: acousticSummary,
            accentHex: "#8B5CF6",
            secondaryHex: "#06B6D4"
        )
        let out = try writeEncodedJSON(doc, baseName: "\(nodes[0].label)-spatial3d", compoundExt: "spatialstage.json")
        return StudioPolarisEngineResult(output: out, summaryText: subtitle, companionText: acousticSummary)
    }
}
