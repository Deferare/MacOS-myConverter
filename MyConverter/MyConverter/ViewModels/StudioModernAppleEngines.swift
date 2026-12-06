import AppIntents
import AVFoundation
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import NaturalLanguage
import PDFKit
import UniformTypeIdentifiers
import Vision
#if canImport(FoundationModels)
import FoundationModels
#endif
#if canImport(ImagePlayground)
import ImagePlayground
#endif
#if canImport(Translation)
import Translation
#endif

// MARK: - Modern Apple Framework Studio Engines (Vision 26 Documents, Translation Batch, ImagePlayground, FoundationModels Content Tagging)

nonisolated enum StudioModernAppleEngineError: LocalizedError {
    case emptyDocument
    case imagePlaygroundUnavailable
    case imagePlaygroundFailed(String)
    case translationUnavailable
    case contentTaggingUnavailable

    var errorDescription: String? {
        switch self {
        case .emptyDocument:
            String(localized: "No readable text, table, or document structure was detected.")
        case .imagePlaygroundUnavailable:
            String(localized: "Apple Intelligence Image Playground is not available on this device.")
        case .imagePlaygroundFailed(let detail):
            detail.isEmpty
                ? String(localized: "Could not generate an Image Playground image for this prompt.")
                : detail
        case .translationUnavailable:
            String(localized: "Could not translate this file on-device. Download the language pack in Settings or enable Apple Intelligence.")
        case .contentTaggingUnavailable:
            String(localized: "On-device Apple Intelligence content tagging is unavailable on this device.")
        }
    }
}

#if canImport(FoundationModels)
@Generable(description: "Structured semantic tags, category, and Finder/Spotlight keywords extracted from content.")
fileprivate struct GenerableContentTaxonomy {
    @Guide(description: "Concise document or media category (e.g., Contract, Lecture Notes, Meeting Minutes, Receipt, Technical Guide, Creative Story, Product Photo).")
    var category: String

    @Guide(description: "3 to 6 high-signal topic tags.")
    var topics: [String]

    @Guide(description: "3 to 6 concise keywords suitable for Finder & Spotlight search.")
    var keywords: [String]

    @Guide(description: "One-line summary of the content's main subject.")
    var oneLineOverview: String
}

@Generable(description: "Ultra-compact semantic document domain tags for pre-typing prompt ranking.")
fileprivate struct GenerableLightweightTopicTags {
    @Guide(description: "1 to 3 broad semantic domain tags from: contract, invoice, receipt, meeting, lecture, study, resume, code, data, article, recipe, travel, event, personal, finance, medical, legal, marketing, design, subtitle.")
    var domainTags: [String]
}

@Generable(description: "Structured data extracted from a receipt, invoice, form, ticket, or document.")
fileprivate struct GenerableStructuredDocumentData {
    @Guide(description: "Document kind such as Receipt, Invoice, Form, Ticket, Business Card, Contract, or Table.")
    var documentType: String

    @Guide(description: "Concise document title or merchant/issuer name.")
    var title: String

    @Guide(description: "Primary date found in the document if present (YYYY-MM-DD or original string).")
    var date: String?

    @Guide(description: "Total amount or primary numeric figure if present (e.g., $42.50, ₩35,000).")
    var totalAmount: String?

    @Guide(description: "One-sentence executive summary of the document.")
    var summary: String

    @Guide(description: "Up to 10 key-value pairs formatted as 'Key: Value' (e.g., 'Invoice #: INV-204', 'Phone: 010-1234-5678').")
    var keyValueFields: [String]

    @Guide(description: "Up to 12 itemized entries or rows formatted concisely (e.g., 'Americano x2 — 9,000 KRW').")
    var lineItems: [String]
}

@Generable(description: "Timestamped media chapters, executive summary, and action items from an audio or video transcript.")
fileprivate struct GenerableMediaChaptersBrief {
    @Guide(description: "Concise title summarizing the recording or video.")
    var title: String

    @Guide(description: "2 to 3 sentence executive summary.")
    var summary: String

    @Guide(description: "3 to 8 chronological chapter markers formatted strictly as 'MM:SS Chapter Title' (e.g., '00:00 Intro & Goals', '01:42 Product Demo').")
    var chapters: [String]

    @Guide(description: "Up to 6 concrete key takeaways or action items.")
    var highlights: [String]
}

@Generable(description: "Structured multi-document comparison report highlighting differences, similarities, and recommendations.")
fileprivate struct GenerableDocumentComparison {
    @Guide(description: "Concise comparison headline.")
    var headline: String

    @Guide(description: "2 sentence executive verdict summarizing how the documents differ.")
    var verdict: String

    @Guide(description: "Up to 8 concrete differences formatted as 'Topic: Doc A vs Doc B'.")
    var keyDifferences: [String]

    @Guide(description: "Up to 5 shared terms, agreements, or similarities.")
    var similarities: [String]

    @Guide(description: "Up to 4 practical recommendations or next steps.")
    var recommendations: [String]
}

@Generable(description: "Structured document risk audit, deadlines, obligations, and action checklist.")
fileprivate struct GenerableDocumentAudit {
    @Guide(description: "Document kind and title (e.g., Service Agreement, Lease Contract, Policy Update).")
    var documentTitle: String

    @Guide(description: "Overall risk level: Low, Medium, or High.")
    var riskLevel: String

    @Guide(description: "2 sentence executive overview.")
    var overview: String

    @Guide(description: "Up to 6 potential risks, caveats, or clauses needing attention.")
    var risks: [String]

    @Guide(description: "Up to 6 important dates, deadlines, or numeric terms.")
    var keyDatesAndTerms: [String]

    @Guide(description: "Up to 6 concrete next action items.")
    var actionItems: [String]
}

@Generable(description: "Ready-to-send professional email or share message drafted from an attached file.")
fileprivate struct GenerableShareDraft {
    @Guide(description: "Clear, concise email subject line (max 12 words).")
    var subject: String

    @Guide(description: "Concise 2 to 4 sentence email or message body ready to send.")
    var body: String

    @Guide(description: "Up to 5 short bulleted key points or highlights to attach in the message.")
    var keyPoints: [String]

    @Guide(description: "Suggested polite closing / call-to-action sentence.")
    var callToAction: String
}
#endif

nonisolated enum StudioModernAppleEngines {
    // MARK: - 145. Vision iOS 26 / macOS 26 Structured Document Recognition -> Clean Markdown

    /// Uses Apple Vision's native `RecognizeDocumentsRequest` (`DocumentObservation`) to reconstruct
    /// titles, Markdown tables, bulleted/numbered lists, paragraphs, and embedded barcodes from
    /// document photos, screenshots, receipts, whiteboards, or scanned PDFs.
    static func convertDocumentToMarkdown(
        _ files: [IntentFile]
    ) async throws -> (output: StudioOutputFile, markdown: String, tableCount: Int, listCount: Int) {
        guard !files.isEmpty else {
            throw StudioModernAppleEngineError.emptyDocument
        }

        let ciContext = CIContext()
        var pageImages: [(label: String?, image: CGImage)] = []

        for file in files.prefix(6) {
            try Task.checkCancellation()
            let ext = URL(filePath: file.filename).pathExtension.lowercased()
            if ext == "pdf" {
                let rendered = try await StudioAdvancedEngines.renderPDFToImages(
                    file,
                    format: .jpeg,
                    scale: 2.0,
                    startPage: 1,
                    endPage: 8
                )
                defer {
                    for tmp in rendered { try? OutputPathUtilities.removeFileIfExists(at: tmp.url) }
                }
                for (idx, pageFile) in rendered.enumerated() {
                    if let cg = loadOrientedCGImage(from: pageFile.url, context: ciContext) {
                        let pageLabel = rendered.count > 1 ? String(localized: "Page \(idx + 1)") : nil
                        pageImages.append((pageLabel, cg))
                    }
                }
            } else {
                let src = try materialize(file, fallbackExtension: "png")
                defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }
                let loaded: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                    loadOrientedCGImage(from: src.url, context: ciContext)
                }
                if let loaded {
                    let fileLabel = files.count > 1 ? URL(filePath: file.filename).deletingPathExtension().lastPathComponent : nil
                    pageImages.append((fileLabel, loaded))
                }
            }
        }

        guard !pageImages.isEmpty else {
            throw StudioModernAppleEngineError.emptyDocument
        }

        var sections: [String] = []
        var totalTables = 0
        var totalLists = 0

        for entry in pageImages {
            try Task.checkCancellation()
            let (md, tables, lists) = await recognizeStructuredDocumentMarkdown(from: entry.image)
            guard !md.isEmpty else { continue }
            totalTables += tables
            totalLists += lists
            if let label = entry.label, !label.isEmpty {
                sections.append("## \(label)\n\n\(md)")
            } else {
                sections.append(md)
            }
        }

        let finalMarkdown = sections.joined(separator: "\n\n---\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !finalMarkdown.isEmpty else {
            throw StudioModernAppleEngineError.emptyDocument
        }

        let stem = safeStem(from: files[0].filename, fallback: "StructuredDocument")
        let outputFile = try StudioAdvancedEngines.saveTextDocument(
            title: "\(stem)_structured",
            content: finalMarkdown,
            fileExtension: "md"
        )
        return (outputFile, finalMarkdown, totalTables, totalLists)
    }

    /// Extracts true structured table rows directly via Vision's `RecognizeDocumentsRequest`
    /// (`DocumentObservation.Container.Table`), returning `nil` if no explicit table container is detected.
    static func extractNativeVisionTableRows(from cgImage: CGImage) async -> [[String]]? {
        let request = RecognizeDocumentsRequest()
        guard let observations = try? await request.perform(on: cgImage),
              !observations.isEmpty else {
            return nil
        }

        var collectedRows: [[String]] = []
        for obs in observations {
            for table in obs.document.tables {
                let gridRows = renderTableGrid(table)
                if !gridRows.isEmpty {
                    collectedRows.append(contentsOf: gridRows)
                }
            }
        }
        return collectedRows.isEmpty ? nil : collectedRows
    }

    /// Lightweight Vision document layout probe used by `StudioAttachmentSignalProber` to detect
    /// real tables and structured lists in document photos & screenshots before the user starts typing.
    static func probeDocumentLayoutSignals(from cgImage: CGImage) async -> (hasTable: Bool, hasList: Bool) {
        let request = RecognizeDocumentsRequest()
        guard let observations = try? await request.perform(on: cgImage),
              !observations.isEmpty else {
            return (false, false)
        }
        var hasTable = false
        var hasList = false
        for obs in observations {
            if !obs.document.tables.isEmpty { hasTable = true }
            if !obs.document.lists.isEmpty { hasList = true }
        }
        return (hasTable, hasList)
    }

    private static func renderTableGrid(_ table: DocumentObservation.Container.Table) -> [[String]] {
        var rows: [[String]] = []
        for rowCells in table.rows {
            let values = rowCells.map { cell -> String in
                cell.content.text.transcript
                    .replacingOccurrences(of: "\n", with: " ")
                    .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if values.contains(where: { !$0.isEmpty }) {
                rows.append(values)
            }
        }
        return rows
    }

    private static func recognizeStructuredDocumentMarkdown(from cgImage: CGImage) async -> (markdown: String, tableCount: Int, listCount: Int) {
        let docRequest = RecognizeDocumentsRequest()
        if let observations = try? await docRequest.perform(on: cgImage), !observations.isEmpty {
            var blocks: [String] = []
            var tableCount = 0
            var listCount = 0
            var renderedFragments = Set<String>()

            func normalizeKey(_ s: String) -> String {
                s.lowercased()
                    .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }

            for obs in observations {
                let doc = obs.document

                if let titleText = doc.title?.transcript.trimmingCharacters(in: .whitespacesAndNewlines), !titleText.isEmpty {
                    let cleanTitle = titleText.replacingOccurrences(of: "\n", with: " ")
                    blocks.append("# \(cleanTitle)")
                    renderedFragments.insert(normalizeKey(cleanTitle))
                }

                // Tables first — track all cell text so paragraphs don't duplicate table cells
                var tableBlocks: [String] = []
                for table in doc.tables {
                    let grid = renderTableGrid(table)
                    guard !grid.isEmpty else { continue }
                    tableCount += 1
                    let colCount = grid.map(\.count).max() ?? 1
                    let normalized = grid.map { r in
                        r.count >= colCount ? r : (r + Array(repeating: "", count: colCount - r.count))
                    }
                    for row in normalized {
                        for cell in row where !cell.isEmpty {
                            renderedFragments.insert(normalizeKey(cell))
                        }
                    }
                    var mdLines: [String] = []
                    if let header = normalized.first {
                        mdLines.append("| " + header.map { $0.replacingOccurrences(of: "|", with: "/") }.joined(separator: " | ") + " |")
                        mdLines.append("| " + Array(repeating: "---", count: colCount).joined(separator: " | ") + " |")
                        for bodyRow in normalized.dropFirst() {
                            mdLines.append("| " + bodyRow.map { $0.replacingOccurrences(of: "|", with: "/") }.joined(separator: " | ") + " |")
                        }
                    }
                    tableBlocks.append(mdLines.joined(separator: "\n"))
                }

                // Lists
                var listBlocks: [String] = []
                for list in doc.lists {
                    var itemLines: [String] = []
                    for item in list.items {
                        let body = item.content.text.transcript
                            .replacingOccurrences(of: "\n", with: " ")
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        let fallbackBody = item.itemString.trimmingCharacters(in: .whitespacesAndNewlines)
                        let resolved = body.isEmpty ? fallbackBody : body
                        guard !resolved.isEmpty else { continue }
                        let marker = item.markerString.trimmingCharacters(in: .whitespacesAndNewlines)
                        let prefix = marker.isEmpty ? "-" : (marker.allSatisfy(\.isNumber) ? "\(marker)." : "-")
                        itemLines.append("\(prefix) \(resolved)")
                        renderedFragments.insert(normalizeKey(resolved))
                    }
                    if !itemLines.isEmpty {
                        listCount += 1
                        listBlocks.append(itemLines.joined(separator: "\n"))
                    }
                }

                // Paragraphs (skipping exact duplicates already captured in title / tables / lists)
                for para in doc.paragraphs {
                    let text = para.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { continue }
                    let key = normalizeKey(text)
                    guard !renderedFragments.contains(key) else { continue }
                    renderedFragments.insert(key)
                    blocks.append(text)
                }

                blocks.append(contentsOf: listBlocks)
                blocks.append(contentsOf: tableBlocks)

                // Barcodes / QR codes embedded in the document
                let barcodePayloads = doc.barcodes
                    .compactMap { $0.payloadString?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                if !barcodePayloads.isEmpty {
                    let barcodeSection = "### Detected Codes\n" + barcodePayloads.map { "- `\($0)`" }.joined(separator: "\n")
                    blocks.append(barcodeSection)
                }

                // If structured containers were empty, preserve raw transcript
                if blocks.isEmpty {
                    let raw = doc.text.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !raw.isEmpty {
                        blocks.append(raw)
                    }
                }
            }

            let joined = blocks.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty {
                return (joined, tableCount, listCount)
            }
        }

        // Graceful fallback to standard Vision OCR
        var textReq = RecognizeTextRequest()
        textReq.recognitionLevel = .accurate
        textReq.automaticallyDetectsLanguage = true
        let fallbackLines = ((try? await textReq.perform(on: cgImage)) ?? [])
            .compactMap { $0.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return (fallbackLines.joined(separator: "\n"), 0, 0)
    }

    // MARK: - 146. On-Device Apple Translation Framework Batch Translator (SRT / VTT / Bilingual Subtitles / Markdown / PDF)

    struct ParsedSubtitleCue: Sendable {
        let index: Int
        let timeRangeLine: String
        let text: String
    }

    /// Translates an entire `.srt`/`.vtt` subtitle file (preserving 100% of timecodes, optionally producing
    /// dual-language bilingual subtitles), or translates a `.md`/`.txt`/`.pdf`/video/audio file on-device
    /// using Apple's native `Translation.TranslationSession(installedSource:target:)` batch API,
    /// with seamless fallback to on-device `FoundationModels` when a language pack is not yet downloaded.
    static func translateFileOnDevice(
        _ files: [IntentFile],
        targetLanguageCode: String,
        bilingualSubtitles: Bool = false,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, previewText: String, usedAppleTranslation: Bool, segmentCount: Int) {
        guard let firstFile = files.first else {
            throw StudioModernAppleEngineError.emptyDocument
        }

        let targetCode = normalizedTargetLanguageCode(from: targetLanguageCode)
        let ext = URL(filePath: firstFile.filename).pathExtension.lowercased()
        let stem = safeStem(from: firstFile.filename, fallback: "Translated")

        // Case A: Subtitle file (.srt / .vtt) OR Audio/Video file -> Bilingual or Translated SRT
        if ext == "srt" || ext == "vtt" || StudioWorkspaceModel.isVideoFile(firstFile) || StudioWorkspaceModel.isAudioFile(firstFile) {
            let rawSubtitleText: String
            let isVTT = (ext == "vtt")
            if ext == "srt" || ext == "vtt" {
                rawSubtitleText = try StudioAdvancedEngines.readTextFile(firstFile)
            } else {
                onSubProgress?(0.15)
                let srtIntent = GenerateVideoSubtitlesIntent()
                srtIntent.inputFile = firstFile
                let srtResult = try await srtIntent.perform()
                guard let srtFile = srtResult.value else {
                    throw StudioModernAppleEngineError.emptyDocument
                }
                rawSubtitleText = try StudioAdvancedEngines.readTextFile(srtFile)
                onSubProgress?(0.45)
            }

            let cues = parseSubtitleCues(from: rawSubtitleText)
            guard !cues.isEmpty else {
                throw StudioModernAppleEngineError.emptyDocument
            }

            let sourceSample = cues.prefix(12).map(\.text).joined(separator: " ")
            let (translatedTexts, usedApple) = try await translateSegmentsBatch(
                cues.map(\.text),
                sampleForLanguageDetection: sourceSample,
                targetLanguageCode: targetCode,
                onSubProgress: { frac in
                    onSubProgress?(0.45 + frac * 0.50)
                }
            )

            var rebuiltBlocks: [String] = []
            if isVTT && !bilingualSubtitles {
                rebuiltBlocks.append("WEBVTT")
            }
            for (idx, cue) in cues.enumerated() {
                let translated = idx < translatedTexts.count ? translatedTexts[idx] : cue.text
                let body: String
                if bilingualSubtitles && translated.caseInsensitiveCompare(cue.text) != .orderedSame {
                    body = "\(cue.text)\n\(translated)"
                } else {
                    body = translated
                }
                if isVTT && !bilingualSubtitles {
                    rebuiltBlocks.append("\(cue.timeRangeLine)\n\(body)")
                } else {
                    let srtRange = cue.timeRangeLine.replacingOccurrences(of: ".", with: ",")
                    rebuiltBlocks.append("\(idx + 1)\n\(srtRange)\n\(body)")
                }
            }

            let outExt = (isVTT && !bilingualSubtitles) ? "vtt" : "srt"
            let suffix = bilingualSubtitles ? "bilingual_\(targetCode)" : targetCode
            let finalSRT = rebuiltBlocks.joined(separator: "\n\n")
            let outputFile = try StudioAdvancedEngines.saveTextDocument(
                title: "\(stem)_\(suffix)",
                content: finalSRT,
                fileExtension: outExt
            )
            onSubProgress?(1.0)
            return (outputFile, finalSRT, usedApple, cues.count)
        }

        // Case B: PDF / Image (Vision OCR) / Markdown / Plain Text document
        let sourceText: String
        if ext == "pdf" {
            sourceText = try await StudioAdvancedEngines.extractPDFText(firstFile)
        } else if StudioWorkspaceModel.isImageFile(firstFile) {
            let mdRes = try await convertDocumentToMarkdown([firstFile])
            sourceText = mdRes.markdown
        } else {
            sourceText = try StudioAdvancedEngines.readTextFile(firstFile)
        }

        let trimmed = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw StudioModernAppleEngineError.emptyDocument
        }

        // Split cleanly by paragraphs while preserving Markdown headings & line breaks
        let paragraphs = trimmed
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let (translatedParagraphs, usedApple) = try await translateSegmentsBatch(
            paragraphs,
            sampleForLanguageDetection: String(trimmed.prefix(1_200)),
            targetLanguageCode: targetCode,
            onSubProgress: onSubProgress
        )

        let finalDoc = translatedParagraphs.joined(separator: "\n\n")
        let outExt = (ext == "txt") ? "txt" : "md"
        let outputFile = try StudioAdvancedEngines.saveTextDocument(
            title: "\(stem)_\(targetCode)",
            content: finalDoc,
            fileExtension: outExt
        )
        return (outputFile, finalDoc, usedApple, translatedParagraphs.count)
    }

    static func parseSubtitleCues(from text: String) -> [ParsedSubtitleCue] {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var cues: [ParsedSubtitleCue] = []
        var idx = 0
        while idx < lines.count {
            let line = lines[idx].trimmingCharacters(in: .whitespaces)
            if line.contains("-->") {
                var bodyLines: [String] = []
                var next = idx + 1
                while next < lines.count {
                    let body = lines[next].trimmingCharacters(in: .whitespaces)
                    if body.isEmpty || body.contains("-->") { break }
                    bodyLines.append(body)
                    next += 1
                }
                let joinedBody = bodyLines.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                if !joinedBody.isEmpty {
                    cues.append(ParsedSubtitleCue(index: cues.count + 1, timeRangeLine: line, text: joinedBody))
                }
                idx = next
            } else {
                idx += 1
            }
        }
        return cues
    }

    private static func translateSegmentsBatch(
        _ segments: [String],
        sampleForLanguageDetection: String,
        targetLanguageCode: String,
        onSubProgress: (@Sendable (Double) -> Void)?
    ) async throws -> (translated: [String], usedAppleTranslation: Bool) {
        guard !segments.isEmpty else { return ([], false) }

        #if canImport(Translation)
        // 1. Primary path: Native Apple Translation Framework (on-device Neural MT, zero token cap!)
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(sampleForLanguageDetection.prefix(1_000)))
        let detectedCode = recognizer.dominantLanguage?.rawValue ?? "en"
        let sourceLang = Locale.Language(identifier: detectedCode)
        let targetLang = Locale.Language(identifier: targetLanguageCode)

        let availability = LanguageAvailability()
        let status = await availability.status(from: sourceLang, to: targetLang)
        if status == .installed {
            var outputMap = Array(repeating: "", count: segments.count)
            let batchSize = 36
            var processed = 0

            for start in stride(from: 0, to: segments.count, by: batchSize) {
                try Task.checkCancellation()
                let end = min(start + batchSize, segments.count)
                let requests = (start..<end).map { idx in
                    TranslationSession.Request(sourceText: segments[idx], clientIdentifier: "\(idx)")
                }
                do {
                    let batchSession = TranslationSession(installedSource: sourceLang, target: targetLang)
                    for try await response in batchSession.translate(batch: requests) {
                        if let idStr = response.clientIdentifier, let idx = Int(idStr), idx >= 0, idx < outputMap.count {
                            outputMap[idx] = response.targetText
                        }
                    }
                } catch {
                    // Fall back to single-item calls within this batch if a malformed segment failed
                    for idx in start..<end {
                        if outputMap[idx].isEmpty {
                            let singleSession = TranslationSession(installedSource: sourceLang, target: targetLang)
                            if let resp = try? await singleSession.translate(segments[idx]) {
                                outputMap[idx] = resp.targetText
                            } else {
                                outputMap[idx] = segments[idx]
                            }
                        }
                    }
                }
                processed = end
                onSubProgress?(Double(processed) / Double(segments.count))
            }

            let finalized = outputMap.enumerated().map { idx, val in
                val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? segments[idx] : val
            }
            return (finalized, true)
        }
        #endif

        // 2. Seamless Fallback: On-Device Apple Intelligence (FoundationModels) chunked translation
        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            let targetDisplay = Locale(identifier: "en").localizedString(forIdentifier: targetLanguageCode) ?? targetLanguageCode
            var output = Array(repeating: "", count: segments.count)

            // Pack segments into lean <= 1,400-char batches so numbered alignment stays 100% accurate
            var batches: [[Int]] = []
            var currentBatch: [Int] = []
            var currentChars = 0
            for (idx, seg) in segments.enumerated() {
                if !currentBatch.isEmpty && (currentChars + seg.count > 1_400 || currentBatch.count >= 12) {
                    batches.append(currentBatch)
                    currentBatch = []
                    currentChars = 0
                }
                currentBatch.append(idx)
                currentChars += seg.count + 8
            }
            if !currentBatch.isEmpty { batches.append(currentBatch) }

            let instructions = """
            You are a precise translator. Translate each numbered item naturally into \(targetDisplay).
            Keep the exact same [N] numbering prefix for every item, one item per line, with no extra commentary.
            """

            for (batchIdx, indices) in batches.enumerated() {
                try Task.checkCancellation()
                let numberedInput = indices.enumerated().map { localIdx, globalIdx in
                    let singleLine = segments[globalIdx].replacingOccurrences(of: "\n", with: " ")
                    return "[\(localIdx + 1)] \(singleLine)"
                }.joined(separator: "\n")

                let session = LanguageModelSession(instructions: instructions)
                if let resp = try? await session.respond(
                    to: numberedInput,
                    options: GenerationOptions(samplingMode: .greedy)
                ) {
                    let lines = resp.content.components(separatedBy: .newlines)
                    for line in lines {
                        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard trimmed.hasPrefix("["),
                              let closeBracket = trimmed.firstIndex(of: "]") else { continue }
                        let numStr = String(trimmed[trimmed.index(after: trimmed.startIndex)..<closeBracket])
                        if let localNum = Int(numStr), localNum >= 1, localNum <= indices.count {
                            let translated = String(trimmed[trimmed.index(after: closeBracket)...])
                                .trimmingCharacters(in: .whitespacesAndNewlines)
                            if !translated.isEmpty {
                                output[indices[localNum - 1]] = translated
                            }
                        }
                    }
                }
                onSubProgress?(Double(batchIdx + 1) / Double(batches.count))
            }

            let finalized = output.enumerated().map { idx, val in
                val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? segments[idx] : val
            }
            return (finalized, false)
        }
        #endif

        throw StudioModernAppleEngineError.translationUnavailable
    }

    static func normalizedTargetLanguageCode(from raw: String) -> String {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.contains("korean") || lower.contains("한국어") || lower.contains("한글") || lower.hasPrefix("ko") { return "ko" }
        if lower.contains("english") || lower.contains("영어") || lower.contains("영문") || lower.hasPrefix("en") { return "en" }
        if lower.contains("japanese") || lower.contains("일본어") || lower.contains("일어") || lower.contains("日本語") || lower.hasPrefix("ja") { return "ja" }
        if lower.contains("traditional") || lower.contains("번체") || lower.contains("繁體") || lower.hasPrefix("zh-hant") || lower.hasPrefix("zh-tw") { return "zh-Hant" }
        if lower.contains("chinese") || lower.contains("중국어") || lower.contains("中文") || lower.hasPrefix("zh") { return "zh-Hans" }
        if lower.contains("spanish") || lower.contains("스페인어") || lower.contains("español") || lower.hasPrefix("es") { return "es" }
        if lower.contains("french") || lower.contains("프랑스어") || lower.contains("français") || lower.hasPrefix("fr") { return "fr" }
        if lower.contains("german") || lower.contains("독일어") || lower.contains("deutsch") || lower.hasPrefix("de") { return "de" }
        if lower.contains("italian") || lower.contains("이탈리아어") || lower.contains("italiano") || lower.hasPrefix("it") { return "it" }
        if lower.contains("portuguese") || lower.contains("포르투갈어") || lower.contains("português") || lower.hasPrefix("pt") { return "pt" }

        let appCode = (Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en").lowercased()
        return appCode.hasPrefix("ko") ? "en" : "ko"
    }

    // MARK: - 147. Apple Intelligence ImagePlayground.ImageCreator (AI Artwork & Photo Style Remix)

    /// Uses Apple's native on-device `ImagePlayground.ImageCreator` to generate original illustrations,
    /// animations, or sketches from a natural-language prompt — OR remix an attached photo into a new style.
    static func generateImagePlaygroundArt(
        prompt: String,
        style: String = "illustration",
        referenceImageFile: IntentFile? = nil
    ) async throws -> StudioOutputFile {
        #if canImport(ImagePlayground)
        let creator: ImageCreator
        do {
            creator = try await ImageCreator()
        } catch {
            throw StudioModernAppleEngineError.imagePlaygroundUnavailable
        }

        let styleLower = style.lowercased()
        let desiredStyle: ImagePlaygroundStyle
        if styleLower.contains("anim") || styleLower.contains("3d") || styleLower.contains("애니") {
            desiredStyle = .animation
        } else if styleLower.contains("sketch") || styleLower.contains("draw") || styleLower.contains("스케치") || styleLower.contains("연필") {
            desiredStyle = .sketch
        } else {
            desiredStyle = .illustration
        }

        let resolvedStyle = creator.availableStyles.contains(desiredStyle)
            ? desiredStyle
            : (creator.availableStyles.first ?? .illustration)

        var concepts: [ImagePlaygroundConcept] = []
        if let refFile = referenceImageFile {
            let src = try materialize(refFile, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }
            let ciContext = CIContext()
            let loadedCG: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                loadOrientedCGImage(from: src.url, context: ciContext)
            }
            if let loadedCG {
                concepts.append(.image(loadedCG))
            }
        }

        let cleanConcept = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanConcept.isEmpty {
            concepts.append(.text(String(cleanConcept.prefix(240))))
        } else if concepts.isEmpty {
            concepts.append(.text("Minimalist modern studio artwork"))
        }

        var generatedCG: CGImage?
        do {
            for try await created in creator.images(for: concepts, style: resolvedStyle, limit: 1) {
                try Task.checkCancellation()
                generatedCG = created.cgImage
                break
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw StudioModernAppleEngineError.imagePlaygroundFailed(error.localizedDescription)
        }

        guard let finalCG = generatedCG else {
            throw StudioModernAppleEngineError.imagePlaygroundFailed("")
        }

        let outputDir = try studioOutputDirectory()
        let stem = referenceImageFile.map { safeStem(from: $0.filename, fallback: "Artwork") } ?? "ImagePlayground"
        let destURL = outputDir.appending(
            path: "\(stem)_playground_\(UUID().uuidString.prefix(6)).png",
            directoryHint: .notDirectory
        )
        guard writeCGImage(finalCG, to: destURL, utType: .png) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        return makeOutputFile(url: destURL, filename: "\(stem)_artwork.png")
        #else
        throw StudioModernAppleEngineError.imagePlaygroundUnavailable
        #endif
    }

    // MARK: - 148. Apple Intelligence Content Tagging (`SystemLanguageModel(useCase: .contentTagging)`)

    /// Uses Apple's specialized on-device `SystemLanguageModel(useCase: .contentTagging)` adapter
    /// to extract high-signal topics, categories, and Finder/Spotlight tags from any attached file.
    static func tagContentWithAppleIntelligence(
        _ files: [IntentFile]
    ) async throws -> (report: String, tags: [String], topics: [String]) {
        #if canImport(FoundationModels)
        let taggingModel = SystemLanguageModel(useCase: .contentTagging)
        let resolvedModel: SystemLanguageModel
        if case .available = taggingModel.availability {
            resolvedModel = taggingModel
        } else if case .available = SystemLanguageModel.default.availability {
            resolvedModel = .default
        } else {
            throw StudioModernAppleEngineError.contentTaggingUnavailable
        }

        // Gather concise textual/visual signal from attached files
        var contentSnippets: [String] = []
        for file in files.prefix(4) {
            try Task.checkCancellation()
            let ext = URL(filePath: file.filename).pathExtension.lowercased()
            if ext == "pdf" {
                if let text = try? await StudioAdvancedEngines.extractPDFText(file, startPage: 1, endPage: 3), !text.isEmpty {
                    contentSnippets.append("[\(file.filename)]\n\(String(text.prefix(1_800)))")
                }
            } else if StudioWorkspaceModel.isTextDocumentFile(file) {
                if let text = try? StudioAdvancedEngines.readTextFile(file), !text.isEmpty {
                    contentSnippets.append("[\(file.filename)]\n\(String(text.prefix(1_800)))")
                }
            } else if StudioWorkspaceModel.isImageFile(file) {
                let scene = (try? await StudioAdvancedEngines.classifyImages([file])) ?? ""
                let md = (try? await convertDocumentToMarkdown([file]).markdown) ?? ""
                let combined = [scene, String(md.prefix(900))].filter { !$0.isEmpty }.joined(separator: "\n")
                if !combined.isEmpty {
                    contentSnippets.append("[\(file.filename)]\n\(combined)")
                }
            } else if StudioWorkspaceModel.isAudioFile(file) || StudioWorkspaceModel.isVideoFile(file) {
                let srtIntent = GenerateVideoSubtitlesIntent()
                srtIntent.inputFile = file
                if let srtRes = try? await srtIntent.perform(),
                   let srtFile = srtRes.value,
                   let srtText = try? StudioAdvancedEngines.readTextFile(srtFile), !srtText.isEmpty {
                    contentSnippets.append("[\(file.filename)]\n\(String(srtText.prefix(1_800)))")
                }
            }
        }

        let corpus = contentSnippets.joined(separator: "\n\n")
        guard !corpus.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw StudioModernAppleEngineError.emptyDocument
        }

        let appLang = Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en"
        let instructions = """
        Extract clean semantic category, topic tags, and search keywords for the provided content.
        Write values in language '\(appLang)'. Keep tags concise (1-3 words each).
        """
        let session = LanguageModelSession(model: resolvedModel, instructions: instructions)
        let response = try await session.respond(
            to: String(corpus.prefix(3_000)),
            generating: GenerableContentTaxonomy.self,
            options: GenerationOptions(samplingMode: .greedy)
        )
        let c = response.content

        let topics = c.topics.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let keywords = c.keywords.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let hashTags = Array(Set(topics + keywords)).prefix(8).map { tag -> String in
            let compact = tag.replacingOccurrences(of: " ", with: "")
            return compact.hasPrefix("#") ? compact : "#\(compact)"
        }

        var lines: [String] = []
        lines.append("**\(String(localized: "Category"))**: \(c.category)")
        if !c.oneLineOverview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("**\(String(localized: "Overview"))**: \(c.oneLineOverview)")
        }
        if !topics.isEmpty {
            lines.append("**\(String(localized: "Topics"))**: \(topics.joined(separator: " · "))")
        }
        if !keywords.isEmpty {
            lines.append("**\(String(localized: "Keywords"))**: \(keywords.joined(separator: ", "))")
        }
        if !hashTags.isEmpty {
            lines.append("**\(String(localized: "Tags"))**: \(hashTags.joined(separator: " "))")
        }
        return (lines.joined(separator: "\n"), hashTags, topics)
        #else
        throw StudioModernAppleEngineError.contentTaggingUnavailable
        #endif
    }

    /// Ultra-fast background topic tagger powered by Apple's specialized `SystemLanguageModel(useCase: .contentTagging)`
    /// used by `StudioAttachmentSignalProber` to understand unnamed PDFs & text documents before typing.
    static func inferLightweightTopicTags(from sampleText: String) async -> [String] {
        #if canImport(FoundationModels)
        let trimmed = sampleText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 40 else { return [] }
        let taggingModel = SystemLanguageModel(useCase: .contentTagging)
        guard case .available = taggingModel.availability else { return [] }
        let session = LanguageModelSession(
            model: taggingModel,
            instructions: "Classify the text into 1 to 3 broad English domain tags (e.g., contract, invoice, receipt, meeting, lecture, study, resume, code, data, article, event, finance, legal, marketing)."
        )
        guard let resp = try? await session.respond(
            to: String(trimmed.prefix(900)),
            generating: GenerableLightweightTopicTags.self,
            options: GenerationOptions(samplingMode: .greedy)
        ) else {
            return []
        }
        return resp.content.domainTags
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
        #else
        return []
        #endif
    }

    // MARK: - Lightweight Audio Acoustic Prober (Pre-Typing Signal Intelligence)

    /// Fast PCM acoustic probe on the first ~10 seconds of an audio file:
    /// detects quiet voice recordings, long leading silence, mono/stereo channel count, and lossless formats.
    static func probeAudioAcoustics(url: URL) async -> (isQuiet: Bool, hasLongLeadingSilence: Bool, isMono: Bool, isLossless: Bool) {
        let ext = url.pathExtension.lowercased()
        let isLossless = ["wav", "aiff", "aif", "flac", "alac", "caf"].contains(ext)

        return await SecurityScopedResourceAccess.withAccess(to: url) {
            let asset = AVURLAsset(url: url)
            guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
                  let reader = try? AVAssetReader(asset: asset) else {
                return (false, false, false, isLossless)
            }

            let descriptions = (try? await track.load(.formatDescriptions)) ?? []
            var channelCount = 2
            if let desc = descriptions.first,
               let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee {
                channelCount = Int(asbd.mChannelsPerFrame)
            }

            let probeDuration = CMTime(seconds: 10.0, preferredTimescale: 600)
            reader.timeRange = CMTimeRange(start: .zero, duration: probeDuration)
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsNonInterleaved: false,
                AVSampleRateKey: 16_000,
                AVNumberOfChannelsKey: 1
            ]
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
            guard reader.canAdd(output) else {
                return (false, false, channelCount == 1, isLossless)
            }
            reader.add(output)
            reader.startReading()

            var sumSquares: Double = 0
            var totalSamples = 0
            var firstNonSilentSample: Int? = nil
            let silenceThreshold: Float = 0.015 // ~ -36 dBFS

            while let buffer = output.copyNextSampleBuffer() {
                if Task.isCancelled { break }
                guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
                let length = CMBlockBufferGetDataLength(block)
                var data = Data(count: length)
                data.withUnsafeMutableBytes { raw in
                    if let base = raw.baseAddress {
                        _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: base)
                    }
                }
                data.withUnsafeBytes { raw in
                    let ptr = raw.bindMemory(to: Int16.self)
                    for i in stride(from: 0, to: ptr.count, by: 4) {
                        let sample = Float(ptr[i]) / Float(Int16.max)
                        let absSample = abs(sample)
                        sumSquares += Double(sample * sample)
                        if firstNonSilentSample == nil && absSample >= silenceThreshold {
                            firstNonSilentSample = totalSamples * 4
                        }
                        totalSamples += 1
                    }
                }
                if totalSamples >= 40_000 { break }
            }

            guard totalSamples > 0 else {
                return (false, false, channelCount == 1, isLossless)
            }

            let rms = sqrt(sumSquares / Double(totalSamples))
            let rmsDB = rms > 0.000001 ? 20.0 * log10(rms) : -90.0
            let isQuiet = rmsDB < -26.0
            let leadingSilenceSec = Double(firstNonSilentSample ?? (totalSamples * 4)) / 16_000.0
            let hasLongLeadingSilence = leadingSilenceSec >= 1.8
            return (isQuiet, hasLongLeadingSilence, channelCount == 1, isLossless)
        }
    }

    // MARK: - 149. Vision 26 + FoundationModels Structured Document -> JSON Extractor

    /// Extracts receipts, invoices, forms, tickets, or structured documents from photos/PDFs/text
    /// into a clean, schema-validated `.json` file (opening in the interactive JSON Tree Inspector)
    /// using Vision `RecognizeDocumentsRequest` + on-device `FoundationModels` `@Generable`.
    static func extractStructuredDocumentJSON(
        _ files: [IntentFile]
    ) async throws -> (output: StudioOutputFile, report: String, fieldCount: Int) {
        guard let firstFile = files.first else {
            throw StudioModernAppleEngineError.emptyDocument
        }
        let ext = URL(filePath: firstFile.filename).pathExtension.lowercased()
        let stem = safeStem(from: firstFile.filename, fallback: "StructuredData")

        let sourceText: String
        if StudioWorkspaceModel.isImageFile(firstFile) {
            let mdRes = try await convertDocumentToMarkdown(files)
            sourceText = mdRes.markdown
        } else if ext == "pdf" {
            let rawPDF = (try? await StudioAdvancedEngines.extractPDFText(firstFile, startPage: 1, endPage: 5)) ?? ""
            if rawPDF.trimmingCharacters(in: .whitespacesAndNewlines).count >= 40 {
                sourceText = rawPDF
            } else {
                let mdRes = try await convertDocumentToMarkdown([firstFile])
                sourceText = mdRes.markdown
            }
        } else {
            sourceText = try StudioAdvancedEngines.readTextFile(firstFile)
        }

        let trimmed = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw StudioModernAppleEngineError.emptyDocument
        }

        var jsonPayload: [String: Any] = [
            "sourceFile": firstFile.filename
        ]
        var reportLines: [String] = []
        var fieldCount = 0

        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            let appLang = Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en"
            let instructions = """
            Extract clean, accurate structured fields from the provided document text (receipt, invoice, form, ticket, or table).
            Preserve exact numbers, dates, currencies, and proper nouns verbatim. Write descriptive labels in '\(appLang)'.
            """
            let session = LanguageModelSession(instructions: instructions)
            if let resp = try? await session.respond(
                to: String(trimmed.prefix(3_200)),
                generating: GenerableStructuredDocumentData.self,
                options: GenerationOptions(samplingMode: .greedy)
            ) {
                let c = resp.content
                jsonPayload["documentType"] = c.documentType
                jsonPayload["title"] = c.title
                if let d = c.date?.trimmingCharacters(in: .whitespacesAndNewlines), !d.isEmpty {
                    jsonPayload["date"] = d
                }
                if let total = c.totalAmount?.trimmingCharacters(in: .whitespacesAndNewlines), !total.isEmpty {
                    jsonPayload["totalAmount"] = total
                }
                jsonPayload["summary"] = c.summary

                var kvDict: [String: String] = [:]
                for entry in c.keyValueFields {
                    if let colon = entry.firstIndex(of: ":") {
                        let k = String(entry[..<colon]).trimmingCharacters(in: .whitespacesAndNewlines)
                        let v = String(entry[entry.index(after: colon)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !k.isEmpty && !v.isEmpty { kvDict[k] = v }
                    }
                }
                if !kvDict.isEmpty {
                    jsonPayload["fields"] = kvDict
                    fieldCount += kvDict.count
                }
                let cleanItems = c.lineItems.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                if !cleanItems.isEmpty {
                    jsonPayload["lineItems"] = cleanItems
                    fieldCount += cleanItems.count
                }

                reportLines.append("**\(c.documentType)**: \(c.title)")
                if let d = c.date, !d.isEmpty { reportLines.append("**\(String(localized: "Date"))**: \(d)") }
                if let total = c.totalAmount, !total.isEmpty { reportLines.append("**\(String(localized: "Total"))**: \(total)") }
                if !c.summary.isEmpty { reportLines.append(c.summary) }
            }
        }
        #endif

        // Deterministic key:value fallback when Apple Intelligence is unavailable
        if reportLines.isEmpty {
            var fallbackFields: [String: String] = [:]
            var linesList: [String] = []
            for rawLine in trimmed.components(separatedBy: .newlines) {
                let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !line.isEmpty else { continue }
                if let colon = line.firstIndex(of: ":"), line.distance(from: line.startIndex, to: colon) <= 28 {
                    let k = String(line[..<colon]).trimmingCharacters(in: .whitespacesAndNewlines)
                    let v = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !k.isEmpty && !v.isEmpty {
                        fallbackFields[k] = v
                        continue
                    }
                }
                if linesList.count < 24 { linesList.append(line) }
            }
            jsonPayload["fields"] = fallbackFields
            jsonPayload["lines"] = linesList
            fieldCount = fallbackFields.count + linesList.count
            reportLines.append(String(localized: "Extracted \(fieldCount) structured field(s) into JSON."))
        }

        let jsonData = try JSONSerialization.data(withJSONObject: jsonPayload, options: [.prettyPrinted, .sortedKeys])
        let jsonString = String(data: jsonData, encoding: .utf8) ?? "{}"
        let outputFile = try StudioAdvancedEngines.saveTextDocument(
            title: "\(stem)_data",
            content: jsonString,
            fileExtension: "json"
        )
        return (outputFile, reportLines.joined(separator: "\n"), max(fieldCount, 1))
    }

    // MARK: - 150. Speech + FoundationModels Timestamped Media Chapters & Brief

    /// Transcribes spoken audio or video (or parses an attached `.srt`/`.vtt`) and uses on-device
    /// Apple Intelligence (`FoundationModels`) to generate clickable YouTube/Podcast chapter markers,
    /// an executive summary, and concrete takeaways saved as Markdown.
    static func generateMediaChaptersAndBrief(
        _ files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, markdown: String, chapterCount: Int) {
        guard let firstFile = files.first else {
            throw StudioModernAppleEngineError.emptyDocument
        }
        let ext = URL(filePath: firstFile.filename).pathExtension.lowercased()
        let stem = safeStem(from: firstFile.filename, fallback: "MediaChapters")

        let rawSubtitleText: String
        if ext == "srt" || ext == "vtt" {
            rawSubtitleText = try StudioAdvancedEngines.readTextFile(firstFile)
            onSubProgress?(0.40)
        } else {
            onSubProgress?(0.15)
            let srtIntent = GenerateVideoSubtitlesIntent()
            srtIntent.inputFile = firstFile
            let srtRes = try await srtIntent.perform()
            guard let srtFile = srtRes.value else {
                throw StudioModernAppleEngineError.emptyDocument
            }
            rawSubtitleText = try StudioAdvancedEngines.readTextFile(srtFile)
            onSubProgress?(0.55)
        }

        let cues = parseSubtitleCues(from: rawSubtitleText)
        guard !cues.isEmpty else {
            throw StudioModernAppleEngineError.emptyDocument
        }

        let strideStep = max(1, cues.count / 48)
        let compactTimeline = stride(from: 0, to: cues.count, by: strideStep).map { idx -> String in
            let cue = cues[idx]
            let start = (cue.timeRangeLine.components(separatedBy: "-->").first ?? "00:00")
                .trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: ",", with: ".")
            let hhmmss = start.split(separator: ".").first.map(String.init) ?? start
            let compactClock = hhmmss.hasPrefix("00:") ? String(hhmmss.dropFirst(3)) : hhmmss
            return "[\(compactClock)] \(cue.text)"
        }.joined(separator: "\n")

        var mdSections: [String] = []
        var chapterCount = 0

        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            let appLang = Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en"
            let instructions = """
            Create YouTube/podcast-ready chronological chapter timestamps, an executive summary, and key takeaways from the timestamped transcript.
            Write all text naturally in '\(appLang)'. Every chapter MUST start with its exact MM:SS timestamp from the transcript (starting at 00:00).
            """
            let session = LanguageModelSession(instructions: instructions)
            if let resp = try? await session.respond(
                to: String(compactTimeline.prefix(3_000)),
                generating: GenerableMediaChaptersBrief.self,
                options: GenerationOptions(samplingMode: .greedy)
            ) {
                let c = resp.content
                let cleanChapters = c.chapters.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                chapterCount = cleanChapters.count
                mdSections.append("# \(c.title)")
                if !c.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    mdSections.append(c.summary.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                if !cleanChapters.isEmpty {
                    mdSections.append("## \(String(localized: "Chapters"))\n" + cleanChapters.joined(separator: "\n"))
                }
                let cleanHighlights = c.highlights.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                if !cleanHighlights.isEmpty {
                    mdSections.append("## \(String(localized: "Key Takeaways"))\n" + cleanHighlights.map { "- \($0)" }.joined(separator: "\n"))
                }
            }
        }
        #endif

        if mdSections.isEmpty {
            let bucketCount = min(6, max(2, cues.count / 5))
            let step = max(1, cues.count / bucketCount)
            var fallbackChapters: [String] = []
            for i in stride(from: 0, to: cues.count, by: step).prefix(bucketCount) {
                let cue = cues[i]
                let start = (cue.timeRangeLine.components(separatedBy: "-->").first ?? "00:00")
                    .trimmingCharacters(in: .whitespaces)
                    .replacingOccurrences(of: ",", with: ".")
                let hhmmss = start.split(separator: ".").first.map(String.init) ?? start
                let compactClock = hhmmss.hasPrefix("00:") ? String(hhmmss.dropFirst(3)) : hhmmss
                let label = String(cue.text.prefix(46))
                fallbackChapters.append("\(compactClock) \(label)")
            }
            chapterCount = fallbackChapters.count
            mdSections.append("# \(stem)")
            mdSections.append("## \(String(localized: "Chapters"))\n" + fallbackChapters.joined(separator: "\n"))
        }

        let finalMD = mdSections.joined(separator: "\n\n")
        let outputFile = try StudioAdvancedEngines.saveTextDocument(
            title: "\(stem)_chapters",
            content: finalMD,
            fileExtension: "md"
        )
        onSubProgress?(1.0)
        return (outputFile, finalMD, max(chapterCount, 1))
    }

    // MARK: - 151. Vision Instance Mask + CoreImage Studio Lighting Backdrop

    /// Separates foreground subject(s) using Apple Vision's `VNGenerateForegroundInstanceMaskRequest`
    /// and composites them onto a radial studio-lit gradient backdrop with soft depth drop shadow.
    static func applyStudioPortraitBackdrop(
        _ files: [IntentFile],
        style: String = "studioGray"
    ) async throws -> [StudioOutputFile] {
        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext()
        var outputs: [StudioOutputFile] = []

        let styleLower = style.lowercased()
        let palette: (center: CIColor, edge: CIColor) = {
            if styleLower.contains("sunset") || styleLower.contains("warm") || styleLower.contains("선셋") || styleLower.contains("따뜻") {
                return (CIColor(red: 0.99, green: 0.72, blue: 0.50), CIColor(red: 0.72, green: 0.28, blue: 0.42))
            }
            if styleLower.contains("midnight") || styleLower.contains("dark") || styleLower.contains("다크") || styleLower.contains("미드나잇") {
                return (CIColor(red: 0.18, green: 0.21, blue: 0.30), CIColor(red: 0.05, green: 0.06, blue: 0.10))
            }
            if styleLower.contains("ocean") || styleLower.contains("blue") || styleLower.contains("블루") || styleLower.contains("오션") {
                return (CIColor(red: 0.62, green: 0.84, blue: 0.97), CIColor(red: 0.16, green: 0.42, blue: 0.76))
            }
            if styleLower.contains("white") || styleLower.contains("clean") || styleLower.contains("화이트") || styleLower.contains("흰") {
                return (CIColor(red: 1.0, green: 1.0, blue: 1.0), CIColor(red: 0.89, green: 0.91, blue: 0.94))
            }
            return (CIColor(red: 0.94, green: 0.94, blue: 0.96), CIColor(red: 0.74, green: 0.76, blue: 0.81))
        }()

        for file in files {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let loadedCG: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                loadOrientedCGImage(from: src.url, context: ciContext)
            }
            guard let cgImage = loadedCG else { continue }

            let baseCI = CIImage(cgImage: cgImage)
            let extent = baseCI.extent
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            let maskRequest = VNGenerateForegroundInstanceMaskRequest()
            try? handler.perform([maskRequest])
            guard let observation = maskRequest.results?.first,
                  !observation.allInstances.isEmpty,
                  let maskBuffer = try? observation.generateScaledMaskForImage(forInstances: observation.allInstances, from: handler) else {
                continue
            }

            let maskCI = CIImage(cvPixelBuffer: maskBuffer).cropped(to: extent)
            let center = CIVector(x: extent.midX, y: extent.midY * 1.12)
            let maxDim = max(extent.width, extent.height)
            let bgCI: CIImage
            if let radial = CIFilter(name: "CIRadialGradient") {
                radial.setValue(center, forKey: "inputCenter")
                radial.setValue(maxDim * 0.12, forKey: "inputRadius0")
                radial.setValue(maxDim * 0.82, forKey: "inputRadius1")
                radial.setValue(palette.center, forKey: "inputColor0")
                radial.setValue(palette.edge, forKey: "inputColor1")
                bgCI = (radial.outputImage ?? CIImage(color: palette.center)).cropped(to: extent)
            } else {
                bgCI = CIImage(color: palette.center).cropped(to: extent)
            }

            var compositeBG = bgCI
            if let shadowBlur = CIFilter(name: "CIGaussianBlur"),
               let shadowColor = CIFilter(name: "CIColorMatrix") {
                shadowBlur.setValue(maskCI.clampedToExtent(), forKey: kCIInputImageKey)
                shadowBlur.setValue(max(12.0, maxDim * 0.018), forKey: kCIInputRadiusKey)
                if let blurredMask = shadowBlur.outputImage?.cropped(to: extent) {
                    shadowColor.setValue(blurredMask, forKey: kCIInputImageKey)
                    shadowColor.setValue(CIVector(x: 0, y: 0, z: 0, w: 0), forKey: "inputRVector")
                    shadowColor.setValue(CIVector(x: 0, y: 0, z: 0, w: 0), forKey: "inputGVector")
                    shadowColor.setValue(CIVector(x: 0, y: 0, z: 0, w: 0), forKey: "inputBVector")
                    shadowColor.setValue(CIVector(x: 0.24, y: 0, z: 0, w: 0), forKey: "inputAVector")
                    if let softShadow = shadowColor.outputImage?.transformed(by: CGAffineTransform(translationX: 0, y: -maxDim * 0.012)).cropped(to: extent) {
                        compositeBG = softShadow.composited(over: bgCI)
                    }
                }
            }

            guard let blend = CIFilter(name: "CIBlendWithMask") else { continue }
            blend.setValue(baseCI, forKey: kCIInputImageKey)
            blend.setValue(compositeBG, forKey: kCIInputBackgroundImageKey)
            blend.setValue(maskCI, forKey: kCIInputMaskImageKey)
            guard let finalCI = blend.outputImage?.cropped(to: extent),
                  let finalCG = ciContext.createCGImage(finalCI, from: extent) else { continue }

            let stem = safeStem(from: file.filename, fallback: "StudioPortrait")
            let destURL = outputDir.appending(
                path: "\(stem)_studio_\(UUID().uuidString.prefix(6)).jpg",
                directoryHint: .notDirectory
            )
            if writeCGImage(finalCG, to: destURL, utType: .jpeg) {
                outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_studio.jpg"))
            }
        }

        guard !outputs.isEmpty else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        return outputs
    }

    // MARK: - 152. Vision 26 + FoundationModels Multi-Document Smart Comparison & Diff Report

    /// Extracts text from 2+ PDFs, document photos, screenshots, or text files using Vision 26
    /// `RecognizeDocumentsRequest` / PDFKit and synthesizes a structured comparison & diff report
    /// with on-device `FoundationModels` `@Generable`.
    static func compareDocumentsWithAI(
        _ files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, markdown: String, diffCount: Int) {
        guard files.count >= 2 else {
            throw StudioModernAppleEngineError.emptyDocument
        }

        var extractedDocs: [(name: String, text: String)] = []
        let targetFiles = Array(files.prefix(4))
        for (idx, file) in targetFiles.enumerated() {
            try Task.checkCancellation()
            let ext = URL(filePath: file.filename).pathExtension.lowercased()
            let text: String
            if ext == "pdf" {
                let raw = (try? await StudioAdvancedEngines.extractPDFText(file, startPage: 1, endPage: 5)) ?? ""
                if raw.trimmingCharacters(in: .whitespacesAndNewlines).count >= 40 {
                    text = raw
                } else {
                    text = (try? await convertDocumentToMarkdown([file]).markdown) ?? ""
                }
            } else if StudioWorkspaceModel.isImageFile(file) {
                text = (try? await convertDocumentToMarkdown([file]).markdown) ?? ""
            } else {
                text = (try? StudioAdvancedEngines.readTextFile(file)) ?? ""
            }
            let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty {
                extractedDocs.append((file.filename, cleaned))
            }
            onSubProgress?(0.15 + 0.45 * (Double(idx + 1) / Double(targetFiles.count)))
        }

        guard extractedDocs.count >= 2 else {
            throw StudioModernAppleEngineError.emptyDocument
        }

        var sections: [String] = []
        var diffCount = 0

        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            let appLang = Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en"
            let perDocBudget = max(700, 2_800 / extractedDocs.count)
            let corpus = extractedDocs.enumerated().map { idx, doc in
                "=== Document \(idx + 1): \(doc.name) ===\n\(String(doc.text.prefix(perDocBudget)))"
            }.joined(separator: "\n\n")

            let instructions = """
            Compare the provided documents carefully and highlight every concrete difference in numbers, dates, terms, scope, or clauses.
            Write all output naturally in '\(appLang)'. Be concise, factual, and scannable.
            """
            let session = LanguageModelSession(instructions: instructions)
            if let resp = try? await session.respond(
                to: corpus,
                generating: GenerableDocumentComparison.self,
                options: GenerationOptions(samplingMode: .greedy)
            ) {
                let c = resp.content
                let diffs = c.keyDifferences.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                let sims = c.similarities.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                let recs = c.recommendations.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                diffCount = diffs.count

                sections.append("# \(c.headline)")
                sections.append("**\(String(localized: "Documents"))**: \(extractedDocs.map(\.name).joined(separator: " vs "))")
                if !c.verdict.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    sections.append(c.verdict.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                if !diffs.isEmpty {
                    sections.append("## \(String(localized: "Key Differences")) (\(diffs.count))\n" + diffs.map { "- \($0)" }.joined(separator: "\n"))
                }
                if !sims.isEmpty {
                    sections.append("## \(String(localized: "Similarities"))\n" + sims.map { "- \($0)" }.joined(separator: "\n"))
                }
                if !recs.isEmpty {
                    sections.append("## \(String(localized: "Recommendations"))\n" + recs.map { "- \($0)" }.joined(separator: "\n"))
                }
            }
        }
        #endif

        if sections.isEmpty {
            let linesA = Set(extractedDocs[0].text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.count >= 4 })
            let linesB = Set(extractedDocs[1].text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.count >= 4 })
            let onlyA = Array(linesA.subtracting(linesB)).prefix(8)
            let onlyB = Array(linesB.subtracting(linesA)).prefix(8)
            diffCount = onlyA.count + onlyB.count
            sections.append("# \(String(localized: "Document Comparison"))")
            sections.append("**\(String(localized: "Documents"))**: \(extractedDocs[0].name) vs \(extractedDocs[1].name)")
            if !onlyA.isEmpty {
                sections.append("## Only in \(extractedDocs[0].name)\n" + onlyA.map { "- \($0)" }.joined(separator: "\n"))
            }
            if !onlyB.isEmpty {
                sections.append("## Only in \(extractedDocs[1].name)\n" + onlyB.map { "- \($0)" }.joined(separator: "\n"))
            }
        }

        let finalMD = sections.joined(separator: "\n\n")
        let stem = safeStem(from: extractedDocs[0].name, fallback: "Comparison")
        let outputFile = try StudioAdvancedEngines.saveTextDocument(
            title: "\(stem)_comparison",
            content: finalMD,
            fileExtension: "md"
        )
        onSubProgress?(1.0)
        return (outputFile, finalMD, max(diffCount, 1))
    }

    // MARK: - 153. Vision Instance Mask + CoreImage Selective Color Pop (Subject in Color, B&W Backdrop)

    /// Separates foreground subject(s) via `VNGenerateForegroundInstanceMaskRequest` and blends
    /// the vivid full-color subject over a crisp monochrome noir background with subtle vignette.
    static func applySelectiveColorPop(
        _ files: [IntentFile]
    ) async throws -> [StudioOutputFile] {
        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext()
        var outputs: [StudioOutputFile] = []

        for file in files {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let loadedCG: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                loadOrientedCGImage(from: src.url, context: ciContext)
            }
            guard let cgImage = loadedCG else { continue }

            let baseCI = CIImage(cgImage: cgImage)
            let extent = baseCI.extent
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            let maskRequest = VNGenerateForegroundInstanceMaskRequest()
            try? handler.perform([maskRequest])
            guard let observation = maskRequest.results?.first,
                  !observation.allInstances.isEmpty,
                  let maskBuffer = try? observation.generateScaledMaskForImage(forInstances: observation.allInstances, from: handler) else {
                continue
            }

            let maskCI = CIImage(cvPixelBuffer: maskBuffer).cropped(to: extent)
            var monoBG = baseCI
            if let noir = CIFilter(name: "CIPhotoEffectNoir") {
                noir.setValue(baseCI, forKey: kCIInputImageKey)
                monoBG = noir.outputImage?.cropped(to: extent) ?? baseCI
            }
            if let vignette = CIFilter(name: "CIVignette") {
                vignette.setValue(monoBG, forKey: kCIInputImageKey)
                vignette.setValue(0.85, forKey: kCIInputIntensityKey)
                vignette.setValue(1.8, forKey: kCIInputRadiusKey)
                monoBG = vignette.outputImage?.cropped(to: extent) ?? monoBG
            }

            var vividSubject = baseCI
            if let vibrance = CIFilter(name: "CIVibrance") {
                vibrance.setValue(baseCI, forKey: kCIInputImageKey)
                vibrance.setValue(0.28, forKey: "inputAmount")
                vividSubject = vibrance.outputImage?.cropped(to: extent) ?? baseCI
            }

            guard let blend = CIFilter(name: "CIBlendWithMask") else { continue }
            blend.setValue(vividSubject, forKey: kCIInputImageKey)
            blend.setValue(monoBG, forKey: kCIInputBackgroundImageKey)
            blend.setValue(maskCI, forKey: kCIInputMaskImageKey)
            guard let finalCI = blend.outputImage?.cropped(to: extent),
                  let finalCG = ciContext.createCGImage(finalCI, from: extent) else { continue }

            let stem = safeStem(from: file.filename, fallback: "ColorPop")
            let destURL = outputDir.appending(
                path: "\(stem)_colorpop_\(UUID().uuidString.prefix(6)).jpg",
                directoryHint: .notDirectory
            )
            if writeCGImage(finalCG, to: destURL, utType: .jpeg) {
                outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_colorpop.jpg"))
            }
        }

        guard !outputs.isEmpty else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        return outputs
    }

    // MARK: - 154. Vision 26 + FoundationModels Document Risk Audit & Action Plan

    /// Audits a contract, agreement, proposal, or policy (PDF, photo, or text) on-device to extract
    /// risk level, key deadlines/terms, red-flag clauses, and concrete next action items.
    static func auditDocumentRisksAndActions(
        _ files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, markdown: String, riskCount: Int, actionCount: Int) {
        guard let firstFile = files.first else {
            throw StudioModernAppleEngineError.emptyDocument
        }
        let ext = URL(filePath: firstFile.filename).pathExtension.lowercased()
        let stem = safeStem(from: firstFile.filename, fallback: "DocumentAudit")
        onSubProgress?(0.20)

        let sourceText: String
        if ext == "pdf" {
            let raw = (try? await StudioAdvancedEngines.extractPDFText(firstFile, startPage: 1, endPage: 8)) ?? ""
            if raw.trimmingCharacters(in: .whitespacesAndNewlines).count >= 40 {
                sourceText = raw
            } else {
                sourceText = (try? await convertDocumentToMarkdown([firstFile]).markdown) ?? ""
            }
        } else if StudioWorkspaceModel.isImageFile(firstFile) {
            sourceText = (try? await convertDocumentToMarkdown(files).markdown) ?? ""
        } else {
            sourceText = try StudioAdvancedEngines.readTextFile(firstFile)
        }

        let trimmed = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw StudioModernAppleEngineError.emptyDocument
        }
        onSubProgress?(0.55)

        var sections: [String] = []
        var riskCount = 0
        var actionCount = 0

        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            let appLang = Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en"
            let instructions = """
            Audit the provided document carefully for key clauses, deadlines, obligations, potential risks, and next action items.
            Write all fields naturally in '\(appLang)'. Keep each item crisp, factual, and grounded strictly in the text.
            """
            let session = LanguageModelSession(instructions: instructions)
            if let resp = try? await session.respond(
                to: String(trimmed.prefix(3_200)),
                generating: GenerableDocumentAudit.self,
                options: GenerationOptions(samplingMode: .greedy)
            ) {
                let c = resp.content
                let risks = c.risks.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                let terms = c.keyDatesAndTerms.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                let actions = c.actionItems.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                riskCount = risks.count
                actionCount = actions.count

                sections.append("# \(c.documentTitle)")
                sections.append("**\(String(localized: "Risk Level"))**: \(c.riskLevel) · **\(String(localized: "Risks"))**: \(riskCount) · **\(String(localized: "Actions"))**: \(actionCount)")
                if !c.overview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    sections.append(c.overview.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                if !risks.isEmpty {
                    sections.append("## \(String(localized: "Key Risks & Clauses"))\n" + risks.map { "- \($0)" }.joined(separator: "\n"))
                }
                if !terms.isEmpty {
                    sections.append("## \(String(localized: "Dates & Terms"))\n" + terms.map { "- \($0)" }.joined(separator: "\n"))
                }
                if !actions.isEmpty {
                    sections.append("## \(String(localized: "Action Items"))\n" + actions.map { "- [ ] \($0)" }.joined(separator: "\n"))
                }
            }
        }
        #endif

        if sections.isEmpty {
            // Deterministic NSDataDetector fallback for dates/amounts/obligations
            var detectedDates: [String] = []
            if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) {
                let ns = trimmed as NSString
                let formatter = DateFormatter()
                formatter.dateStyle = .medium
                for m in detector.matches(in: trimmed, range: NSRange(location: 0, length: min(ns.length, 8_000))).prefix(6) {
                    if let d = m.date { detectedDates.append(formatter.string(from: d)) }
                }
            }
            sections.append("# \(stem)")
            if !detectedDates.isEmpty {
                sections.append("## \(String(localized: "Dates & Terms"))\n" + detectedDates.map { "- \($0)" }.joined(separator: "\n"))
            }
            actionCount = max(1, detectedDates.count)
            sections.append(String(trimmed.prefix(900)))
        }

        let finalMD = sections.joined(separator: "\n\n")
        let outputFile = try StudioAdvancedEngines.saveTextDocument(
            title: "\(stem)_audit",
            content: finalMD,
            fileExtension: "md"
        )
        onSubProgress?(1.0)
        return (outputFile, finalMD, riskCount, actionCount)
    }

    // MARK: - 155. Vision Saliency & Face-Aware Multi-Aspect Social Crop Pack (1:1, 4:5, 9:16, 16:9)

    /// Uses Apple Vision (`VNDetectFaceRectanglesRequest` + `VNGenerateAttentionBasedSaliencyImageRequest`)
    /// and Metal CoreImage to generate a ready-to-post 4-aspect social kit (`1:1`, `4:5`, `9:16`, `16:9`)
    /// from a single photo while keeping faces and main subjects cleanly framed in every ratio.
    static func generateSocialCropPack(
        _ files: [IntentFile]
    ) async throws -> [StudioOutputFile] {
        guard let firstFile = files.first else {
            throw StudioAdvancedEngineError.missingRequiredFile("at least one photo")
        }
        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext()
        var outputs: [StudioOutputFile] = []

        let targetRatios: [(label: String, ratio: CGFloat)] = [
            ("1x1", 1.0),
            ("4x5", 4.0 / 5.0),
            ("9x16", 9.0 / 16.0),
            ("16x9", 16.0 / 9.0)
        ]

        for file in files.prefix(3) {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "jpg")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let loadedCG: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                loadOrientedCGImage(from: src.url, context: ciContext)
            }
            guard let cgImage = loadedCG else { continue }

            let baseCI = CIImage(cgImage: cgImage)
            let extent = baseCI.extent
            guard extent.width >= 32, extent.height >= 32 else { continue }

            // Find focal point in CoreImage coordinates (origin bottom-left): faces first, then Vision Saliency
            var focalX = extent.midX
            var focalY = extent.midY
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            let faceReq = VNDetectFaceRectanglesRequest()
            let saliencyReq = VNGenerateAttentionBasedSaliencyImageRequest()
            try? handler.perform([faceReq, saliencyReq])

            if let faces = faceReq.results, !faces.isEmpty {
                let union = faces.reduce(faces[0].boundingBox) { $0.union($1.boundingBox) }
                focalX = extent.minX + union.midX * extent.width
                // Slight upward headroom bias for portraits
                focalY = extent.minY + min(0.95, union.midY + union.height * 0.12) * extent.height
            } else if let salient = saliencyReq.results?.first?.salientObjects, !salient.isEmpty {
                let union = salient.reduce(salient[0].boundingBox) { $0.union($1.boundingBox) }
                focalX = extent.minX + union.midX * extent.width
                focalY = extent.minY + union.midY * extent.height
            }

            let stem = safeStem(from: file.filename, fallback: "SocialPack")
            for spec in targetRatios {
                try Task.checkCancellation()
                let sourceAspect = extent.width / extent.height
                let cropW: CGFloat
                let cropH: CGFloat
                if sourceAspect > spec.ratio {
                    cropH = extent.height
                    cropW = cropH * spec.ratio
                } else {
                    cropW = extent.width
                    cropH = cropW / spec.ratio
                }
                let originX = max(extent.minX, min(extent.maxX - cropW, focalX - cropW / 2.0))
                let originY = max(extent.minY, min(extent.maxY - cropH, focalY - cropH / 2.0))
                let cropRect = CGRect(x: originX, y: originY, width: cropW, height: cropH).integral
                guard cropRect.width >= 16, cropRect.height >= 16 else { continue }

                let cropped = baseCI.cropped(to: cropRect)
                guard let renderedCG = ciContext.createCGImage(cropped, from: cropRect) else { continue }
                let destURL = outputDir.appending(
                    path: "\(stem)_\(spec.label)_\(UUID().uuidString.prefix(5)).jpg",
                    directoryHint: .notDirectory
                )
                if writeCGImage(renderedCG, to: destURL, utType: .jpeg) {
                    outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_\(spec.label).jpg"))
                }
            }
        }

        guard !outputs.isEmpty else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        return outputs
    }

    // MARK: - 156. Vision 26 + NaturalLanguage + FoundationModels Smart Share / Email Draft from File

    /// Reads any attached PDF, document photo, audio/video recording, or text file on-device and
    /// drafts a ready-to-send email or share message (Subject + Body + Key Highlights) in the active
    /// app language using on-device `FoundationModels` `@Generable`.
    static func draftReplyOrShareMessage(
        _ files: [IntentFile],
        toneHint: String? = nil,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, markdown: String, subject: String) {
        guard let firstFile = files.first else {
            throw StudioModernAppleEngineError.emptyDocument
        }
        let ext = URL(filePath: firstFile.filename).pathExtension.lowercased()
        let stem = safeStem(from: firstFile.filename, fallback: "ShareDraft")
        onSubProgress?(0.20)

        let sourceText: String
        if ext == "pdf" {
            let raw = (try? await StudioAdvancedEngines.extractPDFText(firstFile, startPage: 1, endPage: 6)) ?? ""
            if raw.trimmingCharacters(in: .whitespacesAndNewlines).count >= 40 {
                sourceText = raw
            } else {
                sourceText = (try? await convertDocumentToMarkdown([firstFile]).markdown) ?? ""
            }
        } else if StudioWorkspaceModel.isImageFile(firstFile) {
            sourceText = (try? await convertDocumentToMarkdown(files).markdown) ?? ""
        } else if StudioWorkspaceModel.isAudioFile(firstFile) || StudioWorkspaceModel.isVideoFile(firstFile) {
            let srtIntent = GenerateVideoSubtitlesIntent()
            srtIntent.inputFile = firstFile
            if let srtRes = try? await srtIntent.perform(), let srtFile = srtRes.value {
                sourceText = (try? StudioAdvancedEngines.readTextFile(srtFile)) ?? ""
            } else {
                sourceText = ""
            }
        } else {
            sourceText = try StudioAdvancedEngines.readTextFile(firstFile)
        }

        let trimmed = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw StudioModernAppleEngineError.emptyDocument
        }
        onSubProgress?(0.55)

        var subject = String(localized: "Summary: \(firstFile.filename)")
        var sections: [String] = []

        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            let appLang = Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en"
            let toneClause = (toneHint?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                ? "Tone/context requested by user: \(toneHint!)."
                : "Use a clear, polite, ready-to-send professional tone."
            let instructions = """
            Draft a concise, ready-to-send email or share message summarizing the attached file for a colleague or recipient.
            \(toneClause)
            Write all fields naturally in '\(appLang)'. Ground every fact strictly in the provided content.
            """
            let session = LanguageModelSession(instructions: instructions)
            if let resp = try? await session.respond(
                to: "File: \(firstFile.filename)\n\n\(String(trimmed.prefix(3_000)))",
                generating: GenerableShareDraft.self,
                options: GenerationOptions(samplingMode: .greedy)
            ) {
                let c = resp.content
                let cleanSubject = c.subject.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleanSubject.isEmpty { subject = cleanSubject }
                let cleanBody = c.body.trimmingCharacters(in: .whitespacesAndNewlines)
                let cleanPoints = c.keyPoints.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                let cleanCTA = c.callToAction.trimmingCharacters(in: .whitespacesAndNewlines)

                sections.append("**\(String(localized: "Subject"))**: \(subject)")
                if !cleanBody.isEmpty { sections.append(cleanBody) }
                if !cleanPoints.isEmpty {
                    sections.append("## \(String(localized: "Key Highlights"))\n" + cleanPoints.map { "- \($0)" }.joined(separator: "\n"))
                }
                if !cleanCTA.isEmpty { sections.append(cleanCTA) }
            }
        }
        #endif

        if sections.isEmpty {
            // Deterministic NaturalLanguage sentence-extraction fallback
            let tokenizer = NLTokenizer(unit: .sentence)
            tokenizer.string = trimmed
            var sentences: [String] = []
            tokenizer.enumerateTokens(in: trimmed.startIndex..<trimmed.endIndex) { range, _ in
                let s = String(trimmed[range]).trimmingCharacters(in: .whitespacesAndNewlines)
                if s.count >= 12 { sentences.append(s) }
                return sentences.count < 4
            }
            sections.append("**\(String(localized: "Subject"))**: \(subject)")
            sections.append(sentences.isEmpty ? String(trimmed.prefix(400)) : sentences.joined(separator: " "))
        }

        let finalMD = sections.joined(separator: "\n\n")
        let outputFile = try StudioAdvancedEngines.saveTextDocument(
            title: "\(stem)_draft",
            content: finalMD,
            fileExtension: "md"
        )
        onSubProgress?(1.0)
        return (outputFile, finalMD, subject)
    }

    // MARK: - 157. Vision Document Segmentation + Metal CoreImage Clean Scan & Binarization Enhancer

    /// Detects document bounds with Apple Vision (`VNDetectDocumentSegmentationRequest`), rectifies
    /// perspective with `CIPerspectiveCorrection`, and enhances contrast/sharpness on GPU to turn
    /// shadowed receipts, whiteboards, or book pages into crisp, print-ready scans.
    static func enhanceCleanDocumentScan(
        _ files: [IntentFile],
        monochrome: Bool = false
    ) async throws -> (outputs: [StudioOutputFile], rectifiedCount: Int) {
        guard !files.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile("at least one document photo")
        }
        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext()
        var outputs: [StudioOutputFile] = []
        var rectifiedCount = 0

        for file in files {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "jpg")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let loadedCG: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                loadOrientedCGImage(from: src.url, context: ciContext)
            }
            guard let cgImage = loadedCG else { continue }

            var workingCI = CIImage(cgImage: cgImage)
            let extent = workingCI.extent

            // 1. Attempt Vision Document Segmentation for perspective rectification
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            let docReq = VNDetectDocumentSegmentationRequest()
            try? handler.perform([docReq])
            if let rectObs = docReq.results?.first,
               rectObs.boundingBox.width > 0.25,
               rectObs.boundingBox.height > 0.25,
               let persp = CIFilter(name: "CIPerspectiveCorrection") {
                func toCIVec(_ pt: CGPoint) -> CIVector {
                    CIVector(x: extent.minX + pt.x * extent.width, y: extent.minY + pt.y * extent.height)
                }
                persp.setValue(workingCI, forKey: kCIInputImageKey)
                persp.setValue(toCIVec(rectObs.topLeft), forKey: "inputTopLeft")
                persp.setValue(toCIVec(rectObs.topRight), forKey: "inputTopRight")
                persp.setValue(toCIVec(rectObs.bottomLeft), forKey: "inputBottomLeft")
                persp.setValue(toCIVec(rectObs.bottomRight), forKey: "inputBottomRight")
                if let corrected = persp.outputImage, corrected.extent.width >= 64, corrected.extent.height >= 64 {
                    workingCI = corrected
                    rectifiedCount += 1
                }
            }

            // 2. Lift shadows & whiten paper background while preserving crisp ink
            if let highlightShadow = CIFilter(name: "CIHighlightShadowAdjust") {
                highlightShadow.setValue(workingCI, forKey: kCIInputImageKey)
                highlightShadow.setValue(0.85, forKey: "inputHighlightAmount")
                highlightShadow.setValue(0.45, forKey: "inputShadowAmount")
                workingCI = highlightShadow.outputImage ?? workingCI
            }
            if let exposure = CIFilter(name: "CIExposureAdjust") {
                exposure.setValue(workingCI, forKey: kCIInputImageKey)
                exposure.setValue(0.32, forKey: kCIInputEVKey)
                workingCI = exposure.outputImage ?? workingCI
            }
            if let colorControls = CIFilter(name: "CIColorControls") {
                colorControls.setValue(workingCI, forKey: kCIInputImageKey)
                colorControls.setValue(monochrome ? 0.0 : 1.08, forKey: kCIInputSaturationKey)
                colorControls.setValue(monochrome ? 1.55 : 1.28, forKey: kCIInputContrastKey)
                colorControls.setValue(monochrome ? 0.14 : 0.06, forKey: kCIInputBrightnessKey)
                workingCI = colorControls.outputImage ?? workingCI
            }
            if let unsharp = CIFilter(name: "CIUnsharpMask") {
                unsharp.setValue(workingCI, forKey: kCIInputImageKey)
                unsharp.setValue(1.8, forKey: kCIInputRadiusKey)
                unsharp.setValue(0.75, forKey: kCIInputIntensityKey)
                workingCI = unsharp.outputImage ?? workingCI
            }

            let finalExtent = workingCI.extent
            guard let finalCG = ciContext.createCGImage(workingCI, from: finalExtent) else { continue }
            let stem = safeStem(from: file.filename, fallback: "CleanScan")
            let suffix = monochrome ? "scan_bw" : "scan_clean"
            let destURL = outputDir.appending(
                path: "\(stem)_\(suffix)_\(UUID().uuidString.prefix(5)).jpg",
                directoryHint: .notDirectory
            )
            if writeCGImage(finalCG, to: destURL, utType: .jpeg) {
                outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_\(suffix).jpg"))
            }
        }

        guard !outputs.isEmpty else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        return (outputs, rectifiedCount)
    }

    // MARK: - Lightweight Local File Helpers

    private static func studioOutputDirectory() throws -> URL {
        let dir = URL.temporaryDirectory.appending(path: "StudioOutputs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: nil)
        return dir
    }

    private static func safeStem(from filename: String, fallback: String) -> String {
        let stem = URL(filePath: filename).deletingPathExtension().lastPathComponent
        return stem.isEmpty ? fallback : stem
    }

    private static func makeOutputFile(url: URL, filename: String) -> StudioOutputFile {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
        let ext = url.pathExtension.uppercased()
        return StudioOutputFile(url: url, filename: filename, sizeBytes: size, fileExtension: ext)
    }

    private static func materialize(
        _ file: IntentFile,
        fallbackExtension: String
    ) throws -> (url: URL, ownsTemp: Bool) {
        if let fileURL = file.fileURL {
            return (fileURL, false)
        }
        let ext = URL(filePath: file.filename).pathExtension.isEmpty
            ? (file.type?.preferredFilenameExtension ?? fallbackExtension)
            : URL(filePath: file.filename).pathExtension
        let tempURL = OutputPathUtilities.workingDirectoryURL()
            .appending(path: "studio_mod_\(UUID().uuidString).\(ext)", directoryHint: .notDirectory)
        try FileManager.default.createDirectory(
            at: tempURL.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: nil
        )
        try file.data.write(to: tempURL, options: .atomic)
        return (tempURL, true)
    }

    private static func loadOrientedCGImage(from url: URL, context: CIContext) -> CGImage? {
        if let ciImage = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]),
           let rendered = context.createCGImage(ciImage, from: ciImage.extent) {
            return rendered
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private static func writeCGImage(_ cgImage: CGImage, to url: URL, utType: UTType) -> Bool {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, utType.identifier as CFString, 1, nil) else {
            return false
        }
        let props: [CFString: Any] = utType == .png ? [:] : [kCGImageDestinationLossyCompressionQuality: 0.92]
        CGImageDestinationAddImage(dest, cgImage, props as CFDictionary)
        return CGImageDestinationFinalize(dest)
    }
}
