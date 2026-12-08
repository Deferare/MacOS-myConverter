import Accelerate
import AppIntents
import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia
import CoreText
import CoreVideo
import Foundation
import ImageIO
import SQLite3
import UniformTypeIdentifiers
import Vision
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Prism Apple Framework Studio Engines
// 1. Audio -> CoreHaptics Tactile Pattern Engine (.ahap) via Accelerate vDSP FFT spectral-flux onset detection
// 2. macOS Dynamic Light/Dark Appearance Wallpaper Builder (.heic) via ImageIO + CoreImage + apple_desktop:apr XMP
// 3. Vision AI Human Body Pose & Biomechanics Motion Analyzer (.png / .mp4) via VNDetectHumanBodyPoseRequest
// 4. Apple Music-Style Liquid Glass Synced Lyric Video & .lrc Engine (.mp4 / .lrc) via CoreText + AVFoundation + Speech
// 5. AVAudioEngine Offline Studio Audio Mastering & Mood Engine (.m4a: Master, Lo-Fi Vinyl, Slowed+Reverb, Nightcore, Broadcast)
// 6. Native SQLite3 On-Device Database Explorer (.html / .csv / .json) & Binary Adobe Swatch Exchange (.ase) Palette Engine

nonisolated enum StudioPrismEngineError: LocalizedError {
    case unsupportedInput
    case audioReadFailed
    case hapticGenerationFailed
    case wallpaperRenderFailed
    case noBodyPoseDetected
    case poseRenderFailed
    case noLyricsAvailable
    case lyricVideoRenderFailed
    case audioMasteringFailed
    case sqliteOpenFailed
    case sqliteNoTables
    case paletteExtractionFailed

    var errorDescription: String? {
        switch self {
        case .unsupportedInput:
            String(localized: "Attach a supported file to run this Studio workflow.")
        case .audioReadFailed:
            String(localized: "Could not decode audio samples from the attached file.")
        case .hapticGenerationFailed:
            String(localized: "Could not detect rhythmic haptic patterns from this audio.")
        case .wallpaperRenderFailed:
            String(localized: "Could not assemble the dynamic Light/Dark HEIC wallpaper.")
        case .noBodyPoseDetected:
            String(localized: "No human body pose was detected in the attached media.")
        case .poseRenderFailed:
            String(localized: "Could not render the biomechanical pose overlay.")
        case .noLyricsAvailable:
            String(localized: "No timed lyrics or speech could be extracted for the lyric video.")
        case .lyricVideoRenderFailed:
            String(localized: "Could not render the synced Liquid Glass lyric video.")
        case .audioMasteringFailed:
            String(localized: "Could not process audio through the Studio mastering engine.")
        case .sqliteOpenFailed:
            String(localized: "Could not open the attached SQLite database.")
        case .sqliteNoTables:
            String(localized: "No user tables were found in the attached SQLite database.")
        case .paletteExtractionFailed:
            String(localized: "Could not extract a color swatch palette from this image.")
        }
    }
}

#if canImport(FoundationModels)
@Generable(description: "Semantic designer color swatch names matching extracted hex colors.")
fileprivate struct GenerableColorSwatchNames {
    @Guide(description: "Concise 2-3 word evocative palette title (e.g. 'Kyoto Autumn Mist').")
    var paletteTitle: String

    @Guide(description: "One short evocative 1-2 word color name for each hex swatch in exact order.")
    var swatchNames: [String]
}

@Generable(description: "Concise executive summary and analytical questions for a SQLite database schema.")
fileprivate struct GenerableSQLiteInsights {
    @Guide(description: "Short descriptive database title (3-7 words).")
    var title: String

    @Guide(description: "2-sentence overview explaining what domain this database models and how tables relate.")
    var overview: String

    @Guide(description: "3 concise actionable insights or data quality observations.")
    var highlights: [String]
}
#endif

// MARK: - Shared Parsed Models (CoreHaptics .ahap, SQLite .db, Synced Lyrics .lrc, Adobe Swatch .ase, Dynamic .heic)

nonisolated struct StudioParsedAHAPEvent: Identifiable, Sendable, Hashable {
    enum Kind: String, Sendable, Hashable {
        case transient = "HapticTransient"
        case continuous = "HapticContinuous"
    }

    let id: Int
    let kind: Kind
    let time: Double
    let duration: Double
    let intensity: Double
    let sharpness: Double
}

nonisolated struct StudioParsedAHAPPattern: Sendable {
    let title: String
    let events: [StudioParsedAHAPEvent]
    let durationSeconds: Double
    let transientCount: Int
    let continuousCount: Int
    let averageIntensity: Double
    let averageSharpness: Double
    let rawJSON: String

    static func parse(url: URL) -> StudioParsedAHAPPattern? {
        SecurityScopedResourceAccess.withAccess(to: url) {
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
                  data.count <= 8_000_000 else { return nil }
            return parse(data: data, fallbackTitle: url.deletingPathExtension().lastPathComponent)
        }
    }

    static func parse(data: Data, fallbackTitle: String = "Haptic Pattern") -> StudioParsedAHAPPattern? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let pattern = root["Pattern"] as? [[String: Any]] else { return nil }

        var events: [StudioParsedAHAPEvent] = []
        var maxTime: Double = 0
        var sumInt: Double = 0
        var sumSharp: Double = 0
        var tCount = 0
        var cCount = 0

        for entry in pattern {
            guard let ev = entry["Event"] as? [String: Any],
                  let typeStr = ev["EventType"] as? String else { continue }
            let kind: StudioParsedAHAPEvent.Kind
            if typeStr == "HapticTransient" {
                kind = .transient
                tCount += 1
            } else if typeStr == "HapticContinuous" {
                kind = .continuous
                cCount += 1
            } else {
                continue
            }
            let time = max(0, (ev["Time"] as? NSNumber)?.doubleValue ?? 0)
            let dur = kind == .continuous ? max(0.03, (ev["EventDuration"] as? NSNumber)?.doubleValue ?? 0.12) : 0.03
            var intensity = 0.72
            var sharpness = 0.50
            if let params = ev["EventParameters"] as? [[String: Any]] {
                for p in params {
                    guard let pid = p["ParameterID"] as? String,
                          let pval = (p["ParameterValue"] as? NSNumber)?.doubleValue else { continue }
                    if pid == "HapticIntensity" { intensity = min(max(pval, 0), 1) }
                    if pid == "HapticSharpness" { sharpness = min(max(pval, 0), 1) }
                }
            }
            maxTime = max(maxTime, time + dur)
            sumInt += intensity
            sumSharp += sharpness
            events.append(StudioParsedAHAPEvent(
                id: events.count,
                kind: kind,
                time: time,
                duration: dur,
                intensity: intensity,
                sharpness: sharpness
            ))
        }
        guard !events.isEmpty else { return nil }
        events.sort { $0.time < $1.time }

        let metaTitle: String? = (root["Metadata"] as? [String: Any])?["Project"] as? String
        let raw = String(data: data, encoding: .utf8) ?? ""
        let countD = Double(events.count)
        return StudioParsedAHAPPattern(
            title: (metaTitle?.isEmpty == false ? metaTitle! : fallbackTitle),
            events: events,
            durationSeconds: max(0.5, maxTime),
            transientCount: tCount,
            continuousCount: cCount,
            averageIntensity: sumInt / countD,
            averageSharpness: sumSharp / countD,
            rawJSON: raw
        )
    }
}

nonisolated struct StudioParsedSQLiteColumn: Identifiable, Sendable, Hashable {
    let id: Int
    let name: String
    let typeName: String
    let isNotNull: Bool
    let isPrimaryKey: Bool
}

nonisolated struct StudioParsedSQLiteForeignKey: Sendable, Hashable {
    let fromColumn: String
    let targetTable: String
    let targetColumn: String
}

nonisolated struct StudioParsedSQLiteTable: Identifiable, Sendable {
    var id: String { name }
    let name: String
    let rowCount: Int
    let columns: [StudioParsedSQLiteColumn]
    let foreignKeys: [StudioParsedSQLiteForeignKey]
    let sampleRows: [[String]]
}

nonisolated struct StudioParsedSQLiteDatabase: Sendable {
    let filename: String
    let tables: [StudioParsedSQLiteTable]
    let totalRowCount: Int
    let indexCount: Int

    static func inspect(url: URL, maxSampleRows: Int = 80, maxTables: Int = 32) -> StudioParsedSQLiteDatabase? {
        SecurityScopedResourceAccess.withAccess(to: url) {
            let path = url.path(percentEncoded: false)
            var db: OpaquePointer?
            let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
            guard sqlite3_open_v2(path, &db, flags, nil) == SQLITE_OK, let handle = db else {
                if let db { sqlite3_close(db) }
                return nil
            }
            defer { sqlite3_close(handle) }

            var tableNames: [String] = []
            var stmt: OpaquePointer?
            let listSQL = "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name LIMIT ?;"
            if sqlite3_prepare_v2(handle, listSQL, -1, &stmt, nil) == SQLITE_OK, let s = stmt {
                sqlite3_bind_int(s, 1, Int32(maxTables))
                while sqlite3_step(s) == SQLITE_ROW {
                    if let cStr = sqlite3_column_text(s, 0) {
                        tableNames.append(String(cString: cStr))
                    }
                }
            }
            sqlite3_finalize(stmt)
            stmt = nil

            var indexCount = 0
            if sqlite3_prepare_v2(handle, "SELECT COUNT(*) FROM sqlite_master WHERE type='index' AND name NOT LIKE 'sqlite_%';", -1, &stmt, nil) == SQLITE_OK,
               let s = stmt, sqlite3_step(s) == SQLITE_ROW {
                indexCount = Int(sqlite3_column_int64(s, 0))
            }
            sqlite3_finalize(stmt)
            stmt = nil

            var tables: [StudioParsedSQLiteTable] = []
            var totalRows = 0

            for name in tableNames {
                let quoted = "\"\(name.replacingOccurrences(of: "\"", with: "\"\""))\""

                // Columns via PRAGMA table_info
                var columns: [StudioParsedSQLiteColumn] = []
                if sqlite3_prepare_v2(handle, "PRAGMA table_info(\(quoted));", -1, &stmt, nil) == SQLITE_OK, let s = stmt {
                    while sqlite3_step(s) == SQLITE_ROW {
                        let cid = Int(sqlite3_column_int(s, 0))
                        let colName = sqlite3_column_text(s, 1).map { String(cString: $0) } ?? "col_\(cid)"
                        let colType = sqlite3_column_text(s, 2).map { String(cString: $0) } ?? "ANY"
                        let notNull = sqlite3_column_int(s, 3) != 0
                        let pk = sqlite3_column_int(s, 5) > 0
                        columns.append(StudioParsedSQLiteColumn(
                            id: cid,
                            name: colName,
                            typeName: colType.isEmpty ? "ANY" : colType.uppercased(),
                            isNotNull: notNull,
                            isPrimaryKey: pk
                        ))
                    }
                }
                sqlite3_finalize(stmt)
                stmt = nil

                // Foreign keys
                var fks: [StudioParsedSQLiteForeignKey] = []
                if sqlite3_prepare_v2(handle, "PRAGMA foreign_key_list(\(quoted));", -1, &stmt, nil) == SQLITE_OK, let s = stmt {
                    while sqlite3_step(s) == SQLITE_ROW {
                        let targetTable = sqlite3_column_text(s, 2).map { String(cString: $0) } ?? ""
                        let fromCol = sqlite3_column_text(s, 3).map { String(cString: $0) } ?? ""
                        let toCol = sqlite3_column_text(s, 4).map { String(cString: $0) } ?? ""
                        if !targetTable.isEmpty && !fromCol.isEmpty {
                            fks.append(StudioParsedSQLiteForeignKey(fromColumn: fromCol, targetTable: targetTable, targetColumn: toCol))
                        }
                    }
                }
                sqlite3_finalize(stmt)
                stmt = nil

                // Row count
                var rowCount = 0
                if sqlite3_prepare_v2(handle, "SELECT COUNT(*) FROM \(quoted);", -1, &stmt, nil) == SQLITE_OK,
                   let s = stmt, sqlite3_step(s) == SQLITE_ROW {
                    rowCount = Int(sqlite3_column_int64(s, 0))
                }
                sqlite3_finalize(stmt)
                stmt = nil
                totalRows += rowCount

                // Sample rows
                var sampleRows: [[String]] = []
                if maxSampleRows > 0 && !columns.isEmpty {
                    let query = "SELECT * FROM \(quoted) LIMIT \(maxSampleRows);"
                    if sqlite3_prepare_v2(handle, query, -1, &stmt, nil) == SQLITE_OK, let s = stmt {
                        let colCount = Int(sqlite3_column_count(s))
                        while sqlite3_step(s) == SQLITE_ROW {
                            var row: [String] = []
                            row.reserveCapacity(colCount)
                            for c in 0..<colCount {
                                let cIdx = Int32(c)
                                switch sqlite3_column_type(s, cIdx) {
                                case SQLITE_NULL:
                                    row.append("NULL")
                                case SQLITE_INTEGER:
                                    row.append(String(sqlite3_column_int64(s, cIdx)))
                                case SQLITE_FLOAT:
                                    let val = sqlite3_column_double(s, cIdx)
                                    row.append(val.truncatingRemainder(dividingBy: 1) == 0 ? String(format: "%.0f", val) : String(format: "%.4g", val))
                                case SQLITE_BLOB:
                                    let bytes = Int(sqlite3_column_bytes(s, cIdx))
                                    row.append("<\(bytes) B blob>")
                                default:
                                    let txt = sqlite3_column_text(s, cIdx).map { String(cString: $0) } ?? ""
                                    row.append(txt.count > 160 ? String(txt.prefix(157)) + "…" : txt)
                                }
                            }
                            sampleRows.append(row)
                        }
                    }
                    sqlite3_finalize(stmt)
                    stmt = nil
                }

                tables.append(StudioParsedSQLiteTable(
                    name: name,
                    rowCount: rowCount,
                    columns: columns,
                    foreignKeys: fks,
                    sampleRows: sampleRows
                ))
            }

            return StudioParsedSQLiteDatabase(
                filename: url.lastPathComponent,
                tables: tables,
                totalRowCount: totalRows,
                indexCount: indexCount
            )
        }
    }
}

nonisolated struct StudioParsedLRCLine: Identifiable, Sendable, Hashable {
    let id: Int
    let startTime: Double
    let endTime: Double
    let text: String
}

nonisolated struct StudioParsedLRCFile: Sendable {
    let title: String?
    let artist: String?
    let album: String?
    let lines: [StudioParsedLRCLine]
    let totalDuration: Double

    static func parse(url: URL) -> StudioParsedLRCFile? {
        SecurityScopedResourceAccess.withAccess(to: url) {
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
                  data.count <= 4_000_000 else { return nil }
            let text = StudioAdvancedEngines.decodeTextData(data)
            return parse(text: text, fileExtension: url.pathExtension.lowercased())
        }
    }

    static func parse(text: String, fileExtension: String = "lrc") -> StudioParsedLRCFile? {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        if fileExtension == "srt" || fileExtension == "vtt" || normalized.contains("-->") {
            let parsed = parseSRTOrVTT(normalized)
            if !parsed.isEmpty {
                let dur = max(1.0, parsed.last?.endTime ?? 10.0)
                return StudioParsedLRCFile(title: nil, artist: nil, album: nil, lines: parsed, totalDuration: dur)
            }
        }

        var title: String?
        var artist: String?
        var album: String?
        var rawPairs: [(time: Double, text: String)] = []

        let tagRegex = try? NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{2})(?:[\.:](\d{1,3}))?\]"#)
        for rawLine in normalized.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            if line.hasPrefix("[ti:") && line.hasSuffix("]") {
                title = String(line.dropFirst(4).dropLast()).trimmingCharacters(in: .whitespaces)
                continue
            }
            if line.hasPrefix("[ar:") && line.hasSuffix("]") {
                artist = String(line.dropFirst(4).dropLast()).trimmingCharacters(in: .whitespaces)
                continue
            }
            if line.hasPrefix("[al:") && line.hasSuffix("]") {
                album = String(line.dropFirst(4).dropLast()).trimmingCharacters(in: .whitespaces)
                continue
            }
            guard let tagRegex else { continue }
            let ns = line as NSString
            let matches = tagRegex.matches(in: line, range: NSRange(location: 0, length: ns.length))
            guard !matches.isEmpty else { continue }
            let contentStart = matches.last!.range.location + matches.last!.range.length
            let lyric = ns.substring(from: contentStart).trimmingCharacters(in: .whitespaces)
            guard !lyric.isEmpty else { continue }
            for m in matches {
                let mm = Double(ns.substring(with: m.range(at: 1))) ?? 0
                let ss = Double(ns.substring(with: m.range(at: 2))) ?? 0
                var frac: Double = 0
                if m.range(at: 3).location != NSNotFound {
                    let fracStr = ns.substring(with: m.range(at: 3))
                    let val = Double(fracStr) ?? 0
                    frac = fracStr.count == 3 ? val / 1000.0 : (fracStr.count == 2 ? val / 100.0 : val / 10.0)
                }
                rawPairs.append((mm * 60.0 + ss + frac, lyric))
            }
        }
        guard !rawPairs.isEmpty else { return nil }
        rawPairs.sort { $0.time < $1.time }

        var result: [StudioParsedLRCLine] = []
        for i in 0..<rawPairs.count {
            let start = rawPairs[i].time
            let nextStart = (i + 1 < rawPairs.count) ? rawPairs[i + 1].time : (start + 4.0)
            let end = max(start + 0.6, min(nextStart, start + 10.0))
            result.append(StudioParsedLRCLine(id: i, startTime: start, endTime: end, text: rawPairs[i].text))
        }
        let dur = max(1.0, (result.last?.endTime ?? 10.0) + 1.0)
        return StudioParsedLRCFile(title: title, artist: artist, album: album, lines: result, totalDuration: dur)
    }

    private static func parseSRTOrVTT(_ text: String) -> [StudioParsedLRCLine] {
        let lines = text.components(separatedBy: "\n")
        var result: [StudioParsedLRCLine] = []
        var idx = 0
        while idx < lines.count {
            let line = lines[idx].trimmingCharacters(in: .whitespaces)
            if line.contains("-->") {
                let parts = line.components(separatedBy: "-->")
                if parts.count >= 2,
                   let start = parseTimestamp(parts[0]),
                   let end = parseTimestamp(parts[1].components(separatedBy: .whitespaces).first ?? parts[1]) {
                    idx += 1
                    var body: [String] = []
                    while idx < lines.count {
                        let b = lines[idx].trimmingCharacters(in: .whitespaces)
                        if b.isEmpty { break }
                        let stripped = b.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
                        if !stripped.isEmpty { body.append(stripped) }
                        idx += 1
                    }
                    let joined = body.joined(separator: " ").trimmingCharacters(in: .whitespaces)
                    if !joined.isEmpty {
                        result.append(StudioParsedLRCLine(
                            id: result.count,
                            startTime: start,
                            endTime: max(start + 0.5, end),
                            text: joined
                        ))
                    }
                }
            }
            idx += 1
        }
        return result
    }

    private static func parseTimestamp(_ raw: String) -> Double? {
        let cleaned = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        let parts = cleaned.components(separatedBy: ":")
        if parts.count == 3,
           let h = Double(parts[0]), let m = Double(parts[1]), let s = Double(parts[2]) {
            return h * 3600 + m * 60 + s
        }
        if parts.count == 2,
           let m = Double(parts[0]), let s = Double(parts[1]) {
            return m * 60 + s
        }
        return nil
    }

    static func formatLRCTimestamp(_ seconds: Double) -> String {
        let clamped = max(0, seconds)
        let mins = Int(clamped) / 60
        let secs = Int(clamped) % 60
        let centis = Int(((clamped - floor(clamped)) * 100.0).rounded()) % 100
        return String(format: "[%02d:%02d.%02d]", mins, secs, centis)
    }
}

nonisolated struct StudioParsedColorSwatch: Identifiable, Sendable, Hashable {
    let id: Int
    let name: String
    let r: Double
    let g: Double
    let b: Double
    let spaceTag: String

    var hex: String {
        let ri = Int((min(max(r, 0), 1) * 255.0).rounded())
        let gi = Int((min(max(g, 0), 1) * 255.0).rounded())
        let bi = Int((min(max(b, 0), 1) * 255.0).rounded())
        return String(format: "#%02X%02X%02X", ri, gi, bi)
    }

    var rgbString: String {
        let ri = Int((min(max(r, 0), 1) * 255.0).rounded())
        let gi = Int((min(max(g, 0), 1) * 255.0).rounded())
        let bi = Int((min(max(b, 0), 1) * 255.0).rounded())
        return "rgb(\(ri), \(gi), \(bi))"
    }

    var swiftUIString: String {
        String(format: "Color(red: %.3f, green: %.3f, blue: %.3f)", r, g, b)
    }

    var relativeLuminance: Double {
        0.2126 * r + 0.7152 * g + 0.0722 * b
    }
}

nonisolated struct StudioParsedColorPalette: Sendable {
    let title: String
    let formatLabel: String
    let swatches: [StudioParsedColorSwatch]

    static func parse(url: URL) -> StudioParsedColorPalette? {
        SecurityScopedResourceAccess.withAccess(to: url) {
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
                  data.count <= 4_000_000 else { return nil }
            let ext = url.pathExtension.lowercased()
            let fallback = url.deletingPathExtension().lastPathComponent
            if ext == "ase" {
                return parseASE(data: data, fallbackTitle: fallback)
            } else if ext == "gpl" {
                return parseGPL(data: data, fallbackTitle: fallback)
            }
            return nil
        }
    }

    /// Parses binary Adobe Swatch Exchange (.ase) v1.0 blocks (RGB, CMYK, Gray, LAB).
    static func parseASE(data: Data, fallbackTitle: String) -> StudioParsedColorPalette? {
        let bytes = [UInt8](data)
        guard bytes.count >= 12,
              bytes[0] == 0x41, bytes[1] == 0x53, bytes[2] == 0x45, bytes[3] == 0x46 else { return nil } // "ASEF"

        func readU16(_ offset: Int) -> UInt16 {
            (UInt16(bytes[offset]) << 8) | UInt16(bytes[offset + 1])
        }
        func readU32(_ offset: Int) -> UInt32 {
            (UInt32(bytes[offset]) << 24)
                | (UInt32(bytes[offset + 1]) << 16)
                | (UInt32(bytes[offset + 2]) << 8)
                | UInt32(bytes[offset + 3])
        }
        func readF32(_ offset: Int) -> Double {
            Double(Float(bitPattern: readU32(offset)))
        }

        let blockCount = Int(min(readU32(8), 256))
        var cursor = 12
        var groupTitle: String?
        var swatches: [StudioParsedColorSwatch] = []

        for _ in 0..<blockCount {
            guard cursor + 6 <= bytes.count else { break }
            let blockType = readU16(cursor)
            let blockLen = Int(readU32(cursor + 2))
            cursor += 6
            let blockEnd = cursor + blockLen
            guard blockEnd <= bytes.count else { break }

            if blockType == 0xC001, cursor + 2 <= blockEnd { // Group start
                let nameChars = Int(readU16(cursor))
                let strStart = cursor + 2
                let strByteLen = nameChars * 2
                if strStart + strByteLen <= blockEnd, strByteLen >= 2 {
                    let trimmedLen = (bytes[strStart + strByteLen - 2] == 0 && bytes[strStart + strByteLen - 1] == 0)
                        ? strByteLen - 2 : strByteLen
                    if let gName = String(data: Data(bytes[strStart..<(strStart + trimmedLen)]), encoding: .utf16BigEndian),
                       !gName.isEmpty, groupTitle == nil {
                        groupTitle = gName
                    }
                }
            } else if blockType == 0x0001, cursor + 2 <= blockEnd { // Color entry
                let nameChars = Int(readU16(cursor))
                var p = cursor + 2
                let strByteLen = nameChars * 2
                guard p + strByteLen + 4 <= blockEnd else { cursor = blockEnd; continue }
                let trimmedLen = (strByteLen >= 2 && bytes[p + strByteLen - 2] == 0 && bytes[p + strByteLen - 1] == 0)
                    ? strByteLen - 2 : strByteLen
                let rawName = trimmedLen > 0
                    ? (String(data: Data(bytes[p..<(p + trimmedLen)]), encoding: .utf16BigEndian) ?? "")
                    : ""
                p += strByteLen
                let model = String(bytes: bytes[p..<(p + 4)], encoding: .ascii) ?? "RGB "
                p += 4

                var r = 0.5, g = 0.5, b = 0.5
                switch model {
                case "RGB ":
                    guard p + 12 <= blockEnd else { cursor = blockEnd; continue }
                    r = min(max(readF32(p), 0), 1)
                    g = min(max(readF32(p + 4), 0), 1)
                    b = min(max(readF32(p + 8), 0), 1)
                case "CMYK":
                    guard p + 16 <= blockEnd else { cursor = blockEnd; continue }
                    let c = min(max(readF32(p), 0), 1)
                    let m = min(max(readF32(p + 4), 0), 1)
                    let y = min(max(readF32(p + 8), 0), 1)
                    let k = min(max(readF32(p + 12), 0), 1)
                    r = (1 - c) * (1 - k)
                    g = (1 - m) * (1 - k)
                    b = (1 - y) * (1 - k)
                case "Gray":
                    guard p + 4 <= blockEnd else { cursor = blockEnd; continue }
                    let v = min(max(readF32(p), 0), 1)
                    r = v; g = v; b = v
                case "LAB ":
                    guard p + 12 <= blockEnd else { cursor = blockEnd; continue }
                    let lVal = readF32(p) * 100.0
                    let aVal = readF32(p + 4)
                    let bVal = readF32(p + 8)
                    (r, g, b) = labToSRGB(l: lVal, a: aVal, b: bVal)
                default:
                    cursor = blockEnd
                    continue
                }

                let temp = StudioParsedColorSwatch(
                    id: swatches.count,
                    name: rawName.isEmpty ? "Swatch \(swatches.count + 1)" : rawName,
                    r: r, g: g, b: b,
                    spaceTag: model.trimmingCharacters(in: .whitespaces)
                )
                swatches.append(temp)
            }
            cursor = blockEnd
        }

        guard !swatches.isEmpty else { return nil }
        return StudioParsedColorPalette(
            title: groupTitle ?? fallbackTitle,
            formatLabel: "Adobe ASE",
            swatches: swatches
        )
    }

    static func parseGPL(data: Data, fallbackTitle: String) -> StudioParsedColorPalette? {
        let text = String(decoding: data, as: UTF8.self)
        guard text.hasPrefix("GIMP Palette") else { return nil }
        var title = fallbackTitle
        var swatches: [StudioParsedColorSwatch] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Name:") {
                let n = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                if !n.isEmpty { title = n }
                continue
            }
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix("GIMP") || line.hasPrefix("Columns:") { continue }
            let tokens = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard tokens.count >= 3,
                  let r = Double(tokens[0]), let g = Double(tokens[1]), let b = Double(tokens[2]) else { continue }
            let name = tokens.count > 3 ? tokens.dropFirst(3).joined(separator: " ") : "Color \(swatches.count + 1)"
            swatches.append(StudioParsedColorSwatch(
                id: swatches.count,
                name: name,
                r: min(max(r / 255.0, 0), 1),
                g: min(max(g / 255.0, 0), 1),
                b: min(max(b / 255.0, 0), 1),
                spaceTag: "RGB"
            ))
            if swatches.count >= 64 { break }
        }
        guard !swatches.isEmpty else { return nil }
        return StudioParsedColorPalette(title: title, formatLabel: "GIMP GPL", swatches: swatches)
    }

    static func encodeASE(title: String, swatches: [StudioParsedColorSwatch]) -> Data {
        var out = Data([0x41, 0x53, 0x45, 0x46]) // "ASEF"
        func appendU16(_ v: UInt16, to d: inout Data) {
            var be = v.bigEndian
            withUnsafeBytes(of: &be) { d.append(contentsOf: $0) }
        }
        func appendU32(_ v: UInt32, to d: inout Data) {
            var be = v.bigEndian
            withUnsafeBytes(of: &be) { d.append(contentsOf: $0) }
        }
        func appendF32(_ v: Float, to d: inout Data) {
            appendU32(v.bitPattern, to: &d)
        }
        func appendUTF16BE(_ str: String, to d: inout Data) {
            let units = Array(str.utf16)
            appendU16(UInt16(units.count + 1), to: &d)
            for u in units { appendU16(u, to: &d) }
            appendU16(0, to: &d)
        }

        appendU16(1, to: &out) // major version
        appendU16(0, to: &out) // minor version
        appendU32(UInt32(swatches.count + 2), to: &out) // group start + entries + group end

        // Group start block (0xC001)
        var groupBody = Data()
        appendUTF16BE(title, to: &groupBody)
        appendU16(0xC001, to: &out)
        appendU32(UInt32(groupBody.count), to: &out)
        out.append(groupBody)

        // Color entry blocks (0x0001)
        for sw in swatches {
            var body = Data()
            appendUTF16BE(sw.name, to: &body)
            body.append(contentsOf: [0x52, 0x47, 0x42, 0x20]) // "RGB "
            appendF32(Float(sw.r), to: &body)
            appendF32(Float(sw.g), to: &body)
            appendF32(Float(sw.b), to: &body)
            appendU16(2, to: &body) // Normal swatch type (0=Global, 1=Spot, 2=Normal)
            appendU16(0x0001, to: &out)
            appendU32(UInt32(body.count), to: &out)
            out.append(body)
        }

        // Group end block (0xC002)
        appendU16(0xC002, to: &out)
        appendU32(0, to: &out)
        return out
    }

    private static func labToSRGB(l: Double, a: Double, b: Double) -> (Double, Double, Double) {
        let fy = (l + 16.0) / 116.0
        let fx = a / 500.0 + fy
        let fz = fy - b / 200.0
        func inv(_ t: Double) -> Double {
            t > 0.20689655 ? (t * t * t) : (3.0 * 0.20689655 * 0.20689655 * (t - 4.0 / 29.0))
        }
        let x = 0.95047 * inv(fx)
        let y = 1.00000 * inv(fy)
        let z = 1.08883 * inv(fz)
        let rl = 3.2406 * x - 1.5372 * y - 0.4986 * z
        let gl = -0.9689 * x + 1.8758 * y + 0.0415 * z
        let bl = 0.0557 * x - 0.2040 * y + 1.0570 * z
        func gamma(_ c: Double) -> Double {
            let cl = min(max(c, 0), 1)
            return cl <= 0.0031308 ? 12.92 * cl : 1.055 * pow(cl, 1.0 / 2.4) - 0.055
        }
        return (gamma(rl), gamma(gl), gamma(bl))
    }
}

nonisolated struct StudioParsedDynamicHEICInfo: @unchecked Sendable {
    let frameCount: Int
    let isAppearanceDynamic: Bool
    let lightIndex: Int
    let darkIndex: Int
    let lightImage: CGImage
    let darkImage: CGImage
    let pixelWidth: Int
    let pixelHeight: Int
}

// MARK: - StudioPrismAppleEngines Namespace

nonisolated enum StudioPrismAppleEngines {

    // MARK: - Lightweight Pre-Typing Probes

    struct ImageAestheticsPoseProbe: Sendable {
        var isBlurryOrSoft: Bool = false
        var aestheticsScore: Double? = nil
        var hasFullBodyPose: Bool = false
        var detectedJointCount: Int = 0
        var averageLuminance: Double = 0.5
        var barcodePayloadHint: String? = nil
    }

    struct AudioTransientHapticProbe: Sendable {
        var isHapticFriendly: Bool = false
        var transientImpactScore: Double = 0
        var subBassEnergy: Double = 0
    }

    static func computeAverageLuminance(cgImage: CGImage) -> Double {
        let size = 32
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixels,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: size * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return 0.5 }
        ctx.interpolationQuality = .low
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: size, height: size))

        var sum: Double = 0
        let count = size * size
        for i in 0..<count {
            let p = i * 4
            sum += (0.2126 * Double(pixels[p]) + 0.7152 * Double(pixels[p + 1]) + 0.0722 * Double(pixels[p + 2])) / 255.0
        }
        return sum / Double(count)
    }

    static func computeLaplacianSharpness(cgImage: CGImage) -> Double {
        let w = 96
        let h = 96
        var gray = [UInt8](repeating: 0, count: w * h)
        let cs = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: &gray,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return 100.0 }
        ctx.interpolationQuality = .medium
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))

        var floats = [Float](repeating: 0, count: w * h)
        vDSP_vfltu8(gray, 1, &floats, 1, vDSP_Length(w * h))

        var sumSq: Double = 0
        var sum: Double = 0
        var n = 0
        for y in 1..<(h - 1) {
            let row = y * w
            for x in 1..<(w - 1) {
                let c = floats[row + x]
                let lap = Double(floats[row - w + x] + floats[row + w + x] + floats[row + x - 1] + floats[row + x + 1] - 4.0 * c)
                sum += lap
                sumSq += lap * lap
                n += 1
            }
        }
        guard n > 0 else { return 100.0 }
        let mean = sum / Double(n)
        return max(0, sumSq / Double(n) - mean * mean)
    }

    static func probeImageAestheticsAndPose(cgImage: CGImage) async -> ImageAestheticsPoseProbe {
        var result = ImageAestheticsPoseProbe()
        result.averageLuminance = computeAverageLuminance(cgImage: cgImage)
        let sharpness = computeLaplacianSharpness(cgImage: cgImage)
        if sharpness < 18.0 && cgImage.width >= 320 && cgImage.height >= 320 {
            result.isBlurryOrSoft = true
        }

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        let poseReq = VNDetectHumanBodyPoseRequest()
        let barcodeReq = VNDetectBarcodesRequest()
        let aestheticsReq = VNCalculateImageAestheticsScoresRequest()

        try? handler.perform([poseReq, barcodeReq, aestheticsReq])

        if let obs = poseReq.results?.first,
           let pts = try? obs.recognizedPoints(.all) {
            let confident = pts.values.filter { $0.confidence >= 0.42 }.count
            result.detectedJointCount = confident
            if confident >= 8 {
                result.hasFullBodyPose = true
            }
        }

        if let firstCode = barcodeReq.results?.first,
           let payload = firstCode.payloadStringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
           !payload.isEmpty {
            let lower = payload.lowercased()
            if lower.hasPrefix("wifi:") {
                result.barcodePayloadHint = "Wi-Fi"
            } else if lower.hasPrefix("begin:vcard") {
                result.barcodePayloadHint = "vCard"
            } else if lower.hasPrefix("http://") || lower.hasPrefix("https://"),
                      let host = URL(string: payload)?.host() {
                result.barcodePayloadHint = host
            } else if payload.count <= 24 {
                result.barcodePayloadHint = payload
            } else {
                result.barcodePayloadHint = firstCode.symbology.rawValue.replacingOccurrences(of: "VNBarcodeSymbology", with: "")
            }
        }

        if let aes = aestheticsReq.results?.first {
            result.aestheticsScore = Double(aes.overallScore)
        }
        return result
    }

    static func probeVideoBodyPose(url: URL) async -> (hasFullBodyPose: Bool, jointCount: Int) {
        await SecurityScopedResourceAccess.withAccess(to: url) {
            let asset = AVURLAsset(url: url)
            let dur = (try? await asset.load(.duration)).map(CMTimeGetSeconds) ?? 0
            let sampleSec = dur.isFinite && dur > 0.6 ? min(dur * 0.25, 3.0) : 0.0
            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 640, height: 640)
            guard let cg = try? await gen.image(at: CMTime(seconds: sampleSec, preferredTimescale: 600)).image else {
                return (false, 0)
            }
            let req = VNDetectHumanBodyPoseRequest()
            let handler = VNImageRequestHandler(cgImage: cg, options: [:])
            try? handler.perform([req])
            if let obs = req.results?.first,
               let pts = try? obs.recognizedPoints(.all) {
                let count = pts.values.filter { $0.confidence >= 0.42 }.count
                return (count >= 8, count)
            }
            return (false, 0)
        }
    }

    static func probeAudioTransientHapticProfile(url: URL) async -> AudioTransientHapticProbe {
        guard let mono = await readMonoSamples(url: url, sampleRate: 16_000, maxSeconds: 18),
              mono.count >= 4096 else {
            return AudioTransientHapticProbe()
        }
        let hop = 512
        let frameCount = mono.count / hop
        guard frameCount >= 8 else { return AudioTransientHapticProbe() }

        var energies = [Float](repeating: 0, count: frameCount)
        for i in 0..<frameCount {
            var rms: Float = 0
            mono.withUnsafeBufferPointer { buf in
                vDSP_rmsqv(buf.baseAddress! + i * hop, 1, &rms, vDSP_Length(hop))
            }
            energies[i] = rms
        }

        var meanE: Float = 0
        var maxE: Float = 0
        vDSP_meanv(energies, 1, &meanE, vDSP_Length(frameCount))
        vDSP_maxv(energies, 1, &maxE, vDSP_Length(frameCount))
        guard meanE > 0.008 else { return AudioTransientHapticProbe() }

        var fluxSum: Float = 0
        var sharpPeaks = 0
        let threshold = meanE * 0.65
        for i in 1..<frameCount {
            let diff = max(0, energies[i] - energies[i - 1])
            fluxSum += diff
            if diff > threshold { sharpPeaks += 1 }
        }
        let crest = Double(maxE / max(meanE, 1e-4))
        let peakRate = Double(sharpPeaks) / max(1.0, Double(mono.count) / 16_000.0)
        let impact = min(1.0, (Double(fluxSum) / Double(frameCount) / Double(meanE)) * 2.2)

        // Simple 1-pole low-pass (<140 Hz @ 16kHz) sub-bass energy ratio
        let alpha: Float = 0.053
        var lp: Float = 0
        var bassSq: Float = 0
        var totalSq: Float = 0
        let strideStep = 2
        var idx = 0
        while idx < mono.count {
            let s = mono[idx]
            lp += alpha * (s - lp)
            bassSq += lp * lp
            totalSq += s * s
            idx += strideStep
        }
        let bassRatio = Double(sqrt(bassSq / max(totalSq, 1e-6)))
        let isHapticFriendly = (peakRate >= 0.45 && crest >= 2.0) || bassRatio >= 0.36
        return AudioTransientHapticProbe(
            isHapticFriendly: isHapticFriendly,
            transientImpactScore: impact,
            subBassEnergy: bassRatio
        )
    }

    static func inspectDynamicHEIC(url: URL, maxPixelSize: Int = 1280) -> StudioParsedDynamicHEICInfo? {
        let ext = url.pathExtension.lowercased()
        guard ext == "heic" || ext == "heics" || ext == "heif" else { return nil }
        return SecurityScopedResourceAccess.withAccess(to: url) {
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let count = CGImageSourceGetCount(src)
            guard count >= 2 else { return nil }

            var isAppearance = false
            var lightIdx = 0
            var darkIdx = 1

            if let meta = CGImageSourceCopyMetadataAtIndex(src, 0, nil) {
                if let tags = CGImageMetadataCopyTags(meta) as? [CGImageMetadataTag] {
                    for tag in tags {
                        let name = (CGImageMetadataTagCopyName(tag) as String?)?.lowercased() ?? ""
                        if name == "apr" || name == "solar" || name == "h24" {
                            isAppearance = true
                            if name == "apr",
                               let b64 = CGImageMetadataTagCopyValue(tag) as? String,
                               let plistData = Data(base64Encoded: b64),
                               let dict = (try? PropertyListSerialization.propertyList(from: plistData, format: nil)) as? [String: Any] {
                                if let l = dict["l"] as? Int, l >= 0, l < count { lightIdx = l }
                                if let d = dict["d"] as? Int, d >= 0, d < count { darkIdx = d }
                            }
                        }
                    }
                }
            }
            if ext == "heics" { isAppearance = true }
            if !isAppearance && count != 2 { return nil }
            if !isAppearance {
                // Skip animated multi-frame HEICS unless explicitly 2-frame Light/Dark
                if let p0 = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
                   let heics = p0[kCGImagePropertyHEICSDictionary] as? [CFString: Any],
                   heics[kCGImagePropertyHEICSDelayTime] != nil {
                    return nil
                }
            }

            let thumbOpts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                kCGImageSourceCreateThumbnailWithTransform: true
            ]
            guard let imgA = CGImageSourceCreateThumbnailAtIndex(src, lightIdx, thumbOpts as CFDictionary)
                ?? CGImageSourceCreateImageAtIndex(src, lightIdx, nil),
                  let imgB = CGImageSourceCreateThumbnailAtIndex(src, darkIdx, thumbOpts as CFDictionary)
                ?? CGImageSourceCreateImageAtIndex(src, darkIdx, nil) else { return nil }

            if !isAppearance {
                let lumA = computeAverageLuminance(cgImage: imgA)
                let lumB = computeAverageLuminance(cgImage: imgB)
                guard abs(lumA - lumB) >= 0.14 else { return nil }
                if lumA < lumB {
                    swap(&lightIdx, &darkIdx)
                    return StudioParsedDynamicHEICInfo(
                        frameCount: count,
                        isAppearanceDynamic: true,
                        lightIndex: lightIdx,
                        darkIndex: darkIdx,
                        lightImage: imgB,
                        darkImage: imgA,
                        pixelWidth: imgB.width,
                        pixelHeight: imgB.height
                    )
                }
            }

            let rawProps = CGImageSourceCopyPropertiesAtIndex(src, lightIdx, nil) as? [CFString: Any]
            let pw = (rawProps?[kCGImagePropertyPixelWidth] as? Int) ?? imgA.width
            let ph = (rawProps?[kCGImagePropertyPixelHeight] as? Int) ?? imgA.height
            return StudioParsedDynamicHEICInfo(
                frameCount: count,
                isAppearanceDynamic: isAppearance,
                lightIndex: lightIdx,
                darkIndex: darkIdx,
                lightImage: imgA,
                darkImage: imgB,
                pixelWidth: pw,
                pixelHeight: ph
            )
        }
    }

    // MARK: - 1. Audio -> CoreHaptics Tactile Pattern Engine (.ahap)

    static func generateHapticPatternAHAP(
        _ file: IntentFile,
        preset: String = "balanced",
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, transientCount: Int, continuousCount: Int, durationSeconds: Double, presetLabel: String) {
        onSubProgress?(0.08)
        let src = try materialize(file, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let sr = 22_050.0
        guard let mono = await readMonoSamples(url: src.url, sampleRate: sr, maxSeconds: 180.0),
              mono.count >= 2048 else {
            throw StudioPrismEngineError.audioReadFailed
        }
        try Task.checkCancellation()
        onSubProgress?(0.30)

        let fftSize = 1024
        let halfFFT = fftSize / 2
        let hopSize = 512 // ~23.2 ms resolution
        let log2n = vDSP_Length(log2(Double(fftSize)))
        guard let fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else {
            throw StudioPrismEngineError.hapticGenerationFailed
        }
        defer { vDSP_destroy_fftsetup(fftSetup) }

        var hann = [Float](repeating: 0, count: fftSize)
        vDSP_hann_window(&hann, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))

        let frameCount = max(0, (mono.count - fftSize) / hopSize + 1)
        guard frameCount >= 4 else { throw StudioPrismEngineError.hapticGenerationFailed }

        var flux = [Float](repeating: 0, count: frameCount)
        var bassEnv = [Float](repeating: 0, count: frameCount)
        var centroid = [Float](repeating: 0.5, count: frameCount)
        var prevMag = [Float](repeating: 0, count: halfFFT)
        var windowBuf = [Float](repeating: 0, count: fftSize)
        var realp = [Float](repeating: 0, count: halfFFT)
        var imagp = [Float](repeating: 0, count: halfFFT)
        var mags = [Float](repeating: 0, count: halfFFT)

        let binHz = Float(sr) / Float(fftSize)
        let bassMaxBin = max(2, min(halfFFT - 1, Int(150.0 / binHz)))
        let sharpMaxBin = max(bassMaxBin + 2, min(halfFFT - 1, Int(6_500.0 / binHz)))

        for f in 0..<frameCount {
            if f.isMultiple(of: 256) {
                try Task.checkCancellation()
                onSubProgress?(0.30 + 0.35 * (Double(f) / Double(frameCount)))
            }
            let offset = f * hopSize
            mono.withUnsafeBufferPointer { buf in
                vDSP_vmul(buf.baseAddress! + offset, 1, hann, 1, &windowBuf, 1, vDSP_Length(fftSize))
            }
            realp.withUnsafeMutableBufferPointer { rBuf in
                imagp.withUnsafeMutableBufferPointer { iBuf in
                    var split = DSPSplitComplex(realp: rBuf.baseAddress!, imagp: iBuf.baseAddress!)
                    windowBuf.withUnsafeBytes { raw in
                        let cPtr = raw.bindMemory(to: DSPComplex.self).baseAddress!
                        vDSP_ctoz(cPtr, 2, &split, 1, vDSP_Length(halfFFT))
                    }
                    vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                    vDSP_zvmags(&split, 1, &mags, 1, vDSP_Length(halfFFT))
                }
            }
            var countI = Int32(halfFFT)
            vvsqrtf(&mags, mags, &countI)

            var fSum: Float = 0
            var bSum: Float = 0
            var weightedBin: Float = 0
            var totalMag: Float = 0
            for k in 1..<sharpMaxBin {
                let m = mags[k]
                let d = m - prevMag[k]
                if d > 0 { fSum += d }
                if k <= bassMaxBin { bSum += m * m }
                weightedBin += Float(k) * m
                totalMag += m
            }
            prevMag = mags
            flux[f] = fSum
            bassEnv[f] = sqrt(bSum / Float(bassMaxBin))
            if totalMag > 1e-5 {
                let normC = (weightedBin / totalMag) / Float(sharpMaxBin)
                centroid[f] = min(max(pow(normC, 0.55), 0.08), 0.98)
            }
        }

        let normPreset = preset.lowercased()
        let (sensitivity, minGapSec, sharpnessBias, bassThresholdMul, presetLabel): (Float, Double, Double, Float, String) = {
            if normPreset.contains("bass") || normPreset.contains("drop") || normPreset.contains("베이스") {
                return (1.35, 0.095, -0.22, 0.85, "Bass Drop")
            } else if normPreset.contains("crisp") || normPreset.contains("ui") || normPreset.contains("sharp") || normPreset.contains("또렷") {
                return (1.15, 0.065, 0.24, 1.55, "Crisp Tactile")
            } else if normPreset.contains("cinema") || normPreset.contains("rumble") || normPreset.contains("시네마") {
                return (1.45, 0.11, -0.15, 0.72, "Cinema Rumble")
            }
            return (1.28, 0.08, 0.0, 1.05, "Balanced")
        }()

        var maxFlux: Float = 0
        vDSP_maxv(flux, 1, &maxFlux, vDSP_Length(frameCount))
        var maxBass: Float = 0
        var meanBass: Float = 0
        vDSP_maxv(bassEnv, 1, &maxBass, vDSP_Length(frameCount))
        vDSP_meanv(bassEnv, 1, &meanBass, vDSP_Length(frameCount))
        guard maxFlux > 1e-5 else { throw StudioPrismEngineError.hapticGenerationFailed }

        var patternEntries: [[String: Any]] = []
        var transientCount = 0
        var continuousCount = 0
        var lastTransientTime = -1.0
        let localWin = 12

        // 1) Transient onset hits
        for f in 1..<(frameCount - 1) {
            let cur = flux[f]
            guard cur > flux[f - 1] && cur >= flux[f + 1] else { continue }
            let lo = max(0, f - localWin)
            let hi = min(frameCount - 1, f + localWin)
            var localSum: Float = 0
            for j in lo...hi { localSum += flux[j] }
            let localMean = localSum / Float(hi - lo + 1)
            guard cur > localMean * sensitivity && cur > maxFlux * 0.14 else { continue }

            let t = Double(f * hopSize) / sr
            guard t - lastTransientTime >= minGapSec else { continue }
            lastTransientTime = t

            let rawInt = Double(cur / maxFlux)
            let intensity = min(1.0, max(0.24, pow(rawInt, 0.58)))
            let sharpness = min(0.98, max(0.08, Double(centroid[f]) + sharpnessBias))

            patternEntries.append([
                "Event": [
                    "Time": (t * 1000.0).rounded() / 1000.0,
                    "EventType": "HapticTransient",
                    "EventParameters": [
                        ["ParameterID": "HapticIntensity", "ParameterValue": (intensity * 1000.0).rounded() / 1000.0],
                        ["ParameterID": "HapticSharpness", "ParameterValue": (sharpness * 1000.0).rounded() / 1000.0]
                    ]
                ]
            ])
            transientCount += 1
            if transientCount >= 420 { break }
        }

        // 2) Continuous sub-bass swells
        if maxBass > 1e-5 {
            let bassGate = max(meanBass * bassThresholdMul, maxBass * 0.30)
            var f = 0
            while f < frameCount && continuousCount < 140 {
                if bassEnv[f] >= bassGate {
                    let startF = f
                    var peakB = bassEnv[f]
                    while f < frameCount && bassEnv[f] >= bassGate * 0.72 {
                        peakB = max(peakB, bassEnv[f])
                        f += 1
                    }
                    let durSec = Double((f - startF) * hopSize) / sr
                    if durSec >= 0.14 {
                        let startSec = Double(startF * hopSize) / sr
                        let clampedDur = min(durSec, 3.2)
                        let intensity = min(0.92, max(0.22, Double(peakB / maxBass) * 0.82))
                        let sharpness = min(0.45, max(0.06, 0.18 + sharpnessBias * 0.35))
                        patternEntries.append([
                            "Event": [
                                "Time": (startSec * 1000.0).rounded() / 1000.0,
                                "EventType": "HapticContinuous",
                                "EventDuration": (clampedDur * 1000.0).rounded() / 1000.0,
                                "EventParameters": [
                                    ["ParameterID": "HapticIntensity", "ParameterValue": (intensity * 1000.0).rounded() / 1000.0],
                                    ["ParameterID": "HapticSharpness", "ParameterValue": (sharpness * 1000.0).rounded() / 1000.0]
                                ]
                            ]
                        ])
                        continuousCount += 1
                    }
                } else {
                    f += 1
                }
            }
        }

        guard !patternEntries.isEmpty else { throw StudioPrismEngineError.hapticGenerationFailed }
        patternEntries.sort {
            let ta = (($0["Event"] as? [String: Any])?["Time"] as? Double) ?? 0
            let tb = (($1["Event"] as? [String: Any])?["Time"] as? Double) ?? 0
            return ta < tb
        }

        onSubProgress?(0.82)
        let stem = safeStem(from: file.filename, fallback: "Haptics")
        let root: [String: Any] = [
            "Version": 1.0,
            "Metadata": [
                "Project": "\(stem) (\(presetLabel))",
                "Created": ISO8601DateFormatter().string(from: .now),
                "Description": "Generated on-device by MyConverter Studio via Accelerate vDSP spectral-flux analysis."
            ],
            "Pattern": patternEntries
        ]
        let jsonData = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        let outDir = try studioOutputDirectory()
        let outName = "\(stem)_haptics.ahap"
        let outURL = outDir.appending(path: outName, directoryHint: .notDirectory)
        try jsonData.write(to: outURL, options: .atomic)
        onSubProgress?(1.0)

        let dur = Double(mono.count) / sr
        return (makeOutputFile(url: outURL, filename: outName), transientCount, continuousCount, dur, presetLabel)
    }

    // MARK: - 2. Dynamic Light/Dark Appearance Wallpaper Builder (.heic)

    static func createDynamicAppearanceWallpaperHEIC(
        _ files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, synthesizedDark: Bool, width: Int, height: Int) {
        let imageFiles = files.filter { StudioWorkspaceModel.isImageFile($0) }
        guard let first = imageFiles.first else { throw StudioPrismEngineError.unsupportedInput }
        onSubProgress?(0.12)

        let srcA = try materialize(first, fallbackExtension: "png")
        defer { if srcA.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: srcA.url) } }
        guard let imgA = loadOrientedCGImage(from: srcA.url, maxPixelSize: 3840) else {
            throw StudioPrismEngineError.wallpaperRenderFailed
        }

        let lightCG: CGImage
        let darkCG: CGImage
        let synthesizedDark: Bool

        if imageFiles.count >= 2 {
            let srcB = try materialize(imageFiles[1], fallbackExtension: "png")
            defer { if srcB.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: srcB.url) } }
            guard let rawB = loadOrientedCGImage(from: srcB.url, maxPixelSize: 3840) else {
                throw StudioPrismEngineError.wallpaperRenderFailed
            }
            onSubProgress?(0.40)
            let targetW = max(imgA.width, rawB.width)
            let targetH = max(imgA.height, rawB.height)
            let normA = aspectFillCGImage(imgA, width: targetW, height: targetH) ?? imgA
            let normB = aspectFillCGImage(rawB, width: targetW, height: targetH) ?? rawB
            let lumA = computeAverageLuminance(cgImage: normA)
            let lumB = computeAverageLuminance(cgImage: normB)
            if lumA >= lumB {
                lightCG = normA
                darkCG = normB
            } else {
                lightCG = normB
                darkCG = normA
            }
            synthesizedDark = false
        } else {
            onSubProgress?(0.36)
            lightCG = imgA
            guard let generated = synthesizeTwilightDarkVariant(from: imgA) else {
                throw StudioPrismEngineError.wallpaperRenderFailed
            }
            darkCG = generated
            synthesizedDark = true
        }
        try Task.checkCancellation()
        onSubProgress?(0.68)

        // Build Apple desktop appearance XMP: apple_desktop:apr = base64(binary plist {"l": 0, "d": 1})
        let aprDict: [String: Int] = ["l": 0, "d": 1]
        let plistData = try PropertyListSerialization.data(fromPropertyList: aprDict, format: .binary, options: 0)
        let b64 = plistData.base64EncodedString()
        let mutableMeta = CGImageMetadataCreateMutable()
        let ns = "http://ns.apple.com/namespace/1.0/" as CFString
        let prefix = "apple_desktop" as CFString
        CGImageMetadataRegisterNamespaceForPrefix(mutableMeta, ns, prefix, nil)
        if let tag = CGImageMetadataTagCreate(ns, prefix, "apr" as CFString, .string, b64 as CFString) {
            CGImageMetadataSetTagWithPath(mutableMeta, nil, "apple_desktop:apr" as CFString, tag)
        }

        let stem = safeStem(from: first.filename, fallback: "DynamicWallpaper")
        let outDir = try studioOutputDirectory()
        let outName = "\(stem)_dynamic.heic"
        let outURL = outDir.appending(path: outName, directoryHint: .notDirectory)

        guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.heic.identifier as CFString, 2, nil) else {
            throw StudioPrismEngineError.wallpaperRenderFailed
        }
        let imgOpts: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.90
        ]
        CGImageDestinationAddImageAndMetadata(dest, lightCG, mutableMeta, imgOpts as CFDictionary)
        CGImageDestinationAddImage(dest, darkCG, imgOpts as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw StudioPrismEngineError.wallpaperRenderFailed
        }

        onSubProgress?(1.0)
        return (makeOutputFile(url: outURL, filename: outName), synthesizedDark, lightCG.width, lightCG.height)
    }

    private static func synthesizeTwilightDarkVariant(from cgImage: CGImage) -> CGImage? {
        let ciContext = CIContext(options: [.useSoftwareRenderer: false])
        var img = CIImage(cgImage: cgImage)
        let extent = img.extent

        // 1) Lower exposure gracefully for dark-mode comfort
        if let exp = CIFilter(name: "CIExposureAdjust") {
            exp.setValue(img, forKey: kCIInputImageKey)
            exp.setValue(-1.28, forKey: kCIInputEVKey)
            if let out = exp.outputImage { img = out }
        }
        // 2) Shift into cinematic cool twilight blue-hour temperature
        if let temp = CIFilter(name: "CITemperatureAndTint") {
            temp.setValue(img, forKey: kCIInputImageKey)
            temp.setValue(CIVector(x: 6500, y: 0), forKey: "inputNeutral")
            temp.setValue(CIVector(x: 9200, y: -14), forKey: "inputTargetNeutral")
            if let out = temp.outputImage { img = out }
        }
        // 3) Deepen shadows while preserving delicate luminous contrast
        if let ctrl = CIFilter(name: "CIColorControls") {
            ctrl.setValue(img, forKey: kCIInputImageKey)
            ctrl.setValue(0.88, forKey: kCIInputSaturationKey)
            ctrl.setValue(1.14, forKey: kCIInputContrastKey)
            ctrl.setValue(-0.04, forKey: kCIInputBrightnessKey)
            if let out = ctrl.outputImage { img = out }
        }
        // 4) Soft vignette for OLED/Liquid Glass desktop framing
        if let vig = CIFilter(name: "CIVignette") {
            vig.setValue(img, forKey: kCIInputImageKey)
            vig.setValue(0.95, forKey: kCIInputIntensityKey)
            vig.setValue(1.8, forKey: kCIInputRadiusKey)
            if let out = vig.outputImage { img = out }
        }
        return ciContext.createCGImage(img.cropped(to: extent), from: extent)
    }

    // MARK: - 3. Vision AI Human Body Pose & Biomechanics Analyzer (.png / .mp4)

    struct PoseMetricsSummary: Sendable {
        let jointCount: Int
        let symmetryScore: Int
        let leftKneeDeg: Int?
        let rightKneeDeg: Int?
        let leftElbowDeg: Int?
        let rightElbowDeg: Int?
        let torsoLeanDeg: Int?
    }

    static func analyzeBodyPoseBiomechanics(
        _ file: IntentFile,
        style: String = "neon",
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, summary: PoseMetricsSummary, isVideo: Bool) {
        let isVideo = StudioWorkspaceModel.isVideoFile(file)
        if isVideo {
            return try await renderVideoBodyPose(file, style: style, onSubProgress: onSubProgress)
        } else {
            return try await renderImageBodyPose(file, style: style, onSubProgress: onSubProgress)
        }
    }

    private static let poseSkeletonConnections: [(VNHumanBodyPoseObservation.JointName, VNHumanBodyPoseObservation.JointName)] = [
        (.nose, .neck),
        (.neck, .leftShoulder), (.neck, .rightShoulder),
        (.leftShoulder, .leftElbow), (.leftElbow, .leftWrist),
        (.rightShoulder, .rightElbow), (.rightElbow, .rightWrist),
        (.neck, .root),
        (.root, .leftHip), (.root, .rightHip),
        (.leftHip, .leftKnee), (.leftKnee, .leftAnkle),
        (.rightHip, .rightKnee), (.rightKnee, .rightAnkle),
        (.leftShoulder, .leftHip), (.rightShoulder, .rightHip)
    ]

    private static func extractPosePoints(from cgImage: CGImage) -> [VNHumanBodyPoseObservation.JointName: CGPoint] {
        let req = VNDetectHumanBodyPoseRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try? handler.perform([req])
        guard let obs = req.results?.first,
              let all = try? obs.recognizedPoints(.all) else { return [:] }
        var map: [VNHumanBodyPoseObservation.JointName: CGPoint] = [:]
        for (name, pt) in all where pt.confidence >= 0.34 {
            map[name] = CGPoint(x: pt.location.x, y: pt.location.y) // normalized bottom-left origin
        }
        return map
    }

    private static func angleDegrees(a: CGPoint?, vertex: CGPoint?, c: CGPoint?) -> Int? {
        guard let a, let v = vertex, let c else { return nil }
        let v1 = CGVector(dx: a.x - v.x, dy: a.y - v.y)
        let v2 = CGVector(dx: c.x - v.x, dy: c.y - v.y)
        let m1 = hypot(v1.dx, v1.dy)
        let m2 = hypot(v2.dx, v2.dy)
        guard m1 > 1e-4 && m2 > 1e-4 else { return nil }
        let cosA = min(1.0, max(-1.0, (v1.dx * v2.dx + v1.dy * v2.dy) / (m1 * m2)))
        return Int((acos(cosA) * 180.0 / .pi).rounded())
    }

    private static func computePoseMetrics(_ pts: [VNHumanBodyPoseObservation.JointName: CGPoint]) -> PoseMetricsSummary {
        let lk = angleDegrees(a: pts[.leftHip], vertex: pts[.leftKnee], c: pts[.leftAnkle])
        let rk = angleDegrees(a: pts[.rightHip], vertex: pts[.rightKnee], c: pts[.rightAnkle])
        let le = angleDegrees(a: pts[.leftShoulder], vertex: pts[.leftElbow], c: pts[.leftWrist])
        let re = angleDegrees(a: pts[.rightShoulder], vertex: pts[.rightElbow], c: pts[.rightWrist])

        var lean: Int? = nil
        if let neck = pts[.neck], let root = pts[.root] {
            let dx = neck.x - root.x
            let dy = neck.y - root.y
            if hypot(dx, dy) > 1e-3 {
                lean = Int((abs(atan2(dx, dy)) * 180.0 / .pi).rounded())
            }
        }

        var penalties: Double = 0
        var checks = 0
        if let ls = pts[.leftShoulder], let rs = pts[.rightShoulder] {
            penalties += min(30, abs(ls.y - rs.y) * 260)
            checks += 1
        }
        if let lh = pts[.leftHip], let rh = pts[.rightHip] {
            penalties += min(30, abs(lh.y - rh.y) * 260)
            checks += 1
        }
        if let lk, let rk {
            penalties += min(25, Double(abs(lk - rk)) * 0.45)
            checks += 1
        }
        let sym = checks > 0 ? max(45, min(100, Int((100.0 - penalties / Double(checks) * 1.4).rounded()))) : 88
        return PoseMetricsSummary(
            jointCount: pts.count,
            symmetryScore: sym,
            leftKneeDeg: lk,
            rightKneeDeg: rk,
            leftElbowDeg: le,
            rightElbowDeg: re,
            torsoLeanDeg: lean
        )
    }

    private static func drawPoseOverlay(
        in ctx: CGContext,
        size: CGSize,
        baseImage: CGImage,
        points: [VNHumanBodyPoseObservation.JointName: CGPoint],
        metrics: PoseMetricsSummary,
        style: String
    ) {
        ctx.draw(baseImage, in: CGRect(origin: .zero, size: size))
        let lowerStyle = style.lowercased()
        let lineColor: CGColor
        let glowColor: CGColor
        let jointFill: CGColor
        if lowerStyle.contains("clinic") || lowerStyle.contains("studio") {
            lineColor = CGColor(red: 0.16, green: 0.86, blue: 0.72, alpha: 0.94)
            glowColor = CGColor(red: 0.08, green: 0.70, blue: 0.95, alpha: 0.55)
            jointFill = CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
        } else if lowerStyle.contains("min") || lowerStyle.contains("white") {
            lineColor = CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.92)
            glowColor = CGColor(red: 0.85, green: 0.92, blue: 1.0, alpha: 0.45)
            jointFill = CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
        } else {
            lineColor = CGColor(red: 0.28, green: 0.94, blue: 1.0, alpha: 0.96)
            glowColor = CGColor(red: 0.62, green: 0.36, blue: 1.0, alpha: 0.65)
            jointFill = CGColor(red: 1.0, green: 0.42, blue: 0.76, alpha: 1.0)
        }

        let scale = max(1.0, min(size.width, size.height) / 720.0)
        func toPx(_ n: CGPoint) -> CGPoint {
            CGPoint(x: n.x * size.width, y: n.y * size.height)
        }

        // Glow skeleton bones
        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.setStrokeColor(lineColor)
        ctx.setLineWidth(4.0 * scale)
        ctx.setShadow(offset: .zero, blur: 14.0 * scale, color: glowColor)
        for (aName, bName) in poseSkeletonConnections {
            guard let a = points[aName], let b = points[bName] else { continue }
            ctx.beginPath()
            ctx.move(to: toPx(a))
            ctx.addLine(to: toPx(b))
            ctx.strokePath()
        }
        ctx.restoreGState()

        // Joint nodes
        let r = 6.2 * scale
        for (_, pt) in points {
            let p = toPx(pt)
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.92))
            ctx.fillEllipse(in: CGRect(x: p.x - r * 1.25, y: p.y - r * 1.25, width: r * 2.5, height: r * 2.5))
            ctx.setFillColor(jointFill)
            ctx.fillEllipse(in: CGRect(x: p.x - r * 0.78, y: p.y - r * 0.78, width: r * 1.56, height: r * 1.56))
        }

        // Inline angle pills beside detected knees/elbows
        let callouts: [(VNHumanBodyPoseObservation.JointName, Int?)] = [
            (.leftKnee, metrics.leftKneeDeg),
            (.rightKnee, metrics.rightKneeDeg),
            (.leftElbow, metrics.leftElbowDeg),
            (.rightElbow, metrics.rightElbowDeg)
        ]
        for (joint, deg) in callouts {
            guard let deg, let pt = points[joint] else { continue }
            let p = toPx(pt)
            let label = "\(deg)°"
            let pillW = 48.0 * scale
            let pillH = 22.0 * scale
            let rect = CGRect(
                x: min(max(10, p.x + 12 * scale), size.width - pillW - 10),
                y: min(max(10, p.y - pillH * 0.5), size.height - pillH - 10),
                width: pillW,
                height: pillH
            )
            let path = CGPath(roundedRect: rect, cornerWidth: pillH * 0.5, cornerHeight: pillH * 0.5, transform: nil)
            ctx.setFillColor(CGColor(red: 0.06, green: 0.08, blue: 0.14, alpha: 0.74))
            ctx.addPath(path)
            ctx.fillPath()
            ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.36))
            ctx.setLineWidth(1.0 * scale)
            ctx.addPath(path)
            ctx.strokePath()
            drawCenteredCoreText(label, in: rect, ctx: ctx, fontSize: 11.5 * scale, weight: .bold, color: CGColor(red: 1, green: 1, blue: 1, alpha: 0.96))
        }

        // Minimal frosted bottom HUD badge
        var chips: [String] = ["POSE \(metrics.jointCount) PTS", "SYM \(metrics.symmetryScore)%"]
        if let lean = metrics.torsoLeanDeg { chips.append("LEAN \(lean)°") }
        let hudText = chips.joined(separator: "  ·  ")
        let hudH = 34.0 * scale
        let hudW = min(size.width - 32 * scale, CGFloat(hudText.count) * 8.2 * scale + 36 * scale)
        let hudRect = CGRect(x: 18 * scale, y: 18 * scale, width: hudW, height: hudH)
        let hudPath = CGPath(roundedRect: hudRect, cornerWidth: hudH * 0.5, cornerHeight: hudH * 0.5, transform: nil)
        ctx.setFillColor(CGColor(red: 0.05, green: 0.07, blue: 0.12, alpha: 0.70))
        ctx.addPath(hudPath)
        ctx.fillPath()
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.34))
        ctx.setLineWidth(1.1 * scale)
        ctx.addPath(hudPath)
        ctx.strokePath()
        drawCenteredCoreText(hudText, in: hudRect, ctx: ctx, fontSize: 12.0 * scale, weight: .semibold, color: CGColor(red: 1, green: 1, blue: 1, alpha: 0.95))
    }

    private static func renderImageBodyPose(
        _ file: IntentFile,
        style: String,
        onSubProgress: (@Sendable (Double) -> Void)?
    ) async throws -> (output: StudioOutputFile, summary: PoseMetricsSummary, isVideo: Bool) {
        onSubProgress?(0.15)
        let src = try materialize(file, fallbackExtension: "png")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }
        guard let cg = loadOrientedCGImage(from: src.url, maxPixelSize: 2400) else {
            throw StudioPrismEngineError.poseRenderFailed
        }
        onSubProgress?(0.45)
        let pts = extractPosePoints(from: cg)
        guard pts.count >= 4 else { throw StudioPrismEngineError.noBodyPoseDetected }
        let summary = computePoseMetrics(pts)

        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: cg.width,
            height: cg.height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw StudioPrismEngineError.poseRenderFailed }

        drawPoseOverlay(in: ctx, size: CGSize(width: cg.width, height: cg.height), baseImage: cg, points: pts, metrics: summary, style: style)
        guard let outCG = ctx.makeImage() else { throw StudioPrismEngineError.poseRenderFailed }
        onSubProgress?(0.85)

        let stem = safeStem(from: file.filename, fallback: "Pose")
        let outDir = try studioOutputDirectory()
        let outName = "\(stem)_pose_hud.png"
        let outURL = outDir.appending(path: outName, directoryHint: .notDirectory)
        guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw StudioPrismEngineError.poseRenderFailed
        }
        CGImageDestinationAddImage(dest, outCG, nil)
        guard CGImageDestinationFinalize(dest) else { throw StudioPrismEngineError.poseRenderFailed }
        onSubProgress?(1.0)
        return (makeOutputFile(url: outURL, filename: outName), summary, false)
    }

    private static func renderVideoBodyPose(
        _ file: IntentFile,
        style: String,
        onSubProgress: (@Sendable (Double) -> Void)?
    ) async throws -> (output: StudioOutputFile, summary: PoseMetricsSummary, isVideo: Bool) {
        onSubProgress?(0.08)
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let asset = AVURLAsset(url: src.url)
        let rawDur = (try? await asset.load(.duration)).map(CMTimeGetSeconds) ?? 0
        guard rawDur.isFinite && rawDur > 0.1 else { throw StudioPrismEngineError.poseRenderFailed }
        let duration = min(rawDur, 20.0)
        let fps = 24
        let totalFrames = max(12, Int((duration * Double(fps)).rounded()))

        guard let vTrack = (try? await asset.loadTracks(withMediaType: .video))?.first else {
            throw StudioPrismEngineError.poseRenderFailed
        }
        let natSize = (try? await vTrack.load(.naturalSize)) ?? CGSize(width: 1280, height: 720)
        let prefTx = (try? await vTrack.load(.preferredTransform)) ?? .identity
        let transformed = natSize.applying(prefTx)
        let rawW = abs(transformed.width)
        let rawH = abs(transformed.height)
        let maxDim: CGFloat = 1080
        let scale = min(1.0, maxDim / max(rawW, rawH))
        let outW = max(256, Int((rawW * scale) / 2.0) * 2)
        let outH = max(256, Int((rawH * scale) / 2.0) * 2)

        let stem = safeStem(from: file.filename, fallback: "PoseVideo")
        let outDir = try studioOutputDirectory()
        let outName = "\(stem)_pose_hud.mp4"
        let outURL = outDir.appending(path: outName, directoryHint: .notDirectory)
        try? FileManager.default.removeItem(at: outURL)

        let writer = try AVAssetWriter(outputURL: outURL, fileType: .mp4)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: outW,
            AVVideoHeightKey: outH,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 4_800_000,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
            ]
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: outW,
                kCVPixelBufferHeightKey as String: outH
            ]
        )
        writer.add(input)
        guard writer.startWriting() else { throw StudioPrismEngineError.poseRenderFailed }
        writer.startSession(atSourceTime: .zero)

        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.requestedTimeToleranceBefore = CMTime(seconds: 0.03, preferredTimescale: 600)
        gen.requestedTimeToleranceAfter = CMTime(seconds: 0.03, preferredTimescale: 600)
        gen.maximumSize = CGSize(width: outW, height: outH)

        var smoothed: [VNHumanBodyPoseObservation.JointName: CGPoint] = [:]
        var bestMetrics = PoseMetricsSummary(jointCount: 0, symmetryScore: 0, leftKneeDeg: nil, rightKneeDeg: nil, leftElbowDeg: nil, rightElbowDeg: nil, torsoLeanDeg: nil)
        var detectedFrames = 0
        let cs = CGColorSpaceCreateDeviceRGB()

        for f in 0..<totalFrames {
            try Task.checkCancellation()
            let t = CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps))
            guard let cg = try? await gen.image(at: t).image else { continue }
            let fitted = aspectFillCGImage(cg, width: outW, height: outH) ?? cg

            // Run Vision every frame (or smooth across consecutive frames)
            if f.isMultiple(of: 2) || smoothed.isEmpty {
                let rawPts = extractPosePoints(from: fitted)
                if rawPts.count >= 4 {
                    detectedFrames += 1
                    for (k, v) in rawPts {
                        if let prev = smoothed[k] {
                            smoothed[k] = CGPoint(x: prev.x * 0.45 + v.x * 0.55, y: prev.y * 0.45 + v.y * 0.55)
                        } else {
                            smoothed[k] = v
                        }
                    }
                }
            }

            let curMetrics = computePoseMetrics(smoothed)
            if curMetrics.jointCount > bestMetrics.jointCount { bestMetrics = curMetrics }

            guard let pool = adaptor.pixelBufferPool else { continue }
            var pbOut: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pbOut)
            guard let pb = pbOut else { continue }
            CVPixelBufferLockBaseAddress(pb, [])
            if let base = CVPixelBufferGetBaseAddress(pb),
               let ctx = CGContext(
                data: base,
                width: outW,
                height: outH,
                bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
                space: cs,
                bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
               ) {
                drawPoseOverlay(in: ctx, size: CGSize(width: outW, height: outH), baseImage: fitted, points: smoothed, metrics: curMetrics, style: style)
            }
            CVPixelBufferUnlockBaseAddress(pb, [])

            while !input.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(4))
            }
            adaptor.append(pb, withPresentationTime: t)
            if f.isMultiple(of: 6) {
                onSubProgress?(0.12 + 0.80 * (Double(f) / Double(totalFrames)))
            }
        }

        input.markAsFinished()
        await writer.finishWriting()
        guard detectedFrames > 0 else {
            try? FileManager.default.removeItem(at: outURL)
            throw StudioPrismEngineError.noBodyPoseDetected
        }
        guard writer.status == .completed else { throw StudioPrismEngineError.poseRenderFailed }
        onSubProgress?(1.0)
        return (makeOutputFile(url: outURL, filename: outName), bestMetrics, true)
    }

    // MARK: - 4. Apple Music-Style Synced Lyric Video (.mp4) & .lrc Converter

    static func convertToLRCLyrics(
        _ file: IntentFile,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, lineCount: Int) {
        onSubProgress?(0.15)
        let ext = URL(filePath: file.filename).pathExtension.lowercased()
        let stem = safeStem(from: file.filename, fallback: "Lyrics")
        let parsed: StudioParsedLRCFile

        if StudioWorkspaceModel.isAudioFile(file) || StudioWorkspaceModel.isVideoFile(file) {
            let srtIntent = GenerateVideoSubtitlesIntent()
            srtIntent.inputFile = file
            guard let res = try? await srtIntent.perform(),
                  let srtFile = res.value,
                  let raw = try? StudioAdvancedEngines.readTextFile(srtFile),
                  let p = StudioParsedLRCFile.parse(text: raw, fileExtension: "srt") else {
                throw StudioPrismEngineError.noLyricsAvailable
            }
            parsed = p
        } else {
            let raw = try StudioAdvancedEngines.readTextFile(file)
            guard let p = StudioParsedLRCFile.parse(text: raw, fileExtension: ext) else {
                throw StudioPrismEngineError.noLyricsAvailable
            }
            parsed = p
        }
        onSubProgress?(0.78)

        var outLines: [String] = [
            "[ti:\(parsed.title ?? stem)]",
            "[by:MyConverter Studio]"
        ]
        if let artist = parsed.artist, !artist.isEmpty { outLines.insert("[ar:\(artist)]", at: 1) }
        outLines.append("")
        for line in parsed.lines {
            outLines.append("\(StudioParsedLRCFile.formatLRCTimestamp(line.startTime))\(line.text)")
        }
        let content = outLines.joined(separator: "\n") + "\n"
        let outDir = try studioOutputDirectory()
        let outName = "\(stem).lrc"
        let outURL = outDir.appending(path: outName, directoryHint: .notDirectory)
        try content.data(using: .utf8)?.write(to: outURL, options: .atomic)
        onSubProgress?(1.0)
        return (makeOutputFile(url: outURL, filename: outName), parsed.lines.count)
    }

    static func createSyncedLyricVideo(
        _ files: [IntentFile],
        aspect: String = "portrait",
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, lineCount: Int, durationSeconds: Double) {
        let audioFile = files.first { StudioWorkspaceModel.isAudioFile($0) || StudioWorkspaceModel.isVideoFile($0) }
        let lyricFile = files.first {
            let ext = URL(filePath: $0.filename).pathExtension.lowercased()
            return ext == "lrc" || ext == "srt" || ext == "vtt"
        }
        let coverFile = files.first { StudioWorkspaceModel.isImageFile($0) }
        guard audioFile != nil || lyricFile != nil else { throw StudioPrismEngineError.unsupportedInput }
        onSubProgress?(0.08)

        var parsedLyrics: StudioParsedLRCFile?
        if let lyricFile, let raw = try? StudioAdvancedEngines.readTextFile(lyricFile) {
            let ext = URL(filePath: lyricFile.filename).pathExtension.lowercased()
            parsedLyrics = StudioParsedLRCFile.parse(text: raw, fileExtension: ext)
        }
        if parsedLyrics == nil, let audioFile {
            let srtIntent = GenerateVideoSubtitlesIntent()
            srtIntent.inputFile = audioFile
            if let res = try? await srtIntent.perform(),
               let srtFile = res.value,
               let raw = try? StudioAdvancedEngines.readTextFile(srtFile) {
                parsedLyrics = StudioParsedLRCFile.parse(text: raw, fileExtension: "srt")
            }
        }
        guard let lyrics = parsedLyrics, !lyrics.lines.isEmpty else {
            throw StudioPrismEngineError.noLyricsAvailable
        }
        try Task.checkCancellation()
        onSubProgress?(0.26)

        var matAudio: (url: URL, ownsTemp: Bool)?
        if let audioFile {
            matAudio = try materialize(audioFile, fallbackExtension: "m4a")
        }
        defer { if let m = matAudio, m.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: m.url) } }

        var coverCG: CGImage?
        var tintA: (Double, Double, Double) = (0.38, 0.24, 0.88)
        var tintB: (Double, Double, Double) = (0.94, 0.28, 0.56)
        var tintC: (Double, Double, Double) = (0.12, 0.62, 0.90)
        if let coverFile {
            let matCover = try materialize(coverFile, fallbackExtension: "png")
            defer { if matCover.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: matCover.url) } }
            if let cg = loadOrientedCGImage(from: matCover.url, maxPixelSize: 512) {
                coverCG = cg
                let swatches = kMeansExtractSwatches(from: cg, count: 3)
                if swatches.count >= 3 {
                    tintA = (swatches[0].r, swatches[0].g, swatches[0].b)
                    tintB = (swatches[1].r, swatches[1].g, swatches[1].b)
                    tintC = (swatches[2].r, swatches[2].g, swatches[2].b)
                }
            }
        }

        // Compute audio RMS envelope for beat-reactive glass shimmer
        var audioDuration = lyrics.totalDuration
        var envRMS: [Float] = []
        let fps = 24
        if let aURL = matAudio?.url {
            let asset = AVURLAsset(url: aURL)
            if let d = try? await asset.load(.duration), d.seconds.isFinite && d.seconds > 0.5 {
                audioDuration = d.seconds
            }
            if let mono = await readMonoSamples(url: aURL, sampleRate: 12_000, maxSeconds: min(audioDuration, 60.0)) {
                let hop = 12_000 / fps
                let cnt = max(1, mono.count / hop)
                envRMS = (0..<cnt).map { i in
                    var r: Float = 0
                    mono.withUnsafeBufferPointer { buf in
                        vDSP_rmsqv(buf.baseAddress! + i * hop, 1, &r, vDSP_Length(hop))
                    }
                    return r
                }
                var mx: Float = 0
                vDSP_maxv(envRMS, 1, &mx, vDSP_Length(envRMS.count))
                if mx > 1e-4 {
                    var inv = 1.0 / mx
                    vDSP_vsmul(envRMS, 1, &inv, &envRMS, 1, vDSP_Length(envRMS.count))
                }
            }
        }

        let renderDuration = min(max(3.0, audioDuration), 60.0)
        let totalFrames = max(24, Int((renderDuration * Double(fps)).rounded()))
        let isLandscape = aspect.lowercased().contains("land") || aspect.lowercased().contains("16:9") || aspect.lowercased().contains("wide")
        let outW = isLandscape ? 1280 : 720
        let outH = isLandscape ? 720 : 1280
        let size = CGSize(width: outW, height: outH)

        let stem = safeStem(from: (audioFile ?? lyricFile)!.filename, fallback: "Lyrics")
        let outDir = try studioOutputDirectory()
        let rawVideoURL = outDir.appending(path: "\(UUID().uuidString)_lyric_raw.mp4", directoryHint: .notDirectory)
        defer { try? FileManager.default.removeItem(at: rawVideoURL) }

        let writer = try AVAssetWriter(outputURL: rawVideoURL, fileType: .mp4)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: outW,
            AVVideoHeightKey: outH,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 5_200_000,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
            ]
        ]
        let vInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        vInput.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: vInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: outW,
                kCVPixelBufferHeightKey as String: outH
            ]
        )
        writer.add(vInput)
        guard writer.startWriting() else { throw StudioPrismEngineError.lyricVideoRenderFailed }
        writer.startSession(atSourceTime: .zero)

        let titleLabel = lyrics.title ?? stem
        let artistLabel = lyrics.artist ?? "MyConverter Studio"
        let cs = CGColorSpaceCreateDeviceRGB()
        var smoothedEnergy: Double = 0.2

        for f in 0..<totalFrames {
            try Task.checkCancellation()
            let sec = Double(f) / Double(fps)
            let rawE = f < envRMS.count ? Double(envRMS[f]) : (0.3 + 0.15 * sin(sec * 2.4))
            smoothedEnergy = smoothedEnergy * 0.72 + rawE * 0.28

            guard let pool = adaptor.pixelBufferPool else { continue }
            var pbOut: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pbOut)
            guard let pb = pbOut else { continue }
            CVPixelBufferLockBaseAddress(pb, [])
            if let base = CVPixelBufferGetBaseAddress(pb),
               let ctx = CGContext(
                data: base,
                width: outW,
                height: outH,
                bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
                space: cs,
                bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
               ) {
                // Deep obsidian base
                ctx.setFillColor(CGColor(red: 0.05, green: 0.05, blue: 0.09, alpha: 1))
                ctx.fill(CGRect(origin: .zero, size: size))

                // Drifting 3-orb refractive Liquid Glass mesh gradient
                let orbs: [((Double, Double, Double), CGPoint, CGFloat)] = [
                    (tintA, CGPoint(x: size.width * (0.28 + 0.18 * sin(sec * 0.42)), y: size.height * (0.72 + 0.14 * cos(sec * 0.35))), max(size.width, size.height) * (0.58 + 0.10 * smoothedEnergy)),
                    (tintB, CGPoint(x: size.width * (0.76 + 0.15 * cos(sec * 0.31)), y: size.height * (0.34 + 0.16 * sin(sec * 0.48))), max(size.width, size.height) * (0.52 + 0.12 * smoothedEnergy)),
                    (tintC, CGPoint(x: size.width * (0.50 + 0.20 * sin(sec * 0.25 + 1.4)), y: size.height * (0.18 + 0.10 * cos(sec * 0.39))), max(size.width, size.height) * 0.46)
                ]
                for (rgb, center, radius) in orbs {
                    let gColors = [
                        CGColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 0.56 + 0.22 * smoothedEnergy),
                        CGColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 0.14),
                        CGColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 0.0)
                    ] as CFArray
                    if let grad = CGGradient(colorsSpace: cs, colors: gColors, locations: [0, 0.52, 1]) {
                        ctx.drawRadialGradient(grad, startCenter: center, startRadius: 8, endCenter: center, endRadius: radius, options: [])
                    }
                }

                // Header Liquid Glass track pill
                let padX: CGFloat = isLandscape ? 72 : 44
                let headerY = size.height - (isLandscape ? 88 : 112)
                let pillH: CGFloat = 54
                let pillW = min(size.width - padX * 2, 420)
                let pillRect = CGRect(x: padX, y: headerY, width: pillW, height: pillH)
                let pillPath = CGPath(roundedRect: pillRect, cornerWidth: 18, cornerHeight: 18, transform: nil)
                ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.11))
                ctx.addPath(pillPath)
                ctx.fillPath()
                ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.28))
                ctx.setLineWidth(1.0)
                ctx.addPath(pillPath)
                ctx.strokePath()

                let artSize: CGFloat = 38
                let artRect = CGRect(x: pillRect.minX + 8, y: pillRect.minY + 8, width: artSize, height: artSize)
                ctx.saveGState()
                let artPath = CGPath(roundedRect: artRect, cornerWidth: 10, cornerHeight: 10, transform: nil)
                ctx.addPath(artPath)
                ctx.clip()
                if let coverCG {
                    ctx.draw(coverCG, in: artRect)
                } else {
                    ctx.setFillColor(CGColor(red: tintB.0, green: tintB.1, blue: tintB.2, alpha: 0.85))
                    ctx.fill(artRect)
                }
                ctx.restoreGState()

                drawLeadingCoreText(titleLabel, in: CGRect(x: artRect.maxX + 12, y: pillRect.minY + 26, width: pillW - 68, height: 22), ctx: ctx, fontSize: 15, weight: .bold, color: CGColor(red: 1, green: 1, blue: 1, alpha: 0.96))
                drawLeadingCoreText(artistLabel, in: CGRect(x: artRect.maxX + 12, y: pillRect.minY + 9, width: pillW - 68, height: 18), ctx: ctx, fontSize: 12, weight: .medium, color: CGColor(red: 1, green: 1, blue: 1, alpha: 0.62))

                // Locate active lyric index + smooth vertical spring drift
                var activeIdx = 0
                for (i, ln) in lyrics.lines.enumerated() {
                    if sec >= ln.startTime { activeIdx = i } else { break }
                }
                let activeLine = lyrics.lines[activeIdx]
                let elapsedInLine = max(0, sec - activeLine.startTime)
                let lineDur = max(0.5, activeLine.endTime - activeLine.startTime)
                let enterProgress = min(1.0, elapsedInLine / 0.28)
                let easedEnter = 1.0 - pow(1.0 - enterProgress, 3.0)
                let lineSpacing: CGFloat = isLandscape ? 112 : 136
                let baseCenterY = size.height * (isLandscape ? 0.46 : 0.49)
                let transitionOffset = (1.0 - easedEnter) * 26.0

                for delta in -2...2 {
                    let idx = activeIdx + delta
                    guard idx >= 0 && idx < lyrics.lines.count else { continue }
                    let ln = lyrics.lines[idx]
                    let isActive = delta == 0 && sec >= ln.startTime - 0.1
                    let yCenter = baseCenterY - CGFloat(delta) * lineSpacing - transitionOffset
                    let fontSize: CGFloat = isActive ? (isLandscape ? 42 : 40) : (isLandscape ? 28 : 26)
                    let alpha: CGFloat = isActive ? 0.98 : (abs(delta) == 1 ? 0.34 : 0.14)
                    let textRect = CGRect(x: padX, y: yCenter - 58, width: size.width - padX * 2, height: 116)

                    ctx.saveGState()
                    if isActive {
                        let karaokeRatio = min(1.0, max(0.0, elapsedInLine / lineDur))
                        ctx.setShadow(offset: .zero, blur: 18 + 14 * smoothedEnergy, color: CGColor(red: 1, green: 1, blue: 1, alpha: 0.28))
                        drawWrappedCoreText(ln.text, in: textRect, ctx: ctx, fontSize: fontSize, weight: .heavy, color: CGColor(red: 1, green: 1, blue: 1, alpha: 0.98))
                        // Subtle glass progress underline under active verse
                        let barW = (size.width - padX * 2) * 0.36
                        let barRect = CGRect(x: padX, y: yCenter - 52, width: barW, height: 3.5)
                        ctx.setShadow(offset: .zero, blur: 0, color: nil)
                        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.18))
                        ctx.fill(barRect)
                        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.88))
                        ctx.fill(CGRect(x: padX, y: yCenter - 52, width: barW * karaokeRatio, height: 3.5))
                    } else {
                        drawWrappedCoreText(ln.text, in: textRect, ctx: ctx, fontSize: fontSize, weight: .bold, color: CGColor(red: 1, green: 1, blue: 1, alpha: alpha))
                    }
                    ctx.restoreGState()
                }

                // Bottom progress hairline
                let progRect = CGRect(x: padX, y: 42, width: size.width - padX * 2, height: 4)
                let pBg = CGPath(roundedRect: progRect, cornerWidth: 2, cornerHeight: 2, transform: nil)
                ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.16))
                ctx.addPath(pBg)
                ctx.fillPath()
                let progFill = CGRect(x: padX, y: 42, width: (size.width - padX * 2) * CGFloat(sec / renderDuration), height: 4)
                let pFg = CGPath(roundedRect: progFill, cornerWidth: 2, cornerHeight: 2, transform: nil)
                ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.78))
                ctx.addPath(pFg)
                ctx.fillPath()
            }
            CVPixelBufferUnlockBaseAddress(pb, [])

            while !vInput.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(4))
            }
            adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps)))
            if f.isMultiple(of: 12) {
                onSubProgress?(0.26 + 0.56 * (Double(f) / Double(totalFrames)))
            }
        }

        vInput.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw StudioPrismEngineError.lyricVideoRenderFailed }
        onSubProgress?(0.86)

        let outName = "\(stem)_lyric_video.mp4"
        let finalURL = outDir.appending(path: outName, directoryHint: .notDirectory)
        try? FileManager.default.removeItem(at: finalURL)

        // Mux original audio track if available
        if let aURL = matAudio?.url {
            let comp = AVMutableComposition()
            let vAsset = AVURLAsset(url: rawVideoURL)
            let aAsset = AVURLAsset(url: aURL)
            let range = CMTimeRange(start: .zero, duration: CMTime(seconds: renderDuration, preferredTimescale: 600))
            if let vTrack = (try? await vAsset.loadTracks(withMediaType: .video))?.first,
               let dstV = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) {
                try? dstV.insertTimeRange(range, of: vTrack, at: .zero)
            }
            if let aTrack = (try? await aAsset.loadTracks(withMediaType: .audio))?.first,
               let dstA = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                let aDur = (try? await aAsset.load(.duration)) ?? range.duration
                let clipDur = min(range.duration, aDur)
                try? dstA.insertTimeRange(CMTimeRange(start: .zero, duration: clipDur), of: aTrack, at: .zero)
            }
            if let exporter = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) {
                try await exporter.export(to: finalURL, as: .mp4)
                onSubProgress?(1.0)
                return (makeOutputFile(url: finalURL, filename: outName), lyrics.lines.count, renderDuration)
            }
        }

        try FileManager.default.copyItem(at: rawVideoURL, to: finalURL)
        onSubProgress?(1.0)
        return (makeOutputFile(url: finalURL, filename: outName), lyrics.lines.count, renderDuration)
    }

    // MARK: - 5. AVAudioEngine Offline Mastering & Mood Engine (.m4a)

    struct AudioMasterMetrics: Sendable {
        let presetName: String
        let inputLUFS: Double
        let outputLUFS: Double
        let truePeakDB: Double
    }

    static func masterOrStyleAudio(
        _ file: IntentFile,
        preset: String = "master",
        targetLUFS: Double = -14.0,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, metrics: AudioMasterMetrics) {
        onSubProgress?(0.08)
        let src = try materialize(file, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let inputFile: AVAudioFile
        do {
            inputFile = try AVAudioFile(forReading: src.url)
        } catch {
            throw StudioPrismEngineError.audioReadFailed
        }

        let inFormat = inputFile.processingFormat
        let sampleRate = inFormat.sampleRate > 0 ? inFormat.sampleRate : 44_100
        let totalFrames = Int(inputFile.length)
        guard totalFrames > 256 else { throw StudioPrismEngineError.audioReadFailed }

        guard let outFormat = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2) else {
            throw StudioPrismEngineError.audioMasteringFailed
        }

        let lower = preset.lowercased()
        let mode: String
        let presetLabel: String
        let speedRate: Float
        let pitchCents: Float
        let reverbWet: Float
        let reverbPreset: AVAudioUnitReverbPreset
        let addVinylCrackle: Bool

        if lower.contains("lofi") || lower.contains("lo-fi") || lower.contains("vinyl") || lower.contains("로파이") {
            mode = "lofi"; presetLabel = "Lo-Fi Vinyl"
            speedRate = 0.91; pitchCents = -165; reverbWet = 28; reverbPreset = .mediumRoom; addVinylCrackle = true
        } else if lower.contains("slow") || lower.contains("reverb") || lower.contains("슬로우") || lower.contains("몽환") {
            mode = "slowed"; presetLabel = "Slowed + Reverb"
            speedRate = 0.84; pitchCents = -280; reverbWet = 44; reverbPreset = .cathedral; addVinylCrackle = false
        } else if lower.contains("nightcore") || lower.contains("나이트코어") {
            mode = "nightcore"; presetLabel = "Nightcore"
            speedRate = 1.22; pitchCents = 340; reverbWet = 12; reverbPreset = .smallRoom; addVinylCrackle = false
        } else if lower.contains("broadcast") || lower.contains("radio") || lower.contains("방송") || lower.contains("라디오") {
            mode = "broadcast"; presetLabel = "Broadcast Radio"
            speedRate = 1.0; pitchCents = 0; reverbWet = 4; reverbPreset = .smallRoom; addVinylCrackle = false
        } else {
            mode = "master"; presetLabel = "Studio Master"
            speedRate = 1.0; pitchCents = 0; reverbWet = 6; reverbPreset = .mediumChamber; addVinylCrackle = false
        }

        // Measure rough input integrated loudness (approx LUFS from stereo RMS)
        let measureCap = min(totalFrames, Int(sampleRate * 45))
        var inputLUFS = -18.0
        if let probeBuf = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: AVAudioFrameCount(measureCap)) {
            try? inputFile.read(into: probeBuf, frameCount: AVAudioFrameCount(measureCap))
            inputLUFS = approximateLUFS(buffer: probeBuf)
            inputFile.framePosition = 0
        }

        onSubProgress?(0.22)
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let timePitch = AVAudioUnitTimePitch()
        timePitch.rate = speedRate
        timePitch.pitch = pitchCents

        let eq = AVAudioUnitEQ(numberOfBands: 5)
        configureMasteringEQ(eq, mode: mode)

        let reverb = AVAudioUnitReverb()
        reverb.loadFactoryPreset(reverbPreset)
        reverb.wetDryMix = reverbWet

        engine.attach(player)
        engine.attach(timePitch)
        engine.attach(eq)
        engine.attach(reverb)

        engine.connect(player, to: timePitch, format: inFormat)
        engine.connect(timePitch, to: eq, format: outFormat)
        engine.connect(eq, to: reverb, format: outFormat)
        engine.connect(reverb, to: engine.mainMixerNode, format: outFormat)

        let maxBlock: AVAudioFrameCount = 4096
        try engine.enableManualRenderingMode(.offline, format: outFormat, maximumFrameCount: maxBlock)
        try engine.start()
        defer { engine.stop() }

        scheduleAudioFileForOfflineRender(player, file: inputFile)
        player.play()

        let tailSec = reverbWet > 20 ? 1.8 : 0.35
        let expectedFrames = Int(Double(totalFrames) / Double(speedRate)) + Int(sampleRate * tailSec)
        let clampedFrames = min(expectedFrames, Int(sampleRate * 600)) // up to 10 min

        let tempCAF = URL.temporaryDirectory.appending(path: "\(UUID().uuidString)_master.caf", directoryHint: .notDirectory)
        defer { try? FileManager.default.removeItem(at: tempCAF) }

        var leftSamples: [Float] = []
        var rightSamples: [Float] = []
        leftSamples.reserveCapacity(clampedFrames)
        rightSamples.reserveCapacity(clampedFrames)

        guard let renderBuf = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: maxBlock) else {
            throw StudioPrismEngineError.audioMasteringFailed
        }
        var rendered = 0
        var crackleSeed: UInt64 = 0x9E37_79B9_7F4A_7C15

        while rendered < clampedFrames {
            try Task.checkCancellation()
            let chunk = AVAudioFrameCount(min(Int(maxBlock), clampedFrames - rendered))
            let status = try engine.renderOffline(chunk, to: renderBuf)
            if status == .error { throw StudioPrismEngineError.audioMasteringFailed }
            if status == .success, let ch = renderBuf.floatChannelData {
                let n = Int(renderBuf.frameLength)
                let lPtr = ch[0]
                let rPtr = ch[1]
                if addVinylCrackle {
                    for i in 0..<n {
                        crackleSeed = crackleSeed &* 6364136223846793005 &+ 1442695040888963407
                        let u = Float((crackleSeed >> 33) & 0xFFFF) / 65535.0
                        let hiss = (u - 0.5) * 0.0042
                        let pop: Float = (crackleSeed & 0x7FFF) == 7 ? ((u - 0.5) * 0.14) : 0
                        leftSamples.append(lPtr[i] + hiss + pop)
                        rightSamples.append(rPtr[i] + hiss - pop * 0.6)
                    }
                } else {
                    leftSamples.append(contentsOf: UnsafeBufferPointer(start: lPtr, count: n))
                    rightSamples.append(contentsOf: UnsafeBufferPointer(start: rPtr, count: n))
                }
                rendered += n
            } else if status == .insufficientDataFromInputNode {
                break
            }
            if rendered % (4096 * 12) == 0 {
                onSubProgress?(0.24 + 0.44 * (Double(rendered) / Double(clampedFrames)))
            }
        }
        guard !leftSamples.isEmpty else { throw StudioPrismEngineError.audioMasteringFailed }

        // Loudness normalization + soft-knee tanh true-peak limiter (-1.0 dBTP)
        let n = leftSamples.count
        var rmsL: Float = 0, rmsR: Float = 0
        vDSP_rmsqv(leftSamples, 1, &rmsL, vDSP_Length(n))
        vDSP_rmsqv(rightSamples, 1, &rmsR, vDSP_Length(n))
        let curRMS = max(1e-5, Double(sqrt(0.5 * (rmsL * rmsL + rmsR * rmsR))))
        let curLUFS = 20.0 * log10(curRMS) - 0.691
        let clampedTarget = min(max(targetLUFS, -24.0), -6.0)
        let gainDB = min(14.0, max(-12.0, clampedTarget - curLUFS))
        let gainLin = Float(pow(10.0, gainDB / 20.0))
        let ceiling: Float = 0.891 // -1.0 dBTP

        var postPeak: Float = 0
        var postSqSum: Double = 0
        for i in 0..<n {
            let l = softLimit(leftSamples[i] * gainLin, ceiling: ceiling)
            let r = softLimit(rightSamples[i] * gainLin, ceiling: ceiling)
            leftSamples[i] = l
            rightSamples[i] = r
            postPeak = max(postPeak, max(abs(l), abs(r)))
            postSqSum += 0.5 * Double(l * l + r * r)
        }
        let finalLUFS = 20.0 * log10(max(1e-5, sqrt(postSqSum / Double(n)))) - 0.691
        let peakDB = 20.0 * log10(max(1e-5, Double(postPeak)))

        onSubProgress?(0.78)
        let cafFile = try AVAudioFile(forWriting: tempCAF, settings: outFormat.settings)
        let chunkCap = 32_768
        var cursor = 0
        while cursor < n {
            let len = min(chunkCap, n - cursor)
            guard let buf = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: AVAudioFrameCount(len)),
                  let ch = buf.floatChannelData else { break }
            buf.frameLength = AVAudioFrameCount(len)
            leftSamples.withUnsafeBufferPointer { lb in
                ch[0].update(from: lb.baseAddress! + cursor, count: len)
            }
            rightSamples.withUnsafeBufferPointer { rb in
                ch[1].update(from: rb.baseAddress! + cursor, count: len)
            }
            try cafFile.write(from: buf)
            cursor += len
        }

        let stem = safeStem(from: file.filename, fallback: "Audio")
        let outDir = try studioOutputDirectory()
        let outName = "\(stem)_\(mode).m4a"
        let outURL = outDir.appending(path: outName, directoryHint: .notDirectory)
        try? FileManager.default.removeItem(at: outURL)

        let cafAsset = AVURLAsset(url: tempCAF)
        guard let exporter = AVAssetExportSession(asset: cafAsset, presetName: AVAssetExportPresetAppleM4A) else {
            throw StudioPrismEngineError.audioMasteringFailed
        }
        try await exporter.export(to: outURL, as: .m4a)
        onSubProgress?(1.0)

        let metrics = AudioMasterMetrics(
            presetName: presetLabel,
            inputLUFS: (inputLUFS * 10).rounded() / 10,
            outputLUFS: (finalLUFS * 10).rounded() / 10,
            truePeakDB: (peakDB * 10).rounded() / 10
        )
        return (makeOutputFile(url: outURL, filename: outName), metrics)
    }

    private static func scheduleAudioFileForOfflineRender(_ player: AVAudioPlayerNode, file: AVAudioFile) {
        player.scheduleFile(file, at: nil, completionHandler: nil)
    }

    private static func configureMasteringEQ(_ eq: AVAudioUnitEQ, mode: String) {
        let bands = eq.bands
        guard bands.count >= 5 else { return }
        switch mode {
        case "lofi":
            bands[0].filterType = .highPass; bands[0].frequency = 95; bands[0].bypass = false
            bands[1].filterType = .parametric; bands[1].frequency = 240; bands[1].bandwidth = 1.2; bands[1].gain = 3.2; bands[1].bypass = false
            bands[2].filterType = .parametric; bands[2].frequency = 1100; bands[2].bandwidth = 1.4; bands[2].gain = -1.5; bands[2].bypass = false
            bands[3].filterType = .lowPass; bands[3].frequency = 3400; bands[3].bypass = false
            bands[4].bypass = true
        case "slowed":
            bands[0].filterType = .lowShelf; bands[0].frequency = 110; bands[0].gain = 2.8; bands[0].bypass = false
            bands[1].filterType = .parametric; bands[1].frequency = 350; bands[1].bandwidth = 1.1; bands[1].gain = -1.2; bands[1].bypass = false
            bands[2].filterType = .highShelf; bands[2].frequency = 7500; bands[2].gain = -2.2; bands[2].bypass = false
            bands[3].bypass = true; bands[4].bypass = true
        case "nightcore":
            bands[0].filterType = .highPass; bands[0].frequency = 42; bands[0].bypass = false
            bands[1].filterType = .lowShelf; bands[1].frequency = 120; bands[1].gain = 2.2; bands[1].bypass = false
            bands[2].filterType = .highShelf; bands[2].frequency = 6800; bands[2].gain = 3.2; bands[2].bypass = false
            bands[3].bypass = true; bands[4].bypass = true
        case "broadcast":
            bands[0].filterType = .highPass; bands[0].frequency = 80; bands[0].bypass = false
            bands[1].filterType = .parametric; bands[1].frequency = 180; bands[1].bandwidth = 1.0; bands[1].gain = 2.5; bands[1].bypass = false
            bands[2].filterType = .parametric; bands[2].frequency = 480; bands[2].bandwidth = 0.9; bands[2].gain = -2.4; bands[2].bypass = false
            bands[3].filterType = .parametric; bands[3].frequency = 3200; bands[3].bandwidth = 1.1; bands[3].gain = 3.4; bands[3].bypass = false
            bands[4].filterType = .highShelf; bands[4].frequency = 10_000; bands[4].gain = 1.8; bands[4].bypass = false
        default: // studio master
            bands[0].filterType = .highPass; bands[0].frequency = 30; bands[0].bypass = false
            bands[1].filterType = .lowShelf; bands[1].frequency = 85; bands[1].gain = 1.8; bands[1].bypass = false
            bands[2].filterType = .parametric; bands[2].frequency = 320; bands[2].bandwidth = 1.1; bands[2].gain = -1.1; bands[2].bypass = false
            bands[3].filterType = .parametric; bands[3].frequency = 3400; bands[3].bandwidth = 1.2; bands[3].gain = 1.4; bands[3].bypass = false
            bands[4].filterType = .highShelf; bands[4].frequency = 11_000; bands[4].gain = 2.0; bands[4].bypass = false
        }
    }

    private static func softLimit(_ x: Float, ceiling: Float) -> Float {
        let ax = abs(x)
        let knee = ceiling * 0.80
        guard ax > knee else { return x }
        let excess = (ax - knee) / max(1e-4, ceiling - knee)
        let compressed = knee + (ceiling - knee) * tanh(excess)
        return x < 0 ? -compressed : compressed
    }

    private static func approximateLUFS(buffer: AVAudioPCMBuffer) -> Double {
        guard let ch = buffer.floatChannelData, buffer.frameLength > 0 else { return -18.0 }
        let n = vDSP_Length(buffer.frameLength)
        let cCount = Int(buffer.format.channelCount)
        var sumSq: Double = 0
        for c in 0..<max(1, cCount) {
            var rms: Float = 0
            vDSP_rmsqv(ch[c], 1, &rms, n)
            sumSq += Double(rms * rms)
        }
        let meanRms = max(1e-5, sqrt(sumSq / Double(max(1, cCount))))
        return 20.0 * log10(meanRms) - 0.691
    }

    // MARK: - 6A. Native SQLite3 On-Device Explorer (.html / .csv / .json)

    static func exportSQLiteStudioReport(
        _ file: IntentFile,
        outputFormat: String = "html",
        tableNameFilter: String? = nil,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, tableCount: Int, totalRows: Int) {
        onSubProgress?(0.12)
        let src = try materialize(file, fallbackExtension: "sqlite")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let maxRows = outputFormat.lowercased() == "html" ? 120 : 10_000
        guard let parsed = StudioParsedSQLiteDatabase.inspect(url: src.url, maxSampleRows: maxRows, maxTables: 40) else {
            throw StudioPrismEngineError.sqliteOpenFailed
        }
        guard !parsed.tables.isEmpty else { throw StudioPrismEngineError.sqliteNoTables }
        onSubProgress?(0.48)

        let stem = safeStem(from: file.filename, fallback: "Database")
        let outDir = try studioOutputDirectory()
        let fmt = outputFormat.lowercased()

        let selectedTable: StudioParsedSQLiteTable = {
            if let q = tableNameFilter?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !q.isEmpty,
               let match = parsed.tables.first(where: { $0.name.lowercased().contains(q) }) {
                return match
            }
            return parsed.tables.max(by: { $0.rowCount < $1.rowCount }) ?? parsed.tables[0]
        }()

        if fmt == "csv" {
            var lines: [String] = []
            lines.append(selectedTable.columns.map { csvEscape($0.name) }.joined(separator: ","))
            for row in selectedTable.sampleRows {
                lines.append(row.map { csvEscape($0) }.joined(separator: ","))
            }
            let outName = "\(stem)_\(safeStem(from: selectedTable.name, fallback: "table")).csv"
            let outURL = outDir.appending(path: outName, directoryHint: .notDirectory)
            try (lines.joined(separator: "\n") + "\n").data(using: .utf8)?.write(to: outURL, options: .atomic)
            onSubProgress?(1.0)
            return (makeOutputFile(url: outURL, filename: outName), parsed.tables.count, selectedTable.rowCount)
        }

        if fmt == "json" {
            var dbObj: [String: Any] = [:]
            for t in parsed.tables {
                let colNames = t.columns.map(\.name)
                let objs: [[String: String]] = t.sampleRows.map { row in
                    var dict: [String: String] = [:]
                    for (i, c) in colNames.enumerated() where i < row.count {
                        dict[c] = row[i]
                    }
                    return dict
                }
                dbObj[t.name] = [
                    "rowCount": t.rowCount,
                    "columns": colNames,
                    "rows": objs
                ]
            }
            let data = try JSONSerialization.data(withJSONObject: dbObj, options: [.prettyPrinted, .sortedKeys])
            let outName = "\(stem)_export.json"
            let outURL = outDir.appending(path: outName, directoryHint: .notDirectory)
            try data.write(to: outURL, options: .atomic)
            onSubProgress?(1.0)
            return (makeOutputFile(url: outURL, filename: outName), parsed.tables.count, parsed.totalRowCount)
        }

        // Interactive Liquid Glass HTML Explorer + Schema ER Insights
        var aiTitle = "\(stem) — SQLite Explorer"
        var aiOverview = String(localized: "\(parsed.tables.count) tables containing \(parsed.totalRowCount) total rows and \(parsed.indexCount) indexes.")
        var aiHighlights: [String] = []

        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            let schemaDesc = parsed.tables.prefix(12).map { t in
                let cols = t.columns.prefix(10).map { "\($0.name):\($0.typeName)\($0.isPrimaryKey ? " PK" : "")" }.joined(separator: ", ")
                let fks = t.foreignKeys.map { "\($0.fromColumn)->\($0.targetTable).\($0.targetColumn)" }.joined(separator: ", ")
                return "- \(t.name) (\(t.rowCount) rows): [\(cols)]" + (fks.isEmpty ? "" : " FK(\(fks))")
            }.joined(separator: "\n")
            let lang = activeLocalizedLanguageName()
            let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(instructions: "You are a concise database architect. Write in \(lang).")
            if let gen = try? await session.respond(
                to: "Summarize this SQLite schema:\n\(schemaDesc)",
                generating: GenerableSQLiteInsights.self
            ) {
                aiTitle = gen.content.title
                aiOverview = gen.content.overview
                aiHighlights = gen.content.highlights
            }
        }
        #endif
        onSubProgress?(0.82)

        let payloadTables: [[String: Any]] = parsed.tables.map { t in
            [
                "name": t.name,
                "rowCount": t.rowCount,
                "columns": t.columns.map { ["name": $0.name, "type": $0.typeName, "pk": $0.isPrimaryKey, "nn": $0.isNotNull] },
                "fks": t.foreignKeys.map { ["from": $0.fromColumn, "toTable": $0.targetTable, "toCol": $0.targetColumn] },
                "rows": t.sampleRows
            ]
        }
        let payloadJSON = String(
            data: (try? JSONSerialization.data(withJSONObject: payloadTables)) ?? Data("[]".utf8),
            encoding: .utf8
        ) ?? "[]"
        let safeJSON = payloadJSON.replacingOccurrences(of: "</", with: "<\\/")

        let highlightsHTML = aiHighlights.map {
            "<li class=\"pill\">\(htmlEscape($0))</li>"
        }.joined(separator: "\n")

        let html = """
        <!DOCTYPE html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <title>\(htmlEscape(aiTitle))</title>
        <style>
          :root { color-scheme: light dark; --bg: #0b0e17; --card: rgba(255,255,255,0.07); --border: rgba(255,255,255,0.16); --text: #f3f6ff; --muted: #9aa7c4; --accent: #38bdf8; --accent2: #818cf8; }
          @media (prefers-color-scheme: light) { :root { --bg: #eef2f9; --card: rgba(255,255,255,0.72); --border: rgba(15,23,42,0.10); --text: #0f172a; --muted: #475569; --accent: #0284c7; --accent2: #4f46e5; } }
          * { box-sizing: border-box; }
          body { margin: 0; font-family: -apple-system, BlinkMacSystemFont, "SF Pro Display", sans-serif; background: radial-gradient(circle at 12% 8%, color-mix(in srgb, var(--accent) 22%, transparent), transparent 44%), radial-gradient(circle at 88% 90%, color-mix(in srgb, var(--accent2) 20%, transparent), transparent 46%), var(--bg); color: var(--text); min-height: 100vh; padding: 28px 20px 60px; }
          .wrap { max-width: 1120px; margin: 0 auto; }
          .glass { background: var(--card); border: 1px solid var(--border); backdrop-filter: blur(22px) saturate(150%); -webkit-backdrop-filter: blur(22px) saturate(150%); border-radius: 22px; padding: 22px; box-shadow: 0 20px 50px rgba(0,0,0,0.14); }
          h1 { margin: 0 0 8px; font-size: 26px; letter-spacing: -0.02em; }
          p.sub { margin: 0 0 14px; color: var(--muted); line-height: 1.5; font-size: 14px; }
          .stats { display: flex; flex-wrap: wrap; gap: 10px; margin-bottom: 14px; }
          .stat { padding: 8px 14px; border-radius: 999px; background: color-mix(in srgb, var(--accent) 14%, transparent); border: 1px solid color-mix(in srgb, var(--accent) 30%, transparent); font-size: 12px; font-weight: 600; }
          ul.hi { list-style: none; padding: 0; margin: 12px 0 0; display: grid; gap: 8px; grid-template-columns: repeat(auto-fit, minmax(240px, 1fr)); }
          li.pill { padding: 10px 14px; border-radius: 14px; background: rgba(128,128,160,0.10); border: 1px solid var(--border); font-size: 12.5px; line-height: 1.45; }
          .bar { display: flex; flex-wrap: wrap; gap: 8px; align-items: center; margin: 18px 0 14px; }
          .tab { border: 1px solid var(--border); background: var(--card); color: var(--text); border-radius: 999px; padding: 7px 14px; font-size: 12.5px; font-weight: 600; cursor: pointer; transition: transform .15s, background .2s; }
          .tab:hover { transform: translateY(-1px); }
          .tab.active { background: var(--accent); color: #fff; border-color: transparent; }
          input.search { margin-left: auto; border-radius: 999px; border: 1px solid var(--border); background: var(--card); color: var(--text); padding: 7px 14px; font-size: 12.5px; min-width: 210px; outline: none; }
          .tbl-wrap { overflow: auto; border-radius: 16px; border: 1px solid var(--border); max-height: 520px; }
          table { width: 100%; border-collapse: collapse; font-size: 12.5px; }
          th, td { text-align: left; padding: 9px 12px; border-bottom: 1px solid var(--border); white-space: nowrap; }
          th { position: sticky; top: 0; background: color-mix(in srgb, var(--bg) 82%, var(--accent) 18%); font-weight: 700; cursor: pointer; }
          tr:nth-child(even) td { background: rgba(128,128,160,0.05); }
          .badge { font-size: 10px; padding: 2px 6px; border-radius: 999px; background: color-mix(in srgb, var(--accent2) 22%, transparent); color: var(--text); margin-left: 5px; }
          .fk { margin-top: 10px; font-size: 12px; color: var(--muted); }
        </style>
        </head>
        <body>
        <div class="wrap">
          <div class="glass">
            <h1>\(htmlEscape(aiTitle))</h1>
            <p class="sub">\(htmlEscape(aiOverview))</p>
            <div class="stats">
              <span class="stat">\(parsed.tables.count) Tables</span>
              <span class="stat">\(parsed.totalRowCount) Rows</span>
              <span class="stat">\(parsed.indexCount) Indexes</span>
              <span class="stat">\(htmlEscape(parsed.filename))</span>
            </div>
            \(highlightsHTML.isEmpty ? "" : "<ul class=\"hi\">\(highlightsHTML)</ul>")
            <div class="bar" id="tabs"></div>
            <div class="tbl-wrap"><table id="grid"></table></div>
            <div class="fk" id="fks"></div>
          </div>
        </div>
        <script>
        const TABLES = \(safeJSON);
        let active = 0, query = "", sortCol = -1, sortAsc = true;
        function render() {
          const t = TABLES[active]; if (!t) return;
          const bar = document.getElementById("tabs");
          bar.innerHTML = "";
          TABLES.forEach((tb, i) => {
            const b = document.createElement("button");
            b.className = "tab" + (i === active ? " active" : "");
            b.textContent = tb.name + " (" + tb.rowCount + ")";
            b.onclick = () => { active = i; sortCol = -1; render(); };
            bar.appendChild(b);
          });
          const inp = document.createElement("input");
          inp.className = "search"; inp.placeholder = "Filter rows…"; inp.value = query;
          inp.oninput = (e) => { query = e.target.value; renderGrid(); };
          bar.appendChild(inp);
          renderGrid();
        }
        function renderGrid() {
          const t = TABLES[active];
          let rows = t.rows.filter(r => !query || r.some(c => String(c).toLowerCase().includes(query.toLowerCase())));
          if (sortCol >= 0) {
            rows = [...rows].sort((a, b) => {
              const av = a[sortCol] ?? "", bv = b[sortCol] ?? "";
              const an = Number(av), bn = Number(bv);
              if (!Number.isNaN(an) && !Number.isNaN(bn) && av !== "" && bv !== "") return sortAsc ? an - bn : bn - an;
              return sortAsc ? String(av).localeCompare(String(bv)) : String(bv).localeCompare(String(av));
            });
          }
          const g = document.getElementById("grid");
          const head = "<thead><tr>" + t.columns.map((c, i) => `<th data-i="${i}">${esc(c.name)}<span class="badge">${esc(c.type)}${c.pk ? " · PK" : ""}</span></th>`).join("") + "</tr></thead>";
          const body = "<tbody>" + rows.map(r => "<tr>" + r.map(v => `<td>${esc(v)}</td>`).join("") + "</tr>").join("") + "</tbody>";
          g.innerHTML = head + body;
          g.querySelectorAll("th").forEach(th => th.onclick = () => {
            const i = Number(th.dataset.i);
            if (sortCol === i) sortAsc = !sortAsc; else { sortCol = i; sortAsc = true; }
            renderGrid();
          });
          document.getElementById("fks").textContent = t.fks.length
            ? "Relations: " + t.fks.map(f => `${t.name}.${f.from} → ${f.toTable}.${f.toCol}`).join("  |  ")
            : `Showing ${rows.length} of ${t.rowCount} rows (read-only snapshot).`;
        }
        function esc(s) { return String(s).replace(/[&<>"']/g, m => ({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[m])); }
        render();
        </script>
        </body>
        </html>
        """
        let outName = "\(stem)_sqlite_explorer.html"
        let outURL = outDir.appending(path: outName, directoryHint: .notDirectory)
        try html.data(using: .utf8)?.write(to: outURL, options: .atomic)
        onSubProgress?(1.0)
        return (makeOutputFile(url: outURL, filename: outName), parsed.tables.count, parsed.totalRowCount)
    }

    // MARK: - 6B. Binary Adobe Swatch Exchange (.ase) Color Palette Extractor

    static func extractColorSwatchASE(
        _ file: IntentFile,
        swatchCount: Int = 8,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, paletteTitle: String, swatches: [StudioParsedColorSwatch]) {
        onSubProgress?(0.14)
        let src = try materialize(file, fallbackExtension: "png")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }
        guard let cg = loadOrientedCGImage(from: src.url, maxPixelSize: 512) else {
            throw StudioPrismEngineError.paletteExtractionFailed
        }

        let k = min(max(swatchCount, 4), 16)
        var extracted = kMeansExtractSwatches(from: cg, count: k)
        guard !extracted.isEmpty else { throw StudioPrismEngineError.paletteExtractionFailed }
        onSubProgress?(0.56)

        let stem = safeStem(from: file.filename, fallback: "Palette")
        var paletteTitle = stem

        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            let hexList = extracted.map(\.hex).joined(separator: ", ")
            let lang = activeLocalizedLanguageName()
            let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(instructions: "You are a brand color director. Name colors evocatively in \(lang).")
            if let named = try? await session.respond(
                to: "Create a short palette title and exactly \(extracted.count) concise color names for these hex colors: \(hexList)",
                generating: GenerableColorSwatchNames.self
            ) {
                if !named.content.paletteTitle.isEmpty { paletteTitle = named.content.paletteTitle }
                let names = named.content.swatchNames
                for i in 0..<min(extracted.count, names.count) where !names[i].isEmpty {
                    let s = extracted[i]
                    extracted[i] = StudioParsedColorSwatch(id: s.id, name: names[i], r: s.r, g: s.g, b: s.b, spaceTag: "RGB")
                }
            }
        }
        #endif
        onSubProgress?(0.85)

        let aseData = StudioParsedColorPalette.encodeASE(title: paletteTitle, swatches: extracted)
        let outDir = try studioOutputDirectory()
        let outName = "\(stem)_palette.ase"
        let outURL = outDir.appending(path: outName, directoryHint: .notDirectory)
        try aseData.write(to: outURL, options: .atomic)
        onSubProgress?(1.0)
        return (makeOutputFile(url: outURL, filename: outName), paletteTitle, extracted)
    }

    static func kMeansExtractSwatches(from cgImage: CGImage, count: Int) -> [StudioParsedColorSwatch] {
        let side = 48
        var px = [UInt8](repeating: 0, count: side * side * 4)
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &px,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return [] }
        ctx.interpolationQuality = .medium
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))

        var samples: [(Double, Double, Double)] = []
        samples.reserveCapacity(side * side)
        for i in 0..<(side * side) {
            let o = i * 4
            guard px[o + 3] >= 128 else { continue }
            samples.append((Double(px[o]) / 255.0, Double(px[o + 1]) / 255.0, Double(px[o + 2]) / 255.0))
        }
        guard !samples.isEmpty else { return [] }

        let k = min(count, samples.count)
        // Deterministic farthest-point seeding (k-means++ style without RNG variance)
        var centers: [(Double, Double, Double)] = [samples[samples.count / 2]]
        while centers.count < k {
            var bestIdx = 0
            var bestDist = -1.0
            for (idx, s) in samples.enumerated() {
                var minD = Double.greatestFiniteMagnitude
                for c in centers {
                    let dr = s.0 - c.0, dg = s.1 - c.1, db = s.2 - c.2
                    let d = dr * dr * 0.299 + dg * dg * 0.587 + db * db * 0.114
                    if d < minD { minD = d }
                }
                if minD > bestDist { bestDist = minD; bestIdx = idx }
            }
            centers.append(samples[bestIdx])
        }

        var weights = [Int](repeating: 0, count: k)
        for _ in 0..<8 {
            var sumR = [Double](repeating: 0, count: k)
            var sumG = [Double](repeating: 0, count: k)
            var sumB = [Double](repeating: 0, count: k)
            weights = [Int](repeating: 0, count: k)
            for s in samples {
                var nearest = 0
                var bestD = Double.greatestFiniteMagnitude
                for (ci, c) in centers.enumerated() {
                    let dr = s.0 - c.0, dg = s.1 - c.1, db = s.2 - c.2
                    let d = dr * dr + dg * dg + db * db
                    if d < bestD { bestD = d; nearest = ci }
                }
                sumR[nearest] += s.0
                sumG[nearest] += s.1
                sumB[nearest] += s.2
                weights[nearest] += 1
            }
            for ci in 0..<k where weights[ci] > 0 {
                let w = Double(weights[ci])
                centers[ci] = (sumR[ci] / w, sumG[ci] / w, sumB[ci] / w)
            }
        }

        let indexed = (0..<k)
            .filter { weights[$0] > 0 }
            .sorted { lhs, rhs in
                let a = centers[lhs], b = centers[rhs]
                let satA = max(a.0, a.1, a.2) - min(a.0, a.1, a.2)
                let satB = max(b.0, b.1, b.2) - min(b.0, b.1, b.2)
                let scoreA = Double(weights[lhs]) * (1.0 + satA * 1.6)
                let scoreB = Double(weights[rhs]) * (1.0 + satB * 1.6)
                return scoreA > scoreB
            }

        return indexed.enumerated().map { outIdx, ci in
            let c = centers[ci]
            let ri = Int((c.0 * 255).rounded())
            let gi = Int((c.1 * 255).rounded())
            let bi = Int((c.2 * 255).rounded())
            let hex = String(format: "#%02X%02X%02X", ri, gi, bi)
            return StudioParsedColorSwatch(id: outIdx, name: hex, r: c.0, g: c.1, b: c.2, spaceTag: "RGB")
        }
    }

    // MARK: - Internal Helpers

    private static func readMonoSamples(url: URL, sampleRate: Double, maxSeconds: Double) async -> [Float]? {
        await SecurityScopedResourceAccess.withAccess(to: url) {
            let asset = AVURLAsset(url: url)
            guard let track = (try? await asset.loadTracks(withMediaType: .audio))?.first,
                  let reader = try? AVAssetReader(asset: asset) else { return nil }
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsNonInterleaved: false
            ]
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else { return nil }
            reader.add(output)
            let maxSamples = Int(sampleRate * maxSeconds)
            reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: maxSeconds, preferredTimescale: 600))
            guard reader.startReading() else { return nil }

            var samples: [Float] = []
            samples.reserveCapacity(min(maxSamples, 1_000_000))
            while samples.count < maxSamples, let sbuf = output.copyNextSampleBuffer() {
                guard let block = CMSampleBufferGetDataBuffer(sbuf) else { continue }
                var length = 0
                var dataPtr: UnsafeMutablePointer<Int8>?
                guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &dataPtr) == kCMBlockBufferNoErr,
                      let ptr = dataPtr, length >= 4 else { continue }
                let count = min(length / 4, maxSamples - samples.count)
                ptr.withMemoryRebound(to: Float.self, capacity: count) { fPtr in
                    samples.append(contentsOf: UnsafeBufferPointer(start: fPtr, count: count))
                }
            }
            reader.cancelReading()
            return samples.isEmpty ? nil : samples
        }
    }

    private static func aspectFillCGImage(_ img: CGImage, width: Int, height: Int) -> CGImage? {
        if img.width == width && img.height == height { return img }
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.interpolationQuality = .high
        let dstW = CGFloat(width), dstH = CGFloat(height)
        let srcW = CGFloat(img.width), srcH = CGFloat(img.height)
        let scale = max(dstW / srcW, dstH / srcH)
        let drawW = srcW * scale, drawH = srcH * scale
        ctx.draw(img, in: CGRect(x: (dstW - drawW) * 0.5, y: (dstH - drawH) * 0.5, width: drawW, height: drawH))
        return ctx.makeImage()
    }

    private enum CoreTextWeight { case medium, semibold, bold, heavy }

    private static func makeCTFont(size: CGFloat, weight: CoreTextWeight) -> CTFont {
        let base = CTFontCreateUIFontForLanguage(.system, size, nil)
            ?? CTFontCreateWithName("HelveticaNeue" as CFString, size, nil)
        let weightNum: CGFloat = switch weight {
        case .medium: 0.23
        case .semibold: 0.30
        case .bold: 0.40
        case .heavy: 0.56
        }
        let traits: [CFString: Any] = [kCTFontWeightTrait: weightNum]
        let desc = CTFontDescriptorCreateWithAttributes([
            kCTFontFamilyNameAttribute: CTFontCopyFamilyName(base),
            kCTFontTraitsAttribute: traits
        ] as CFDictionary)
        return CTFontCreateWithFontDescriptor(desc, size, nil)
    }

    private static func drawCenteredCoreText(_ text: String, in rect: CGRect, ctx: CGContext, fontSize: CGFloat, weight: CoreTextWeight, color: CGColor) {
        let font = makeCTFont(size: fontSize, weight: weight)
        let attr = NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
        ])
        let line = CTLineCreateWithAttributedString(attr)
        var ascent: CGFloat = 0, descent: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: rect.midX - width * 0.5, y: rect.midY - (ascent - descent) * 0.5)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    private static func drawLeadingCoreText(_ text: String, in rect: CGRect, ctx: CGContext, fontSize: CGFloat, weight: CoreTextWeight, color: CGColor) {
        let font = makeCTFont(size: fontSize, weight: weight)
        let attr = NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
        ])
        let line = CTLineCreateWithAttributedString(attr)
        ctx.saveGState()
        ctx.clip(to: rect)
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: rect.minX, y: rect.minY + 3)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    private static func drawWrappedCoreText(_ text: String, in rect: CGRect, ctx: CGContext, fontSize: CGFloat, weight: CoreTextWeight, color: CGColor) {
        let font = makeCTFont(size: fontSize, weight: weight)
        var lineSpacing: CGFloat = fontSize * 0.14
        let para: CTParagraphStyle = withUnsafeBytes(of: &lineSpacing) { buf in
            var setting = CTParagraphStyleSetting(
                spec: .lineSpacingAdjustment,
                valueSize: MemoryLayout<CGFloat>.size,
                value: buf.baseAddress!
            )
            return CTParagraphStyleCreate(&setting, 1)
        }
        let attr = NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): para
        ])
        let framesetter = CTFramesetterCreateWithAttributedString(attr)
        let path = CGPath(rect: rect, transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: attr.length), path, nil)
        ctx.saveGState()
        ctx.textMatrix = .identity
        CTFrameDraw(frame, ctx)
        ctx.restoreGState()
    }

    private static func loadOrientedCGImage(from url: URL, maxPixelSize: Int) -> CGImage? {
        SecurityScopedResourceAccess.withAccess(to: url) {
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                kCGImageSourceCreateThumbnailWithTransform: true
            ]
            return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
                ?? CGImageSourceCreateImageAtIndex(src, 0, nil)
        }
    }

    private static func materialize(_ file: IntentFile, fallbackExtension: String) throws -> (url: URL, ownsTemp: Bool) {
        if let existing = file.fileURL, FileManager.default.fileExists(atPath: existing.path(percentEncoded: false)) {
            return (existing, false)
        }
        let dir = URL.temporaryDirectory.appending(path: "StudioPrismTemp", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: nil)
        let ext = URL(filePath: file.filename).pathExtension.isEmpty ? fallbackExtension : URL(filePath: file.filename).pathExtension
        let tempURL = dir.appending(path: "\(UUID().uuidString).\(ext)", directoryHint: .notDirectory)
        try file.data.write(to: tempURL, options: .atomic)
        return (tempURL, true)
    }

    private static func studioOutputDirectory() throws -> URL {
        let dir = URL.temporaryDirectory.appending(path: "StudioOutputs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: nil)
        return dir
    }

    private static func makeOutputFile(url: URL, filename: String) -> StudioOutputFile {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
        return StudioOutputFile(url: url, filename: filename, sizeBytes: size, fileExtension: url.pathExtension.uppercased())
    }

    private static func safeStem(from filename: String, fallback: String) -> String {
        let base = URL(filePath: filename).deletingPathExtension().lastPathComponent
        let cleaned = base.replacingOccurrences(of: #"[^\p{L}\p{N}_\-]+"#, with: "_", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "_-"))
        return cleaned.isEmpty ? fallback : String(cleaned.prefix(40))
    }

    private static func csvEscape(_ s: String) -> String {
        if s.contains(",") || s.contains("\"") || s.contains("\n") || s.contains("\r") {
            return "\"\(s.replacingOccurrences(of: "\"", with: "\"\""))\""
        }
        return s
    }

    private static func htmlEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func activeLocalizedLanguageName() -> String {
        let raw = (Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en").lowercased()
        if raw.hasPrefix("ko") { return "Korean" }
        if raw.hasPrefix("ja") { return "Japanese" }
        if raw.hasPrefix("zh-hant") || raw.hasPrefix("zh-tw") || raw.hasPrefix("zh-hk") { return "Traditional Chinese" }
        if raw.hasPrefix("zh") { return "Simplified Chinese" }
        if raw.hasPrefix("de") { return "German" }
        if raw.hasPrefix("es") { return "Spanish" }
        if raw.hasPrefix("fr") { return "French" }
        if raw.hasPrefix("it") { return "Italian" }
        if raw.hasPrefix("pt") { return "Brazilian Portuguese" }
        return "English"
    }
}
