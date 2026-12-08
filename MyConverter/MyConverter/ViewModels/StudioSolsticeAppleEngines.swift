import Accelerate
import AVFoundation
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import NaturalLanguage
import UniformTypeIdentifiers
import Vision
#if canImport(FoundationModels)
import FoundationModels
#endif
#if canImport(SoundAnalysis)
import SoundAnalysis
#endif
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

// MARK: - Studio Solstice Engine Errors

nonisolated enum StudioSolsticeEngineError: LocalizedError, Sendable {
    case subtitleProcessingFailed
    case excalidrawBuildFailed
    case configSpecFailed
    case gcodeProcessingFailed
    case designTokensFailed

    var errorDescription: String? {
        switch self {
        case .subtitleProcessingFailed:
            String(localized: "Unable to process or generate subtitles from the provided input.")
        case .excalidrawBuildFailed:
            String(localized: "Unable to build or render the Excalidraw diagram.")
        case .configSpecFailed:
            String(localized: "Unable to parse, sanitize, or convert the YAML/TOML/OpenAPI specification.")
        case .gcodeProcessingFailed:
            String(localized: "Unable to parse or generate the 3D printer G-Code toolpath.")
        case .designTokensFailed:
            String(localized: "Unable to extract or generate W3C Design Tokens.")
        }
    }
}

// MARK: - Shared Result Type

nonisolated struct StudioSolsticeEngineResult: Sendable {
    let output: StudioOutputFile
    let summaryText: String
    let companionText: String?
}

// MARK: - Subtitle Data Model

nonisolated struct StudioSubtitleCue: Identifiable, Hashable, Sendable {
    let id: Int
    var startSeconds: Double
    var endSeconds: Double
    var lines: [String]

    var text: String {
        lines.joined(separator: "\n")
    }
}

// MARK: - Excalidraw Data Model

nonisolated struct StudioExcalidrawElement: Identifiable, Sendable {
    let id: String
    let type: String // "rectangle", "ellipse", "diamond", "arrow", "line", "text"
    let x: Double
    let y: Double
    let width: Double
    let height: Double
    let strokeColor: String
    let backgroundColor: String
    let text: String?
    let points: [(Double, Double)]
}

nonisolated struct StudioExcalidrawScene: Sendable {
    let elements: [StudioExcalidrawElement]
    let backgroundColor: String
}

// MARK: - G-Code Data Model

nonisolated struct StudioGCodeSegment: Sendable {
    let x1: Double
    let y1: Double
    let x2: Double
    let y2: Double
    let isExtrusion: Bool
}

nonisolated struct StudioGCodeLayer: Identifiable, Sendable {
    let id: Int
    let zHeight: Double
    let segments: [StudioGCodeSegment]
}

nonisolated struct StudioGCodeSummary: Sendable {
    let layers: [StudioGCodeLayer]
    let minX: Double
    let maxX: Double
    let minY: Double
    let maxY: Double
    let maxZ: Double
    let filamentMeters: Double
    let filamentGrams: Double
    let estimatedMinutes: Int
    let nozzleTempC: Int?
    let bedTempC: Int?
    let totalMoves: Int
}

// MARK: - W3C Design Tokens Data Model

nonisolated struct StudioDesignColorToken: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let hex: String
    let role: String
    let description: String
}

nonisolated struct StudioDesignTypeToken: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let sizePt: Double
    let weight: String
}

nonisolated struct StudioDesignSpacingToken: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let valuePt: Double
}

nonisolated struct StudioDesignTokenSystem: Sendable {
    let title: String
    let colors: [StudioDesignColorToken]
    let typography: [StudioDesignTypeToken]
    let spacing: [StudioDesignSpacingToken]
    let radii: [StudioDesignSpacingToken]
}

// MARK: - Studio Solstice Apple Engines

nonisolated enum StudioSolsticeAppleEngines {

    // MARK: - Helpers

    private static func makeTempOutputURL(baseName: String, ext: String) -> URL {
        let cleaned = baseName
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let safeBase = cleaned.isEmpty ? "StudioOutput" : String(cleaned.prefix(48))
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

    // MARK: - 1. Bilingual & SDH Accessibility Subtitle Studio (.srt / .vtt)

    static func parseSubtitles(from rawText: String) -> [StudioSubtitleCue] {
        let normalized = rawText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let blocks = normalized.components(separatedBy: "\n\n")
        var cues: [StudioSubtitleCue] = []
        var nextID = 1

        for block in blocks {
            let lines = block
                .components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard !lines.isEmpty else { continue }
            if lines[0].uppercased().hasPrefix("WEBVTT") || lines[0].uppercased().hasPrefix("NOTE") {
                continue
            }

            var timeLineIndex: Int?
            for (idx, line) in lines.enumerated() {
                if line.contains("-->") {
                    timeLineIndex = idx
                    break
                }
            }
            guard let tIdx = timeLineIndex else { continue }
            let timeParts = lines[tIdx].components(separatedBy: "-->")
            guard timeParts.count == 2,
                  let start = parseTimestamp(timeParts[0]),
                  let end = parseTimestamp(timeParts[1]) else { continue }

            let payloadLines = Array(lines[(tIdx + 1)...])
            guard !payloadLines.isEmpty else { continue }
            cues.append(StudioSubtitleCue(id: nextID, startSeconds: start, endSeconds: max(end, start + 0.4), lines: payloadLines))
            nextID += 1
        }
        return cues
    }

    private static func parseTimestamp(_ raw: String) -> Double? {
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: .whitespaces)
            .first ?? ""
        let normalized = cleaned.replacingOccurrences(of: ",", with: ".")
        let parts = normalized.components(separatedBy: ":")
        if parts.count == 3,
           let h = Double(parts[0]),
           let m = Double(parts[1]),
           let s = Double(parts[2]) {
            return h * 3600 + m * 60 + s
        } else if parts.count == 2,
                  let m = Double(parts[0]),
                  let s = Double(parts[1]) {
            return m * 60 + s
        }
        return nil
    }

    static func formatTimestamp(_ seconds: Double, isVTT: Bool) -> String {
        let clamped = max(0, seconds)
        let totalMillis = Int((clamped * 1000).rounded())
        let ms = totalMillis % 1000
        let totalSec = totalMillis / 1000
        let s = totalSec % 60
        let m = (totalSec / 60) % 60
        let h = totalSec / 3600
        let sep = isVTT ? "." : ","
        return String(format: "%02d:%02d:%02d%@%03d", h, m, s, sep, ms)
    }

    static func renderSubtitles(_ cues: [StudioSubtitleCue], format: String) -> String {
        let isVTT = format.lowercased() == "vtt"
        var out: [String] = []
        if isVTT {
            out.append("WEBVTT\n")
        }
        for (idx, cue) in cues.enumerated() {
            if !isVTT {
                out.append("\(idx + 1)")
            }
            out.append("\(formatTimestamp(cue.startSeconds, isVTT: isVTT)) --> \(formatTimestamp(cue.endSeconds, isVTT: isVTT))")
            out.append(cue.lines.joined(separator: "\n"))
            out.append("")
        }
        return out.joined(separator: "\n")
    }

    static func createOrEnhanceSubtitles(
        _ files: [URL],
        mode: String,
        targetFormat: String,
        targetLanguage: String?,
        shiftSeconds: Double,
        promptTopic: String?
    ) async throws -> StudioSolsticeEngineResult {
        let normalizedMode = mode.lowercased()
        let outExt = (targetFormat.lowercased() == "vtt") ? "vtt" : "srt"
        let firstURL = files.first
        let baseName = firstURL?.deletingPathExtension().lastPathComponent ?? "StudioCaptions"

        var cues: [StudioSubtitleCue] = []
        var sdhEventsAdded = 0

        // 1. Load existing SRT/VTT cues if provided
        if let subURL = files.first(where: { ["srt", "vtt", "sbv"].contains($0.pathExtension.lowercased()) }),
           let data = try? Data(contentsOf: subURL),
           let raw = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) {
            cues = parseSubtitles(from: raw)
        }

        // 2. If audio/video attached and we want SDH sound events or need cues
        let mediaURL = files.first(where: {
            let ext = $0.pathExtension.lowercased()
            return ["mp4", "mov", "m4v", "mkv", "webm", "mp3", "m4a", "wav", "flac", "aac", "aiff", "caf"].contains(ext)
        })

        if let mediaURL, normalizedMode == "sdh" || cues.isEmpty {
            let soundCues = await detectSoundAnalysisSDHCues(from: mediaURL)
            if !soundCues.isEmpty {
                sdhEventsAdded = soundCues.count
                cues.append(contentsOf: soundCues)
                cues.sort { $0.startSeconds < $1.startSeconds }
            }
        }

        // 3. If still empty, generate from attached plain text or prompt topic
        if cues.isEmpty {
            var sourceText = promptTopic ?? ""
            if let textURL = files.first(where: { ["txt", "md", "markdown"].contains($0.pathExtension.lowercased()) }),
               let raw = try? String(contentsOf: textURL, encoding: .utf8), !raw.isEmpty {
                sourceText = raw
            }
            let sentences = splitIntoSubtitleSentences(sourceText)
            if sentences.isEmpty {
                cues = [
                    StudioSubtitleCue(id: 1, startSeconds: 0.0, endSeconds: 3.2, lines: ["[Gentle Ambient Music]"]),
                    StudioSubtitleCue(id: 2, startSeconds: 3.4, endSeconds: 7.0, lines: ["Welcome to Studio Adaptive Captions."])
                ]
            } else {
                var cursor = 0.0
                for (idx, sentence) in sentences.prefix(80).enumerated() {
                    let dur = max(2.0, min(5.5, Double(sentence.count) * 0.065))
                    cues.append(StudioSubtitleCue(id: idx + 1, startSeconds: cursor, endSeconds: cursor + dur, lines: [sentence]))
                    cursor += dur + 0.25
                }
            }
        }

        // 4. Apply time shift if requested
        if abs(shiftSeconds) > 0.001 {
            cues = cues.map { cue in
                StudioSubtitleCue(
                    id: cue.id,
                    startSeconds: max(0, cue.startSeconds + shiftSeconds),
                    endSeconds: max(0.4, cue.endSeconds + shiftSeconds),
                    lines: cue.lines
                )
            }
        }

        // 5. Bilingual translation via Foundation Models if requested
        var bilingualLanguageUsed: String?
        if normalizedMode == "bilingual" {
            let lang = (targetLanguage?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                ? targetLanguage!
                : "Korean"
            bilingualLanguageUsed = lang
            cues = await translateCuesBilingual(cues, targetLanguage: lang)
        }

        // Re-index cleanly
        let finalCues = cues.enumerated().map { idx, c in
            StudioSubtitleCue(id: idx + 1, startSeconds: c.startSeconds, endSeconds: c.endSeconds, lines: c.lines)
        }

        let rendered = renderSubtitles(finalCues, format: outExt)
        let suffix = normalizedMode == "bilingual" ? "_Bilingual" : (normalizedMode == "sdh" ? "_SDH" : "_Synced")
        let outURL = makeTempOutputURL(baseName: "\(baseName)\(suffix)", ext: outExt)
        try rendered.write(to: outURL, atomically: true, encoding: .utf8)

        let totalDur = finalCues.last?.endSeconds ?? 0
        var summaryParts: [String] = ["\(finalCues.count) cues", String(format: "%.1fs", totalDur)]
        if sdhEventsAdded > 0 { summaryParts.append("\(sdhEventsAdded) SoundAnalysis cues") }
        if let lang = bilingualLanguageUsed { summaryParts.append("Bilingual (\(lang))") }
        if abs(shiftSeconds) > 0.001 {
            summaryParts.append(String(format: "%+.2fs shift", shiftSeconds))
        }

        return StudioSolsticeEngineResult(
            output: makeOutputFile(url: outURL, displayFilename: "\(baseName)\(suffix).\(outExt)"),
            summaryText: summaryParts.joined(separator: " · "),
            companionText: nil
        )
    }

    private static func splitIntoSubtitleSentences(_ text: String) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = trimmed
        var result: [String] = []
        tokenizer.enumerateTokens(in: trimmed.startIndex..<trimmed.endIndex) { range, _ in
            let s = trimmed[range].trimmingCharacters(in: .whitespacesAndNewlines)
            if !s.isEmpty { result.append(s) }
            return true
        }
        return result
    }

    private static func detectSoundAnalysisSDHCues(from mediaURL: URL) async -> [StudioSubtitleCue] {
        #if canImport(SoundAnalysis)
        // Extract audio to temporary m4a if video, or analyze directly with SNAudioFileAnalyzer
        do {
            let analyzer = try SNAudioFileAnalyzer(url: mediaURL)
            let request = try SNClassifySoundRequest(classifierIdentifier: .version1)
            request.windowDuration = CMTime(seconds: 1.5, preferredTimescale: 600)
            request.overlapFactor = 0.5

            final class SoundCollector: NSObject, SNResultsObserving, @unchecked Sendable {
                var events: [(start: Double, end: Double, label: String)] = []
                let ignored: Set<String> = ["silence", "speech", "narration_monologue", "conversation"]

                func request(_ request: SNRequest, didProduce result: SNResult) {
                    guard let classification = result as? SNClassificationResult,
                          let top = classification.classifications.first,
                          top.confidence >= 0.48 else { return }
                    let id = top.identifier.lowercased()
                    guard !ignored.contains(id) else { return }
                    let start = classification.timeRange.start.seconds
                    let end = start + max(1.2, classification.timeRange.duration.seconds)
                    let pretty = top.identifier
                        .replacingOccurrences(of: "_", with: " ")
                        .capitalized
                    if let last = events.last, last.label == pretty, start - last.end < 2.0 {
                        events[events.count - 1].end = max(last.end, end)
                    } else {
                        events.append((start, end, pretty))
                    }
                }
            }

            let collector = SoundCollector()
            try analyzer.add(request, withObserver: collector)
            await analyzer.analyze()

            return collector.events.prefix(60).enumerated().map { idx, ev in
                StudioSubtitleCue(
                    id: idx + 1,
                    startSeconds: ev.start,
                    endSeconds: ev.end,
                    lines: ["[\(ev.label)]"]
                )
            }
        } catch {
            return []
        }
        #else
        return []
        #endif
    }

    private static func translateCuesBilingual(_ cues: [StudioSubtitleCue], targetLanguage: String) async -> [StudioSubtitleCue] {
        #if canImport(FoundationModels)
        guard case .available = SystemLanguageModel.default.availability else {
            return cues
        }
        var updated: [StudioSubtitleCue] = []
        let batchSize = 12
        var startIdx = 0
        while startIdx < cues.count {
            let endIdx = min(cues.count, startIdx + batchSize)
            let batch = Array(cues[startIdx..<endIdx])
            let numbered = batch.enumerated().map { "\($0.offset + 1)| \($0.element.lines.joined(separator: " "))" }.joined(separator: "\n")
            do {
                let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(
                    instructions: "You are a concise subtitle translator. Translate each numbered line into \(targetLanguage). Return ONLY the exact same numbered format 'N| <translation>' with one line per item, no extra commentary."
                )
                let response = try await session.respond(to: numbered)
                var map: [Int: String] = [:]
                for line in response.content.components(separatedBy: .newlines) {
                    let parts = line.split(separator: "|", maxSplits: 1)
                    if parts.count == 2, let num = Int(parts[0].trimmingCharacters(in: .whitespaces)) {
                        let tr = parts[1].trimmingCharacters(in: .whitespaces)
                        if !tr.isEmpty { map[num] = tr }
                    }
                }
                for (offset, cue) in batch.enumerated() {
                    var newLines = cue.lines
                    if let translated = map[offset + 1], translated != cue.lines.first {
                        newLines.append(translated)
                    }
                    updated.append(StudioSubtitleCue(id: cue.id, startSeconds: cue.startSeconds, endSeconds: cue.endSeconds, lines: newLines))
                }
            } catch {
                updated.append(contentsOf: batch)
            }
            startIdx = endIdx
        }
        return updated
        #else
        return cues
        #endif
    }

    // MARK: - 2. Whiteboard & Architecture Sketch Studio (.excalidraw)

    static func parseExcalidraw(from data: Data) -> StudioExcalidrawScene? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawElements = json["elements"] as? [[String: Any]] else {
            return nil
        }
        let appState = json["appState"] as? [String: Any]
        let bg = (appState?["viewBackgroundColor"] as? String) ?? "#ffffff"

        var elements: [StudioExcalidrawElement] = []
        for item in rawElements {
            if (item["isDeleted"] as? Bool) == true { continue }
            let id = (item["id"] as? String) ?? UUID().uuidString
            let type = (item["type"] as? String) ?? "rectangle"
            let x = (item["x"] as? NSNumber)?.doubleValue ?? 0
            let y = (item["y"] as? NSNumber)?.doubleValue ?? 0
            let w = (item["width"] as? NSNumber)?.doubleValue ?? 140
            let h = (item["height"] as? NSNumber)?.doubleValue ?? 60
            let stroke = (item["strokeColor"] as? String) ?? "#1e1e1e"
            let fill = (item["backgroundColor"] as? String) ?? "transparent"
            let text = item["text"] as? String
            var pts: [(Double, Double)] = []
            if let rawPts = item["points"] as? [[NSNumber]] {
                for p in rawPts where p.count >= 2 {
                    pts.append((p[0].doubleValue, p[1].doubleValue))
                }
            }
            elements.append(
                StudioExcalidrawElement(
                    id: id,
                    type: type,
                    x: x,
                    y: y,
                    width: w,
                    height: h,
                    strokeColor: stroke,
                    backgroundColor: fill,
                    text: text,
                    points: pts
                )
            )
        }
        return StudioExcalidrawScene(elements: elements, backgroundColor: bg)
    }

    static func createOrConvertExcalidrawDiagram(
        _ files: [URL],
        targetFormat: String,
        promptTopic: String?
    ) async throws -> StudioSolsticeEngineResult {
        // If input is already .excalidraw and user wants PNG export
        if let existing = files.first(where: { $0.pathExtension.lowercased() == "excalidraw" }),
           targetFormat.lowercased() == "png",
           let data = try? Data(contentsOf: existing),
           let scene = parseExcalidraw(from: data) {
            let pngURL = try renderExcalidrawToPNG(scene: scene, baseName: existing.deletingPathExtension().lastPathComponent)
            return StudioSolsticeEngineResult(
                output: makeOutputFile(url: pngURL, displayFilename: "\(existing.deletingPathExtension().lastPathComponent).png"),
                summaryText: String(localized: "Rendered \(scene.elements.count) Excalidraw elements to high-res PNG."),
                companionText: nil
            )
        }

        // Gather context from attached image (Vision OCR) or text files
        var extractedContext = promptTopic ?? ""
        if let imageURL = files.first(where: { ContentViewModelSupport.isImageInputURL($0) }) {
            let ocrLines = await recognizeTextBlocksWithVision(url: imageURL)
            if !ocrLines.isEmpty {
                extractedContext = "Whiteboard OCR labels:\n" + ocrLines.joined(separator: "\n")
            }
        } else if let textURL = files.first,
                  let raw = try? String(contentsOf: textURL, encoding: .utf8), !raw.isEmpty {
            extractedContext = String(raw.prefix(2400))
        }

        // Build nodes and edges using FoundationModels or structured fallback
        let (nodes, edges) = await synthesizeDiagramGraph(from: extractedContext)
        let sceneJSON = buildExcalidrawJSON(nodes: nodes, edges: edges)

        let baseName = files.first?.deletingPathExtension().lastPathComponent ?? "ArchitectureSketch"
        let outURL = makeTempOutputURL(baseName: baseName, ext: "excalidraw")
        try sceneJSON.write(to: outURL, atomically: true, encoding: .utf8)

        return StudioSolsticeEngineResult(
            output: makeOutputFile(url: outURL, displayFilename: "\(baseName).excalidraw"),
            summaryText: String(localized: "\(nodes.count) nodes · \(edges.count) connectors · Excalidraw v2"),
            companionText: nil
        )
    }

    private static func recognizeTextBlocksWithVision(url: URL) async -> [String] {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return []
        }
        return await withCheckedContinuation { continuation in
            let request = VNRecognizeTextRequest { req, _ in
                let obs = (req.results as? [VNRecognizedTextObservation]) ?? []
                let lines = obs.compactMap { $0.topCandidates(1).first?.string }
                continuation.resume(returning: lines)
            }
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            try? handler.perform([request])
        }
    }

    private static func synthesizeDiagramGraph(from context: String) async -> (nodes: [(id: String, label: String, shape: String, color: String)], edges: [(from: String, to: String, label: String?)]) {
        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability, !context.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            do {
                let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(
                    instructions: """
                    Design a clean architecture or flow diagram with 4 to 8 nodes and directional edges.
                    Output STRICTLY lines in this format:
                    NODE|id|Label|shape(rectangle/ellipse/diamond)
                    EDGE|fromId|toId|optionalLabel
                    Keep labels short (2-5 words). No markdown fences.
                    """
                )
                let reply = try await session.respond(to: "Create a diagram for:\n\(String(context.prefix(1500)))")
                let palette = ["#a5d8ff", "#b2f2bb", "#ffec99", "#eebefa", "#ffc9c9", "#99e9f2"]
                var nodes: [(String, String, String, String)] = []
                var edges: [(String, String, String?)] = []
                for line in reply.content.components(separatedBy: .newlines) {
                    let parts = line.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
                    if parts.first?.uppercased() == "NODE", parts.count >= 3 {
                        let id = parts[1].isEmpty ? "n\(nodes.count + 1)" : parts[1]
                        let label = parts[2].isEmpty ? "Step \(nodes.count + 1)" : parts[2]
                        let rawShape = parts.count >= 4 ? parts[3].lowercased() : "rectangle"
                        let shape = ["rectangle", "ellipse", "diamond"].contains(rawShape) ? rawShape : "rectangle"
                        let color = palette[nodes.count % palette.count]
                        nodes.append((id, label, shape, color))
                    } else if parts.first?.uppercased() == "EDGE", parts.count >= 3 {
                        let lbl = (parts.count >= 4 && !parts[3].isEmpty) ? parts[3] : nil
                        edges.append((parts[1], parts[2], lbl))
                    }
                }
                if nodes.count >= 2 {
                    return (nodes, edges)
                }
            } catch {
                // Fall through to deterministic layout
            }
        }
        #endif

        // Deterministic fallback from lines or default system diagram
        let rawLines = context
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let labels = rawLines.count >= 2
            ? Array(rawLines.prefix(6))
            : ["Client Input", "Apple Intelligence", "Processing Engine", "Liquid Glass Output"]
        let palette = ["#a5d8ff", "#eebefa", "#ffec99", "#b2f2bb", "#99e9f2", "#ffc9c9"]
        let nodes = labels.enumerated().map { idx, lbl in
            (
                id: "n\(idx + 1)",
                label: String(lbl.prefix(28)),
                shape: idx == 0 ? "ellipse" : (idx == labels.count - 1 ? "ellipse" : "rectangle"),
                color: palette[idx % palette.count]
            )
        }
        var edges: [(String, String, String?)] = []
        for idx in 0..<(nodes.count - 1) {
            edges.append((nodes[idx].id, nodes[idx + 1].id, nil))
        }
        return (nodes, edges)
    }

    private static func buildExcalidrawJSON(
        nodes: [(id: String, label: String, shape: String, color: String)],
        edges: [(from: String, to: String, label: String?)]
    ) -> String {
        var elements: [[String: Any]] = []
        var centers: [String: (x: Double, y: Double, w: Double, h: Double)] = [:]

        let cols = min(3, max(1, nodes.count))
        let cellW = 240.0
        let cellH = 140.0

        for (idx, node) in nodes.enumerated() {
            let col = idx % cols
            let row = idx / cols
            let x = 60.0 + Double(col) * cellW
            let y = 60.0 + Double(row) * cellH
            let w = 176.0
            let h = 72.0
            centers[node.id] = (x + w / 2, y + h / 2, w, h)

            elements.append([
                "id": node.id,
                "type": node.shape,
                "x": x,
                "y": y,
                "width": w,
                "height": h,
                "angle": 0,
                "strokeColor": "#1e293b",
                "backgroundColor": node.color,
                "fillStyle": "hachure",
                "strokeWidth": 2,
                "roughness": 1,
                "opacity": 100,
                "isDeleted": false
            ])
            elements.append([
                "id": "\(node.id)_text",
                "type": "text",
                "x": x + 12,
                "y": y + h / 2 - 10,
                "width": w - 24,
                "height": 24,
                "text": node.label,
                "fontSize": 16,
                "fontFamily": 1,
                "textAlign": "center",
                "verticalAlign": "middle",
                "strokeColor": "#0f172a",
                "backgroundColor": "transparent",
                "isDeleted": false
            ])
        }

        for (idx, edge) in edges.enumerated() {
            guard let src = centers[edge.from], let dst = centers[edge.to] else { continue }
            let dx = dst.x - src.x
            let dy = dst.y - src.y
            let startX = src.x + (abs(dx) > abs(dy) ? (dx > 0 ? src.w / 2 : -src.w / 2) : 0)
            let startY = src.y + (abs(dx) <= abs(dy) ? (dy > 0 ? src.h / 2 : -src.h / 2) : 0)
            let endX = dst.x - (abs(dx) > abs(dy) ? (dx > 0 ? dst.w / 2 : -dst.w / 2) : 0)
            let endY = dst.y - (abs(dx) <= abs(dy) ? (dy > 0 ? dst.h / 2 : -dst.h / 2) : 0)

            elements.append([
                "id": "arrow_\(idx)",
                "type": "arrow",
                "x": startX,
                "y": startY,
                "width": abs(endX - startX),
                "height": abs(endY - startY),
                "points": [[0, 0], [endX - startX, endY - startY]],
                "strokeColor": "#334155",
                "backgroundColor": "transparent",
                "strokeWidth": 2,
                "roughness": 1,
                "endArrowhead": "arrow",
                "isDeleted": false
            ])
        }

        let payload: [String: Any] = [
            "type": "excalidraw",
            "version": 2,
            "source": "MyConverter Studio",
            "elements": elements,
            "appState": [
                "viewBackgroundColor": "#f8fafc",
                "gridSize": 20
            ]
        ]
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        return "{}"
    }

    private static func renderExcalidrawToPNG(scene: StudioExcalidrawScene, baseName: String) throws -> URL {
        let width = 1200
        let height = 760
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw StudioSolsticeEngineError.excalidrawBuildFailed
        }
        ctx.setFillColor(CGColor(red: 0.97, green: 0.98, blue: 1.0, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        // Flip Y for top-left coordinates
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)

        // Compute bounds
        let xs = scene.elements.flatMap { [$0.x, $0.x + $0.width] }
        let ys = scene.elements.flatMap { [$0.y, $0.y + $0.height] }
        let minX = (xs.min() ?? 0) - 40
        let minY = (ys.min() ?? 0) - 40
        let spanW = max(200, (xs.max() ?? 600) - minX + 80)
        let spanH = max(200, (ys.max() ?? 400) - minY + 80)
        let scale = min(CGFloat(width - 80) / spanW, CGFloat(height - 80) / spanH, 1.5)
        ctx.translateBy(x: 40 - minX * scale, y: 40 - minY * scale)
        ctx.scaleBy(x: scale, y: scale)

        for el in scene.elements {
            let rect = CGRect(x: el.x, y: el.y, width: el.width, height: el.height)
            ctx.setStrokeColor(CGColor(red: 0.14, green: 0.18, blue: 0.28, alpha: 1))
            ctx.setLineWidth(2.2)
            if el.type == "rectangle" {
                ctx.setFillColor(CGColor(red: 0.86, green: 0.92, blue: 1.0, alpha: 0.85))
                ctx.fill(rect)
                ctx.stroke(rect)
            } else if el.type == "ellipse" {
                ctx.setFillColor(CGColor(red: 0.88, green: 0.98, blue: 0.92, alpha: 0.85))
                ctx.fillEllipse(in: rect)
                ctx.strokeEllipse(in: rect)
            } else if el.type == "arrow" || el.type == "line", el.points.count >= 2 {
                ctx.beginPath()
                ctx.move(to: CGPoint(x: el.x + el.points[0].0, y: el.y + el.points[0].1))
                for p in el.points.dropFirst() {
                    ctx.addLine(to: CGPoint(x: el.x + p.0, y: el.y + p.1))
                }
                ctx.strokePath()
            }
        }

        guard let cgImage = ctx.makeImage() else {
            throw StudioSolsticeEngineError.excalidrawBuildFailed
        }
        let outURL = makeTempOutputURL(baseName: baseName, ext: "png")
        guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw StudioSolsticeEngineError.excalidrawBuildFailed
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        guard CGImageDestinationFinalize(dest) else {
            throw StudioSolsticeEngineError.excalidrawBuildFailed
        }
        return outURL
    }

    // MARK: - 3. Smart Config & OpenAPI 3.1 Spec Studio (.yaml / .toml)

    static func createOrInspectConfigSpec(
        _ files: [URL],
        mode: String,
        targetFormat: String,
        promptTopic: String?
    ) async throws -> StudioSolsticeEngineResult {
        let normalizedMode = mode.lowercased()
        let outExt: String = {
            switch targetFormat.lowercased() {
            case "toml": return "toml"
            case "json": return "json"
            default: return "yaml"
            }
        }()

        let firstURL = files.first
        let baseName = firstURL?.deletingPathExtension().lastPathComponent ?? (normalizedMode == "openapi" ? "OpenAPISpec" : "StudioConfig")

        if normalizedMode == "openapi" {
            let yamlSpec = await buildOpenAPISpecYAML(from: files, promptTopic: promptTopic)
            let outURL = makeTempOutputURL(baseName: "\(baseName)_OpenAPI", ext: "yaml")
            try yamlSpec.write(to: outURL, atomically: true, encoding: .utf8)
            let endpointCount = yamlSpec.components(separatedBy: .newlines).filter {
                let t = $0.trimmingCharacters(in: .whitespaces).lowercased()
                return t.hasPrefix("get:") || t.hasPrefix("post:") || t.hasPrefix("put:") || t.hasPrefix("delete:") || t.hasPrefix("patch:")
            }.count
            return StudioSolsticeEngineResult(
                output: makeOutputFile(url: outURL, displayFilename: "\(baseName)_OpenAPI.yaml"),
                summaryText: String(localized: "OpenAPI 3.1 · \(max(1, endpointCount)) endpoint(s)"),
                companionText: nil
            )
        }

        // Load raw text from attached file or prompt
        var rawText = ""
        if let firstURL, let data = try? Data(contentsOf: firstURL) {
            rawText = String(data: data, encoding: .utf8) ?? ""
        }
        if rawText.isEmpty, let promptTopic {
            rawText = promptTopic
        }
        guard !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw StudioSolsticeEngineError.configSpecFailed
        }

        var redactedCount = 0
        if normalizedMode == "sanitize" {
            let (sanitized, count) = sanitizeSecretsInConfig(rawText)
            rawText = sanitized
            redactedCount = count
        }

        // Parse into key-value / JSON object if converting formats
        let outputText: String
        if normalizedMode == "sanitize", let ext = firstURL?.pathExtension.lowercased(), ["yaml", "yml", "toml", "json"].contains(ext) {
            outputText = rawText
        } else if outExt == "json" {
            let dict = parseLooseConfigToDictionary(rawText)
            if let data = try? JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys]),
               let str = String(data: data, encoding: .utf8) {
                outputText = str
            } else {
                outputText = rawText
            }
        } else if outExt == "toml" {
            let dict = parseLooseConfigToDictionary(rawText)
            outputText = serializeDictionaryToTOML(dict)
        } else {
            // YAML
            if let data = rawText.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) {
                outputText = serializeAnyToYAML(obj, indent: 0)
            } else {
                let dict = parseLooseConfigToDictionary(rawText)
                outputText = serializeAnyToYAML(dict, indent: 0)
            }
        }

        let finalExt = (normalizedMode == "sanitize" && firstURL != nil && ["yaml", "yml", "toml"].contains(firstURL!.pathExtension.lowercased()))
            ? firstURL!.pathExtension.lowercased()
            : outExt
        let suffix = normalizedMode == "sanitize" ? "_Sanitized" : ""
        let outURL = makeTempOutputURL(baseName: "\(baseName)\(suffix)", ext: finalExt)
        try outputText.write(to: outURL, atomically: true, encoding: .utf8)

        let summary = normalizedMode == "sanitize"
            ? String(localized: "Redacted \(redactedCount) secret(s) · Zero-Trust On-Device")
            : String(localized: "Converted to \(finalExt.uppercased()) · \(outputText.components(separatedBy: .newlines).count) lines")

        return StudioSolsticeEngineResult(
            output: makeOutputFile(url: outURL, displayFilename: "\(baseName)\(suffix).\(finalExt)"),
            summaryText: summary,
            companionText: nil
        )
    }

    private static func sanitizeSecretsInConfig(_ text: String) -> (String, Int) {
        var result = text
        var count = 0
        let patterns = [
            #"(?i)(api[_-]?key|secret|token|password|passwd|private[_-]?key|client[_-]?secret|access[_-]?key)(\s*[:=]\s*["']?)([^\s"'#\n]+)(["']?)"#,
            #"(Bearer\s+)([A-Za-z0-9\-_\.=]{16,})"#,
            #"(sk-[A-Za-z0-9]{16,})"#,
            #"(ghp_[A-Za-z0-9]{20,})"#
        ]
        for (idx, pattern) in patterns.enumerated() {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            let matches = regex.matches(in: result, range: range)
            if !matches.isEmpty {
                count += matches.count
                if idx == 0 {
                    result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "$1$2REDACTED_BY_STUDIO$4")
                } else if idx == 1 {
                    result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "$1REDACTED_BY_STUDIO")
                } else {
                    result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "REDACTED_BY_STUDIO")
                }
            }
        }
        return (result, count)
    }

    private static func buildOpenAPISpecYAML(from files: [URL], promptTopic: String?) async -> String {
        // Direct HAR extraction if a .har file is attached
        if let harURL = files.first(where: { $0.pathExtension.lowercased() == "har" }),
           let data = try? Data(contentsOf: harURL),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let log = root["log"] as? [String: Any],
           let entries = log["entries"] as? [[String: Any]] {
            var pathsMap: [String: Set<String>] = [:]
            var serverHost = "https://api.example.com"
            for entry in entries.prefix(40) {
                if let req = entry["request"] as? [String: Any],
                   let urlStr = req["url"] as? String,
                   let url = URL(string: urlStr),
                   let method = (req["method"] as? String)?.lowercased() {
                    if let scheme = url.scheme, let host = url.host {
                        serverHost = "\(scheme)://\(host)"
                    }
                    let path = url.path.isEmpty ? "/" : url.path
                    pathsMap[path, default: []].insert(method)
                }
            }
            if !pathsMap.isEmpty {
                var lines = [
                    "openapi: 3.1.0",
                    "info:",
                    "  title: \(harURL.deletingPathExtension().lastPathComponent) API",
                    "  version: 1.0.0",
                    "servers:",
                    "  - url: \(serverHost)",
                    "paths:"
                ]
                for path in pathsMap.keys.sorted() {
                    lines.append("  \(path):")
                    for method in (pathsMap[path] ?? []).sorted() {
                        lines.append("    \(method):")
                        lines.append("      summary: \(method.uppercased()) \(path)")
                        lines.append("      responses:")
                        lines.append("        '200':")
                        lines.append("          description: OK")
                    }
                }
                return lines.joined(separator: "\n")
            }
        }

        // Foundation Models generation
        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            var context = promptTopic ?? "REST API for media conversion service"
            if let first = files.first, let raw = try? String(contentsOf: first, encoding: .utf8), !raw.isEmpty {
                context = String(raw.prefix(1600))
            }
            do {
                let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(
                    instructions: "Generate a concise, valid OpenAPI 3.1.0 YAML specification with openapi, info, servers, and 3 to 6 realistic paths with HTTP methods, summaries, and 200 responses. Return raw YAML only with no markdown code fences."
                )
                let reply = try await session.respond(to: context)
                let cleaned = reply.content
                    .replacingOccurrences(of: "```yaml", with: "")
                    .replacingOccurrences(of: "```", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if cleaned.contains("openapi:") && cleaned.contains("paths:") {
                    return cleaned
                }
            } catch {
                // Fall through to clean template
            }
        }
        #endif

        return """
        openapi: 3.1.0
        info:
          title: Studio API Specification
          version: 1.0.0
          description: Generated on-device by Studio
        servers:
          - url: https://api.example.com/v1
        paths:
          /items:
            get:
              summary: List resources
              responses:
                '200':
                  description: Successful response
            post:
              summary: Create resource
              responses:
                '201':
                  description: Created
          /items/{id}:
            get:
              summary: Retrieve resource by ID
              responses:
                '200':
                  description: Resource details
            delete:
              summary: Remove resource
              responses:
                '204':
                  description: Deleted
        """
    }

    private static func parseLooseConfigToDictionary(_ text: String) -> [String: Any] {
        if let data = text.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return obj
        }
        var root: [String: Any] = [:]
        var currentSection: String?
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix("//") { continue }
            if line.hasPrefix("[") && line.hasSuffix("]") {
                currentSection = String(line.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
                if let sec = currentSection, root[sec] == nil {
                    root[sec] = [String: Any]()
                }
                continue
            }
            let sep: Character = line.contains("=") ? "=" : ":"
            if let idx = line.firstIndex(of: sep) {
                let key = String(line[..<idx]).trimmingCharacters(in: .whitespacesAndNewlines)
                let val = String(line[line.index(after: idx)...])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                guard !key.isEmpty else { continue }
                if val.isEmpty && sep == ":" {
                    currentSection = key
                    if root[key] == nil { root[key] = [String: Any]() }
                } else if let sec = currentSection, var sub = root[sec] as? [String: Any] {
                    sub[key] = val
                    root[sec] = sub
                } else {
                    root[key] = val
                }
            }
        }
        return root
    }

    private static func serializeAnyToYAML(_ value: Any, indent: Int) -> String {
        let pad = String(repeating: "  ", count: indent)
        if let dict = value as? [String: Any] {
            return dict.keys.sorted().map { key in
                let v = dict[key]!
                if v is [String: Any] || v is [Any] {
                    return "\(pad)\(key):\n\(serializeAnyToYAML(v, indent: indent + 1))"
                }
                return "\(pad)\(key): \(v)"
            }.joined(separator: "\n")
        } else if let arr = value as? [Any] {
            return arr.map { item in
                if item is [String: Any] {
                    return "\(pad)-\n\(serializeAnyToYAML(item, indent: indent + 1))"
                }
                return "\(pad)- \(item)"
            }.joined(separator: "\n")
        }
        return "\(pad)\(value)"
    }

    private static func serializeDictionaryToTOML(_ dict: [String: Any]) -> String {
        var topLines: [String] = []
        var sectionBlocks: [String] = []
        for key in dict.keys.sorted() {
            let val = dict[key]!
            if let sub = val as? [String: Any] {
                var sec = ["[\(key)]"]
                for sk in sub.keys.sorted() {
                    sec.append("\(sk) = \"\(sub[sk]!)\"")
                }
                sectionBlocks.append(sec.joined(separator: "\n"))
            } else {
                topLines.append("\(key) = \"\(val)\"")
            }
        }
        return (topLines + [""] + sectionBlocks).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - 4. 3D Printer G-Code Toolpath Lab (.gcode)

    static func parseGCode(from text: String) -> StudioGCodeSummary {
        var layers: [StudioGCodeLayer] = []
        var currentSegments: [StudioGCodeSegment] = []
        var curX = 0.0, curY = 0.0, curZ = 0.0, curE = 0.0
        var relativeXYZ = false
        var relativeE = false
        var minX = Double.greatestFiniteMagnitude, maxX = -Double.greatestFiniteMagnitude
        var minY = Double.greatestFiniteMagnitude, maxY = -Double.greatestFiniteMagnitude
        var maxZ = 0.0
        var totalFilamentMM = 0.0
        var totalDistanceMM = 0.0
        var nozzleTemp: Int?
        var bedTemp: Int?
        var totalMoves = 0

        func flushLayer(z: Double) {
            if !currentSegments.isEmpty {
                layers.append(StudioGCodeLayer(id: layers.count + 1, zHeight: z, segments: currentSegments))
                currentSegments = []
            }
        }

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.split(separator: ";", maxSplits: 1).first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
            if line.isEmpty { continue }
            let tokens = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard let cmd = tokens.first?.uppercased() else { continue }

            switch cmd {
            case "G90": relativeXYZ = false
            case "G91": relativeXYZ = true
            case "M82": relativeE = false
            case "M83": relativeE = true
            case "G92":
                for tok in tokens.dropFirst() {
                    if tok.hasPrefix("E") || tok.hasPrefix("e"), let v = Double(tok.dropFirst()) { curE = v }
                }
            case "M104", "M109":
                for tok in tokens.dropFirst() {
                    if tok.hasPrefix("S") || tok.hasPrefix("s"), let v = Double(tok.dropFirst()), v > 0 { nozzleTemp = Int(v) }
                }
            case "M140", "M190":
                for tok in tokens.dropFirst() {
                    if tok.hasPrefix("S") || tok.hasPrefix("s"), let v = Double(tok.dropFirst()), v > 0 { bedTemp = Int(v) }
                }
            case "G0", "G1":
                var nextX = curX
                var nextY = curY
                var nextZ = curZ
                var nextE = curE
                var hasXY = false
                var hasZ = false
                var hasE = false

                for tok in tokens.dropFirst() {
                    guard let firstChar = tok.first, let val = Double(tok.dropFirst()) else { continue }
                    switch firstChar.uppercased() {
                    case "X": nextX = relativeXYZ ? curX + val : val; hasXY = true
                    case "Y": nextY = relativeXYZ ? curY + val : val; hasXY = true
                    case "Z": nextZ = relativeXYZ ? curZ + val : val; hasZ = true
                    case "E": nextE = relativeE ? curE + val : val; hasE = true
                    default: break
                    }
                }

                if hasZ && abs(nextZ - curZ) > 0.01 && nextZ > curZ {
                    flushLayer(z: curZ)
                    curZ = nextZ
                    maxZ = max(maxZ, curZ)
                }

                let deltaE = hasE ? (nextE - curE) : 0
                let isExtrusion = cmd == "G1" && deltaE > 0.0001
                if deltaE > 0 { totalFilamentMM += deltaE }

                if hasXY {
                    let dist = hypot(nextX - curX, nextY - curY)
                    totalDistanceMM += dist
                    totalMoves += 1
                    if isExtrusion {
                        minX = min(minX, curX, nextX)
                        maxX = max(maxX, curX, nextX)
                        minY = min(minY, curY, nextY)
                        maxY = max(maxY, curY, nextY)
                    }
                    if currentSegments.count < 4500 {
                        currentSegments.append(StudioGCodeSegment(x1: curX, y1: curY, x2: nextX, y2: nextY, isExtrusion: isExtrusion))
                    }
                }
                curX = nextX
                curY = nextY
                curE = nextE
            default:
                break
            }
        }
        flushLayer(z: curZ)

        if minX == Double.greatestFiniteMagnitude {
            minX = 0; maxX = 100; minY = 0; maxY = 100
        }
        let filamentM = totalFilamentMM / 1000.0
        // Standard 1.75mm PLA density (~1.24 g/cm³ -> ~2.98 g per meter)
        let filamentG = filamentM * 2.98
        let estMinutes = max(1, Int((totalDistanceMM / 45.0) / 60.0))

        return StudioGCodeSummary(
            layers: layers,
            minX: minX,
            maxX: maxX,
            minY: minY,
            maxY: maxY,
            maxZ: maxZ,
            filamentMeters: filamentM,
            filamentGrams: filamentG,
            estimatedMinutes: estMinutes,
            nozzleTempC: nozzleTemp,
            bedTempC: bedTemp,
            totalMoves: totalMoves
        )
    }

    static func analyzeOrGenerateGCode(
        _ files: [URL],
        promptTopic: String?
    ) async throws -> StudioSolsticeEngineResult {
        if let gcodeURL = files.first(where: { ["gcode", "gco", "nc"].contains($0.pathExtension.lowercased()) }),
           let text = try? String(contentsOf: gcodeURL, encoding: .utf8), !text.isEmpty {
            let summary = parseGCode(from: text)
            let w = max(0, summary.maxX - summary.minX)
            let d = max(0, summary.maxY - summary.minY)
            let stats = String(
                format: "%d layers · %.1f×%.1f×%.1f mm · %.2fm (%.1fg) · ~%d min",
                summary.layers.count, w, d, summary.maxZ, summary.filamentMeters, summary.filamentGrams, summary.estimatedMinutes
            )
            return StudioSolsticeEngineResult(
                output: makeOutputFile(url: gcodeURL, displayFilename: gcodeURL.lastPathComponent),
                summaryText: stats,
                companionText: nil
            )
        }

        // Generate a clean 3D-printable calibration / geometric prism G-Code file
        let lines = generateCalibrationTowerGCode()
        let baseName = files.first?.deletingPathExtension().lastPathComponent ?? "StudioCalibration"
        let outURL = makeTempOutputURL(baseName: baseName, ext: "gcode")
        try lines.write(to: outURL, atomically: true, encoding: .utf8)
        let parsed = parseGCode(from: lines)

        return StudioSolsticeEngineResult(
            output: makeOutputFile(url: outURL, displayFilename: "\(baseName).gcode"),
            summaryText: String(
                format: "%d layers · %.2fm PLA (%.1fg) · Nozzle %d°C",
                parsed.layers.count, parsed.filamentMeters, parsed.filamentGrams, parsed.nozzleTempC ?? 210
            ),
            companionText: nil
        )
    }

    private static func generateCalibrationTowerGCode() -> String {
        var lines: [String] = [
            "; Generated by MyConverter Studio 3D Toolpath Lab",
            "G21 ; Millimeters",
            "G90 ; Absolute positioning",
            "M82 ; Absolute extrusion",
            "M104 S210 ; Nozzle 210C",
            "M140 S60 ; Bed 60C",
            "G28 ; Home"
        ]
        var e = 0.0
        let layerCount = 24
        let cx = 110.0, cy = 110.0
        for layer in 0..<layerCount {
            let z = Double(layer + 1) * 0.2
            lines.append(";LAYER:\(layer)")
            lines.append(String(format: "G0 Z%.2f F1200", z))
            let radius = 26.0 - Double(layer) * 0.35
            let sides = 6
            let angleOffset = Double(layer) * 0.08
            for i in 0...sides {
                let theta = angleOffset + (Double(i % sides) / Double(sides)) * 2.0 * .pi
                let x = cx + cos(theta) * radius
                let y = cy + sin(theta) * radius
                if i == 0 {
                    lines.append(String(format: "G0 X%.2f Y%.2f F3600", x, y))
                } else {
                    e += 0.95
                    lines.append(String(format: "G1 X%.2f Y%.2f E%.3f F1800", x, y, e))
                }
            }
            // Inner concentric ring
            let innerR = max(6.0, radius * 0.55)
            for i in 0...sides {
                let theta = -angleOffset + (Double(i % sides) / Double(sides)) * 2.0 * .pi
                let x = cx + cos(theta) * innerR
                let y = cy + sin(theta) * innerR
                if i == 0 {
                    lines.append(String(format: "G0 X%.2f Y%.2f F3600", x, y))
                } else {
                    e += 0.55
                    lines.append(String(format: "G1 X%.2f Y%.2f E%.3f F1800", x, y, e))
                }
            }
        }
        lines.append("M104 S0")
        lines.append("M140 S0")
        return lines.joined(separator: "\n")
    }

    // MARK: - 5. W3C Design Tokens & UI Theme Studio (.tokens.json)

    static func parseDesignTokens(from data: Data) -> StudioDesignTokenSystem? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let title = (root["$description"] as? String) ?? (root["name"] as? String) ?? "Design System"
        var colors: [StudioDesignColorToken] = []
        var typography: [StudioDesignTypeToken] = []
        var spacing: [StudioDesignSpacingToken] = []
        var radii: [StudioDesignSpacingToken] = []

        if let colorGroup = root["color"] as? [String: Any] {
            for key in colorGroup.keys.sorted() {
                if let entry = colorGroup[key] as? [String: Any],
                   let hex = (entry["$value"] as? String) ?? (entry["value"] as? String) {
                    let desc = (entry["$description"] as? String) ?? key.capitalized
                    colors.append(StudioDesignColorToken(id: key, name: key, hex: hex, role: key, description: desc))
                }
            }
        }
        if let typeGroup = root["typography"] as? [String: Any] {
            for key in typeGroup.keys.sorted() {
                if let entry = typeGroup[key] as? [String: Any],
                   let val = entry["$value"] as? [String: Any] {
                    let size = (val["fontSize"] as? NSNumber)?.doubleValue ?? 16
                    let weight = (val["fontWeight"] as? String) ?? "regular"
                    typography.append(StudioDesignTypeToken(id: key, name: key, sizePt: size, weight: weight))
                }
            }
            typography.sort { $0.sizePt > $1.sizePt }
        }
        if let spaceGroup = root["spacing"] as? [String: Any] {
            for key in spaceGroup.keys.sorted() {
                if let entry = spaceGroup[key] as? [String: Any],
                   let num = (entry["$value"] as? NSNumber)?.doubleValue {
                    spacing.append(StudioDesignSpacingToken(id: key, name: key, valuePt: num))
                }
            }
            spacing.sort { $0.valuePt < $1.valuePt }
        }
        if let radGroup = root["radius"] as? [String: Any] {
            for key in radGroup.keys.sorted() {
                if let entry = radGroup[key] as? [String: Any],
                   let num = (entry["$value"] as? NSNumber)?.doubleValue {
                    radii.append(StudioDesignSpacingToken(id: key, name: key, valuePt: num))
                }
            }
            radii.sort { $0.valuePt < $1.valuePt }
        }

        guard !colors.isEmpty || !typography.isEmpty else { return nil }
        return StudioDesignTokenSystem(title: title, colors: colors, typography: typography, spacing: spacing, radii: radii)
    }

    static func extractOrGenerateDesignTokens(
        _ files: [URL],
        targetFormat: String,
        promptTopic: String?
    ) async throws -> StudioSolsticeEngineResult {
        // Check if input is already .tokens.json and user wants SwiftUI or CSS export
        if let existing = files.first(where: { $0.lastPathComponent.lowercased().hasSuffix(".tokens.json") }),
           let data = try? Data(contentsOf: existing),
           let system = parseDesignTokens(from: data) {
            if targetFormat.lowercased() == "css" {
                let css = exportDesignTokensToCSS(system)
                let base = existing.deletingPathExtension().deletingPathExtension().lastPathComponent
                let outURL = makeTempOutputURL(baseName: base, ext: "css")
                try css.write(to: outURL, atomically: true, encoding: .utf8)
                return StudioSolsticeEngineResult(
                    output: makeOutputFile(url: outURL, displayFilename: "\(base).css"),
                    summaryText: String(localized: "Exported \(system.colors.count) color tokens to CSS Variables."),
                    companionText: nil
                )
            } else if targetFormat.lowercased() == "swift" {
                let swiftCode = exportDesignTokensToSwiftUI(system)
                let base = existing.deletingPathExtension().deletingPathExtension().lastPathComponent
                let outURL = makeTempOutputURL(baseName: "\(base)Theme", ext: "swift")
                try swiftCode.write(to: outURL, atomically: true, encoding: .utf8)
                return StudioSolsticeEngineResult(
                    output: makeOutputFile(url: outURL, displayFilename: "\(base)Theme.swift"),
                    summaryText: String(localized: "Exported \(system.colors.count) color tokens to SwiftUI Theme."),
                    companionText: nil
                )
            }
        }

        // Extract dominant palette from attached image using CoreImage/CGContext sampling
        var hexPalette: [String] = []
        if let imgURL = files.first(where: { ContentViewModelSupport.isImageInputURL($0) }) {
            hexPalette = extractDominantHexColors(from: imgURL, count: 6)
        }
        if hexPalette.isEmpty {
            hexPalette = await synthesizeBrandPalette(topic: promptTopic)
        }

        let roles = [
            ("primary", "Primary interactive accent"),
            ("secondary", "Secondary highlight & gradient partner"),
            ("accent", "Expressive badge & focus highlight"),
            ("surface", "Elevated glass card background"),
            ("canvas", "Base application backdrop"),
            ("ink", "High-contrast primary typography")
        ]

        var colorDict: [String: Any] = [:]
        for (idx, (role, desc)) in roles.enumerated() {
            let hex = idx < hexPalette.count ? hexPalette[idx] : "#2563EB"
            colorDict[role] = [
                "$type": "color",
                "$value": hex,
                "$description": desc
            ]
        }

        let tokenJSON: [String: Any] = [
            "$schema": "https://tr.designtokens.org/format/",
            "$description": promptTopic?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                ? String(promptTopic!.prefix(42))
                : (files.first?.deletingPathExtension().lastPathComponent ?? "Liquid Glass Theme"),
            "color": colorDict,
            "typography": [
                "display": ["$type": "typography", "$value": ["fontSize": 32, "fontWeight": "bold"]],
                "title": ["$type": "typography", "$value": ["fontSize": 22, "fontWeight": "semibold"]],
                "body": ["$type": "typography", "$value": ["fontSize": 16, "fontWeight": "regular"]],
                "caption": ["$type": "typography", "$value": ["fontSize": 12, "fontWeight": "medium"]]
            ],
            "spacing": [
                "xs": ["$type": "dimension", "$value": 4],
                "sm": ["$type": "dimension", "$value": 8],
                "md": ["$type": "dimension", "$value": 16],
                "lg": ["$type": "dimension", "$value": 24],
                "xl": ["$type": "dimension", "$value": 36]
            ],
            "radius": [
                "sm": ["$type": "dimension", "$value": 8],
                "md": ["$type": "dimension", "$value": 16],
                "lg": ["$type": "dimension", "$value": 24]
            ]
        ]

        let data = try JSONSerialization.data(withJSONObject: tokenJSON, options: [.prettyPrinted, .sortedKeys])
        let baseName = files.first?.deletingPathExtension().lastPathComponent ?? "StudioTheme"
        let outURL = makeTempOutputURL(baseName: baseName, ext: "tokens.json")
        try data.write(to: outURL, options: .atomic)

        return StudioSolsticeEngineResult(
            output: makeOutputFile(url: outURL, displayFilename: "\(baseName).tokens.json"),
            summaryText: String(localized: "W3C Design Tokens · \(roles.count) colors · 4 type styles · 5 spacing steps"),
            companionText: nil
        )
    }

    static func exportDesignTokensToCSS(_ system: StudioDesignTokenSystem) -> String {
        var lines = [":root {"]
        for c in system.colors {
            lines.append("  --color-\(c.name): \(c.hex);")
        }
        for s in system.spacing {
            lines.append("  --space-\(s.name): \(Int(s.valuePt))px;")
        }
        for r in system.radii {
            lines.append("  --radius-\(r.name): \(Int(r.valuePt))px;")
        }
        lines.append("}")
        return lines.joined(separator: "\n")
    }

    static func exportDesignTokensToSwiftUI(_ system: StudioDesignTokenSystem) -> String {
        var lines = [
            "import SwiftUI",
            "",
            "enum StudioGeneratedTheme {"
        ]
        for c in system.colors {
            let clean = c.hex.replacingOccurrences(of: "#", with: "")
            let val = UInt64(clean, radix: 16) ?? 0x2563EB
            let r = Double((val >> 16) & 0xFF) / 255.0
            let g = Double((val >> 8) & 0xFF) / 255.0
            let b = Double(val & 0xFF) / 255.0
            lines.append(String(format: "    static let %@ = Color(red: %.3f, green: %.3f, blue: %.3f) // %@", c.name, r, g, b, c.hex))
        }
        lines.append("}")
        return lines.joined(separator: "\n")
    }

    private static func extractDominantHexColors(from url: URL, count: Int) -> [String] {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            return []
        }
        let dim = 24
        var pixels = [UInt8](repeating: 0, count: dim * dim * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixels,
            width: dim,
            height: dim,
            bitsPerComponent: 8,
            bytesPerRow: dim * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return [] }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: dim, height: dim))

        // Quantize into 4-bit buckets and sort by frequency + vibrancy diversity
        var buckets: [Int: (r: Int, g: Int, b: Int, count: Int)] = [:]
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let a = Int(pixels[i + 3])
            if a < 120 { continue }
            let r = Int(pixels[i]), g = Int(pixels[i + 1]), b = Int(pixels[i + 2])
            let key = ((r >> 4) << 8) | ((g >> 4) << 4) | (b >> 4)
            var entry = buckets[key] ?? (0, 0, 0, 0)
            entry.r += r; entry.g += g; entry.b += b; entry.count += 1
            buckets[key] = entry
        }

        let sorted = buckets.values.sorted { $0.count > $1.count }
        var picked: [(r: Int, g: Int, b: Int)] = []
        for b in sorted {
            let avg = (b.r / b.count, b.g / b.count, b.b / b.count)
            let tooClose = picked.contains { p in
                abs(p.r - avg.0) + abs(p.g - avg.1) + abs(p.b - avg.2) < 72
            }
            if !tooClose {
                picked.append(avg)
                if picked.count >= count { break }
            }
        }
        return picked.map { String(format: "#%02X%02X%02X", $0.r, $0.g, $0.b) }
    }

    private static func synthesizeBrandPalette(topic: String?) async -> [String] {
        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability,
           let topic, !topic.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            do {
                let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(
                    instructions: "Return exactly 6 harmonious hex colors (#RRGGBB) separated by commas for a UI design system: primary, secondary, accent, surface, canvas, ink. Output ONLY the 6 hex codes."
                )
                let reply = try await session.respond(to: topic)
                let regex = try NSRegularExpression(pattern: "#[0-9A-Fa-f]{6}")
                let range = NSRange(reply.content.startIndex..<reply.content.endIndex, in: reply.content)
                let matches = regex.matches(in: reply.content, range: range).compactMap {
                    Range($0.range, in: reply.content).map { String(reply.content[$0]).uppercased() }
                }
                if matches.count >= 4 {
                    return Array(matches.prefix(6))
                }
            } catch {
                // Fall back to curated Liquid Glass palette
            }
        }
        #endif
        return ["#2563EB", "#06B6D4", "#F43F5E", "#F8FAFC", "#EFF6FF", "#0F172A"]
    }
}
