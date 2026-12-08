import Accelerate
import AppIntents
import AVFoundation
import CoreGraphics
import CoreImage
import CoreText
import Foundation
import ImageIO
import NaturalLanguage
import PDFKit
import UniformTypeIdentifiers
import Vision
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Celestia Apple Framework Studio Engines
// 1. Native PowerPoint OpenXML Studio (.pptx 16:9 builder w/ themes, embedded photos, speaker notes + .pdf/.md/.html converter)
// 2. ChordPro Live Lead Sheet Studio (.cho/.chordpro — vDSP chroma chord tracking from audio, FoundationModels lyric harmonization, transpose, PDF songbook w/ vector fretboards)
// 3. Interactive Mind Map & OPML 2.0 Outliner Studio (.opml builder & RSS/outline converter to .md/.mmd/.pptx)
// 4. Academic BibTeX & RIS Citation Studio (.bib/.ris paper metadata extraction via PDFKit + Vision + FoundationModels & APA/MLA/IEEE/Chicago formatter)
// 5. HTTP Archive Network Trace Forensic Lab (.har zero-trust token/cookie sanitizer + waterfall audit + cURL script exporter)
// 6. ICC Color Profile & CIE 1931 Gamut Lab (.icc/.icm binary v2/v4 parser, Display P3/sRGB/AdobeRGB/Rec.2020 generator & image color-space converter)
// 7. Offline LaTeX Scientific & Math Paper Studio (.tex OCR/Markdown/topic generator + vector PDF & Markdown converter)
// 8. Universal RSS / Atom Podcast & Feed Publisher (.rss/.atom builder w/ AVFoundation episode durations + reader digest/.opml/JSON Feed converter)
// 9. 3D-Printable Watertight Relief & Lithophane Sculptor (.stl via Vision foreground isolation + Accelerate luminance heightfield)

nonisolated enum StudioCelestiaEngineError: LocalizedError {
    case unsupportedInput
    case pptxBuildFailed
    case pptxParseFailed
    case chordProBuildFailed
    case chordProParseFailed
    case opmlBuildFailed
    case opmlParseFailed
    case bibliographyEmpty
    case harParseFailed
    case iccProfileNotFound
    case iccConvertFailed
    case latexBuildFailed
    case rssParseFailed
    case stlSculptFailed

    var errorDescription: String? {
        switch self {
        case .unsupportedInput:
            String(localized: "Attach a supported file or describe a topic to run this Studio workflow.")
        case .pptxBuildFailed:
            String(localized: "Could not build the PowerPoint (.pptx) presentation deck.")
        case .pptxParseFailed:
            String(localized: "Could not read a valid PowerPoint (.pptx) OpenXML presentation.")
        case .chordProBuildFailed:
            String(localized: "Could not generate a ChordPro (.cho) lead sheet from the provided input.")
        case .chordProParseFailed:
            String(localized: "Could not parse a valid ChordPro (.cho) lead sheet.")
        case .opmlBuildFailed:
            String(localized: "Could not build an OPML 2.0 mind map from the provided content.")
        case .opmlParseFailed:
            String(localized: "Could not parse a valid OPML (.opml) outline archive.")
        case .bibliographyEmpty:
            String(localized: "Could not extract bibliographic citations (.bib/.ris) from the provided content.")
        case .harParseFailed:
            String(localized: "Could not parse a valid HTTP Archive (.har) JSON trace.")
        case .iccProfileNotFound:
            String(localized: "No valid ICC color profile (.icc/.icm) was found in this file.")
        case .iccConvertFailed:
            String(localized: "Could not convert the image to the requested ICC color space.")
        case .latexBuildFailed:
            String(localized: "Could not build or render the LaTeX (.tex) document.")
        case .rssParseFailed:
            String(localized: "Could not parse a valid RSS 2.0 or Atom feed document.")
        case .stlSculptFailed:
            String(localized: "Attach an image to sculpt a watertight 3D-printable STL relief mesh.")
        }
    }
}

// MARK: - 1. Parsed PowerPoint OpenXML Deck (.pptx)

nonisolated struct StudioParsedPPTXDeck: Sendable {
    struct MetricItem: Identifiable, Sendable {
        let id: Int
        let value: String
        let label: String
    }

    struct Slide: Identifiable, Sendable {
        let id: Int
        let title: String
        let subtitle: String
        let bullets: [String]
        let metrics: [MetricItem]
        let speakerNotes: String
        let imageData: Data?
        let layoutKind: String // "cover", "section", "bullets", "metrics", "media", "twoColumn"
    }

    let title: String
    let themeName: String
    let primaryHex: String
    let secondaryHex: String
    let backgroundHex: String
    let isDarkTheme: Bool
    let slides: [Slide]

    static func inspect(url: URL, includeImages: Bool = true, maxSlides: Int = 40) -> StudioParsedPPTXDeck? {
        guard let zipData = try? Data(contentsOf: url), !zipData.isEmpty else { return nil }
        let entries = StudioZIPCentralDirectoryParser.parseEntries(from: zipData, maxEntries: 500)
        guard !entries.isEmpty else { return nil }

        var byPath: [String: StudioZIPCentralDirectoryParser.Entry] = [:]
        for e in entries { byPath[e.name] = e }

        func readText(_ path: String) -> String? {
            guard let entry = byPath[path],
                  let d = StudioAuroraZIPHelper.extractEntry(entry, from: zipData, maxOutputBytes: 4 * 1024 * 1024) else { return nil }
            return String(data: d, encoding: .utf8)
        }

        // Theme colors from ppt/theme/theme1.xml
        var primaryHex = "2B5CFF"
        var secondaryHex = "00C7B7"
        var bgHex = "0D1324"
        var themeName = "Studio"
        if let themeXML = readText("ppt/theme/theme1.xml") {
            if let m = firstRegexGroup(in: themeXML, pattern: #"<a:theme[^>]*name="([^"]+)""#), !m.isEmpty {
                themeName = decodeXMLEntities(m)
            }
            if let a1 = firstRegexGroup(in: themeXML, pattern: #"<a:accent1>\s*<a:srgbClr val="([0-9A-Fa-f]{6})""#) {
                primaryHex = a1.uppercased()
            }
            if let a2 = firstRegexGroup(in: themeXML, pattern: #"<a:accent2>\s*<a:srgbClr val="([0-9A-Fa-f]{6})""#) {
                secondaryHex = a2.uppercased()
            }
            if let dk1 = firstRegexGroup(in: themeXML, pattern: #"<a:lt1>\s*<a:srgbClr val="([0-9A-Fa-f]{6})""#) {
                bgHex = dk1.uppercased()
            }
        }

        // Discover slides sorted numerically (ppt/slides/slide1.xml, slide2.xml, ...)
        let slidePaths = entries
            .map(\.name)
            .filter { $0.hasPrefix("ppt/slides/slide") && $0.hasSuffix(".xml") && !$0.contains("_rels") }
            .sorted { numericSlideIndex($0) < numericSlideIndex($1) }
        guard !slidePaths.isEmpty else { return nil }

        var deckTitle = URL(filePath: url.lastPathComponent).deletingPathExtension().lastPathComponent
        if let coreXML = readText("docProps/core.xml"),
           let t = firstRegexGroup(in: coreXML, pattern: #"<dc:title>([^<]+)</dc:title>"#),
           !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            deckTitle = decodeXMLEntities(t.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        var detectedBgHex = bgHex
        var parsedSlides: [Slide] = []
        for (idx, path) in slidePaths.prefix(maxSlides).enumerated() {
            guard let slideXML = readText(path) else { continue }
            if idx == 0,
               let sBg = firstRegexGroup(in: slideXML, pattern: #"<p:bg>[\s\S]*?<a:srgbClr val="([0-9A-Fa-f]{6})""#) {
                detectedBgHex = sBg.uppercased()
            }
            let paragraphs = extractPPTXParagraphs(from: slideXML)
            let slideTitle = paragraphs.first ?? String(localized: "Slide \(idx + 1)")
            let rest = Array(paragraphs.dropFirst()).filter { !$0.isEmpty }
            let subtitle: String
            let bullets: [String]
            if idx == 0 && rest.count <= 2 {
                subtitle = rest.first ?? ""
                bullets = Array(rest.dropFirst())
            } else {
                subtitle = ""
                bullets = rest
            }

            // Speaker notes + embedded image via slide .rels
            let baseName = (path as NSString).lastPathComponent
            let relsPath = "ppt/slides/_rels/\(baseName).rels"
            var notes = ""
            var imgData: Data? = nil
            if let relsXML = readText(relsPath) {
                if let notesTarget = firstRegexGroup(in: relsXML, pattern: #"Type="[^"]*notesSlide"[^>]*Target="([^"]+)""#)
                    ?? firstRegexGroup(in: relsXML, pattern: #"Target="([^"]*notesSlide[^"]+)"#) {
                    let normalized = normalizePPTXRelPath(notesTarget, baseDir: "ppt/slides")
                    if let notesXML = readText(normalized) {
                        let noteLines = extractPPTXParagraphs(from: notesXML).filter {
                            Int($0.trimmingCharacters(in: .whitespaces)) == nil
                        }
                        notes = noteLines.joined(separator: "\n")
                    }
                }
                if includeImages,
                   let imgTarget = firstRegexGroup(in: relsXML, pattern: #"Type="[^"]*relationships/image"[^>]*Target="([^"]+)""#)
                    ?? firstRegexGroup(in: relsXML, pattern: #"Target="(\.\./media/[^"]+)""#) {
                    let normalized = normalizePPTXRelPath(imgTarget, baseDir: "ppt/slides")
                    if let imgEntry = byPath[normalized],
                       imgEntry.uncompressedSize <= 6 * 1024 * 1024 {
                        imgData = StudioAuroraZIPHelper.extractEntry(imgEntry, from: zipData, maxOutputBytes: 6 * 1024 * 1024)
                    }
                }
            }

            // Heuristic KPI metric extraction when slide contains short "value | label" pairs or numeric callouts
            var metrics: [MetricItem] = []
            var cleanBullets: [String] = []
            for b in bullets {
                if b.contains(" · ") && b.count < 44 && metrics.count < 3 {
                    let parts = b.components(separatedBy: " · ")
                    if parts.count == 2, parts[0].count <= 14, parts[0].rangeOfCharacter(from: .decimalDigits) != nil {
                        metrics.append(MetricItem(id: metrics.count, value: parts[0].trimmingCharacters(in: .whitespaces), label: parts[1].trimmingCharacters(in: .whitespaces)))
                        continue
                    }
                }
                cleanBullets.append(b)
            }

            let kind: String
            if idx == 0 {
                kind = "cover"
            } else if imgData != nil {
                kind = "media"
            } else if metrics.count >= 2 {
                kind = "metrics"
            } else if cleanBullets.isEmpty {
                kind = "section"
            } else if cleanBullets.count >= 4 {
                kind = "twoColumn"
            } else {
                kind = "bullets"
            }

            parsedSlides.append(Slide(
                id: idx,
                title: slideTitle,
                subtitle: subtitle,
                bullets: cleanBullets,
                metrics: metrics,
                speakerNotes: notes,
                imageData: imgData,
                layoutKind: kind
            ))
        }
        guard !parsedSlides.isEmpty else { return nil }
        let isDark = hexLuminance(detectedBgHex) < 0.45
        return StudioParsedPPTXDeck(
            title: deckTitle,
            themeName: themeName,
            primaryHex: primaryHex,
            secondaryHex: secondaryHex,
            backgroundHex: detectedBgHex,
            isDarkTheme: isDark,
            slides: parsedSlides
        )
    }

    private static func numericSlideIndex(_ path: String) -> Int {
        let base = (path as NSString).lastPathComponent
        let digits = base.filter(\.isNumber)
        return Int(digits) ?? 9999
    }

    private static func normalizePPTXRelPath(_ target: String, baseDir: String) -> String {
        if target.hasPrefix("/") { return String(target.dropFirst()) }
        var comps = baseDir.split(separator: "/").map(String.init)
        for part in target.split(separator: "/").map(String.init) {
            if part == ".." {
                if !comps.isEmpty { comps.removeLast() }
            } else if part != "." {
                comps.append(part)
            }
        }
        return comps.joined(separator: "/")
    }

    private static func extractPPTXParagraphs(from xml: String) -> [String] {
        guard let pRegex = try? NSRegularExpression(pattern: #"<a:p\b[^>]*>([\s\S]*?)</a:p>"#),
              let tRegex = try? NSRegularExpression(pattern: #"<a:t\b[^>]*>([\s\S]*?)</a:t>"#) else { return [] }
        let ns = xml as NSString
        let matches = pRegex.matches(in: xml, range: NSRange(location: 0, length: ns.length))
        var out: [String] = []
        for m in matches {
            let pBody = ns.substring(with: m.range(at: 1))
            let pNS = pBody as NSString
            let tMatches = tRegex.matches(in: pBody, range: NSRange(location: 0, length: pNS.length))
            let joined = tMatches.map { decodeXMLEntities(pNS.substring(with: $0.range(at: 1))) }.joined()
            let trimmed = joined.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                out.append(trimmed)
            }
        }
        return out
    }

    private static func hexLuminance(_ hex: String) -> Double {
        let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard clean.count == 6, let v = UInt32(clean, radix: 16) else { return 0.1 }
        let r = Double((v >> 16) & 0xFF) / 255.0
        let g = Double((v >> 8) & 0xFF) / 255.0
        let b = Double(v & 0xFF) / 255.0
        return 0.299 * r + 0.587 * g + 0.114 * b
    }
}

// MARK: - 2. Parsed ChordPro Lead Sheet & Guitar Fingering (.cho / .chordpro)

nonisolated struct StudioChordFingering: Sendable {
    let symbol: String
    /// 6 strings low E (6) to high E (1): -1 = muted (x), 0 = open (o), >0 = fret number
    let frets: [Int]
    let baseFret: Int
    let barreFret: Int?
    let midiNotes: [Int]
}

nonisolated struct StudioParsedChordProSheet: Sendable {
    struct Segment: Identifiable, Sendable {
        let id: Int
        let chord: String?
        let lyric: String
    }

    struct Line: Identifiable, Sendable {
        let id: Int
        let segments: [Segment]
        let isComment: Bool
    }

    struct Section: Identifiable, Sendable {
        let id: Int
        let label: String
        let lines: [Line]
    }

    let title: String
    let artist: String
    let key: String
    let tempoBPM: Int
    let capo: Int
    let sections: [Section]
    let uniqueChords: [String]
    let rawText: String

    private static let sharpScale = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    private static let flatToSharp: [String: String] = [
        "Db": "C#", "Eb": "D#", "Gb": "F#", "Ab": "G#", "Bb": "A#", "Cb": "B", "Fb": "E"
    ]

    static func inspect(url: URL) -> StudioParsedChordProSheet? {
        guard let raw = try? String(contentsOf: url, encoding: .utf8), !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return parse(text: raw, fallbackTitle: url.deletingPathExtension().lastPathComponent)
    }

    static func parse(text: String, fallbackTitle: String = "Lead Sheet") -> StudioParsedChordProSheet {
        var title = fallbackTitle
        var artist = ""
        var key = "C"
        var tempo = 96
        var capo = 0

        var sections: [Section] = []
        var currentLabel = "Verse 1"
        var currentLines: [Line] = []
        var chordOrder: [String] = []
        var chordSeen = Set<String>()

        func flushSection() {
            guard !currentLines.isEmpty else { return }
            sections.append(Section(id: sections.count, label: currentLabel, lines: currentLines))
            currentLines = []
        }

        for rawLine in text.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                continue
            }
            if trimmed.hasPrefix("{") && trimmed.hasSuffix("}") {
                let inner = String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
                let parts = inner.split(separator: ":", maxSplits: 1).map { String($0).trimmingCharacters(in: .whitespaces) }
                let directive = (parts.first ?? "").lowercased()
                let value = parts.count > 1 ? parts[1] : ""
                switch directive {
                case "t", "title": if !value.isEmpty { title = value }
                case "st", "subtitle", "artist", "a", "composer": if !value.isEmpty { artist = value }
                case "key", "k": if !value.isEmpty { key = value }
                case "tempo", "bpm": if let bpm = Int(value.filter(\.isNumber)), bpm >= 40, bpm <= 240 { tempo = bpm }
                case "capo": if let c = Int(value.filter(\.isNumber)), c >= 0, c <= 12 { capo = c }
                case "soc", "start_of_chorus":
                    flushSection()
                    currentLabel = value.isEmpty ? "Chorus" : value
                case "sov", "start_of_verse":
                    flushSection()
                    currentLabel = value.isEmpty ? "Verse" : value
                case "sob", "start_of_bridge":
                    flushSection()
                    currentLabel = value.isEmpty ? "Bridge" : value
                case "eoc", "end_of_chorus", "eov", "end_of_verse", "eob", "end_of_bridge":
                    flushSection()
                    currentLabel = "Verse \(sections.count + 1)"
                case "c", "comment", "ci":
                    if !value.isEmpty {
                        if ["verse", "chorus", "bridge", "intro", "outro", "pre-chorus", "solo", "절", "후렴", "브릿지", "인트로"].contains(where: { value.lowercased().contains($0) }) {
                            flushSection()
                            currentLabel = value
                        } else {
                            currentLines.append(Line(id: currentLines.count, segments: [Segment(id: 0, chord: nil, lyric: value)], isComment: true))
                        }
                    }
                default:
                    break
                }
                continue
            }
            if trimmed.hasPrefix("#") { continue }

            // Plain section heading like [Chorus] alone on a line
            if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") && trimmed.filter({ $0 == "[" }).count == 1 {
                let inner = String(trimmed.dropFirst().dropLast())
                if parseRoot(of: inner) == nil {
                    flushSection()
                    currentLabel = inner
                    continue
                }
            }

            let segments = parseInlineChordSegments(rawLine)
            for seg in segments {
                if let c = seg.chord, !c.isEmpty, chordSeen.insert(c).inserted {
                    chordOrder.append(c)
                }
            }
            currentLines.append(Line(id: currentLines.count, segments: segments, isComment: false))
        }
        flushSection()

        if key == "C", let firstChord = chordOrder.first {
            key = firstChord
        }
        return StudioParsedChordProSheet(
            title: title,
            artist: artist,
            key: key,
            tempoBPM: tempo,
            capo: capo,
            sections: sections,
            uniqueChords: chordOrder,
            rawText: text
        )
    }

    private static func parseInlineChordSegments(_ line: String) -> [Segment] {
        var result: [Segment] = []
        var idx = line.startIndex
        var pendingChord: String? = nil
        var buffer = ""

        func flush() {
            if pendingChord != nil || !buffer.isEmpty {
                result.append(Segment(id: result.count, chord: pendingChord, lyric: buffer))
                pendingChord = nil
                buffer = ""
            }
        }

        while idx < line.endIndex {
            let ch = line[idx]
            if ch == "[", let close = line[idx...].firstIndex(of: "]") {
                flush()
                let chordRaw = String(line[line.index(after: idx)..<close]).trimmingCharacters(in: .whitespaces)
                pendingChord = chordRaw.isEmpty ? nil : chordRaw
                idx = line.index(after: close)
            } else {
                buffer.append(ch)
                idx = line.index(after: idx)
            }
        }
        flush()
        return result.isEmpty ? [Segment(id: 0, chord: nil, lyric: line)] : result
    }

    static func parseRoot(of chord: String) -> (pitchClass: Int, rest: String)? {
        guard let first = chord.first, "ABCDEFG".contains(first) else { return nil }
        var root = String(first)
        var restIdx = chord.index(after: chord.startIndex)
        if restIdx < chord.endIndex, (chord[restIdx] == "#" || chord[restIdx] == "b") {
            root.append(chord[restIdx])
            restIdx = chord.index(after: restIdx)
        }
        let normalized = flatToSharp[root] ?? root
        guard let pc = sharpScale.firstIndex(of: normalized) else { return nil }
        let rest = String(chord[restIdx...])
        let lowered = rest.lowercased()
        let allowed = lowered.isEmpty || lowered.hasPrefix("m") || lowered.hasPrefix("7") || lowered.hasPrefix("9")
            || lowered.hasPrefix("6") || lowered.hasPrefix("sus") || lowered.hasPrefix("dim")
            || lowered.hasPrefix("aug") || lowered.hasPrefix("add") || lowered.hasPrefix("/")
            || lowered.hasPrefix("5") || lowered.hasPrefix("2") || lowered.hasPrefix("4")
        guard allowed else { return nil }
        return (pc, rest)
    }

    static func transposeChord(_ chord: String, semitones: Int) -> String {
        let shift = ((semitones % 12) + 12) % 12
        guard shift != 0 else { return chord }
        let slashParts = chord.split(separator: "/", maxSplits: 1).map(String.init)
        guard let main = parseRoot(of: slashParts[0]) else { return chord }
        let newRoot = sharpScale[(main.pitchClass + shift) % 12]
        var result = newRoot + main.rest
        if slashParts.count == 2, let bass = parseRoot(of: slashParts[1]) {
            result += "/" + sharpScale[(bass.pitchClass + shift) % 12]
        }
        return result
    }

    static func suggestedCapo(forChords chords: [String]) -> (capo: Int, shapeKey: String)? {
        guard !chords.isEmpty else { return nil }
        let openFriendly: Set<String> = ["C", "G", "D", "A", "E", "Am", "Em", "Dm", "A7", "E7", "D7", "G7", "C7", "Cmaj7", "Gmaj7", "Fmaj7", "Asus2", "Dsus4"]
        func score(shift: Int) -> Int {
            chords.reduce(0) { acc, c in
                let t = transposeChord(c, semitones: -shift)
                if openFriendly.contains(t) { return acc + 3 }
                if let r = parseRoot(of: t), !sharpScale[r.pitchClass].contains("#") { return acc + 1 }
                return acc
            }
        }
        let baseScore = score(shift: 0)
        var bestCapo = 0
        var bestScore = baseScore
        for capo in 1...7 {
            let s = score(shift: capo)
            if s > bestScore + 1 {
                bestScore = s
                bestCapo = capo
            }
        }
        guard bestCapo > 0, let first = chords.first else { return nil }
        return (bestCapo, transposeChord(first, semitones: -bestCapo))
    }

    static func fingering(forChord chord: String) -> StudioChordFingering {
        let baseChord = chord.split(separator: "/").first.map(String.init) ?? chord
        let normalizedKey: String = {
            guard let r = parseRoot(of: baseChord) else { return baseChord }
            return sharpScale[r.pitchClass] + r.rest
        }()
        let openTable: [String: [Int]] = [
            "C": [-1, 3, 2, 0, 1, 0], "Cmaj7": [-1, 3, 2, 0, 0, 0], "C7": [-1, 3, 2, 3, 1, 0], "Cm": [-1, 3, 5, 5, 4, 3], "Cadd9": [-1, 3, 2, 0, 3, 3],
            "D": [-1, -1, 0, 2, 3, 2], "Dm": [-1, -1, 0, 2, 3, 1], "D7": [-1, -1, 0, 2, 1, 2], "Dmaj7": [-1, -1, 0, 2, 2, 2], "Dm7": [-1, -1, 0, 2, 1, 1], "Dsus4": [-1, -1, 0, 2, 3, 3],
            "E": [0, 2, 2, 1, 0, 0], "Em": [0, 2, 2, 0, 0, 0], "E7": [0, 2, 0, 1, 0, 0], "Em7": [0, 2, 2, 0, 3, 0],
            "F": [1, 3, 3, 2, 1, 1], "Fm": [1, 3, 3, 1, 1, 1], "Fmaj7": [-1, -1, 3, 2, 1, 0], "F7": [1, 3, 1, 2, 1, 1],
            "G": [3, 2, 0, 0, 0, 3], "G7": [3, 2, 0, 0, 0, 1], "Gmaj7": [3, 2, 0, 0, 0, 2], "Gm": [3, 5, 5, 3, 3, 3], "Gm7": [3, 5, 3, 3, 3, 3],
            "A": [-1, 0, 2, 2, 2, 0], "Am": [-1, 0, 2, 2, 1, 0], "A7": [-1, 0, 2, 0, 2, 0], "Am7": [-1, 0, 2, 0, 1, 0], "Amaj7": [-1, 0, 2, 1, 2, 0], "Asus2": [-1, 0, 2, 2, 0, 0], "Asus4": [-1, 0, 2, 2, 3, 0],
            "B": [-1, 2, 4, 4, 4, 2], "Bm": [-1, 2, 4, 4, 3, 2], "Bm7": [-1, 2, 4, 2, 3, 2], "B7": [-1, 2, 1, 2, 0, 2],
            "F#m": [2, 4, 4, 2, 2, 2], "F#": [2, 4, 4, 3, 2, 2], "C#m": [-1, 4, 6, 6, 5, 4], "G#m": [4, 6, 6, 4, 4, 4], "A#": [-1, 1, 3, 3, 3, 1], "D#": [-1, 6, 8, 8, 8, 6]
        ]

        let openTuning = [40, 45, 50, 55, 59, 64] // E2 A2 D3 G3 B3 E4
        let frets: [Int]
        var barre: Int? = nil
        if let exact = openTable[normalizedKey] {
            frets = exact
            let positives = exact.filter { $0 > 0 }
            if let minF = positives.min(), exact.filter({ $0 == minF }).count >= 3, !exact.contains(0) {
                barre = minF
            }
        } else if let parsed = parseRoot(of: normalizedKey) {
            // Movable E-shape barre chord starting from low E (pc = 4)
            let offset = max(1, (parsed.pitchClass - 4 + 12) % 12)
            let isMinor = parsed.rest.hasPrefix("m") && !parsed.rest.hasPrefix("maj")
            let is7 = parsed.rest.contains("7") && !parsed.rest.contains("maj7")
            if isMinor {
                frets = is7 ? [offset, offset + 2, offset, offset, offset, offset]
                            : [offset, offset + 2, offset + 2, offset, offset, offset]
            } else {
                frets = is7 ? [offset, offset + 2, offset, offset + 1, offset, offset]
                            : [offset, offset + 2, offset + 2, offset + 1, offset, offset]
            }
            barre = offset
        } else {
            frets = [-1, 3, 2, 0, 1, 0]
        }

        let positives = frets.filter { $0 > 0 }
        let maxF = positives.max() ?? 3
        let minF = positives.min() ?? 1
        let baseFret = maxF > 4 ? minF : 1
        var midi: [Int] = []
        for (i, f) in frets.enumerated() where f >= 0 {
            midi.append(openTuning[i] + f)
        }
        return StudioChordFingering(symbol: chord, frets: frets, baseFret: baseFret, barreFret: barre, midiNotes: midi)
    }
}

// MARK: - 3. Parsed OPML 2.0 Mind Map (.opml)

nonisolated struct StudioParsedOPMLMap: Sendable {
    struct Node: Identifiable, Sendable {
        let id: String
        let text: String
        let note: String
        let xmlURL: String?
        let htmlURL: String?
        let children: [Node]

        var descendantCount: Int {
            children.reduce(children.count) { $0 + $1.descendantCount }
        }
    }

    let title: String
    let dateCreated: String
    let isRSSSubscriptionList: Bool
    let totalNodeCount: Int
    let maxDepth: Int
    let roots: [Node]

    private nonisolated final class ParserDelegate: NSObject, XMLParserDelegate {
        var title = ""
        var dateCreated = ""
        private var currentElement = ""
        private var textBuffer = ""
        private var nodeCounter = 0

        final class MutableNode {
            let id: String
            let text: String
            let note: String
            let xmlURL: String?
            let htmlURL: String?
            var children: [MutableNode] = []
            init(id: String, text: String, note: String, xmlURL: String?, htmlURL: String?) {
                self.id = id; self.text = text; self.note = note; self.xmlURL = xmlURL; self.htmlURL = htmlURL
            }
            func freeze() -> Node {
                Node(id: id, text: text, note: note, xmlURL: xmlURL, htmlURL: htmlURL, children: children.map { $0.freeze() })
            }
        }

        var rootNodes: [MutableNode] = []
        private var stack: [MutableNode] = []
        var rssCount = 0

        nonisolated func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            let lower = elementName.lowercased()
            currentElement = lower
            textBuffer = ""
            if lower == "outline" {
                nodeCounter += 1
                let label = (attributeDict["text"] ?? attributeDict["title"] ?? "Node \(nodeCounter)").trimmingCharacters(in: .whitespacesAndNewlines)
                let note = (attributeDict["_note"] ?? attributeDict["description"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let xmlU = attributeDict["xmlUrl"] ?? attributeDict["xmlurl"]
                let htmlU = attributeDict["htmlUrl"] ?? attributeDict["htmlurl"] ?? attributeDict["url"]
                if xmlU != nil { rssCount += 1 }
                let m = MutableNode(id: "n\(nodeCounter)", text: label.isEmpty ? "Node \(nodeCounter)" : label, note: note, xmlURL: xmlU, htmlURL: htmlU)
                if let parent = stack.last {
                    parent.children.append(m)
                } else {
                    rootNodes.append(m)
                }
                stack.append(m)
            }
        }

        nonisolated func parser(_ parser: XMLParser, foundCharacters string: String) {
            if currentElement == "title" || currentElement == "datecreated" {
                textBuffer += string
            }
        }

        nonisolated func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            let lower = elementName.lowercased()
            if lower == "title" && title.isEmpty {
                title = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
            } else if lower == "datecreated" && dateCreated.isEmpty {
                dateCreated = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
            } else if lower == "outline", !stack.isEmpty {
                stack.removeLast()
            }
            currentElement = ""
            textBuffer = ""
        }
    }

    static func inspect(url: URL) -> StudioParsedOPMLMap? {
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
        let delegate = ParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse(), !delegate.rootNodes.isEmpty else { return nil }

        let roots = delegate.rootNodes.map { $0.freeze() }
        func depth(of node: Node) -> Int {
            node.children.isEmpty ? 1 : 1 + (node.children.map(depth(of:)).max() ?? 0)
        }
        let total = roots.reduce(0) { $0 + 1 + $1.descendantCount }
        let maxD = roots.map(depth(of:)).max() ?? 1
        let fallback = url.deletingPathExtension().lastPathComponent
        return StudioParsedOPMLMap(
            title: delegate.title.isEmpty ? fallback : delegate.title,
            dateCreated: delegate.dateCreated,
            isRSSSubscriptionList: delegate.rssCount > 0,
            totalNodeCount: total,
            maxDepth: maxD,
            roots: roots
        )
    }
}

// MARK: - 4. Parsed Academic Bibliography (.bib / .ris)

nonisolated enum StudioCitationStyle: String, CaseIterable, Sendable {
    case apa = "APA"
    case mla = "MLA"
    case ieee = "IEEE"
    case chicago = "Chicago"
    case bibtex = "BibTeX"
}

nonisolated struct StudioParsedBibliography: Sendable {
    struct Entry: Identifiable, Sendable {
        let id: String
        let citeKey: String
        let entryType: String
        let title: String
        let authors: [String]
        let year: String
        let venue: String
        let volume: String
        let pages: String
        let doi: String
        let url: String

        func formatted(style: StudioCitationStyle, index: Int = 1) -> String {
            let safeTitle = title.isEmpty ? "Untitled" : title
            let safeYear = year.isEmpty ? "n.d." : year
            let cleanAuthors = authors.isEmpty ? ["Unknown Author"] : authors

            switch style {
            case .apa:
                let aStr = cleanAuthors.map(formatAuthorAPA).joined(separator: cleanAuthors.count == 2 ? " & " : ", ")
                var s = "\(aStr) (\(safeYear)). \(safeTitle)."
                if !venue.isEmpty { s += " \(venue)" }
                if !volume.isEmpty { s += ", \(volume)" }
                if !pages.isEmpty { s += ", \(pages)" }
                if !venue.isEmpty { s += "." }
                if !doi.isEmpty { s += " https://doi.org/\(doi)" }
                else if !url.isEmpty { s += " \(url)" }
                return s
            case .mla:
                let aStr = cleanAuthors.count > 2 ? "\(cleanAuthors[0]), et al." : cleanAuthors.joined(separator: ", and ")
                var s = "\(aStr). \"\(safeTitle).\""
                if !venue.isEmpty { s += " \(venue)," }
                if !volume.isEmpty { s += " vol. \(volume)," }
                s += " \(safeYear)"
                if !pages.isEmpty { s += ", pp. \(pages)" }
                s += "."
                if !doi.isEmpty { s += " doi:\(doi)." }
                return s
            case .ieee:
                let aStr = cleanAuthors.map(formatAuthorIEEE).joined(separator: ", ")
                var s = "[\(index)] \(aStr), \"\(safeTitle),\""
                if !venue.isEmpty { s += " \(venue)," }
                if !volume.isEmpty { s += " vol. \(volume)," }
                if !pages.isEmpty { s += " pp. \(pages)," }
                s += " \(safeYear)."
                if !doi.isEmpty { s += " doi: \(doi)." }
                return s
            case .chicago:
                let aStr = cleanAuthors.joined(separator: ", ")
                var s = "\(aStr). \"\(safeTitle).\""
                if !venue.isEmpty { s += " \(venue)" }
                if !volume.isEmpty { s += " \(volume)" }
                s += " (\(safeYear))"
                if !pages.isEmpty { s += ": \(pages)" }
                s += "."
                if !doi.isEmpty { s += " https://doi.org/\(doi)." }
                return s
            case .bibtex:
                var lines = ["@\(entryType){\(citeKey),"]
                lines.append("  title = {\(safeTitle)},")
                lines.append("  author = {\(cleanAuthors.joined(separator: " and "))},")
                if !year.isEmpty { lines.append("  year = {\(year)},") }
                if !venue.isEmpty {
                    let field = entryType == "inproceedings" ? "booktitle" : (entryType == "book" ? "publisher" : "journal")
                    lines.append("  \(field) = {\(venue)},")
                }
                if !volume.isEmpty { lines.append("  volume = {\(volume)},") }
                if !pages.isEmpty { lines.append("  pages = {\(pages)},") }
                if !doi.isEmpty { lines.append("  doi = {\(doi)},") }
                if !url.isEmpty { lines.append("  url = {\(url)},") }
                lines.append("}")
                return lines.joined(separator: "\n")
            }
        }

        private func formatAuthorAPA(_ raw: String) -> String {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.contains(",") {
                let parts = trimmed.split(separator: ",", maxSplits: 1).map { String($0).trimmingCharacters(in: .whitespaces) }
                let initials = parts.count > 1 ? parts[1].split(separator: " ").compactMap { $0.first.map { "\($0)." } }.joined(separator: " ") : ""
                return initials.isEmpty ? parts[0] : "\(parts[0]), \(initials)"
            }
            let parts = trimmed.split(separator: " ").map(String.init)
            guard parts.count >= 2, let last = parts.last else { return trimmed }
            let initials = parts.dropLast().compactMap { $0.first.map { "\($0)." } }.joined(separator: " ")
            return "\(last), \(initials)"
        }

        private func formatAuthorIEEE(_ raw: String) -> String {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            let parts: [String]
            if trimmed.contains(",") {
                let p = trimmed.split(separator: ",", maxSplits: 1).map { String($0).trimmingCharacters(in: .whitespaces) }
                parts = (p.count > 1 ? p[1].split(separator: " ").map(String.init) : []) + [p[0]]
            } else {
                parts = trimmed.split(separator: " ").map(String.init)
            }
            guard parts.count >= 2, let last = parts.last else { return trimmed }
            let initials = parts.dropLast().compactMap { $0.first.map { "\($0)." } }.joined(separator: " ")
            return "\(initials) \(last)"
        }
    }

    let format: String
    let entries: [Entry]

    static func inspect(url: URL) -> StudioParsedBibliography? {
        guard let raw = try? String(contentsOf: url, encoding: .utf8), !raw.isEmpty else { return nil }
        let ext = url.pathExtension.lowercased()
        if ext == "ris" || (raw.contains("TY  -") && raw.contains("ER  -")) {
            let items = parseRIS(raw)
            return items.isEmpty ? nil : StudioParsedBibliography(format: "RIS", entries: items)
        } else {
            let items = parseBibTeX(raw)
            return items.isEmpty ? nil : StudioParsedBibliography(format: "BibTeX", entries: items)
        }
    }

    static func parseBibTeX(_ raw: String) -> [Entry] {
        var entries: [Entry] = []
        guard let headRegex = try? NSRegularExpression(pattern: #"@([A-Za-z]+)\s*\{\s*([^,\s]+)\s*,"#) else { return [] }
        let ns = raw as NSString
        let matches = headRegex.matches(in: raw, range: NSRange(location: 0, length: ns.length))
        for (i, m) in matches.enumerated() {
            let entryType = ns.substring(with: m.range(at: 1)).lowercased()
            if ["comment", "preamble", "string"].contains(entryType) { continue }
            let key = ns.substring(with: m.range(at: 2))
            let bodyStart = m.range.location + m.range.length
            let nextStart = i + 1 < matches.count ? matches[i + 1].range.location : ns.length
            let body = ns.substring(with: NSRange(location: bodyStart, length: max(0, nextStart - bodyStart)))
            let fields = extractBibFields(body)
            let authorRaw = fields["author"] ?? fields["editor"] ?? ""
            let authors = authorRaw
                .components(separatedBy: " and ")
                .map { cleanBibValue($0) }
                .filter { !$0.isEmpty }
            entries.append(Entry(
                id: "\(key)-\(i)",
                citeKey: key,
                entryType: entryType,
                title: cleanBibValue(fields["title"] ?? key),
                authors: authors,
                year: cleanBibValue(fields["year"] ?? "").filter(\.isNumber),
                venue: cleanBibValue(fields["journal"] ?? fields["booktitle"] ?? fields["publisher"] ?? ""),
                volume: cleanBibValue(fields["volume"] ?? ""),
                pages: cleanBibValue(fields["pages"] ?? "").replacingOccurrences(of: "--", with: "–"),
                doi: cleanBibValue(fields["doi"] ?? "").replacingOccurrences(of: "https://doi.org/", with: ""),
                url: cleanBibValue(fields["url"] ?? "")
            ))
        }
        return entries
    }

    private static func extractBibFields(_ body: String) -> [String: String] {
        var fields: [String: String] = [:]
        guard let keyRegex = try? NSRegularExpression(pattern: #"([A-Za-z0-9_-]+)\s*=\s*"#) else { return [:] }
        let ns = body as NSString
        let matches = keyRegex.matches(in: body, range: NSRange(location: 0, length: ns.length))
        for m in matches {
            let name = ns.substring(with: m.range(at: 1)).lowercased()
            let valStart = m.range.location + m.range.length
            guard valStart < ns.length else { continue }
            let firstChar = ns.character(at: valStart)
            if firstChar == 0x7B { // '{'
                var depth = 0
                var pos = valStart
                while pos < ns.length {
                    let c = ns.character(at: pos)
                    if c == 0x7B { depth += 1 }
                    else if c == 0x7D {
                        depth -= 1
                        if depth == 0 {
                            fields[name] = ns.substring(with: NSRange(location: valStart + 1, length: max(0, pos - valStart - 1)))
                            break
                        }
                    }
                    pos += 1
                }
            } else if firstChar == 0x22 { // '"'
                var pos = valStart + 1
                while pos < ns.length {
                    if ns.character(at: pos) == 0x22 && ns.character(at: pos - 1) != 0x5C {
                        fields[name] = ns.substring(with: NSRange(location: valStart + 1, length: pos - valStart - 1))
                        break
                    }
                    pos += 1
                }
            } else {
                var pos = valStart
                while pos < ns.length {
                    let c = ns.character(at: pos)
                    if c == 0x2C || c == 0x7D || c == 0x0A { break }
                    pos += 1
                }
                fields[name] = ns.substring(with: NSRange(location: valStart, length: pos - valStart))
            }
        }
        return fields
    }

    private static func cleanBibValue(_ s: String) -> String {
        s.replacingOccurrences(of: "{", with: "")
            .replacingOccurrences(of: "}", with: "")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func parseRIS(_ raw: String) -> [Entry] {
        var entries: [Entry] = []
        var type = "article"
        var title = ""
        var authors: [String] = []
        var year = ""
        var venue = ""
        var volume = ""
        var sp = ""
        var ep = ""
        var doi = ""
        var url = ""
        var active = false

        func flush() {
            guard active && (!title.isEmpty || !authors.isEmpty) else { return }
            let lastAuth = (authors.first ?? "ref").components(separatedBy: CharacterSet.alphanumerics.inverted).first?.lowercased() ?? "ref"
            let key = "\(lastAuth)\(year.isEmpty ? "\(entries.count + 1)" : year)"
            let pages = !sp.isEmpty && !ep.isEmpty ? "\(sp)–\(ep)" : sp
            entries.append(Entry(id: "\(key)-\(entries.count)", citeKey: key, entryType: type, title: title, authors: authors, year: year, venue: venue, volume: volume, pages: pages, doi: doi, url: url))
            title = ""; authors = []; year = ""; venue = ""; volume = ""; sp = ""; ep = ""; doi = ""; url = ""; active = false
        }

        for line in raw.components(separatedBy: .newlines) {
            guard line.count >= 6 else { continue }
            let tag = String(line.prefix(2))
            guard line.dropFirst(2).hasPrefix("  -") else { continue }
            let val = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            switch tag {
            case "TY":
                flush(); active = true
                type = val == "CONF" || val == "CPAPER" ? "inproceedings" : (val == "BOOK" ? "book" : "article")
            case "TI", "T1": if title.isEmpty { title = val }
            case "AU", "A1": if !val.isEmpty { authors.append(val) }
            case "PY", "Y1": if year.isEmpty { year = String(val.filter(\.isNumber).prefix(4)) }
            case "JO", "JF", "T2", "PB": if venue.isEmpty { venue = val }
            case "VL": volume = val
            case "SP": sp = val
            case "EP": ep = val
            case "DO": doi = val.replacingOccurrences(of: "https://doi.org/", with: "")
            case "UR": url = val
            case "ER": flush()
            default: break
            }
        }
        flush()
        return entries
    }
}

// MARK: - 5. Parsed HTTP Archive Network Trace (.har)

nonisolated struct StudioParsedHARTrace: Sendable {
    struct HeaderPair: Identifiable, Sendable {
        let id: Int
        let name: String
        let value: String
        let isSensitive: Bool
    }

    struct Entry: Identifiable, Sendable {
        let id: Int
        let method: String
        let url: String
        let host: String
        let path: String
        let status: Int
        let statusText: String
        let mimeType: String
        let category: String // "API", "Media", "Doc", "Asset", "Other"
        let startOffsetMs: Double
        let durationMs: Double
        let dnsMs: Double
        let tlsMs: Double
        let waitMs: Double
        let receiveMs: Double
        let transferBytes: Int64
        let requestHeaders: [HeaderPair]
        let hasSensitiveData: Bool
        let curlCommand: String
    }

    let creatorName: String
    let pageTitle: String
    let totalSpanMs: Double
    let totalTransferBytes: Int64
    let errorCount: Int
    let slowCount: Int
    let sensitiveFindingCount: Int
    let entries: [Entry]

    static let sensitiveHeaderNames: Set<String> = [
        "authorization", "proxy-authorization", "cookie", "set-cookie",
        "x-api-key", "api-key", "x-auth-token", "x-csrf-token", "x-xsrf-token", "x-session-token"
    ]

    static func inspect(url: URL, maxEntries: Int = 250) -> StudioParsedHARTrace? {
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let log = json["log"] as? [String: Any],
              let rawEntries = log["entries"] as? [[String: Any]] else { return nil }

        let creator = (log["creator"] as? [String: Any])?["name"] as? String ?? "Browser"
        let pageTitle = ((log["pages"] as? [[String: Any]])?.first?["title"] as? String) ?? url.deletingPathExtension().lastPathComponent

        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoStd = ISO8601DateFormatter()
        isoStd.formatOptions = [.withInternetDateTime]

        func parseDateMs(_ raw: String?) -> Double? {
            guard let raw else { return nil }
            if let d = isoFrac.date(from: raw) ?? isoStd.date(from: raw) {
                return d.timeIntervalSince1970 * 1000.0
            }
            return nil
        }

        let startTimes = rawEntries.prefix(maxEntries).map { parseDateMs($0["startedDateTime"] as? String) }
        let minStart = startTimes.compactMap { $0 }.min() ?? 0

        var entries: [Entry] = []
        var maxEndMs: Double = 1
        var totalBytes: Int64 = 0
        var errorCount = 0
        var slowCount = 0
        var sensitiveTotal = 0

        for (i, item) in rawEntries.prefix(maxEntries).enumerated() {
            let req = item["request"] as? [String: Any] ?? [:]
            let res = item["response"] as? [String: Any] ?? [:]
            let content = res["content"] as? [String: Any] ?? [:]
            let timings = item["timings"] as? [String: Any] ?? [:]

            let method = (req["method"] as? String ?? "GET").uppercased()
            let reqURL = req["url"] as? String ?? ""
            let parsedURL = URL(string: reqURL)
            let host = parsedURL?.host ?? "unknown"
            let pathRaw = parsedURL?.path.isEmpty == false ? (parsedURL?.path ?? "/") : "/"
            let status = (res["status"] as? Int) ?? Int((res["status"] as? Double) ?? 0)
            let statusText = res["statusText"] as? String ?? ""
            let mime = (content["mimeType"] as? String ?? "").lowercased()

            let duration = max(0, (item["time"] as? Double) ?? 0)
            let dns = max(0, (timings["dns"] as? Double) ?? 0)
            let tls = max(0, (timings["ssl"] as? Double) ?? (timings["connect"] as? Double) ?? 0)
            let wait = max(0, (timings["wait"] as? Double) ?? 0)
            let recv = max(0, (timings["receive"] as? Double) ?? 0)
            let offset = max(0, (startTimes[i] ?? minStart) - minStart)
            maxEndMs = max(maxEndMs, offset + max(duration, 1))

            let bodySize = Int64(max(0, (res["bodySize"] as? Int) ?? (content["size"] as? Int) ?? 0))
            totalBytes += bodySize
            if status >= 400 || status == 0 { errorCount += 1 }
            if duration >= 500 { slowCount += 1 }

            var headers: [HeaderPair] = []
            var entrySensitive = false
            let reqHeadersRaw = req["headers"] as? [[String: Any]] ?? []
            for (hIdx, h) in reqHeadersRaw.prefix(24).enumerated() {
                let hName = h["name"] as? String ?? ""
                let hVal = h["value"] as? String ?? ""
                let isSens = sensitiveHeaderNames.contains(hName.lowercased())
                    && !hVal.contains("[REDACTED]")
                    && !hVal.isEmpty
                if isSens { entrySensitive = true; sensitiveTotal += 1 }
                headers.append(HeaderPair(id: hIdx, name: hName, value: hVal, isSensitive: isSens))
            }
            if reqURL.range(of: #"(?i)(token|api_key|apikey|secret|password|access_token)=[^&\[]+"#, options: .regularExpression) != nil {
                entrySensitive = true
                sensitiveTotal += 1
            }

            let cat: String
            if mime.contains("json") || mime.contains("graphql") || pathRaw.lowercased().contains("/api/") {
                cat = "API"
            } else if mime.contains("image") || mime.contains("video") || mime.contains("audio") || mime.contains("font") {
                cat = "Media"
            } else if mime.contains("html") || mime.contains("xml") {
                cat = "Doc"
            } else if mime.contains("javascript") || mime.contains("css") {
                cat = "Asset"
            } else {
                cat = "Other"
            }

            var curlParts = ["curl -X \(method) '\(reqURL.replacingOccurrences(of: "'", with: "'\\''"))'"]
            for h in headers.prefix(8) where !h.name.hasPrefix(":") && !h.isSensitive {
                let safeV = h.value.replacingOccurrences(of: "'", with: "'\\''")
                curlParts.append("-H '\(h.name): \(safeV)'")
            }

            entries.append(Entry(
                id: i,
                method: method,
                url: reqURL,
                host: host,
                path: pathRaw,
                status: status,
                statusText: statusText,
                mimeType: mime,
                category: cat,
                startOffsetMs: offset,
                durationMs: duration,
                dnsMs: dns,
                tlsMs: tls,
                waitMs: wait,
                receiveMs: recv,
                transferBytes: bodySize,
                requestHeaders: headers,
                hasSensitiveData: entrySensitive,
                curlCommand: curlParts.joined(separator: " \\\n  ")
            ))
        }

        return StudioParsedHARTrace(
            creatorName: creator,
            pageTitle: pageTitle,
            totalSpanMs: maxEndMs,
            totalTransferBytes: totalBytes,
            errorCount: errorCount,
            slowCount: slowCount,
            sensitiveFindingCount: sensitiveTotal,
            entries: entries
        )
    }
}

// MARK: - 6. Parsed ICC Color Profile v2/v4 (.icc / .icm)

nonisolated struct StudioParsedICCProfile: Sendable {
    struct ChromaticityPoint: Sendable {
        let x: Double
        let y: Double
    }

    let name: String
    let copyright: String
    let version: String
    let colorSpace: String
    let pcs: String
    let deviceClass: String
    let renderingIntent: String
    let fileSizeBytes: Int
    let redXY: ChromaticityPoint?
    let greenXY: ChromaticityPoint?
    let blueXY: ChromaticityPoint?
    let whitePointXY: ChromaticityPoint?
    let sRGBCoveragePercent: Double?
    let displayP3CoveragePercent: Double?
    let estimatedGamma: Double?
    let redCurve: [Double]
    let greenCurve: [Double]
    let blueCurve: [Double]
    let tagSignatures: [String]

    static let sRGBTriangle: (r: ChromaticityPoint, g: ChromaticityPoint, b: ChromaticityPoint) = (
        ChromaticityPoint(x: 0.6400, y: 0.3300),
        ChromaticityPoint(x: 0.3000, y: 0.6000),
        ChromaticityPoint(x: 0.1500, y: 0.0600)
    )
    static let displayP3Triangle: (r: ChromaticityPoint, g: ChromaticityPoint, b: ChromaticityPoint) = (
        ChromaticityPoint(x: 0.6800, y: 0.3200),
        ChromaticityPoint(x: 0.2650, y: 0.6900),
        ChromaticityPoint(x: 0.1500, y: 0.0600)
    )

    static func inspect(url: URL) -> StudioParsedICCProfile? {
        guard let data = try? Data(contentsOf: url), data.count >= 132 else { return nil }
        return inspect(data: data, fallbackName: url.deletingPathExtension().lastPathComponent)
    }

    static func inspect(data: Data, fallbackName: String = "ICC Profile") -> StudioParsedICCProfile? {
        guard data.count >= 132 else { return nil }
        let bytes = [UInt8](data)
        func u32(_ o: Int) -> Int {
            guard o >= 0, o + 4 <= bytes.count else { return 0 }
            return (Int(bytes[o]) << 24) | (Int(bytes[o + 1]) << 16) | (Int(bytes[o + 2]) << 8) | Int(bytes[o + 3])
        }
        func u16(_ o: Int) -> Int {
            guard o >= 0, o + 2 <= bytes.count else { return 0 }
            return (Int(bytes[o]) << 8) | Int(bytes[o + 1])
        }
        func s15Fixed16(_ o: Int) -> Double {
            guard o >= 0, o + 4 <= bytes.count else { return 0 }
            let raw = Int32(bitPattern: (UInt32(bytes[o]) << 24) | (UInt32(bytes[o + 1]) << 16) | (UInt32(bytes[o + 2]) << 8) | UInt32(bytes[o + 3]))
            return Double(raw) / 65536.0
        }
        func sig(_ o: Int) -> String {
            guard o >= 0, o + 4 <= bytes.count else { return "" }
            return String(bytes: bytes[o..<(o + 4)], encoding: .ascii) ?? ""
        }

        guard sig(36) == "acsp" else { return nil }
        let major = Int(bytes[8])
        let minor = Int(bytes[9] >> 4)
        let bugfix = Int(bytes[9] & 0x0F)
        let version = "ICC \(major).\(minor).\(bugfix)"
        let devClassRaw = sig(12)
        let deviceClass: String = switch devClassRaw {
        case "mntr": "Display"
        case "scnr": "Input / Camera"
        case "prtr": "Output / Printer"
        case "spac": "Color Space"
        case "abst": "Abstract"
        case "link": "Device Link"
        default: devClassRaw.trimmingCharacters(in: .whitespaces)
        }
        let colorSpace = sig(16).trimmingCharacters(in: .whitespaces)
        let pcs = sig(20).trimmingCharacters(in: .whitespaces)
        let intentCode = u32(64)
        let renderingIntent: String = switch intentCode {
        case 0: "Perceptual"
        case 1: "Relative Colorimetric"
        case 2: "Saturation"
        case 3: "Absolute Colorimetric"
        default: "Relative Colorimetric"
        }

        let tagCount = min(u32(128), 256)
        var tagOffsets: [String: (offset: Int, size: Int)] = [:]
        var tagOrder: [String] = []
        for i in 0..<tagCount {
            let base = 132 + i * 12
            guard base + 12 <= bytes.count else { break }
            let tSig = sig(base)
            let tOff = u32(base + 4)
            let tSize = u32(base + 8)
            if tOff >= 128, tSize >= 8, tOff + tSize <= bytes.count {
                tagOffsets[tSig] = (tOff, tSize)
                tagOrder.append(tSig)
            }
        }

        func readTextTag(_ key: String) -> String? {
            guard let t = tagOffsets[key] else { return nil }
            let typeSig = sig(t.offset)
            if typeSig == "desc", t.size >= 12 {
                let len = min(u32(t.offset + 8), t.size - 12)
                if len > 0 {
                    return String(bytes: bytes[(t.offset + 12)..<(t.offset + 12 + len)], encoding: .ascii)?
                        .trimmingCharacters(in: CharacterSet.controlCharacters.union(.whitespacesAndNewlines))
                }
            } else if typeSig == "mluc", t.size >= 28 {
                let recCount = u32(t.offset + 8)
                if recCount >= 1 {
                    let strLen = u32(t.offset + 20)
                    let strOff = u32(t.offset + 24)
                    if t.offset + strOff + strLen <= bytes.count, strLen >= 2 {
                        return String(data: Data(bytes[(t.offset + strOff)..<(t.offset + strOff + strLen)]), encoding: .utf16BigEndian)?
                            .trimmingCharacters(in: CharacterSet.controlCharacters.union(.whitespacesAndNewlines))
                    }
                }
            } else if typeSig == "text", t.size > 8 {
                return String(bytes: bytes[(t.offset + 8)..<(t.offset + t.size)], encoding: .ascii)?
                    .trimmingCharacters(in: CharacterSet.controlCharacters.union(.whitespacesAndNewlines))
            }
            return nil
        }

        func readXYZ(_ key: String) -> (X: Double, Y: Double, Z: Double)? {
            guard let t = tagOffsets[key], t.size >= 20, sig(t.offset) == "XYZ " else { return nil }
            return (s15Fixed16(t.offset + 8), s15Fixed16(t.offset + 12), s15Fixed16(t.offset + 16))
        }

        func bradfordD50ToD65(_ c: (X: Double, Y: Double, Z: Double)) -> ChromaticityPoint? {
            // Standard Bradford chromatic adaptation matrix from ICC PCS D50 to CIE D65
            let x65 =  0.9555766 * c.X - 0.0230393 * c.Y + 0.0631636 * c.Z
            let y65 = -0.0282895 * c.X + 1.0099416 * c.Y + 0.0210077 * c.Z
            let z65 =  0.0122982 * c.X - 0.0204830 * c.Y + 1.3299098 * c.Z
            let sum = x65 + y65 + z65
            guard sum > 0.0001 else { return nil }
            return ChromaticityPoint(x: max(0, min(0.85, x65 / sum)), y: max(0, min(0.9, y65 / sum)))
        }

        func sampleTRC(_ key: String, samples: Int = 33) -> (curve: [Double], gamma: Double?) {
            guard let t = tagOffsets[key], t.size >= 12 else { return ([], nil) }
            let typeSig = sig(t.offset)
            if typeSig == "curv" {
                let count = u32(t.offset + 8)
                if count == 0 {
                    return ((0..<samples).map { Double($0) / Double(samples - 1) }, 1.0)
                } else if count == 1, t.size >= 14 {
                    let g = Double(u16(t.offset + 12)) / 256.0
                    return ((0..<samples).map { pow(Double($0) / Double(samples - 1), g) }, g)
                } else if count > 1, t.offset + 12 + count * 2 <= bytes.count {
                    let curve = (0..<samples).map { i -> Double in
                        let idx = min(count - 1, Int((Double(i) / Double(samples - 1) * Double(count - 1)).rounded()))
                        return Double(u16(t.offset + 12 + idx * 2)) / 65535.0
                    }
                    let mid = max(0.001, curve[samples / 2])
                    let estG = log(mid) / log(0.5)
                    return (curve, estG)
                }
            } else if typeSig == "para", t.size >= 16 {
                let funcType = u16(t.offset + 8)
                let g = s15Fixed16(t.offset + 12)
                let a = t.size >= 20 ? s15Fixed16(t.offset + 16) : 1.0
                let b = t.size >= 24 ? s15Fixed16(t.offset + 20) : 0.0
                let c = t.size >= 28 ? s15Fixed16(t.offset + 24) : 0.0
                let d = t.size >= 32 ? s15Fixed16(t.offset + 28) : 0.0
                let curve = (0..<samples).map { i -> Double in
                    let x = Double(i) / Double(samples - 1)
                    let y: Double
                    switch funcType {
                    case 0: y = pow(x, g)
                    case 1: y = x >= (-b / max(a, 1e-6)) ? pow(max(0, a * x + b), g) : 0
                    case 2: y = x >= (-b / max(a, 1e-6)) ? pow(max(0, a * x + b), g) + c : c
                    case 3, 4: y = x >= d ? pow(max(0, a * x + b), g) : c * x
                    default: y = pow(x, max(0.1, g))
                    }
                    return max(0, min(1, y))
                }
                return (curve, g)
            }
            return ([], nil)
        }

        let rXY = readXYZ("rXYZ").flatMap(bradfordD50ToD65)
        let gXY = readXYZ("gXYZ").flatMap(bradfordD50ToD65)
        let bXY = readXYZ("bXYZ").flatMap(bradfordD50ToD65)
        let wpXY: ChromaticityPoint? = readXYZ("wtpt").flatMap { c in
            let sum = c.X + c.Y + c.Z
            guard sum > 0.0001 else { return nil }
            return ChromaticityPoint(x: c.X / sum, y: c.Y / sum)
        }

        let rTRC = sampleTRC("rTRC")
        let gTRC = sampleTRC("gTRC")
        let bTRC = sampleTRC("bTRC")

        var sRGBCov: Double? = nil
        var p3Cov: Double? = nil
        if let rXY, let gXY, let bXY {
            let tri = [rXY, gXY, bXY]
            let sRef = [sRGBTriangle.r, sRGBTriangle.g, sRGBTriangle.b]
            let pRef = [displayP3Triangle.r, displayP3Triangle.g, displayP3Triangle.b]
            let sArea = polygonArea(sRef)
            let pArea = polygonArea(pRef)
            if sArea > 0 { sRGBCov = min(100, (polygonArea(clipPolygon(tri, to: sRef)) / sArea) * 100.0) }
            if pArea > 0 { p3Cov = min(100, (polygonArea(clipPolygon(tri, to: pRef)) / pArea) * 100.0) }
        }

        let descName = readTextTag("desc")?.isEmpty == false ? readTextTag("desc")! : fallbackName
        let copyText = readTextTag("cprt") ?? ""

        return StudioParsedICCProfile(
            name: descName,
            copyright: copyText,
            version: version,
            colorSpace: colorSpace,
            pcs: pcs,
            deviceClass: deviceClass,
            renderingIntent: renderingIntent,
            fileSizeBytes: data.count,
            redXY: rXY,
            greenXY: gXY,
            blueXY: bXY,
            whitePointXY: wpXY,
            sRGBCoveragePercent: sRGBCov,
            displayP3CoveragePercent: p3Cov,
            estimatedGamma: rTRC.gamma,
            redCurve: rTRC.curve,
            greenCurve: gTRC.curve.isEmpty ? rTRC.curve : gTRC.curve,
            blueCurve: bTRC.curve.isEmpty ? rTRC.curve : bTRC.curve,
            tagSignatures: tagOrder
        )
    }

    private static func polygonArea(_ pts: [ChromaticityPoint]) -> Double {
        guard pts.count >= 3 else { return 0 }
        var sum = 0.0
        for i in 0..<pts.count {
            let a = pts[i]
            let b = pts[(i + 1) % pts.count]
            sum += a.x * b.y - b.x * a.y
        }
        return abs(sum) * 0.5
    }

    private static func clipPolygon(_ subject: [ChromaticityPoint], to clip: [ChromaticityPoint]) -> [ChromaticityPoint] {
        var output = subject
        guard clip.count >= 3 else { return [] }
        // Ensure CCW winding for clip triangle
        let signed = (clip[1].x - clip[0].x) * (clip[2].y - clip[0].y) - (clip[1].y - clip[0].y) * (clip[2].x - clip[0].x)
        let clipPts = signed >= 0 ? clip : clip.reversed()
        for i in 0..<clipPts.count {
            let cp1 = clipPts[i]
            let cp2 = clipPts[(i + 1) % clipPts.count]
            let input = output
            output = []
            guard !input.isEmpty else { break }
            func inside(_ p: ChromaticityPoint) -> Bool {
                (cp2.x - cp1.x) * (p.y - cp1.y) - (cp2.y - cp1.y) * (p.x - cp1.x) >= 0
            }
            func intersect(_ s: ChromaticityPoint, _ e: ChromaticityPoint) -> ChromaticityPoint {
                let dc = (x: cp1.x - cp2.x, y: cp1.y - cp2.y)
                let dp = (x: s.x - e.x, y: s.y - e.y)
                let n1 = cp1.x * cp2.y - cp1.y * cp2.x
                let n2 = s.x * e.y - s.y * e.x
                let denom = dc.x * dp.y - dc.y * dp.x
                guard abs(denom) > 1e-12 else { return e }
                return ChromaticityPoint(x: (n1 * dp.x - n2 * dc.x) / denom, y: (n1 * dp.y - n2 * dc.y) / denom)
            }
            var s = input.last!
            for e in input {
                if inside(e) {
                    if !inside(s) { output.append(intersect(s, e)) }
                    output.append(e)
                } else if inside(s) {
                    output.append(intersect(s, e))
                }
                s = e
            }
        }
        return output
    }
}

// MARK: - 7. Parsed LaTeX Scientific & Math Document (.tex)

nonisolated struct StudioParsedLaTeXDoc: Sendable {
    enum BlockKind: Sendable {
        case section(number: String, title: String)
        case subsection(number: String, title: String)
        case paragraph(text: String)
        case equation(raw: String, number: Int?)
        case callout(kind: String, body: String)
        case itemize(items: [String])
        case table(rows: [[String]])
    }

    struct Block: Identifiable, Sendable {
        let id: Int
        let kind: BlockKind
    }

    let title: String
    let author: String
    let date: String
    let abstractText: String
    let documentClass: String
    let packages: [String]
    let blocks: [Block]
    let equations: [String]
    let rawText: String

    static func inspect(url: URL) -> StudioParsedLaTeXDoc? {
        guard let raw = try? String(contentsOf: url, encoding: .utf8),
              !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return parse(text: raw, fallbackTitle: url.deletingPathExtension().lastPathComponent)
    }

    static func parse(text: String, fallbackTitle: String = "Document") -> StudioParsedLaTeXDoc {
        let docClass = firstRegexGroup(in: text, pattern: #"\\documentclass(?:\[[^\]]*\])?\{([^}]+)\}"#) ?? "article"
        let title = firstRegexGroup(in: text, pattern: #"\\title\{([^\}]+)\}"#).map(renderInlineMathUnicode) ?? fallbackTitle
        let author = firstRegexGroup(in: text, pattern: #"\\author\{([^\}]+)\}"#).map(renderInlineMathUnicode) ?? ""
        let date = firstRegexGroup(in: text, pattern: #"\\date\{([^\}]+)\}"#).map { $0 == "\\today" ? formattedToday() : $0 } ?? ""
        let abstractRaw = firstRegexGroup(in: text, pattern: #"\\begin\{abstract\}([\s\S]*?)\\end\{abstract\}"#) ?? ""
        let abstractText = cleanLaTeXProse(abstractRaw)

        var packages: [String] = []
        if let pkgRegex = try? NSRegularExpression(pattern: #"\\usepackage(?:\[[^\]]*\])?\{([^}]+)\}"#) {
            let ns = text as NSString
            for m in pkgRegex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                packages.append(contentsOf: ns.substring(with: m.range(at: 1)).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
            }
        }

        let body = firstRegexGroup(in: text, pattern: #"\\begin\{document\}([\s\S]*?)\\end\{document\}"#) ?? text
        let strippedBody = body
            .replacingOccurrences(of: #"\\begin\{abstract\}[\s\S]*?\\end\{abstract\}"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\\maketitle"#, with: "", options: .regularExpression)

        var blocks: [Block] = []
        var equations: [String] = []
        var secNum = 0
        var subNum = 0
        var eqNum = 0

        let lines = strippedBody.components(separatedBy: .newlines)
        var i = 0
        var paraBuf: [String] = []

        func flushPara() {
            let joined = paraBuf.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            paraBuf = []
            guard !joined.isEmpty else { return }
            let cleaned = cleanLaTeXProse(joined)
            if !cleaned.isEmpty {
                blocks.append(Block(id: blocks.count, kind: .paragraph(text: cleaned)))
            }
        }

        while i < lines.count {
            let line = stripLaTeXComment(lines[i]).trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                flushPara(); i += 1; continue
            }
            if let sTitle = firstRegexGroup(in: line, pattern: #"^\\section\*?\{(.+)\}$"#) {
                flushPara(); secNum += 1; subNum = 0
                blocks.append(Block(id: blocks.count, kind: .section(number: "\(secNum)", title: cleanLaTeXProse(sTitle))))
                i += 1; continue
            }
            if let subTitle = firstRegexGroup(in: line, pattern: #"^\\subsection\*?\{(.+)\}$"#) {
                flushPara(); subNum += 1
                blocks.append(Block(id: blocks.count, kind: .subsection(number: "\(secNum).\(subNum)", title: cleanLaTeXProse(subTitle))))
                i += 1; continue
            }
            if line.hasPrefix("\\begin{equation") || line.hasPrefix("\\begin{align") || line.hasPrefix("\\[") || line.hasPrefix("$$") {
                flushPara()
                let isBracket = line.hasPrefix("\\[")
                let isDollar = line.hasPrefix("$$")
                let endToken = isBracket ? "\\]" : (isDollar ? "$$" : (line.contains("align") ? "\\end{align" : "\\end{equation"))
                let numbered = !line.contains("*") && !isBracket && !isDollar
                var eqLines: [String] = []
                if isDollar && line.count > 4 && line.hasSuffix("$$") {
                    eqLines.append(String(line.dropFirst(2).dropLast(2)))
                } else {
                    i += 1
                    while i < lines.count {
                        let cur = lines[i].trimmingCharacters(in: .whitespaces)
                        if cur.contains(endToken) { break }
                        eqLines.append(cur)
                        i += 1
                    }
                }
                let eqRaw = eqLines.joined(separator: " ").replacingOccurrences(of: #"\\label\{[^}]*\}"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
                if !eqRaw.isEmpty {
                    equations.append(eqRaw)
                    if numbered { eqNum += 1 }
                    blocks.append(Block(id: blocks.count, kind: .equation(raw: eqRaw, number: numbered ? eqNum : nil)))
                }
                i += 1; continue
            }
            if line.hasPrefix("\\begin{itemize}") || line.hasPrefix("\\begin{enumerate}") {
                flushPara()
                let endTag = line.contains("enumerate") ? "\\end{enumerate}" : "\\end{itemize}"
                var items: [String] = []
                i += 1
                while i < lines.count {
                    let cur = stripLaTeXComment(lines[i]).trimmingCharacters(in: .whitespaces)
                    if cur.contains(endTag) { break }
                    if cur.hasPrefix("\\item") {
                        let itemText = String(cur.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                        items.append(cleanLaTeXProse(itemText))
                    } else if !items.isEmpty && !cur.isEmpty {
                        items[items.count - 1] += " " + cleanLaTeXProse(cur)
                    }
                    i += 1
                }
                if !items.isEmpty {
                    blocks.append(Block(id: blocks.count, kind: .itemize(items: items)))
                }
                i += 1; continue
            }
            if let env = firstRegexGroup(in: line, pattern: #"^\\begin\{(theorem|lemma|definition|proposition|proof|remark)\}"#) {
                flushPara()
                var bodyLines: [String] = []
                i += 1
                while i < lines.count {
                    let cur = stripLaTeXComment(lines[i]).trimmingCharacters(in: .whitespaces)
                    if cur.contains("\\end{\(env)}") { break }
                    bodyLines.append(cur)
                    i += 1
                }
                blocks.append(Block(id: blocks.count, kind: .callout(kind: env.capitalized, body: cleanLaTeXProse(bodyLines.joined(separator: " ")))))
                i += 1; continue
            }
            if line.hasPrefix("\\begin{tabular}") {
                flushPara()
                var rows: [[String]] = []
                i += 1
                while i < lines.count {
                    let cur = stripLaTeXComment(lines[i]).trimmingCharacters(in: .whitespaces)
                    if cur.contains("\\end{tabular}") { break }
                    if cur == "\\hline" || cur.hasPrefix("\\toprule") || cur.hasPrefix("\\midrule") || cur.hasPrefix("\\bottomrule") || cur.isEmpty {
                        i += 1; continue
                    }
                    let cleanRow = cur.replacingOccurrences(of: #"\\\\.*$"#, with: "", options: .regularExpression)
                    let cols = cleanRow.split(separator: "&").map { cleanLaTeXProse(String($0)) }
                    if !cols.isEmpty { rows.append(cols) }
                    i += 1
                }
                if !rows.isEmpty {
                    blocks.append(Block(id: blocks.count, kind: .table(rows: rows)))
                }
                i += 1; continue
            }
            if line.hasPrefix("\\begin{") || line.hasPrefix("\\end{") || line.hasPrefix("\\centering") || line.hasPrefix("\\caption") || line.hasPrefix("\\tableofcontents") || line.hasPrefix("\\bibliography") {
                i += 1; continue
            }
            paraBuf.append(line)
            i += 1
        }
        flushPara()

        // Also capture inline $...$ equations for the equation copy pills
        if let inlineRx = try? NSRegularExpression(pattern: #"(?<!\$)\$([^$\n]{3,80})\$(?!\$)"#) {
            let ns = strippedBody as NSString
            for m in inlineRx.matches(in: strippedBody, range: NSRange(location: 0, length: ns.length)) {
                let eq = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
                if !eq.isEmpty && !equations.contains(eq) && equations.count < 16 {
                    equations.append(eq)
                }
            }
        }

        return StudioParsedLaTeXDoc(
            title: title,
            author: author,
            date: date,
            abstractText: abstractText,
            documentClass: docClass,
            packages: Array(Set(packages)).sorted(),
            blocks: blocks,
            equations: equations,
            rawText: text
        )
    }

    static func renderInlineMathUnicode(_ raw: String) -> String {
        var s = raw
        let map: [(String, String)] = [
            ("\\alpha", "α"), ("\\beta", "β"), ("\\gamma", "γ"), ("\\delta", "δ"),
            ("\\epsilon", "ε"), ("\\varepsilon", "ε"), ("\\zeta", "ζ"), ("\\eta", "η"),
            ("\\theta", "θ"), ("\\iota", "ι"), ("\\kappa", "κ"), ("\\lambda", "λ"),
            ("\\mu", "μ"), ("\\nu", "ν"), ("\\xi", "ξ"), ("\\pi", "π"),
            ("\\rho", "ρ"), ("\\sigma", "σ"), ("\\tau", "τ"), ("\\phi", "φ"),
            ("\\varphi", "φ"), ("\\chi", "χ"), ("\\psi", "ψ"), ("\\omega", "ω"),
            ("\\Gamma", "Γ"), ("\\Delta", "Δ"), ("\\Theta", "Θ"), ("\\Lambda", "Λ"),
            ("\\Xi", "Ξ"), ("\\Pi", "Π"), ("\\Sigma", "Σ"), ("\\Phi", "Φ"),
            ("\\Psi", "Ψ"), ("\\Omega", "Ω"),
            ("\\infty", "∞"), ("\\partial", "∂"), ("\\nabla", "∇"), ("\\sum", "∑"),
            ("\\prod", "∏"), ("\\int", "∫"), ("\\oint", "∮"), ("\\pm", "±"),
            ("\\mp", "∓"), ("\\times", "×"), ("\\cdot", "·"), ("\\div", "÷"),
            ("\\leq", "≤"), ("\\le", "≤"), ("\\geq", "≥"), ("\\ge", "≥"),
            ("\\neq", "≠"), ("\\ne", "≠"), ("\\approx", "≈"), ("\\equiv", "≡"),
            ("\\sim", "∼"), ("\\propto", "∝"), ("\\in", "∈"), ("\\notin", "∉"),
            ("\\subset", "⊂"), ("\\subseteq", "⊆"), ("\\cup", "∪"), ("\\cap", "∩"),
            ("\\forall", "∀"), ("\\exists", "∃"), ("\\emptyset", "∅"),
            ("\\rightarrow", "→"), ("\\to", "→"), ("\\leftarrow", "←"),
            ("\\Rightarrow", "⇒"), ("\\Leftrightarrow", "⇔"), ("\\iff", "⇔"),
            ("\\mathbb{R}", "ℝ"), ("\\mathbb{C}", "ℂ"), ("\\mathbb{Z}", "ℤ"),
            ("\\mathbb{N}", "ℕ"), ("\\mathbb{Q}", "ℚ"), ("\\mathbb{E}", "𝔼"),
            ("\\ell", "ℓ"), ("\\hbar", "ℏ"), ("\\ldots", "…"), ("\\cdots", "⋯"),
            ("\\quad", "  "), ("\\qquad", "    "), ("\\,", " "), ("\\;", " "),
            ("\\left", ""), ("\\right", ""), ("\\mathrm", ""), ("\\text", "")
        ]
        for (k, v) in map { s = s.replacingOccurrences(of: k, with: v) }
        s = replaceFracInline(s)
        s = replaceSqrtInline(s)
        s = replaceScriptsUnicode(s)
        s = s.replacingOccurrences(of: "\\\\", with: " ; ")
        s = s.replacingOccurrences(of: "&=", with: " = ")
        return s.replacingOccurrences(of: "{", with: "").replacingOccurrences(of: "}", with: "")
    }

    private static func replaceFracInline(_ input: String) -> String {
        var s = input
        guard let rx = try? NSRegularExpression(pattern: #"\\d?frac\{([^{}]+)\}\{([^{}]+)\}"#) else { return s }
        for _ in 0..<4 {
            let ns = s as NSString
            let matches = rx.matches(in: s, range: NSRange(location: 0, length: ns.length))
            if matches.isEmpty { break }
            for m in matches.reversed() {
                let num = ns.substring(with: m.range(at: 1))
                let den = ns.substring(with: m.range(at: 2))
                s = (s as NSString).replacingCharacters(in: m.range, with: "(\(num))/(\(den))")
            }
        }
        return s
    }

    private static func replaceSqrtInline(_ input: String) -> String {
        guard let rx = try? NSRegularExpression(pattern: #"\\sqrt\{([^{}]+)\}"#) else { return input }
        return rx.stringByReplacingMatches(in: input, range: NSRange(location: 0, length: (input as NSString).length), withTemplate: "√($1)")
    }

    private static func replaceScriptsUnicode(_ input: String) -> String {
        let supMap: [Character: Character] = [
            "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴", "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹",
            "+": "⁺", "-": "⁻", "=": "⁼", "(": "⁽", ")": "⁾", "n": "ⁿ", "i": "ⁱ", "x": "ˣ", "t": "ᵗ", "T": "ᵀ", "k": "ᵏ"
        ]
        let subMap: [Character: Character] = [
            "0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄", "5": "₅", "6": "₆", "7": "₇", "8": "₈", "9": "₉",
            "+": "₊", "-": "₋", "=": "₌", "(": "₍", ")": "₎", "i": "ᵢ", "j": "ⱼ", "k": "ₖ", "n": "ₙ", "m": "ₘ", "x": "ₓ", "t": "ₜ", "a": "ₐ", "e": "ₑ"
        ]
        var s = input
        for (marker, dict) in [("^", supMap), ("_", subMap)] {
            let esc = NSRegularExpression.escapedPattern(for: marker)
            if let rx = try? NSRegularExpression(pattern: "\(esc)(?:\\{([^{}]+)\\}|([A-Za-z0-9]))") {
                let ns = s as NSString
                let matches = rx.matches(in: s, range: NSRange(location: 0, length: ns.length))
                for m in matches.reversed() {
                    let g = m.range(at: 1).location != NSNotFound ? ns.substring(with: m.range(at: 1)) : ns.substring(with: m.range(at: 2))
                    if g.allSatisfy({ dict[$0] != nil }) {
                        let mapped = String(g.compactMap { dict[$0] })
                        s = (s as NSString).replacingCharacters(in: m.range, with: mapped)
                    }
                }
            }
        }
        return s
    }

    private static func cleanLaTeXProse(_ raw: String) -> String {
        var s = raw
        if let rx = try? NSRegularExpression(pattern: #"\$([^$]+)\$"#) {
            let ns = s as NSString
            for m in rx.matches(in: s, range: NSRange(location: 0, length: ns.length)).reversed() {
                let inner = renderInlineMathUnicode(ns.substring(with: m.range(at: 1)))
                s = (s as NSString).replacingCharacters(in: m.range, with: inner)
            }
        }
        s = s.replacingOccurrences(of: #"\\(?:textbf|textit|emph|texttt|underline)\{([^{}]*)\}"#, with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\\cite\{([^{}]*)\}"#, with: "[$1]", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\\ref\{([^{}]*)\}"#, with: "§$1", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\\href\{[^{}]*\}\{([^{}]*)\}"#, with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\\url\{([^{}]*)\}"#, with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\\footnote\{([^{}]*)\}"#, with: " ($1)", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\\(%|&|\$|#|_)"#, with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: "``", with: "“").replacingOccurrences(of: "''", with: "”")
        s = s.replacingOccurrences(of: "---", with: "—").replacingOccurrences(of: "--", with: "–")
        s = s.replacingOccurrences(of: "~", with: " ")
        return s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func stripLaTeXComment(_ line: String) -> String {
        var escaped = false
        for (i, ch) in line.enumerated() {
            if ch == "\\" && !escaped { escaped = true; continue }
            if ch == "%" && !escaped {
                return String(line.prefix(i))
            }
            escaped = false
        }
        return line
    }

    private static func formattedToday() -> String {
        let f = DateFormatter()
        f.dateStyle = .medium
        return f.string(from: Date())
    }
}

// MARK: - 8. Parsed RSS 2.0 / Atom Podcast & Feed (.rss / .atom)

nonisolated struct StudioParsedRSSFeed: Sendable {
    struct Item: Identifiable, Sendable {
        let id: Int
        let title: String
        let link: String
        let pubDate: String
        let author: String
        let summary: String
        let durationText: String
        let enclosureURL: String?
        let enclosureType: String?
        let enclosureBytes: Int64?
        let categories: [String]
    }

    let kind: String // "Podcast RSS", "RSS 2.0", "Atom"
    let title: String
    let subtitle: String
    let link: String
    let author: String
    let language: String
    let isPodcast: Bool
    let items: [Item]

    private nonisolated final class FeedParserDelegate: NSObject, XMLParserDelegate {
        var isAtom = false
        var hasItunes = false
        var feedTitle = ""
        var feedSubtitle = ""
        var feedLink = ""
        var feedAuthor = ""
        var feedLanguage = ""
        var items: [Item] = []

        private var inItem = false
        private var currentTag = ""
        private var buffer = ""
        private var iTitle = "", iLink = "", iDate = "", iAuthor = "", iSummary = "", iDuration = ""
        private var iEncURL: String? = nil, iEncType: String? = nil, iEncBytes: Int64? = nil
        private var iCats: [String] = []

        nonisolated func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            let lower = elementName.lowercased()
            currentTag = lower
            buffer = ""
            if lower == "feed" { isAtom = true }
            if lower.hasPrefix("itunes:") { hasItunes = true }
            if lower == "item" || lower == "entry" {
                inItem = true
                iTitle = ""; iLink = ""; iDate = ""; iAuthor = ""; iSummary = ""; iDuration = ""
                iEncURL = nil; iEncType = nil; iEncBytes = nil; iCats = []
            } else if lower == "enclosure", inItem {
                iEncURL = attributeDict["url"]
                iEncType = attributeDict["type"]
                if let l = attributeDict["length"], let n = Int64(l) { iEncBytes = n }
                if (iEncType ?? "").hasPrefix("audio/") || (iEncType ?? "").hasPrefix("video/") { hasItunes = true }
            } else if lower == "link", isAtom {
                let rel = attributeDict["rel"] ?? "alternate"
                if let href = attributeDict["href"] {
                    if inItem {
                        if rel == "enclosure" {
                            iEncURL = href
                            iEncType = attributeDict["type"]
                            iEncBytes = attributeDict["length"].flatMap(Int64.init)
                        } else if iLink.isEmpty {
                            iLink = href
                        }
                    } else if feedLink.isEmpty {
                        feedLink = href
                    }
                }
            } else if lower == "category", inItem, let term = attributeDict["term"], !term.isEmpty {
                iCats.append(term)
            }
        }

        nonisolated func parser(_ parser: XMLParser, foundCharacters string: String) {
            buffer += string
        }

        nonisolated func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            if let s = String(data: CDATABlock, encoding: .utf8) { buffer += s }
        }

        nonisolated func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            let lower = elementName.lowercased()
            let val = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
            if inItem {
                switch lower {
                case "title": if iTitle.isEmpty { iTitle = stripHTMLTags(val) }
                case "link": if iLink.isEmpty && !val.isEmpty { iLink = val }
                case "pubdate", "published", "updated": if iDate.isEmpty { iDate = val }
                case "author", "dc:creator", "itunes:author", "name": if iAuthor.isEmpty && !val.isEmpty { iAuthor = val }
                case "description", "summary", "itunes:summary", "content", "content:encoded":
                    let clean = stripHTMLTags(val)
                    if clean.count > iSummary.count { iSummary = String(clean.prefix(600)) }
                case "itunes:duration": iDuration = val
                case "category": if !val.isEmpty { iCats.append(val) }
                case "item", "entry":
                    items.append(Item(
                        id: items.count,
                        title: iTitle.isEmpty ? "Episode \(items.count + 1)" : iTitle,
                        link: iLink,
                        pubDate: iDate,
                        author: iAuthor,
                        summary: iSummary,
                        durationText: iDuration,
                        enclosureURL: iEncURL,
                        enclosureType: iEncType,
                        enclosureBytes: iEncBytes,
                        categories: iCats
                    ))
                    inItem = false
                default: break
                }
            } else {
                switch lower {
                case "title": if feedTitle.isEmpty { feedTitle = stripHTMLTags(val) }
                case "description", "subtitle", "itunes:summary": if feedSubtitle.isEmpty { feedSubtitle = stripHTMLTags(val) }
                case "link": if feedLink.isEmpty && !val.isEmpty { feedLink = val }
                case "itunes:author", "managingeditor", "name": if feedAuthor.isEmpty { feedAuthor = val }
                case "language": if feedLanguage.isEmpty { feedLanguage = val }
                default: break
                }
            }
            buffer = ""
        }

        private func stripHTMLTags(_ raw: String) -> String {
            decodeXMLEntities(raw.replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression))
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    static func inspect(url: URL) -> StudioParsedRSSFeed? {
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
        let del = FeedParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = del
        guard parser.parse(), (!del.feedTitle.isEmpty || !del.items.isEmpty) else { return nil }
        let kind = del.hasItunes ? "Podcast RSS" : (del.isAtom ? "Atom" : "RSS 2.0")
        return StudioParsedRSSFeed(
            kind: kind,
            title: del.feedTitle.isEmpty ? url.deletingPathExtension().lastPathComponent : del.feedTitle,
            subtitle: del.feedSubtitle,
            link: del.feedLink,
            author: del.feedAuthor,
            language: del.feedLanguage,
            isPodcast: del.hasItunes,
            items: del.items
        )
    }
}

// MARK: - 9. STL 3D Relief Stats

nonisolated struct StudioSTLMeshStats: Sendable {
    let triangleCount: Int
    let widthMM: Double
    let heightMM: Double
    let depthMM: Double
    let estimatedVolumeCM3: Double
    let isLithophane: Bool
}

// MARK: - Shared Private Regex/XML Helpers

private nonisolated func firstRegexGroup(in text: String, pattern: String) -> String? {
    guard let rx = try? NSRegularExpression(pattern: pattern) else { return nil }
    let ns = text as NSString
    guard let m = rx.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
          m.numberOfRanges > 1,
          m.range(at: 1).location != NSNotFound else { return nil }
    return ns.substring(with: m.range(at: 1))
}

private nonisolated func decodeXMLEntities(_ s: String) -> String {
    s.replacingOccurrences(of: "&amp;", with: "&")
        .replacingOccurrences(of: "&lt;", with: "<")
        .replacingOccurrences(of: "&gt;", with: ">")
        .replacingOccurrences(of: "&quot;", with: "\"")
        .replacingOccurrences(of: "&apos;", with: "'")
        .replacingOccurrences(of: "&#39;", with: "'")
        .replacingOccurrences(of: "&nbsp;", with: " ")
}

// MARK: - FoundationModels @Generable Blueprints

#if canImport(FoundationModels)
@Generable
private nonisolated struct CelestiaPPTXPlan {
    @Guide(description: "Concise deck title")
    var title: String
    @Guide(description: "One-line subtitle for the cover slide")
    var subtitle: String
    @Guide(description: "4 to 8 content slides with concise titles, 3-4 punchy bullet points, optional numeric KPI pair 'VALUE · LABEL', and helpful speaker notes")
    var slides: [CelestiaPPTXSlidePlan]
}

@Generable
private nonisolated struct CelestiaPPTXSlidePlan {
    @Guide(description: "Short headline under 8 words")
    var title: String
    @Guide(description: "3 to 4 crisp bullet points")
    var bullets: [String]
    @Guide(description: "Natural presenter speaker notes, 1-2 sentences")
    var speakerNotes: String
}

@Generable
private nonisolated struct CelestiaOPMLBranchPlan {
    @Guide(description: "Branch topic title")
    var title: String
    @Guide(description: "3 to 5 concise child subtopics")
    var children: [String]
}

@Generable
private nonisolated struct CelestiaOPMLPlan {
    @Guide(description: "Central mind map title")
    var rootTitle: String
    @Guide(description: "4 to 6 primary branches")
    var branches: [CelestiaOPMLBranchPlan]
}

@Generable
private nonisolated struct CelestiaCitationPlan {
    @Guide(description: "BibTeX entry type: article, inproceedings, book, or misc")
    var entryType: String
    @Guide(description: "Short alphanumeric cite key like vaswani2017")
    var citeKey: String
    @Guide(description: "Full work title")
    var title: String
    @Guide(description: "List of author full names")
    var authors: [String]
    @Guide(description: "4-digit publication year")
    var year: String
    @Guide(description: "Journal, conference, or publisher name")
    var venue: String
    @Guide(description: "DOI without URL prefix if found, otherwise empty")
    var doi: String
}
#endif

// MARK: - Celestia Engines Implementation

nonisolated enum StudioCelestiaAppleEngines {

    // MARK: 1. PowerPoint OpenXML (.pptx) Builder & Converter

    private struct PPTXThemePalette {
        let name: String
        let bgHex: String
        let cardHex: String
        let textHex: String
        let mutedHex: String
        let primaryHex: String
        let secondaryHex: String
        let isDark: Bool

        static func resolve(_ raw: String) -> PPTXThemePalette {
            switch raw.lowercased() {
            case "editorial", "light", "daylight", "white":
                return PPTXThemePalette(name: "Daylight Editorial", bgHex: "F6F8FC", cardHex: "FFFFFF", textHex: "0F172A", mutedHex: "475569", primaryHex: "2563EB", secondaryHex: "0D9488", isDark: false)
            case "emerald", "executive", "green":
                return PPTXThemePalette(name: "Emerald Executive", bgHex: "081B18", cardHex: "0F2E28", textHex: "ECFDF5", mutedHex: "A7F3D0", primaryHex: "10B981", secondaryHex: "06B6D4", isDark: true)
            case "sunset", "creative", "warm":
                return PPTXThemePalette(name: "Sunset Creative", bgHex: "1B1018", cardHex: "2C1826", textHex: "FFF7ED", mutedHex: "FDBA74", primaryHex: "F97316", secondaryHex: "EC4899", isDark: true)
            default:
                return PPTXThemePalette(name: "Midnight Glass", bgHex: "0B1120", cardHex: "142038", textHex: "F8FAFC", mutedHex: "94A3B8", primaryHex: "3B82F6", secondaryHex: "00D4C4", isDark: true)
            }
        }
    }

    static func createOrConvertPresentationPPTX(
        _ files: [IntentFile],
        targetFormat: String = "pptx",
        theme: String = "midnight",
        slideCount: Int = 6,
        titleHint: String? = nil,
        promptTopic: String? = nil
    ) async throws -> (output: StudioOutputFile, deck: StudioParsedPPTXDeck, summaryText: String) {
        let fmt = targetFormat.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)

        // If an existing .pptx is attached and target is pdf/md/html/inspect, parse & export
        if let pptxFile = files.first(where: { $0.filename.lowercased().hasSuffix(".pptx") }) {
            let mat = try materialize(pptxFile, fallbackExtension: "pptx")
            defer { if mat.ownsTemp { try? FileManager.default.removeItem(at: mat.url) } }
            guard let parsed = StudioParsedPPTXDeck.inspect(url: mat.url) else {
                throw StudioCelestiaEngineError.pptxParseFailed
            }
            let dir = try studioOutputDirectory()
            let stem = safeStem(from: titleHint ?? parsed.title, fallback: "presentation")
            if fmt == "pdf" {
                let pdfURL = uniqueURL(in: dir, filename: "\(stem).pdf")
                try renderPPTXDeckToPDF(parsed, to: pdfURL)
                let out = makeOutputFile(url: pdfURL, filename: pdfURL.lastPathComponent)
                let summary = String(localized: "Exported \(parsed.slides.count)-slide PowerPoint deck to widescreen PDF.")
                return (out, parsed, summary)
            } else if fmt == "md" || fmt == "markdown" || fmt == "notes" {
                var md = ["# \(parsed.title)", ""]
                for (i, s) in parsed.slides.enumerated() {
                    md.append("## \(i + 1). \(s.title)")
                    if !s.subtitle.isEmpty { md.append("*\(s.subtitle)*") }
                    for m in s.metrics { md.append("- **\(m.value)** — \(m.label)") }
                    for b in s.bullets { md.append("- \(b)") }
                    if !s.speakerNotes.isEmpty {
                        md.append("")
                        md.append("> **Speaker Notes:** \(s.speakerNotes)")
                    }
                    md.append("")
                }
                let mdURL = uniqueURL(in: dir, filename: "\(stem)-outline.md")
                try md.joined(separator: "\n").write(to: mdURL, atomically: true, encoding: .utf8)
                let out = makeOutputFile(url: mdURL, filename: mdURL.lastPathComponent)
                let summary = String(localized: "Extracted \(parsed.slides.count) slides and speaker notes to Markdown.")
                return (out, parsed, summary)
            } else {
                // Copy/inspect as .pptx
                let copyURL = uniqueURL(in: dir, filename: "\(stem).pptx")
                try FileManager.default.copyItem(at: mat.url, to: copyURL)
                let out = makeOutputFile(url: copyURL, filename: copyURL.lastPathComponent)
                let noteCount = parsed.slides.filter { !$0.speakerNotes.isEmpty }.count
                let summary = String(localized: "Inspected PowerPoint deck “\(parsed.title)” (\(parsed.slides.count) slides, \(noteCount) with speaker notes).")
                return (out, parsed, summary)
            }
        }

        // Build a brand-new real OpenXML 16:9 .pptx!
        let palette = PPTXThemePalette.resolve(theme)
        let targetSlides = min(max(3, slideCount), 14)

        var collectedTextParts: [String] = []
        var embeddedImages: [(name: String, jpegData: Data)] = []

        for file in files {
            let ext = URL(filePath: file.filename).pathExtension.lowercased()
            let mat = try materialize(file, fallbackExtension: ext.isEmpty ? "txt" : ext)
            defer { if mat.ownsTemp { try? FileManager.default.removeItem(at: mat.url) } }

            if ["png", "jpg", "jpeg", "heic", "heif", "webp", "tiff", "tif"].contains(ext) {
                if let cg = loadOrientedCGImage(from: mat.url, maxDimension: 1400),
                   let jpg = encodeJPEG(cg, quality: 0.84) {
                    embeddedImages.append((safeStem(from: file.filename, fallback: "Slide"), jpg))
                }
                if let ocr = recognizeTextSync(url: mat.url), ocr.count > 20 {
                    collectedTextParts.append(ocr)
                }
            } else if ext == "pdf", let doc = PDFDocument(url: mat.url) {
                let text = (doc.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    collectedTextParts.append(String(text.prefix(6000)))
                } else {
                    for pIdx in 0..<min(doc.pageCount, 8) {
                        if let page = doc.page(at: pIdx), let cg = renderPDFPage(page, maxSide: 1280), let jpg = encodeJPEG(cg, quality: 0.84) {
                            embeddedImages.append(("Page \(pIdx + 1)", jpg))
                        }
                    }
                }
            } else if ext == "opml", let opml = StudioParsedOPMLMap.inspect(url: mat.url) {
                var lines = ["# \(opml.title)"]
                for r in opml.roots {
                    lines.append("## \(r.text)")
                    for c in r.children { lines.append("- \(c.text)") }
                }
                collectedTextParts.append(lines.joined(separator: "\n"))
            } else if let txt = try? String(contentsOf: mat.url, encoding: .utf8), !txt.isEmpty {
                collectedTextParts.append(String(txt.prefix(6000)))
            }
        }

        let sourceText = collectedTextParts.joined(separator: "\n\n")
        let topic = (promptTopic?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
        let baseTitle = titleHint?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            ?? topic.map { String($0.prefix(56)) }
            ?? files.first.map { URL(filePath: $0.filename).deletingPathExtension().lastPathComponent }
            ?? String(localized: "Studio Presentation")

        var buildSlides: [StudioParsedPPTXDeck.Slide] = []
        var deckTitle = baseTitle

        // Try on-device FoundationModels first for rich structured slide outline + speaker notes
        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability,
           (!sourceText.isEmpty || topic != nil) {
            let langName = activeLocalizedLanguageName()
            let promptContext = !sourceText.isEmpty ? String(sourceText.prefix(2600)) : (topic ?? baseTitle)
            let instruction = """
            You are an expert keynote presentation designer. Respond in \(langName).
            Create a crisp, executive 16:9 presentation with \(max(3, targetSlides - 1)) content slides.
            Keep every bullet under 14 words. When helpful, include one numeric bullet formatted as "VALUE · Label".
            """
            let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(instructions: instruction)
            if let response = try? await session.respond(
                to: "Topic / Goal: \(topic ?? baseTitle)\n\nSource Material:\n\(promptContext)",
                generating: CelestiaPPTXPlan.self
            ) {
                let plan = response.content
                if !plan.title.isEmpty { deckTitle = plan.title }
                buildSlides.append(StudioParsedPPTXDeck.Slide(
                    id: 0,
                    title: deckTitle,
                    subtitle: plan.subtitle.isEmpty ? palette.name : plan.subtitle,
                    bullets: [],
                    metrics: [],
                    speakerNotes: "Welcome everyone. Today we will walk through \(deckTitle).",
                    imageData: nil,
                    layoutKind: "cover"
                ))
                for (i, sp) in plan.slides.prefix(12).enumerated() {
                    let img = i < embeddedImages.count ? embeddedImages[i].jpegData : nil
                    buildSlides.append(StudioParsedPPTXDeck.Slide(
                        id: buildSlides.count,
                        title: sp.title,
                        subtitle: "",
                        bullets: sp.bullets.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty },
                        metrics: [],
                        speakerNotes: sp.speakerNotes,
                        imageData: img,
                        layoutKind: img != nil ? "media" : "bullets"
                    ))
                }
            }
        }
        #endif

        // Deterministic fallback if FoundationModels is unavailable or photo-only deck
        if buildSlides.isEmpty {
            buildSlides.append(StudioParsedPPTXDeck.Slide(
                id: 0,
                title: deckTitle,
                subtitle: String(localized: "Created in MyConverter Studio"),
                bullets: [],
                metrics: [],
                speakerNotes: "Opening slide for \(deckTitle).",
                imageData: nil,
                layoutKind: "cover"
            ))

            if !sourceText.isEmpty {
                let sections = splitTextIntoSlideSections(sourceText, desiredCount: max(2, targetSlides - 1))
                for (i, sec) in sections.enumerated() {
                    let img = i < embeddedImages.count ? embeddedImages[i].jpegData : nil
                    buildSlides.append(StudioParsedPPTXDeck.Slide(
                        id: buildSlides.count,
                        title: sec.title,
                        subtitle: "",
                        bullets: sec.bullets,
                        metrics: [],
                        speakerNotes: sec.bullets.prefix(2).joined(separator: " "),
                        imageData: img,
                        layoutKind: img != nil ? "media" : "bullets"
                    ))
                }
            } else if !embeddedImages.isEmpty {
                for (i, img) in embeddedImages.prefix(12).enumerated() {
                    buildSlides.append(StudioParsedPPTXDeck.Slide(
                        id: i + 1,
                        title: img.name,
                        subtitle: "",
                        bullets: [String(localized: "Visual slide \(i + 1) of \(embeddedImages.count)")],
                        metrics: [],
                        speakerNotes: "Showcase frame: \(img.name).",
                        imageData: img.jpegData,
                        layoutKind: "media"
                    ))
                }
            } else {
                let defaultHeadings = [
                    String(localized: "Executive Overview"),
                    String(localized: "Key Insights & Metrics"),
                    String(localized: "Strategic Architecture"),
                    String(localized: "Action Roadmap"),
                    String(localized: "Summary & Next Steps")
                ]
                for (i, heading) in defaultHeadings.prefix(max(2, targetSlides - 1)).enumerated() {
                    let bullets: [String] = i == 1
                        ? ["98% · Readiness", "3× · Efficiency", "24/7 · Reliability"]
                        : [
                            "\(deckTitle) — core objective \(i + 1)",
                            String(localized: "Replace this line with supporting data or evidence"),
                            String(localized: "Highlight the primary takeaway for stakeholders")
                        ]
                    buildSlides.append(StudioParsedPPTXDeck.Slide(
                        id: i + 1,
                        title: heading,
                        subtitle: "",
                        bullets: bullets,
                        metrics: [],
                        speakerNotes: "Discuss \(heading.lowercased()) for \(deckTitle).",
                        imageData: nil,
                        layoutKind: "bullets"
                    ))
                }
            }
        }

        // Remaining images beyond text slides become dedicated photo slides
        let usedImgs = buildSlides.filter { $0.imageData != nil }.count
        if usedImgs < embeddedImages.count {
            for idx in usedImgs..<min(embeddedImages.count, 14) {
                buildSlides.append(StudioParsedPPTXDeck.Slide(
                    id: buildSlides.count,
                    title: embeddedImages[idx].name,
                    subtitle: "",
                    bullets: [],
                    metrics: [],
                    speakerNotes: "Visual reference: \(embeddedImages[idx].name).",
                    imageData: embeddedImages[idx].jpegData,
                    layoutKind: "media"
                ))
            }
        }

        let pptxData = buildOpenXMLPPTXData(title: deckTitle, slides: buildSlides, palette: palette)
        guard !pptxData.isEmpty else { throw StudioCelestiaEngineError.pptxBuildFailed }

        let dir = try studioOutputDirectory()
        let stem = safeStem(from: deckTitle, fallback: "presentation")
        let outURL = uniqueURL(in: dir, filename: "\(stem).pptx")
        try pptxData.write(to: outURL, options: .atomic)

        let parsedDeck = StudioParsedPPTXDeck.inspect(url: outURL) ?? StudioParsedPPTXDeck(
            title: deckTitle,
            themeName: palette.name,
            primaryHex: palette.primaryHex,
            secondaryHex: palette.secondaryHex,
            backgroundHex: palette.bgHex,
            isDarkTheme: palette.isDark,
            slides: buildSlides
        )

        let outFile = makeOutputFile(url: outURL, filename: outURL.lastPathComponent)
        let summary = String(localized: "Built a \(parsedDeck.slides.count)-slide 16:9 PowerPoint deck (.pptx) with the \(palette.name) theme and speaker notes.")
        return (outFile, parsedDeck, summary)
    }

    private static func splitTextIntoSlideSections(_ text: String, desiredCount: Int) -> [(title: String, bullets: [String])] {
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var sections: [(title: String, bullets: [String])] = []
        var curTitle = ""
        var curBullets: [String] = []

        for line in lines {
            if line.hasPrefix("#") {
                if !curTitle.isEmpty || !curBullets.isEmpty {
                    sections.append((curTitle.isEmpty ? "Section \(sections.count + 1)" : curTitle, Array(curBullets.prefix(5))))
                    curBullets = []
                }
                curTitle = line.drop(while: { $0 == "#" || $0 == " " }).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ") {
                curBullets.append(String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces))
            } else if curTitle.isEmpty && line.count <= 60 {
                curTitle = line
            } else {
                curBullets.append(String(line.prefix(110)))
            }
        }
        if !curTitle.isEmpty || !curBullets.isEmpty {
            sections.append((curTitle.isEmpty ? "Overview" : curTitle, Array(curBullets.prefix(5))))
        }
        if sections.count >= 2 { return Array(sections.prefix(12)) }

        // Chunk plain prose evenly into sentences
        let sentences = text
            .replacingOccurrences(of: "\n", with: " ")
            .components(separatedBy: CharacterSet(charactersIn: ".!?。！？"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 12 }
        let chunkSize = max(2, Int(ceil(Double(max(1, sentences.count)) / Double(max(1, desiredCount)))))
        var out: [(String, [String])] = []
        for start in stride(from: 0, to: sentences.count, by: chunkSize) {
            let chunk = Array(sentences[start..<min(start + chunkSize, sentences.count)])
            let heading = chunk.first.map { String($0.split(separator: " ").prefix(6).joined(separator: " ")) } ?? "Key Point \(out.count + 1)"
            out.append((heading, chunk.prefix(4).map { String($0.prefix(100)) }))
            if out.count >= desiredCount { break }
        }
        return out.isEmpty ? [("Overview", [String(text.prefix(120))])] : out
    }

    private static func buildOpenXMLPPTXData(
        title: String,
        slides: [StudioParsedPPTXDeck.Slide],
        palette: PPTXThemePalette
    ) -> Data {
        // Widescreen 16:9 EMU: 12192000 x 6858000 (13.333 in x 7.5 in)
        let w = 12_192_000
        let h = 6_858_000
        var entries: [(path: String, data: Data, storeUncompressed: Bool)] = []
        func addXML(_ path: String, _ xml: String) {
            entries.append((path, Data(xml.utf8), false))
        }

        var contentTypes = [
            #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"#,
            #"<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">"#,
            #"<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>"#,
            #"<Default Extension="xml" ContentType="application/xml"/>"#,
            #"<Default Extension="jpg" ContentType="image/jpeg"/>"#,
            #"<Override PartName="/ppt/presentation.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml"/>"#,
            #"<Override PartName="/ppt/slideMasters/slideMaster1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slideMaster+xml"/>"#,
            #"<Override PartName="/ppt/slideLayouts/slideLayout1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slideLayout+xml"/>"#,
            #"<Override PartName="/ppt/theme/theme1.xml" ContentType="application/vnd.openxmlformats-officedocument.theme+xml"/>"#,
            #"<Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>"#,
            #"<Override PartName="/docProps/app.xml" ContentType="application/vnd.openxmlformats-officedocument.extended-properties+xml"/>"#
        ]

        var presRels = [
            #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"#,
            #"<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">"#,
            #"<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster" Target="slideMasters/slideMaster1.xml"/>"#,
            #"<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme" Target="theme/theme1.xml"/>"#
        ]
        var sldIdLst: [String] = []
        var imageCounter = 0

        for (idx, slide) in slides.enumerated() {
            let n = idx + 1
            let rId = "rId\(n + 2)"
            contentTypes.append(#"<Override PartName="/ppt/slides/slide\#(n).xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slide+xml"/>"#)
            contentTypes.append(#"<Override PartName="/ppt/notesSlides/notesSlide\#(n).xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.notesSlide+xml"/>"#)
            presRels.append(#"<Relationship Id="\#(rId)" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide" Target="slides/slide\#(n).xml"/>"#)
            sldIdLst.append(#"<p:sldId id="\#(256 + idx)" r:id="\#(rId)"/>"#)

            var slideRelItems = [
                #"<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout" Target="../slideLayouts/slideLayout1.xml"/>"#,
                #"<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/notesSlide" Target="../notesSlides/notesSlide\#(n).xml"/>"#
            ]
            var picXML = ""
            if let imgData = slide.imageData {
                imageCounter += 1
                let mediaPath = "ppt/media/image\(imageCounter).jpg"
                entries.append((mediaPath, imgData, true))
                slideRelItems.append(#"<Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="../media/image\#(imageCounter).jpg"/>"#)
                let picX = slide.bullets.isEmpty ? 1_200_000 : 6_700_000
                let picY = 1_650_000
                let picW = slide.bullets.isEmpty ? 9_792_000 : 4_650_000
                let picH = 4_250_000
                picXML = """
                <p:pic>
                  <p:nvPicPr><p:cNvPr id="90" name="Image \(imageCounter)"/><p:cNvPicPr><a:picLocks noChangeAspect="1"/></p:cNvPicPr><p:nvPr/></p:nvPicPr>
                  <p:blipFill><a:blip r:embed="rId3"/><a:stretch><a:fillRect/></a:stretch></p:blipFill>
                  <p:spPr>
                    <a:xfrm><a:off x="\(picX)" y="\(picY)"/><a:ext cx="\(picW)" cy="\(picH)"/></a:xfrm>
                    <a:prstGeom prst="roundRect"><a:avLst><a:gd name="adj" fmla="val 6000"/></a:avLst></a:prstGeom>
                  </p:spPr>
                </p:pic>
                """
            }

            let slideXML = buildSingleSlideXML(
                index: idx,
                total: slides.count,
                slide: slide,
                palette: palette,
                widthEMU: w,
                heightEMU: h,
                pictureXML: picXML
            )
            addXML("ppt/slides/slide\(n).xml", slideXML)
            addXML("ppt/slides/_rels/slide\(n).xml.rels", """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
            \(slideRelItems.joined(separator: "\n"))
            </Relationships>
            """)

            let notesXML = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <p:notes xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">
              <p:cSld><p:spTree>
                <p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>
                <p:grpSpPr/>
                <p:sp>
                  <p:nvSpPr><p:cNvPr id="2" name="Notes"/><p:cNvSpPr><a:spLocks noGrp="1"/></p:cNvSpPr><p:nvPr><p:ph type="body" idx="1"/></p:nvPr></p:nvSpPr>
                  <p:spPr/>
                  <p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:t>\(xmlEscape(slide.speakerNotes))</a:t></a:r></a:p></p:txBody>
                </p:sp>
              </p:spTree></p:cSld>
            </p:notes>
            """
            addXML("ppt/notesSlides/notesSlide\(n).xml", notesXML)
            addXML("ppt/notesSlides/_rels/notesSlide\(n).xml.rels", """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
              <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide" Target="../slides/slide\(n).xml"/>
            </Relationships>
            """)
        }

        contentTypes.append("</Types>")
        presRels.append("</Relationships>")
        addXML("[Content_Types].xml", contentTypes.joined(separator: "\n"))
        addXML("_rels/.rels", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="ppt/presentation.xml"/>
          <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>
          <Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties" Target="docProps/app.xml"/>
        </Relationships>
        """)
        addXML("ppt/presentation.xml", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <p:presentation xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">
          <p:sldMasterIdLst><p:sldMasterId id="2147483648" r:id="rId1"/></p:sldMasterIdLst>
          <p:sldIdLst>\(sldIdLst.joined())</p:sldIdLst>
          <p:sldSz cx="\(w)" cy="\(h)"/>
          <p:notesSz cx="6858000" cy="9144000"/>
        </p:presentation>
        """)
        addXML("ppt/_rels/presentation.xml.rels", presRels.joined(separator: "\n"))
        addXML("ppt/slideMasters/slideMaster1.xml", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <p:sldMaster xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">
          <p:cSld><p:bg><p:bgPr><a:solidFill><a:srgbClr val="\(palette.bgHex)"/></a:solidFill><a:effectLst/></p:bgPr></p:bg>
            <p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/></p:spTree>
          </p:cSld>
          <p:clrMap bg1="lt1" tx1="dk1" bg2="lt2" tx2="dk2" accent1="accent1" accent2="accent2" accent3="accent3" accent4="accent4" accent5="accent5" accent6="accent6" hlink="hlink" folHlink="folHlink"/>
          <p:sldLayoutIdLst><p:sldLayoutId id="2147483649" r:id="rId1"/></p:sldLayoutIdLst>
        </p:sldMaster>
        """)
        addXML("ppt/slideMasters/_rels/slideMaster1.xml.rels", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout" Target="../slideLayouts/slideLayout1.xml"/>
          <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme" Target="../theme/theme1.xml"/>
        </Relationships>
        """)
        addXML("ppt/slideLayouts/slideLayout1.xml", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <p:sldLayout xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" type="blank">
          <p:cSld name="Studio Blank"><p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/></p:spTree></p:cSld>
        </p:sldLayout>
        """)
        addXML("ppt/slideLayouts/_rels/slideLayout1.xml.rels", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster" Target="../slideMasters/slideMaster1.xml"/>
        </Relationships>
        """)
        addXML("ppt/theme/theme1.xml", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <a:theme xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" name="\(xmlEscape(palette.name))">
          <a:themeElements>
            <a:clrScheme name="\(xmlEscape(palette.name))">
              <a:dk1><a:srgbClr val="\(palette.textHex)"/></a:dk1>
              <a:lt1><a:srgbClr val="\(palette.bgHex)"/></a:lt1>
              <a:dk2><a:srgbClr val="\(palette.mutedHex)"/></a:dk2>
              <a:lt2><a:srgbClr val="\(palette.cardHex)"/></a:lt2>
              <a:accent1><a:srgbClr val="\(palette.primaryHex)"/></a:accent1>
              <a:accent2><a:srgbClr val="\(palette.secondaryHex)"/></a:accent2>
              <a:accent3><a:srgbClr val="8B5CF6"/></a:accent3>
              <a:accent4><a:srgbClr val="F59E0B"/></a:accent4>
              <a:accent5><a:srgbClr val="EC4899"/></a:accent5>
              <a:accent6><a:srgbClr val="06B6D4"/></a:accent6>
              <a:hlink><a:srgbClr val="\(palette.primaryHex)"/></a:hlink>
              <a:folHlink><a:srgbClr val="\(palette.secondaryHex)"/></a:folHlink>
            </a:clrScheme>
            <a:fontScheme name="AppleSans">
              <a:majorFont><a:latin typeface="Helvetica Neue"/><a:ea typeface=""/><a:cs typeface=""/></a:majorFont>
              <a:minorFont><a:latin typeface="Helvetica Neue"/><a:ea typeface=""/><a:cs typeface=""/></a:minorFont>
            </a:fontScheme>
            <a:fmtScheme name="Clean">
              <a:fillStyleLst><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:fillStyleLst>
              <a:lnStyleLst><a:ln w="9525"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln></a:lnStyleLst>
              <a:effectStyleLst><a:effectStyle><a:effectLst/></a:effectStyle></a:effectStyleLst>
              <a:bgFillStyleLst><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:bgFillStyleLst>
            </a:fmtScheme>
          </a:themeElements>
        </a:theme>
        """)
        let isoNow = ISO8601DateFormatter().string(from: Date())
        addXML("docProps/core.xml", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
          <dc:title>\(xmlEscape(title))</dc:title>
          <dc:creator>MyConverter Studio</dc:creator>
          <dcterms:created xsi:type="dcterms:W3CDTF">\(isoNow)</dcterms:created>
        </cp:coreProperties>
        """)
        addXML("docProps/app.xml", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/extended-properties">
          <Application>MyConverter Studio</Application>
          <Slides>\(slides.count)</Slides>
          <PresentationFormat>Widescreen</PresentationFormat>
        </Properties>
        """)

        return StudioAuroraZIPHelper.buildZIP(entries: entries)
    }

    private static func buildSingleSlideXML(
        index: Int,
        total: Int,
        slide: StudioParsedPPTXDeck.Slide,
        palette: PPTXThemePalette,
        widthEMU: Int,
        heightEMU: Int,
        pictureXML: String
    ) -> String {
        let accentBar = """
        <p:sp>
          <p:nvSpPr><p:cNvPr id="10" name="AccentBar"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr>
          <p:spPr>
            <a:xfrm><a:off x="0" y="0"/><a:ext cx="\(widthEMU)" cy="110000"/></a:xfrm>
            <a:prstGeom prst="rect"><a:avLst/></a:prstGeom>
            <a:gradFill><a:gsLst>
              <a:gs pos="0"><a:srgbClr val="\(palette.primaryHex)"/></a:gs>
              <a:gs pos="100000"><a:srgbClr val="\(palette.secondaryHex)"/></a:gs>
            </a:gsLst><a:lin ang="0" scaled="1"/></a:gradFill>
          </p:spPr>
        </p:sp>
        """

        if index == 0 {
            return """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <p:sld xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">
              <p:cSld>
                <p:bg><p:bgPr><a:solidFill><a:srgbClr val="\(palette.bgHex)"/></a:solidFill><a:effectLst/></p:bgPr></p:bg>
                <p:spTree>
                  <p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>
                  <p:grpSpPr/>
                  \(accentBar)
                  <p:sp>
                    <p:nvSpPr><p:cNvPr id="2" name="CoverCard"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr>
                    <p:spPr>
                      <a:xfrm><a:off x="900000" y="1550000"/><a:ext cx="10392000" cy="3750000"/></a:xfrm>
                      <a:prstGeom prst="roundRect"><a:avLst><a:gd name="adj" fmla="val 6500"/></a:avLst></a:prstGeom>
                      <a:solidFill><a:srgbClr val="\(palette.cardHex)"/></a:solidFill>
                      <a:ln w="12700"><a:solidFill><a:srgbClr val="\(palette.primaryHex)"/></a:solidFill></a:ln>
                    </p:spPr>
                    <p:txBody>
                      <a:bodyPr anchor="ctr" lIns="540000" rIns="540000"/>
                      <a:lstStyle/>
                      <a:p><a:pPr algn="l" spcAft="18000"/><a:r><a:rPr lang="en-US" sz="4400" b="1"><a:solidFill><a:srgbClr val="\(palette.textHex)"/></a:solidFill></a:rPr><a:t>\(xmlEscape(slide.title))</a:t></a:r></a:p>
                      <a:p><a:pPr algn="l"/><a:r><a:rPr lang="en-US" sz="2000"><a:solidFill><a:srgbClr val="\(palette.mutedHex)"/></a:solidFill></a:rPr><a:t>\(xmlEscape(slide.subtitle))</a:t></a:r></a:p>
                    </p:txBody>
                  </p:sp>
                </p:spTree>
              </p:cSld>
            </p:sld>
            """
        }

        let bodyW = pictureXML.isEmpty ? 10_592_000 : 5_600_000
        let bulletParas = slide.bullets.map { b in
            """
            <a:p>
              <a:pPr lvl="0" marL="320000" indent="-220000"><a:spcAft><a:spcPts val="1400"/></a:spcAft><a:buClr><a:srgbClr val="\(palette.secondaryHex)"/></a:buClr><a:buChar char="●"/></a:pPr>
              <a:r><a:rPr lang="en-US" sz="2100"><a:solidFill><a:srgbClr val="\(palette.textHex)"/></a:solidFill></a:rPr><a:t>\(xmlEscape(b))</a:t></a:r>
            </a:p>
            """
        }.joined(separator: "\n")

        let cardBodyXML = slide.bullets.isEmpty ? "" : """
        <p:sp>
          <p:nvSpPr><p:cNvPr id="4" name="BodyCard"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr>
          <p:spPr>
            <a:xfrm><a:off x="800000" y="1650000"/><a:ext cx="\(bodyW)" cy="4250000"/></a:xfrm>
            <a:prstGeom prst="roundRect"><a:avLst><a:gd name="adj" fmla="val 4500"/></a:avLst></a:prstGeom>
            <a:solidFill><a:srgbClr val="\(palette.cardHex)"/></a:solidFill>
          </p:spPr>
          <p:txBody>
            <a:bodyPr wrap="square" lIns="360000" rIns="320000" tIns="320000" bIns="240000"/>
            <a:lstStyle/>
            \(bulletParas)
          </p:txBody>
        </p:sp>
        """

        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <p:sld xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">
          <p:cSld>
            <p:bg><p:bgPr><a:solidFill><a:srgbClr val="\(palette.bgHex)"/></a:solidFill><a:effectLst/></p:bgPr></p:bg>
            <p:spTree>
              <p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>
              <p:grpSpPr/>
              \(accentBar)
              <p:sp>
                <p:nvSpPr><p:cNvPr id="2" name="SlideTitle"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr>
                <p:spPr><a:xfrm><a:off x="800000" y="520000"/><a:ext cx="10592000" cy="920000"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr>
                <p:txBody>
                  <a:bodyPr anchor="ctr"/>
                  <a:lstStyle/>
                  <a:p><a:r><a:rPr lang="en-US" sz="3200" b="1"><a:solidFill><a:srgbClr val="\(palette.textHex)"/></a:solidFill></a:rPr><a:t>\(xmlEscape(slide.title))</a:t></a:r></a:p>
                </p:txBody>
              </p:sp>
              \(cardBodyXML)
              \(pictureXML)
              <p:sp>
                <p:nvSpPr><p:cNvPr id="5" name="SlideFooter"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr>
                <p:spPr><a:xfrm><a:off x="10200000" y="\(heightEMU - 520000)"/><a:ext cx="1200000" cy="320000"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr>
                <p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:pPr algn="r"/><a:r><a:rPr lang="en-US" sz="1100"><a:solidFill><a:srgbClr val="\(palette.mutedHex)"/></a:solidFill></a:rPr><a:t>\(index + 1) / \(total)</a:t></a:r></a:p></p:txBody>
              </p:sp>
            </p:spTree>
          </p:cSld>
        </p:sld>
        """
    }

    private static func renderPPTXDeckToPDF(_ deck: StudioParsedPPTXDeck, to url: URL) throws {
        var box = CGRect(x: 0, y: 0, width: 960, height: 540)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else {
            throw StudioCelestiaEngineError.pptxBuildFailed
        }
        let bg = cgColorFromHex(deck.backgroundHex)
        let primary = cgColorFromHex(deck.primaryHex)
        let textCol = deck.isDarkTheme ? CGColor(red: 0.96, green: 0.97, blue: 0.99, alpha: 1) : CGColor(red: 0.08, green: 0.11, blue: 0.18, alpha: 1)
        let mutedCol = deck.isDarkTheme ? CGColor(red: 0.65, green: 0.72, blue: 0.82, alpha: 1) : CGColor(red: 0.35, green: 0.42, blue: 0.52, alpha: 1)

        for (i, slide) in deck.slides.enumerated() {
            ctx.beginPDFPage(nil)
            ctx.setFillColor(bg)
            ctx.fill(box)
            ctx.setFillColor(primary)
            ctx.fill(CGRect(x: 0, y: box.height - 8, width: box.width, height: 8))

            drawTextBlock(slide.title, in: CGRect(x: 56, y: i == 0 ? 250 : 420, width: 848, height: 84), ctx: ctx, size: i == 0 ? 34 : 26, bold: true, color: textCol)
            if !slide.subtitle.isEmpty {
                drawTextBlock(slide.subtitle, in: CGRect(x: 56, y: 190, width: 848, height: 50), ctx: ctx, size: 17, bold: false, color: mutedCol)
            }
            let bulletWidth: CGFloat = slide.imageData != nil ? 450 : 840
            var yCursor: CGFloat = 370
            for b in slide.bullets.prefix(6) {
                drawTextBlock("•  \(b)", in: CGRect(x: 64, y: yCursor - 44, width: bulletWidth, height: 48), ctx: ctx, size: 15.5, bold: false, color: textCol)
                yCursor -= 50
            }
            if let imgData = slide.imageData,
               let src = CGImageSourceCreateWithData(imgData as CFData, nil),
               let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) {
                let target = slide.bullets.isEmpty ? CGRect(x: 96, y: 76, width: 768, height: 320) : CGRect(x: 540, y: 100, width: 364, height: 290)
                ctx.draw(cg, in: aspectFitRect(imageSize: CGSize(width: cg.width, height: cg.height), inside: target))
            }
            drawTextBlock("\(i + 1) / \(deck.slides.count)", in: CGRect(x: 820, y: 18, width: 90, height: 22), ctx: ctx, size: 10.5, bold: false, color: mutedCol)
            ctx.endPDFPage()
        }
        ctx.closePDF()
    }

    // MARK: 2. ChordPro Live Lead Sheet Studio (.cho / .chordpro)

    static func generateOrConvertChordPro(
        _ files: [IntentFile],
        targetFormat: String = "cho",
        transposeSemitones: Int = 0,
        titleHint: String? = nil,
        promptTopic: String? = nil
    ) async throws -> (output: StudioOutputFile, sheet: StudioParsedChordProSheet, summaryText: String) {
        let fmt = targetFormat.lowercased()
        let dir = try studioOutputDirectory()

        // Existing .cho/.chordpro file -> transpose / PDF songbook / plain lyrics
        if let choFile = files.first(where: {
            let ext = URL(filePath: $0.filename).pathExtension.lowercased()
            return ext == "cho" || ext == "chordpro" || ext == "chopro" || ext == "crd"
        }) {
            let mat = try materialize(choFile, fallbackExtension: "cho")
            defer { if mat.ownsTemp { try? FileManager.default.removeItem(at: mat.url) } }
            guard let parsed = StudioParsedChordProSheet.inspect(url: mat.url) else {
                throw StudioCelestiaEngineError.chordProParseFailed
            }
            let transposedRaw = transposeSemitones == 0 ? parsed.rawText : transposeChordProText(parsed.rawText, semitones: transposeSemitones)
            let updated = StudioParsedChordProSheet.parse(text: transposedRaw, fallbackTitle: parsed.title)
            let stem = safeStem(from: titleHint ?? updated.title, fallback: "leadsheet")

            if fmt == "pdf" {
                let pdfURL = uniqueURL(in: dir, filename: "\(stem)-songbook.pdf")
                try renderChordProSongbookPDF(updated, to: pdfURL)
                let out = makeOutputFile(url: pdfURL, filename: pdfURL.lastPathComponent)
                return (out, updated, String(localized: "Rendered printable PDF songbook with vector guitar fretboard diagrams for “\(updated.title)”."))
            } else if fmt == "txt" || fmt == "lyrics" {
                let plain = updated.sections.map { sec in
                    "[\(sec.label)]\n" + sec.lines.map { $0.segments.map(\.lyric).joined() }.joined(separator: "\n")
                }.joined(separator: "\n\n")
                let txtURL = uniqueURL(in: dir, filename: "\(stem)-lyrics.txt")
                try plain.write(to: txtURL, atomically: true, encoding: .utf8)
                return (makeOutputFile(url: txtURL, filename: txtURL.lastPathComponent), updated, String(localized: "Stripped chord brackets and exported clean lyrics text."))
            } else {
                let suffix = transposeSemitones == 0 ? "" : (transposeSemitones > 0 ? "-plus\(transposeSemitones)" : "-minus\(abs(transposeSemitones))")
                let choURL = uniqueURL(in: dir, filename: "\(stem)\(suffix).cho")
                try transposedRaw.write(to: choURL, atomically: true, encoding: .utf8)
                let msg = transposeSemitones == 0
                    ? String(localized: "Loaded ChordPro lead sheet “\(updated.title)” in key of \(updated.key) (\(updated.uniqueChords.count) unique chords).")
                    : String(localized: "Transposed “\(updated.title)” by \(transposeSemitones > 0 ? "+\(transposeSemitones)" : "\(transposeSemitones)") semitones into key of \(updated.key).")
                return (makeOutputFile(url: choURL, filename: choURL.lastPathComponent), updated, msg)
            }
        }

        // Audio / Video -> Accelerate vDSP FFT chroma chord tracking!
        if let audioFile = files.first(where: {
            ["mp3", "m4a", "wav", "aiff", "aif", "flac", "aac", "caf", "mp4", "mov", "m4v"].contains(URL(filePath: $0.filename).pathExtension.lowercased())
        }) {
            let mat = try materialize(audioFile, fallbackExtension: "m4a")
            defer { if mat.ownsTemp { try? FileManager.default.removeItem(at: mat.url) } }
            let tracked = await extractAudioChordProgression(url: mat.url)
            let songTitle = titleHint?.nilIfEmpty ?? URL(filePath: audioFile.filename).deletingPathExtension().lastPathComponent
            let progression = tracked.chords.isEmpty ? ["C", "G", "Am", "F", "C", "G", "F", "C"] : tracked.chords
            var lines = [
                "{title: \(songTitle)}",
                "{artist: Analyzed by MyConverter Studio}",
                "{key: \(tracked.key)}",
                "{tempo: \(tracked.bpm)}",
                ""
            ]
            if let capoInfo = StudioParsedChordProSheet.suggestedCapo(forChords: progression) {
                lines.append("{capo: \(capoInfo.capo)}")
                lines.append("{comment: Recommended Capo \(capoInfo.capo) — play \(capoInfo.shapeKey) open shapes}")
                lines.append("")
            }
            lines.append("{comment: Detected Progression · 4-bar phrases}")
            let barsPerSection = 8
            let labels = ["Intro / Verse 1", "Verse 2", "Chorus", "Bridge", "Outro"]
            for (sIdx, start) in stride(from: 0, to: progression.count, by: barsPerSection).enumerated() {
                let secLabel = labels[min(sIdx, labels.count - 1)]
                lines.append("{start_of_verse: \(secLabel)}")
                let slice = Array(progression[start..<min(start + barsPerSection, progression.count)])
                for rowStart in stride(from: 0, to: slice.count, by: 4) {
                    let bar = Array(slice[rowStart..<min(rowStart + 4, slice.count)])
                    let formatted = bar.map { "[\($0)] / / /  " }.joined(separator: "| ")
                    lines.append("| \(formatted)|")
                }
                lines.append("{end_of_verse}")
                lines.append("")
            }
            let raw = transposeSemitones == 0 ? lines.joined(separator: "\n") : transposeChordProText(lines.joined(separator: "\n"), semitones: transposeSemitones)
            let parsed = StudioParsedChordProSheet.parse(text: raw, fallbackTitle: songTitle)
            let choURL = uniqueURL(in: dir, filename: "\(safeStem(from: songTitle, fallback: "chords")).cho")
            try raw.write(to: choURL, atomically: true, encoding: .utf8)
            return (
                makeOutputFile(url: choURL, filename: choURL.lastPathComponent),
                parsed,
                String(localized: "Extracted \(parsed.uniqueChords.count) unique chords (key of \(parsed.key), ~\(parsed.tempoBPM) BPM) into an interactive ChordPro (.cho) lead sheet.")
            )
        }

        // Lyrics / Text / LRC / Topic -> ChordPro harmonization
        var lyricsText = ""
        if let txtFile = files.first {
            let mat = try materialize(txtFile, fallbackExtension: "txt")
            defer { if mat.ownsTemp { try? FileManager.default.removeItem(at: mat.url) } }
            if let raw = try? String(contentsOf: mat.url, encoding: .utf8) {
                lyricsText = raw.replacingOccurrences(of: #"\[\d{2}:\d{2}(?:\.\d{1,3})?\]"#, with: "", options: .regularExpression)
            }
        }
        let songTitle = titleHint?.nilIfEmpty
            ?? promptTopic?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty.map { String($0.prefix(48)) }
            ?? files.first.map { URL(filePath: $0.filename).deletingPathExtension().lastPathComponent }
            ?? String(localized: "Acoustic Sketch")

        var chordProRaw = ""
        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            let langName = activeLocalizedLanguageName()
            let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(instructions: """
            You are a session guitarist and songwriter. Output ONLY valid ChordPro format with {title:}, {artist:}, {key:}, {tempo:}, {start_of_verse: Verse 1}, {end_of_verse}, {start_of_chorus: Chorus}, {end_of_chorus}, and inline chords like [G]Walking [D]down the [Em]morning [C]road. No markdown code fences. Write lyrics in \(langName).
            """)
            let prompt = lyricsText.isEmpty
                ? "Compose a playable acoustic song lead sheet about: \(promptTopic ?? songTitle). 2 short verses and 1 chorus using warm guitar chords."
                : "Annotate these lyrics with tasteful inline ChordPro guitar chords:\n\(String(lyricsText.prefix(1800)))"
            if let resp = try? await session.respond(to: prompt), resp.content.contains("[") && resp.content.contains("]") {
                chordProRaw = resp.content
                    .replacingOccurrences(of: "```chordpro", with: "")
                    .replacingOccurrences(of: "```", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        #endif

        if chordProRaw.isEmpty {
            let cycle = ["G", "D", "Em", "C", "G", "D", "C", "G"]
            let sourceLines = lyricsText
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            let usable = sourceLines.isEmpty ? [
                "Sunlight drifts across the quiet floor",
                "Coffee warm beside the open door",
                "Hold the melody and let it ring",
                "Every gentle chord begins to sing"
            ] : sourceLines
            var out = ["{title: \(songTitle)}", "{artist: MyConverter Studio}", "{key: G}", "{tempo: 92}", "", "{start_of_verse: Verse 1}"]
            for (i, line) in usable.prefix(32).enumerated() {
                let c1 = cycle[(i * 2) % cycle.count]
                let c2 = cycle[(i * 2 + 1) % cycle.count]
                let words = line.split(separator: " ").map(String.init)
                if words.count >= 4 {
                    let mid = words.count / 2
                    let firstHalf = words[0..<mid].joined(separator: " ")
                    let secondHalf = words[mid...].joined(separator: " ")
                    out.append("[\(c1)]\(firstHalf) [\(c2)]\(secondHalf)")
                } else {
                    out.append("[\(c1)]\(line)")
                }
                if i == 3 && usable.count > 4 {
                    out.append("{end_of_verse}\n\n{start_of_chorus: Chorus}")
                }
            }
            out.append(usable.count > 4 ? "{end_of_chorus}" : "{end_of_verse}")
            chordProRaw = out.joined(separator: "\n")
        }

        let finalRaw = transposeSemitones == 0 ? chordProRaw : transposeChordProText(chordProRaw, semitones: transposeSemitones)
        let sheet = StudioParsedChordProSheet.parse(text: finalRaw, fallbackTitle: songTitle)
        let outURL = uniqueURL(in: dir, filename: "\(safeStem(from: songTitle, fallback: "leadsheet")).cho")
        try finalRaw.write(to: outURL, atomically: true, encoding: .utf8)
        return (
            makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
            sheet,
            String(localized: "Created interactive ChordPro lead sheet “\(sheet.title)” (\(sheet.key) · \(sheet.uniqueChords.count) chords). Tap any chord to hear an acoustic strum.")
        )
    }

    private static func transposeChordProText(_ raw: String, semitones: Int) -> String {
        guard semitones != 0, let rx = try? NSRegularExpression(pattern: #"\[([^\]]+)\]"#) else { return raw }
        var out = raw
        let ns = out as NSString
        for m in rx.matches(in: out, range: NSRange(location: 0, length: ns.length)).reversed() {
            let inner = ns.substring(with: m.range(at: 1))
            if StudioParsedChordProSheet.parseRoot(of: inner) != nil {
                let t = StudioParsedChordProSheet.transposeChord(inner, semitones: semitones)
                out = (out as NSString).replacingCharacters(in: m.range(at: 1), with: t)
            }
        }
        if let keyRx = try? NSRegularExpression(pattern: #"\{key:\s*([^}]+)\}"#, options: .caseInsensitive) {
            let kns = out as NSString
            if let km = keyRx.firstMatch(in: out, range: NSRange(location: 0, length: kns.length)) {
                let kVal = kns.substring(with: km.range(at: 1)).trimmingCharacters(in: .whitespaces)
                let newK = StudioParsedChordProSheet.transposeChord(kVal, semitones: semitones)
                out = (out as NSString).replacingCharacters(in: km.range(at: 1), with: newK)
            }
        }
        return out
    }

    private static func extractAudioChordProgression(url: URL) async -> (key: String, bpm: Int, chords: [String]) {
        let profile = await StudioQuantumAppleEngines.probeAudioMusicologyAndStemProfile(url: url)
        let sampleRate = 22050.0
        guard let samples = await readMonoAudio(url: url, sampleRate: sampleRate, maxSeconds: 90), samples.count >= 4096 else {
            return (profile.estimatedMusicalKey ?? "C", 96, [])
        }
        // Fast onset-envelope autocorrelation BPM estimate (65..170 BPM)
        let hop = 512
        let envCount = samples.count / hop
        var bpm = 96
        if envCount >= 80 {
            var env = [Float](repeating: 0, count: envCount)
            for i in 0..<envCount {
                var rms: Float = 0
                samples.withUnsafeBufferPointer { ptr in
                    vDSP_rmsqv(ptr.baseAddress! + i * hop, 1, &rms, vDSP_Length(hop))
                }
                env[i] = rms
            }
            var flux = [Float](repeating: 0, count: envCount)
            for i in 1..<envCount { flux[i] = max(0, env[i] - env[i - 1]) }
            let envRate = sampleRate / Double(hop)
            let minLag = max(1, Int((envRate * 60.0 / 170.0).rounded()))
            let maxLag = min(envCount / 2, Int((envRate * 60.0 / 65.0).rounded()))
            var bestLag = 0
            var bestCorr: Float = 0
            if minLag < maxLag {
                for lag in minLag...maxLag {
                    var corr: Float = 0
                    let len = envCount - lag
                    flux.withUnsafeBufferPointer { p in
                        vDSP_dotpr(p.baseAddress!, 1, p.baseAddress! + lag, 1, &corr, vDSP_Length(len))
                    }
                    if corr > bestCorr {
                        bestCorr = corr
                        bestLag = lag
                    }
                }
            }
            if bestLag > 0 && bestCorr > 0.0001 {
                bpm = max(60, min(180, Int((60.0 * envRate / Double(bestLag)).rounded())))
            }
        }
        // Window ~ 2 beats per chord check
        let stepSec = max(0.9, min(2.4, 120.0 / Double(bpm)))
        let fftSize = 4096
        let log2n = vDSP_Length(log2(Float(fftSize)))
        guard let fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else {
            return (profile.estimatedMusicalKey ?? "C", bpm, [])
        }
        defer { vDSP_destroy_fftsetup(fftSetup) }

        var window = [Float](repeating: 0, count: fftSize)
        vDSP_hann_window(&window, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))

        let stepSamples = max(fftSize, Int(stepSec * sampleRate))
        var chords: [String] = []
        var globalChroma = [Double](repeating: 0, count: 12)
        var realBuf = [Float](repeating: 0, count: fftSize / 2)
        var imagBuf = [Float](repeating: 0, count: fftSize / 2)
        var mags = [Float](repeating: 0, count: fftSize / 2)
        var windowed = [Float](repeating: 0, count: fftSize)

        var pos = 0
        while pos + fftSize <= samples.count && chords.count < 32 {
            samples.withUnsafeBufferPointer { sPtr in
                vDSP_vmul(sPtr.baseAddress! + pos, 1, window, 1, &windowed, 1, vDSP_Length(fftSize))
            }
            windowed.withUnsafeBufferPointer { wPtr in
                realBuf.withUnsafeMutableBufferPointer { rPtr in
                    imagBuf.withUnsafeMutableBufferPointer { iPtr in
                        var split = DSPSplitComplex(realp: rPtr.baseAddress!, imagp: iPtr.baseAddress!)
                        wPtr.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: fftSize / 2) { cPtr in
                            vDSP_ctoz(cPtr, 2, &split, 1, vDSP_Length(fftSize / 2))
                        }
                        vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                        vDSP_zvabs(&split, 1, &mags, 1, vDSP_Length(fftSize / 2))
                    }
                }
            }

            var chroma = [Double](repeating: 0, count: 12)
            let binHz = sampleRate / Double(fftSize)
            for bin in 12..<min(fftSize / 2, Int(2200.0 / binHz)) {
                let hz = Double(bin) * binHz
                let midi = 69.0 + 12.0 * log2(hz / 440.0)
                let pc = ((Int(midi.rounded()) % 12) + 12) % 12
                let energy = Double(mags[bin])
                chroma[pc] += energy
                globalChroma[pc] += energy
            }
            if let matched = StudioQuantumAppleEngines.matchTriadChord(chroma: chroma) {
                chords.append(matched)
            }
            pos += stepSamples
        }
        let detectedKey = profile.estimatedMusicalKey ?? StudioQuantumAppleEngines.estimateKeyFromChroma(globalChroma)
        return (detectedKey, bpm, chords)
    }

    private static func renderChordProSongbookPDF(_ sheet: StudioParsedChordProSheet, to url: URL) throws {
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else {
            throw StudioCelestiaEngineError.chordProBuildFailed
        }
        ctx.beginPDFPage(nil)
        ctx.setFillColor(red: 0.99, green: 0.99, blue: 1, alpha: 1)
        ctx.fill(box)
        let ink = CGColor(red: 0.08, green: 0.10, blue: 0.16, alpha: 1)
        let accent = CGColor(red: 0.86, green: 0.32, blue: 0.24, alpha: 1)
        let muted = CGColor(red: 0.42, green: 0.46, blue: 0.54, alpha: 1)

        drawTextBlock(sheet.title, in: CGRect(x: 48, y: 718, width: 516, height: 34), ctx: ctx, size: 22, bold: true, color: ink)
        let sub = [sheet.artist, "Key: \(sheet.key)", "\(sheet.tempoBPM) BPM", sheet.capo > 0 ? "Capo \(sheet.capo)" : ""].filter { !$0.isEmpty }.joined(separator: "  ·  ")
        drawTextBlock(sub, in: CGRect(x: 48, y: 696, width: 516, height: 18), ctx: ctx, size: 10.5, bold: false, color: muted)

        // Vector 6-string fretboard diagrams row (up to 7 unique chords)
        var fx: CGFloat = 48
        let fy: CGFloat = 612
        for ch in sheet.uniqueChords.prefix(7) {
            let fing = StudioParsedChordProSheet.fingering(forChord: ch)
            drawTextBlock(ch, in: CGRect(x: fx, y: fy + 58, width: 62, height: 14), ctx: ctx, size: 9.5, bold: true, color: accent)
            let gridW: CGFloat = 50, gridH: CGFloat = 48
            ctx.setStrokeColor(red: 0.35, green: 0.38, blue: 0.45, alpha: 0.7)
            ctx.setLineWidth(0.7)
            for s in 0..<6 {
                let x = fx + CGFloat(s) * (gridW / 5.0)
                ctx.move(to: CGPoint(x: x, y: fy)); ctx.addLine(to: CGPoint(x: x, y: fy + gridH))
            }
            for f in 0..<5 {
                let y = fy + CGFloat(f) * (gridH / 4.0)
                ctx.move(to: CGPoint(x: fx, y: y)); ctx.addLine(to: CGPoint(x: fx + gridW, y: y))
            }
            ctx.strokePath()
            if fing.baseFret == 1 {
                ctx.setLineWidth(2.2); ctx.setStrokeColor(ink)
                ctx.move(to: CGPoint(x: fx, y: fy + gridH)); ctx.addLine(to: CGPoint(x: fx + gridW, y: fy + gridH))
                ctx.strokePath()
            }
            ctx.setFillColor(accent)
            for (s, fret) in fing.frets.enumerated() where fret > 0 {
                let rel = fret - fing.baseFret + 1
                guard rel >= 1 && rel <= 4 else { continue }
                let cx = fx + CGFloat(s) * (gridW / 5.0)
                let cy = fy + gridH - (CGFloat(rel) - 0.5) * (gridH / 4.0)
                ctx.fillEllipse(in: CGRect(x: cx - 3.2, y: cy - 3.2, width: 6.4, height: 6.4))
            }
            fx += 74
        }

        var y: CGFloat = 574
        for sec in sheet.sections {
            if y < 90 { ctx.endPDFPage(); ctx.beginPDFPage(nil); ctx.setFillColor(red: 0.99, green: 0.99, blue: 1, alpha: 1); ctx.fill(box); y = 732 }
            drawTextBlock(sec.label.uppercased(), in: CGRect(x: 48, y: y, width: 300, height: 15), ctx: ctx, size: 9, bold: true, color: accent)
            y -= 20
            for line in sec.lines {
                if y < 68 { ctx.endPDFPage(); ctx.beginPDFPage(nil); ctx.setFillColor(red: 0.99, green: 0.99, blue: 1, alpha: 1); ctx.fill(box); y = 732 }
                var xPos: CGFloat = 48
                let hasChords = line.segments.contains { $0.chord != nil }
                for seg in line.segments {
                    if let c = seg.chord {
                        drawTextBlock(c, in: CGRect(x: xPos, y: y + 12, width: 80, height: 13), ctx: ctx, size: 9.5, bold: true, color: accent)
                    }
                    let txt = seg.lyric.isEmpty ? "    " : seg.lyric
                    let w = max(CGFloat(txt.count) * 6.4, (seg.chord != nil ? CGFloat(seg.chord!.count) * 7.2 + 8 : 0))
                    drawTextBlock(txt, in: CGRect(x: xPos, y: y - 2, width: min(w + 14, 560 - xPos), height: 15), ctx: ctx, size: 11, bold: false, color: ink)
                    xPos += w
                    if xPos > 540 { break }
                }
                y -= hasChords ? 30 : 17
            }
            y -= 10
        }
        ctx.endPDFPage()
        ctx.closePDF()
    }

    // MARK: 3. OPML 2.0 Mind Map & Outliner Studio (.opml)

    static func createOrConvertMindMapOPML(
        _ files: [IntentFile],
        targetFormat: String = "opml",
        titleHint: String? = nil,
        promptTopic: String? = nil
    ) async throws -> (output: StudioOutputFile, map: StudioParsedOPMLMap, summaryText: String) {
        let fmt = targetFormat.lowercased()
        let dir = try studioOutputDirectory()

        if let opmlFile = files.first(where: { $0.filename.lowercased().hasSuffix(".opml") }) {
            let mat = try materialize(opmlFile, fallbackExtension: "opml")
            defer { if mat.ownsTemp { try? FileManager.default.removeItem(at: mat.url) } }
            guard let parsed = StudioParsedOPMLMap.inspect(url: mat.url) else {
                throw StudioCelestiaEngineError.opmlParseFailed
            }
            let stem = safeStem(from: titleHint ?? parsed.title, fallback: "mindmap")
            if fmt == "md" || fmt == "markdown" {
                var lines = ["# \(parsed.title)", ""]
                func emit(_ node: StudioParsedOPMLMap.Node, depth: Int) {
                    let indent = String(repeating: "  ", count: depth)
                    let linkPart = (node.htmlURL ?? node.xmlURL).map { " (\($0))" } ?? ""
                    lines.append("\(indent)- \(node.text)\(linkPart)")
                    for c in node.children { emit(c, depth: depth + 1) }
                }
                for r in parsed.roots { emit(r, depth: 0) }
                let outURL = uniqueURL(in: dir, filename: "\(stem).md")
                try lines.joined(separator: "\n").write(to: outURL, atomically: true, encoding: .utf8)
                return (makeOutputFile(url: outURL, filename: outURL.lastPathComponent), parsed, String(localized: "Converted OPML outline (\(parsed.totalNodeCount) nodes) to hierarchical Markdown."))
            } else if fmt == "mmd" || fmt == "mermaid" {
                var lines = ["mindmap", "  root((\(parsed.title.replacingOccurrences(of: "(", with: "").replacingOccurrences(of: ")", with: ""))))"]
                func emit(_ node: StudioParsedOPMLMap.Node, depth: Int) {
                    let indent = String(repeating: "  ", count: depth + 2)
                    lines.append("\(indent)\(node.text.replacingOccurrences(of: "\n", with: " "))")
                    for c in node.children.prefix(8) { emit(c, depth: depth + 1) }
                }
                for r in parsed.roots.prefix(8) { emit(r, depth: 0) }
                let outURL = uniqueURL(in: dir, filename: "\(stem).mmd")
                try lines.joined(separator: "\n").write(to: outURL, atomically: true, encoding: .utf8)
                return (makeOutputFile(url: outURL, filename: outURL.lastPathComponent), parsed, String(localized: "Exported OPML mind map to Mermaid (.mmd) diagram syntax."))
            } else {
                let outURL = uniqueURL(in: dir, filename: "\(stem).opml")
                try FileManager.default.copyItem(at: mat.url, to: outURL)
                return (makeOutputFile(url: outURL, filename: outURL.lastPathComponent), parsed, String(localized: "Loaded OPML mind map “\(parsed.title)” (\(parsed.totalNodeCount) nodes, depth \(parsed.maxDepth))."))
            }
        }

        let sourceText = extractCombinedText(from: files, limit: 4500)
        let topic = promptTopic?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        var rootTitle = titleHint?.nilIfEmpty
            ?? topic.map { String($0.prefix(52)) }
            ?? files.first.map { URL(filePath: $0.filename).deletingPathExtension().lastPathComponent }
            ?? String(localized: "Mind Map")

        var branches: [(title: String, children: [String])] = []

        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability, (!sourceText.isEmpty || topic != nil) {
            let langName = activeLocalizedLanguageName()
            let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(instructions: "You create crisp, structured hierarchical mind maps in \(langName). Each branch title under 6 words, each child node under 10 words.")
            let prompt = sourceText.isEmpty
                ? "Create a comprehensive mind map for: \(topic ?? rootTitle)"
                : "Synthesize a structured mind map for '\(topic ?? rootTitle)' from:\n\(String(sourceText.prefix(2600)))"
            if let resp = try? await session.respond(to: prompt, generating: CelestiaOPMLPlan.self) {
                if !resp.content.rootTitle.isEmpty { rootTitle = resp.content.rootTitle }
                branches = resp.content.branches.map { ($0.title, $0.children) }
            }
        }
        #endif

        if branches.isEmpty {
            if !sourceText.isEmpty {
                let secs = splitTextIntoSlideSections(sourceText, desiredCount: 5)
                branches = secs.map { ($0.title, $0.bullets) }
            } else {
                branches = [
                    (String(localized: "Core Concepts"), [String(localized: "Definitions"), String(localized: "Key Principles"), String(localized: "Mental Models")]),
                    (String(localized: "Architecture"), [String(localized: "Components"), String(localized: "Data Flow"), String(localized: "Trade-offs")]),
                    (String(localized: "Applications"), [String(localized: "Primary Use Cases"), String(localized: "Real-World Examples"), String(localized: "Edge Cases")]),
                    (String(localized: "Execution Plan"), [String(localized: "Quick Wins"), String(localized: "Milestones"), String(localized: "Success Metrics")])
                ]
            }
        }

        let rfcDate = DateFormatter.rfc822.string(from: Date())
        var bodyXML = ["    <outline text=\"\(xmlEscape(rootTitle))\">"]
        for br in branches {
            bodyXML.append("      <outline text=\"\(xmlEscape(br.title))\">")
            for child in br.children where !child.trimmingCharacters(in: .whitespaces).isEmpty {
                bodyXML.append("        <outline text=\"\(xmlEscape(child))\"/>")
            }
            bodyXML.append("      </outline>")
        }
        bodyXML.append("    </outline>")

        let opmlXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <opml version="2.0">
          <head>
            <title>\(xmlEscape(rootTitle))</title>
            <dateCreated>\(xmlEscape(rfcDate))</dateCreated>
          </head>
          <body>
        \(bodyXML.joined(separator: "\n"))
          </body>
        </opml>
        """
        let outURL = uniqueURL(in: dir, filename: "\(safeStem(from: rootTitle, fallback: "mindmap")).opml")
        try opmlXML.write(to: outURL, atomically: true, encoding: .utf8)
        guard let parsed = StudioParsedOPMLMap.inspect(url: outURL) else {
            throw StudioCelestiaEngineError.opmlBuildFailed
        }
        return (
            makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
            parsed,
            String(localized: "Built OPML 2.0 mind map “\(parsed.title)” with \(branches.count) branches and \(parsed.totalNodeCount) nodes (compatible with MindNode & XMind).")
        )
    }

    // MARK: 4. Academic BibTeX / RIS Citation Studio (.bib / .ris)

    static func extractOrConvertBibliography(
        _ files: [IntentFile],
        targetFormat: String = "bib",
        citationStyle: String = "apa",
        promptTopic: String? = nil
    ) async throws -> (output: StudioOutputFile, bibliography: StudioParsedBibliography, summaryText: String) {
        let fmt = targetFormat.lowercased()
        let dir = try studioOutputDirectory()
        var collected: [StudioParsedBibliography.Entry] = []

        for file in files {
            let ext = URL(filePath: file.filename).pathExtension.lowercased()
            let mat = try materialize(file, fallbackExtension: ext.isEmpty ? "txt" : ext)
            defer { if mat.ownsTemp { try? FileManager.default.removeItem(at: mat.url) } }

            if ext == "bib" || ext == "bibtex" || ext == "ris",
               let parsed = StudioParsedBibliography.inspect(url: mat.url) {
                collected.append(contentsOf: parsed.entries)
                continue
            }

            var paperText = ""
            var pdfMetaTitle = ""
            var pdfMetaAuthor = ""
            var pdfMetaYear = ""
            if ext == "pdf", let doc = PDFDocument(url: mat.url) {
                if let attrs = doc.documentAttributes {
                    pdfMetaTitle = (attrs[PDFDocumentAttribute.titleAttribute] as? String) ?? ""
                    pdfMetaAuthor = (attrs[PDFDocumentAttribute.authorAttribute] as? String) ?? ""
                    if let d = attrs[PDFDocumentAttribute.creationDateAttribute] as? Date {
                        pdfMetaYear = String(Calendar.current.component(.year, from: d))
                    }
                }
                paperText = (0..<min(2, doc.pageCount)).compactMap { doc.page(at: $0)?.string }.joined(separator: "\n")
            } else if ["png", "jpg", "jpeg", "heic", "webp"].contains(ext) {
                paperText = recognizeTextSync(url: mat.url) ?? ""
            } else if let raw = try? String(contentsOf: mat.url, encoding: .utf8) {
                if raw.contains("@article{") || raw.contains("@inproceedings{") || raw.contains("@book{") {
                    collected.append(contentsOf: StudioParsedBibliography.parseBibTeX(raw))
                    continue
                }
                if raw.contains("TY  -") && raw.contains("ER  -") {
                    collected.append(contentsOf: StudioParsedBibliography.parseRIS(raw))
                    continue
                }
                paperText = raw
            }

            let doi = firstRegexGroup(in: paperText, pattern: #"(10\.\d{4,9}/[-._;()/:A-Za-z0-9]+)"#) ?? ""
            let arxiv = firstRegexGroup(in: paperText, pattern: #"arXiv:(\d{4}\.\d{4,5}(?:v\d+)?)"#) ?? ""
            let yearMatch = firstRegexGroup(in: paperText, pattern: #"\b((?:19|20)\d{2})\b"#) ?? pdfMetaYear
            let fallbackTitle = pdfMetaTitle.nilIfEmpty
                ?? paperText.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.first(where: { $0.count >= 12 && $0.count <= 160 })
                ?? URL(filePath: file.filename).deletingPathExtension().lastPathComponent

            var entry: StudioParsedBibliography.Entry? = nil
            #if canImport(FoundationModels)
            if case .available = SystemLanguageModel.default.availability, !paperText.isEmpty {
                let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(instructions: "Extract accurate academic bibliographic metadata from the provided paper excerpt. Return empty string for fields not present.")
                if let resp = try? await session.respond(to: String(paperText.prefix(2200)), generating: CelestiaCitationPlan.self) {
                    let c = resp.content
                    let safeKey = c.citeKey.filter(\.isLetter) + (c.year.filter(\.isNumber).isEmpty ? yearMatch : c.year.filter(\.isNumber))
                    entry = StudioParsedBibliography.Entry(
                        id: "ai-\(collected.count)",
                        citeKey: safeKey.isEmpty ? "ref\(collected.count + 1)" : safeKey.lowercased(),
                        entryType: ["article", "inproceedings", "book", "misc"].contains(c.entryType.lowercased()) ? c.entryType.lowercased() : "article",
                        title: c.title.nilIfEmpty ?? fallbackTitle,
                        authors: c.authors.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty },
                        year: c.year.filter(\.isNumber).nilIfEmpty ?? yearMatch,
                        venue: c.venue.nilIfEmpty ?? (arxiv.isEmpty ? "" : "arXiv preprint arXiv:\(arxiv)"),
                        volume: "",
                        pages: "",
                        doi: c.doi.nilIfEmpty ?? doi,
                        url: arxiv.isEmpty ? "" : "https://arxiv.org/abs/\(arxiv)"
                    )
                }
            }
            #endif

            if entry == nil {
                let authors = pdfMetaAuthor.split(whereSeparator: { $0 == ";" || $0 == "," }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                let keyStem = (authors.first ?? fallbackTitle).components(separatedBy: CharacterSet.alphanumerics.inverted).first(where: { !$0.isEmpty })?.lowercased() ?? "paper"
                entry = StudioParsedBibliography.Entry(
                    id: "det-\(collected.count)",
                    citeKey: "\(keyStem)\(yearMatch.isEmpty ? "\(collected.count + 1)" : yearMatch)",
                    entryType: arxiv.isEmpty ? "article" : "misc",
                    title: fallbackTitle,
                    authors: authors.isEmpty ? ["Author Unknown"] : authors,
                    year: yearMatch.isEmpty ? "2026" : yearMatch,
                    venue: arxiv.isEmpty ? "" : "arXiv preprint arXiv:\(arxiv)",
                    volume: "",
                    pages: "",
                    doi: doi,
                    url: arxiv.isEmpty ? "" : "https://arxiv.org/abs/\(arxiv)"
                )
            }
            if let entry { collected.append(entry) }
        }

        if collected.isEmpty, let topic = promptTopic?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty {
            let doi = firstRegexGroup(in: topic, pattern: #"(10\.\d{4,9}/[-._;()/:A-Za-z0-9]+)"#) ?? ""
            let yr = firstRegexGroup(in: topic, pattern: #"\b((?:19|20)\d{2})\b"#) ?? "2026"
            collected.append(StudioParsedBibliography.Entry(
                id: "prompt-0", citeKey: "reference\(yr)", entryType: "article",
                title: topic, authors: ["Author Name"], year: yr, venue: "", volume: "", pages: "", doi: doi, url: ""
            ))
        }

        guard !collected.isEmpty else { throw StudioCelestiaEngineError.bibliographyEmpty }

        // Deduplicate by normalized title or DOI
        var seen = Set<String>()
        let unique = collected.filter { e in
            let k = e.doi.isEmpty ? e.title.lowercased().filter(\.isLetter) : e.doi.lowercased()
            return seen.insert(k.isEmpty ? e.id : k).inserted
        }

        let bib = StudioParsedBibliography(format: fmt == "ris" ? "RIS" : "BibTeX", entries: unique)
        let stem = safeStem(from: files.first?.filename ?? "references", fallback: "references")

        if fmt == "ris" {
            let ris = unique.map { e -> String in
                var ls = ["TY  - \(e.entryType == "inproceedings" ? "CONF" : (e.entryType == "book" ? "BOOK" : "JOUR"))"]
                ls.append("TI  - \(e.title)")
                for a in e.authors { ls.append("AU  - \(a)") }
                if !e.year.isEmpty { ls.append("PY  - \(e.year)") }
                if !e.venue.isEmpty { ls.append("JO  - \(e.venue)") }
                if !e.volume.isEmpty { ls.append("VL  - \(e.volume)") }
                if !e.doi.isEmpty { ls.append("DO  - \(e.doi)") }
                if !e.url.isEmpty { ls.append("UR  - \(e.url)") }
                ls.append("ER  - ")
                return ls.joined(separator: "\n")
            }.joined(separator: "\n\n")
            let url = uniqueURL(in: dir, filename: "\(stem).ris")
            try ris.write(to: url, atomically: true, encoding: .utf8)
            return (makeOutputFile(url: url, filename: url.lastPathComponent), bib, String(localized: "Exported \(unique.count) deduplicated references in RIS (.ris) format."))
        } else if fmt == "md" || fmt == "markdown" || fmt == "txt" {
            let style = StudioCitationStyle.allCases.first { $0.rawValue.lowercased() == citationStyle.lowercased() } ?? .apa
            var lines = ["# References (\(style.rawValue))", ""]
            for (i, e) in unique.enumerated() {
                lines.append("- \(e.formatted(style: style, index: i + 1))")
            }
            let url = uniqueURL(in: dir, filename: "\(stem)-\(style.rawValue.lowercased()).md")
            try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
            return (makeOutputFile(url: url, filename: url.lastPathComponent), bib, String(localized: "Formatted \(unique.count) references in \(style.rawValue) citation style."))
        } else if fmt == "csv" {
            var rows = ["CiteKey,Type,Year,Authors,Title,Venue,DOI,URL"]
            for e in unique {
                rows.append([e.citeKey, e.entryType, e.year, e.authors.joined(separator: "; "), e.title, e.venue, e.doi, e.url].map(csvEscape).joined(separator: ","))
            }
            let url = uniqueURL(in: dir, filename: "\(stem).csv")
            try rows.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
            return (makeOutputFile(url: url, filename: url.lastPathComponent), bib, String(localized: "Exported \(unique.count) bibliographic records to CSV literature table."))
        } else {
            let bibText = unique.map { $0.formatted(style: .bibtex) }.joined(separator: "\n\n")
            let url = uniqueURL(in: dir, filename: "\(stem).bib")
            try bibText.write(to: url, atomically: true, encoding: .utf8)
            return (makeOutputFile(url: url, filename: url.lastPathComponent), bib, String(localized: "Built clean BibTeX library (.bib) with \(unique.count) references. Switch between APA, MLA, IEEE & Chicago inline."))
        }
    }

    // MARK: 5. HTTP Archive Network Trace Forensic Lab (.har)

    static func auditOrSanitizeHARTrace(
        _ file: IntentFile,
        mode: String = "inspect"
    ) async throws -> (output: StudioOutputFile, trace: StudioParsedHARTrace, redactedCount: Int, summaryText: String) {
        let mat = try materialize(file, fallbackExtension: "har")
        defer { if mat.ownsTemp { try? FileManager.default.removeItem(at: mat.url) } }
        guard let rawData = try? Data(contentsOf: mat.url),
              var root = try? JSONSerialization.jsonObject(with: rawData) as? [String: Any],
              let parsed = StudioParsedHARTrace.inspect(url: mat.url) else {
            throw StudioCelestiaEngineError.harParseFailed
        }

        let dir = try studioOutputDirectory()
        let stem = safeStem(from: file.filename, fallback: "trace")
        let lowerMode = mode.lowercased()

        if lowerMode == "sanitize" || lowerMode == "redact" || lowerMode == "clean" {
            var redacted = 0
            if var log = root["log"] as? [String: Any],
               var entries = log["entries"] as? [[String: Any]] {
                for i in 0..<entries.count {
                    if var req = entries[i]["request"] as? [String: Any] {
                        if let u = req["url"] as? String {
                            let scrubbed = scrubSensitiveURL(u, count: &redacted)
                            req["url"] = scrubbed
                        }
                        if var headers = req["headers"] as? [[String: Any]] {
                            for h in 0..<headers.count {
                                let name = (headers[h]["name"] as? String ?? "").lowercased()
                                let val = headers[h]["value"] as? String ?? ""
                                if StudioParsedHARTrace.sensitiveHeaderNames.contains(name) && !val.isEmpty {
                                    headers[h]["value"] = "[REDACTED]"
                                    redacted += 1
                                }
                            }
                            req["headers"] = headers
                        }
                        if let cookies = req["cookies"] as? [[String: Any]], !cookies.isEmpty {
                            redacted += cookies.count
                            req["cookies"] = []
                        }
                        entries[i]["request"] = req
                    }
                    if var res = entries[i]["response"] as? [String: Any] {
                        if var headers = res["headers"] as? [[String: Any]] {
                            for h in 0..<headers.count {
                                let name = (headers[h]["name"] as? String ?? "").lowercased()
                                let val = headers[h]["value"] as? String ?? ""
                                if StudioParsedHARTrace.sensitiveHeaderNames.contains(name) && !val.isEmpty {
                                    headers[h]["value"] = "[REDACTED]"
                                    redacted += 1
                                }
                            }
                            res["headers"] = headers
                        }
                        if let cookies = res["cookies"] as? [[String: Any]], !cookies.isEmpty {
                            redacted += cookies.count
                            res["cookies"] = []
                        }
                        entries[i]["response"] = res
                    }
                }
                log["entries"] = entries
                root["log"] = log
            }
            let outData = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted])
            let outURL = uniqueURL(in: dir, filename: "\(stem)-sanitized.har")
            try outData.write(to: outURL, options: .atomic)
            let cleanedTrace = StudioParsedHARTrace.inspect(url: outURL) ?? parsed
            return (
                makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
                cleanedTrace,
                redacted,
                String(localized: "Sanitized HAR network trace offline — redacted \(redacted) sensitive cookies, tokens, and auth headers.")
            )
        } else if lowerMode == "curl" || lowerMode == "sh" {
            let script = ["#!/usr/bin/env bash", "# Exported safely by MyConverter Studio (auth headers omitted)", ""]
                + parsed.entries.prefix(50).map { "# [\($0.status)] \(Int($0.durationMs)) ms\n\($0.curlCommand)\n" }
            let outURL = uniqueURL(in: dir, filename: "\(stem)-replay.sh")
            try script.joined(separator: "\n").write(to: outURL, atomically: true, encoding: .utf8)
            return (makeOutputFile(url: outURL, filename: outURL.lastPathComponent), parsed, 0, String(localized: "Exported \(min(50, parsed.entries.count)) cURL commands from HAR trace."))
        } else if lowerMode == "csv" {
            var rows = ["Method,Status,Host,Path,Category,DurationMs,WaitTTFBMs,TransferBytes,Sensitive"]
            for e in parsed.entries {
                rows.append([e.method, "\(e.status)", e.host, e.path, e.category, String(format: "%.1f", e.durationMs), String(format: "%.1f", e.waitMs), "\(e.transferBytes)", e.hasSensitiveData ? "YES" : "NO"].map(csvEscape).joined(separator: ","))
            }
            let outURL = uniqueURL(in: dir, filename: "\(stem)-timings.csv")
            try rows.joined(separator: "\n").write(to: outURL, atomically: true, encoding: .utf8)
            return (makeOutputFile(url: outURL, filename: outURL.lastPathComponent), parsed, 0, String(localized: "Exported \(parsed.entries.count) HAR waterfall timings to CSV."))
        } else if lowerMode == "md" || lowerMode == "report" {
            let sortedDur = parsed.entries.map(\.durationMs).sorted()
            let p95 = sortedDur.isEmpty ? 0 : sortedDur[min(sortedDur.count - 1, Int(Double(sortedDur.count) * 0.95))]
            let totalSize = ByteCountFormatter.string(fromByteCount: parsed.totalTransferBytes, countStyle: .file)
            var md = [
                "# HAR Network Audit — \(parsed.pageTitle)",
                "",
                "- **Requests:** \(parsed.entries.count)",
                "- **Total Transfer:** \(totalSize)",
                "- **Total Span:** \(String(format: "%.0f ms", parsed.totalSpanMs))",
                "- **P95 Latency:** \(String(format: "%.0f ms", p95))",
                "- **Errors (4xx/5xx):** \(parsed.errorCount)",
                "- **Slow (≥500 ms):** \(parsed.slowCount)",
                "- **Exposed Auth/Cookies:** \(parsed.sensitiveFindingCount)",
                "",
                "## Slowest Requests",
                "| Method | Status | Duration | Size | URL |",
                "| --- | --- | ---: | ---: | --- |"
            ]
            for e in parsed.entries.sorted(by: { $0.durationMs > $1.durationMs }).prefix(12) {
                md.append("| \(e.method) | \(e.status) | \(Int(e.durationMs)) ms | \(ByteCountFormatter.string(fromByteCount: e.transferBytes, countStyle: .file)) | `\(e.host)\(e.path.prefix(48))` |")
            }
            let outURL = uniqueURL(in: dir, filename: "\(stem)-audit.md")
            try md.joined(separator: "\n").write(to: outURL, atomically: true, encoding: .utf8)
            return (makeOutputFile(url: outURL, filename: outURL.lastPathComponent), parsed, 0, String(localized: "Generated forensic HAR audit report (\(parsed.entries.count) requests, \(parsed.errorCount) errors, \(parsed.sensitiveFindingCount) sensitive findings)."))
        } else {
            let outURL = uniqueURL(in: dir, filename: "\(stem).har")
            try FileManager.default.copyItem(at: mat.url, to: outURL)
            return (
                makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
                parsed,
                0,
                String(localized: "Audited \(parsed.entries.count) HTTP requests (\(parsed.errorCount) errors, \(parsed.slowCount) slow, \(parsed.sensitiveFindingCount) sensitive headers/tokens).")
            )
        }
    }

    private static func scrubSensitiveURL(_ urlStr: String, count: inout Int) -> String {
        guard let rx = try? NSRegularExpression(pattern: #"(?i)((?:token|api_key|apikey|secret|password|access_token|session|key)=)([^&]+)"#) else { return urlStr }
        let ns = urlStr as NSString
        let matches = rx.matches(in: urlStr, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return urlStr }
        var out = urlStr
        for m in matches.reversed() {
            count += 1
            let prefix = ns.substring(with: m.range(at: 1))
            out = (out as NSString).replacingCharacters(in: m.range, with: "\(prefix)[REDACTED]")
        }
        return out
    }

    // MARK: 6. ICC Color Profile & CIE 1931 Gamut Lab (.icc / .icm)

    static func inspectOrConvertICCProfile(
        _ files: [IntentFile],
        mode: String = "extract",
        targetProfileName: String = "displayP3"
    ) throws -> (output: StudioOutputFile, profile: StudioParsedICCProfile, summaryText: String) {
        let dir = try studioOutputDirectory()
        let lowerMode = mode.lowercased()

        // Generate/select Apple standard CGColorSpace
        func systemColorSpace(named key: String) -> (cs: CGColorSpace, slug: String) {
            let k = key.lowercased().replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "-", with: "")
            if k.contains("srgb") && k.contains("linear") {
                return (CGColorSpace(name: CGColorSpace.linearSRGB) ?? CGColorSpaceCreateDeviceRGB(), "linear-srgb")
            } else if k.contains("srgb") {
                return (CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(), "srgb")
            } else if k.contains("adobe") {
                return (CGColorSpace(name: CGColorSpace.adobeRGB1998) ?? CGColorSpaceCreateDeviceRGB(), "adobe-rgb-1998")
            } else if k.contains("romm") || k.contains("prophoto") {
                return (CGColorSpace(name: CGColorSpace.rommrgb) ?? CGColorSpaceCreateDeviceRGB(), "prophoto-romm-rgb")
            } else if k.contains("2020") || k.contains("bt2020") || k.contains("rec2020") {
                return (CGColorSpace(name: CGColorSpace.itur_2020) ?? CGColorSpaceCreateDeviceRGB(), "rec-2020")
            } else if k.contains("aces") {
                return (CGColorSpace(name: CGColorSpace.acescgLinear) ?? CGColorSpaceCreateDeviceRGB(), "acescg")
            } else if k.contains("cmyk") {
                return (CGColorSpace(name: CGColorSpace.genericCMYK) ?? CGColorSpaceCreateDeviceCMYK(), "generic-cmyk")
            } else {
                return (CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB(), "display-p3")
            }
        }

        // Convert an attached image to a target color space (either attached .icc or system profile)
        if lowerMode == "convert",
           let imgFile = files.first(where: { !["icc", "icm"].contains(URL(filePath: $0.filename).pathExtension.lowercased()) }) {
            let mat = try materialize(imgFile, fallbackExtension: "png")
            defer { if mat.ownsTemp { try? FileManager.default.removeItem(at: mat.url) } }
            guard let src = CGImageSourceCreateWithURL(mat.url as CFURL, nil),
                  let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
                throw StudioCelestiaEngineError.iccConvertFailed
            }

            let targetCS: CGColorSpace
            let slug: String
            if let iccFile = files.first(where: { ["icc", "icm"].contains(URL(filePath: $0.filename).pathExtension.lowercased()) }),
               let customCS = CGColorSpace(iccData: iccFile.data as CFData) {
                targetCS = customCS
                slug = safeStem(from: iccFile.filename, fallback: "custom-icc")
            } else {
                let picked = systemColorSpace(named: targetProfileName)
                targetCS = picked.cs
                slug = picked.slug
            }

            let isCMYK = targetCS.model == .cmyk
            let isGray = targetCS.model == .monochrome
            let bitmapInfo: UInt32 = isCMYK || isGray
                ? CGImageAlphaInfo.none.rawValue
                : CGImageAlphaInfo.premultipliedLast.rawValue
            let components = isCMYK ? 4 : (isGray ? 1 : 4)
            guard let convCtx = CGContext(
                data: nil,
                width: cg.width,
                height: cg.height,
                bitsPerComponent: 8,
                bytesPerRow: cg.width * components,
                space: targetCS,
                bitmapInfo: bitmapInfo
            ) else {
                throw StudioCelestiaEngineError.iccConvertFailed
            }
            convCtx.interpolationQuality = .high
            convCtx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
            guard let converted = convCtx.makeImage() else {
                throw StudioCelestiaEngineError.iccConvertFailed
            }
            let stem = safeStem(from: imgFile.filename, fallback: "image")
            let outExt = isCMYK ? "tiff" : "png"
            let outUT = isCMYK ? UTType.tiff.identifier : UTType.png.identifier
            let outURL = uniqueURL(in: dir, filename: "\(stem)-\(slug).\(outExt)")
            guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, outUT as CFString, 1, nil) else {
                throw StudioCelestiaEngineError.iccConvertFailed
            }
            CGImageDestinationAddImage(dest, converted, nil)
            guard CGImageDestinationFinalize(dest) else { throw StudioCelestiaEngineError.iccConvertFailed }

            let iccData = (targetCS.copyICCData() as Data?) ?? Data()
            let parsed = StudioParsedICCProfile.inspect(data: iccData, fallbackName: slug.uppercased())
                ?? StudioParsedICCProfile(name: slug.uppercased(), copyright: "", version: "ICC 4.0", colorSpace: "RGB", pcs: "XYZ", deviceClass: "Display", renderingIntent: "Relative Colorimetric", fileSizeBytes: iccData.count, redXY: nil, greenXY: nil, blueXY: nil, whitePointXY: nil, sRGBCoveragePercent: nil, displayP3CoveragePercent: nil, estimatedGamma: nil, redCurve: [], greenCurve: [], blueCurve: [], tagSignatures: [])
            return (makeOutputFile(url: outURL, filename: outURL.lastPathComponent), parsed, String(localized: "Converted image color space to \(parsed.name) with embedded ICC profile."))
        }

        // Direct .icc/.icm inspection
        if let iccFile = files.first(where: { ["icc", "icm"].contains(URL(filePath: $0.filename).pathExtension.lowercased()) }) {
            let mat = try materialize(iccFile, fallbackExtension: "icc")
            defer { if mat.ownsTemp { try? FileManager.default.removeItem(at: mat.url) } }
            guard let parsed = StudioParsedICCProfile.inspect(url: mat.url) else {
                throw StudioCelestiaEngineError.iccProfileNotFound
            }
            let outURL = uniqueURL(in: dir, filename: "\(safeStem(from: iccFile.filename, fallback: "profile")).icc")
            try FileManager.default.copyItem(at: mat.url, to: outURL)
            let p3Str = parsed.displayP3CoveragePercent.map { String(format: "%.0f%% P3", $0) } ?? parsed.colorSpace
            return (makeOutputFile(url: outURL, filename: outURL.lastPathComponent), parsed, String(localized: "Inspected ICC profile “\(parsed.name)” (\(parsed.version) · \(p3Str))."))
        }

        // Extract embedded ICC profile from attached image
        if let imgFile = files.first {
            let mat = try materialize(imgFile, fallbackExtension: "jpg")
            defer { if mat.ownsTemp { try? FileManager.default.removeItem(at: mat.url) } }
            guard let src = CGImageSourceCreateWithURL(mat.url as CFURL, nil),
                  let cg = CGImageSourceCreateImageAtIndex(src, 0, nil),
                  let cs = cg.colorSpace,
                  let iccData = cs.copyICCData() as Data?,
                  let parsed = StudioParsedICCProfile.inspect(data: iccData, fallbackName: safeStem(from: imgFile.filename, fallback: "Embedded Profile")) else {
                throw StudioCelestiaEngineError.iccProfileNotFound
            }
            let outURL = uniqueURL(in: dir, filename: "\(safeStem(from: imgFile.filename, fallback: "embedded"))-profile.icc")
            try iccData.write(to: outURL, options: .atomic)
            let sStr = parsed.sRGBCoveragePercent.map { String(format: "%.0f%% sRGB", $0) } ?? parsed.colorSpace
            let pStr = parsed.displayP3CoveragePercent.map { String(format: " · %.0f%% P3", $0) } ?? ""
            return (makeOutputFile(url: outURL, filename: outURL.lastPathComponent), parsed, String(localized: "Extracted embedded ICC profile “\(parsed.name)” (\(sStr)\(pStr))."))
        }

        // Generate standard Apple system profile (.icc)
        let picked = systemColorSpace(named: targetProfileName)
        guard let iccData = picked.cs.copyICCData() as Data?,
              let parsed = StudioParsedICCProfile.inspect(data: iccData, fallbackName: picked.slug) else {
            throw StudioCelestiaEngineError.iccProfileNotFound
        }
        let outURL = uniqueURL(in: dir, filename: "\(picked.slug).icc")
        try iccData.write(to: outURL, options: .atomic)
        return (makeOutputFile(url: outURL, filename: outURL.lastPathComponent), parsed, String(localized: "Generated Apple ColorSync reference ICC profile “\(parsed.name)” (\(parsed.version))."))
    }

    // MARK: 7. Offline LaTeX Scientific & Math Paper Studio (.tex)

    static func generateOrConvertLaTeX(
        _ files: [IntentFile],
        targetFormat: String = "tex",
        titleHint: String? = nil,
        promptTopic: String? = nil
    ) async throws -> (output: StudioOutputFile, doc: StudioParsedLaTeXDoc, summaryText: String) {
        let fmt = targetFormat.lowercased()
        let dir = try studioOutputDirectory()

        if let texFile = files.first(where: { $0.filename.lowercased().hasSuffix(".tex") }) {
            let mat = try materialize(texFile, fallbackExtension: "tex")
            defer { if mat.ownsTemp { try? FileManager.default.removeItem(at: mat.url) } }
            guard let parsed = StudioParsedLaTeXDoc.inspect(url: mat.url) else {
                throw StudioCelestiaEngineError.latexBuildFailed
            }
            let stem = safeStem(from: titleHint ?? parsed.title, fallback: "paper")
            if fmt == "pdf" {
                let outURL = uniqueURL(in: dir, filename: "\(stem).pdf")
                try renderLaTeXToPDF(parsed, to: outURL)
                return (makeOutputFile(url: outURL, filename: outURL.lastPathComponent), parsed, String(localized: "Typeset LaTeX document “\(parsed.title)” to offline PDF (\(parsed.equations.count) equations)."))
            } else if fmt == "md" || fmt == "markdown" {
                var md = ["# \(parsed.title)", ""]
                if !parsed.author.isEmpty { md.append("*\(parsed.author)*\n") }
                if !parsed.abstractText.isEmpty { md.append("> **Abstract:** \(parsed.abstractText)\n") }
                for b in parsed.blocks {
                    switch b.kind {
                    case .section(let n, let t): md.append("## \(n). \(t)\n")
                    case .subsection(let n, let t): md.append("### \(n) \(t)\n")
                    case .paragraph(let p): md.append("\(p)\n")
                    case .equation(let raw, _): md.append("$$\n\(raw)\n$$\n")
                    case .callout(let k, let body): md.append("> **\(k).** \(body)\n")
                    case .itemize(let items): md.append(items.map { "- \($0)" }.joined(separator: "\n") + "\n")
                    case .table(let rows):
                        if let header = rows.first {
                            md.append("| " + header.joined(separator: " | ") + " |")
                            md.append("| " + header.map { _ in "---" }.joined(separator: " | ") + " |")
                            for r in rows.dropFirst() { md.append("| " + r.joined(separator: " | ") + " |") }
                            md.append("")
                        }
                    }
                }
                let outURL = uniqueURL(in: dir, filename: "\(stem).md")
                try md.joined(separator: "\n").write(to: outURL, atomically: true, encoding: .utf8)
                return (makeOutputFile(url: outURL, filename: outURL.lastPathComponent), parsed, String(localized: "Converted LaTeX (.tex) document to Markdown with math blocks."))
            } else {
                let outURL = uniqueURL(in: dir, filename: "\(stem).tex")
                try FileManager.default.copyItem(at: mat.url, to: outURL)
                return (makeOutputFile(url: outURL, filename: outURL.lastPathComponent), parsed, String(localized: "Loaded LaTeX document “\(parsed.title)” (\(parsed.equations.count) equations, \(parsed.blocks.count) blocks)."))
            }
        }

        let sourceText = extractCombinedText(from: files, limit: 3600)
        let topic = promptTopic?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        let docTitle = titleHint?.nilIfEmpty
            ?? topic.map { String($0.prefix(60)) }
            ?? files.first.map { URL(filePath: $0.filename).deletingPathExtension().lastPathComponent }
            ?? String(localized: "Mathematical Notes")

        var texRaw = ""
        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability, (!sourceText.isEmpty || topic != nil) {
            let langName = activeLocalizedLanguageName()
            let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(instructions: """
            Output ONLY clean, compile-ready LaTeX (.tex) starting with \\documentclass{article} and including \\usepackage{amsmath,amssymb}, \\title{}, \\author{}, \\begin{document}, \\maketitle, \\begin{abstract}, 2-3 \\section{}, and authentic \\begin{equation} formulas. No markdown code fences. Write prose in \(langName).
            """)
            let prompt = sourceText.isEmpty
                ? "Write a concise academic LaTeX note with key equations on: \(topic ?? docTitle)"
                : "Convert these notes / OCR text into a clean academic LaTeX document titled '\(docTitle)':\n\(String(sourceText.prefix(2000)))"
            if let resp = try? await session.respond(to: prompt), resp.content.contains("\\begin{document}") {
                texRaw = resp.content
                    .replacingOccurrences(of: "```latex", with: "")
                    .replacingOccurrences(of: "```tex", with: "")
                    .replacingOccurrences(of: "```", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        #endif

        if texRaw.isEmpty {
            let bodySection: String
            if !sourceText.isEmpty {
                let paras = sourceText.components(separatedBy: "\n\n").filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                bodySection = paras.prefix(8).enumerated().map { idx, p in
                    let clean = p.trimmingCharacters(in: .whitespacesAndNewlines)
                    if clean.hasPrefix("#") {
                        return "\\section{\(clean.drop(while: { $0 == "#" || $0 == " " }))}"
                    }
                    return idx == 0 ? "\\section{Overview}\n\(clean)" : clean
                }.joined(separator: "\n\n")
            } else {
                bodySection = """
                \\section{Definition}
                The continuous Fourier transform maps an integrable function $f \\in L^{1}(\\mathbb{R})$ to its frequency-domain spectrum $\\hat{f}(\\omega)$:
                \\begin{equation}
                \\hat{f}(\\omega) = \\int_{-\\infty}^{\\infty} f(t)\\,e^{-i\\omega t}\\,dt
                \\end{equation}

                \\section{Fundamental Properties}
                \\begin{theorem}
                By Parseval's identity, total signal energy is conserved across time and frequency domains:
                \\end{theorem}
                \\begin{equation}
                \\int_{-\\infty}^{\\infty} |f(t)|^{2}\\,dt = \\frac{1}{2\\pi} \\int_{-\\infty}^{\\infty} |\\hat{f}(\\omega)|^{2}\\,d\\omega
                \\end{equation}
                """
            }
            texRaw = """
            \\documentclass[11pt]{article}
            \\usepackage{amsmath,amssymb}
            \\title{\(docTitle)}
            \\author{MyConverter Studio}
            \\date{\\today}

            \\begin{document}
            \\maketitle

            \\begin{abstract}
            Structured scientific notes compiled on-device for \(docTitle).
            \\end{abstract}

            \(bodySection)

            \\end{document}
            """
        }

        let parsed = StudioParsedLaTeXDoc.parse(text: texRaw, fallbackTitle: docTitle)
        let outURL = uniqueURL(in: dir, filename: "\(safeStem(from: docTitle, fallback: "document")).tex")
        try texRaw.write(to: outURL, atomically: true, encoding: .utf8)
        return (
            makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
            parsed,
            String(localized: "Compiled LaTeX document “\(parsed.title)” (.tex) with \(parsed.equations.count) equations.")
        )
    }

    private static func renderLaTeXToPDF(_ doc: StudioParsedLaTeXDoc, to url: URL) throws {
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else {
            throw StudioCelestiaEngineError.latexBuildFailed
        }
        let ink = CGColor(red: 0.08, green: 0.09, blue: 0.13, alpha: 1)
        let accent = CGColor(red: 0.24, green: 0.34, blue: 0.78, alpha: 1)
        let muted = CGColor(red: 0.40, green: 0.43, blue: 0.50, alpha: 1)

        func newPage() -> CGFloat {
            ctx.beginPDFPage(nil)
            ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            ctx.fill(box)
            return 734
        }

        var y = newPage()
        drawTextBlock(doc.title, in: CGRect(x: 60, y: y - 34, width: 492, height: 38), ctx: ctx, size: 20, bold: true, color: ink)
        y -= 42
        let meta = [doc.author, doc.date].filter { !$0.isEmpty }.joined(separator: "  ·  ")
        if !meta.isEmpty {
            drawTextBlock(meta, in: CGRect(x: 60, y: y - 16, width: 492, height: 18), ctx: ctx, size: 10, bold: false, color: muted)
            y -= 24
        }
        if !doc.abstractText.isEmpty {
            let h: CGFloat = max(36, CGFloat(doc.abstractText.count / 70 + 1) * 14 + 14)
            ctx.setFillColor(red: 0.95, green: 0.96, blue: 0.99, alpha: 1)
            ctx.fill(CGRect(x: 64, y: y - h, width: 484, height: h))
            drawTextBlock("Abstract — \(doc.abstractText)", in: CGRect(x: 76, y: y - h + 6, width: 460, height: h - 12), ctx: ctx, size: 9.8, bold: false, color: ink)
            y -= h + 18
        }

        for block in doc.blocks {
            if y < 96 { ctx.endPDFPage(); y = newPage() }
            switch block.kind {
            case .section(let n, let t):
                y -= 6
                drawTextBlock("\(n).  \(t)", in: CGRect(x: 60, y: y - 20, width: 492, height: 22), ctx: ctx, size: 14, bold: true, color: ink)
                y -= 28
            case .subsection(let n, let t):
                drawTextBlock("\(n)  \(t)", in: CGRect(x: 60, y: y - 17, width: 492, height: 19), ctx: ctx, size: 11.8, bold: true, color: ink)
                y -= 22
            case .paragraph(let text):
                let h = max(20, CGFloat(text.count / 78 + 1) * 14.5)
                drawTextBlock(text, in: CGRect(x: 60, y: y - h, width: 492, height: h), ctx: ctx, size: 10.5, bold: false, color: ink)
                y -= h + 10
            case .equation(let raw, let num):
                let rendered = StudioParsedLaTeXDoc.renderInlineMathUnicode(raw)
                ctx.setFillColor(red: 0.96, green: 0.97, blue: 1.0, alpha: 1)
                ctx.fill(CGRect(x: 72, y: y - 34, width: 468, height: 34))
                drawTextBlock(rendered, in: CGRect(x: 86, y: y - 27, width: 400, height: 22), ctx: ctx, size: 12, bold: false, color: accent)
                if let num {
                    drawTextBlock("(\(num))", in: CGRect(x: 496, y: y - 25, width: 36, height: 18), ctx: ctx, size: 10, bold: false, color: muted)
                }
                y -= 44
            case .callout(let kind, let body):
                let h = max(28, CGFloat(body.count / 72 + 1) * 14 + 12)
                ctx.setFillColor(accent)
                ctx.fill(CGRect(x: 60, y: y - h, width: 3, height: h))
                drawTextBlock("\(kind). \(body)", in: CGRect(x: 72, y: y - h + 4, width: 476, height: h - 8), ctx: ctx, size: 10.2, bold: false, color: ink)
                y -= h + 10
            case .itemize(let items):
                for item in items {
                    let h = max(16, CGFloat(item.count / 74 + 1) * 14)
                    drawTextBlock("•  \(item)", in: CGRect(x: 74, y: y - h, width: 470, height: h), ctx: ctx, size: 10.2, bold: false, color: ink)
                    y -= h + 4
                }
                y -= 6
            case .table(let rows):
                for (rIdx, row) in rows.prefix(12).enumerated() {
                    let colW = 492.0 / CGFloat(max(1, row.count))
                    for (cIdx, val) in row.enumerated() {
                        drawTextBlock(val, in: CGRect(x: 60 + CGFloat(cIdx) * colW, y: y - 16, width: colW - 6, height: 16), ctx: ctx, size: 9.5, bold: rIdx == 0, color: ink)
                    }
                    y -= 18
                }
                y -= 8
            }
        }
        ctx.endPDFPage()
        ctx.closePDF()
    }

    // MARK: 8. Universal RSS 2.0 / Atom Podcast & Feed Publisher (.rss / .atom)

    static func buildOrParseRSSFeed(
        _ files: [IntentFile],
        targetFormat: String = "rss",
        titleHint: String? = nil,
        authorHint: String? = nil,
        promptTopic: String? = nil
    ) async throws -> (output: StudioOutputFile, feed: StudioParsedRSSFeed, summaryText: String) {
        let fmt = targetFormat.lowercased()
        let dir = try studioOutputDirectory()

        if let feedFile = files.first(where: {
            let ext = URL(filePath: $0.filename).pathExtension.lowercased()
            return ext == "rss" || ext == "atom" || (ext == "xml" && (String(data: $0.data.prefix(600), encoding: .utf8).map { $0.contains("<rss") || $0.contains("<feed") } ?? false))
        }) {
            let mat = try materialize(feedFile, fallbackExtension: "rss")
            defer { if mat.ownsTemp { try? FileManager.default.removeItem(at: mat.url) } }
            guard let parsed = StudioParsedRSSFeed.inspect(url: mat.url) else {
                throw StudioCelestiaEngineError.rssParseFailed
            }
            let stem = safeStem(from: titleHint ?? parsed.title, fallback: "feed")
            if fmt == "md" || fmt == "markdown" {
                var md = ["# \(parsed.title)", ""]
                if !parsed.subtitle.isEmpty { md.append("*\(parsed.subtitle)*\n") }
                for item in parsed.items {
                    let meta = [item.pubDate, item.durationText, item.author].filter { !$0.isEmpty }.joined(separator: " · ")
                    md.append("## \(item.title)")
                    if !meta.isEmpty { md.append("*\(meta)*") }
                    if !item.summary.isEmpty { md.append(item.summary) }
                    if !item.link.isEmpty { md.append("[Open link](\(item.link))") }
                    md.append("")
                }
                let outURL = uniqueURL(in: dir, filename: "\(stem)-digest.md")
                try md.joined(separator: "\n").write(to: outURL, atomically: true, encoding: .utf8)
                return (makeOutputFile(url: outURL, filename: outURL.lastPathComponent), parsed, String(localized: "Exported \(parsed.items.count) feed items to a clean Markdown digest."))
            } else if fmt == "json" {
                let jsonFeed: [String: Any] = [
                    "version": "https://jsonfeed.org/version/1.1",
                    "title": parsed.title,
                    "description": parsed.subtitle,
                    "home_page_url": parsed.link,
                    "items": parsed.items.map { item -> [String: Any] in
                        var d: [String: Any] = ["id": "\(item.id + 1)", "title": item.title, "summary": item.summary]
                        if !item.link.isEmpty { d["url"] = item.link }
                        if !item.pubDate.isEmpty { d["date_published"] = item.pubDate }
                        if let enc = item.enclosureURL { d["attachments"] = [["url": enc, "mime_type": item.enclosureType ?? "audio/mpeg"]] }
                        return d
                    }
                ]
                let data = try JSONSerialization.data(withJSONObject: jsonFeed, options: [.prettyPrinted])
                let outURL = uniqueURL(in: dir, filename: "\(stem).json")
                try data.write(to: outURL, options: .atomic)
                return (makeOutputFile(url: outURL, filename: outURL.lastPathComponent), parsed, String(localized: "Converted feed to JSON Feed 1.1 (\(parsed.items.count) items)."))
            } else if fmt == "opml" {
                let opml = """
                <?xml version="1.0" encoding="UTF-8"?>
                <opml version="2.0">
                  <head><title>\(xmlEscape(parsed.title))</title></head>
                  <body>
                    <outline text="\(xmlEscape(parsed.title))" title="\(xmlEscape(parsed.title))" type="rss" xmlUrl="\(xmlEscape(parsed.link))" htmlUrl="\(xmlEscape(parsed.link))"/>
                  </body>
                </opml>
                """
                let outURL = uniqueURL(in: dir, filename: "\(stem).opml")
                try opml.write(to: outURL, atomically: true, encoding: .utf8)
                return (makeOutputFile(url: outURL, filename: outURL.lastPathComponent), parsed, String(localized: "Exported feed subscription entry to OPML (.opml)."))
            } else {
                let outURL = uniqueURL(in: dir, filename: "\(stem).rss")
                try FileManager.default.copyItem(at: mat.url, to: outURL)
                return (makeOutputFile(url: outURL, filename: outURL.lastPathComponent), parsed, String(localized: "Parsed \(parsed.kind) “\(parsed.title)” (\(parsed.items.count) items)."))
            }
        }

        // Build Apple Podcasts-compliant RSS 2.0 XML from audio/video/markdown files
        let channelTitle = titleHint?.nilIfEmpty
            ?? promptTopic?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty.map { String($0.prefix(56)) }
            ?? String(localized: "Studio Podcast Feed")
        let author = authorHint?.nilIfEmpty ?? "MyConverter Studio"
        let rfcNow = DateFormatter.rfc822.string(from: Date())
        var itemXMLs: [String] = []
        var isPodcast = false

        for (i, file) in files.enumerated() {
            let ext = URL(filePath: file.filename).pathExtension.lowercased()
            let mat = try materialize(file, fallbackExtension: ext.isEmpty ? "m4a" : ext)
            defer { if mat.ownsTemp { try? FileManager.default.removeItem(at: mat.url) } }
            let epTitle = URL(filePath: file.filename).deletingPathExtension().lastPathComponent
                .replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
            let bytes = (try? FileManager.default.attributesOfItem(atPath: mat.url.path)[.size] as? NSNumber)?.int64Value ?? Int64(file.data.count)

            if ["mp3", "m4a", "wav", "aac", "mp4", "mov"].contains(ext) {
                isPodcast = true
                let asset = AVURLAsset(url: mat.url)
                let sec = (try? await asset.load(.duration).seconds) ?? 0
                let durStr = formatHHMMSS(sec.isFinite ? max(0, sec) : 0)
                let mime = ext == "mp3" ? "audio/mpeg" : (ext == "mp4" ? "video/mp4" : "audio/x-m4a")
                let slug = file.filename.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? file.filename
                itemXMLs.append("""
                    <item>
                      <title>\(xmlEscape(epTitle))</title>
                      <guid isPermaLink="false">studio-ep-\(i + 1)-\(UUID().uuidString.prefix(8))</guid>
                      <pubDate>\(xmlEscape(rfcNow))</pubDate>
                      <itunes:author>\(xmlEscape(author))</itunes:author>
                      <itunes:duration>\(durStr)</itunes:duration>
                      <description><![CDATA[Episode \(i + 1): \(epTitle)]]></description>
                      <enclosure url="https://example.com/episodes/\(slug)" length="\(bytes)" type="\(mime)"/>
                    </item>
                """)
            } else if let txt = try? String(contentsOf: mat.url, encoding: .utf8) {
                let firstH = txt.components(separatedBy: .newlines).first(where: { $0.hasPrefix("#") })?.drop(while: { $0 == "#" || $0 == " " })
                let cleanTitle = firstH.map(String.init) ?? epTitle
                let snippet = String(txt.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).prefix(280))
                itemXMLs.append("""
                    <item>
                      <title>\(xmlEscape(cleanTitle))</title>
                      <guid isPermaLink="false">studio-post-\(i + 1)-\(UUID().uuidString.prefix(8))</guid>
                      <pubDate>\(xmlEscape(rfcNow))</pubDate>
                      <author>\(xmlEscape(author))</author>
                      <link>https://example.com/posts/\(safeStem(from: cleanTitle, fallback: "post-\(i + 1)"))</link>
                      <description><![CDATA[\(snippet)]]></description>
                    </item>
                """)
            }
        }

        if itemXMLs.isEmpty {
            isPodcast = true
            itemXMLs.append("""
                <item>
                  <title>Episode 1: Welcome to \(xmlEscape(channelTitle))</title>
                  <guid isPermaLink="false">studio-ep-1</guid>
                  <pubDate>\(xmlEscape(rfcNow))</pubDate>
                  <itunes:author>\(xmlEscape(author))</itunes:author>
                  <itunes:duration>00:12:00</itunes:duration>
                  <description><![CDATA[Pilot episode generated by MyConverter Studio. Replace enclosure URL with your hosting path.]]></description>
                  <enclosure url="https://example.com/episodes/episode-1.m4a" length="11520000" type="audio/x-m4a"/>
                </item>
            """)
        }

        let nsItunes = isPodcast ? " xmlns:itunes=\"http://www.itunes.com/dtds/podcast-1.0.dtd\"" : ""
        let itunesMeta = isPodcast ? """
            <itunes:author>\(xmlEscape(author))</itunes:author>
            <itunes:explicit>false</itunes:explicit>
            <itunes:category text="Technology"/>
        """ : ""
        let rssXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0"\(nsItunes)>
          <channel>
            <title>\(xmlEscape(channelTitle))</title>
            <link>https://example.com</link>
            <language>\(Locale.preferredLanguages.first?.prefix(2) ?? "en")</language>
            <description>\(xmlEscape(promptTopic ?? "Published on-device with MyConverter Studio."))</description>
            <lastBuildDate>\(xmlEscape(rfcNow))</lastBuildDate>
        \(itunesMeta)
        \(itemXMLs.joined(separator: "\n"))
          </channel>
        </rss>
        """
        let outURL = uniqueURL(in: dir, filename: "\(safeStem(from: channelTitle, fallback: "feed")).rss")
        try rssXML.write(to: outURL, atomically: true, encoding: .utf8)
        guard let parsed = StudioParsedRSSFeed.inspect(url: outURL) else {
            throw StudioCelestiaEngineError.rssParseFailed
        }
        return (
            makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
            parsed,
            String(localized: "Published \(parsed.kind) feed “\(parsed.title)” with \(parsed.items.count) \(parsed.isPodcast ? "episodes" : "articles").")
        )
    }

    // MARK: 9. 3D-Printable Watertight Relief & Lithophane Sculptor (.stl)

    static func sculptImageTo3DSTL(
        _ file: IntentFile,
        mode: String = "relief",
        widthMM: Double = 80.0,
        maxDepthMM: Double = 4.2,
        isolateSubject: Bool = false
    ) async throws -> (output: StudioOutputFile, stats: StudioSTLMeshStats, summaryText: String) {
        let mat = try materialize(file, fallbackExtension: "png")
        defer { if mat.ownsTemp { try? FileManager.default.removeItem(at: mat.url) } }
        guard let rawCG = loadOrientedCGImage(from: mat.url, maxDimension: 512) else {
            throw StudioCelestiaEngineError.stlSculptFailed
        }

        let isLithophane = mode.lowercased().contains("litho") || mode.lowercased().contains("invert")
        var workingCI = CIImage(cgImage: rawCG)

        // Optional Vision foreground instance isolation so only the hero subject pops out in 3D relief
        if isolateSubject {
            let handler = VNImageRequestHandler(cgImage: rawCG, options: [:])
            let req = VNGenerateForegroundInstanceMaskRequest()
            if (try? handler.perform([req])) != nil,
               let obs = req.results?.first,
               let maskBuf = try? obs.generateScaledMaskForImage(forInstances: obs.allInstances, from: handler) {
                let maskCI = CIImage(cvPixelBuffer: maskBuf)
                let bgCI = CIImage(color: isLithophane ? .white : .black).cropped(to: workingCI.extent)
                if let blend = CIFilter(name: "CIBlendWithMask") {
                    blend.setValue(workingCI, forKey: kCIInputImageKey)
                    blend.setValue(bgCI, forKey: kCIInputBackgroundImageKey)
                    blend.setValue(maskCI, forKey: kCIInputMaskImageKey)
                    if let out = blend.outputImage { workingCI = out }
                }
            }
        }

        // Gentle Gaussian blur to avoid razor-sharp noisy spikes on 3D printers
        if let blur = CIFilter(name: "CIGaussianBlur") {
            blur.setValue(workingCI.clampedToExtent(), forKey: kCIInputImageKey)
            blur.setValue(1.4, forKey: kCIInputRadiusKey)
            if let blurred = blur.outputImage?.cropped(to: workingCI.extent) {
                workingCI = blurred
            }
        }

        let ciCtx = CIContext(options: [.useSoftwareRenderer: false])
        guard let smoothCG = ciCtx.createCGImage(workingCI, from: workingCI.extent) else {
            throw StudioCelestiaEngineError.stlSculptFailed
        }

        let aspect = max(0.35, min(2.8, Double(smoothCG.height) / Double(max(1, smoothCG.width))))
        let cols = 108
        let rows = max(36, min(140, Int((Double(cols) * aspect).rounded())))
        var gray = [UInt8](repeating: 0, count: cols * rows)
        guard let gCtx = CGContext(
            data: &gray, width: cols, height: rows, bitsPerComponent: 8, bytesPerRow: cols,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            throw StudioCelestiaEngineError.stlSculptFailed
        }
        gCtx.interpolationQuality = .medium
        gCtx.draw(smoothCG, in: CGRect(x: 0, y: 0, width: cols, height: rows))

        let clampedW = max(25.0, min(220.0, widthMM))
        let clampedH = clampedW * aspect
        let baseThick = isLithophane ? 0.8 : 1.4
        let reliefH = max(1.0, min(12.0, maxDepthMM))

        // Build height array (in mm) + estimate volume
        var heights = [Float](repeating: Float(baseThick), count: cols * rows)
        var sumHeight = 0.0
        for r in 0..<rows {
            for c in 0..<cols {
                let rawLum = Double(gray[r * cols + c]) / 255.0
                // Lithophane: darker areas MUST be thicker to block more backlight!
                let norm = isLithophane ? (1.0 - rawLum) : rawLum
                let isBorder = (r == 0 || r == rows - 1 || c == 0 || c == cols - 1)
                let h = isBorder ? (baseThick + (isLithophane ? reliefH * 0.45 : 0.3)) : (baseThick + norm * reliefH)
                heights[r * cols + c] = Float(h)
                sumHeight += h
            }
        }

        let dx = Float(clampedW / Double(cols - 1))
        let dy = Float(clampedH / Double(rows - 1))
        let cx = Float(clampedW * 0.5)
        let cy = Float(clampedH * 0.5)

        let topQuads = (cols - 1) * (rows - 1)
        let sideQuads = 2 * (cols - 1) + 2 * (rows - 1)
        let bottomTris = 2
        let totalTris = topQuads * 2 + sideQuads * 2 + bottomTris

        var stl = Data(capacity: 84 + totalTris * 50)
        var header = Data("MyConverter Studio Binary STL — \(isLithophane ? "Lithophane" : "3D Relief")".utf8)
        if header.count < 80 { header.append(Data(count: 80 - header.count)) }
        stl.append(header.prefix(80))
        var triCountLE = UInt32(totalTris).littleEndian
        withUnsafeBytes(of: &triCountLE) { stl.append(contentsOf: $0) }

        @inline(__always)
        func appendF(_ v: Float) {
            var bits = v.bitPattern.littleEndian
            withUnsafeBytes(of: &bits) { stl.append(contentsOf: $0) }
        }
        @inline(__always)
        func appendTri(_ a: (Float, Float, Float), _ b: (Float, Float, Float), _ c: (Float, Float, Float)) {
            let ux = b.0 - a.0, uy = b.1 - a.1, uz = b.2 - a.2
            let vx = c.0 - a.0, vy = c.1 - a.1, vz = c.2 - a.2
            var nx = uy * vz - uz * vy
            var ny = uz * vx - ux * vz
            var nz = ux * vy - uy * vx
            let len = sqrt(nx * nx + ny * ny + nz * nz)
            if len > 1e-6 { nx /= len; ny /= len; nz /= len }
            appendF(nx); appendF(ny); appendF(nz)
            appendF(a.0); appendF(a.1); appendF(a.2)
            appendF(b.0); appendF(b.1); appendF(b.2)
            appendF(c.0); appendF(c.1); appendF(c.2)
            var attr: UInt16 = 0
            withUnsafeBytes(of: &attr) { stl.append(contentsOf: $0) }
        }
        @inline(__always)
        func ptTop(_ c: Int, _ r: Int) -> (Float, Float, Float) {
            // Flip Y so top of image is +Y in 3D space
            (Float(c) * dx - cx, Float(rows - 1 - r) * dy - cy, heights[r * cols + c])
        }
        @inline(__always)
        func ptBot(_ c: Int, _ r: Int) -> (Float, Float, Float) {
            (Float(c) * dx - cx, Float(rows - 1 - r) * dy - cy, 0)
        }

        // Top relief surface
        for r in 0..<(rows - 1) {
            for c in 0..<(cols - 1) {
                let p00 = ptTop(c, r)
                let p10 = ptTop(c + 1, r)
                let p01 = ptTop(c, r + 1)
                let p11 = ptTop(c + 1, r + 1)
                appendTri(p00, p01, p11)
                appendTri(p00, p11, p10)
            }
        }
        // Watertight perimeter side walls
        for c in 0..<(cols - 1) {
            appendTri(ptTop(c, 0), ptTop(c + 1, 0), ptBot(c + 1, 0))
            appendTri(ptTop(c, 0), ptBot(c + 1, 0), ptBot(c, 0))
            let r = rows - 1
            appendTri(ptTop(c + 1, r), ptTop(c, r), ptBot(c, r))
            appendTri(ptTop(c + 1, r), ptBot(c, r), ptBot(c + 1, r))
        }
        for r in 0..<(rows - 1) {
            appendTri(ptTop(0, r + 1), ptTop(0, r), ptBot(0, r))
            appendTri(ptTop(0, r + 1), ptBot(0, r), ptBot(0, r + 1))
            let c = cols - 1
            appendTri(ptTop(c, r), ptTop(c, r + 1), ptBot(c, r + 1))
            appendTri(ptTop(c, r), ptBot(c, r + 1), ptBot(c, r))
        }
        // Flat baseplate (z = 0, facing -Z)
        appendTri(ptBot(0, 0), ptBot(cols - 1, 0), ptBot(cols - 1, rows - 1))
        appendTri(ptBot(0, 0), ptBot(cols - 1, rows - 1), ptBot(0, rows - 1))

        let meanH = sumHeight / Double(cols * rows)
        let volCM3 = (clampedW * clampedH * meanH) / 1000.0
        let totalDepth = baseThick + reliefH

        let dir = try studioOutputDirectory()
        let stem = safeStem(from: file.filename, fallback: "relief")
        let suffix = isLithophane ? "lithophane" : "relief"
        let outURL = uniqueURL(in: dir, filename: "\(stem)-\(suffix).stl")
        try stl.write(to: outURL, options: .atomic)

        let stats = StudioSTLMeshStats(
            triangleCount: totalTris,
            widthMM: clampedW,
            heightMM: clampedH,
            depthMM: totalDepth,
            estimatedVolumeCM3: volCM3,
            isLithophane: isLithophane
        )
        let dimsStr = String(format: "%.0f×%.0f×%.1f mm", clampedW, clampedH, totalDepth)
        let volStr = String(format: "%.1f cm³", volCM3)
        let summary = isLithophane
            ? String(localized: "Sculpted watertight 3D-printable lithophane (.stl) — \(dimsStr), \(totalTris.formatted()) triangles, ~\(volStr).")
            : String(localized: "Sculpted watertight 3D-printable relief mesh (.stl) — \(dimsStr), \(totalTris.formatted()) triangles, ~\(volStr).")
        return (makeOutputFile(url: outURL, filename: outURL.lastPathComponent), stats, summary)
    }

    // MARK: - Private Utilities

    private static func extractCombinedText(from files: [IntentFile], limit: Int) -> String {
        var parts: [String] = []
        for file in files {
            let ext = URL(filePath: file.filename).pathExtension.lowercased()
            guard let mat = try? materialize(file, fallbackExtension: ext.isEmpty ? "txt" : ext) else { continue }
            defer { if mat.ownsTemp { try? FileManager.default.removeItem(at: mat.url) } }
            if ext == "pdf", let doc = PDFDocument(url: mat.url), let s = doc.string, !s.isEmpty {
                parts.append(s)
            } else if ["png", "jpg", "jpeg", "heic", "heif", "webp"].contains(ext), let ocr = recognizeTextSync(url: mat.url), !ocr.isEmpty {
                parts.append(ocr)
            } else if let s = try? String(contentsOf: mat.url, encoding: .utf8), !s.isEmpty {
                parts.append(s)
            }
            if parts.joined(separator: "\n").count >= limit { break }
        }
        return String(parts.joined(separator: "\n\n").prefix(limit))
    }

    private static func recognizeTextSync(url: URL) -> String? {
        guard let cg = loadOrientedCGImage(from: url, maxDimension: 1600) else { return nil }
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        try? handler.perform([req])
        let lines = (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    private static func readMonoAudio(url: URL, sampleRate: Double, maxSeconds: Double) async -> [Float]? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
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
        guard reader.startReading() else { return nil }
        let maxCount = Int(sampleRate * maxSeconds)
        var samples: [Float] = []
        samples.reserveCapacity(min(maxCount, 220_500))
        while samples.count < maxCount, let sb = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sb) else { continue }
            var length = 0
            var dataPtr: UnsafeMutablePointer<Int8>?
            guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &dataPtr) == kCMBlockBufferNoErr,
                  let ptr = dataPtr, length >= 4 else { continue }
            let count = min(length / 4, maxCount - samples.count)
            ptr.withMemoryRebound(to: Float.self, capacity: count) { fPtr in
                samples.append(contentsOf: UnsafeBufferPointer(start: fPtr, count: count))
            }
        }
        reader.cancelReading()
        return samples.isEmpty ? nil : samples
    }

    private static func drawTextBlock(_ text: String, in rect: CGRect, ctx: CGContext, size: CGFloat, bold: Bool, color: CGColor) {
        let font = CTFontCreateWithName((bold ? "HelveticaNeue-Bold" : "HelveticaNeue") as CFString, size, nil)
        let attr: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
        ]
        let str = NSAttributedString(string: text, attributes: attr)
        let setter = CTFramesetterCreateWithAttributedString(str)
        let path = CGPath(rect: rect, transform: nil)
        let frame = CTFramesetterCreateFrame(setter, CFRange(location: 0, length: 0), path, nil)
        ctx.saveGState()
        CTFrameDraw(frame, ctx)
        ctx.restoreGState()
    }

    private static func cgColorFromHex(_ hex: String) -> CGColor {
        let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard clean.count == 6, let v = UInt32(clean, radix: 16) else {
            return CGColor(red: 0.08, green: 0.12, blue: 0.22, alpha: 1)
        }
        return CGColor(
            red: CGFloat((v >> 16) & 0xFF) / 255.0,
            green: CGFloat((v >> 8) & 0xFF) / 255.0,
            blue: CGFloat(v & 0xFF) / 255.0,
            alpha: 1
        )
    }

    private static func aspectFitRect(imageSize: CGSize, inside box: CGRect) -> CGRect {
        guard imageSize.width > 0 && imageSize.height > 0 else { return box }
        let scale = min(box.width / imageSize.width, box.height / imageSize.height)
        let w = imageSize.width * scale
        let h = imageSize.height * scale
        return CGRect(x: box.midX - w * 0.5, y: box.midY - h * 0.5, width: w, height: h)
    }

    private static func encodeJPEG(_ cg: CGImage, quality: CGFloat) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    private static func renderPDFPage(_ page: PDFPage, maxSide: CGFloat) -> CGImage? {
        let box = page.bounds(for: .mediaBox)
        guard box.width > 0 && box.height > 0 else { return nil }
        let scale = min(maxSide / max(box.width, box.height), 2.2)
        let w = max(64, Int((box.width * scale).rounded()))
        let h = max(64, Int((box.height * scale).rounded()))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: scale, y: scale)
        page.draw(with: .mediaBox, to: ctx)
        return ctx.makeImage()
    }

    private static func loadOrientedCGImage(from url: URL, maxDimension: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxDimension
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    private static func formatHHMMSS(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%02d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    private static func csvEscape(_ s: String) -> String {
        if s.contains(",") || s.contains("\"") || s.contains("\n") {
            return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return s
    }

    private static func xmlEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    private static func activeLocalizedLanguageName() -> String {
        let code = Locale.preferredLanguages.first ?? "en"
        return Locale(identifier: "en").localizedString(forIdentifier: code) ?? "English"
    }

    private static func studioOutputDirectory() throws -> URL {
        let dir = URL.temporaryDirectory.appending(path: "StudioOutputs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: nil)
        return dir
    }

    private static func uniqueURL(in dir: URL, filename: String) -> URL {
        var candidate = dir.appending(path: filename)
        guard FileManager.default.fileExists(atPath: candidate.path) else { return candidate }
        let stem = candidate.deletingPathExtension().lastPathComponent
        let ext = candidate.pathExtension
        for idx in 2...999 {
            let next = ext.isEmpty ? "\(stem)-\(idx)" : "\(stem)-\(idx).\(ext)"
            candidate = dir.appending(path: next)
            if !FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        }
        return dir.appending(path: "\(stem)-\(UUID().uuidString.prefix(6)).\(ext)")
    }

    private static func safeStem(from raw: String, fallback: String) -> String {
        let stripped = URL(filePath: raw).deletingPathExtension().lastPathComponent
            .replacingOccurrences(of: #"[/\\:*?"<>|]"#, with: "-", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return stripped.isEmpty ? fallback : String(stripped.prefix(64))
    }

    private static func makeOutputFile(url: URL, filename: String) -> StudioOutputFile {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
        let ext = URL(filePath: filename).pathExtension.lowercased()
        return StudioOutputFile(url: url, filename: filename, sizeBytes: size, fileExtension: ext)
    }

    private static func materialize(_ file: IntentFile, fallbackExtension: String) throws -> (url: URL, ownsTemp: Bool) {
        if let url = file.fileURL, FileManager.default.fileExists(atPath: url.path) {
            return (url, false)
        }
        let ext = URL(filePath: file.filename).pathExtension.isEmpty ? fallbackExtension : URL(filePath: file.filename).pathExtension
        let tmp = URL.temporaryDirectory.appending(path: "studio-celestia-in-\(UUID().uuidString).\(ext)")
        try file.data.write(to: tmp, options: .atomic)
        return (tmp, true)
    }
}

private nonisolated extension String {
    var nilIfEmpty: String? {
        let t = trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
}

private nonisolated extension DateFormatter {
    static var rfc822: DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return f
    }
}
