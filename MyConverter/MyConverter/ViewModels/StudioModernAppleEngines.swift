import AppIntents
import AVFoundation
import CoreGraphics
import CoreImage
import CoreText
import Foundation
import ImageIO
import NaturalLanguage
import PDFKit
#if canImport(SoundAnalysis)
import SoundAnalysis
#endif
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

@Generable(description: "Calendar event details extracted from an invitation, poster, ticket, itinerary, email, or meeting note.")
fileprivate struct GenerableCalendarEvent {
    @Guide(description: "Concise calendar event title.")
    var title: String

    @Guide(description: "Event start date and time in ISO-8601 format YYYY-MM-DD'T'HH:mm (e.g., 2026-05-14T14:30) or YYYY-MM-DD for all-day events.")
    var startISO: String

    @Guide(description: "Event duration in minutes (e.g., 60 for 1 hour, 90 for 1.5 hours, or 0 for all-day).")
    var durationMinutes: Int

    @Guide(description: "Physical venue, address, or meeting link if present.")
    var location: String?

    @Guide(description: "Concise notes, agenda, confirmation number, or preparation details.")
    var notes: String?
}

@Generable(description: "Interactive study sheet with flip flashcards and multiple-choice self-quiz questions derived from lecture notes, PDFs, or recordings.")
fileprivate struct GenerableInteractiveStudySheet {
    @Guide(description: "Clear study guide title.")
    var title: String

    @Guide(description: "2-sentence executive summary of the core material.")
    var summary: String

    @Guide(description: "4 to 6 key concept flashcards formatted strictly as 'Term :: Concise Explanation'.")
    var flashcards: [String]

    @Guide(description: "3 to 5 self-check quiz items formatted strictly as 'Question | Option A | Option B | Option C | CorrectIndex(0-2)'.")
    var quizQuestions: [String]
}

@Generable(description: "Apple News+ editorial magazine cover / depth poster copy tailored to a photo.")
fileprivate struct GenerableDepthCoverCopy {
    @Guide(description: "Ultra-short 1 to 2 word bold display headline (max 14 chars, uppercase-friendly) placed behind the foreground subject.")
    var headline: String

    @Guide(description: "Short 2 to 4 word editorial kicker tag shown at the top (e.g. 'SPECIAL EDITION', 'AUTUMN ISSUE').")
    var kicker: String

    @Guide(description: "Concise 1-line bottom caption or subtitle (max 52 chars).")
    var subtitle: String
}

@Generable(description: "Structured executive briefing micro-site content extracted from documents, recordings, or data.")
fileprivate struct GenerableExecutiveBriefing {
    @Guide(description: "Clear, authoritative briefing title.")
    var title: String

    @Guide(description: "Crisp 1 to 2 sentence executive TL;DR.")
    var tldr: String

    @Guide(description: "3 to 4 key metric callouts formatted strictly as 'Value :: Metric Label :: Short Context'.")
    var metrics: [String]

    @Guide(description: "3 to 5 key findings formatted strictly as 'Heading :: Concise Detail'.")
    var findings: [String]

    @Guide(description: "3 to 5 concrete next-step action items.")
    var actions: [String]
}

@Generable(description: "Structured expense entry parsed from a receipt, invoice, or billing document.")
fileprivate struct GenerableExpenseEntry {
    @Guide(description: "Transaction date in YYYY-MM-DD format if found, otherwise empty string.")
    var date: String

    @Guide(description: "Merchant, vendor, or store name.")
    var merchant: String

    @Guide(description: "Broad expense category (e.g., Dining, Transport, Office, Software, Lodging, Retail, Utilities, Other).")
    var category: String

    @Guide(description: "Numeric total amount without currency symbols or commas (e.g., 24.50 or 35000).")
    var totalAmount: String

    @Guide(description: "3-letter ISO currency code such as KRW, USD, JPY, EUR, GBP.")
    var currency: String

    @Guide(description: "Concise 3-6 word summary of purchased items.")
    var memo: String
}

@Generable(description: "Standout shareable quote highlight selected from a spoken transcript for an audiogram video.")
fileprivate struct GenerableAudiogramHighlight {
    @Guide(description: "Short punchy headline (3 to 7 words) displayed at the top of the audiogram card.")
    var headline: String

    @Guide(description: "The single most memorable, insightful spoken quote (1 to 2 sentences, max 140 chars) from the transcript.")
    var quote: String

    @Guide(description: "1 to 3 word topic badge (e.g., KEY INSIGHT, PODCAST CLIP, VOICE NOTE).")
    var badge: String
}

@Generable(description: "Executive insights and narrative takeaways synthesized from a CSV or JSON dataset for an interactive dashboard.")
fileprivate struct GenerableDataDashboardInsights {
    @Guide(description: "Concise, clear dashboard title.")
    var title: String

    @Guide(description: "1 to 2 sentence executive summary of the dataset's main pattern or takeaway.")
    var overview: String

    @Guide(description: "3 to 4 crisp bullet insights highlighting top performers, trends, or anomalies.")
    var insights: [String]
}

@Generable(description: "Editorial travel photo journal metadata and captions synthesized from EXIF dates, GPS, and Vision scene tags.")
fileprivate struct GenerableTravelPhotoJournal {
    @Guide(description: "Warm, evocative journal title (3 to 7 words).")
    var title: String

    @Guide(description: "1 to 2 sentence editorial introduction capturing the mood and arc of the photo set.")
    var intro: String

    @Guide(description: "Short 1-sentence caption for each photo in order.")
    var captions: [String]
}

@Generable(description: "Design system palette naming, mood, typography pairing, and color usage roles.")
fileprivate struct GenerableBrandColorSystem {
    @Guide(description: "Creative 2 to 4 word palette name (e.g., Coastal Slate & Amber).")
    var paletteName: String

    @Guide(description: "1 to 2 sentence brand mood and visual direction summary.")
    var moodSummary: String

    @Guide(description: "Concise display + body typography pairing suggestion.")
    var typographyPairing: String

    @Guide(description: "Short role label for each of the 5 swatches in order (e.g., Primary Accent, Surface Tint, Deep Anchor).")
    var swatchRoles: [String]
}

@Generable(description: "Structured podcast or lecture show notes with chapters, standout quotes, and takeaways.")
fileprivate struct GenerablePodcastShowNotes {
    @Guide(description: "Engaging episode or lecture title (4 to 10 words).")
    var episodeTitle: String

    @Guide(description: "2 sentence executive overview hooking the reader.")
    var summary: String

    @Guide(description: "3 to 6 timestamped chapters formatted as 'MM:SS Chapter Title'.")
    var chapters: [String]

    @Guide(description: "2 to 3 memorable verbatim or near-verbatim standout quotes.")
    var quotes: [String]

    @Guide(description: "3 to 5 crisp actionable key takeaways.")
    var takeaways: [String]
}

@Generable(description: "Cinematic video scene storyboard title, director overview, and per-shot captions.")
fileprivate struct GenerableVideoStoryboard {
    @Guide(description: "Concise, engaging storyboard title (3 to 8 words).")
    var title: String

    @Guide(description: "1 to 2 sentence visual narrative overview summarizing the video's pacing and arc.")
    var overview: String

    @Guide(description: "Short 1-sentence shot caption for each detected scene in chronological order.")
    var shotCaptions: [String]
}

@Generable(description: "UI/UX screenshot design and WCAG accessibility audit summary with strengths and polish tips.")
fileprivate struct GenerableUIDesignAudit {
    @Guide(description: "Concise screen or interface title (3 to 7 words).")
    var screenTitle: String

    @Guide(description: "1 to 2 sentence visual hierarchy and readability assessment.")
    var summary: String

    @Guide(description: "2 to 4 concrete visual or UX strengths observed in the layout.")
    var strengths: [String]

    @Guide(description: "3 to 5 specific, actionable design or accessibility polish recommendations.")
    var recommendations: [String]
}

@Generable(description: "Editorial caption and mood metadata for an interactive 3D spatial depth parallax photo card.")
fileprivate struct GenerableSpatialParallaxCard {
    @Guide(description: "Poetic or editorial 2 to 6 word title for the photo.")
    var title: String

    @Guide(description: "Concise 1-sentence visual story or caption.")
    var caption: String

    @Guide(description: "1 to 2 word mood or lighting tag (e.g., Golden Hour, Studio Crisp, Neon Night).")
    var moodTag: String
}

@Generable(description: "Concept node in an interactive knowledge graph.")
fileprivate struct GenerableKnowledgeNode {
    @Guide(description: "Short concept label (1 to 4 words).")
    var label: String

    @Guide(description: "Category or cluster name (e.g., Core, Method, Metric, Entity, Action).")
    var cluster: String

    @Guide(description: "Concise 1-sentence explanation of this concept.")
    var summary: String
}

@Generable(description: "Directed relationship edge between two concept nodes.")
fileprivate struct GenerableKnowledgeEdge {
    @Guide(description: "Exact label of the source node.")
    var source: String

    @Guide(description: "Exact label of the target node.")
    var target: String

    @Guide(description: "Short 1 to 3 word relation verb (e.g., enables, depends on, drives).")
    var relation: String
}

@Generable(description: "Interactive concept knowledge graph extracted from a document or transcript.")
fileprivate struct GenerableKnowledgeGraph {
    @Guide(description: "Concise graph title (3 to 7 words).")
    var title: String

    @Guide(description: "1 to 2 sentence synthesis of the document's core theme.")
    var overview: String

    @Guide(description: "6 to 10 high-signal concept nodes.")
    var nodes: [GenerableKnowledgeNode]

    @Guide(description: "6 to 12 meaningful directed edges connecting the nodes.")
    var edges: [GenerableKnowledgeEdge]
}

@Generable(description: "Natural spoken-word executive audio briefing script ready for on-device speech synthesis.")
fileprivate struct GenerableSpokenBriefing {
    @Guide(description: "Crisp briefing title (3 to 8 words).")
    var title: String

    @Guide(description: "Warm, natural 1 to 2 sentence spoken opening without markdown symbols.")
    var intro: String

    @Guide(description: "3 to 5 concise, natural spoken paragraphs covering the key points without bullet symbols or markdown.")
    var spokenSections: [String]

    @Guide(description: "1 sentence crisp spoken closing takeaway.")
    var closing: String

    @Guide(description: "3 to 5 scannable written bullet takeaways for the companion notes.")
    var keyTakeaways: [String]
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

                let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(instructions: instructions)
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
            let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(instructions: instructions)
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
            let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(instructions: instructions)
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
            let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(instructions: instructions)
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
            let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(instructions: instructions)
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
        guard !files.isEmpty else {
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
            let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(instructions: instructions)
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

    // MARK: - 158. Vision 26 / Speech + FoundationModels Calendar Event (.ics) Extractor

    /// Reads any invitation poster, ticket screenshot, PDF itinerary, email, or voice note on-device
    /// and extracts a ready-to-import Apple Calendar `.ics` file (renders in the Liquid Glass Calendar Card).
    static func extractCalendarEventFromContent(
        _ files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, title: String, summary: String) {
        guard let firstFile = files.first else {
            throw StudioModernAppleEngineError.emptyDocument
        }
        let ext = URL(filePath: firstFile.filename).pathExtension.lowercased()
        let stem = safeStem(from: firstFile.filename, fallback: "Event")
        onSubProgress?(0.20)

        let sourceText: String
        if ext == "pdf" {
            let raw = (try? await StudioAdvancedEngines.extractPDFText(firstFile, startPage: 1, endPage: 4)) ?? ""
            sourceText = raw.trimmingCharacters(in: .whitespacesAndNewlines).count >= 24
                ? raw
                : ((try? await convertDocumentToMarkdown([firstFile]).markdown) ?? "")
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

        var eventTitle = stem
        var startDate: Date?
        var durationMinutes = 60
        var isAllDay = false
        var location = ""
        var notes = ""

        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            let appLang = Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en"
            let todayISO = ISO8601DateFormatter.string(from: .now, timeZone: .current, formatOptions: [.withFullDate])
            let instructions = """
            Extract the primary calendar event (meeting, appointment, flight, concert, deadline, or reservation) from the provided content.
            Today's local date is \(todayISO). Write title and notes in '\(appLang)'.
            Return startISO strictly as YYYY-MM-DD'T'HH:mm (or YYYY-MM-DD if no time is specified).
            """
            let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(instructions: instructions)
            if let resp = try? await session.respond(
                to: String(trimmed.prefix(2_800)),
                generating: GenerableCalendarEvent.self,
                options: GenerationOptions(samplingMode: .greedy)
            ) {
                let c = resp.content
                let cleanTitle = c.title.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleanTitle.isEmpty { eventTitle = cleanTitle }
                location = c.location?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                notes = c.notes?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                durationMinutes = max(0, min(c.durationMinutes, 720))

                let isoStr = c.startISO.trimmingCharacters(in: .whitespacesAndNewlines)
                let dfDateTime = DateFormatter()
                dfDateTime.locale = Locale(identifier: "en_US_POSIX")
                dfDateTime.timeZone = .current
                dfDateTime.dateFormat = "yyyy-MM-dd'T'HH:mm"
                if let parsed = dfDateTime.date(from: String(isoStr.prefix(16))) {
                    startDate = parsed
                    if durationMinutes == 0 { durationMinutes = 60 }
                } else {
                    dfDateTime.dateFormat = "yyyy-MM-dd"
                    if let parsedDay = dfDateTime.date(from: String(isoStr.prefix(10))) {
                        startDate = parsedDay
                        isAllDay = true
                    }
                }
            }
        }
        #endif

        // Deterministic NSDataDetector fallback for dates & addresses
        if startDate == nil {
            if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) {
                let ns = trimmed as NSString
                if let match = detector.firstMatch(in: trimmed, range: NSRange(location: 0, length: min(ns.length, 6_000))),
                   let detectedDate = match.date {
                    startDate = detectedDate
                    if match.duration > 0 {
                        durationMinutes = max(15, Int(match.duration / 60.0))
                    }
                }
            }
        }
        if location.isEmpty,
           let addrDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.address.rawValue) {
            let ns = trimmed as NSString
            if let addrMatch = addrDetector.firstMatch(in: trimmed, range: NSRange(location: 0, length: min(ns.length, 6_000))) {
                location = ns.substring(with: addrMatch.range).replacingOccurrences(of: "\n", with: ", ")
            }
        }

        let resolvedStart = startDate ?? Calendar.current.date(byAdding: .hour, value: 1, to: .now) ?? .now
        let resolvedEnd = isAllDay
            ? (Calendar.current.date(byAdding: .day, value: 1, to: resolvedStart) ?? resolvedStart)
            : (Calendar.current.date(byAdding: .minute, value: max(15, durationMinutes), to: resolvedStart) ?? resolvedStart.addingTimeInterval(3600))

        if notes.isEmpty {
            notes = String(trimmed.prefix(240)).replacingOccurrences(of: "\n", with: " ")
        }

        func escapeICS(_ value: String) -> String {
            value
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: ";", with: "\\;")
                .replacingOccurrences(of: ",", with: "\\,")
                .replacingOccurrences(of: "\n", with: "\\n")
        }

        let utcFormatter = DateFormatter()
        utcFormatter.locale = Locale(identifier: "en_US_POSIX")
        utcFormatter.timeZone = TimeZone(secondsFromGMT: 0)
        utcFormatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"

        let dayFormatter = DateFormatter()
        dayFormatter.locale = Locale(identifier: "en_US_POSIX")
        dayFormatter.timeZone = .current
        dayFormatter.dateFormat = "yyyyMMdd"

        var icsLines: [String] = [
            "BEGIN:VCALENDAR",
            "VERSION:2.0",
            "PRODID:-//MyConverter Studio//Apple Intelligence//EN",
            "CALSCALE:GREGORIAN",
            "BEGIN:VEVENT",
            "UID:\(UUID().uuidString)@myconverter.studio",
            "DTSTAMP:\(utcFormatter.string(from: .now))",
            "SUMMARY:\(escapeICS(eventTitle))"
        ]
        if isAllDay {
            icsLines.append("DTSTART;VALUE=DATE:\(dayFormatter.string(from: resolvedStart))")
            icsLines.append("DTEND;VALUE=DATE:\(dayFormatter.string(from: resolvedEnd))")
        } else {
            icsLines.append("DTSTART:\(utcFormatter.string(from: resolvedStart))")
            icsLines.append("DTEND:\(utcFormatter.string(from: resolvedEnd))")
        }
        if !location.isEmpty {
            icsLines.append("LOCATION:\(escapeICS(location))")
        }
        if !notes.isEmpty {
            icsLines.append("DESCRIPTION:\(escapeICS(notes))")
        }
        icsLines.append("END:VEVENT")
        icsLines.append("END:VCALENDAR")

        let icsContent = icsLines.joined(separator: "\r\n") + "\r\n"
        let outputFile = try StudioAdvancedEngines.saveTextDocument(
            title: "\(stem)_event",
            content: icsContent,
            fileExtension: "ics"
        )
        onSubProgress?(1.0)
        let dateDisplay = DateFormatter.localizedString(from: resolvedStart, dateStyle: .medium, timeStyle: isAllDay ? .none : .short)
        let summaryText = String(localized: "Extracted calendar event '\(eventTitle)' (\(dateDisplay)).")
        return (outputFile, eventTitle, summaryText)
    }

    // MARK: - 159. AVFoundation + Vision Saliency & Face Smart Video Thumbnail Pack (Top 3 Hero Frames)

    /// Samples candidate frames across a video, scores each frame on-device with Vision face detection,
    /// attention saliency, and edge sharpness, then applies subtle cinematic clarity grading to export
    /// the top 3 distinct hero thumbnails as a ready-to-compare gallery pack.
    static func generateSmartVideoThumbnailPack(
        _ file: IntentFile,
        count: Int = 3,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [StudioOutputFile] {
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let outputDir = try studioOutputDirectory()
        let stem = safeStem(from: file.filename, fallback: "Thumbnail")
        let targetCount = max(1, min(count, 4))

        return try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            let duration = try await asset.load(.duration)
            let totalSec = max(duration.seconds, 0.5)

            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 1920, height: 1080)
            generator.requestedTimeToleranceBefore = CMTime(seconds: 0.25, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 0.25, preferredTimescale: 600)

            let sampleCount = totalSec < 4.0 ? 6 : 12
            let ciContext = CIContext()
            var scoredCandidates: [(timeSec: Double, score: Double, image: CGImage)] = []

            for idx in 0..<sampleCount {
                try Task.checkCancellation()
                let frac = 0.06 + 0.88 * (Double(idx) / Double(max(sampleCount - 1, 1)))
                let tSec = totalSec * frac
                let cmTime = CMTime(seconds: tSec, preferredTimescale: 600)
                guard let cg = try? await generator.image(at: cmTime).image else { continue }

                // Score with Vision face detection + attention saliency + edge sharpness
                var score: Double = 0.0
                let handler = VNImageRequestHandler(cgImage: cg, options: [:])
                let faceReq = VNDetectFaceRectanglesRequest()
                let saliencyReq = VNGenerateAttentionBasedSaliencyImageRequest()
                try? handler.perform([faceReq, saliencyReq])

                if let faces = faceReq.results, !faces.isEmpty {
                    let faceArea = faces.reduce(0.0) { $0 + Double($1.boundingBox.width * $1.boundingBox.height) }
                    score += 3.2 + min(faceArea * 12.0, 2.5)
                }
                if let salient = saliencyReq.results?.first?.salientObjects, !salient.isEmpty {
                    let avgConf = salient.reduce(0.0) { $0 + Double($1.confidence) } / Double(salient.count)
                    score += avgConf * 2.0
                }

                // Edge sharpness & non-dark exposure bonus via CoreImage
                let ci = CIImage(cgImage: cg)
                if let edges = CIFilter(name: "CIEdges"),
                   let areaAvg = CIFilter(name: "CIAreaAverage") {
                    edges.setValue(ci, forKey: kCIInputImageKey)
                    edges.setValue(1.5, forKey: kCIInputIntensityKey)
                    if let edgeOut = edges.outputImage {
                        areaAvg.setValue(edgeOut, forKey: kCIInputImageKey)
                        areaAvg.setValue(CIVector(cgRect: edgeOut.extent), forKey: kCIInputExtentKey)
                        if let avgImg = areaAvg.outputImage {
                            var px = [UInt8](repeating: 0, count: 4)
                            ciContext.render(avgImg, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
                            let edgeEnergy = Double(Int(px[0]) + Int(px[1]) + Int(px[2])) / (3.0 * 255.0)
                            score += edgeEnergy * 4.5
                        }
                    }
                }
                if let lumaAvg = CIFilter(name: "CIAreaAverage") {
                    lumaAvg.setValue(ci, forKey: kCIInputImageKey)
                    lumaAvg.setValue(CIVector(cgRect: ci.extent), forKey: kCIInputExtentKey)
                    if let avgImg = lumaAvg.outputImage {
                        var px = [UInt8](repeating: 0, count: 4)
                        ciContext.render(avgImg, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
                        let luma = (0.299 * Double(px[0]) + 0.587 * Double(px[1]) + 0.114 * Double(px[2])) / 255.0
                        if luma < 0.08 || luma > 0.94 { score -= 2.5 }
                    }
                }

                scoredCandidates.append((tSec, score, cg))
                onSubProgress?(0.15 + 0.65 * (Double(idx + 1) / Double(sampleCount)))
            }

            guard !scoredCandidates.isEmpty else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }

            // Pick top-scoring frames spaced apart in time so the 3 picks are visually distinct
            let sorted = scoredCandidates.sorted { $0.score > $1.score }
            let minSpacing = max(totalSec / Double(targetCount + 2), 0.6)
            var selected: [(timeSec: Double, score: Double, image: CGImage)] = []
            for cand in sorted {
                if selected.allSatisfy({ abs($0.timeSec - cand.timeSec) >= minSpacing }) {
                    selected.append(cand)
                    if selected.count >= targetCount { break }
                }
            }
            if selected.count < targetCount {
                for cand in sorted where !selected.contains(where: { abs($0.timeSec - cand.timeSec) < 0.01 }) {
                    selected.append(cand)
                    if selected.count >= targetCount { break }
                }
            }
            selected.sort { $0.timeSec < $1.timeSec }

            var outputs: [StudioOutputFile] = []
            for (idx, pick) in selected.enumerated() {
                var workingCI = CIImage(cgImage: pick.image)
                if let vibrance = CIFilter(name: "CIVibrance") {
                    vibrance.setValue(workingCI, forKey: kCIInputImageKey)
                    vibrance.setValue(0.18, forKey: "inputAmount")
                    workingCI = vibrance.outputImage ?? workingCI
                }
                if let sharpen = CIFilter(name: "CIUnsharpMask") {
                    sharpen.setValue(workingCI, forKey: kCIInputImageKey)
                    sharpen.setValue(1.4, forKey: kCIInputRadiusKey)
                    sharpen.setValue(0.42, forKey: kCIInputIntensityKey)
                    workingCI = sharpen.outputImage ?? workingCI
                }
                let finalCG = ciContext.createCGImage(workingCI, from: workingCI.extent) ?? pick.image
                let tsTag = String(format: "%02dm%02ds", Int(pick.timeSec) / 60, Int(pick.timeSec) % 60)
                let destURL = outputDir.appending(
                    path: "\(stem)_thumb\(idx + 1)_\(tsTag)_\(UUID().uuidString.prefix(4)).jpg",
                    directoryHint: .notDirectory
                )
                if writeCGImage(finalCG, to: destURL, utType: .jpeg) {
                    outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_thumb\(idx + 1)_\(tsTag).jpg"))
                }
            }
            onSubProgress?(1.0)
            guard !outputs.isEmpty else { throw StudioAdvancedEngineError.imageProcessingFailed }
            return outputs
        }
    }

    // MARK: - 160. Vision 26 / Speech + FoundationModels Interactive Study Sheet & Quiz (.html)

    /// Converts any lecture PDF, notes photo, audio/video lecture, or document into a self-contained
    /// interactive HTML study guide with flip-to-reveal flashcards and clickable self-quiz grading
    /// that renders live inside Studio's sandboxed WKWebView Liquid Glass card.
    static func generateInteractiveStudySheetHTML(
        _ files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, title: String, cardCount: Int, quizCount: Int) {
        guard let firstFile = files.first else {
            throw StudioModernAppleEngineError.emptyDocument
        }
        let ext = URL(filePath: firstFile.filename).pathExtension.lowercased()
        let stem = safeStem(from: firstFile.filename, fallback: "StudyGuide")
        onSubProgress?(0.18)

        let sourceText: String
        if ext == "pdf" {
            let raw = (try? await StudioAdvancedEngines.extractPDFText(firstFile, startPage: 1, endPage: 8)) ?? ""
            sourceText = raw.trimmingCharacters(in: .whitespacesAndNewlines).count >= 40
                ? raw
                : ((try? await convertDocumentToMarkdown([firstFile]).markdown) ?? "")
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
        onSubProgress?(0.52)

        var title = stem
        var summary = ""
        var flashcards: [(term: String, def: String)] = []
        var quizzes: [(q: String, options: [String], answerIdx: Int)] = []

        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            let appLang = Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en"
            let instructions = """
            Create an engaging, accurate interactive study sheet from the provided content.
            Write all text naturally in '\(appLang)'. Ground every card and quiz strictly in the source material.
            """
            let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(instructions: instructions)
            if let resp = try? await session.respond(
                to: String(trimmed.prefix(3_200)),
                generating: GenerableInteractiveStudySheet.self,
                options: GenerationOptions(samplingMode: .greedy)
            ) {
                let c = resp.content
                if !c.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { title = c.title.trimmingCharacters(in: .whitespacesAndNewlines) }
                summary = c.summary.trimmingCharacters(in: .whitespacesAndNewlines)
                for raw in c.flashcards {
                    let parts = raw.components(separatedBy: "::")
                    if parts.count >= 2 {
                        let t = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
                        let d = parts.dropFirst().joined(separator: "::").trimmingCharacters(in: .whitespacesAndNewlines)
                        if !t.isEmpty && !d.isEmpty { flashcards.append((t, d)) }
                    }
                }
                for raw in c.quizQuestions {
                    let parts = raw.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    if parts.count >= 5 {
                        let q = parts[0]
                        let opts = Array(parts[1...3])
                        let ans = max(0, min(2, Int(parts[4].filter(\.isNumber)) ?? 0))
                        if !q.isEmpty && opts.allSatisfy({ !$0.isEmpty }) {
                            quizzes.append((q, opts, ans))
                        }
                    }
                }
            }
        }
        #endif

        if flashcards.isEmpty {
            let tokenizer = NLTokenizer(unit: .sentence)
            tokenizer.string = trimmed
            var sentences: [String] = []
            tokenizer.enumerateTokens(in: trimmed.startIndex..<trimmed.endIndex) { range, _ in
                let s = String(trimmed[range]).trimmingCharacters(in: .whitespacesAndNewlines)
                if s.count >= 18 { sentences.append(s) }
                return sentences.count < 6
            }
            if summary.isEmpty { summary = sentences.first ?? String(trimmed.prefix(200)) }
            for (i, s) in sentences.prefix(5).enumerated() {
                flashcards.append((String(localized: "Key Point \(i + 1)"), s))
            }
        }

        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
        }

        let flashcardLabel = esc(String(localized: "Flashcards"))
        let tapHintLabel = esc(String(localized: "Tap to flip"))
        let quizLabel = esc(String(localized: "Quick Check"))

        let cardsHTML = flashcards.enumerated().map { idx, card in
            """
            <div class="card" onclick="this.classList.toggle('flipped')">
              <div class="card-label">\(idx + 1) · \(tapHintLabel)</div>
              <div class="front">\(esc(card.term))</div>
              <div class="back">\(esc(card.def))</div>
            </div>
            """
        }.joined(separator: "\n")

        let quizHTML = quizzes.enumerated().map { qIdx, quiz in
            let optsHTML = quiz.options.enumerated().map { oIdx, opt in
                "<button class=\"opt\" onclick=\"grade(this,\(oIdx == quiz.answerIdx ? "true" : "false"))\">\(esc(opt))</button>"
            }.joined(separator: "\n")
            return """
            <div class="quiz-item">
              <div class="q-title">Q\(qIdx + 1). \(esc(quiz.q))</div>
              <div class="opts">\(optsHTML)</div>
            </div>
            """
        }.joined(separator: "\n")

        let html = """
        <!DOCTYPE html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <title>\(esc(title))</title>
        <style>
          :root { color-scheme: light dark; --bg: #f5f5f7; --card: rgba(255,255,255,0.82); --border: rgba(0,0,0,0.08); --text: #1d1d1f; --sub: #6e6e73; --accent: #007aff; --ok: #34c759; --bad: #ff3b30; }
          @media (prefers-color-scheme: dark) { :root { --bg: #111216; --card: rgba(34,36,42,0.84); --border: rgba(255,255,255,0.12); --text: #f5f5f7; --sub: #a1a1a6; --accent: #0a84ff; } }
          * { box-sizing: border-box; }
          body { margin: 0; padding: 16px; font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif; background: var(--bg); color: var(--text); line-height: 1.5; }
          h1 { font-size: 18px; margin: 0 0 6px; letter-spacing: -0.02em; }
          .summary { font-size: 13px; color: var(--sub); margin: 0 0 16px; }
          h2 { font-size: 12px; text-transform: uppercase; letter-spacing: 0.06em; color: var(--sub); margin: 16px 0 8px; }
          .grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(210px, 1fr)); gap: 10px; }
          .card { background: var(--card); border: 1px solid var(--border); border-radius: 14px; padding: 12px 14px; cursor: pointer; transition: transform .18s ease, border-color .18s ease; backdrop-filter: blur(14px); }
          .card:active { transform: scale(0.98); }
          .card-label { font-size: 10px; font-weight: 600; color: var(--accent); margin-bottom: 6px; }
          .front { font-size: 14px; font-weight: 600; }
          .back { display: none; font-size: 13px; color: var(--sub); margin-top: 6px; }
          .card.flipped { border-color: var(--accent); }
          .card.flipped .back { display: block; }
          .quiz-item { background: var(--card); border: 1px solid var(--border); border-radius: 14px; padding: 12px 14px; margin-bottom: 10px; }
          .q-title { font-size: 13px; font-weight: 600; margin-bottom: 8px; }
          .opts { display: flex; flex-direction: column; gap: 6px; }
          .opt { text-align: left; font-size: 12.5px; padding: 8px 10px; border-radius: 10px; border: 1px solid var(--border); background: transparent; color: var(--text); cursor: pointer; transition: all .15s ease; }
          .opt.correct { background: rgba(52,199,89,0.18); border-color: var(--ok); font-weight: 600; }
          .opt.wrong { background: rgba(255,59,48,0.15); border-color: var(--bad); }
        </style>
        </head>
        <body>
          <h1>\(esc(title))</h1>
          <p class="summary">\(esc(summary))</p>
          <h2>\(flashcardLabel) (\(flashcards.count))</h2>
          <div class="grid">\(cardsHTML)</div>
          \(quizzes.isEmpty ? "" : "<h2>\(quizLabel) (\(quizzes.count))</h2>\(quizHTML)")
          <script>
            function grade(btn, ok) {
              btn.parentElement.querySelectorAll('.opt').forEach(b => b.classList.remove('correct','wrong'));
              btn.classList.add(ok ? 'correct' : 'wrong');
            }
          </script>
        </body>
        </html>
        """

        let outputFile = try StudioAdvancedEngines.saveTextDocument(
            title: "\(stem)_study",
            content: html,
            fileExtension: "html"
        )
        onSubProgress?(1.0)
        return (outputFile, title, flashcards.count, quizzes.count)
    }

    // MARK: - 161. Vision Foreground Instance Mask + CoreImage Cinematic Depth Bokeh Portrait

    /// Isolates foreground subject(s) with Apple Vision (`VNGenerateForegroundInstanceMaskRequest`)
    /// and renders an optical shallow-depth-of-field bokeh backdrop with subtle warm rim clarity
    /// and vignette — unlocking the interactive Before/After Liquid Glass Comparison Slider.
    static func applyCinematicDepthFocus(
        _ files: [IntentFile],
        blurRadius: Double = 18.0
    ) async throws -> [StudioOutputFile] {
        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext()
        var outputs: [StudioOutputFile] = []

        for file in files {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "jpg")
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
            let scaledRadius = max(8.0, min(blurRadius, 42.0)) * max(1.0, min(extent.width, extent.height) / 1000.0)

            // Optical bokeh disc blur + subtle depth vignette on background
            var bokehBG = baseCI
            if let discBlur = CIFilter(name: "CIDiscBlur") {
                discBlur.setValue(baseCI.clampedToExtent(), forKey: kCIInputImageKey)
                discBlur.setValue(scaledRadius, forKey: kCIInputRadiusKey)
                bokehBG = discBlur.outputImage?.cropped(to: extent) ?? baseCI
            } else if let gauss = CIFilter(name: "CIGaussianBlur") {
                gauss.setValue(baseCI.clampedToExtent(), forKey: kCIInputImageKey)
                gauss.setValue(scaledRadius, forKey: kCIInputRadiusKey)
                bokehBG = gauss.outputImage?.cropped(to: extent) ?? baseCI
            }
            if let vignette = CIFilter(name: "CIVignette") {
                vignette.setValue(bokehBG, forKey: kCIInputImageKey)
                vignette.setValue(0.65, forKey: kCIInputIntensityKey)
                vignette.setValue(1.9, forKey: kCIInputRadiusKey)
                bokehBG = vignette.outputImage?.cropped(to: extent) ?? bokehBG
            }

            // Crisp subject micro-contrast & gentle vibrance
            var crispSubject = baseCI
            if let vibrance = CIFilter(name: "CIVibrance") {
                vibrance.setValue(baseCI, forKey: kCIInputImageKey)
                vibrance.setValue(0.16, forKey: "inputAmount")
                crispSubject = vibrance.outputImage?.cropped(to: extent) ?? baseCI
            }
            if let sharpen = CIFilter(name: "CIUnsharpMask") {
                sharpen.setValue(crispSubject, forKey: kCIInputImageKey)
                sharpen.setValue(1.2, forKey: kCIInputRadiusKey)
                sharpen.setValue(0.35, forKey: kCIInputIntensityKey)
                crispSubject = sharpen.outputImage?.cropped(to: extent) ?? crispSubject
            }

            guard let blend = CIFilter(name: "CIBlendWithMask") else { continue }
            blend.setValue(crispSubject, forKey: kCIInputImageKey)
            blend.setValue(bokehBG, forKey: kCIInputBackgroundImageKey)
            blend.setValue(maskCI, forKey: kCIInputMaskImageKey)
            guard let finalCI = blend.outputImage?.cropped(to: extent),
                  let finalCG = ciContext.createCGImage(finalCI, from: extent) else { continue }

            let stem = safeStem(from: file.filename, fallback: "DepthPortrait")
            let destURL = outputDir.appending(
                path: "\(stem)_bokeh_\(UUID().uuidString.prefix(5)).jpg",
                directoryHint: .notDirectory
            )
            if writeCGImage(finalCG, to: destURL, utType: .jpeg) {
                outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_bokeh.jpg"))
            }
        }

        guard !outputs.isEmpty else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        return outputs
    }

    // MARK: - 162. Vision Foreground Mask + CoreText + FoundationModels Depth-Layered Magazine Cover Poster

    /// Creates an Apple Lock Screen / Apple News+ style depth-layered editorial cover poster:
    /// renders bold display typography BEHIND the foreground subject (isolated via Vision Instance Mask)
    /// and IN FRONT of the background, with FoundationModels-generated copy and color-harmonized accents.
    static func generateDepthCoverPoster(
        _ files: [IntentFile],
        customHeadline: String? = nil,
        customSubtitle: String? = nil,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [StudioOutputFile] {
        let imageFiles = files.filter { StudioWorkspaceModel.isImageFile($0) }
        guard !imageFiles.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile("at least one photo")
        }

        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext(options: [.useSoftwareRenderer: false])
        var outputs: [StudioOutputFile] = []

        for (index, file) in imageFiles.enumerated() {
            try Task.checkCancellation()
            onSubProgress?(0.15 + 0.75 * (Double(index) / Double(max(imageFiles.count, 1))))
            let (localURL, ownsTemp) = try materialize(file, fallbackExtension: "jpg")
            defer { if ownsTemp { try? FileManager.default.removeItem(at: localURL) } }

            guard let sourceCG = loadOrientedCGImage(from: localURL, context: ciContext) else { continue }
            let origW = CGFloat(sourceCG.width)
            let origH = CGFloat(sourceCG.height)
            guard origW > 0, origH > 0 else { continue }

            let canvasW: CGFloat = 1600
            let canvasH: CGFloat = 2000
            let scale = max(canvasW / origW, canvasH / origH)
            let drawW = origW * scale
            let drawH = origH * scale
            let drawRect = CGRect(x: (canvasW - drawW) / 2.0, y: (canvasH - drawH) / 2.0, width: drawW, height: drawH)

            guard let bgCtx = CGContext(
                data: nil,
                width: Int(canvasW),
                height: Int(canvasH),
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { continue }
            bgCtx.interpolationQuality = .high
            bgCtx.draw(sourceCG, in: drawRect)
            guard let croppedCanvasCG = bgCtx.makeImage() else { continue }

            let sceneLabel: String = await { () -> String in
                guard let labels = try? await ClassifyImageRequest().perform(on: croppedCanvasCG),
                      let top = labels.first(where: { $0.confidence >= 0.30 }) else {
                    return "Editorial Portrait"
                }
                return top.identifier.replacingOccurrences(of: "_", with: " ")
            }()

            // Isolate foreground subject via Vision Instance Mask so headline sits BEHIND the subject
            var subjectCutoutCG: CGImage? = nil
            let maskRequest = VNGenerateForegroundInstanceMaskRequest()
            let handler = VNImageRequestHandler(cgImage: croppedCanvasCG, options: [:])
            try? handler.perform([maskRequest])
            if let observation = maskRequest.results?.first,
               !observation.allInstances.isEmpty,
               let maskBuffer = try? observation.generateScaledMaskForImage(forInstances: observation.allInstances, from: handler) {
                let baseCI = CIImage(cgImage: croppedCanvasCG)
                let extent = baseCI.extent
                var maskCI = CIImage(cvPixelBuffer: maskBuffer)
                if maskCI.extent.width > 0 && maskCI.extent.height > 0 {
                    maskCI = maskCI.transformed(by: CGAffineTransform(
                        scaleX: extent.width / maskCI.extent.width,
                        y: extent.height / maskCI.extent.height
                    )).cropped(to: extent)
                }
                let clearBG = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0)).cropped(to: extent)
                if let blend = CIFilter(name: "CIBlendWithMask") {
                    blend.setValue(baseCI, forKey: kCIInputImageKey)
                    blend.setValue(clearBG, forKey: kCIInputBackgroundImageKey)
                    blend.setValue(maskCI, forKey: kCIInputMaskImageKey)
                    if let outCI = blend.outputImage?.cropped(to: extent) {
                        subjectCutoutCG = ciContext.createCGImage(outCI, from: extent)
                    }
                }
            }

            var headline = (customHeadline?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? ""
            var kicker = "STUDIO EDITION"
            var subtitle = (customSubtitle?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? ""

            #if canImport(FoundationModels)
            if headline.isEmpty, case .available = SystemLanguageModel.default.availability {
                let appLang = Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en"
                let instructions = """
                Write minimal, museum-grade Apple News+ magazine cover typography copy in '\(appLang)'.
                Keep the headline ultra-short (1-2 punchy words, <= 12 chars) so it looks dramatic behind a subject.
                """
                let prompt = "Photo scene: \(sceneLabel). Filename: \(file.filename)."
                if let resp = try? await StudioOnDeviceModelProvider.makePermissiveLocalSession(instructions: instructions).respond(
                    to: prompt,
                    generating: GenerableDepthCoverCopy.self,
                    options: GenerationOptions(temperature: 0.7)
                ) {
                    let c = resp.content
                    if !c.headline.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        headline = c.headline.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    if !c.kicker.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        kicker = c.kicker.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                    }
                    if subtitle.isEmpty && !c.subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        subtitle = c.subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }
            }
            #endif

            if headline.isEmpty {
                let cleanScene = sceneLabel.split(separator: " ").first.map(String.init) ?? "STUDIO"
                headline = cleanScene.uppercased()
            }
            if subtitle.isEmpty {
                let year = Calendar.current.component(.year, from: .now)
                subtitle = "Visual Story · \(year)"
            }

            guard let ctx = CGContext(
                data: nil,
                width: Int(canvasW),
                height: Int(canvasH),
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { continue }
            ctx.interpolationQuality = .high
            let fullRect = CGRect(x: 0, y: 0, width: canvasW, height: canvasH)
            ctx.draw(croppedCanvasCG, in: fullRect)

            let colorSpace = CGColorSpaceCreateDeviceRGB()
            if let topGrad = CGGradient(
                colorsSpace: colorSpace,
                colors: [CGColor(red: 0, green: 0, blue: 0, alpha: 0.42), CGColor(red: 0, green: 0, blue: 0, alpha: 0)] as CFArray,
                locations: [0, 1]
            ) {
                ctx.drawLinearGradient(topGrad, start: CGPoint(x: 0, y: canvasH), end: CGPoint(x: 0, y: canvasH * 0.58), options: [])
            }
            if let botGrad = CGGradient(
                colorsSpace: colorSpace,
                colors: [CGColor(red: 0, green: 0, blue: 0, alpha: 0.56), CGColor(red: 0, green: 0, blue: 0, alpha: 0)] as CFArray,
                locations: [0, 1]
            ) {
                ctx.drawLinearGradient(botGrad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: canvasH * 0.34), options: [])
            }

            // Layer 3: Display headline placed behind foreground subject
            let headlineFontSize: CGFloat = headline.count <= 6 ? 250 : (headline.count <= 10 ? 190 : 148)
            drawCenteredCoreText(
                headline,
                in: ctx,
                yBaseline: canvasH - 420,
                maxWidth: canvasW - 140,
                fontSize: headlineFontSize,
                isBold: true,
                color: CGColor(red: 1, green: 1, blue: 1, alpha: 0.94),
                shadowOpacity: 0.25
            )

            // Layer 4: Foreground subject cutout drawn OVER the headline (Apple Depth Effect)
            if let subjectCutoutCG {
                ctx.draw(subjectCutoutCG, in: fullRect)
            }

            // Layer 5: Foreground editorial kicker & subtitle
            drawCenteredCoreText(
                kicker,
                in: ctx,
                yBaseline: canvasH - 130,
                maxWidth: canvasW - 160,
                fontSize: 36,
                isBold: true,
                color: CGColor(red: 1, green: 1, blue: 1, alpha: 0.86),
                shadowOpacity: 0.35
            )
            drawCenteredCoreText(
                subtitle,
                in: ctx,
                yBaseline: 120,
                maxWidth: canvasW - 180,
                fontSize: 44,
                isBold: false,
                color: CGColor(red: 1, green: 1, blue: 1, alpha: 0.92),
                shadowOpacity: 0.45
            )

            guard let finalCG = ctx.makeImage() else { continue }
            let stem = safeStem(from: file.filename, fallback: "DepthCover")
            let destURL = outputDir.appending(
                path: "\(stem)_cover_\(UUID().uuidString.prefix(5)).jpg",
                directoryHint: .notDirectory
            )
            if writeCGImage(finalCG, to: destURL, utType: .jpeg) {
                outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_cover.jpg"))
            }
        }

        guard !outputs.isEmpty else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        onSubProgress?(1.0)
        return outputs
    }

    // MARK: - 163. Vision 26 / Speech + FoundationModels Interactive Executive Briefing Micro-Site (.html)

    /// Transforms any PDF, meeting audio/video, CSV/JSON dataset, or document into a self-contained,
    /// offline Apple Liquid Glass interactive executive briefing webpage (.html) with KPI callouts,
    /// collapsible findings, live action checklist progress bar, and light/dark theme toggle.
    static func generateInteractiveBriefingHTML(
        _ files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, title: String, metricCount: Int, actionCount: Int) {
        guard let firstFile = files.first else {
            throw StudioModernAppleEngineError.emptyDocument
        }
        let ext = URL(filePath: firstFile.filename).pathExtension.lowercased()
        let stem = safeStem(from: firstFile.filename, fallback: "Briefing")
        onSubProgress?(0.18)

        let sourceText: String
        if ext == "pdf" {
            let raw = (try? await StudioAdvancedEngines.extractPDFText(firstFile, startPage: 1, endPage: 10)) ?? ""
            sourceText = raw.trimmingCharacters(in: .whitespacesAndNewlines).count >= 40
                ? raw
                : ((try? await convertDocumentToMarkdown([firstFile]).markdown) ?? "")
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
        onSubProgress?(0.52)

        var title = stem
        var tldr = ""
        var metrics: [(value: String, label: String, context: String)] = []
        var findings: [(heading: String, detail: String)] = []
        var actions: [String] = []

        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            let appLang = Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en"
            let instructions = """
            Create a sharp, boardroom-ready executive briefing from the provided source content.
            Write all text naturally in '\(appLang)'. Every metric, finding, and action must be grounded strictly in the source.
            """
            if let resp = try? await StudioOnDeviceModelProvider.makePermissiveLocalSession(instructions: instructions).respond(
                to: String(trimmed.prefix(3_600)),
                generating: GenerableExecutiveBriefing.self,
                options: GenerationOptions(samplingMode: .greedy)
            ) {
                let c = resp.content
                if !c.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    title = c.title.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                tldr = c.tldr.trimmingCharacters(in: .whitespacesAndNewlines)
                for raw in c.metrics {
                    let parts = raw.components(separatedBy: "::").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    if parts.count >= 2, !parts[0].isEmpty, !parts[1].isEmpty {
                        metrics.append((parts[0], parts[1], parts.count >= 3 ? parts[2] : ""))
                    }
                }
                for raw in c.findings {
                    let parts = raw.components(separatedBy: "::").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    if parts.count >= 2, !parts[0].isEmpty, !parts[1].isEmpty {
                        findings.append((parts[0], parts.dropFirst().joined(separator: " ")))
                    }
                }
                actions = c.actions.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            }
        }
        #endif

        let sentences = trimmed
            .replacingOccurrences(of: "\n", with: " ")
            .components(separatedBy: ". ")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 16 }
        if tldr.isEmpty {
            tldr = sentences.prefix(2).joined(separator: ". ")
        }
        if metrics.isEmpty {
            let words = trimmed.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
            let readMin = max(1, Int(ceil(Double(words) / 200.0)))
            metrics = [
                ("\(words)", "Words", "Source volume"),
                ("\(readMin) min", "Read Time", "Estimated"),
                ("\(files.count)", "Source Files", ext.uppercased())
            ]
        }
        if findings.isEmpty {
            for (idx, sent) in sentences.prefix(4).enumerated() {
                findings.append(("Key Point \(idx + 1)", sent))
            }
        }
        if actions.isEmpty {
            actions = ["Review key findings with stakeholders", "Share finalized briefing", "Track follow-up milestones"]
        }

        onSubProgress?(0.84)

        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;")
             .replacingOccurrences(of: "<", with: "&lt;")
             .replacingOccurrences(of: ">", with: "&gt;")
             .replacingOccurrences(of: "\"", with: "&quot;")
        }

        let metricsHTML = metrics.prefix(4).map { m in
            """
            <div class="kpi glass">
              <div class="kpi-val">\(esc(m.value))</div>
              <div class="kpi-label">\(esc(m.label))</div>
              \(m.context.isEmpty ? "" : "<div class=\"kpi-sub\">\(esc(m.context))</div>")
            </div>
            """
        }.joined(separator: "\n")

        let findingsHTML = findings.prefix(6).enumerated().map { idx, f in
            """
            <details class="finding glass" \(idx < 2 ? "open" : "")>
              <summary><span>\(esc(f.heading))</span></summary>
              <p>\(esc(f.detail))</p>
            </details>
            """
        }.joined(separator: "\n")

        let actionsHTML = actions.prefix(6).enumerated().map { idx, a in
            """
            <label class="todo-item">
              <input type="checkbox" onchange="updateProgress()" data-idx="\(idx)" />
              <span>\(esc(a))</span>
            </label>
            """
        }.joined(separator: "\n")

        let html = """
        <!DOCTYPE html>
        <html lang="en">
        <head>
        <meta charset="utf-8" />
        <meta name="viewport" content="width=device-width,initial-scale=1" />
        <title>\(esc(title))</title>
        <style>
          :root { --bg: #f5f5f7; --fg: #1d1d1f; --muted: #6e6e73; --glass: rgba(255,255,255,0.72); --border: rgba(0,0,0,0.08); --accent: #f26b3d; }
          [data-theme="dark"] { --bg: #0c0c0e; --fg: #f5f5f7; --muted: #98989d; --glass: rgba(30,30,34,0.72); --border: rgba(255,255,255,0.12); --accent: #ff8a5c; }
          * { box-sizing: border-box; }
          body { margin: 0; font-family: -apple-system, BlinkMacSystemFont, "SF Pro Display", sans-serif; background: radial-gradient(circle at 12% 10%, rgba(242,107,61,0.12), transparent 42%), var(--bg); color: var(--fg); padding: 24px 18px 40px; line-height: 1.55; transition: background .25s, color .25s; }
          .wrap { max-width: 780px; margin: 0 auto; }
          .glass { background: var(--glass); backdrop-filter: blur(22px) saturate(160%); -webkit-backdrop-filter: blur(22px) saturate(160%); border: 1px solid var(--border); border-radius: 18px; }
          header { display: flex; justify-content: space-between; align-items: flex-start; gap: 12px; margin-bottom: 18px; }
          h1 { margin: 0 0 6px; font-size: 24px; letter-spacing: -0.02em; }
          .tldr { margin: 0; color: var(--muted); font-size: 14px; }
          .theme-btn { border: 1px solid var(--border); background: var(--glass); color: var(--fg); border-radius: 999px; padding: 7px 13px; font-size: 12px; font-weight: 600; cursor: pointer; white-space: nowrap; }
          .kpis { display: grid; grid-template-columns: repeat(auto-fit, minmax(150px, 1fr)); gap: 10px; margin: 18px 0; }
          .kpi { padding: 14px 16px; }
          .kpi-val { font-size: 22px; font-weight: 700; color: var(--accent); letter-spacing: -0.02em; }
          .kpi-label { font-size: 12px; font-weight: 600; margin-top: 2px; }
          .kpi-sub { font-size: 11px; color: var(--muted); margin-top: 2px; }
          h2 { font-size: 13px; text-transform: uppercase; letter-spacing: 0.06em; color: var(--muted); margin: 22px 0 10px; }
          .finding { padding: 12px 16px; margin-bottom: 8px; }
          .finding summary { font-weight: 600; font-size: 14px; cursor: pointer; list-style: none; }
          .finding p { margin: 8px 0 2px; font-size: 13.5px; color: var(--muted); }
          .todos { padding: 14px 16px; }
          .bar-track { height: 6px; border-radius: 99px; background: var(--border); overflow: hidden; margin-bottom: 12px; }
          .bar-fill { height: 100%; width: 0%; background: linear-gradient(90deg, var(--accent), #f0478a); transition: width .25s ease; }
          .todo-item { display: flex; align-items: flex-start; gap: 10px; padding: 7px 0; font-size: 13.5px; cursor: pointer; }
          .todo-item input:checked + span { text-decoration: line-through; color: var(--muted); }
          @media print { .theme-btn { display: none; } body { background: #fff; color: #000; } }
        </style>
        </head>
        <body>
        <div class="wrap">
          <header>
            <div>
              <h1>\(esc(title))</h1>
              <p class="tldr">\(esc(tldr))</p>
            </div>
            <button class="theme-btn" onclick="toggleTheme()">Theme</button>
          </header>
          <section class="kpis">\(metricsHTML)</section>
          <h2>Key Findings</h2>
          \(findingsHTML)
          <h2>Action Checklist (<span id="done-count">0</span>/\(min(actions.count, 6)))</h2>
          <section class="todos glass">
            <div class="bar-track"><div class="bar-fill" id="prog-fill"></div></div>
            \(actionsHTML)
          </section>
        </div>
        <script>
          function toggleTheme() {
            const cur = document.documentElement.getAttribute('data-theme');
            document.documentElement.setAttribute('data-theme', cur === 'dark' ? 'light' : 'dark');
          }
          function updateProgress() {
            const boxes = Array.from(document.querySelectorAll('.todo-item input'));
            const done = boxes.filter(b => b.checked).length;
            document.getElementById('done-count').textContent = done;
            document.getElementById('prog-fill').style.width = (boxes.length ? (done / boxes.length * 100) : 0) + '%';
          }
          if (window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches) {
            document.documentElement.setAttribute('data-theme', 'dark');
          }
        </script>
        </body>
        </html>
        """

        let outputDir = try studioOutputDirectory()
        let destURL = outputDir.appending(
            path: "\(stem)_briefing_\(UUID().uuidString.prefix(5)).html",
            directoryHint: .notDirectory
        )
        try html.write(to: destURL, atomically: true, encoding: .utf8)
        onSubProgress?(1.0)
        return (
            makeOutputFile(url: destURL, filename: "\(stem)_briefing.html"),
            title,
            min(metrics.count, 4),
            min(actions.count, 6)
        )
    }

    // MARK: - 164. Vision Instance Mask + CoreImage + CoreGraphics Product Studio Packshot

    /// Isolates any product/object from a casual photo via Vision Foreground Instance Mask,
    /// frames it tightly with optical center-of-mass balance on a clean studio sweep backdrop,
    /// and renders a realistic soft elliptical contact shadow underneath.
    static func generateProductStudioPackshot(
        _ files: [IntentFile],
        style: String = "clean",
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [StudioOutputFile] {
        let imageFiles = files.filter { StudioWorkspaceModel.isImageFile($0) }
        guard !imageFiles.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile("at least one product photo")
        }

        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext(options: [.useSoftwareRenderer: false])
        var outputs: [StudioOutputFile] = []

        for (index, file) in imageFiles.enumerated() {
            try Task.checkCancellation()
            onSubProgress?(0.15 + 0.80 * (Double(index) / Double(max(imageFiles.count, 1))))
            let (localURL, ownsTemp) = try materialize(file, fallbackExtension: "jpg")
            defer { if ownsTemp { try? FileManager.default.removeItem(at: localURL) } }

            guard let sourceCG = loadOrientedCGImage(from: localURL, context: ciContext) else { continue }
            let maskRequest = VNGenerateForegroundInstanceMaskRequest()
            let handler = VNImageRequestHandler(cgImage: sourceCG, options: [:])
            try? handler.perform([maskRequest])
            guard let observation = maskRequest.results?.first,
                  !observation.allInstances.isEmpty,
                  let maskBuffer = try? observation.generateScaledMaskForImage(forInstances: observation.allInstances, from: handler) else {
                continue
            }

            let baseCI = CIImage(cgImage: sourceCG)
            let extent = baseCI.extent
            var maskCI = CIImage(cvPixelBuffer: maskBuffer)
            if maskCI.extent.width > 0 && maskCI.extent.height > 0 {
                maskCI = maskCI.transformed(by: CGAffineTransform(
                    scaleX: extent.width / maskCI.extent.width,
                    y: extent.height / maskCI.extent.height
                )).cropped(to: extent)
            }
            let clearBG = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0)).cropped(to: extent)
            guard let blend = CIFilter(name: "CIBlendWithMask") else { continue }
            blend.setValue(baseCI, forKey: kCIInputImageKey)
            blend.setValue(clearBG, forKey: kCIInputBackgroundImageKey)
            blend.setValue(maskCI, forKey: kCIInputMaskImageKey)
            guard let cutoutCI = blend.outputImage?.cropped(to: extent),
                  let cutoutCG = ciContext.createCGImage(cutoutCI, from: extent) else { continue }

            let tightRect = alphaBoundingBox(of: cutoutCG) ?? CGRect(x: 0, y: 0, width: cutoutCG.width, height: cutoutCG.height)
            let croppedSubject = cutoutCG.cropping(to: tightRect) ?? cutoutCG

            let canvasSide: CGFloat = 1600
            guard let ctx = CGContext(
                data: nil,
                width: Int(canvasSide),
                height: Int(canvasSide),
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { continue }
            ctx.interpolationQuality = .high

            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let lowerStyle = style.lowercased()
            let topColor: CGColor
            let bottomColor: CGColor
            let shadowAlpha: CGFloat
            if lowerStyle.contains("dark") || lowerStyle.contains("midnight") || lowerStyle.contains("다크") {
                topColor = CGColor(red: 0.14, green: 0.15, blue: 0.18, alpha: 1)
                bottomColor = CGColor(red: 0.07, green: 0.08, blue: 0.10, alpha: 1)
                shadowAlpha = 0.55
            } else if lowerStyle.contains("warm") || lowerStyle.contains("sand") || lowerStyle.contains("웜") {
                topColor = CGColor(red: 0.97, green: 0.95, blue: 0.91, alpha: 1)
                bottomColor = CGColor(red: 0.89, green: 0.85, blue: 0.79, alpha: 1)
                shadowAlpha = 0.24
            } else {
                topColor = CGColor(red: 0.985, green: 0.987, blue: 0.992, alpha: 1)
                bottomColor = CGColor(red: 0.90, green: 0.915, blue: 0.935, alpha: 1)
                shadowAlpha = 0.22
            }

            if let bgGrad = CGGradient(colorsSpace: colorSpace, colors: [topColor, bottomColor] as CFArray, locations: [0, 1]) {
                ctx.drawLinearGradient(bgGrad, start: CGPoint(x: 0, y: canvasSide), end: CGPoint(x: 0, y: 0), options: [])
            }
            if let keyLight = CGGradient(
                colorsSpace: colorSpace,
                colors: [CGColor(red: 1, green: 1, blue: 1, alpha: 0.28), CGColor(red: 1, green: 1, blue: 1, alpha: 0)] as CFArray,
                locations: [0, 1]
            ) {
                ctx.drawRadialGradient(
                    keyLight,
                    startCenter: CGPoint(x: canvasSide * 0.5, y: canvasSide * 0.78),
                    startRadius: 40,
                    endCenter: CGPoint(x: canvasSide * 0.5, y: canvasSide * 0.65),
                    endRadius: canvasSide * 0.62,
                    options: []
                )
            }

            let maxSubjectW = canvasSide * 0.72
            let maxSubjectH = canvasSide * 0.70
            let subW = CGFloat(croppedSubject.width)
            let subH = CGFloat(croppedSubject.height)
            let fitScale = min(maxSubjectW / max(subW, 1), maxSubjectH / max(subH, 1))
            let targetW = subW * fitScale
            let targetH = subH * fitScale
            let targetX = (canvasSide - targetW) / 2.0
            let targetY = (canvasSide - targetH) * 0.48

            // Realistic elliptical contact shadow beneath the product
            ctx.saveGState()
            let shadowW = targetW * 0.78
            let shadowH = max(36, targetW * 0.11)
            let shadowCenter = CGPoint(x: canvasSide * 0.5, y: targetY + shadowH * 0.15)
            ctx.translateBy(x: shadowCenter.x, y: shadowCenter.y)
            ctx.scaleBy(x: 1.0, y: shadowH / max(shadowW, 1))
            if let shadowGrad = CGGradient(
                colorsSpace: colorSpace,
                colors: [
                    CGColor(red: 0, green: 0, blue: 0, alpha: shadowAlpha),
                    CGColor(red: 0, green: 0, blue: 0, alpha: shadowAlpha * 0.35),
                    CGColor(red: 0, green: 0, blue: 0, alpha: 0)
                ] as CFArray,
                locations: [0, 0.55, 1.0]
            ) {
                ctx.drawRadialGradient(
                    shadowGrad,
                    startCenter: .zero,
                    startRadius: 0,
                    endCenter: .zero,
                    endRadius: shadowW * 0.5,
                    options: []
                )
            }
            ctx.restoreGState()

            ctx.draw(croppedSubject, in: CGRect(x: targetX, y: targetY, width: targetW, height: targetH))

            guard let finalCG = ctx.makeImage() else { continue }
            let stem = safeStem(from: file.filename, fallback: "Packshot")
            let destURL = outputDir.appending(
                path: "\(stem)_packshot_\(UUID().uuidString.prefix(5)).jpg",
                directoryHint: .notDirectory
            )
            if writeCGImage(finalCG, to: destURL, utType: .jpeg) {
                outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_packshot.jpg"))
            }
        }

        guard !outputs.isEmpty else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        onSubProgress?(1.0)
        return outputs
    }

    private static func drawCenteredCoreText(
        _ text: String,
        in ctx: CGContext,
        yBaseline: CGFloat,
        maxWidth: CGFloat,
        fontSize: CGFloat,
        isBold: Bool,
        color: CGColor,
        shadowOpacity: CGFloat
    ) {
        let uiType: CTFontUIFontType = isBold ? .emphasizedSystem : .system
        var activeFont = CTFontCreateUIFontForLanguage(uiType, fontSize, nil)
            ?? CTFontCreateWithName("HelveticaNeue-Bold" as CFString, fontSize, nil)
        func makeLine(font: CTFont) -> CTLine {
            let attrs: [CFString: Any] = [
                kCTFontAttributeName: font,
                kCTForegroundColorAttributeName: color
            ]
            let attrStr = CFAttributedStringCreate(nil, text as CFString, attrs as CFDictionary)!
            return CTLineCreateWithAttributedString(attrStr)
        }
        var line = makeLine(font: activeFont)
        let bounds = CTLineGetTypographicBounds(line, nil, nil, nil)
        if bounds > maxWidth && bounds > 0 {
            let shrink = max(0.35, maxWidth / CGFloat(bounds))
            activeFont = CTFontCreateUIFontForLanguage(uiType, fontSize * shrink, nil)
                ?? CTFontCreateWithName("HelveticaNeue-Bold" as CFString, fontSize * shrink, nil)
            line = makeLine(font: activeFont)
        }
        let finalWidth = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        let xPos = (CGFloat(ctx.width) - finalWidth) / 2.0
        ctx.saveGState()
        if shadowOpacity > 0 {
            ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 18, color: CGColor(red: 0, green: 0, blue: 0, alpha: shadowOpacity))
        }
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: xPos, y: yBaseline)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    private static func alphaBoundingBox(of cgImage: CGImage) -> CGRect? {
        let sampleSide = 128
        var pixels = [UInt8](repeating: 0, count: sampleSide * sampleSide * 4)
        guard let ctx = CGContext(
            data: &pixels,
            width: sampleSide,
            height: sampleSide,
            bitsPerComponent: 8,
            bytesPerRow: sampleSide * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.interpolationQuality = .low
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: sampleSide, height: sampleSide))
        var minX = sampleSide, minY = sampleSide, maxX = -1, maxY = -1
        for y in 0..<sampleSide {
            for x in 0..<sampleSide {
                let a = pixels[(y * sampleSide + x) * 4 + 3]
                if a > 24 {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        let sx = CGFloat(cgImage.width) / CGFloat(sampleSide)
        let sy = CGFloat(cgImage.height) / CGFloat(sampleSide)
        return CGRect(
            x: max(0, floor(CGFloat(minX) * sx)),
            y: max(0, floor(CGFloat(minY) * sy)),
            width: min(CGFloat(cgImage.width), ceil(CGFloat(maxX - minX + 1) * sx)),
            height: min(CGFloat(cgImage.height), ceil(CGFloat(maxY - minY + 1) * sy))
        )
    }

    // MARK: - 165. Vision 26 + FoundationModels Batch Receipt & Invoice Expense Ledger (.csv)

    /// Reads 1 or multiple receipt/invoice photos or PDFs using Vision `RecognizeDocumentsRequest`
    /// and on-device `FoundationModels` `@Generable` to build a clean, import-ready `.csv` expense ledger
    /// (which opens directly in Studio's interactive Liquid Glass CSV Table + Swift Charts view).
    static func extractExpenseLedgerCSV(
        _ files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, markdown: String, entryCount: Int) {
        guard !files.isEmpty else {
            throw StudioModernAppleEngineError.emptyDocument
        }

        struct ExpenseRow {
            var date: String
            var merchant: String
            var category: String
            var amount: Double
            var currency: String
            var memo: String
            var sourceFile: String
        }

        var rows: [ExpenseRow] = []
        let targetFiles = Array(files.prefix(12))

        for (idx, file) in targetFiles.enumerated() {
            try Task.checkCancellation()
            onSubProgress?(0.10 + 0.78 * (Double(idx) / Double(max(targetFiles.count, 1))))
            let ext = URL(filePath: file.filename).pathExtension.lowercased()
            let extractedText: String
            if ext == "pdf" {
                let raw = (try? await StudioAdvancedEngines.extractPDFText(file, startPage: 1, endPage: 3)) ?? ""
                extractedText = raw.trimmingCharacters(in: .whitespacesAndNewlines).count >= 20
                    ? raw
                    : ((try? await convertDocumentToMarkdown([file]).markdown) ?? "")
            } else if StudioWorkspaceModel.isImageFile(file) {
                extractedText = (try? await convertDocumentToMarkdown([file]).markdown) ?? ""
            } else {
                extractedText = (try? StudioAdvancedEngines.readTextFile(file)) ?? ""
            }
            let trimmed = extractedText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            var parsed: ExpenseRow?
            #if canImport(FoundationModels)
            if case .available = SystemLanguageModel.default.availability {
                let appLang = Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en"
                let instructions = """
                Extract structured expense fields from this receipt or invoice text.
                Preserve exact numbers and dates. Write category and memo in '\(appLang)'.
                Return totalAmount as a plain number with digits and optional decimal point only.
                """
                if let resp = try? await StudioOnDeviceModelProvider.makePermissiveLocalSession(instructions: instructions).respond(
                    to: String(trimmed.prefix(2_400)),
                    generating: GenerableExpenseEntry.self,
                    options: GenerationOptions(samplingMode: .greedy)
                ) {
                    let c = resp.content
                    let cleanedAmt = c.totalAmount.filter { $0.isNumber || $0 == "." }
                    let numericAmt = Double(cleanedAmt) ?? 0
                    parsed = ExpenseRow(
                        date: c.date.trimmingCharacters(in: .whitespacesAndNewlines),
                        merchant: c.merchant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? safeStem(from: file.filename, fallback: "Receipt")
                            : c.merchant.trimmingCharacters(in: .whitespacesAndNewlines),
                        category: c.category.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? "General"
                            : c.category.trimmingCharacters(in: .whitespacesAndNewlines),
                        amount: numericAmt,
                        currency: c.currency.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? (trimmed.contains("₩") || trimmed.contains("원") ? "KRW" : "USD")
                            : c.currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
                        memo: c.memo.trimmingCharacters(in: .whitespacesAndNewlines),
                        sourceFile: file.filename
                    )
                }
            }
            #endif

            if parsed == nil {
                var fallbackDate = ""
                if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue),
                   let match = detector.firstMatch(in: trimmed, range: NSRange(location: 0, length: min((trimmed as NSString).length, 4_000))),
                   let d = match.date {
                    let df = DateFormatter()
                    df.locale = Locale(identifier: "en_US_POSIX")
                    df.dateFormat = "yyyy-MM-dd"
                    fallbackDate = df.string(from: d)
                }
                var bestAmount: Double = 0
                if let rx = try? NSRegularExpression(pattern: #"(?:[$₩€¥]\s*)?([0-9]{1,3}(?:,[0-9]{3})+|[0-9]+(?:\.[0-9]{2}))"#) {
                    let ns = trimmed as NSString
                    for m in rx.matches(in: trimmed, range: NSRange(location: 0, length: min(ns.length, 4_000))) {
                        if let r = Range(m.range(at: 1), in: trimmed),
                           let val = Double(trimmed[r].replacingOccurrences(of: ",", with: "")),
                           val > bestAmount, val < 100_000_000 {
                            bestAmount = val
                        }
                    }
                }
                let firstNonEmpty = trimmed.components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .first { $0.count >= 2 && !$0.hasPrefix("#") } ?? safeStem(from: file.filename, fallback: "Receipt")
                let currency = (trimmed.contains("₩") || trimmed.contains("원")) ? "KRW" : (trimmed.contains("¥") ? "JPY" : (trimmed.contains("€") ? "EUR" : "USD"))
                parsed = ExpenseRow(
                    date: fallbackDate,
                    merchant: String(firstNonEmpty.prefix(36)),
                    category: "General",
                    amount: bestAmount,
                    currency: currency,
                    memo: "",
                    sourceFile: file.filename
                )
            }
            if let row = parsed {
                rows.append(row)
            }
        }

        guard !rows.isEmpty else {
            throw StudioModernAppleEngineError.emptyDocument
        }

        func csvEsc(_ s: String) -> String {
            let clean = s.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\"", with: "\"\"")
            return (clean.contains(",") || clean.contains("\"")) ? "\"\(clean)\"" : clean
        }

        var csvLines = ["Date,Merchant,Category,Amount,Currency,Memo,Source"]
        var categoryTotals: [String: Double] = [:]
        var grandTotal: Double = 0
        let primaryCurrency = rows.first?.currency ?? "USD"

        for r in rows {
            let amtStr = r.amount.truncatingRemainder(dividingBy: 1) == 0
                ? String(format: "%.0f", r.amount)
                : String(format: "%.2f", r.amount)
            csvLines.append([
                csvEsc(r.date),
                csvEsc(r.merchant),
                csvEsc(r.category),
                amtStr,
                csvEsc(r.currency),
                csvEsc(r.memo),
                csvEsc(r.sourceFile)
            ].joined(separator: ","))
            categoryTotals[r.category, default: 0] += r.amount
            grandTotal += r.amount
        }

        let totalFormatted = grandTotal.truncatingRemainder(dividingBy: 1) == 0
            ? String(format: "%.0f", grandTotal)
            : String(format: "%.2f", grandTotal)
        var mdLines: [String] = [
            "# \(String(localized: "Expense Ledger")) (\(rows.count))",
            "**\(String(localized: "Total"))**: \(totalFormatted) \(primaryCurrency)"
        ]
        let sortedCats = categoryTotals.sorted { $0.value > $1.value }
        if !sortedCats.isEmpty {
            mdLines.append(sortedCats.map { cat, val in
                let vStr = val.truncatingRemainder(dividingBy: 1) == 0 ? String(format: "%.0f", val) : String(format: "%.2f", val)
                return "- **\(cat)**: \(vStr) \(primaryCurrency)"
            }.joined(separator: "\n"))
        }

        let outputFile = try StudioAdvancedEngines.saveTextDocument(
            title: "ExpenseLedger_\(rows.count)items",
            content: csvLines.joined(separator: "\n"),
            fileExtension: "csv"
        )
        onSubProgress?(1.0)
        return (outputFile, mdLines.joined(separator: "\n\n"), rows.count)
    }

    // MARK: - 166. Speech + AVFoundation + CoreGraphics + FoundationModels Audiogram Quote Video (.mp4)

    /// Transcribes spoken audio or video on-device, uses `FoundationModels` to pick the single most
    /// shareable quote + headline, and renders a 1080x1080 Liquid-Glass animated Audiogram MP4 video
    /// with a real-time reactive PCM waveform and muxed original audio.
    static func createAudiogramQuoteVideo(
        _ files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, headline: String, quote: String) {
        guard let firstFile = files.first else {
            throw StudioModernAppleEngineError.emptyDocument
        }
        onSubProgress?(0.10)

        let src = try materialize(firstFile, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }
        let stem = safeStem(from: firstFile.filename, fallback: "Audiogram")

        var transcriptText = ""
        let srtIntent = GenerateVideoSubtitlesIntent()
        srtIntent.inputFile = firstFile
        if let srtRes = try? await srtIntent.perform(),
           let srtFile = srtRes.value,
           let rawSRT = try? StudioAdvancedEngines.readTextFile(srtFile) {
            let cues = parseSubtitleCues(from: rawSRT)
            transcriptText = cues.map(\.text).joined(separator: " ")
        }
        onSubProgress?(0.30)

        var headline = stem
        var quote = transcriptText.isEmpty
            ? String(localized: "Studio Audio Highlight")
            : String(transcriptText.prefix(132))
        var badge = "STUDIO AUDIOGRAM"

        #if canImport(FoundationModels)
        if !transcriptText.isEmpty, case .available = SystemLanguageModel.default.availability {
            let appLang = Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en"
            let instructions = """
            Pick the single most shareable, memorable quote from this transcript for a square social audiogram video card.
            Write headline, quote, and badge naturally in '\(appLang)'. Keep quote under 130 characters.
            """
            if let resp = try? await StudioOnDeviceModelProvider.makePermissiveLocalSession(instructions: instructions).respond(
                to: String(transcriptText.prefix(2_600)),
                generating: GenerableAudiogramHighlight.self,
                options: GenerationOptions(samplingMode: .greedy)
            ) {
                let c = resp.content
                if !c.headline.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    headline = c.headline.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if !c.quote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    quote = c.quote.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if !c.badge.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    badge = c.badge.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                }
            }
        }
        #endif
        onSubProgress?(0.45)

        let (clipDuration, envelope): (Double, [Float]) = await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            let rawDur = (try? await asset.load(.duration)).map { CMTimeGetSeconds($0) } ?? 10.0
            let safeDur = max(3.0, min(rawDur.isFinite ? rawDur : 10.0, 12.0))
            let barBins = max(24, Int((safeDur * 24.0).rounded()))
            let env = await extractAudioEnvelope(from: asset, duration: safeDur, binCount: barBins)
            return (safeDur, env)
        }

        let outputDir = try studioOutputDirectory()
        let videoOnlyURL = outputDir.appending(path: "\(stem)_audiogram_vid_\(UUID().uuidString.prefix(5)).mp4", directoryHint: .notDirectory)
        defer { try? OutputPathUtilities.removeFileIfExists(at: videoOnlyURL) }

        let fps = 24
        let totalFrames = max(24, Int((clipDuration * Double(fps)).rounded()))
        let side = 1080

        let writer = try AVAssetWriter(outputURL: videoOnlyURL, fileType: .mp4)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: side,
            AVVideoHeightKey: side
        ]
        let writerInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        writerInput.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: writerInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: side,
                kCVPixelBufferHeightKey as String: side
            ]
        )
        guard writer.canAdd(writerInput) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        writer.add(writerInput)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        let quoteLines = wrapTextLines(quote, maxCharsPerLine: quote.unicodeScalars.contains(where: { $0.value > 0x2E80 }) ? 20 : 32, maxLines: 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        for frameIdx in 0..<totalFrames {
            try Task.checkCancellation()
            while !writerInput.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(5))
            }
            var pixelBuffer: CVPixelBuffer?
            if let pool = adaptor.pixelBufferPool {
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBuffer)
            } else {
                CVPixelBufferCreate(nil, side, side, kCVPixelFormatType_32BGRA, nil, &pixelBuffer)
            }
            guard let pb = pixelBuffer else { continue }
            CVPixelBufferLockBaseAddress(pb, [])
            if let base = CVPixelBufferGetBaseAddress(pb),
               let ctx = CGContext(
                data: base,
                width: side,
                height: side,
                bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
               ) {
                let progress = Double(frameIdx) / Double(max(totalFrames - 1, 1))
                let phase = progress * Double.pi * 2.0
                let w = CGFloat(side)
                let h = CGFloat(side)

                if let bgGrad = CGGradient(
                    colorsSpace: colorSpace,
                    colors: [
                        CGColor(red: 0.07, green: 0.08, blue: 0.13, alpha: 1),
                        CGColor(red: 0.12, green: 0.08, blue: 0.18, alpha: 1)
                    ] as CFArray,
                    locations: [0, 1]
                ) {
                    ctx.drawLinearGradient(bgGrad, start: CGPoint(x: 0, y: h), end: CGPoint(x: w, y: 0), options: [])
                }

                let orb1Center = CGPoint(x: w * (0.28 + 0.08 * sin(phase)), y: h * (0.76 + 0.05 * cos(phase)))
                if let orb1 = CGGradient(
                    colorsSpace: colorSpace,
                    colors: [CGColor(red: 0.95, green: 0.42, blue: 0.24, alpha: 0.34), CGColor(red: 0.95, green: 0.42, blue: 0.24, alpha: 0)] as CFArray,
                    locations: [0, 1]
                ) {
                    ctx.drawRadialGradient(orb1, startCenter: orb1Center, startRadius: 10, endCenter: orb1Center, endRadius: 420, options: [])
                }
                let orb2Center = CGPoint(x: w * (0.74 + 0.07 * cos(phase)), y: h * (0.28 + 0.06 * sin(phase)))
                if let orb2 = CGGradient(
                    colorsSpace: colorSpace,
                    colors: [CGColor(red: 0.94, green: 0.28, blue: 0.54, alpha: 0.32), CGColor(red: 0.94, green: 0.28, blue: 0.54, alpha: 0)] as CFArray,
                    locations: [0, 1]
                ) {
                    ctx.drawRadialGradient(orb2, startCenter: orb2Center, startRadius: 10, endCenter: orb2Center, endRadius: 400, options: [])
                }

                let cardRect = CGRect(x: 78, y: 92, width: w - 156, height: h - 184)
                let cardPath = CGPath(roundedRect: cardRect, cornerWidth: 44, cornerHeight: 44, transform: nil)
                ctx.saveGState()
                ctx.addPath(cardPath)
                ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.075))
                ctx.fillPath()
                ctx.addPath(cardPath)
                ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.20))
                ctx.setLineWidth(2.0)
                ctx.strokePath()
                ctx.restoreGState()

                drawCenteredCoreText(badge, in: ctx, yBaseline: h - 188, maxWidth: w - 240, fontSize: 24, isBold: true, color: CGColor(red: 1.0, green: 0.56, blue: 0.38, alpha: 0.95), shadowOpacity: 0)
                drawCenteredCoreText(headline, in: ctx, yBaseline: h - 256, maxWidth: w - 240, fontSize: 44, isBold: true, color: CGColor(red: 1, green: 1, blue: 1, alpha: 0.96), shadowOpacity: 0.25)

                let lineSpacing: CGFloat = 58
                let startY: CGFloat = 585 + CGFloat(max(0, quoteLines.count - 1)) * (lineSpacing * 0.45)
                for (lIdx, lineText) in quoteLines.enumerated() {
                    let decorated = lIdx == 0 ? "“\(lineText)" + (quoteLines.count == 1 ? "”" : "") : (lIdx == quoteLines.count - 1 ? "\(lineText)”" : lineText)
                    drawCenteredCoreText(
                        decorated,
                        in: ctx,
                        yBaseline: startY - CGFloat(lIdx) * lineSpacing,
                        maxWidth: w - 250,
                        fontSize: 40,
                        isBold: false,
                        color: CGColor(red: 1, green: 1, blue: 1, alpha: 0.90),
                        shadowOpacity: 0.18
                    )
                }

                let barCount = 36
                let waveWidth: CGFloat = w - 280
                let startX: CGFloat = 140
                let spacing: CGFloat = 8
                let barW = (waveWidth - CGFloat(barCount - 1) * spacing) / CGFloat(barCount)
                let waveCenterY: CGFloat = 248
                let playedCutoff = Int(progress * Double(barCount))
                let envCenter = min(max(Int(progress * Double(max(envelope.count - 1, 1))), 0), max(envelope.count - 1, 0))

                for b in 0..<barCount {
                    let offsetIdx = min(max(envCenter + (b - barCount / 2), 0), max(envelope.count - 1, 0))
                    let amp = envelope.isEmpty ? 0.35 : CGFloat(envelope[offsetIdx])
                    let pulse = 0.85 + 0.15 * sin(phase * 3.0 + Double(b) * 0.45)
                    let barH = max(14, min(124, (18 + amp * 108) * CGFloat(pulse)))
                    let bx = startX + CGFloat(b) * (barW + spacing)
                    let by = waveCenterY - barH / 2.0
                    let barRect = CGRect(x: bx, y: by, width: barW, height: barH)
                    let barPath = CGPath(roundedRect: barRect, cornerWidth: barW / 2.0, cornerHeight: barW / 2.0, transform: nil)
                    ctx.addPath(barPath)
                    if b <= playedCutoff {
                        ctx.setFillColor(CGColor(red: 0.98, green: 0.46, blue: 0.30, alpha: 0.95))
                    } else {
                        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.24))
                    }
                    ctx.fillPath()
                }

                let trackRect = CGRect(x: 140, y: 146, width: waveWidth, height: 5)
                ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.14))
                ctx.addPath(CGPath(roundedRect: trackRect, cornerWidth: 2.5, cornerHeight: 2.5, transform: nil))
                ctx.fillPath()
                let fillRect = CGRect(x: 140, y: 146, width: max(8, waveWidth * CGFloat(progress)), height: 5)
                ctx.setFillColor(CGColor(red: 0.98, green: 0.46, blue: 0.30, alpha: 0.95))
                ctx.addPath(CGPath(roundedRect: fillRect, cornerWidth: 2.5, cornerHeight: 2.5, transform: nil))
                ctx.fillPath()
            }
            CVPixelBufferUnlockBaseAddress(pb, [])

            let pts = CMTime(value: CMTimeValue(frameIdx), timescale: CMTimeScale(fps))
            adaptor.append(pb, withPresentationTime: pts)
            if frameIdx.isMultiple(of: 12) {
                onSubProgress?(0.45 + 0.38 * (Double(frameIdx) / Double(totalFrames)))
            }
        }

        writerInput.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw StudioAdvancedEngineError.exportFailed
        }

        let finalURL = outputDir.appending(path: "\(stem)_audiogram_\(UUID().uuidString.prefix(5)).mp4", directoryHint: .notDirectory)
        let muxedSuccess: Bool = await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let comp = AVMutableComposition()
            let vidAsset = AVURLAsset(url: videoOnlyURL)
            let audAsset = AVURLAsset(url: src.url)
            let range = CMTimeRange(start: .zero, duration: CMTime(seconds: clipDuration, preferredTimescale: 600))
            if let vTrack = try? await vidAsset.loadTracks(withMediaType: .video).first,
               let compV = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) {
                try? compV.insertTimeRange(range, of: vTrack, at: .zero)
            }
            if let aTrack = try? await audAsset.loadTracks(withMediaType: .audio).first,
               let compA = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                let audDur = (try? await audAsset.load(.duration)) ?? range.duration
                let safeRange = CMTimeRange(start: .zero, duration: min(range.duration, audDur))
                try? compA.insertTimeRange(safeRange, of: aTrack, at: .zero)
            }
            guard let exporter = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else {
                return false
            }
            do {
                try await exporter.export(to: finalURL, as: .mp4)
                return FileManager.default.fileExists(atPath: finalURL.path(percentEncoded: false))
            } catch {
                return false
            }
        }

        if !muxedSuccess {
            try FileManager.default.copyItem(at: videoOnlyURL, to: finalURL)
        }
        onSubProgress?(1.0)
        return (makeOutputFile(url: finalURL, filename: "\(stem)_audiogram.mp4"), headline, quote)
    }

    private static func extractAudioEnvelope(from asset: AVURLAsset, duration: Double, binCount: Int) async -> [Float] {
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
              let reader = try? AVAssetReader(asset: asset) else {
            return (0..<binCount).map { i in Float(0.25 + 0.55 * abs(sin(Double(i) * 0.35))) }
        }
        reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: duration, preferredTimescale: 600))
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsNonInterleaved: false,
            AVSampleRateKey: 8_000,
            AVNumberOfChannelsKey: 1
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        guard reader.canAdd(output) else {
            return Array(repeating: 0.4, count: binCount)
        }
        reader.add(output)
        reader.startReading()

        var samples: [Float] = []
        while let buf = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buf) else { continue }
            let len = CMBlockBufferGetDataLength(block)
            var data = Data(count: len)
            data.withUnsafeMutableBytes { raw in
                if let base = raw.baseAddress {
                    _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: len, destination: base)
                }
            }
            data.withUnsafeBytes { raw in
                let ptr = raw.bindMemory(to: Int16.self)
                for i in stride(from: 0, to: ptr.count, by: 8) {
                    samples.append(abs(Float(ptr[i])) / Float(Int16.max))
                }
            }
        }
        guard !samples.isEmpty else { return Array(repeating: 0.35, count: binCount) }
        let chunk = max(1, samples.count / binCount)
        var peaks = [Float](repeating: 0.15, count: binCount)
        var maxPeak: Float = 0.01
        for i in 0..<binCount {
            let s = i * chunk
            let e = min(samples.count, s + chunk)
            if s < e {
                let p = samples[s..<e].max() ?? 0.1
                peaks[i] = p
                if p > maxPeak { maxPeak = p }
            }
        }
        return peaks.map { max(0.12, min(1.0, $0 / maxPeak)) }
    }

    private static func wrapTextLines(_ text: String, maxCharsPerLine: Int, maxLines: Int) -> [String] {
        let clean = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return [] }
        var lines: [String] = []
        var current = ""
        let words = clean.split(separator: " ").map(String.init)
        if words.count <= 1 && clean.count > maxCharsPerLine {
            var idx = clean.startIndex
            while idx < clean.endIndex && lines.count < maxLines {
                let end = clean.index(idx, offsetBy: maxCharsPerLine, limitedBy: clean.endIndex) ?? clean.endIndex
                lines.append(String(clean[idx..<end]))
                idx = end
            }
            return lines
        }
        for word in words {
            if current.isEmpty {
                current = word
            } else if current.count + 1 + word.count <= maxCharsPerLine {
                current += " " + word
            } else {
                lines.append(current)
                current = word
                if lines.count >= maxLines - 1 { break }
            }
        }
        if !current.isEmpty && lines.count < maxLines {
            lines.append(current)
        }
        return lines
    }

    // MARK: - 167. Deterministic Data Profiler + FoundationModels Interactive Data Dashboard (.html)

    /// Analyzes any CSV, TSV, JSON array, or table-containing image deterministically in Swift,
    /// synthesizes executive insights via `FoundationModels`, and generates a self-contained offline
    /// Liquid Glass Interactive Data Dashboard webpage (.html) with KPI cards, interactive chart,
    /// live search/filter table, and dark/light theme toggle.
    static func generateInteractiveDataDashboardHTML(
        _ files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, title: String, rowCount: Int, colCount: Int) {
        guard let firstFile = files.first else {
            throw StudioModernAppleEngineError.emptyDocument
        }
        let ext = URL(filePath: firstFile.filename).pathExtension.lowercased()
        let stem = safeStem(from: firstFile.filename, fallback: "DataDashboard")
        onSubProgress?(0.15)

        var headers: [String] = []
        var rows: [[String]] = []

        if ext == "csv" || ext == "tsv" {
            let text = try StudioAdvancedEngines.readTextFile(firstFile)
            let sep: Character = ext == "tsv" ? "\t" : ","
            let nonEmpty = text.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            if let first = nonEmpty.first {
                headers = first.split(separator: sep, omittingEmptySubsequences: false)
                    .map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: " \"")) }
                rows = nonEmpty.dropFirst().prefix(120).map { line in
                    line.split(separator: sep, omittingEmptySubsequences: false)
                        .map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: " \"")) }
                }
            }
        } else if ext == "json" {
            let text = try StudioAdvancedEngines.readTextFile(firstFile)
            if let data = text.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) {
                let dictArray: [[String: Any]]? = (obj as? [[String: Any]])
                    ?? (obj as? [String: Any])?.values.compactMap { $0 as? [[String: Any]] }.first
                if let arr = dictArray, let firstDict = arr.first {
                    headers = Array(firstDict.keys.sorted().prefix(8))
                    rows = arr.prefix(120).map { item in
                        headers.map { k in
                            if let v = item[k] { return "\(v)" }
                            return ""
                        }
                    }
                } else if let dict = obj as? [String: Any] {
                    headers = ["Field", "Value"]
                    rows = dict.keys.sorted().prefix(80).map { [$0, "\(dict[$0] ?? "")"] }
                }
            }
        } else if StudioWorkspaceModel.isImageFile(firstFile) {
            let src = try materialize(firstFile, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }
            let ciContext = CIContext()
            let loadedCG: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                loadOrientedCGImage(from: src.url, context: ciContext)
            }
            if let cg = loadedCG,
               let tableRows = await extractNativeVisionTableRows(from: cg), tableRows.count >= 2 {
                headers = tableRows[0]
                rows = Array(tableRows.dropFirst())
            }
        }

        guard !headers.isEmpty, !rows.isEmpty else {
            throw StudioModernAppleEngineError.emptyDocument
        }
        onSubProgress?(0.45)

        func parseNum(_ raw: String) -> Double? {
            let cleaned = raw
                .replacingOccurrences(of: ",", with: "")
                .replacingOccurrences(of: "$", with: "")
                .replacingOccurrences(of: "₩", with: "")
                .replacingOccurrences(of: "€", with: "")
                .replacingOccurrences(of: "¥", with: "")
                .replacingOccurrences(of: "%", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return Double(cleaned)
        }

        var labelCol = 0
        var primaryNumCol: Int?
        var primaryValues: [Double] = []
        for col in 0..<headers.count {
            let nums = rows.compactMap { col < $0.count ? parseNum($0[col]) : nil }
            if nums.count >= max(2, rows.count / 2), primaryNumCol == nil {
                primaryNumCol = col
                primaryValues = nums
            } else if nums.isEmpty && primaryNumCol == nil {
                labelCol = col
            }
        }

        let sumVal = primaryValues.reduce(0, +)
        let avgVal = primaryValues.isEmpty ? 0 : (sumVal / Double(primaryValues.count))
        let maxVal = primaryValues.max() ?? 0
        let primaryColName = primaryNumCol.map { headers[$0] } ?? headers.first ?? "Value"

        var dashTitle = "\(stem) Dashboard"
        var overview = String(localized: "Interactive overview of \(rows.count) records across \(headers.count) columns.")
        var insights: [String] = []

        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            let appLang = Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en"
            let samplePreview = ([headers.joined(separator: " | ")] + rows.prefix(12).map { $0.joined(separator: " | ") }).joined(separator: "\n")
            let statsNote = primaryNumCol != nil
                ? "Numeric column '\(primaryColName)': count=\(primaryValues.count), sum=\(String(format: "%.2f", sumVal)), avg=\(String(format: "%.2f", avgVal)), max=\(String(format: "%.2f", maxVal))."
                : "Total rows: \(rows.count), columns: \(headers.count)."
            let instructions = """
            Synthesize clear executive dashboard insights from the dataset summary and sample rows below.
            Write all fields naturally in '\(appLang)'. Ground every number strictly in the provided data.
            """
            if let resp = try? await StudioOnDeviceModelProvider.makePermissiveLocalSession(instructions: instructions).respond(
                to: "\(statsNote)\n\n\(String(samplePreview.prefix(2_400)))",
                generating: GenerableDataDashboardInsights.self,
                options: GenerationOptions(samplingMode: .greedy)
            ) {
                let c = resp.content
                if !c.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { dashTitle = c.title.trimmingCharacters(in: .whitespacesAndNewlines) }
                if !c.overview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { overview = c.overview.trimmingCharacters(in: .whitespacesAndNewlines) }
                insights = c.insights.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            }
        }
        #endif
        onSubProgress?(0.82)

        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;")
             .replacingOccurrences(of: "<", with: "&lt;")
             .replacingOccurrences(of: ">", with: "&gt;")
             .replacingOccurrences(of: "\"", with: "&quot;")
        }
        func fmtNum(_ v: Double) -> String {
            v.truncatingRemainder(dividingBy: 1) == 0 ? String(format: "%.0f", v) : String(format: "%.2f", v)
        }

        var chartHTML = ""
        if let numCol = primaryNumCol {
            let pairs: [(label: String, val: Double)] = rows.prefix(10).compactMap { r in
                guard numCol < r.count, let v = parseNum(r[numCol]) else { return nil }
                let lbl = (labelCol < r.count && !r[labelCol].isEmpty) ? r[labelCol] : "Row"
                return (String(lbl.prefix(22)), v)
            }
            let peak = max(pairs.map(\.val).max() ?? 1, 0.0001)
            if !pairs.isEmpty {
                let bars = pairs.map { p in
                    let pct = max(4.0, min(100.0, (p.val / peak) * 100.0))
                    return """
                    <div class="bar-row">
                      <span class="bar-lbl">\(esc(p.label))</span>
                      <div class="bar-track"><div class="bar-fill" style="width:\(String(format: "%.1f", pct))%"></div></div>
                      <span class="bar-val">\(esc(fmtNum(p.val)))</span>
                    </div>
                    """
                }.joined(separator: "\n")
                chartHTML = """
                <h2>\(esc(primaryColName))</h2>
                <section class="card glass chart-box">\(bars)</section>
                """
            }
        }

        let kpisHTML: String = {
            var cards = [
                "<div class=\"kpi glass\"><div class=\"kpi-val\">\(rows.count)</div><div class=\"kpi-lbl\">Rows</div></div>",
                "<div class=\"kpi glass\"><div class=\"kpi-val\">\(headers.count)</div><div class=\"kpi-lbl\">Columns</div></div>"
            ]
            if primaryNumCol != nil {
                cards.append("<div class=\"kpi glass\"><div class=\"kpi-val\">\(esc(fmtNum(sumVal)))</div><div class=\"kpi-lbl\">Sum · \(esc(primaryColName))</div></div>")
                cards.append("<div class=\"kpi glass\"><div class=\"kpi-val\">\(esc(fmtNum(avgVal)))</div><div class=\"kpi-lbl\">Average</div></div>")
            }
            return cards.joined(separator: "\n")
        }()

        let insightsHTML = insights.isEmpty ? "" : """
        <h2>Key Insights</h2>
        <section class="card glass">
          <ul class="insights">\(insights.map { "<li>\(esc($0))</li>" }.joined())</ul>
        </section>
        """

        let theadHTML = "<tr>" + headers.prefix(8).map { "<th>\(esc($0))</th>" }.joined() + "</tr>"
        let tbodyHTML = rows.prefix(80).map { r in
            "<tr>" + (0..<min(headers.count, 8)).map { i in "<td>\(esc(i < r.count ? r[i] : ""))</td>" }.joined() + "</tr>"
        }.joined(separator: "\n")

        let html = """
        <!DOCTYPE html>
        <html lang="en">
        <head>
        <meta charset="utf-8" />
        <meta name="viewport" content="width=device-width,initial-scale=1" />
        <title>\(esc(dashTitle))</title>
        <style>
          :root { --bg: #f4f6fa; --fg: #1c1c1e; --muted: #6c6c70; --glass: rgba(255,255,255,0.74); --border: rgba(0,0,0,0.08); --accent: #3b6ef6; --accent2: #22c1a6; }
          [data-theme="dark"] { --bg: #0c0e14; --fg: #f5f5f7; --muted: #98989f; --glass: rgba(28,32,42,0.76); --border: rgba(255,255,255,0.12); --accent: #6096ff; --accent2: #3be0c2; }
          * { box-sizing: border-box; }
          body { margin: 0; font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif; background: radial-gradient(circle at 85% 12%, rgba(59,110,246,0.14), transparent 44%), var(--bg); color: var(--fg); padding: 20px 16px 36px; line-height: 1.48; }
          .wrap { max-width: 860px; margin: 0 auto; }
          .glass { background: var(--glass); backdrop-filter: blur(20px) saturate(160%); -webkit-backdrop-filter: blur(20px) saturate(160%); border: 1px solid var(--border); border-radius: 16px; }
          header { display: flex; justify-content: space-between; align-items: flex-start; gap: 12px; margin-bottom: 16px; }
          h1 { margin: 0 0 4px; font-size: 21px; letter-spacing: -0.02em; }
          .sub { margin: 0; font-size: 13px; color: var(--muted); }
          .btn { border: 1px solid var(--border); background: var(--glass); color: var(--fg); border-radius: 999px; padding: 6px 12px; font-size: 11.5px; font-weight: 600; cursor: pointer; }
          .kpis { display: grid; grid-template-columns: repeat(auto-fit, minmax(140px, 1fr)); gap: 10px; margin: 14px 0 18px; }
          .kpi { padding: 12px 14px; }
          .kpi-val { font-size: 20px; font-weight: 700; color: var(--accent); font-variant-numeric: tabular-nums; }
          .kpi-lbl { font-size: 11.5px; color: var(--muted); margin-top: 2px; }
          h2 { font-size: 11.5px; text-transform: uppercase; letter-spacing: 0.06em; color: var(--muted); margin: 18px 0 8px; }
          .card { padding: 14px 16px; }
          .bar-row { display: grid; grid-template-columns: 120px 1fr 64px; align-items: center; gap: 10px; margin: 7px 0; font-size: 12px; }
          .bar-lbl { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; color: var(--fg); font-weight: 500; }
          .bar-track { height: 8px; border-radius: 99px; background: var(--border); overflow: hidden; }
          .bar-fill { height: 100%; border-radius: 99px; background: linear-gradient(90deg, var(--accent), var(--accent2)); }
          .bar-val { text-align: right; font-variant-numeric: tabular-nums; color: var(--muted); font-weight: 600; }
          .insights { margin: 0; padding-left: 18px; font-size: 13px; }
          .insights li { margin: 5px 0; }
          .search { width: 100%; padding: 8px 12px; margin-bottom: 10px; border-radius: 10px; border: 1px solid var(--border); background: transparent; color: var(--fg); font-size: 12.5px; outline: none; }
          .tbl-wrap { overflow-x: auto; max-height: 280px; }
          table { width: 100%; border-collapse: collapse; font-size: 12px; }
          th, td { text-align: left; padding: 7px 9px; border-bottom: 1px solid var(--border); white-space: nowrap; }
          th { font-size: 11px; color: var(--muted); position: sticky; top: 0; background: var(--bg); }
        </style>
        </head>
        <body>
        <div class="wrap">
          <header>
            <div>
              <h1>\(esc(dashTitle))</h1>
              <p class="sub">\(esc(overview))</p>
            </div>
            <button class="btn" onclick="toggleTheme()">Theme</button>
          </header>
          <section class="kpis">\(kpisHTML)</section>
          \(chartHTML)
          \(insightsHTML)
          <h2>Data Explorer</h2>
          <section class="card glass">
            <input class="search" id="q" type="search" placeholder="Filter rows…" oninput="filterRows(this.value)" />
            <div class="tbl-wrap">
              <table id="tbl"><thead>\(theadHTML)</thead><tbody>\(tbodyHTML)</tbody></table>
            </div>
          </section>
        </div>
        <script>
          function toggleTheme() {
            const c = document.documentElement.getAttribute('data-theme');
            document.documentElement.setAttribute('data-theme', c === 'dark' ? 'light' : 'dark');
          }
          function filterRows(q) {
            const lower = q.toLowerCase();
            document.querySelectorAll('#tbl tbody tr').forEach(tr => {
              tr.style.display = tr.textContent.toLowerCase().includes(lower) ? '' : 'none';
            });
          }
          if (window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches) {
            document.documentElement.setAttribute('data-theme', 'dark');
          }
        </script>
        </body>
        </html>
        """

        let outputDir = try studioOutputDirectory()
        let destURL = outputDir.appending(
            path: "\(stem)_dashboard_\(UUID().uuidString.prefix(5)).html",
            directoryHint: .notDirectory
        )
        try html.write(to: destURL, atomically: true, encoding: .utf8)
        onSubProgress?(1.0)
        return (
            makeOutputFile(url: destURL, filename: "\(stem)_dashboard.html"),
            dashTitle,
            rows.count,
            headers.count
        )
    }

    // MARK: - 168. ImageIO EXIF/GPS + Vision + FoundationModels Interactive Travel Geo-Journal (.html)

    /// Builds a self-contained offline Liquid Glass Travel Photo Journal webpage with an interactive
    /// SVG GPS route map, chronological EXIF timeline, camera/lens badges, Vision scene tags,
    /// and Apple Intelligence editorial captions.
    static func generateTravelPhotoJournalHTML(
        _ files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, title: String, photoCount: Int, gpsStopCount: Int) {
        let imageFiles = files.filter { file in
            let ext = URL(filePath: file.filename).pathExtension.lowercased()
            return ["png", "jpg", "jpeg", "heic", "heif", "webp", "tiff", "tif", "bmp", "avif"].contains(ext)
        }
        let targets = Array((imageFiles.isEmpty ? files : imageFiles).prefix(12))
        guard !targets.isEmpty else { throw StudioModernAppleEngineError.emptyDocument }

        onSubProgress?(0.10)

        struct PhotoEntry {
            let filename: String
            let dataURI: String
            let captureDate: Date?
            let dateDisplay: String?
            let cameraLabel: String?
            let latitude: Double?
            let longitude: Double?
            let sceneTag: String?
            let dominantHex: String
        }

        let exifParser: DateFormatter = {
            let df = DateFormatter()
            df.dateFormat = "yyyy:MM:dd HH:mm:ss"
            df.locale = Locale(identifier: "en_US_POSIX")
            return df
        }()
        let displayDateFmt: DateFormatter = {
            let df = DateFormatter()
            df.dateStyle = .medium
            df.timeStyle = .short
            return df
        }()

        var entries: [PhotoEntry] = []
        for (idx, file) in targets.enumerated() {
            let mat = try materialize(file, fallbackExtension: "jpg")
            defer { if mat.ownsTemp { try? FileManager.default.removeItem(at: mat.url) } }

            let entry: PhotoEntry? = SecurityScopedResourceAccess.withAccess(to: mat.url) {
                guard let source = CGImageSourceCreateWithURL(mat.url as CFURL, nil) else { return nil }
                let props = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]

                let thumbOpts: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: 960,
                    kCGImageSourceCreateThumbnailWithTransform: true
                ]
                guard let cgThumb = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary) else { return nil }

                let jpegData = NSMutableData()
                if let dest = CGImageDestinationCreateWithData(jpegData as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) {
                    CGImageDestinationAddImage(dest, cgThumb, [kCGImageDestinationLossyCompressionQuality: 0.78] as CFDictionary)
                    CGImageDestinationFinalize(dest)
                }
                guard jpegData.length > 0 else { return nil }
                let dataURI = "data:image/jpeg;base64," + (jpegData as Data).base64EncodedString()

                var captureDate: Date?
                var cameraParts: [String] = []
                if let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any],
                   let model = tiff[kCGImagePropertyTIFFModel] as? String, !model.isEmpty {
                    cameraParts.append(model.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                if let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] {
                    if let rawDate = exif[kCGImagePropertyExifDateTimeOriginal] as? String {
                        captureDate = exifParser.date(from: rawDate)
                    }
                    if let fNum = exif[kCGImagePropertyExifFNumber] as? Double, fNum > 0 {
                        cameraParts.append(String(format: "f/%.1f", fNum))
                    }
                }

                var lat: Double?
                var lon: Double?
                if let gps = props[kCGImagePropertyGPSDictionary] as? [CFString: Any],
                   let rawLat = gps[kCGImagePropertyGPSLatitude] as? Double,
                   let rawLon = gps[kCGImagePropertyGPSLongitude] as? Double {
                    let latRef = (gps[kCGImagePropertyGPSLatitudeRef] as? String)?.uppercased() ?? "N"
                    let lonRef = (gps[kCGImagePropertyGPSLongitudeRef] as? String)?.uppercased() ?? "E"
                    lat = (latRef == "S") ? -abs(rawLat) : abs(rawLat)
                    lon = (lonRef == "W") ? -abs(rawLon) : abs(rawLon)
                }

                var sceneTag: String?
                let classifyReq = VNClassifyImageRequest()
                let handler = VNImageRequestHandler(cgImage: cgThumb, options: [:])
                if (try? handler.perform([classifyReq])) != nil,
                   let topObs = classifyReq.results?.first(where: { $0.confidence >= 0.35 }) {
                    sceneTag = topObs.identifier.replacingOccurrences(of: "_", with: " ").capitalized
                }

                let dominantHex = extractDominantHexPalette(from: cgThumb, limit: 1).first?.hex ?? "#3B82F6"

                return PhotoEntry(
                    filename: file.filename,
                    dataURI: dataURI,
                    captureDate: captureDate,
                    dateDisplay: captureDate.map { displayDateFmt.string(from: $0) },
                    cameraLabel: cameraParts.isEmpty ? nil : cameraParts.joined(separator: " · "),
                    latitude: lat,
                    longitude: lon,
                    sceneTag: sceneTag,
                    dominantHex: dominantHex
                )
            }
            if let entry { entries.append(entry) }
            onSubProgress?(0.12 + 0.48 * Double(idx + 1) / Double(targets.count))
        }
        guard !entries.isEmpty else { throw StudioModernAppleEngineError.emptyDocument }

        entries.sort { lhs, rhs in
            switch (lhs.captureDate, rhs.captureDate) {
            case let (a?, b?): return a < b
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return lhs.filename.localizedStandardCompare(rhs.filename) == .orderedAscending
            }
        }

        let themeHex = entries.first?.dominantHex ?? "#2563EB"
        let gpsStops = entries.enumerated().compactMap { idx, e -> (idx: Int, lat: Double, lon: Double, label: String)? in
            guard let lat = e.latitude, let lon = e.longitude else { return nil }
            return (idx, lat, lon, e.sceneTag ?? "#\(idx + 1)")
        }

        var journalTitle = String(localized: "Photo Journal")
        var journalIntro = String(localized: "Captured across \(entries.count) moments with on-device Vision and EXIF metadata.")
        var captions: [String] = entries.map { e in
            if let scene = e.sceneTag, let dateStr = e.dateDisplay { return "\(scene) · \(dateStr)" }
            if let scene = e.sceneTag { return scene }
            return e.dateDisplay ?? safeStem(from: e.filename, fallback: "Moment")
        }

        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            let appLang = Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en"
            let summaryLines = entries.enumerated().map { i, e in
                let gpsStr = (e.latitude != nil && e.longitude != nil)
                    ? String(format: "GPS(%.3f, %.3f)", e.latitude!, e.longitude!)
                    : "no GPS"
                return "#\(i + 1): scene=\(e.sceneTag ?? "photo"), date=\(e.dateDisplay ?? "unknown"), camera=\(e.cameraLabel ?? "camera"), \(gpsStr)"
            }.joined(separator: "\n")
            let prompt = """
            Write strictly in \(appLang). Create a warm, editorial travel photo journal for these \(entries.count) photos:
            \(summaryLines)
            """
            if let resp = try? await StudioOnDeviceModelProvider.makePermissiveLocalSession(
                instructions: "You are a warm editorial photojournalist writing concise photo journal titles and captions in \(appLang)."
            ).respond(to: prompt, generating: GenerableTravelPhotoJournal.self) {
                let c = resp.content
                if !c.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { journalTitle = c.title }
                if !c.intro.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { journalIntro = c.intro }
                if !c.captions.isEmpty {
                    for i in 0..<min(c.captions.count, captions.count) {
                        let cap = c.captions[i].trimmingCharacters(in: .whitespacesAndNewlines)
                        if !cap.isEmpty { captions[i] = cap }
                    }
                }
            }
        }
        #endif
        onSubProgress?(0.84)

        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
        }

        var mapSVGBlock = ""
        if gpsStops.count >= 2 {
            let lats = gpsStops.map(\.lat)
            let lons = gpsStops.map(\.lon)
            let minLat = lats.min() ?? 0, maxLat = lats.max() ?? 0
            let minLon = lons.min() ?? 0, maxLon = lons.max() ?? 0
            let latSpan = max(maxLat - minLat, 0.002)
            let lonSpan = max(maxLon - minLon, 0.002)
            let coords: [(x: Double, y: Double, stop: (idx: Int, lat: Double, lon: Double, label: String))] = gpsStops.map { stop in
                let x = 44.0 + ((stop.lon - minLon) / lonSpan) * 512.0
                let y = 166.0 - ((stop.lat - minLat) / latSpan) * 124.0
                return (x, y, stop)
            }
            let polylinePoints = coords.map { String(format: "%.1f,%.1f", $0.x, $0.y) }.joined(separator: " ")
            let pinsSVG = coords.enumerated().map { order, pt in
                """
                <g class="pin" onclick="document.getElementById('photo-\(pt.stop.idx)').scrollIntoView({behavior:'smooth',block:'center'})">
                  <circle cx="\(String(format: "%.1f", pt.x))" cy="\(String(format: "%.1f", pt.y))" r="11" fill="var(--accent)" fill-opacity="0.22"/>
                  <circle cx="\(String(format: "%.1f", pt.x))" cy="\(String(format: "%.1f", pt.y))" r="6.5" fill="var(--accent)" stroke="#fff" stroke-width="2"/>
                  <text x="\(String(format: "%.1f", pt.x))" y="\(String(format: "%.1f", pt.y - 12))" text-anchor="middle" font-size="10" font-weight="700" fill="currentColor">#\(order + 1)</text>
                </g>
                """
            }.joined(separator: "\n")
            mapSVGBlock = """
            <section class="glass map-card">
              <div class="section-kicker">GPS Route · \(gpsStops.count) Stops</div>
              <svg viewBox="0 0 600 200" class="route-svg" role="img" aria-label="GPS Route Map">
                <defs>
                  <linearGradient id="routeGrad" x1="0" y1="0" x2="1" y2="0">
                    <stop offset="0%" stop-color="var(--accent)"/>
                    <stop offset="100%" stop-color="#a855f7"/>
                  </linearGradient>
                </defs>
                <polyline points="\(polylinePoints)" fill="none" stroke="url(#routeGrad)" stroke-width="3" stroke-dasharray="6 5" stroke-linecap="round" stroke-linejoin="round"/>
                \(pinsSVG)
              </svg>
            </section>
            """
        }

        let cardsHTML = entries.enumerated().map { idx, e in
            let metaBits = [e.dateDisplay, e.cameraLabel, e.sceneTag].compactMap { $0 }.map { "<span class=\"chip\">\(esc($0))</span>" }.joined()
            let gpsBit: String = (e.latitude != nil && e.longitude != nil)
                ? "<span class=\"chip\">\(String(format: "%.4f, %.4f", e.latitude!, e.longitude!))</span>"
                : ""
            let escapedJS = esc(captions[idx]).replacingOccurrences(of: "'", with: "\\'")
            return """
            <article class="glass photo-card" id="photo-\(idx)">
              <div class="photo-wrap" onclick="openLightbox('\(e.dataURI)', '\(escapedJS)')">
                <img src="\(e.dataURI)" alt="\(esc(captions[idx]))" loading="lazy"/>
                <span class="index-pill">#\(idx + 1)</span>
              </div>
              <div class="photo-body">
                <p class="caption">\(esc(captions[idx]))</p>
                <div class="chips">\(metaBits)\(gpsBit)</div>
              </div>
            </article>
            """
        }.joined(separator: "\n")

        let html = """
        <!doctype html>
        <html lang="en">
        <head>
        <meta charset="utf-8"/>
        <meta name="viewport" content="width=device-width, initial-scale=1"/>
        <meta name="theme-color" content="\(themeHex)"/>
        <title>\(esc(journalTitle))</title>
        <style>
          :root { --accent: \(themeHex); --bg: #0b0e14; --fg: #f4f6fb; --muted: #a1a8b8; --glass: rgba(255,255,255,.07); --border: rgba(255,255,255,.15); }
          @media (prefers-color-scheme: light) { :root { --bg: #f4f6fb; --fg: #111827; --muted: #525c70; --glass: rgba(255,255,255,.72); --border: rgba(17,24,39,.10); } }
          * { box-sizing: border-box; }
          body { margin: 0; font-family: -apple-system, BlinkMacSystemFont, 'SF Pro Display', sans-serif; background: radial-gradient(circle at 12% 8%, color-mix(in srgb, var(--accent) 24%, transparent), transparent 44%), var(--bg); color: var(--fg); padding: 24px 18px 56px; }
          .wrap { max-width: 920px; margin: 0 auto; display: flex; flex-direction: column; gap: 18px; }
          .glass { background: var(--glass); backdrop-filter: blur(22px) saturate(160%); -webkit-backdrop-filter: blur(22px) saturate(160%); border: 1px solid var(--border); border-radius: 22px; }
          .hero { padding: 26px; }
          .kicker, .section-kicker { font-size: 11px; font-weight: 700; letter-spacing: .08em; text-transform: uppercase; color: var(--accent); margin-bottom: 8px; }
          h1 { margin: 0 0 8px; font-size: clamp(24px, 4vw, 34px); letter-spacing: -.02em; }
          .intro { margin: 0; color: var(--muted); line-height: 1.55; font-size: 15px; }
          .map-card { padding: 18px 20px; }
          .route-svg { width: 100%; height: auto; display: block; }
          .pin { cursor: pointer; }
          .grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(260px, 1fr)); gap: 16px; }
          .photo-card { overflow: hidden; transition: transform .22s ease; }
          .photo-card:hover { transform: translateY(-2px); }
          .photo-wrap { position: relative; aspect-ratio: 4 / 3; overflow: hidden; cursor: zoom-in; background: rgba(0,0,0,.15); }
          .photo-wrap img { width: 100%; height: 100%; object-fit: cover; display: block; }
          .index-pill { position: absolute; top: 10px; left: 10px; font-size: 11px; font-weight: 700; padding: 3px 9px; border-radius: 999px; background: rgba(0,0,0,.52); color: #fff; backdrop-filter: blur(10px); }
          .photo-body { padding: 14px 16px 16px; }
          .caption { margin: 0 0 10px; font-size: 14px; font-weight: 500; line-height: 1.45; }
          .chips { display: flex; flex-wrap: wrap; gap: 6px; }
          .chip { font-size: 11px; color: var(--muted); padding: 3px 8px; border-radius: 999px; border: 1px solid var(--border); }
          .lightbox { position: fixed; inset: 0; background: rgba(0,0,0,.84); backdrop-filter: blur(16px); display: none; align-items: center; justify-content: center; flex-direction: column; gap: 12px; padding: 24px; z-index: 99; }
          .lightbox.open { display: flex; }
          .lightbox img { max-width: 92vw; max-height: 78vh; border-radius: 16px; }
          .lightbox p { color: #fff; margin: 0; font-size: 14px; text-align: center; max-width: 640px; }
        </style>
        </head>
        <body>
          <main class="wrap">
            <header class="glass hero">
              <div class="kicker">Studio Geo-Journal · \(entries.count) Photos</div>
              <h1>\(esc(journalTitle))</h1>
              <p class="intro">\(esc(journalIntro))</p>
            </header>
            \(mapSVGBlock)
            <section class="grid">\(cardsHTML)</section>
          </main>
          <div id="lb" class="lightbox" onclick="this.classList.remove('open')"><img id="lbImg"/><p id="lbCap"></p></div>
          <script>function openLightbox(src,cap){document.getElementById('lbImg').src=src;document.getElementById('lbCap').textContent=cap;document.getElementById('lb').classList.add('open');}</script>
        </body>
        </html>
        """

        let dir = try studioOutputDirectory()
        let stem = safeStem(from: targets[0].filename, fallback: "TravelJournal")
        let destURL = dir.appending(path: "\(stem)_journal_\(UUID().uuidString.prefix(5)).html", directoryHint: .notDirectory)
        try Data(html.utf8).write(to: destURL, options: .atomic)
        onSubProgress?(1.0)

        return (
            makeOutputFile(url: destURL, filename: "\(stem)_journal.html"),
            journalTitle,
            entries.count,
            gpsStops.count
        )
    }

    // MARK: - 169. Vision + CoreGraphics + WCAG + FoundationModels Brand Color System (.html)

    /// Extracts a 5-swatch perceptual color palette from an image, computes WCAG 2.1 contrast ratios
    /// and SwiftUI/CSS design tokens, and builds a self-contained Liquid Glass style guide webpage.
    static func generateBrandColorSystemHTML(
        _ files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, paletteName: String, hexCodes: [String]) {
        guard let first = files.first else { throw StudioModernAppleEngineError.emptyDocument }
        let mat = try materialize(first, fallbackExtension: "png")
        defer { if mat.ownsTemp { try? FileManager.default.removeItem(at: mat.url) } }

        onSubProgress?(0.15)
        let extracted: (palette: [(hex: String, r: Int, g: Int, b: Int)], thumbDataURI: String?) = SecurityScopedResourceAccess.withAccess(to: mat.url) {
            let ciContext = CIContext(options: [.useSoftwareRenderer: false])
            guard let cgImage = loadOrientedCGImage(from: mat.url, context: ciContext) else {
                return ([], nil)
            }
            let swatches = extractDominantHexPalette(from: cgImage, limit: 5)
            var uri: String?
            if let src = CGImageSourceCreateWithURL(mat.url as CFURL, nil),
               let thumb = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 480,
                kCGImageSourceCreateThumbnailWithTransform: true
               ] as CFDictionary) {
                let jpeg = NSMutableData()
                if let dest = CGImageDestinationCreateWithData(jpeg as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) {
                    CGImageDestinationAddImage(dest, thumb, [kCGImageDestinationLossyCompressionQuality: 0.80] as CFDictionary)
                    CGImageDestinationFinalize(dest)
                }
                if jpeg.length > 0 {
                    uri = "data:image/jpeg;base64," + (jpeg as Data).base64EncodedString()
                }
            }
            return (swatches, uri)
        }
        guard !extracted.palette.isEmpty else { throw StudioModernAppleEngineError.emptyDocument }
        onSubProgress?(0.45)

        let swatches = extracted.palette
        let primaryHex = swatches[0].hex
        let secondaryHex = swatches.count > 1 ? swatches[1].hex : primaryHex

        func relLuminance(r: Int, g: Int, b: Int) -> Double {
            func chan(_ c: Int) -> Double {
                let v = Double(c) / 255.0
                return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * chan(r) + 0.7152 * chan(g) + 0.0722 * chan(b)
        }
        func contrastRatio(_ l1: Double, _ l2: Double) -> Double {
            let hi = max(l1, l2), lo = min(l1, l2)
            return (hi + 0.05) / (lo + 0.05)
        }

        var paletteName = String(localized: "Extracted Brand Palette")
        var moodSummary = String(localized: "Balanced 5-color system with WCAG contrast checks and ready-to-copy SwiftUI & CSS tokens.")
        var typographyPairing = "SF Pro Display Bold + SF Pro Text Regular"
        var roles = ["Primary", "Secondary", "Surface", "Highlight", "Anchor"]

        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            let appLang = Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en"
            let hexList = swatches.map(\.hex).joined(separator: ", ")
            let prompt = """
            Write strictly in \(appLang). Design a concise brand color system guide for these 5 HEX colors extracted from an image: \(hexList).
            """
            if let resp = try? await StudioOnDeviceModelProvider.makePermissiveLocalSession(
                instructions: "You are a senior Apple-platform brand designer writing concise style guides in \(appLang)."
            ).respond(to: prompt, generating: GenerableBrandColorSystem.self) {
                let c = resp.content
                if !c.paletteName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { paletteName = c.paletteName }
                if !c.moodSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { moodSummary = c.moodSummary }
                if !c.typographyPairing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { typographyPairing = c.typographyPairing }
                if !c.swatchRoles.isEmpty {
                    for i in 0..<min(c.swatchRoles.count, roles.count) {
                        let r = c.swatchRoles[i].trimmingCharacters(in: .whitespacesAndNewlines)
                        if !r.isEmpty { roles[i] = r }
                    }
                }
            }
        }
        #endif
        onSubProgress?(0.82)

        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
        }

        let swatchCardsHTML = swatches.enumerated().map { idx, sw in
            let lum = relLuminance(r: sw.r, g: sw.g, b: sw.b)
            let onWhite = contrastRatio(lum, 1.0)
            let onDark = contrastRatio(lum, 0.015)
            let textOnSwatch = onWhite >= onDark ? "#FFFFFF" : "#111827"
            let wcagBadge = max(onWhite, onDark) >= 7.0 ? "AAA" : (max(onWhite, onDark) >= 4.5 ? "AA" : "Large")
            let swiftToken = String(format: "Color(red: %.3f, green: %.3f, blue: %.3f)", Double(sw.r)/255.0, Double(sw.g)/255.0, Double(sw.b)/255.0)
            let cssToken = "--brand-\(idx + 1): \(sw.hex);"
            let roleLabel = idx < roles.count ? roles[idx] : "Swatch \(idx + 1)"
            return """
            <div class="glass swatch-card">
              <div class="swatch-color" style="background:\(sw.hex);color:\(textOnSwatch)" onclick="copyTok('\(sw.hex)', this)">
                <span class="role">\(esc(roleLabel))</span>
                <span class="hex">\(sw.hex)</span>
              </div>
              <div class="swatch-meta">
                <div class="meta-row"><span>RGB(\(sw.r), \(sw.g), \(sw.b))</span><span class="wcag">WCAG \(wcagBadge) · \(String(format: "%.1f:1", max(onWhite, onDark)))</span></div>
                <div class="token-btns">
                  <button onclick="copyTok('\(sw.hex)', this)">HEX</button>
                  <button onclick="copyTok('\(swiftToken)', this)">SwiftUI</button>
                  <button onclick="copyTok('\(cssToken)', this)">CSS</button>
                </div>
              </div>
            </div>
            """
        }.joined(separator: "\n")

        let thumbBlock = extracted.thumbDataURI.map { "<img class=\"source-thumb\" src=\"\($0)\" alt=\"Source\"/>" } ?? ""
        let html = """
        <!doctype html>
        <html lang="en">
        <head>
        <meta charset="utf-8"/>
        <meta name="viewport" content="width=device-width, initial-scale=1"/>
        <meta name="theme-color" content="\(primaryHex)"/>
        <title>\(esc(paletteName))</title>
        <style>
          :root { --accent: \(primaryHex); --secondary: \(secondaryHex); --bg: #0c0f15; --fg: #f3f5fa; --muted: #9ca4b5; --glass: rgba(255,255,255,.07); --border: rgba(255,255,255,.14); }
          @media (prefers-color-scheme: light) { :root { --bg: #f5f7fb; --fg: #111827; --muted: #525c70; --glass: rgba(255,255,255,.78); --border: rgba(17,24,39,.10); } }
          * { box-sizing: border-box; }
          body { margin: 0; font-family: -apple-system, BlinkMacSystemFont, 'SF Pro Display', sans-serif; background: radial-gradient(circle at 15% 10%, color-mix(in srgb, var(--accent) 26%, transparent), transparent 45%), radial-gradient(circle at 85% 90%, color-mix(in srgb, var(--secondary) 18%, transparent), transparent 45%), var(--bg); color: var(--fg); padding: 24px 18px 48px; }
          .wrap { max-width: 880px; margin: 0 auto; display: flex; flex-direction: column; gap: 16px; }
          .glass { background: var(--glass); backdrop-filter: blur(22px) saturate(160%); -webkit-backdrop-filter: blur(22px) saturate(160%); border: 1px solid var(--border); border-radius: 22px; }
          .hero { padding: 22px; display: flex; gap: 18px; align-items: center; flex-wrap: wrap; }
          .source-thumb { width: 92px; height: 92px; object-fit: cover; border-radius: 16px; border: 1px solid var(--border); }
          .kicker { font-size: 11px; font-weight: 700; letter-spacing: .08em; text-transform: uppercase; color: var(--accent); margin-bottom: 6px; }
          h1 { margin: 0 0 6px; font-size: clamp(22px, 3.6vw, 30px); letter-spacing: -.02em; }
          .mood { margin: 0 0 8px; color: var(--muted); font-size: 14px; line-height: 1.5; }
          .typo { display: inline-block; font-size: 12px; font-weight: 600; padding: 4px 10px; border-radius: 999px; border: 1px solid var(--border); }
          .grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(220px, 1fr)); gap: 14px; }
          .swatch-card { overflow: hidden; }
          .swatch-color { height: 108px; padding: 14px; display: flex; flex-direction: column; justify-content: space-between; cursor: pointer; }
          .role { font-size: 12px; font-weight: 600; opacity: .88; }
          .hex { font-size: 18px; font-weight: 800; font-family: ui-monospace, SFMono-Regular, monospace; }
          .swatch-meta { padding: 12px 14px; display: flex; flex-direction: column; gap: 8px; }
          .meta-row { display: flex; justify-content: space-between; font-size: 11px; color: var(--muted); }
          .wcag { font-weight: 700; color: var(--fg); }
          .token-btns { display: flex; gap: 6px; }
          .token-btns button { flex: 1; border: 1px solid var(--border); background: transparent; color: var(--fg); border-radius: 999px; padding: 5px 8px; font-size: 11px; font-weight: 600; cursor: pointer; }
          .token-btns button:hover { background: color-mix(in srgb, var(--accent) 22%, transparent); }
          .preview-bar { padding: 18px 20px; display: flex; align-items: center; justify-content: space-between; gap: 12px; flex-wrap: wrap; }
          .btn-primary { background: var(--accent); color: #fff; border: 0; border-radius: 999px; padding: 10px 18px; font-weight: 700; font-size: 13px; }
          .btn-secondary { background: color-mix(in srgb, var(--secondary) 22%, transparent); color: var(--fg); border: 1px solid var(--border); border-radius: 999px; padding: 10px 18px; font-weight: 600; font-size: 13px; }
        </style>
        </head>
        <body>
          <main class="wrap">
            <header class="glass hero">
              \(thumbBlock)
              <div style="flex:1;min-width:220px">
                <div class="kicker">Studio Color System · 5 Design Tokens</div>
                <h1>\(esc(paletteName))</h1>
                <p class="mood">\(esc(moodSummary))</p>
                <span class="typo">Aa · \(esc(typographyPairing))</span>
              </div>
            </header>
            <section class="grid">\(swatchCardsHTML)</section>
            <section class="glass preview-bar">
              <div><strong>Live UI Preview</strong><div style="font-size:12px;color:var(--muted)">Click any swatch or token button to copy instantly.</div></div>
              <div style="display:flex;gap:8px"><button class="btn-primary">Primary Action</button><button class="btn-secondary">Secondary</button></div>
            </section>
          </main>
          <script>function copyTok(t,el){navigator.clipboard&&navigator.clipboard.writeText(t);const old=el.textContent;el.textContent='Copied';setTimeout(()=>el.textContent=old,950);}</script>
        </body>
        </html>
        """

        let dir = try studioOutputDirectory()
        let stem = safeStem(from: first.filename, fallback: "BrandPalette")
        let destURL = dir.appending(path: "\(stem)_color_system_\(UUID().uuidString.prefix(5)).html", directoryHint: .notDirectory)
        try Data(html.utf8).write(to: destURL, options: .atomic)
        onSubProgress?(1.0)

        return (
            makeOutputFile(url: destURL, filename: "\(stem)_color_system.html"),
            paletteName,
            swatches.map(\.hex)
        )
    }

    // MARK: - 170. Speech + AVFoundation + FoundationModels Interactive Podcast Show Notes (.html)

    /// Transcribes spoken audio or video on-device and generates a searchable, chaptered Liquid Glass
    /// interactive Podcast / Lecture Show Notes webpage with copyable quotes and takeaways.
    static func generateInteractivePodcastShowNotesHTML(
        _ files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, title: String, chapterCount: Int) {
        guard let first = files.first else { throw StudioModernAppleEngineError.emptyDocument }
        onSubProgress?(0.10)

        var transcript = ""
        let srtIntent = GenerateVideoSubtitlesIntent()
        srtIntent.inputFile = first
        if let srtRes = try? await srtIntent.perform(),
           let srtFile = srtRes.value,
           let rawSRT = try? StudioAdvancedEngines.readTextFile(srtFile) {
            let cues = parseSubtitleCues(from: rawSRT)
            transcript = cues.map(\.text).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !transcript.isEmpty else { throw StudioModernAppleEngineError.emptyDocument }
        onSubProgress?(0.55)

        var episodeTitle = safeStem(from: first.filename, fallback: "Episode Show Notes")
        var summary = String(transcript.prefix(240))
        var chapters: [String] = ["00:00 Overview"]
        var quotes: [String] = []
        var takeaways: [String] = []

        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            let appLang = Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en"
            let prompt = """
            Write strictly in \(appLang). Build polished podcast/lecture show notes from this transcript:
            \(String(transcript.prefix(6500)))
            """
            if let resp = try? await StudioOnDeviceModelProvider.makePermissiveLocalSession(
                instructions: "You are a podcast producer creating concise, engaging show notes with chapters, standout quotes, and key takeaways in \(appLang)."
            ).respond(to: prompt, generating: GenerablePodcastShowNotes.self) {
                let c = resp.content
                if !c.episodeTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { episodeTitle = c.episodeTitle }
                if !c.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { summary = c.summary }
                if !c.chapters.isEmpty { chapters = c.chapters }
                if !c.quotes.isEmpty { quotes = c.quotes }
                if !c.takeaways.isEmpty { takeaways = c.takeaways }
            }
        }
        #endif
        onSubProgress?(0.85)

        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
        }

        let chapterPills = chapters.map { ch in
            let parts = ch.split(separator: " ", maxSplits: 1)
            let time = parts.first.map(String.init) ?? "00:00"
            let label = parts.count > 1 ? String(parts[1]) : ch
            return "<div class=\"chapter-row\"><span class=\"tc\">\(esc(time))</span><span>\(esc(label))</span></div>"
        }.joined(separator: "\n")

        let quotesBlock: String = quotes.isEmpty ? "" : """
        <section class="glass card">
          <div class="kicker">Standout Quotes</div>
          <div class="quotes">\(quotes.map { "<blockquote onclick=\"copyQ(this)\">“\(esc($0))”</blockquote>" }.joined())</div>
        </section>
        """

        let takeawaysBlock: String = takeaways.isEmpty ? "" : """
        <section class="glass card">
          <div class="kicker">Key Takeaways</div>
          <ul class="takeaways">\(takeaways.map { "<li>\(esc($0))</li>" }.joined())</ul>
        </section>
        """

        let paragraphs = transcript
            .components(separatedBy: CharacterSet.newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let transcriptLines = (paragraphs.isEmpty ? [transcript] : paragraphs)
            .map { "<p class=\"t-line\">\(esc($0))</p>" }
            .joined(separator: "\n")

        let html = """
        <!doctype html>
        <html lang="en">
        <head>
        <meta charset="utf-8"/>
        <meta name="viewport" content="width=device-width, initial-scale=1"/>
        <meta name="theme-color" content="#E54585"/>
        <title>\(esc(episodeTitle))</title>
        <style>
          :root { --accent: #E54585; --secondary: #8B5CF6; --bg: #0c0d14; --fg: #f4f5fa; --muted: #9da4b8; --glass: rgba(255,255,255,.07); --border: rgba(255,255,255,.14); }
          @media (prefers-color-scheme: light) { :root { --bg: #f6f6fb; --fg: #111827; --muted: #525c70; --glass: rgba(255,255,255,.80); --border: rgba(17,24,39,.10); } }
          * { box-sizing: border-box; }
          body { margin: 0; font-family: -apple-system, BlinkMacSystemFont, 'SF Pro Display', sans-serif; background: radial-gradient(circle at 12% 8%, color-mix(in srgb, var(--accent) 24%, transparent), transparent 44%), radial-gradient(circle at 88% 84%, color-mix(in srgb, var(--secondary) 18%, transparent), transparent 44%), var(--bg); color: var(--fg); padding: 24px 18px 56px; }
          .wrap { max-width: 820px; margin: 0 auto; display: flex; flex-direction: column; gap: 16px; }
          .glass { background: var(--glass); backdrop-filter: blur(22px) saturate(160%); -webkit-backdrop-filter: blur(22px) saturate(160%); border: 1px solid var(--border); border-radius: 22px; }
          .card { padding: 22px; }
          .kicker { font-size: 11px; font-weight: 700; letter-spacing: .08em; text-transform: uppercase; color: var(--accent); margin-bottom: 8px; }
          h1 { margin: 0 0 10px; font-size: clamp(22px, 3.8vw, 32px); letter-spacing: -.02em; }
          .summary { margin: 0; color: var(--muted); line-height: 1.6; font-size: 15px; }
          .chapter-row { display: flex; align-items: center; gap: 10px; padding: 8px 10px; border-radius: 12px; border: 1px solid var(--border); margin-bottom: 6px; font-size: 14px; }
          .tc { font-family: ui-monospace, SFMono-Regular, monospace; font-size: 12px; font-weight: 700; color: var(--accent); padding: 2px 8px; border-radius: 999px; background: color-mix(in srgb, var(--accent) 16%, transparent); }
          .quotes { display: flex; flex-direction: column; gap: 10px; }
          blockquote { margin: 0; padding: 14px 16px; border-left: 3px solid var(--accent); background: color-mix(in srgb, var(--accent) 10%, transparent); border-radius: 12px; font-size: 15px; line-height: 1.5; cursor: pointer; }
          .takeaways { margin: 0; padding-left: 20px; display: flex; flex-direction: column; gap: 8px; line-height: 1.5; }
          .search { width: 100%; padding: 10px 14px; border-radius: 999px; border: 1px solid var(--border); background: transparent; color: var(--fg); font-size: 13px; margin-bottom: 12px; }
          .t-line { margin: 0 0 10px; font-size: 14px; line-height: 1.65; color: var(--muted); }
          .t-line.hidden { display: none; }
        </style>
        </head>
        <body>
          <main class="wrap">
            <header class="glass card">
              <div class="kicker">Studio Show Notes · \(chapters.count) Chapters</div>
              <h1>\(esc(episodeTitle))</h1>
              <p class="summary">\(esc(summary))</p>
            </header>
            <section class="glass card">
              <div class="kicker">Chapters</div>
              \(chapterPills)
            </section>
            \(quotesBlock)
            \(takeawaysBlock)
            <section class="glass card">
              <div class="kicker">Searchable Transcript</div>
              <input class="search" type="search" placeholder="Search transcript…" oninput="filterT(this.value)"/>
              <div id="tBox">\(transcriptLines)</div>
            </section>
          </main>
          <script>
            function filterT(q){const l=q.trim().toLowerCase();document.querySelectorAll('.t-line').forEach(el=>{el.classList.toggle('hidden',l&&!el.textContent.toLowerCase().includes(l));});}
            function copyQ(el){navigator.clipboard&&navigator.clipboard.writeText(el.textContent);}
          </script>
        </body>
        </html>
        """

        let dir = try studioOutputDirectory()
        let stem = safeStem(from: first.filename, fallback: "ShowNotes")
        let destURL = dir.appending(path: "\(stem)_shownotes_\(UUID().uuidString.prefix(5)).html", directoryHint: .notDirectory)
        try Data(html.utf8).write(to: destURL, options: .atomic)
        onSubProgress?(1.0)

        return (
            makeOutputFile(url: destURL, filename: "\(stem)_shownotes.html"),
            episodeTitle,
            chapters.count
        )
    }

    /// Quantized 32x32 perceptual palette sampler returning distinct RGB/HEX swatches.
    private static func extractDominantHexPalette(from cgImage: CGImage, limit: Int) -> [(hex: String, r: Int, g: Int, b: Int)] {
        let side = 32
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let ctx = CGContext(
            data: &pixels,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return [] }
        ctx.interpolationQuality = .medium
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))

        var buckets: [Int: (count: Int, rSum: Int, gSum: Int, bSum: Int)] = [:]
        for i in stride(from: 0, to: pixels.count, by: 4) {
            guard pixels[i + 3] >= 180 else { continue }
            let r = Int(pixels[i]), g = Int(pixels[i + 1]), b = Int(pixels[i + 2])
            let key = ((r >> 5) << 6) | ((g >> 5) << 3) | (b >> 5)
            var e = buckets[key] ?? (0, 0, 0, 0)
            e.count += 1; e.rSum += r; e.gSum += g; e.bSum += b
            buckets[key] = e
        }
        let sorted = buckets.values.sorted { $0.count > $1.count }
        var picked: [(hex: String, r: Int, g: Int, b: Int)] = []
        for e in sorted {
            guard e.count > 0 else { continue }
            let r = e.rSum / e.count, g = e.gSum / e.count, b = e.bSum / e.count
            let tooClose = picked.contains { p in
                let dr = p.r - r, dg = p.g - g, db = p.b - b
                return (dr * dr + dg * dg + db * db) < 1_900
            }
            if tooClose { continue }
            picked.append((String(format: "#%02X%02X%02X", r, g, b), r, g, b))
            if picked.count >= limit { break }
        }
        return picked
    }

    // MARK: - 171. AVFoundation + Vision FeaturePrint + FoundationModels Interactive Video Scene Storyboard (.html)

    /// Detects distinct visual scenes in a video using Vision `VNGenerateImageFeaturePrintRequest`,
    /// extracts each scene's keyframe, dominant color palette, and Vision scene label, then builds
    /// a self-contained Liquid Glass Interactive Video Scene Storyboard webpage (.html).
    static func generateInteractiveVideoStoryboardHTML(
        _ files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, title: String, sceneCount: Int) {
        guard let first = files.first else { throw StudioModernAppleEngineError.emptyDocument }
        let mat = try materialize(first, fallbackExtension: "mp4")
        defer { if mat.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: mat.url) } }
        let stem = safeStem(from: first.filename, fallback: "Storyboard")
        onSubProgress?(0.08)

        struct SceneShot {
            let timestampSec: Double
            let timecode: String
            let dataURI: String
            let sceneTag: String
            let accentHex: String
        }

        let (totalDuration, shots): (Double, [SceneShot]) = try await SecurityScopedResourceAccess.withAccess(to: mat.url) {
            let asset = AVURLAsset(url: mat.url)
            let dur = max((try? await asset.load(.duration)).map { CMTimeGetSeconds($0) } ?? 0, 0.5)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 960, height: 540)
            generator.requestedTimeToleranceBefore = CMTime(seconds: 0.2, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 0.2, preferredTimescale: 600)

            let probeCount = min(18, max(6, Int((dur / 3.0).rounded())))
            var lastFeaturePrint: VNFeaturePrintObservation?
            var picked: [SceneShot] = []

            for idx in 0..<probeCount {
                try Task.checkCancellation()
                let frac = 0.04 + 0.92 * (Double(idx) / Double(max(probeCount - 1, 1)))
                let tSec = dur * frac
                let cmTime = CMTime(seconds: tSec, preferredTimescale: 600)
                guard let cg = try? await generator.image(at: cmTime).image else { continue }

                let fpReq = VNGenerateImageFeaturePrintRequest()
                let handler = VNImageRequestHandler(cgImage: cg, options: [:])
                try? handler.perform([fpReq])
                let currentFP = fpReq.results?.first

                var isDistinct = picked.isEmpty
                if !isDistinct, let prev = lastFeaturePrint, let cur = currentFP {
                    var dist: Float = 0
                    if (try? prev.computeDistance(&dist, to: cur)) != nil {
                        isDistinct = dist >= 0.48
                    }
                }
                if !isDistinct && idx == probeCount - 1 && picked.count < 3 {
                    isDistinct = true
                }
                guard isDistinct else { continue }
                lastFeaturePrint = currentFP

                var tag = "Scene \(picked.count + 1)"
                let clsReq = VNClassifyImageRequest()
                if (try? handler.perform([clsReq])) != nil,
                   let top = clsReq.results?.first(where: { $0.confidence >= 0.32 }) {
                    tag = top.identifier.replacingOccurrences(of: "_", with: " ").capitalized
                }

                let hex = extractDominantHexPalette(from: cg, limit: 1).first?.hex ?? "#F26B3D"
                let jpegData = NSMutableData()
                if let dest = CGImageDestinationCreateWithData(jpegData as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) {
                    CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: 0.78] as CFDictionary)
                    CGImageDestinationFinalize(dest)
                }
                guard jpegData.length > 0 else { continue }
                let uri = "data:image/jpeg;base64," + (jpegData as Data).base64EncodedString()
                let mins = Int(tSec) / 60
                let secs = Int(tSec) % 60
                let tc = String(format: "%02d:%02d", mins, secs)
                picked.append(SceneShot(timestampSec: tSec, timecode: tc, dataURI: uri, sceneTag: tag, accentHex: hex))
                onSubProgress?(0.12 + 0.52 * Double(idx + 1) / Double(probeCount))
                if picked.count >= 8 { break }
            }
            return (dur, picked)
        }

        guard !shots.isEmpty else { throw StudioModernAppleEngineError.emptyDocument }

        var boardTitle = String(localized: "Video Scene Storyboard")
        var overview = String(localized: "Detected \(shots.count) distinct visual scenes across \(String(format: "%.1fs", totalDuration)) using on-device Vision FeaturePrint.")
        var captions = shots.map { "\($0.timecode) · \($0.sceneTag)" }

        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            let appLang = Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en"
            let shotList = shots.enumerated().map { i, s in
                "Shot \(i + 1) [\(s.timecode)]: visual=\(s.sceneTag), color=\(s.accentHex)"
            }.joined(separator: "\n")
            let prompt = """
            Write strictly in \(appLang). Create a crisp director's storyboard title, visual pacing overview, and 1-sentence caption for each of these \(shots.count) video shots:
            File: \(first.filename) (duration \(String(format: "%.1fs", totalDuration)))
            \(shotList)
            """
            if let resp = try? await StudioOnDeviceModelProvider.makePermissiveLocalSession(
                instructions: "You are a film editor crafting concise video storyboard descriptions in \(appLang)."
            ).respond(to: prompt, generating: GenerableVideoStoryboard.self) {
                let c = resp.content
                if !c.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { boardTitle = c.title }
                if !c.overview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { overview = c.overview }
                for i in 0..<min(c.shotCaptions.count, captions.count) {
                    let cap = c.shotCaptions[i].trimmingCharacters(in: .whitespacesAndNewlines)
                    if !cap.isEmpty { captions[i] = cap }
                }
            }
        }
        #endif
        onSubProgress?(0.88)

        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
        }

        let primaryHex = shots.first?.accentHex ?? "#F26B3D"
        let secondaryHex = shots.count > 1 ? shots[1].accentHex : "#EC4899"
        let shotListPlain = shots.enumerated().map { i, s in "\(s.timecode) — \(captions[i])" }.joined(separator: "\n")
        let cardsHTML = shots.enumerated().map { idx, s in
            """
            <article class="glass shot">
              <div class="thumb-wrap">
                <img src="\(s.dataURI)" alt="Shot \(idx + 1)" loading="lazy"/>
                <span class="tc-badge">\(s.timecode)</span>
                <span class="dot" style="background:\(s.accentHex)" title="\(s.accentHex)"></span>
              </div>
              <div class="shot-body">
                <div class="shot-meta"><span>Shot \(idx + 1)</span><span>\(esc(s.sceneTag))</span></div>
                <p class="cap">\(esc(captions[idx]))</p>
              </div>
            </article>
            """
        }.joined(separator: "\n")

        let html = """
        <!doctype html>
        <html lang="en">
        <head>
        <meta charset="utf-8"/>
        <meta name="viewport" content="width=device-width,initial-scale=1"/>
        <meta name="theme-color" content="\(primaryHex)"/>
        <title>\(esc(boardTitle))</title>
        <style>
          :root { --accent: \(primaryHex); --secondary: \(secondaryHex); --bg: #0b0d13; --fg: #f5f6fb; --muted: #9da4b8; --glass: rgba(255,255,255,.07); --border: rgba(255,255,255,.14); }
          @media (prefers-color-scheme: light) { :root { --bg: #f5f6fa; --fg: #111827; --muted: #525c70; --glass: rgba(255,255,255,.80); --border: rgba(17,24,39,.10); } }
          * { box-sizing: border-box; }
          body { margin: 0; font-family: -apple-system, BlinkMacSystemFont, 'SF Pro Display', sans-serif; background: radial-gradient(circle at 12% 10%, color-mix(in srgb, var(--accent) 26%, transparent), transparent 46%), radial-gradient(circle at 88% 85%, color-mix(in srgb, var(--secondary) 18%, transparent), transparent 46%), var(--bg); color: var(--fg); padding: 22px 16px 48px; }
          .wrap { max-width: 920px; margin: 0 auto; display: flex; flex-direction: column; gap: 16px; }
          .glass { background: var(--glass); backdrop-filter: blur(22px) saturate(160%); -webkit-backdrop-filter: blur(22px) saturate(160%); border: 1px solid var(--border); border-radius: 20px; }
          .hero { padding: 22px; display: flex; justify-content: space-between; align-items: flex-start; gap: 14px; flex-wrap: wrap; }
          .kicker { font-size: 11px; font-weight: 700; letter-spacing: .08em; text-transform: uppercase; color: var(--accent); margin-bottom: 6px; }
          h1 { margin: 0 0 6px; font-size: clamp(21px, 3.6vw, 30px); letter-spacing: -.02em; }
          .overview { margin: 0; color: var(--muted); font-size: 14px; line-height: 1.5; max-width: 640px; }
          .copy-btn { border: 1px solid var(--border); background: color-mix(in srgb, var(--accent) 18%, transparent); color: var(--fg); border-radius: 999px; padding: 8px 14px; font-size: 12px; font-weight: 600; cursor: pointer; }
          .grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(250px, 1fr)); gap: 14px; }
          .shot { overflow: hidden; transition: transform .22s ease; }
          .shot:hover { transform: translateY(-2px); }
          .thumb-wrap { position: relative; aspect-ratio: 16 / 9; overflow: hidden; background: rgba(0,0,0,.22); }
          .thumb-wrap img { width: 100%; height: 100%; object-fit: cover; display: block; }
          .tc-badge { position: absolute; bottom: 8px; left: 8px; font-family: ui-monospace, SFMono-Regular, monospace; font-size: 11px; font-weight: 700; padding: 3px 8px; border-radius: 999px; background: rgba(0,0,0,.62); color: #fff; backdrop-filter: blur(8px); }
          .dot { position: absolute; bottom: 8px; right: 8px; width: 14px; height: 14px; border-radius: 999px; border: 1.5px solid rgba(255,255,255,.8); }
          .shot-body { padding: 12px 14px 14px; }
          .shot-meta { display: flex; justify-content: space-between; font-size: 11px; color: var(--muted); font-weight: 600; margin-bottom: 6px; }
          .cap { margin: 0; font-size: 13.5px; line-height: 1.45; }
        </style>
        </head>
        <body>
          <main class="wrap">
            <header class="glass hero">
              <div>
                <div class="kicker">Vision Storyboard · \(shots.count) Scenes · \(String(format: "%.1fs", totalDuration))</div>
                <h1>\(esc(boardTitle))</h1>
                <p class="overview">\(esc(overview))</p>
              </div>
              <button class="copy-btn" onclick="copyShots(this)">Copy Shot List</button>
            </header>
            <section class="grid">\(cardsHTML)</section>
          </main>
          <textarea id="rawShots" style="display:none">\(esc(shotListPlain))</textarea>
          <script>function copyShots(btn){const t=document.getElementById('rawShots').value;navigator.clipboard&&navigator.clipboard.writeText(t);btn.textContent='Copied';setTimeout(()=>btn.textContent='Copy Shot List',1200);}</script>
        </body>
        </html>
        """

        let dir = try studioOutputDirectory()
        let destURL = dir.appending(path: "\(stem)_storyboard_\(UUID().uuidString.prefix(5)).html", directoryHint: .notDirectory)
        try Data(html.utf8).write(to: destURL, options: .atomic)
        onSubProgress?(1.0)
        return (makeOutputFile(url: destURL, filename: "\(stem)_storyboard.html"), boardTitle, shots.count)
    }

    // MARK: - 172. Vision + WCAG 2.1 + FoundationModels UI / Screenshot Design Audit Spec Sheet (.html)

    /// Analyzes any app or web UI screenshot on-device: extracts real UI copy & visual density via Vision,
    /// samples exact color tokens with WCAG 2.1 contrast ratios, and synthesizes an interactive Liquid Glass
    /// Design & Accessibility Audit Spec Sheet (.html) with one-click copyable SwiftUI & CSS tokens.
    static func generateUIDesignAuditHTML(
        _ files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, title: String, aaPassCount: Int, tokenCount: Int) {
        guard let first = files.first else { throw StudioModernAppleEngineError.emptyDocument }
        let mat = try materialize(first, fallbackExtension: "png")
        defer { if mat.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: mat.url) } }
        let stem = safeStem(from: first.filename, fallback: "UIDesignAudit")
        onSubProgress?(0.12)

        let extracted: (palette: [(hex: String, r: Int, g: Int, b: Int)], dims: String, thumbURI: String?, ocrLines: [String]) = await SecurityScopedResourceAccess.withAccess(to: mat.url) {
            let ciContext = CIContext(options: [.useSoftwareRenderer: false])
            guard let cg = loadOrientedCGImage(from: mat.url, context: ciContext) else {
                return ([], "", nil, [])
            }
            let dims = "\(cg.width) × \(cg.height) px"
            let palette = extractDominantHexPalette(from: cg, limit: 6)
            var textReq = RecognizeTextRequest()
            textReq.recognitionLevel = .accurate
            textReq.automaticallyDetectsLanguage = true
            let ocrLines = ((try? await textReq.perform(on: cg)) ?? [])
                .compactMap { $0.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }

            var uri: String?
            if let src = CGImageSourceCreateWithURL(mat.url as CFURL, nil),
               let thumb = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 640,
                kCGImageSourceCreateThumbnailWithTransform: true
               ] as CFDictionary) {
                let jpeg = NSMutableData()
                if let dest = CGImageDestinationCreateWithData(jpeg as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) {
                    CGImageDestinationAddImage(dest, thumb, [kCGImageDestinationLossyCompressionQuality: 0.80] as CFDictionary)
                    CGImageDestinationFinalize(dest)
                }
                if jpeg.length > 0 {
                    uri = "data:image/jpeg;base64," + (jpeg as Data).base64EncodedString()
                }
            }
            return (palette, dims, uri, ocrLines)
        }

        guard !extracted.palette.isEmpty else { throw StudioModernAppleEngineError.emptyDocument }
        onSubProgress?(0.48)

        func relLum(r: Int, g: Int, b: Int) -> Double {
            func c(_ v: Int) -> Double {
                let n = Double(v) / 255.0
                return n <= 0.03928 ? n / 12.92 : pow((n + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * c(r) + 0.7152 * c(g) + 0.0722 * c(b)
        }
        func contrast(_ l1: Double, _ l2: Double) -> Double {
            (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
        }

        let swatches = extracted.palette
        let surface = swatches[0]
        let surfaceLum = relLum(r: surface.r, g: surface.g, b: surface.b)
        var aaPassCount = 0
        for sw in swatches {
            let l = relLum(r: sw.r, g: sw.g, b: sw.b)
            if max(contrast(l, 1.0), contrast(l, 0.015)) >= 4.5 { aaPassCount += 1 }
        }

        var screenTitle = String(localized: "UI Design & Accessibility Audit")
        var summary = String(localized: "Analyzed \(extracted.dims) layout with \(extracted.ocrLines.count) detected text elements and \(swatches.count) surface/accent color tokens.")
        var strengths = [String(localized: "Clear primary surface polarity (\(surface.hex)) with \(aaPassCount)/\(swatches.count) WCAG AA-ready swatches.")]
        var recs = [
            String(localized: "Verify body copy maintains at least 4.5:1 contrast against the primary surface."),
            String(localized: "Group secondary controls with consistent spacing and clear touch targets (>= 44pt).")
        ]

        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            let appLang = Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en"
            let sampleCopy = extracted.ocrLines.prefix(24).joined(separator: " | ")
            let hexSummary = swatches.map(\.hex).joined(separator: ", ")
            let prompt = """
            Write strictly in \(appLang). Audit this UI screenshot for visual hierarchy, clarity, and accessibility.
            Resolution: \(extracted.dims)
            Dominant colors: \(hexSummary) (primary surface luminance \(String(format: "%.2f", surfaceLum)), WCAG AA-ready swatches: \(aaPassCount)/\(swatches.count))
            Visible UI text (\(extracted.ocrLines.count) elements): \(String(sampleCopy.prefix(1400)))
            """
            if let resp = try? await StudioOnDeviceModelProvider.makePermissiveLocalSession(
                instructions: "You are a Staff Apple UI/UX Designer performing a concise, actionable screenshot audit in \(appLang)."
            ).respond(to: prompt, generating: GenerableUIDesignAudit.self) {
                let c = resp.content
                if !c.screenTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { screenTitle = c.screenTitle }
                if !c.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { summary = c.summary }
                let cleanS = c.strengths.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                if !cleanS.isEmpty { strengths = cleanS }
                let cleanR = c.recommendations.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                if !cleanR.isEmpty { recs = cleanR }
            }
        }
        #endif
        onSubProgress?(0.86)

        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
        }

        let accentHex = swatches.dropFirst().first?.hex ?? swatches[0].hex
        let tokenRowsHTML = swatches.enumerated().map { idx, sw in
            let l = relLum(r: sw.r, g: sw.g, b: sw.b)
            let vsSurface = contrast(l, surfaceLum)
            let bestStd = max(contrast(l, 1.0), contrast(l, 0.015))
            let badge = bestStd >= 7.0 ? "AAA" : (bestStd >= 4.5 ? "AA" : "Large")
            let swiftCode = String(format: "Color(red: %.3f, green: %.3f, blue: %.3f)", Double(sw.r)/255.0, Double(sw.g)/255.0, Double(sw.b)/255.0)
            return """
            <div class="tok">
              <span class="sw" style="background:\(sw.hex)"></span>
              <div class="tok-info">
                <strong>\(sw.hex)</strong>
                <span>\(idx == 0 ? "Surface" : "Token \(idx)") · \(String(format: "%.1f:1", vsSurface)) vs surface</span>
              </div>
              <span class="badge \(badge == "Large" ? "warn" : "ok")">WCAG \(badge)</span>
              <button class="cp" onclick="cp('\(swiftCode)',this)">SwiftUI</button>
            </div>
            """
        }.joined(separator: "\n")

        let thumbHTML = extracted.thumbURI.map { "<img class=\"shot\" src=\"\($0)\" alt=\"UI Screenshot\"/>" } ?? ""
        let html = """
        <!doctype html>
        <html lang="en">
        <head>
        <meta charset="utf-8"/>
        <meta name="viewport" content="width=device-width,initial-scale=1"/>
        <meta name="theme-color" content="\(accentHex)"/>
        <title>\(esc(screenTitle))</title>
        <style>
          :root { --accent: \(accentHex); --bg: #0c0f16; --fg: #f4f6fb; --muted: #9aa3b6; --glass: rgba(255,255,255,.07); --border: rgba(255,255,255,.14); }
          @media (prefers-color-scheme: light) { :root { --bg: #f5f7fb; --fg: #111827; --muted: #525c70; --glass: rgba(255,255,255,.82); --border: rgba(17,24,39,.10); } }
          * { box-sizing: border-box; }
          body { margin: 0; font-family: -apple-system, BlinkMacSystemFont, 'SF Pro Display', sans-serif; background: radial-gradient(circle at 15% 10%, color-mix(in srgb, var(--accent) 22%, transparent), transparent 46%), var(--bg); color: var(--fg); padding: 22px 16px 48px; }
          .wrap { max-width: 860px; margin: 0 auto; display: flex; flex-direction: column; gap: 16px; }
          .glass { background: var(--glass); backdrop-filter: blur(22px) saturate(160%); -webkit-backdrop-filter: blur(22px) saturate(160%); border: 1px solid var(--border); border-radius: 20px; padding: 20px; }
          .hero { display: flex; gap: 18px; align-items: center; flex-wrap: wrap; }
          .shot { width: 120px; max-height: 160px; object-fit: cover; border-radius: 14px; border: 1px solid var(--border); }
          .kicker { font-size: 11px; font-weight: 700; letter-spacing: .08em; text-transform: uppercase; color: var(--accent); margin-bottom: 6px; }
          h1 { margin: 0 0 6px; font-size: clamp(20px, 3.5vw, 28px); letter-spacing: -.02em; }
          .sub { margin: 0; color: var(--muted); font-size: 14px; line-height: 1.5; }
          .tok { display: flex; align-items: center; gap: 12px; padding: 9px 0; border-bottom: 1px solid var(--border); }
          .tok:last-child { border-bottom: 0; }
          .sw { width: 30px; height: 30px; border-radius: 9px; border: 1px solid var(--border); flex-shrink: 0; }
          .tok-info { flex: 1; display: flex; flex-direction: column; font-size: 12px; }
          .tok-info span { color: var(--muted); }
          .badge { font-size: 10.5px; font-weight: 700; padding: 3px 8px; border-radius: 999px; }
          .badge.ok { background: rgba(52,199,89,.18); color: #34c759; }
          .badge.warn { background: rgba(255,159,10,.18); color: #ff9f0a; }
          .cp { border: 1px solid var(--border); background: transparent; color: var(--fg); border-radius: 999px; padding: 5px 10px; font-size: 11px; font-weight: 600; cursor: pointer; }
          ul { margin: 0; padding-left: 18px; display: flex; flex-direction: column; gap: 7px; font-size: 13.5px; line-height: 1.5; }
          .cols { display: grid; grid-template-columns: repeat(auto-fit, minmax(260px, 1fr)); gap: 14px; }
        </style>
        </head>
        <body>
          <main class="wrap">
            <header class="glass hero">
              \(thumbHTML)
              <div style="flex:1;min-width:220px">
                <div class="kicker">UI Design Audit · \(esc(extracted.dims)) · \(extracted.ocrLines.count) Text Nodes</div>
                <h1>\(esc(screenTitle))</h1>
                <p class="sub">\(esc(summary))</p>
              </div>
            </header>
            <section class="glass">
              <div class="kicker">Color & WCAG 2.1 Contrast Tokens (\(aaPassCount)/\(swatches.count) AA+)</div>
              \(tokenRowsHTML)
            </section>
            <div class="cols">
              <section class="glass"><div class="kicker">Strengths</div><ul>\(strengths.map { "<li>\(esc($0))</li>" }.joined())</ul></section>
              <section class="glass"><div class="kicker">Polish Recommendations</div><ul>\(recs.map { "<li>\(esc($0))</li>" }.joined())</ul></section>
            </div>
          </main>
          <script>function cp(t,b){navigator.clipboard&&navigator.clipboard.writeText(t);const o=b.textContent;b.textContent='Copied';setTimeout(()=>b.textContent=o,950);}</script>
        </body>
        </html>
        """

        let dir = try studioOutputDirectory()
        let destURL = dir.appending(path: "\(stem)_ui_audit_\(UUID().uuidString.prefix(5)).html", directoryHint: .notDirectory)
        try Data(html.utf8).write(to: destURL, options: .atomic)
        onSubProgress?(1.0)
        return (makeOutputFile(url: destURL, filename: "\(stem)_ui_audit.html"), screenTitle, aaPassCount, swatches.count)
    }

    // MARK: - 173. SoundAnalysis + AVFoundation Smart Acoustic Event Highlight Clipper

    /// Analyzes audio or video on-device with Apple `SoundAnalysis` (`SNClassifySoundRequest`),
    /// pinpoints the peak acoustic highlight moment (or a requested sound like applause/music/laughter/speech),
    /// exports that highlight clip via `AVAssetExportSession`, and returns a timestamped Sound Event Map.
    static func extractSoundEventHighlightClip(
        _ files: [IntentFile],
        targetSoundHint: String? = nil,
        clipDurationSeconds: Double = 12.0,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, report: String, topEvent: String, startSeconds: Double) {
        guard let first = files.first else { throw StudioModernAppleEngineError.emptyDocument }
        let mat = try materialize(first, fallbackExtension: "m4a")
        defer { if mat.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: mat.url) } }
        let stem = safeStem(from: first.filename, fallback: "SoundHighlight")
        let isVideo = StudioWorkspaceModel.isVideoFile(first)
        onSubProgress?(0.12)

        #if canImport(SoundAnalysis)
        final class SoundEventCollector: NSObject, SNResultsObserving, @unchecked Sendable {
            var events: [(label: String, timeSec: Double, confidence: Double)] = []
            func request(_ request: SNRequest, didProduce result: SNResult) {
                guard let cls = result as? SNClassificationResult,
                      let top = cls.classifications.first,
                      top.confidence >= 0.42 else { return }
                let label = top.identifier.replacingOccurrences(of: "_", with: " ")
                if label.lowercased() == "silence" { return }
                let tSec = max(0, CMTimeGetSeconds(cls.timeRange.start))
                events.append((label, tSec, top.confidence))
            }
        }
        #endif

        let (totalDuration, detectedEvents): (Double, [(label: String, timeSec: Double, confidence: Double)]) = await SecurityScopedResourceAccess.withAccess(to: mat.url) {
            let asset = AVURLAsset(url: mat.url)
            let dur = max((try? await asset.load(.duration)).map { CMTimeGetSeconds($0) } ?? 0, 1.0)
            #if canImport(SoundAnalysis)
            if let analyzer = try? SNAudioFileAnalyzer(url: mat.url),
               let req = try? SNClassifySoundRequest(classifierIdentifier: .version1) {
                req.windowDuration = CMTime(seconds: 1.5, preferredTimescale: 600)
                req.overlapFactor = 0.5
                let collector = SoundEventCollector()
                if (try? analyzer.add(req, withObserver: collector)) != nil {
                    await analyzer.analyze()
                    return (dur, collector.events)
                }
            }
            #endif
            return (dur, [])
        }
        onSubProgress?(0.55)

        let hintLower = targetSoundHint?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let matchingEvents: [(label: String, timeSec: Double, confidence: Double)] = {
            if !hintLower.isEmpty {
                let filtered = detectedEvents.filter { $0.label.lowercased().contains(hintLower) }
                if !filtered.isEmpty { return filtered }
            }
            return detectedEvents
        }()

        let bestEvent = matchingEvents.max(by: { $0.confidence < $1.confidence })
        let safeClipDur = max(3.0, min(clipDurationSeconds, totalDuration))
        let centerTime = bestEvent?.timeSec ?? (totalDuration * 0.35)
        let startSec = max(0, min(centerTime - safeClipDur * 0.35, max(0, totalDuration - safeClipDur)))
        let topLabel = bestEvent?.label.capitalized ?? String(localized: "Peak Moment")

        let dir = try studioOutputDirectory()
        let outExt = isVideo ? "mp4" : "m4a"
        let destURL = dir.appending(path: "\(stem)_highlight_\(UUID().uuidString.prefix(5)).\(outExt)", directoryHint: .notDirectory)

        let exportedOK: Bool = await SecurityScopedResourceAccess.withAccess(to: mat.url) {
            let asset = AVURLAsset(url: mat.url)
            let preset = isVideo ? AVAssetExportPresetHighestQuality : AVAssetExportPresetAppleM4A
            guard let exporter = AVAssetExportSession(asset: asset, presetName: preset) else { return false }
            exporter.timeRange = CMTimeRange(
                start: CMTime(seconds: startSec, preferredTimescale: 600),
                duration: CMTime(seconds: safeClipDur, preferredTimescale: 600)
            )
            do {
                try await exporter.export(to: destURL, as: isVideo ? .mp4 : .m4a)
                return FileManager.default.fileExists(atPath: destURL.path(percentEncoded: false))
            } catch {
                return false
            }
        }
        guard exportedOK else { throw StudioAdvancedEngineError.exportFailed }
        onSubProgress?(1.0)

        var summaryLines: [String] = [
            "# \(String(localized: "Sound Event Highlight")) — \(topLabel)",
            "**\(String(localized: "Clip Window"))**: \(String(format: "%.1fs – %.1fs", startSec, startSec + safeClipDur))"
        ]
        if !detectedEvents.isEmpty {
            var grouped: [String: (count: Int, peakConf: Double, firstSec: Double)] = [:]
            for ev in detectedEvents {
                var g = grouped[ev.label] ?? (0, 0, ev.timeSec)
                g.count += 1
                g.peakConf = max(g.peakConf, ev.confidence)
                g.firstSec = min(g.firstSec, ev.timeSec)
                grouped[ev.label] = g
            }
            let topList = grouped.sorted { $0.value.count > $1.value.count }.prefix(6)
            summaryLines.append("## \(String(localized: "Detected Sound Events"))")
            for (label, info) in topList {
                let tc = String(format: "%02d:%02d", Int(info.firstSec) / 60, Int(info.firstSec) % 60)
                summaryLines.append("- **\(label.capitalized)** (\(tc) · \(Int((info.peakConf * 100).rounded()))%)")
            }
        }

        return (
            makeOutputFile(url: destURL, filename: "\(stem)_highlight.\(outExt)"),
            summaryLines.joined(separator: "\n"),
            topLabel,
            startSec
        )
    }

    // MARK: - 174. Vision Foreground Mask + CoreImage Depth Blur + FoundationModels -> Interactive 3D Spatial Parallax Card (.html)

    /// Separates the foreground subject on-device via `VNGenerateForegroundInstanceMaskRequest`,
    /// renders a silky CoreImage depth-blurred background layer, extracts the photo's dominant palette,
    /// and builds a self-contained interactive 3D Spatial Depth Parallax Liquid Glass webpage (.html).
    static func generateSpatialParallaxCardHTML(
        _ files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, title: String, hasSeparatedSubject: Bool) {
        guard let first = files.first else { throw StudioModernAppleEngineError.emptyDocument }
        let mat = try materialize(first, fallbackExtension: "jpg")
        defer { if mat.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: mat.url) } }
        let stem = safeStem(from: first.filename, fallback: "SpatialCard")
        onSubProgress?(0.12)

        let ciContext = CIContext()
        let loadedCG: CGImage? = SecurityScopedResourceAccess.withAccess(to: mat.url) {
            loadOrientedCGImage(from: mat.url, context: ciContext)
        }
        guard let sourceCG = loadedCG else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let maxSide: CGFloat = 1120
        let scaleRatio = min(1.0, maxSide / max(CGFloat(sourceCG.width), CGFloat(sourceCG.height)))
        let baseCI = CIImage(cgImage: sourceCG).transformed(by: CGAffineTransform(scaleX: scaleRatio, y: scaleRatio))
        let scaledExtent = baseCI.extent.integral
        guard let scaledCG = ciContext.createCGImage(baseCI, from: scaledExtent) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        onSubProgress?(0.26)

        var foregroundPNGData: Data? = nil
        let maskReq = VNGenerateForegroundInstanceMaskRequest()
        let maskHandler = VNImageRequestHandler(cgImage: scaledCG, options: [:])
        if (try? maskHandler.perform([maskReq])) != nil,
           let obs = maskReq.results?.first,
           !obs.allInstances.isEmpty,
           let maskedBuffer = try? obs.generateMaskedImage(
               ofInstances: obs.allInstances,
               from: maskHandler,
               croppedToInstancesExtent: false
           ) {
            let fgCI = CIImage(cvPixelBuffer: maskedBuffer)
            if let fgCG = ciContext.createCGImage(fgCI, from: fgCI.extent) {
                let mutable = NSMutableData()
                if let dest = CGImageDestinationCreateWithData(mutable, UTType.png.identifier as CFString, 1, nil) {
                    CGImageDestinationAddImage(dest, fgCG, nil)
                    if CGImageDestinationFinalize(dest) {
                        foregroundPNGData = mutable as Data
                    }
                }
            }
        }
        onSubProgress?(0.48)

        let hasSubject = foregroundPNGData != nil
        let bgProcessedCI: CIImage = {
            guard hasSubject, let blur = CIFilter(name: "CIGaussianBlur") else { return baseCI }
            blur.setValue(baseCI.clampedToExtent(), forKey: kCIInputImageKey)
            blur.setValue(10.0, forKey: kCIInputRadiusKey)
            return (blur.outputImage ?? baseCI).cropped(to: scaledExtent)
        }()
        guard let bgCG = ciContext.createCGImage(bgProcessedCI, from: scaledExtent) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        let bgMutable = NSMutableData()
        guard let bgDest = CGImageDestinationCreateWithData(bgMutable, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        CGImageDestinationAddImage(bgDest, bgCG, [kCGImageDestinationLossyCompressionQuality: 0.84] as CFDictionary)
        guard CGImageDestinationFinalize(bgDest) else { throw StudioAdvancedEngineError.exportFailed }
        let bgBase64 = (bgMutable as Data).base64EncodedString()
        let fgBase64 = foregroundPNGData?.base64EncodedString()
        onSubProgress?(0.64)

        let hexPair = extractDominantHexPair(from: scaledCG)
        let primaryHex = hexPair.primary
        let secondaryHex = hexPair.secondary
        let sceneLabels: [String] = ((try? await ClassifyImageRequest().perform(on: scaledCG)) ?? [])
            .filter { $0.confidence >= 0.28 }
            .prefix(4)
            .map { $0.identifier.replacingOccurrences(of: "_", with: " ") }

        var cardTitle = stem.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
        var cardCaption = String(localized: "Move pointer or drag to explore layered 3D depth.")
        var moodTag = hasSubject ? String(localized: "Spatial Depth") : String(localized: "3D Tilt")

        #if canImport(FoundationModels)
        if SystemLanguageModel.default.availability == .available {
            let langName = Locale(identifier: "en").localizedString(forIdentifier: Bundle.main.preferredLocalizations.first ?? "en") ?? "English"
            let prompt = """
            Create an editorial title, a 1-sentence caption, and a 1-2 word mood tag for a 3D spatial depth photo card.
            Photo filename: \(first.filename)
            Detected Vision scene tags: \(sceneLabels.isEmpty ? "general photo" : sceneLabels.joined(separator: ", "))
            Aspect ratio: \(scaledCG.width)x\(scaledCG.height)
            Respond strictly in \(langName).
            """
            if let resp = try? await StudioOnDeviceModelProvider.makePermissiveLocalSession(instructions: "Generate concise editorial spatial photo card metadata.").respond(to: prompt, generating: GenerableSpatialParallaxCard.self) {
                let g = resp.content
                if !g.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { cardTitle = g.title }
                if !g.caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { cardCaption = g.caption }
                if !g.moodTag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { moodTag = g.moodTag }
            }
        }
        #endif
        onSubProgress?(0.86)

        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
        }
        let aspectW = max(1, scaledCG.width)
        let aspectH = max(1, scaledCG.height)
        let fgLayerHTML: String = if let fgBase64 {
            "<img class=\"layer fg\" src=\"data:image/png;base64,\(fgBase64)\" alt=\"Subject\" draggable=\"false\" />"
        } else {
            ""
        }

        let html = """
        <!doctype html>
        <html lang="en">
        <head>
        <meta charset="utf-8" />
        <meta name="viewport" content="width=device-width,initial-scale=1" />
        <meta name="theme-color" content="\(primaryHex)" />
        <title>\(esc(cardTitle))</title>
        <style>
        :root { --accent: \(primaryHex); --secondary: \(secondaryHex); color-scheme: dark light; }
        * { box-sizing: border-box; margin: 0; padding: 0; }
        body {
          min-height: 100vh; display: flex; flex-direction: column; align-items: center; justify-content: center;
          padding: 20px; font-family: -apple-system, BlinkMacSystemFont, "SF Pro Display", sans-serif;
          background: radial-gradient(circle at 20% 15%, color-mix(in srgb, var(--accent) 28%, transparent), transparent 55%),
                      radial-gradient(circle at 85% 85%, color-mix(in srgb, var(--secondary) 24%, transparent), transparent 55%),
                      #0b0d12;
          color: #f5f7fa; overflow-x: hidden;
        }
        .stage { perspective: 1100px; width: min(100%, 540px); }
        .card {
          position: relative; width: 100%; aspect-ratio: \(aspectW) / \(aspectH); max-height: 70vh;
          border-radius: 26px; overflow: hidden; transform-style: preserve-3d;
          transition: transform 0.14s cubic-bezier(.22,1,.36,1), box-shadow 0.2s ease;
          box-shadow: 0 24px 60px rgba(0,0,0,.48), inset 0 1px 0 rgba(255,255,255,.35);
          border: 1px solid rgba(255,255,255,.18); cursor: grab; touch-action: none;
        }
        .card:active { cursor: grabbing; }
        .layer { position: absolute; inset: -6%; width: 112%; height: 112%; object-fit: cover; pointer-events: none; will-change: transform; }
        .bg { transform: translate3d(0,0,0) scale(1.04); filter: saturate(1.06); }
        .fg { transform: translate3d(0,0,46px) scale(1.02); filter: drop-shadow(0 18px 28px rgba(0,0,0,.42)); }
        .sheen {
          position: absolute; inset: 0; pointer-events: none;
          background: radial-gradient(circle at var(--mx, 50%) var(--my, 30%), rgba(255,255,255,.28), transparent 56%);
          mix-blend-mode: soft-light; transition: opacity .25s ease;
        }
        .glass-hud {
          position: absolute; left: 16px; right: 16px; bottom: 16px; padding: 14px 16px;
          border-radius: 18px; background: rgba(15,18,24,.46); backdrop-filter: blur(18px) saturate(160%);
          -webkit-backdrop-filter: blur(18px) saturate(160%); border: 1px solid rgba(255,255,255,.22);
          transform: translate3d(0,0,64px);
        }
        .pill {
          display: inline-block; font-size: 10px; font-weight: 700; letter-spacing: .06em; text-transform: uppercase;
          padding: 3px 9px; border-radius: 999px; margin-bottom: 6px;
          background: color-mix(in srgb, var(--accent) 40%, rgba(255,255,255,.14)); color: #fff;
        }
        h1 { font-size: clamp(16px, 2.8vw, 22px); font-weight: 700; letter-spacing: -0.02em; margin-bottom: 3px; }
        p { font-size: 12.5px; opacity: .82; line-height: 1.4; }
        .controls {
          margin-top: 14px; display: flex; align-items: center; gap: 10px; padding: 8px 14px;
          border-radius: 999px; background: rgba(255,255,255,.08); backdrop-filter: blur(14px);
          border: 1px solid rgba(255,255,255,.14); font-size: 11px; color: rgba(255,255,255,.82);
        }
        input[type=range] { accent-color: var(--accent); width: 110px; }
        </style>
        </head>
        <body>
        <div class="stage">
          <div class="card" id="card">
            <img class="layer bg" id="bg" src="data:image/jpeg;base64,\(bgBase64)" alt="Background" draggable="false" />
            \(fgLayerHTML)
            <div class="sheen" id="sheen"></div>
            <div class="glass-hud">
              <span class="pill">\(esc(moodTag))</span>
              <h1>\(esc(cardTitle))</h1>
              <p>\(esc(cardCaption))</p>
            </div>
          </div>
        </div>
        <div class="controls">
          <span>Depth</span>
          <input id="depth" type="range" min="0.4" max="2.0" step="0.1" value="1.1" />
        </div>
        <script>
        const card = document.getElementById('card');
        const bg = document.getElementById('bg');
        const fg = document.querySelector('.fg');
        const depthInput = document.getElementById('depth');
        let depth = 1.1;
        depthInput.addEventListener('input', e => depth = parseFloat(e.target.value));
        function applyTilt(nx, ny) {
          const rx = (0.5 - ny) * 16 * depth;
          const ry = (nx - 0.5) * 18 * depth;
          card.style.transform = `rotateX(${rx}deg) rotateY(${ry}deg)`;
          card.style.setProperty('--mx', `${nx * 100}%`);
          card.style.setProperty('--my', `${ny * 100}%`);
          bg.style.transform = `translate3d(${(0.5 - nx) * 14 * depth}px, ${(0.5 - ny) * 14 * depth}px, 0) scale(1.06)`;
          if (fg) fg.style.transform = `translate3d(${(nx - 0.5) * 26 * depth}px, ${(ny - 0.5) * 22 * depth}px, 48px) scale(1.03)`;
        }
        function resetTilt() {
          card.style.transform = 'rotateX(0deg) rotateY(0deg)';
          bg.style.transform = 'translate3d(0,0,0) scale(1.04)';
          if (fg) fg.style.transform = 'translate3d(0,0,46px) scale(1.02)';
        }
        card.addEventListener('pointermove', e => {
          const r = card.getBoundingClientRect();
          applyTilt((e.clientX - r.left) / r.width, (e.clientY - r.top) / r.height);
        });
        card.addEventListener('pointerleave', resetTilt);
        </script>
        </body>
        </html>
        """

        let dir = try studioOutputDirectory()
        let destURL = dir.appending(path: "\(stem)_Spatial3D_\(UUID().uuidString.prefix(5)).html", directoryHint: .notDirectory)
        try html.write(to: destURL, atomically: true, encoding: .utf8)
        onSubProgress?(1.0)
        return (makeOutputFile(url: destURL, filename: "\(stem)_Spatial3D.html"), cardTitle, hasSubject)
    }

    private static func extractDominantHexPair(from cgImage: CGImage) -> (primary: String, secondary: String) {
        let side = 20
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let ctx = CGContext(
            data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return ("#5E5CE6", "#32ADE6")
        }
        ctx.interpolationQuality = .low
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
        var buckets: [Int: (count: Int, rSum: Int, gSum: Int, bSum: Int)] = [:]
        for i in stride(from: 0, to: pixels.count, by: 4) {
            guard pixels[i + 3] >= 180 else { continue }
            let r = Int(pixels[i]), g = Int(pixels[i + 1]), b = Int(pixels[i + 2])
            let key = ((r >> 5) << 6) | ((g >> 5) << 3) | (b >> 5)
            var e = buckets[key] ?? (0, 0, 0, 0)
            e.count += 1; e.rSum += r; e.gSum += g; e.bSum += b
            buckets[key] = e
        }
        var picked: [String] = []
        for e in buckets.values.sorted(by: { $0.count > $1.count }) {
            guard e.count > 0 else { continue }
            let r = e.rSum / e.count, g = e.gSum / e.count, b = e.bSum / e.count
            let chroma = max(r, max(g, b)) - min(r, min(g, b))
            if chroma < 24 && !picked.isEmpty { continue }
            picked.append(String(format: "#%02X%02X%02X", r, g, b))
            if picked.count >= 2 { break }
        }
        return (picked.first ?? "#5E5CE6", picked.dropFirst().first ?? "#32ADE6")
    }

    // MARK: - 175. Vision / NaturalLanguage + FoundationModels -> Interactive Concept Knowledge Graph (.html)

    /// Extracts core entities and relationships from any PDF, text/Markdown, document image, or audio/video
    /// using Vision, NaturalLanguage, and FoundationModels, and generates an interactive clickable SVG
    /// Knowledge Graph & Concept Explorer webpage (.html).
    static func generateInteractiveKnowledgeGraphHTML(
        _ files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, title: String, nodeCount: Int, edgeCount: Int) {
        guard let first = files.first else { throw StudioModernAppleEngineError.emptyDocument }
        let stem = safeStem(from: first.filename, fallback: "KnowledgeGraph")
        onSubProgress?(0.14)

        var corpusParts: [String] = []
        for file in files.prefix(3) {
            let ext = file.fileURL?.pathExtension.lowercased() ?? URL(filePath: file.filename).pathExtension.lowercased()
            if ext == "pdf" {
                if let txt = try? await StudioAdvancedEngines.extractPDFText(file), !txt.isEmpty {
                    corpusParts.append(txt)
                }
            } else if ["png", "jpg", "jpeg", "webp", "heic", "tiff"].contains(ext) {
                if let md = try? await convertDocumentToMarkdown([file]), !md.markdown.isEmpty {
                    corpusParts.append(md.markdown)
                }
            } else if ["mp3", "m4a", "wav", "flac", "mp4", "mov"].contains(ext) {
                let tr = TranscribeMediaIntent()
                tr.inputFile = file
                if let res = try? await tr.perform(), let txt = res.value, !txt.isEmpty {
                    corpusParts.append(txt)
                }
            } else {
                if let txt = try? StudioAdvancedEngines.readTextFile(file), !txt.isEmpty {
                    corpusParts.append(txt)
                }
            }
        }
        let combined = corpusParts.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !combined.isEmpty else { throw StudioModernAppleEngineError.emptyDocument }
        onSubProgress?(0.38)

        let tagger = NLTagger(tagSchemes: [.nameTypeOrLexicalClass])
        let nlSample = String(combined.prefix(6000))
        tagger.string = nlSample
        var entityCounts: [String: (count: Int, cluster: String)] = [:]
        tagger.enumerateTags(in: nlSample.startIndex..<nlSample.endIndex, unit: .word, scheme: .nameTypeOrLexicalClass, options: [.omitPunctuation, .omitWhitespace, .joinNames]) { tag, range in
            guard let tag else { return true }
            let tok = String(nlSample[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard tok.count >= 2, tok.count <= 28 else { return true }
            let cluster: String?
            switch tag {
            case .personalName: cluster = "People"
            case .organizationName: cluster = "Org"
            case .placeName: cluster = "Place"
            case .noun where tok.count >= 4: cluster = "Concept"
            default: cluster = nil
            }
            if let cluster {
                var e = entityCounts[tok] ?? (0, cluster)
                e.count += 1
                entityCounts[tok] = e
            }
            return true
        }

        struct GraphNodeItem { let label: String; let cluster: String; let summary: String }
        struct GraphEdgeItem { let source: String; let target: String; let relation: String }

        var graphTitle = stem.replacingOccurrences(of: "_", with: " ")
        var graphOverview = String(localized: "Interactive concept map linking key ideas from your file.")
        var nodes: [GraphNodeItem] = []
        var edges: [GraphEdgeItem] = []

        #if canImport(FoundationModels)
        if SystemLanguageModel.default.availability == .available {
            let langName = Locale(identifier: "en").localizedString(forIdentifier: Bundle.main.preferredLocalizations.first ?? "en") ?? "English"
            let prompt = """
            Extract an interactive concept knowledge graph from this content.
            Return 6 to 10 high-signal nodes (with short label, cluster category, and 1-sentence summary) and 6 to 12 directed edges connecting exact node labels.
            Write all text strictly in \(langName).

            Content:
            \(String(combined.prefix(4500)))
            """
            if let resp = try? await StudioOnDeviceModelProvider.makePermissiveLocalSession(instructions: "Extract a concise concept knowledge graph grounded strictly in the provided text.").respond(to: prompt, generating: GenerableKnowledgeGraph.self) {
                let g = resp.content
                if !g.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { graphTitle = g.title }
                if !g.overview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { graphOverview = g.overview }
                var seenLabels = Set<String>()
                for n in g.nodes.prefix(10) {
                    let lbl = n.label.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !lbl.isEmpty, seenLabels.insert(lbl.lowercased()).inserted else { continue }
                    nodes.append(GraphNodeItem(label: lbl, cluster: n.cluster.isEmpty ? "Concept" : n.cluster, summary: n.summary))
                }
                for e in g.edges.prefix(14) {
                    if nodes.contains(where: { $0.label.caseInsensitiveCompare(e.source) == .orderedSame }),
                       nodes.contains(where: { $0.label.caseInsensitiveCompare(e.target) == .orderedSame }),
                       e.source.caseInsensitiveCompare(e.target) != .orderedSame {
                        edges.append(GraphEdgeItem(source: e.source, target: e.target, relation: e.relation))
                    }
                }
            }
        }
        #endif
        onSubProgress?(0.78)

        if nodes.count < 3 {
            let topEntities = entityCounts.sorted { $0.value.count > $1.value.count }.prefix(8)
            nodes = topEntities.map { GraphNodeItem(label: $0.key, cluster: $0.value.cluster, summary: String(localized: "Mentioned \($0.value.count) times in \(first.filename).")) }
            if nodes.isEmpty {
                nodes = [GraphNodeItem(label: graphTitle, cluster: "Core", summary: graphOverview)]
            }
            for i in 1..<nodes.count {
                edges.append(GraphEdgeItem(source: nodes[0].label, target: nodes[i].label, relation: "relates to"))
            }
        }

        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
        }

        let palette = ["#5E5CE6", "#32ADE6", "#FF6B4A", "#30D158", "#BF5AF2", "#FFD60A"]
        var clusterList: [String] = []
        for n in nodes where !clusterList.contains(n.cluster) { clusterList.append(n.cluster) }

        let cx = 380.0, cy = 170.0
        let positions: [(x: Double, y: Double)] = nodes.enumerated().map { idx, _ in
            if idx == 0 { return (cx, cy) }
            let angle = (Double(idx - 1) / Double(max(1, nodes.count - 1))) * Double.pi * 2.0 - Double.pi / 2.0
            return (cx + cos(angle) * 248.0, cy + sin(angle) * 118.0)
        }

        var edgeSVGParts: [String] = []
        for e in edges {
            guard let sIdx = nodes.firstIndex(where: { $0.label.caseInsensitiveCompare(e.source) == .orderedSame }),
                  let tIdx = nodes.firstIndex(where: { $0.label.caseInsensitiveCompare(e.target) == .orderedSame }) else { continue }
            let p1 = positions[sIdx], p2 = positions[tIdx]
            let isInitHL = (sIdx == 0 || tIdx == 0)
            edgeSVGParts.append(
                "<line class=\"edge\(isInitHL ? " hl" : "")\" data-src=\"\(sIdx)\" data-dst=\"\(tIdx)\" x1=\"\(Int(p1.x))\" y1=\"\(Int(p1.y))\" x2=\"\(Int(p2.x))\" y2=\"\(Int(p2.y))\" />"
            )
            if !e.relation.isEmpty {
                let mx = Int((p1.x + p2.x) / 2.0), my = Int((p1.y + p2.y) / 2.0) - 5
                edgeSVGParts.append(
                    "<text class=\"edge-lbl\(isInitHL ? " show" : "")\" data-src=\"\(sIdx)\" data-dst=\"\(tIdx)\" x=\"\(mx)\" y=\"\(my)\" text-anchor=\"middle\">\(esc(e.relation))</text>"
                )
            }
        }

        var nodeSVGParts: [String] = []
        for (idx, n) in nodes.enumerated() {
            let p = positions[idx]
            let colorIdx = clusterList.firstIndex(of: n.cluster) ?? 0
            let fill = palette[colorIdx % palette.count]
            let r = idx == 0 ? 25 : 19
            nodeSVGParts.append(
                "<g class=\"node\(idx == 0 ? " selected" : "")\" data-id=\"\(idx)\" data-cluster=\"\(esc(n.cluster))\" data-title=\"\(esc(n.label))\" data-summary=\"\(esc(n.summary))\"><circle cx=\"\(Int(p.x))\" cy=\"\(Int(p.y))\" r=\"\(r)\" fill=\"\(fill)\" /><text x=\"\(Int(p.x))\" y=\"\(Int(p.y) + 37)\">\(esc(n.label))</text></g>"
            )
        }

        let filterButtonsHTML = (["ALL"] + clusterList).map { c in
            "<button class=\"chip\(c == "ALL" ? " active" : "")\" data-filter=\"\(esc(c))\">\(esc(c))</button>"
        }.joined()

        let html = """
        <!doctype html>
        <html lang="en">
        <head>
        <meta charset="utf-8" />
        <meta name="viewport" content="width=device-width,initial-scale=1" />
        <meta name="theme-color" content="#5E5CE6" />
        <title>\(esc(graphTitle))</title>
        <style>
        :root { --accent: #5E5CE6; --secondary: #32ADE6; color-scheme: dark light; }
        * { box-sizing: border-box; margin: 0; padding: 0; }
        body {
          font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
          background: radial-gradient(circle at 15% 15%, rgba(94,92,230,.22), transparent 50%),
                      radial-gradient(circle at 85% 85%, rgba(50,173,230,.18), transparent 50%), #0d0f16;
          color: #f4f6fb; min-height: 100vh; padding: 18px;
        }
        .wrap { max-width: 860px; margin: 0 auto; display: flex; flex-direction: column; gap: 12px; }
        .header { display: flex; justify-content: space-between; align-items: flex-end; gap: 12px; flex-wrap: wrap; }
        h1 { font-size: 20px; font-weight: 700; letter-spacing: -0.02em; }
        .overview { font-size: 12.5px; opacity: .78; margin-top: 3px; }
        .filters { display: flex; gap: 6px; flex-wrap: wrap; }
        .chip {
          border: 1px solid rgba(255,255,255,.16); background: rgba(255,255,255,.07); color: #eef2ff;
          border-radius: 999px; padding: 5px 11px; font-size: 11px; font-weight: 600; cursor: pointer;
          transition: all .18s ease;
        }
        .chip.active { background: var(--accent); border-color: var(--accent); color: #fff; }
        .canvas-box {
          position: relative; border-radius: 22px; overflow: hidden;
          background: rgba(255,255,255,.04); border: 1px solid rgba(255,255,255,.14);
          backdrop-filter: blur(20px); height: 340px;
        }
        svg { width: 100%; height: 100%; display: block; }
        .edge { stroke: rgba(255,255,255,.20); stroke-width: 1.5; transition: all .2s ease; }
        .edge.hl { stroke: var(--secondary); stroke-width: 2.6; }
        .edge-lbl { font-size: 9.5px; fill: rgba(255,255,255,.65); opacity: 0; transition: opacity .2s ease; pointer-events: none; }
        .edge-lbl.show { opacity: 1; }
        .node { cursor: pointer; transition: opacity .2s ease; }
        .node.dim { opacity: 0.22; }
        .node circle { stroke: rgba(255,255,255,.45); stroke-width: 1.5; transition: transform .2s ease, stroke-width .2s ease; transform-box: fill-box; transform-origin: center; }
        .node.selected circle { stroke: #fff; stroke-width: 2.8; transform: scale(1.22); }
        .node text { font-size: 11px; font-weight: 600; fill: #fff; text-anchor: middle; pointer-events: none; }
        .inspector {
          padding: 14px 16px; border-radius: 18px; background: rgba(255,255,255,.06);
          border: 1px solid rgba(255,255,255,.14); backdrop-filter: blur(18px);
          display: flex; flex-direction: column; gap: 4px;
        }
        .ins-tag { font-size: 10px; font-weight: 700; text-transform: uppercase; letter-spacing: .06em; color: var(--secondary); }
        .ins-title { font-size: 15px; font-weight: 700; }
        .ins-body { font-size: 12.5px; opacity: .84; line-height: 1.45; }
        </style>
        </head>
        <body>
        <div class="wrap">
          <div class="header">
            <div><h1>\(esc(graphTitle))</h1><p class="overview">\(esc(graphOverview))</p></div>
            <div class="filters">\(filterButtonsHTML)</div>
          </div>
          <div class="canvas-box">
            <svg viewBox="0 0 760 340">
              \(edgeSVGParts.joined(separator: "\n"))
              \(nodeSVGParts.joined(separator: "\n"))
            </svg>
          </div>
          <div class="inspector">
            <span class="ins-tag" id="insTag">\(esc(nodes.first?.cluster ?? "Core"))</span>
            <div class="ins-title" id="insTitle">\(esc(nodes.first?.label ?? graphTitle))</div>
            <div class="ins-body" id="insBody">\(esc(nodes.first?.summary ?? graphOverview))</div>
          </div>
        </div>
        <script>
        const nodeEls = document.querySelectorAll('.node');
        const edgeEls = document.querySelectorAll('.edge');
        const lblEls = document.querySelectorAll('.edge-lbl');
        nodeEls.forEach(el => el.addEventListener('click', () => {
          const id = el.dataset.id;
          nodeEls.forEach(n => n.classList.toggle('selected', n.dataset.id === id));
          edgeEls.forEach(e => e.classList.toggle('hl', e.dataset.src === id || e.dataset.dst === id));
          lblEls.forEach(l => l.classList.toggle('show', l.dataset.src === id || l.dataset.dst === id));
          document.getElementById('insTag').textContent = el.dataset.cluster;
          document.getElementById('insTitle').textContent = el.dataset.title;
          document.getElementById('insBody').textContent = el.dataset.summary;
        }));
        document.querySelectorAll('.chip').forEach(btn => btn.addEventListener('click', () => {
          const f = btn.dataset.filter;
          document.querySelectorAll('.chip').forEach(c => c.classList.toggle('active', c === btn));
          nodeEls.forEach(n => n.classList.toggle('dim', f !== 'ALL' && n.dataset.cluster !== f));
        }));
        </script>
        </body>
        </html>
        """

        let dir = try studioOutputDirectory()
        let destURL = dir.appending(path: "\(stem)_KnowledgeGraph_\(UUID().uuidString.prefix(5)).html", directoryHint: .notDirectory)
        try html.write(to: destURL, atomically: true, encoding: .utf8)
        onSubProgress?(1.0)
        return (makeOutputFile(url: destURL, filename: "\(stem)_KnowledgeGraph.html"), graphTitle, nodes.count, edges.count)
    }

    // MARK: - 176. Vision / Speech + FoundationModels + AVSpeechSynthesizer -> Playable AI Audio Briefing (.m4a)

    /// Reads any PDF, Markdown/text, document photo, or media transcript, writes a natural spoken-word
    /// executive briefing script on-device with Apple Intelligence (`FoundationModels`), and synthesizes
    /// a ready-to-listen `.m4a` audio briefing via `AVSpeechSynthesizer`.
    static func generateSpokenAudioBriefing(
        _ files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, title: String, scriptMarkdown: String) {
        guard let first = files.first else { throw StudioModernAppleEngineError.emptyDocument }
        let stem = safeStem(from: first.filename, fallback: "AudioBriefing")
        onSubProgress?(0.12)

        var parts: [String] = []
        for file in files.prefix(3) {
            let ext = file.fileURL?.pathExtension.lowercased() ?? URL(filePath: file.filename).pathExtension.lowercased()
            if ext == "pdf" {
                if let txt = try? await StudioAdvancedEngines.extractPDFText(file), !txt.isEmpty { parts.append(txt) }
            } else if ["png", "jpg", "jpeg", "webp", "heic", "tiff"].contains(ext) {
                if let md = try? await convertDocumentToMarkdown([file]), !md.markdown.isEmpty { parts.append(md.markdown) }
            } else if ["mp3", "m4a", "wav", "flac", "mp4", "mov"].contains(ext) {
                let tr = TranscribeMediaIntent()
                tr.inputFile = file
                if let res = try? await tr.perform(), let txt = res.value, !txt.isEmpty { parts.append(txt) }
            } else {
                if let txt = try? StudioAdvancedEngines.readTextFile(file), !txt.isEmpty { parts.append(txt) }
            }
        }
        let sourceText = parts.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sourceText.isEmpty else { throw StudioModernAppleEngineError.emptyDocument }
        onSubProgress?(0.36)

        var title = "\(stem) Audio Briefing"
        var spokenNarration = String(sourceText.prefix(1400))
        var takeaways: [String] = []

        #if canImport(FoundationModels)
        if SystemLanguageModel.default.availability == .available {
            let langName = Locale(identifier: "en").localizedString(forIdentifier: Bundle.main.preferredLocalizations.first ?? "en") ?? "English"
            let prompt = """
            Turn this document into a warm, crystal-clear 45-to-75-second spoken-word executive audio briefing.
            Avoid bullet characters, asterisks, URLs, or markdown symbols in the spoken sections so speech synthesis sounds completely natural.
            Write strictly in \(langName).

            Source content:
            \(String(sourceText.prefix(4500)))
            """
            if let resp = try? await StudioOnDeviceModelProvider.makePermissiveLocalSession(instructions: "Write a clear, natural spoken-word executive briefing grounded strictly in the provided text.").respond(to: prompt, generating: GenerableSpokenBriefing.self) {
                let g = resp.content
                if !g.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { title = g.title }
                let spokenBlocks = ([g.intro] + g.spokenSections + [g.closing])
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                if !spokenBlocks.isEmpty {
                    spokenNarration = spokenBlocks.joined(separator: "\n\n")
                }
                takeaways = g.keyTakeaways.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            }
        }
        #endif
        onSubProgress?(0.65)

        let audioOutput = try await StudioAdvancedEngines.synthesizeSpeechAudio(text: spokenNarration)
        onSubProgress?(0.95)

        var mdLines: [String] = ["# \(title)"]
        if !takeaways.isEmpty {
            mdLines.append("## \(String(localized: "Key Takeaways"))")
            for item in takeaways {
                mdLines.append("- \(item)")
            }
        }
        mdLines.append("## \(String(localized: "Briefing Script"))")
        mdLines.append(spokenNarration)

        let dir = try studioOutputDirectory()
        let namedURL = dir.appending(path: "\(stem)_Briefing_\(UUID().uuidString.prefix(5)).m4a", directoryHint: .notDirectory)
        if (try? FileManager.default.copyItem(at: audioOutput.url, to: namedURL)) != nil {
            onSubProgress?(1.0)
            return (makeOutputFile(url: namedURL, filename: "\(stem)_Briefing.m4a"), title, mdLines.joined(separator: "\n\n"))
        }
        onSubProgress?(1.0)
        return (audioOutput, title, mdLines.joined(separator: "\n\n"))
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
