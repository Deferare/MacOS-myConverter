import Accelerate
import AppIntents
import AVFoundation
import CommonCrypto
import Compression
import CoreGraphics
import CoreImage
import CoreText
import CryptoKit
import Foundation
import ImageIO
import PDFKit
import Security
import SQLite3
import UniformTypeIdentifiers
import Vision
#if canImport(FoundationModels)
import FoundationModels
#endif
#if canImport(SoundAnalysis)
import SoundAnalysis
#endif

// MARK: - Nebula Apple Framework Studio Engines
// 1. Native Office OpenXML Studio (.xlsx styled workbook builder/reader & .docx document builder/reader)
// 2. Zero-Knowledge AES-256-GCM File Vault (.myvault via CommonCrypto PBKDF2-SHA256 + CryptoKit) & Invisible PNG Provenance Seal
// 3. Apple Security + ASN.1 DER X.509 SSL/TLS Certificate Lab (.pem / .cer / .crt / .der)
// 4. Jupyter Notebook Lab (.ipynb parser, .py/.md/.pdf exporter, CSV-to-EDA generator)
// 5. RFC 5322 Email Archiver & Inspector (.eml MIME multipart / RFC 2047 decoder, SPF/DKIM/DMARC audit, attachment extractor)
// 6. Accelerate vDSP Forensic Audio Spectrogram & Lossless Authenticity Analyzer (.png + live compact grid)
// 7. Comic/Manga Archive Studio (.cbz + ComicInfo.xml), Offline Mermaid Diagram Studio (.mmd), & YAML ↔ TOML ↔ JSON Transcoder

nonisolated enum StudioNebulaEngineError: LocalizedError {
    case unsupportedInput
    case xlsxBuildFailed
    case xlsxParseFailed
    case docxBuildFailed
    case docxParseFailed
    case vaultEncryptionFailed
    case vaultInvalidContainer
    case vaultWrongPassphraseOrTampered
    case vaultPassphraseRequired
    case imageSealEncodeFailed
    case imageSealNotFound
    case certificateParseFailed
    case notebookParseFailed
    case emailParseFailed
    case emailNoAttachments
    case spectrogramAnalysisFailed
    case comicBuildFailed
    case comicParseFailed
    case mermaidGenerationFailed
    case configParseFailed

    var errorDescription: String? {
        switch self {
        case .unsupportedInput:
            String(localized: "Attach a supported file to run this Studio workflow.")
        case .xlsxBuildFailed:
            String(localized: "Could not build the Excel (.xlsx) workbook from the provided content.")
        case .xlsxParseFailed:
            String(localized: "Could not read a valid Excel (.xlsx) workbook archive.")
        case .docxBuildFailed:
            String(localized: "Could not build the Word (.docx) document from the provided content.")
        case .docxParseFailed:
            String(localized: "Could not read a valid Word (.docx) document archive.")
        case .vaultEncryptionFailed:
            String(localized: "Could not seal the encrypted AES-256-GCM Studio vault.")
        case .vaultInvalidContainer:
            String(localized: "The file is not a valid Studio encrypted vault (.myvault).")
        case .vaultWrongPassphraseOrTampered:
            String(localized: "Wrong passphrase or the vault authentication tag failed verification.")
        case .vaultPassphraseRequired:
            String(localized: "Enter the vault passphrase to decrypt and unlock this file.")
        case .imageSealEncodeFailed:
            String(localized: "Could not embed the invisible provenance seal into the PNG image.")
        case .imageSealNotFound:
            String(localized: "No invisible Studio provenance seal was detected in this image.")
        case .certificateParseFailed:
            String(localized: "Could not parse a valid X.509 SSL/TLS certificate (.pem/.cer/.crt/.der).")
        case .notebookParseFailed:
            String(localized: "Could not read a valid Jupyter Notebook (.ipynb) JSON document.")
        case .emailParseFailed:
            String(localized: "Could not parse a valid RFC 5322 email (.eml) message.")
        case .emailNoAttachments:
            String(localized: "This email message does not contain any downloadable attachments.")
        case .spectrogramAnalysisFailed:
            String(localized: "Could not decode audio samples for FFT forensic spectrogram analysis.")
        case .comicBuildFailed:
            String(localized: "Attach at least one image or PDF page to publish a .cbz comic archive.")
        case .comicParseFailed:
            String(localized: "Could not read any page images inside this .cbz comic archive.")
        case .mermaidGenerationFailed:
            String(localized: "Could not synthesize a valid Mermaid diagram (.mmd).")
        case .configParseFailed:
            String(localized: "Could not parse the attached YAML, TOML, or JSON configuration file.")
        }
    }
}

// MARK: - On-Device FoundationModels @Generable Structs

#if canImport(FoundationModels)
@Generable(description: "A structured tabular spreadsheet generated on-device.")
fileprivate struct GenerableSpreadsheetTable {
    @Guide(description: "Concise workbook sheet title (2-5 words, no special slash characters).")
    var sheetName: String

    @Guide(description: "3 to 7 concise column header names.")
    var headers: [String]

    @Guide(description: "Up to 20 data rows, each row formatted as pipe-separated cells matching headers (e.g. 'Item A | 12 | 49.90').")
    var pipeRows: [String]
}

@Generable(description: "A structured Word document outline synthesized on-device.")
fileprivate struct GenerableWordDocument {
    @Guide(description: "Clear document title.")
    var title: String

    @Guide(description: "Short one-line subtitle or executive summary.")
    var subtitle: String

    @Guide(description: "3 to 6 structured sections formatted as 'HEADING::BODY PARAGRAPH (use | for bullet lines)'.")
    var sections: [String]
}

@Generable(description: "A clean offline-renderable Mermaid diagram.")
fileprivate struct GenerableMermaidDiagram {
    @Guide(description: "Concise diagram title (2-6 words).")
    var title: String

    @Guide(description: "Valid Mermaid diagram code starting with 'flowchart TD', 'flowchart LR', 'sequenceDiagram', or 'stateDiagram-v2'. Keep node IDs simple ASCII like A, B, C and short clear labels inside brackets or quotes. 5 to 14 nodes max.")
    var mermaidCode: String
}

@Generable(description: "A concise email executive summary and reply draft.")
fileprivate struct GenerableEmailBrief {
    @Guide(description: "2 to 3 sentence executive summary of the email.")
    var summary: String

    @Guide(description: "Up to 4 concise action items or follow-up questions.")
    var actionItems: [String]

    @Guide(description: "Polite, ready-to-send reply draft matching the language of the email.")
    var replyDraft: String
}
#endif

// MARK: - 1. Office OpenXML Parsed Models (.xlsx & .docx)

nonisolated struct StudioParsedXLSXSheet: Identifiable, Sendable {
    let id: Int
    let name: String
    let rows: [[String]]
    let totalRows: Int
    let totalColumns: Int
}

nonisolated struct StudioParsedXLSXWorkbook: Sendable {
    let title: String
    let sheets: [StudioParsedXLSXSheet]
    let totalRows: Int

    static func inspect(url: URL, maxRowsPerSheet: Int = 240) -> StudioParsedXLSXWorkbook? {
        guard let zipData = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        let entries = StudioZIPCentralDirectoryParser.parseEntries(from: zipData, maxEntries: 300)
        guard !entries.isEmpty else { return nil }

        func entryData(_ path: String) -> Data? {
            let norm = path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
            guard let e = entries.first(where: { $0.name.lowercased() == norm }) else { return nil }
            return StudioAuroraZIPHelper.extractEntry(e, from: zipData, maxOutputBytes: 12 * 1024 * 1024)
        }

        // Parse sharedStrings.xml if present
        let sharedStrings: [String] = {
            guard let data = entryData("xl/sharedStrings.xml") else { return [] }
            return XLSXSharedStringsParser.parse(data: data)
        }()

        // Parse workbook.xml + rels to recover true sheet names & paths
        var sheetSpecs: [(name: String, path: String)] = []
        if let wbData = entryData("xl/workbook.xml") {
            let parsedMeta = XLSXWorkbookMetaParser.parse(data: wbData)
            var relMap: [String: String] = [:]
            if let relData = entryData("xl/_rels/workbook.xml.rels") {
                relMap = XLSXRelationshipsParser.parse(data: relData)
            }
            for (idx, meta) in parsedMeta.enumerated() {
                let targetRaw = relMap[meta.relID] ?? "worksheets/sheet\(idx + 1).xml"
                let cleanTarget: String
                if targetRaw.hasPrefix("/") {
                    cleanTarget = String(targetRaw.dropFirst())
                } else if targetRaw.lowercased().hasPrefix("xl/") {
                    cleanTarget = targetRaw
                } else {
                    cleanTarget = "xl/" + targetRaw
                }
                sheetSpecs.append((meta.name, cleanTarget))
            }
        }
        if sheetSpecs.isEmpty {
            let fallbackSheets = entries
                .filter { $0.name.lowercased().hasPrefix("xl/worksheets/sheet") && $0.name.lowercased().hasSuffix(".xml") }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            for (idx, e) in fallbackSheets.enumerated() {
                sheetSpecs.append(("Sheet \(idx + 1)", e.name))
            }
        }
        guard !sheetSpecs.isEmpty else { return nil }

        var sheets: [StudioParsedXLSXSheet] = []
        var totalRowsAll = 0
        for (idx, spec) in sheetSpecs.prefix(16).enumerated() {
            guard let sData = entryData(spec.path) else { continue }
            let parsed = XLSXWorksheetParser.parse(data: sData, sharedStrings: sharedStrings, maxRows: maxRowsPerSheet)
            totalRowsAll += parsed.totalRows
            sheets.append(StudioParsedXLSXSheet(
                id: idx,
                name: spec.name,
                rows: parsed.rows,
                totalRows: parsed.totalRows,
                totalColumns: parsed.maxCols
            ))
        }
        guard !sheets.isEmpty else { return nil }
        return StudioParsedXLSXWorkbook(
            title: url.deletingPathExtension().lastPathComponent,
            sheets: sheets,
            totalRows: totalRowsAll
        )
    }
}

private nonisolated final class XLSXSharedStringsParser: NSObject, XMLParserDelegate {
    private var items: [String] = []
    private var inSI = false
    private var inT = false
    private var inRPh = false
    private var buffer = ""

    static func parse(data: Data) -> [String] {
        let delegate = XLSXSharedStringsParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.items
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
        if local == "si" { inSI = true; buffer = "" }
        else if local == "rPh" { inRPh = true }
        else if local == "t", inSI, !inRPh { inT = true }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inT { buffer.append(string) }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
        if local == "t" { inT = false }
        else if local == "rPh" { inRPh = false }
        else if local == "si" {
            items.append(buffer)
            inSI = false
        }
    }
}

private nonisolated final class XLSXWorkbookMetaParser: NSObject, XMLParserDelegate {
    private var specs: [(name: String, relID: String)] = []

    static func parse(data: Data) -> [(name: String, relID: String)] {
        let delegate = XLSXWorkbookMetaParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.specs
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
        if local == "sheet", let name = attributeDict["name"] {
            let rid = attributeDict["r:id"] ?? attributeDict["id"] ?? ""
            specs.append((name, rid))
        }
    }
}

private nonisolated final class XLSXRelationshipsParser: NSObject, XMLParserDelegate {
    private var map: [String: String] = [:]

    static func parse(data: Data) -> [String: String] {
        let delegate = XLSXRelationshipsParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.map
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
        if local == "Relationship", let id = attributeDict["Id"], let target = attributeDict["Target"] {
            map[id] = target
        }
    }
}

private nonisolated final class XLSXWorksheetParser: NSObject, XMLParserDelegate {
    private let sharedStrings: [String]
    private let maxRows: Int
    private var rows: [[String]] = []
    private var totalRows = 0
    private var maxCols = 0

    private var currentRow: [Int: String] = [:]
    private var currentRowMaxCol = -1
    private var inRow = false
    private var currentCellType = ""
    private var currentCellCol = 0
    private var nextFallbackCol = 0
    private var inValue = false
    private var inInlineT = false
    private var valueBuffer = ""

    init(sharedStrings: [String], maxRows: Int) {
        self.sharedStrings = sharedStrings
        self.maxRows = maxRows
    }

    static func parse(data: Data, sharedStrings: [String], maxRows: Int) -> (rows: [[String]], totalRows: Int, maxCols: Int) {
        let delegate = XLSXWorksheetParser(sharedStrings: sharedStrings, maxRows: maxRows)
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        let cols = max(delegate.maxCols, 0)
        let normalized = delegate.rows.map { r -> [String] in
            if r.count >= cols { return r }
            return r + Array(repeating: "", count: cols - r.count)
        }
        return (normalized, delegate.totalRows, cols)
    }

    private static func columnIndex(fromCellRef ref: String) -> Int? {
        var col = 0
        var hasLetters = false
        for scalar in ref.unicodeScalars {
            let v = scalar.value
            if v >= 65 && v <= 90 {
                col = col * 26 + Int(v - 64)
                hasLetters = true
            } else if v >= 97 && v <= 122 {
                col = col * 26 + Int(v - 96)
                hasLetters = true
            } else {
                break
            }
        }
        return hasLetters ? max(0, col - 1) : nil
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
        if local == "row" {
            inRow = true
            currentRow = [:]
            currentRowMaxCol = -1
            nextFallbackCol = 0
        } else if local == "c", inRow {
            currentCellType = attributeDict["t"] ?? ""
            if let ref = attributeDict["r"], let idx = Self.columnIndex(fromCellRef: ref) {
                currentCellCol = min(idx, 64)
            } else {
                currentCellCol = min(nextFallbackCol, 64)
            }
            nextFallbackCol = currentCellCol + 1
            valueBuffer = ""
        } else if local == "v", inRow {
            inValue = true
            valueBuffer = ""
        } else if local == "t", inRow, currentCellType == "inlineStr" {
            inInlineT = true
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inValue || inInlineT {
            valueBuffer.append(string)
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
        if local == "v" {
            inValue = false
        } else if local == "t" {
            inInlineT = false
        } else if local == "c", inRow {
            let resolved: String
            switch currentCellType {
            case "s":
                if let idx = Int(valueBuffer.trimmingCharacters(in: .whitespacesAndNewlines)),
                   idx >= 0, idx < sharedStrings.count {
                    resolved = sharedStrings[idx]
                } else {
                    resolved = valueBuffer
                }
            case "b":
                resolved = valueBuffer == "1" ? "TRUE" : "FALSE"
            default:
                resolved = valueBuffer
            }
            if !resolved.isEmpty {
                currentRow[currentCellCol] = resolved
                currentRowMaxCol = max(currentRowMaxCol, currentCellCol)
            }
        } else if local == "row", inRow {
            inRow = false
            if currentRowMaxCol >= 0 {
                totalRows += 1
                let colCount = currentRowMaxCol + 1
                maxCols = max(maxCols, colCount)
                if rows.count < maxRows {
                    var dense = Array(repeating: "", count: colCount)
                    for (c, val) in currentRow where c < colCount {
                        dense[c] = val
                    }
                    rows.append(dense)
                }
            }
        }
    }
}

nonisolated struct StudioParsedDOCXBlock: Identifiable, Sendable {
    enum Kind: Sendable {
        case heading1
        case heading2
        case heading3
        case paragraph
        case bullet
        case table([[String]])
    }

    let id: Int
    let kind: Kind
    let text: String
}

nonisolated struct StudioParsedDOCXDocument: Sendable {
    let title: String
    let blocks: [StudioParsedDOCXBlock]
    let wordCount: Int
    let paragraphCount: Int
    let tableCount: Int

    var plainText: String {
        blocks.map { block in
            switch block.kind {
            case .heading1: return "# \(block.text)"
            case .heading2: return "## \(block.text)"
            case .heading3: return "### \(block.text)"
            case .bullet: return "• \(block.text)"
            case .paragraph: return block.text
            case .table(let rows):
                return rows.map { $0.joined(separator: " | ") }.joined(separator: "\n")
            }
        }.joined(separator: "\n\n")
    }

    static func inspect(url: URL) -> StudioParsedDOCXDocument? {
        guard let zipData = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        let entries = StudioZIPCentralDirectoryParser.parseEntries(from: zipData, maxEntries: 250)
        guard let docEntry = entries.first(where: { $0.name.lowercased() == "word/document.xml" }),
              let docData = StudioAuroraZIPHelper.extractEntry(docEntry, from: zipData, maxOutputBytes: 12 * 1024 * 1024) else {
            return nil
        }
        let blocks = DOCXDocumentXMLParser.parse(data: docData)
        guard !blocks.isEmpty else { return nil }
        let words = blocks.reduce(0) { acc, blk in
            switch blk.kind {
            case .table(let rows):
                return acc + rows.flatMap { $0 }.reduce(0) { $0 + $1.split(whereSeparator: \.isWhitespace).count }
            default:
                return acc + blk.text.split(whereSeparator: \.isWhitespace).count
            }
        }
        let paraCount = blocks.filter {
            if case .table = $0.kind { return false }
            return true
        }.count
        let tableCount = blocks.count - paraCount
        let firstHeading = blocks.first(where: {
            if case .heading1 = $0.kind { return true }
            return false
        })?.text
        let title = (firstHeading?.isEmpty == false ? firstHeading! : url.deletingPathExtension().lastPathComponent)
        return StudioParsedDOCXDocument(
            title: title,
            blocks: blocks,
            wordCount: words,
            paragraphCount: paraCount,
            tableCount: tableCount
        )
    }
}

private nonisolated final class DOCXDocumentXMLParser: NSObject, XMLParserDelegate {
    private var blocks: [StudioParsedDOCXBlock] = []
    private var inTable = false
    private var currentTableRows: [[String]] = []
    private var currentRowCells: [String] = []
    private var inTableCell = false
    private var cellBuffer = ""

    private var inParagraph = false
    private var pBuffer = ""
    private var pStyle = ""
    private var isBullet = false
    private var inText = false

    static func parse(data: Data) -> [StudioParsedDOCXBlock] {
        let delegate = DOCXDocumentXMLParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.blocks
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
        switch local {
        case "tbl":
            inTable = true
            currentTableRows = []
        case "tr" where inTable:
            currentRowCells = []
        case "tc" where inTable:
            inTableCell = true
            cellBuffer = ""
        case "p":
            inParagraph = true
            pBuffer = ""
            pStyle = ""
            isBullet = false
        case "pStyle" where inParagraph:
            pStyle = (attributeDict["w:val"] ?? attributeDict["val"] ?? "").lowercased()
        case "numPr" where inParagraph:
            isBullet = true
        case "t" where inParagraph:
            inText = true
        case "tab" where inParagraph:
            pBuffer.append("\t")
        case "br" where inParagraph:
            pBuffer.append("\n")
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inText { pBuffer.append(string) }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
        switch local {
        case "t":
            inText = false
        case "p" where inParagraph:
            inParagraph = false
            let cleaned = pBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
            if inTableCell {
                if !cleaned.isEmpty {
                    cellBuffer = cellBuffer.isEmpty ? cleaned : (cellBuffer + " " + cleaned)
                }
            } else if !cleaned.isEmpty, blocks.count < 400 {
                let kind: StudioParsedDOCXBlock.Kind
                if pStyle.contains("heading1") || pStyle == "title" || pStyle == "1" {
                    kind = .heading1
                } else if pStyle.contains("heading2") || pStyle == "subtitle" || pStyle == "2" {
                    kind = .heading2
                } else if pStyle.contains("heading3") || pStyle == "3" {
                    kind = .heading3
                } else if isBullet || pStyle.contains("list") {
                    kind = .bullet
                } else {
                    kind = .paragraph
                }
                blocks.append(StudioParsedDOCXBlock(id: blocks.count, kind: kind, text: cleaned))
            }
        case "tc" where inTableCell:
            inTableCell = false
            currentRowCells.append(cellBuffer)
        case "tr" where inTable:
            if !currentRowCells.isEmpty {
                currentTableRows.append(currentRowCells)
            }
        case "tbl" where inTable:
            inTable = false
            if !currentTableRows.isEmpty, blocks.count < 400 {
                blocks.append(StudioParsedDOCXBlock(id: blocks.count, kind: .table(currentTableRows), text: ""))
            }
        default:
            break
        }
    }
}

// MARK: - 2. Zero-Knowledge AES-256-GCM Vault & Invisible PNG Seal Models

nonisolated struct StudioParsedVaultManifest: Codable, Sendable {
    static let magicBytes: [UInt8] = Array("MYCVLT01".utf8)

    let version: Int
    let originalFilename: String
    let originalByteCount: Int64
    let isMultiFileArchive: Bool
    let fileCount: Int
    let cipherSuite: String
    let kdfAlgorithm: String
    let kdfIterations: Int
    let createdISO8601: String
    let plaintextSHA256Prefix: String
    let hint: String?
    let saltBase64: String
    let nonceBase64: String

    static func inspect(url: URL) -> StudioParsedVaultManifest? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let prefix = try? handle.read(upToCount: 12), prefix.count == 12 else { return nil }
        guard Array(prefix[0..<8]) == magicBytes else { return nil }
        let headerLen = Int(UInt32(prefix[8]) | (UInt32(prefix[9]) << 8) | (UInt32(prefix[10]) << 16) | (UInt32(prefix[11]) << 24))
        guard headerLen >= 16, headerLen <= 65_536 else { return nil }
        guard let headerData = try? handle.read(upToCount: headerLen), headerData.count == headerLen else { return nil }
        return try? JSONDecoder().decode(StudioParsedVaultManifest.self, from: headerData)
    }
}

nonisolated struct StudioParsedInvisibleSeal: Codable, Sendable {
    static let magic = "MYCSEAL1|"

    let message: String
    let author: String
    let timestampISO8601: String
    let sha256Prefix: String
    let verified: Bool

    static func inspect(url: URL) -> StudioParsedInvisibleSeal? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let w = cg.width
        let h = cg.height
        guard w * h >= 512 else { return nil }
        let maxReadPixels = min(w * h, 16_384 * 3)
        let rowsNeeded = min(h, max(1, (maxReadPixels + w - 1) / w))
        guard let sliceCG = cg.cropping(to: CGRect(x: 0, y: 0, width: w, height: rowsNeeded)) else { return nil }
        let bytesPerRow = w * 4
        var rgba = [UInt8](repeating: 0, count: rowsNeeded * bytesPerRow)
        guard let ctx = CGContext(
            data: &rgba,
            width: w,
            height: rowsNeeded,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.draw(sliceCG, in: CGRect(x: 0, y: 0, width: w, height: rowsNeeded))

        // Read 3x majority-voted bits from blue channel LSB
        func readByte(at byteIndex: Int) -> UInt8? {
            var value: UInt8 = 0
            for bit in 0..<8 {
                let logicalBit = byteIndex * 8 + bit
                let basePx = logicalBit * 3
                guard basePx + 2 < maxReadPixels else { return nil }
                let b0 = rgba[basePx * 4 + 2] & 1
                let b1 = rgba[(basePx + 1) * 4 + 2] & 1
                let b2 = rgba[(basePx + 2) * 4 + 2] & 1
                let maj: UInt8 = (Int(b0) + Int(b1) + Int(b2)) >= 2 ? 1 : 0
                value = (value << 1) | maj
            }
            return value
        }

        let magicBytes = Array(magic.utf8)
        for (i, expected) in magicBytes.enumerated() {
            guard readByte(at: i) == expected else { return nil }
        }
        guard let lenHi = readByte(at: magicBytes.count),
              let lenLo = readByte(at: magicBytes.count + 1) else { return nil }
        let payloadLen = (Int(lenHi) << 8) | Int(lenLo)
        guard payloadLen >= 10, payloadLen <= 1200 else { return nil }

        var payload = Data(capacity: payloadLen)
        let start = magicBytes.count + 2
        for i in 0..<payloadLen {
            guard let b = readByte(at: start + i) else { return nil }
            payload.append(b)
        }
        guard let text = String(data: payload, encoding: .utf8) else { return nil }
        let parts = text.components(separatedBy: "\u{1F}")
        guard parts.count == 4 else { return nil }
        let author = parts[0]
        let ts = parts[1]
        let msg = parts[2]
        let storedHash = parts[3]
        let recomputed = SHA256.hash(data: Data("\(author)\u{1F}\(ts)\u{1F}\(msg)".utf8))
            .map { String(format: "%02x", $0) }.joined().prefix(16)
        return StudioParsedInvisibleSeal(
            message: msg,
            author: author,
            timestampISO8601: ts,
            sha256Prefix: String(storedHash),
            verified: String(recomputed) == storedHash
        )
    }
}

// MARK: - 3. X.509 SSL/TLS Certificate Parsed Model (Apple Security + Pure-Swift ASN.1 DER)

nonisolated struct StudioParsedX509Certificate: Sendable {
    enum TrustStatus: String, Sendable {
        case valid
        case expiringSoon
        case expired
        case notYetValid
    }

    let commonName: String
    let subjectSummary: String
    let subjectDN: String
    let issuerDN: String
    let serialHex: String
    let notBefore: Date?
    let notAfter: Date?
    let daysRemaining: Int?
    let status: TrustStatus
    let keyAlgorithm: String
    let keyBitSize: Int
    let signatureAlgorithm: String
    let sanEntries: [String]
    let sha256Fingerprint: String
    let sha1Fingerprint: String
    let isPEM: Bool
    let isSelfSigned: Bool
    let isCA: Bool
    let derData: Data

    static func inspect(url: URL) -> StudioParsedX509Certificate? {
        guard let raw = try? Data(contentsOf: url, options: .mappedIfSafe), !raw.isEmpty, raw.count <= 2 * 1024 * 1024 else {
            return nil
        }
        let extracted = extractDER(from: raw)
        guard let der = extracted?.der else { return nil }
        guard let cert = SecCertificateCreateWithData(nil, der as CFData) else { return nil }

        let summary = (SecCertificateCopySubjectSummary(cert) as String?) ?? url.deletingPathExtension().lastPathComponent
        var cnRef: CFString?
        SecCertificateCopyCommonName(cert, &cnRef)
        let commonName = (cnRef as String?) ?? summary

        var keyAlgo = "Public Key"
        var keyBits = 0
        if let pubKey = SecCertificateCopyKey(cert),
           let attrs = SecKeyCopyAttributes(pubKey) as? [CFString: Any] {
            if let t = attrs[kSecAttrKeyType] as? String {
                if t == (kSecAttrKeyTypeRSA as String) { keyAlgo = "RSA" }
                else if t == (kSecAttrKeyTypeECSECPrimeRandom as String) { keyAlgo = "ECDSA" }
                else { keyAlgo = t }
            }
            if let bits = attrs[kSecAttrKeySizeInBits] as? Int {
                keyBits = bits
            }
        }

        let sha256 = SHA256.hash(data: der).map { String(format: "%02X", $0) }.joined(separator: ":")
        let sha1 = Insecure.SHA1.hash(data: der).map { String(format: "%02X", $0) }.joined(separator: ":")

        let asn = ASN1X509LiteParser.parse(der: der)
        let now = Date()
        let daysRem: Int? = asn.notAfter.map { Int(floor($0.timeIntervalSince(now) / 86_400)) }
        let status: TrustStatus = {
            if let nb = asn.notBefore, nb > now { return .notYetValid }
            if let na = asn.notAfter {
                if na < now { return .expired }
                if na.timeIntervalSince(now) <= 30 * 86_400 { return .expiringSoon }
            }
            return .valid
        }()

        let subjectDN = asn.subjectDN.isEmpty ? "CN=\(commonName)" : asn.subjectDN
        let issuerDN = asn.issuerDN.isEmpty ? subjectDN : asn.issuerDN
        return StudioParsedX509Certificate(
            commonName: commonName,
            subjectSummary: summary,
            subjectDN: subjectDN,
            issuerDN: issuerDN,
            serialHex: asn.serialHex.isEmpty ? "—" : asn.serialHex,
            notBefore: asn.notBefore,
            notAfter: asn.notAfter,
            daysRemaining: daysRem,
            status: status,
            keyAlgorithm: keyAlgo,
            keyBitSize: keyBits,
            signatureAlgorithm: asn.signatureAlgo.isEmpty ? "X.509" : asn.signatureAlgo,
            sanEntries: asn.sans,
            sha256Fingerprint: sha256,
            sha1Fingerprint: sha1,
            isPEM: extracted?.isPEM ?? false,
            isSelfSigned: !subjectDN.isEmpty && subjectDN == issuerDN,
            isCA: asn.isCA,
            derData: der
        )
    }

    static func extractDER(from data: Data) -> (der: Data, isPEM: Bool)? {
        if let text = String(data: data, encoding: .utf8),
           let begin = text.range(of: "-----BEGIN CERTIFICATE-----"),
           let end = text.range(of: "-----END CERTIFICATE-----", range: begin.upperBound..<text.endIndex) {
            let body = text[begin.upperBound..<end.lowerBound]
                .components(separatedBy: .whitespacesAndNewlines)
                .joined()
            if let decoded = Data(base64Encoded: body), !decoded.isEmpty {
                return (decoded, true)
            }
        }
        // Raw DER sequence starts with 0x30
        if data.first == 0x30 {
            return (data, false)
        }
        return nil
    }

    static func encodePEM(fromDER der: Data) -> String {
        let b64 = der.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
        return "-----BEGIN CERTIFICATE-----\n\(b64)\n-----END CERTIFICATE-----\n"
    }
}

private nonisolated enum ASN1X509LiteParser {
    struct Node {
        let tag: UInt8
        let value: Data
        let children: [Node]
    }

    struct ParsedFields {
        var serialHex = ""
        var signatureAlgo = ""
        var issuerDN = ""
        var subjectDN = ""
        var notBefore: Date?
        var notAfter: Date?
        var sans: [String] = []
        var isCA = false
    }

    private static let oidNames: [String: String] = [
        "2.5.4.3": "CN",
        "2.5.4.6": "C",
        "2.5.4.7": "L",
        "2.5.4.8": "ST",
        "2.5.4.10": "O",
        "2.5.4.11": "OU",
        "1.2.840.113549.1.1.11": "SHA256-RSA",
        "1.2.840.113549.1.1.12": "SHA384-RSA",
        "1.2.840.113549.1.1.13": "SHA512-RSA",
        "1.2.840.113549.1.1.5": "SHA1-RSA",
        "1.2.840.113549.1.1.10": "RSASSA-PSS",
        "1.2.840.10045.4.3.2": "ECDSA-SHA256",
        "1.2.840.10045.4.3.3": "ECDSA-SHA384",
        "1.2.840.10045.4.3.4": "ECDSA-SHA512",
        "1.3.101.112": "Ed25519"
    ]

    static func parse(der: Data) -> ParsedFields {
        var out = ParsedFields()
        let bytes = [UInt8](der)
        var offset = 0
        guard let root = readNode(bytes, &offset, depth: 0), root.children.count >= 1 else { return out }
        let tbs = root.children[0]
        let items = tbs.children
        guard items.count >= 6 else { return out }

        var idx = 0
        if items[0].tag == 0xA0 { idx = 1 } // explicit v3 version
        guard idx + 5 < items.count else { return out }

        // Serial Number (INTEGER 0x02)
        let serialBytes = items[idx].value
        out.serialHex = serialBytes.map { String(format: "%02X", $0) }.joined(separator: ":")

        // Signature Algorithm
        if let oidNode = items[idx + 1].children.first, oidNode.tag == 0x06 {
            let oid = decodeOID(oidNode.value)
            out.signatureAlgo = oidNames[oid] ?? oid
        }

        // Issuer DN
        out.issuerDN = decodeDN(items[idx + 2])

        // Validity
        let validity = items[idx + 3].children
        if validity.count >= 2 {
            out.notBefore = decodeTime(validity[0])
            out.notAfter = decodeTime(validity[1])
        }

        // Subject DN
        out.subjectDN = decodeDN(items[idx + 4])

        // Optional Extensions ([3] 0xA3)
        for extWrapper in items.dropFirst(idx + 6) where extWrapper.tag == 0xA3 {
            guard let extSeq = extWrapper.children.first else { continue }
            for ext in extSeq.children {
                guard let oidNode = ext.children.first, oidNode.tag == 0x06 else { continue }
                let oid = decodeOID(oidNode.value)
                guard let octet = ext.children.last(where: { $0.tag == 0x04 }) else { continue }
                if oid == "2.5.29.17" {
                    // Subject Alternative Name
                    var so = 0
                    let sBytes = [UInt8](octet.value)
                    if let sanSeq = readNode(sBytes, &so, depth: 0) {
                        for nameNode in sanSeq.children {
                            if nameNode.tag == 0x82, let dns = String(data: nameNode.value, encoding: .utf8) {
                                out.sans.append(dns)
                            } else if nameNode.tag == 0x87 {
                                if nameNode.value.count == 4 {
                                    out.sans.append(nameNode.value.map(String.init).joined(separator: "."))
                                } else if nameNode.value.count == 16 {
                                    out.sans.append(stride(from: 0, to: 16, by: 2).map {
                                        String(format: "%02x%02x", nameNode.value[$0], nameNode.value[$0 + 1])
                                    }.joined(separator: ":"))
                                }
                            } else if nameNode.tag == 0x81, let email = String(data: nameNode.value, encoding: .utf8) {
                                out.sans.append(email)
                            }
                        }
                    }
                } else if oid == "2.5.29.19" {
                    // Basic Constraints
                    var bo = 0
                    let bBytes = [UInt8](octet.value)
                    if let bcSeq = readNode(bBytes, &bo, depth: 0),
                       let boolNode = bcSeq.children.first, boolNode.tag == 0x01,
                       let first = boolNode.value.first, first != 0 {
                        out.isCA = true
                    }
                }
            }
        }
        return out
    }

    private static func readNode(_ bytes: [UInt8], _ offset: inout Int, depth: Int) -> Node? {
        guard depth < 10, offset + 2 <= bytes.count else { return nil }
        let tag = bytes[offset]
        offset += 1
        let lenByte = bytes[offset]
        offset += 1
        let length: Int
        if (lenByte & 0x80) == 0 {
            length = Int(lenByte)
        } else {
            let count = Int(lenByte & 0x7F)
            guard count >= 1, count <= 4, offset + count <= bytes.count else { return nil }
            var acc = 0
            for _ in 0..<count {
                acc = (acc << 8) | Int(bytes[offset])
                offset += 1
            }
            length = acc
        }
        guard length >= 0, offset + length <= bytes.count else { return nil }
        let start = offset
        let end = offset + length
        let slice = Data(bytes[start..<end])
        let isConstructed = (tag & 0x20) != 0
        var children: [Node] = []
        if isConstructed {
            var childOff = start
            while childOff < end {
                guard let child = readNode(bytes, &childOff, depth: depth + 1) else { break }
                children.append(child)
            }
        }
        offset = end
        return Node(tag: tag, value: slice, children: children)
    }

    private static func decodeOID(_ data: Data) -> String {
        let bytes = [UInt8](data)
        guard !bytes.isEmpty else { return "" }
        let first = Int(bytes[0]) / 40
        let second = Int(bytes[0]) % 40
        var parts = ["\(first)", "\(second)"]
        var acc: UInt64 = 0
        for b in bytes.dropFirst() {
            acc = (acc << 7) | UInt64(b & 0x7F)
            if (b & 0x80) == 0 {
                parts.append("\(acc)")
                acc = 0
            }
        }
        return parts.joined(separator: ".")
    }

    private static func decodeDN(_ node: Node) -> String {
        var comps: [String] = []
        for rdn in node.children {
            for atv in rdn.children where atv.children.count >= 2 {
                let oid = decodeOID(atv.children[0].value)
                let label = oidNames[oid] ?? oid
                let valData = atv.children[1].value
                let val = String(data: valData, encoding: .utf8)
                    ?? String(data: valData, encoding: .isoLatin1)
                    ?? ""
                if !val.isEmpty {
                    comps.append("\(label)=\(val)")
                }
            }
        }
        return comps.joined(separator: ", ")
    }

    private static func decodeTime(_ node: Node) -> Date? {
        guard let str = String(data: node.value, encoding: .ascii) else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        if node.tag == 0x17 { // UTCTime YYMMDDHHMMSSZ
            f.dateFormat = "yyMMddHHmmss'Z'"
            return f.date(from: str)
        } else if node.tag == 0x18 { // GeneralizedTime YYYYMMDDHHMMSSZ
            f.dateFormat = "yyyyMMddHHmmss'Z'"
            return f.date(from: str)
        }
        return nil
    }
}

// MARK: - 4. Jupyter Notebook (.ipynb) Parsed Model

nonisolated struct StudioParsedNotebookCell: Identifiable, Sendable {
    let id: Int
    let cellType: String
    let executionCount: Int?
    let source: String
    let textOutputs: [String]
    let imagePNGDatas: [Data]
    let errorSummary: String?
}

nonisolated struct StudioParsedNotebook: Sendable {
    let title: String
    let kernelName: String
    let language: String
    let cells: [StudioParsedNotebookCell]
    let codeCellCount: Int
    let markdownCellCount: Int
    let plotCount: Int

    static func inspect(url: URL, includeImages: Bool = true) -> StudioParsedNotebook? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawCells = root["cells"] as? [[String: Any]] else {
            return nil
        }
        let meta = root["metadata"] as? [String: Any]
        let kernelspec = meta?["kernelspec"] as? [String: Any]
        let langInfo = meta?["language_info"] as? [String: Any]
        let kernelName = (kernelspec?["display_name"] as? String)
            ?? (kernelspec?["name"] as? String)
            ?? "Python 3"
        let language = (langInfo?["name"] as? String)
            ?? (kernelspec?["language"] as? String)
            ?? "python"

        func joinLines(_ any: Any?) -> String {
            if let s = any as? String { return s }
            if let arr = any as? [String] { return arr.joined() }
            return ""
        }

        var cells: [StudioParsedNotebookCell] = []
        var codeCount = 0
        var mdCount = 0
        var plotCount = 0
        var firstTitle: String?

        for (idx, raw) in rawCells.prefix(120).enumerated() {
            let cType = (raw["cell_type"] as? String) ?? "code"
            let source = joinLines(raw["source"]).trimmingCharacters(in: .newlines)
            if cType == "code" { codeCount += 1 }
            else if cType == "markdown" {
                mdCount += 1
                if firstTitle == nil {
                    if let hLine = source.components(separatedBy: .newlines).first(where: { $0.hasPrefix("#") }) {
                        firstTitle = hLine.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
                    }
                }
            }
            let execCount = raw["execution_count"] as? Int
            var textOuts: [String] = []
            var pngs: [Data] = []
            var errSummary: String?

            if let outputs = raw["outputs"] as? [[String: Any]] {
                for out in outputs.prefix(12) {
                    let oType = (out["output_type"] as? String) ?? ""
                    if oType == "stream" {
                        let t = joinLines(out["text"]).trimmingCharacters(in: .newlines)
                        if !t.isEmpty { textOuts.append(String(t.prefix(1800))) }
                    } else if oType == "execute_result" || oType == "display_data" {
                        if let dMap = out["data"] as? [String: Any] {
                            if let pngB64Any = dMap["image/png"] ?? dMap["image/jpeg"] {
                                plotCount += 1
                                if includeImages, pngs.count < 4 {
                                    let b64 = joinLines(pngB64Any).components(separatedBy: .whitespacesAndNewlines).joined()
                                    if let imgData = Data(base64Encoded: b64) {
                                        pngs.append(imgData)
                                    }
                                }
                            } else if let plain = dMap["text/plain"] {
                                let t = joinLines(plain).trimmingCharacters(in: .newlines)
                                if !t.isEmpty { textOuts.append(String(t.prefix(1600))) }
                            }
                        }
                    } else if oType == "error" {
                        let eName = (out["ename"] as? String) ?? "Error"
                        let eVal = (out["evalue"] as? String) ?? ""
                        errSummary = "\(eName): \(eVal)"
                    }
                }
            }

            cells.append(StudioParsedNotebookCell(
                id: idx,
                cellType: cType,
                executionCount: execCount,
                source: source,
                textOutputs: textOuts,
                imagePNGDatas: pngs,
                errorSummary: errSummary
            ))
        }

        let title = (firstTitle?.isEmpty == false ? firstTitle! : url.deletingPathExtension().lastPathComponent)
        return StudioParsedNotebook(
            title: title,
            kernelName: kernelName,
            language: language,
            cells: cells,
            codeCellCount: codeCount,
            markdownCellCount: mdCount,
            plotCount: plotCount
        )
    }
}

// MARK: - 5. RFC 5322 Email (.eml) Parsed Model

nonisolated struct StudioParsedEmailAttachment: Identifiable, Sendable {
    let id: Int
    let filename: String
    let mimeType: String
    let byteCount: Int
    let data: Data
}

nonisolated struct StudioParsedEmail: Sendable {
    let subject: String
    let fromName: String
    let fromAddress: String
    let toList: [String]
    let ccList: [String]
    let dateText: String
    let spfStatus: String?
    let dkimStatus: String?
    let dmarcStatus: String?
    let plainBody: String
    let attachments: [StudioParsedEmailAttachment]

    static func inspect(url: URL, includeAttachmentData: Bool = false) -> StudioParsedEmail? {
        guard let rawData = try? Data(contentsOf: url, options: .mappedIfSafe),
              !rawData.isEmpty,
              rawData.count <= 32 * 1024 * 1024 else { return nil }
        let rawText = String(data: rawData, encoding: .utf8)
            ?? String(data: rawData, encoding: .isoLatin1)
            ?? ""
        guard !rawText.isEmpty else { return nil }

        let normalized = rawText.replacingOccurrences(of: "\r\n", with: "\n")
        let splitRange = normalized.range(of: "\n\n")
        let headerBlock = splitRange.map { String(normalized[..<$0.lowerBound]) } ?? normalized
        let bodyBlock = splitRange.map { String(normalized[$0.upperBound...]) } ?? ""

        let headers = parseHeaders(headerBlock)
        guard headers["from"] != nil || headers["subject"] != nil || headers["date"] != nil || headers["to"] != nil else {
            return nil
        }

        let subject = decodeRFC2047(headers["subject"] ?? url.deletingPathExtension().lastPathComponent)
        let rawFrom = decodeRFC2047(headers["from"] ?? "")
        let (fromName, fromAddress) = splitAddress(rawFrom)
        let toList = (headers["to"] ?? "").split(separator: ",").map { decodeRFC2047(String($0).trimmingCharacters(in: .whitespaces)) }.filter { !$0.isEmpty }
        let ccList = (headers["cc"] ?? "").split(separator: ",").map { decodeRFC2047(String($0).trimmingCharacters(in: .whitespaces)) }.filter { !$0.isEmpty }
        let dateText = headers["date"] ?? ""

        let authRes = (headers["authentication-results"] ?? "").lowercased()
        func parseAuth(_ key: String) -> String? {
            guard let r = authRes.range(of: "\(key)=") else { return nil }
            let rest = authRes[r.upperBound...]
            let tok = rest.prefix(while: { $0.isLetter || $0 == "-" })
            return tok.isEmpty ? nil : String(tok).uppercased()
        }

        var plainParts: [String] = []
        var htmlParts: [String] = []
        var attachments: [StudioParsedEmailAttachment] = []

        parseMIMEPart(
            headers: headers,
            body: bodyBlock,
            includeAttachmentData: includeAttachmentData,
            depth: 0,
            plainParts: &plainParts,
            htmlParts: &htmlParts,
            attachments: &attachments
        )

        let bestBody: String
        if !plainParts.isEmpty {
            bestBody = plainParts.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        } else if !htmlParts.isEmpty {
            bestBody = stripHTML(htmlParts.joined(separator: "\n\n")).trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            bestBody = bodyBlock.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        return StudioParsedEmail(
            subject: subject.isEmpty ? url.deletingPathExtension().lastPathComponent : subject,
            fromName: fromName,
            fromAddress: fromAddress,
            toList: toList,
            ccList: ccList,
            dateText: dateText,
            spfStatus: parseAuth("spf"),
            dkimStatus: parseAuth("dkim"),
            dmarcStatus: parseAuth("dmarc"),
            plainBody: bestBody,
            attachments: attachments
        )
    }

    private static func parseHeaders(_ block: String) -> [String: String] {
        var result: [String: String] = [:]
        var currentKey: String?
        for line in block.components(separatedBy: "\n") {
            if (line.hasPrefix(" ") || line.hasPrefix("\t")), let key = currentKey {
                result[key, default: ""] += " " + line.trimmingCharacters(in: .whitespaces)
            } else if let colon = line.firstIndex(of: ":") {
                let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let val = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                if let existing = result[key] {
                    result[key] = existing + "; " + val
                } else {
                    result[key] = val
                }
                currentKey = key
            }
        }
        return result
    }

    private static func parseMIMEPart(
        headers: [String: String],
        body: String,
        includeAttachmentData: Bool,
        depth: Int,
        plainParts: inout [String],
        htmlParts: inout [String],
        attachments: inout [StudioParsedEmailAttachment]
    ) {
        guard depth < 6 else { return }
        let ct = headers["content-type"] ?? "text/plain"
        let ctLower = ct.lowercased()
        let cd = headers["content-disposition"] ?? ""
        let encoding = (headers["content-transfer-encoding"] ?? "7bit").lowercased()

        if ctLower.contains("multipart/"), let boundary = extractParam("boundary", from: ct) {
            let delimiter = "--" + boundary
            let segments = body.components(separatedBy: delimiter)
            for seg in segments.dropFirst() {
                let trimmed = seg.trimmingCharacters(in: CharacterSet(charactersIn: "\r\n"))
                if trimmed.hasPrefix("--") || trimmed.isEmpty { continue }
                if let r = trimmed.range(of: "\n\n") {
                    let subHeaders = parseHeaders(String(trimmed[..<r.lowerBound]))
                    let subBody = String(trimmed[r.upperBound...])
                    parseMIMEPart(
                        headers: subHeaders,
                        body: subBody,
                        includeAttachmentData: includeAttachmentData,
                        depth: depth + 1,
                        plainParts: &plainParts,
                        htmlParts: &htmlParts,
                        attachments: &attachments
                    )
                }
            }
            return
        }

        let filename = decodeRFC2047(extractParam("filename", from: cd) ?? extractParam("name", from: ct) ?? "")
        let isAttachment = cd.lowercased().contains("attachment") || !filename.isEmpty
        let decodedData = decodeTransferBody(body, encoding: encoding)

        if isAttachment {
            let mime = ct.split(separator: ";").first.map { String($0).trimmingCharacters(in: .whitespaces).lowercased() } ?? "application/octet-stream"
            let safeName = filename.isEmpty ? "attachment-\(attachments.count + 1).bin" : filename
            attachments.append(StudioParsedEmailAttachment(
                id: attachments.count,
                filename: safeName,
                mimeType: mime,
                byteCount: decodedData.count,
                data: includeAttachmentData ? decodedData : Data()
            ))
        } else if ctLower.contains("text/html") {
            let text = String(data: decodedData, encoding: .utf8) ?? String(data: decodedData, encoding: .isoLatin1) ?? ""
            if !text.isEmpty { htmlParts.append(text) }
        } else if ctLower.contains("text/plain") || ctLower.isEmpty {
            let text = String(data: decodedData, encoding: .utf8) ?? String(data: decodedData, encoding: .isoLatin1) ?? ""
            if !text.isEmpty { plainParts.append(text) }
        }
    }

    private static func extractParam(_ name: String, from header: String) -> String? {
        let pattern = "(?i)\\b\(name)\\s*=\\s*(?:\"([^\"]*)\"|([^;\\s]+))"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: header, range: NSRange(location: 0, length: (header as NSString).length)) else {
            return nil
        }
        if match.range(at: 1).location != NSNotFound, let r = Range(match.range(at: 1), in: header) {
            return String(header[r])
        }
        if match.range(at: 2).location != NSNotFound, let r = Range(match.range(at: 2), in: header) {
            return String(header[r])
        }
        return nil
    }

    private static func decodeTransferBody(_ body: String, encoding: String) -> Data {
        if encoding.contains("base64") {
            let cleaned = body.components(separatedBy: .whitespacesAndNewlines).joined()
            return Data(base64Encoded: cleaned) ?? Data(body.utf8)
        } else if encoding.contains("quoted-printable") {
            return decodeQuotedPrintable(body)
        }
        return Data(body.utf8)
    }

    private static func decodeQuotedPrintable(_ input: String) -> Data {
        let joined = input.replacingOccurrences(of: "=\n", with: "")
        let bytes = Array(joined.utf8)
        var out = Data()
        out.reserveCapacity(bytes.count)
        var i = 0
        while i < bytes.count {
            if bytes[i] == 0x3D, i + 2 < bytes.count,
               let h1 = hexDigit(bytes[i + 1]), let h2 = hexDigit(bytes[i + 2]) {
                out.append((h1 << 4) | h2)
                i += 3
            } else {
                out.append(bytes[i])
                i += 1
            }
        }
        return out
    }

    private static func hexDigit(_ b: UInt8) -> UInt8? {
        switch b {
        case 48...57: return b - 48
        case 65...70: return b - 55
        case 97...102: return b - 87
        default: return nil
        }
    }

    private static func decodeRFC2047(_ raw: String) -> String {
        guard raw.contains("=?") else { return raw }
        guard let regex = try? NSRegularExpression(pattern: #"=\?([^?]+)\?([bBqQ])\?([^?]+)\?="#) else {
            return raw
        }
        let ns = raw as NSString
        let matches = regex.matches(in: raw, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return raw }
        var out = raw
        for m in matches.reversed() {
            guard let fullR = Range(m.range, in: out),
                  let encR = Range(m.range(at: 2), in: out),
                  let payR = Range(m.range(at: 3), in: out) else { continue }
            let enc = out[encR].uppercased()
            let pay = String(out[payR])
            let decodedData: Data?
            if enc == "B" {
                decodedData = Data(base64Encoded: pay)
            } else {
                decodedData = decodeQuotedPrintable(pay.replacingOccurrences(of: "_", with: " "))
            }
            if let d = decodedData,
               let s = String(data: d, encoding: .utf8) ?? String(data: d, encoding: .isoLatin1) {
                out.replaceSubrange(fullR, with: s)
            }
        }
        return out
    }

    private static func splitAddress(_ raw: String) -> (String, String) {
        if let lt = raw.firstIndex(of: "<"), let gt = raw.firstIndex(of: ">"), lt < gt {
            let name = raw[..<lt].trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
            let addr = raw[raw.index(after: lt)..<gt].trimmingCharacters(in: .whitespaces)
            return (name.isEmpty ? addr : name, addr)
        }
        let t = raw.trimmingCharacters(in: .whitespaces)
        return (t, t)
    }

    private static func stripHTML(_ html: String) -> String {
        var s = html
            .replacingOccurrences(of: #"(?is)<(script|style)[^>]*>.*?</\1>"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)<br\s*/?>"#, with: "\n", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)</(p|div|tr|li|h[1-6])>"#, with: "\n", options: .regularExpression)
            .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        let entities: [(String, String)] = [
            ("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'")
        ]
        for (k, v) in entities { s = s.replacingOccurrences(of: k, with: v) }
        return s.replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
    }
}

// MARK: - 6. Comic / Manga Archive (.cbz) Parsed Model

nonisolated struct StudioParsedComicBook: Sendable {
    let title: String
    let series: String?
    let writer: String?
    let summary: String?
    let isMangaRTL: Bool
    let pageEntries: [StudioZIPCentralDirectoryParser.Entry]

    var pageCount: Int { pageEntries.count }

    static func inspect(url: URL) -> StudioParsedComicBook? {
        guard let zipData = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        let entries = StudioZIPCentralDirectoryParser.parseEntries(from: zipData, maxEntries: 600)
        let imgExts: Set<String> = ["jpg", "jpeg", "png", "webp", "heic", "gif", "bmp", "tif", "tiff"]
        let pages = entries.filter { e in
            let lower = e.name.lowercased()
            if lower.contains("__macosx") || lower.hasSuffix("/") || URL(filePath: e.name).lastPathComponent.hasPrefix(".") {
                return false
            }
            let ext = URL(filePath: lower).pathExtension
            return imgExts.contains(ext)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

        guard !pages.isEmpty else { return nil }

        var title = url.deletingPathExtension().lastPathComponent
        var series: String?
        var writer: String?
        var summary: String?
        var isManga = false

        if let infoEntry = entries.first(where: { $0.name.lowercased().hasSuffix("comicinfo.xml") }),
           let infoData = StudioAuroraZIPHelper.extractEntry(infoEntry, from: zipData, maxOutputBytes: 512 * 1024),
           let xml = String(data: infoData, encoding: .utf8) {
            func tag(_ name: String) -> String? {
                let pattern = "(?is)<\(name)>(.*?)</\(name)>"
                guard let rx = try? NSRegularExpression(pattern: pattern),
                      let m = rx.firstMatch(in: xml, range: NSRange(location: 0, length: (xml as NSString).length)),
                      let r = Range(m.range(at: 1), in: xml) else { return nil }
                let v = String(xml[r]).trimmingCharacters(in: .whitespacesAndNewlines)
                return v.isEmpty ? nil : v
            }
            if let t = tag("Title") { title = t }
            series = tag("Series")
            writer = tag("Writer")
            summary = tag("Summary")
            if let manga = tag("Manga")?.lowercased(), manga.contains("yes") {
                isManga = true
            }
        }
        return StudioParsedComicBook(
            title: title,
            series: series,
            writer: writer,
            summary: summary,
            isMangaRTL: isManga,
            pageEntries: pages
        )
    }

    static func loadPageCGImage(url: URL, entry: StudioZIPCentralDirectoryParser.Entry, maxSide: Int = 1600) -> CGImage? {
        guard let zipData = try? Data(contentsOf: url, options: .mappedIfSafe),
              let data = StudioAuroraZIPHelper.extractEntry(entry, from: zipData, maxOutputBytes: 24 * 1024 * 1024),
              let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }
}

// MARK: - 7. Offline Native Mermaid Diagram (.mmd) Parsed Model

nonisolated struct StudioParsedMermaidNode: Identifiable, Sendable {
    enum Shape: Sendable {
        case rect
        case rounded
        case stadium
        case diamond
        case circle
        case database
    }

    let id: String
    let label: String
    let shape: Shape
    let layer: Int
    let order: Int
}

nonisolated struct StudioParsedMermaidEdge: Identifiable, Sendable {
    let id: Int
    let from: String
    let to: String
    let label: String?
    let isDashed: Bool
}

nonisolated struct StudioParsedMermaidDiagram: Sendable {
    enum Kind: String, Sendable {
        case flowchart
        case sequence
        case state
    }

    let kind: Kind
    let direction: String
    let title: String?
    let nodes: [StudioParsedMermaidNode]
    let edges: [StudioParsedMermaidEdge]
    let participants: [String]
    let rawSource: String

    static func parse(url: URL) -> StudioParsedMermaidDiagram? {
        guard let text = try? String(contentsOf: url, encoding: .utf8), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return parse(text: text, fallbackTitle: url.deletingPathExtension().lastPathComponent)
    }

    static func parse(text: String, fallbackTitle: String? = nil) -> StudioParsedMermaidDiagram {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("%%") }

        var title = fallbackTitle
        var kind: Kind = .flowchart
        var direction = "TD"

        var nodeMap: [String: (label: String, shape: StudioParsedMermaidNode.Shape, order: Int)] = [:]
        var edges: [StudioParsedMermaidEdge] = []
        var participants: [String] = []

        func registerNode(_ raw: String) -> String {
            let trimmed = raw.trimmingCharacters(in: CharacterSet(charactersIn: " ;"))
            if trimmed == "[*]" {
                let id = "__start__"
                if nodeMap[id] == nil {
                    nodeMap[id] = ("●", .circle, nodeMap.count)
                }
                return id
            }
            let patterns: [(String, StudioParsedMermaidNode.Shape)] = [
                (#"^([A-Za-z0-9_\-]+)\s*\(\((.+)\)\)$"#, .circle),
                (#"^([A-Za-z0-9_\-]+)\s*\(\[(.+)\]\)$"#, .stadium),
                (#"^([A-Za-z0-9_\-]+)\s*\[\((.+)\)\]$"#, .database),
                (#"^([A-Za-z0-9_\-]+)\s*\{(.+)\}$"#, .diamond),
                (#"^([A-Za-z0-9_\-]+)\s*\((.+)\)$"#, .rounded),
                (#"^([A-Za-z0-9_\-]+)\s*\[(.+)\]$"#, .rect)
            ]
            for (pat, shape) in patterns {
                if let rx = try? NSRegularExpression(pattern: pat),
                   let m = rx.firstMatch(in: trimmed, range: NSRange(location: 0, length: (trimmed as NSString).length)),
                   let idR = Range(m.range(at: 1), in: trimmed),
                   let lblR = Range(m.range(at: 2), in: trimmed) {
                    let id = String(trimmed[idR])
                    let label = String(trimmed[lblR]).trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                    if let existing = nodeMap[id] {
                        nodeMap[id] = (label.isEmpty ? existing.label : label, shape, existing.order)
                    } else {
                        nodeMap[id] = (label.isEmpty ? id : label, shape, nodeMap.count)
                    }
                    return id
                }
            }
            let cleanID = trimmed.replacingOccurrences(of: "\"", with: "")
            if nodeMap[cleanID] == nil {
                nodeMap[cleanID] = (cleanID, .rounded, nodeMap.count)
            }
            return cleanID
        }

        let arrowRegex = try? NSRegularExpression(
            pattern: #"^(.+?)\s*(-->|\-\.\->|==>|---|->|\-\->>|\-\->|\-\-x)\s*(?:\|([^|]+)\|)?\s*(.+?)(?:\s*:\s*(.+))?$"#
        )
        let labeledArrowRegex = try? NSRegularExpression(
            pattern: #"^(.+?)\s*--\s*([^->]+?)\s*-->\s*(.+)$"#
        )

        for line in lines {
            let lower = line.lowercased()
            if lower.hasPrefix("title:") {
                title = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
                continue
            }
            if lower.hasPrefix("flowchart") || lower.hasPrefix("graph") {
                kind = .flowchart
                let parts = line.split(whereSeparator: \.isWhitespace)
                if parts.count >= 2 {
                    let dir = parts[1].uppercased()
                    if ["TD", "TB", "LR", "RL", "BT"].contains(dir) {
                        direction = dir == "TB" ? "TD" : dir
                    }
                }
                continue
            }
            if lower.hasPrefix("sequencediagram") {
                kind = .sequence
                continue
            }
            if lower.hasPrefix("statediagram") {
                kind = .state
                continue
            }
            if lower.hasPrefix("subgraph") || lower == "end" || lower.hasPrefix("style ") || lower.hasPrefix("classdef ") || lower.hasPrefix("class ") || lower.hasPrefix("note ") || lower == "---" {
                continue
            }
            if kind == .sequence && (lower.hasPrefix("participant ") || lower.hasPrefix("actor ")) {
                let rest = line.split(separator: " ", maxSplits: 1).last.map(String.init) ?? ""
                let name = rest.components(separatedBy: " as ").first?.trimmingCharacters(in: .whitespaces) ?? rest
                if !name.isEmpty && !participants.contains(name) { participants.append(name) }
                continue
            }

            if let rx = labeledArrowRegex,
               let m = rx.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)),
               let lR = Range(m.range(at: 1), in: line),
               let lblR = Range(m.range(at: 2), in: line),
               let rR = Range(m.range(at: 3), in: line) {
                let from = registerNode(String(line[lR]))
                let to = registerNode(String(line[rR]))
                let lbl = String(line[lblR]).trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                edges.append(StudioParsedMermaidEdge(id: edges.count, from: from, to: to, label: lbl.isEmpty ? nil : lbl, isDashed: false))
                continue
            }

            if let rx = arrowRegex,
               let m = rx.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)),
               let lR = Range(m.range(at: 1), in: line),
               let aR = Range(m.range(at: 2), in: line),
               let rR = Range(m.range(at: 4), in: line) {
                let arrow = String(line[aR])
                let dashed = arrow.contains(".") || (kind == .sequence && arrow.hasPrefix("--"))
                var label: String?
                if m.range(at: 3).location != NSNotFound, let pR = Range(m.range(at: 3), in: line) {
                    label = String(line[pR]).trimmingCharacters(in: .whitespaces)
                } else if m.range(at: 5).location != NSNotFound, let cR = Range(m.range(at: 5), in: line) {
                    label = String(line[cR]).trimmingCharacters(in: .whitespaces)
                }
                let fromRaw = String(line[lR]).trimmingCharacters(in: .whitespaces)
                let toRaw = String(line[rR]).trimmingCharacters(in: .whitespaces)
                if kind == .sequence {
                    if !participants.contains(fromRaw) { participants.append(fromRaw) }
                    if !participants.contains(toRaw) { participants.append(toRaw) }
                    let f = registerNode(fromRaw)
                    let t = registerNode(toRaw)
                    edges.append(StudioParsedMermaidEdge(id: edges.count, from: f, to: t, label: label, isDashed: dashed))
                } else {
                    let f = registerNode(fromRaw)
                    let t = registerNode(toRaw)
                    edges.append(StudioParsedMermaidEdge(id: edges.count, from: f, to: t, label: label, isDashed: dashed))
                }
                continue
            }

            // Standalone node declaration
            if line.contains("[") || line.contains("(") || line.contains("{") {
                _ = registerNode(line)
            }
        }

        // Topological layering (BFS longest-path with cycle cap)
        var inDegree: [String: Int] = [:]
        var adj: [String: [String]] = [:]
        for id in nodeMap.keys { inDegree[id] = 0 }
        for e in edges where e.from != e.to {
            adj[e.from, default: []].append(e.to)
            inDegree[e.to, default: 0] += 1
        }
        var layers: [String: Int] = [:]
        var queue = nodeMap.keys
            .filter { (inDegree[$0] ?? 0) == 0 }
            .sorted { (nodeMap[$0]?.order ?? 0) < (nodeMap[$1]?.order ?? 0) }
        if queue.isEmpty, let first = nodeMap.keys.sorted(by: { (nodeMap[$0]?.order ?? 0) < (nodeMap[$1]?.order ?? 0) }).first {
            queue = [first]
        }
        for q in queue { layers[q] = 0 }
        var visitBudget = max(64, nodeMap.count * 6)
        while !queue.isEmpty && visitBudget > 0 {
            visitBudget -= 1
            let curr = queue.removeFirst()
            let nextLayer = (layers[curr] ?? 0) + 1
            for nxt in adj[curr] ?? [] {
                if nextLayer > (layers[nxt] ?? -1) && nextLayer <= nodeMap.count {
                    layers[nxt] = nextLayer
                    queue.append(nxt)
                }
            }
        }
        for id in nodeMap.keys where layers[id] == nil {
            layers[id] = 0
        }

        var perLayerCounter: [Int: Int] = [:]
        let sortedIDs = nodeMap.keys.sorted { lhs, rhs in
            let ll = layers[lhs] ?? 0
            let rl = layers[rhs] ?? 0
            if ll != rl { return ll < rl }
            return (nodeMap[lhs]?.order ?? 0) < (nodeMap[rhs]?.order ?? 0)
        }
        let nodes: [StudioParsedMermaidNode] = sortedIDs.map { id in
            let info = nodeMap[id]!
            let ly = layers[id] ?? 0
            let ord = perLayerCounter[ly, default: 0]
            perLayerCounter[ly] = ord + 1
            return StudioParsedMermaidNode(id: id, label: info.label, shape: info.shape, layer: ly, order: ord)
        }

        return StudioParsedMermaidDiagram(
            kind: kind,
            direction: direction,
            title: title,
            nodes: nodes,
            edges: edges,
            participants: participants,
            rawSource: text
        )
    }
}

// MARK: - 8. Forensic Audio Spectrogram Model

nonisolated struct StudioAcousticForensicReport: Sendable {
    enum AuthenticityVerdict: String, Sendable {
        case trueLossless
        case highBitrate
        case likelyLossyTranscode
        case voiceBand
    }

    let sampleRateHz: Double
    let channelCount: Int
    let durationSeconds: Double
    let peakDBFS: Double
    let rmsDBFS: Double
    let crestFactorDB: Double
    let clippedSamples: Int
    let estimatedCutoffHz: Double
    let spectralCentroidHz: Double
    let verdict: AuthenticityVerdict
    /// Normalized [0, 1] magnitude matrix: `grid[col][row]` where row 0 is low freq, row N-1 is Nyquist.
    let grid: [[Float]]
}

// MARK: - Main Engine Namespace

nonisolated enum StudioNebulaAppleEngines {

    // MARK: Pre-Typing Probers (Vision Animal Detection + Fast Seal Check)

    static func probeAnimalSubject(cgImage: CGImage) -> String? {
        let req = VNRecognizeAnimalsRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([req])
            guard let top = req.results?.first?.labels.first, top.confidence >= 0.65 else { return nil }
            return top.identifier
        } catch {
            return nil
        }
    }

    // MARK: Engine 1A — Native Microsoft Excel (.xlsx) Studio

    struct ExcelOperationResult: Sendable {
        let output: StudioOutputFile
        let sheetCount: Int
        let rowCount: Int
        let summaryText: String
    }

    static func createOrConvertExcelXLSX(
        _ files: [IntentFile],
        targetFormat: String = "xlsx",
        titleHint: String? = nil,
        promptTopic: String? = nil,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> ExcelOperationResult {
        onSubProgress?(0.08)
        let normTarget = targetFormat.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        // If an .xlsx is attached and user wants CSV, JSON, or inspect
        if let existing = files.first(where: { URL(filePath: $0.filename).pathExtension.lowercased() == "xlsx" }) {
            let (inURL, owns) = try materialize(existing, fallbackExtension: "xlsx")
            defer { if owns { try? FileManager.default.removeItem(at: inURL) } }
            guard let wb = StudioParsedXLSXWorkbook.inspect(url: inURL, maxRowsPerSheet: 5000) else {
                throw StudioNebulaEngineError.xlsxParseFailed
            }
            onSubProgress?(0.55)
            let outDir = try studioOutputDirectory()
            let stem = safeStem(from: existing.filename, fallback: "workbook")

            if normTarget == "csv" {
                let first = wb.sheets[0]
                let csv = first.rows.map { row in
                    row.map { csvEscape($0) }.joined(separator: ",")
                }.joined(separator: "\n")
                let name = "\(stem).csv"
                let outURL = uniqueURL(in: outDir, filename: name)
                try csv.write(to: outURL, atomically: true, encoding: .utf8)
                onSubProgress?(1.0)
                return ExcelOperationResult(
                    output: makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
                    sheetCount: wb.sheets.count,
                    rowCount: first.totalRows,
                    summaryText: String(localized: "Exported sheet '\(first.name)' (\(first.totalRows) rows) from Excel workbook to CSV.")
                )
            } else if normTarget == "json" {
                var dict: [String: Any] = [:]
                for s in wb.sheets {
                    if let header = s.rows.first, s.rows.count > 1 {
                        let objects: [[String: String]] = s.rows.dropFirst().map { row in
                            var o: [String: String] = [:]
                            for (i, h) in header.enumerated() {
                                let key = h.isEmpty ? "col_\(i + 1)" : h
                                o[key] = i < row.count ? row[i] : ""
                            }
                            return o
                        }
                        dict[s.name] = objects
                    } else {
                        dict[s.name] = s.rows
                    }
                }
                let jsonData = try JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys])
                let name = "\(stem).json"
                let outURL = uniqueURL(in: outDir, filename: name)
                try jsonData.write(to: outURL, options: .atomic)
                onSubProgress?(1.0)
                return ExcelOperationResult(
                    output: makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
                    sheetCount: wb.sheets.count,
                    rowCount: wb.totalRows,
                    summaryText: String(localized: "Converted \(wb.sheets.count) Excel sheet(s) (\(wb.totalRows) rows) to formatted JSON.")
                )
            } else {
                // Copy/re-surface .xlsx cleanly for Chameleon spreadsheet stage
                let outURL = uniqueURL(in: outDir, filename: "\(stem).xlsx")
                try FileManager.default.copyItem(at: inURL, to: outURL)
                onSubProgress?(1.0)
                return ExcelOperationResult(
                    output: makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
                    sheetCount: wb.sheets.count,
                    rowCount: wb.totalRows,
                    summaryText: String(localized: "Loaded Excel workbook '\(wb.title)' (\(wb.sheets.count) sheets, \(wb.totalRows) rows).")
                )
            }
        }

        // Otherwise build a brand-new styled OOXML .xlsx workbook!
        var sheetsToWrite: [(name: String, rows: [[String]])] = []
        var baseStem = safeStem(from: titleHint ?? files.first?.filename ?? "studio-workbook", fallback: "studio-workbook")

        for file in files {
            let ext = URL(filePath: file.filename).pathExtension.lowercased()
            let (inURL, owns) = try materialize(file, fallbackExtension: ext.isEmpty ? "txt" : ext)
            defer { if owns { try? FileManager.default.removeItem(at: inURL) } }

            if ext == "csv" || ext == "tsv" {
                let delim: Character = ext == "tsv" ? "\t" : ","
                if let text = try? String(contentsOf: inURL, encoding: .utf8) {
                    let rows = parseDelimitedRows(text, delimiter: delim)
                    if !rows.isEmpty {
                        sheetsToWrite.append((sanitizeSheetName(URL(filePath: file.filename).deletingPathExtension().lastPathComponent), rows))
                    }
                }
            } else if ext == "json" {
                if let data = try? Data(contentsOf: inURL),
                   let obj = try? JSONSerialization.jsonObject(with: data) {
                    sheetsToWrite.append(contentsOf: jsonToSheets(obj, defaultName: URL(filePath: file.filename).deletingPathExtension().lastPathComponent))
                }
            } else if ["sqlite", "sqlite3", "db"].contains(ext) {
                sheetsToWrite.append(contentsOf: sqliteToSheets(url: inURL))
            }
        }
        onSubProgress?(0.45)

        // If no direct tabular file (e.g. image receipt/table, PDF, text, or file-free topic), synthesize via OCR + FoundationModels
        if sheetsToWrite.isEmpty {
            let sourceText = await collectReadableText(from: files, maxChars: 6000)
            let context = sourceText.isEmpty ? (promptTopic ?? titleHint ?? "Project Budget Tracker") : sourceText
            if let aiTable = await synthesizeTableWithAI(context: context, topicHint: promptTopic ?? titleHint) {
                sheetsToWrite.append(aiTable)
                if titleHint == nil && files.isEmpty {
                    baseStem = safeStem(from: aiTable.name, fallback: "studio-workbook")
                }
            } else if !sourceText.isEmpty {
                let lines = sourceText.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                var rows: [[String]] = [["Line", "Content"]]
                for (i, line) in lines.prefix(200).enumerated() {
                    rows.append(["\(i + 1)", line])
                }
                sheetsToWrite.append(("Extracted Data", rows))
            }
        }

        guard !sheetsToWrite.isEmpty else {
            throw StudioNebulaEngineError.xlsxBuildFailed
        }
        onSubProgress?(0.78)

        // Deduplicate Excel sheet names (ECMA-376 max 31 chars, unique case-insensitively)
        var usedNames = Set<String>()
        var uniqueSheets: [(name: String, rows: [[String]])] = []
        for (idx, s) in sheetsToWrite.prefix(20).enumerated() {
            var candidate = sanitizeSheetName(s.name.isEmpty ? "Sheet\(idx + 1)" : s.name)
            var suffix = 2
            while usedNames.contains(candidate.lowercased()) {
                let tag = " \(suffix)"
                candidate = String(candidate.prefix(max(1, 31 - tag.count))) + tag
                suffix += 1
            }
            usedNames.insert(candidate.lowercased())
            uniqueSheets.append((candidate, s.rows))
        }

        let xlsxData = buildStyledXLSXData(sheets: uniqueSheets)
        let outDir = try studioOutputDirectory()
        let outURL = uniqueURL(in: outDir, filename: "\(baseStem).xlsx")
        try xlsxData.write(to: outURL, options: .atomic)
        let totalRows = uniqueSheets.reduce(0) { $0 + $1.rows.count }
        onSubProgress?(1.0)
        return ExcelOperationResult(
            output: makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
            sheetCount: uniqueSheets.count,
            rowCount: totalRows,
            summaryText: String(localized: "Built styled Excel workbook '\(outURL.lastPathComponent)' (\(uniqueSheets.count) sheet(s), \(totalRows) rows).")
        )
    }

    private static func buildStyledXLSXData(sheets: [(name: String, rows: [[String]])]) -> Data {
        var sharedStrings: [String] = []
        var sharedIndex: [String: Int] = [:]
        func intern(_ s: String) -> Int {
            if let existing = sharedIndex[s] { return existing }
            let idx = sharedStrings.count
            sharedStrings.append(s)
            sharedIndex[s] = idx
            return idx
        }

        func colLetter(_ zeroIndex: Int) -> String {
            var n = zeroIndex + 1
            var out = ""
            while n > 0 {
                let rem = (n - 1) % 26
                out = String(UnicodeScalar(65 + rem)!) + out
                n = (n - 1) / 26
            }
            return out
        }

        var entries: [(path: String, data: Data, storeUncompressed: Bool)] = []
        var sheetOverrides = ""
        var workbookSheetsXML = ""
        var workbookRelsXML = ""

        for (i, sheet) in sheets.enumerated() {
            let sheetNum = i + 1
            let rid = "rId\(sheetNum)"
            sheetOverrides += "<Override PartName=\"/xl/worksheets/sheet\(sheetNum).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>"
            workbookSheetsXML += "<sheet name=\"\(xmlEscape(sheet.name))\" sheetId=\"\(sheetNum)\" r:id=\"\(rid)\"/>"
            workbookRelsXML += "<Relationship Id=\"\(rid)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet\(sheetNum).xml\"/>"

            let maxCols = max(1, sheet.rows.map(\.count).max() ?? 1)
            var colWidths = Array(repeating: 10.0, count: maxCols)
            for row in sheet.rows.prefix(120) {
                for (c, val) in row.enumerated() where c < maxCols {
                    colWidths[c] = min(44.0, max(colWidths[c], Double(val.count) * 1.18 + 3.0))
                }
            }
            var colsXML = "<cols>"
            for (c, w) in colWidths.enumerated() {
                colsXML += String(format: "<col min=\"%d\" max=\"%d\" width=\"%.1f\" customWidth=\"1\"/>", c + 1, c + 1, w)
            }
            colsXML += "</cols>"

            var sheetDataXML = "<sheetData>"
            for (rIdx, row) in sheet.rows.enumerated() {
                let rNum = rIdx + 1
                let isHeader = rIdx == 0
                let rowHt = isHeader ? " ht=\"24\" customHeight=\"1\"" : ""
                sheetDataXML += "<row r=\"\(rNum)\"\(rowHt)>"
                for (cIdx, rawVal) in row.enumerated() {
                    let ref = "\(colLetter(cIdx))\(rNum)"
                    let trimmed = rawVal.trimmingCharacters(in: .whitespacesAndNewlines)
                    if isHeader {
                        let sIdx = intern(rawVal)
                        sheetDataXML += "<c r=\"\(ref)\" t=\"s\" s=\"1\"><v>\(sIdx)</v></c>"
                    } else if let num = parsePlainNumber(trimmed) {
                        let styleID = (rIdx % 2 == 0) ? 4 : 3
                        sheetDataXML += "<c r=\"\(ref)\" s=\"\(styleID)\"><v>\(num)</v></c>"
                    } else {
                        let styleID = (rIdx % 2 == 0) ? 2 : 0
                        let sIdx = intern(rawVal)
                        sheetDataXML += "<c r=\"\(ref)\" t=\"s\" s=\"\(styleID)\"><v>\(sIdx)</v></c>"
                    }
                }
                sheetDataXML += "</row>"
            }
            sheetDataXML += "</sheetData>"

            let lastRef = "\(colLetter(maxCols - 1))\(max(1, sheet.rows.count))"
            let autoFilter = sheet.rows.count > 1 ? "<autoFilter ref=\"A1:\(lastRef)\"/>" : ""
            let freezePane = sheet.rows.count > 1 ? "<sheetViews><sheetView workbookViewId=\"0\"><pane ySplit=\"1\" topLeftCell=\"A2\" activePane=\"bottomLeft\" state=\"frozen\"/></sheetView></sheetViews>" : "<sheetViews><sheetView workbookViewId=\"0\"/></sheetViews>"

            let wsXML = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
            \(freezePane)
            \(colsXML)
            \(sheetDataXML)
            \(autoFilter)
            </worksheet>
            """
            entries.append(("xl/worksheets/sheet\(sheetNum).xml", Data(wsXML.utf8), false))
        }

        let stylesRelID = "rId\(sheets.count + 1)"
        let stringsRelID = "rId\(sheets.count + 2)"

        let contentTypes = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
        <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
        <Default Extension="xml" ContentType="application/xml"/>
        <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
        <Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>
        <Override PartName="/xl/sharedStrings.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sharedStrings+xml"/>
        \(sheetOverrides)
        </Types>
        """

        let rootRels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
        <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>
        </Relationships>
        """

        let workbookXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
        <sheets>\(workbookSheetsXML)</sheets>
        </workbook>
        """

        let workbookRels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
        \(workbookRelsXML)
        <Relationship Id="\(stylesRelID)" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>
        <Relationship Id="\(stringsRelID)" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/sharedStrings" Target="sharedStrings.xml"/>
        </Relationships>
        """

        // Styles: 0=default, 1=bold header fill #1F4E78 white text, 2=zebra tint #F4F7FB, 3=number normal, 4=number zebra
        let stylesXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
        <fonts count="2">
          <font><sz val="11"/><color rgb="FF1C1C1E"/><name val="Helvetica Neue"/></font>
          <font><b/><sz val="11"/><color rgb="FFFFFFFF"/><name val="Helvetica Neue"/></font>
        </fonts>
        <fills count="4">
          <fill><patternFill patternType="none"/></fill>
          <fill><patternFill patternType="gray125"/></fill>
          <fill><patternFill patternType="solid"><fgColor rgb="FF1F4E78"/></patternFill></fill>
          <fill><patternFill patternType="solid"><fgColor rgb="FFF3F6FA"/></patternFill></fill>
        </fills>
        <borders count="2">
          <border><left/><right/><top/><bottom/><diagonal/></border>
          <border><left/><right/><top/><bottom style="thin"><color rgb="FFD8DEE6"/></bottom><diagonal/></border>
        </borders>
        <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
        <cellXfs count="5">
          <xf numFmtId="0" fontId="0" fillId="0" borderId="1" xfId="0"><alignment vertical="center"/></xf>
          <xf numFmtId="0" fontId="1" fillId="2" borderId="1" xfId="0"><alignment vertical="center"/></xf>
          <xf numFmtId="0" fontId="0" fillId="3" borderId="1" xfId="0"><alignment vertical="center"/></xf>
          <xf numFmtId="0" fontId="0" fillId="0" borderId="1" xfId="0"><alignment horizontal="right" vertical="center"/></xf>
          <xf numFmtId="0" fontId="0" fillId="3" borderId="1" xfId="0"><alignment horizontal="right" vertical="center"/></xf>
        </cellXfs>
        </styleSheet>
        """

        var ssXML = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><sst xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" count=\"\(sharedStrings.count)\" uniqueCount=\"\(sharedStrings.count)\">"
        for s in sharedStrings {
            ssXML += "<si><t xml:space=\"preserve\">\(xmlEscape(s))</t></si>"
        }
        ssXML += "</sst>"

        entries.insert(("[Content_Types].xml", Data(contentTypes.utf8), false), at: 0)
        entries.insert(("_rels/.rels", Data(rootRels.utf8), false), at: 1)
        entries.append(("xl/workbook.xml", Data(workbookXML.utf8), false))
        entries.append(("xl/_rels/workbook.xml.rels", Data(workbookRels.utf8), false))
        entries.append(("xl/styles.xml", Data(stylesXML.utf8), false))
        entries.append(("xl/sharedStrings.xml", Data(ssXML.utf8), false))
        return StudioAuroraZIPHelper.buildZIP(entries: entries)
    }

    private static func sanitizeSheetName(_ raw: String) -> String {
        let cleaned = raw.replacingOccurrences(of: #"[:\\/?*\[\]]"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " '\""))
        return cleaned.isEmpty ? "Sheet1" : String(cleaned.prefix(31))
    }

    private static func parsePlainNumber(_ text: String) -> String? {
        guard !text.isEmpty, text.count <= 18 else { return nil }
        if text.hasPrefix("0") && text.count > 1 && !text.hasPrefix("0.") { return nil } // keep ZIP/ID codes as strings
        let stripped = text.replacingOccurrences(of: ",", with: "")
        guard let d = Double(stripped), d.isFinite else { return nil }
        return stripped
    }

    private static func jsonToSheets(_ obj: Any, defaultName: String) -> [(name: String, rows: [[String]])] {
        func arrayToRows(_ arr: [Any]) -> [[String]] {
            if let dicts = arr as? [[String: Any]], !dicts.isEmpty {
                var keyOrder: [String] = []
                var seen = Set<String>()
                for d in dicts.prefix(100) {
                    for k in d.keys.sorted() where seen.insert(k).inserted {
                        keyOrder.append(k)
                    }
                }
                var rows: [[String]] = [keyOrder]
                for d in dicts.prefix(5000) {
                    rows.append(keyOrder.map { stringifyJSONValue(d[$0]) })
                }
                return rows
            }
            if let matrix = arr as? [[Any]], !matrix.isEmpty {
                return matrix.prefix(5000).map { $0.map { stringifyJSONValue($0) } }
            }
            return [["Value"]] + arr.prefix(5000).map { [stringifyJSONValue($0)] }
        }

        if let arr = obj as? [Any], !arr.isEmpty {
            return [(sanitizeSheetName(defaultName), arrayToRows(arr))]
        }
        if let dict = obj as? [String: Any] {
            var sheets: [(String, [[String]])] = []
            for k in dict.keys.sorted() {
                if let subArr = dict[k] as? [Any], !subArr.isEmpty {
                    sheets.append((sanitizeSheetName(k), arrayToRows(subArr)))
                }
            }
            if !sheets.isEmpty { return sheets }
            let kv = [["Key", "Value"]] + dict.keys.sorted().map { [$0, stringifyJSONValue(dict[$0])] }
            return [(sanitizeSheetName(defaultName), kv)]
        }
        return []
    }

    private static func sqliteToSheets(url: URL) -> [(name: String, rows: [[String]])] {
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            return []
        }
        defer { sqlite3_close(db) }

        var tableNames: [String] = []
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name LIMIT 16;", -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let c = sqlite3_column_text(stmt, 0) {
                    tableNames.append(String(cString: c))
                }
            }
        }
        sqlite3_finalize(stmt)

        var sheets: [(String, [[String]])] = []
        for table in tableNames {
            let escaped = table.replacingOccurrences(of: "\"", with: "\"\"")
            var qStmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT * FROM \"\(escaped)\" LIMIT 2000;", -1, &qStmt, nil) == SQLITE_OK else { continue }
            defer { sqlite3_finalize(qStmt) }
            let colCount = Int(sqlite3_column_count(qStmt))
            guard colCount > 0 else { continue }
            var headers: [String] = []
            for i in 0..<colCount {
                headers.append(sqlite3_column_name(qStmt, Int32(i)).map { String(cString: $0) } ?? "col_\(i + 1)")
            }
            var rows: [[String]] = [headers]
            while sqlite3_step(qStmt) == SQLITE_ROW {
                var r: [String] = []
                for i in 0..<colCount {
                    if let c = sqlite3_column_text(qStmt, Int32(i)) {
                        r.append(String(cString: c))
                    } else if sqlite3_column_type(qStmt, Int32(i)) == SQLITE_BLOB {
                        r.append("[BLOB \(sqlite3_column_bytes(qStmt, Int32(i)))B]")
                    } else {
                        r.append("")
                    }
                }
                rows.append(r)
            }
            sheets.append((sanitizeSheetName(table), rows))
        }
        return sheets
    }

    private static func synthesizeTableWithAI(context: String, topicHint: String?) async -> (name: String, rows: [[String]])? {
        #if canImport(FoundationModels)
        if SystemLanguageModel.default.isAvailable {
            let langName = activeLocalizedLanguageName()
            let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(
                instructions: "Extract or synthesize a clean, practical spreadsheet table in \(langName). Return concise headers and pipe-separated data rows."
            )
            let prompt = "Topic: \(topicHint ?? "Structured Table")\n\nSource content:\n\(String(context.prefix(2800)))"
            if let resp = try? await session.respond(to: prompt, generating: GenerableSpreadsheetTable.self) {
                let g = resp.content
                let headers = g.headers.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                if !headers.isEmpty {
                    var rows: [[String]] = [headers]
                    for line in g.pipeRows {
                        var cols = line.split(separator: "|", omittingEmptySubsequences: false).map {
                            String($0).trimmingCharacters(in: .whitespaces)
                        }
                        if cols.count < headers.count {
                            cols.append(contentsOf: Array(repeating: "", count: headers.count - cols.count))
                        } else if cols.count > headers.count {
                            cols = Array(cols.prefix(headers.count))
                        }
                        if cols.contains(where: { !$0.isEmpty }) {
                            rows.append(cols)
                        }
                    }
                    if rows.count > 1 {
                        return (sanitizeSheetName(g.sheetName), rows)
                    }
                }
            }
        }
        #endif
        return nil
    }

    // MARK: Engine 1B — Native Microsoft Word (.docx) Studio

    struct WordOperationResult: Sendable {
        let output: StudioOutputFile
        let wordCount: Int
        let blockCount: Int
        let summaryText: String
    }

    static func createOrConvertWordDOCX(
        _ files: [IntentFile],
        targetFormat: String = "docx",
        titleHint: String? = nil,
        promptTopic: String? = nil,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> WordOperationResult {
        onSubProgress?(0.08)
        let normTarget = targetFormat.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        if let existing = files.first(where: { URL(filePath: $0.filename).pathExtension.lowercased() == "docx" }) {
            let (inURL, owns) = try materialize(existing, fallbackExtension: "docx")
            defer { if owns { try? FileManager.default.removeItem(at: inURL) } }
            guard let doc = StudioParsedDOCXDocument.inspect(url: inURL) else {
                throw StudioNebulaEngineError.docxParseFailed
            }
            onSubProgress?(0.55)
            let outDir = try studioOutputDirectory()
            let stem = safeStem(from: existing.filename, fallback: "document")

            if normTarget == "md" || normTarget == "markdown" || normTarget == "txt" {
                let ext = normTarget == "txt" ? "txt" : "md"
                let outURL = uniqueURL(in: outDir, filename: "\(stem).\(ext)")
                try doc.plainText.write(to: outURL, atomically: true, encoding: .utf8)
                onSubProgress?(1.0)
                return WordOperationResult(
                    output: makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
                    wordCount: doc.wordCount,
                    blockCount: doc.blocks.count,
                    summaryText: String(localized: "Converted Word document '\(doc.title)' (\(doc.wordCount) words) to .\(ext).")
                )
            } else if normTarget == "pdf" {
                let outURL = uniqueURL(in: outDir, filename: "\(stem).pdf")
                let pdfData = renderBlocksToPDF(title: doc.title, subtitle: nil, blocks: doc.blocks)
                try pdfData.write(to: outURL, options: .atomic)
                onSubProgress?(1.0)
                return WordOperationResult(
                    output: makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
                    wordCount: doc.wordCount,
                    blockCount: doc.blocks.count,
                    summaryText: String(localized: "Rendered Word document '\(doc.title)' (\(doc.wordCount) words) to archival PDF.")
                )
            } else {
                let outURL = uniqueURL(in: outDir, filename: "\(stem).docx")
                try FileManager.default.copyItem(at: inURL, to: outURL)
                onSubProgress?(1.0)
                return WordOperationResult(
                    output: makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
                    wordCount: doc.wordCount,
                    blockCount: doc.blocks.count,
                    summaryText: String(localized: "Loaded Word document '\(doc.title)' (\(doc.wordCount) words, \(doc.paragraphCount) paragraphs).")
                )
            }
        }

        // Build brand-new styled .docx from Markdown/TXT/PDF/Image OCR or file-free AI drafting
        let sourceText = await collectReadableText(from: files, maxChars: 18_000)
        onSubProgress?(0.45)

        var blocks: [StudioParsedDOCXBlock] = []
        var docTitle = titleHint ?? files.first.map { URL(filePath: $0.filename).deletingPathExtension().lastPathComponent } ?? "Studio Document"

        if !sourceText.isEmpty {
            blocks = markdownToDOCXBlocks(sourceText)
            if let firstH = blocks.first(where: { if case .heading1 = $0.kind { return true }; return false }) {
                docTitle = firstH.text
            } else {
                blocks.insert(StudioParsedDOCXBlock(id: -1, kind: .heading1, text: docTitle), at: 0)
            }
        } else if let topic = promptTopic ?? titleHint {
            #if canImport(FoundationModels)
            if SystemLanguageModel.default.isAvailable {
                let langName = activeLocalizedLanguageName()
                let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(
                    instructions: "Draft a crisp, publication-grade structured document in \(langName). Return clear sections as 'HEADING::BODY'."
                )
                if let resp = try? await session.respond(to: topic, generating: GenerableWordDocument.self) {
                    let g = resp.content
                    docTitle = g.title
                    blocks.append(StudioParsedDOCXBlock(id: 0, kind: .heading1, text: g.title))
                    if !g.subtitle.isEmpty {
                        blocks.append(StudioParsedDOCXBlock(id: 1, kind: .heading2, text: g.subtitle))
                    }
                    for sec in g.sections {
                        let parts = sec.components(separatedBy: "::")
                        if parts.count >= 2 {
                            blocks.append(StudioParsedDOCXBlock(id: blocks.count, kind: .heading2, text: parts[0].trimmingCharacters(in: .whitespaces)))
                            let body = parts.dropFirst().joined(separator: "::")
                            for sub in body.components(separatedBy: "|") {
                                let t = sub.trimmingCharacters(in: .whitespacesAndNewlines)
                                if !t.isEmpty {
                                    blocks.append(StudioParsedDOCXBlock(id: blocks.count, kind: body.contains("|") ? .bullet : .paragraph, text: t))
                                }
                            }
                        } else if !sec.trimmingCharacters(in: .whitespaces).isEmpty {
                            blocks.append(StudioParsedDOCXBlock(id: blocks.count, kind: .paragraph, text: sec.trimmingCharacters(in: .whitespaces)))
                        }
                    }
                }
            }
            #endif
            if blocks.isEmpty {
                blocks = [
                    StudioParsedDOCXBlock(id: 0, kind: .heading1, text: topic),
                    StudioParsedDOCXBlock(id: 1, kind: .paragraph, text: topic)
                ]
            }
        }

        guard !blocks.isEmpty else { throw StudioNebulaEngineError.docxBuildFailed }
        onSubProgress?(0.78)

        let docxData = buildStyledDOCXData(blocks: blocks)
        let outDir = try studioOutputDirectory()
        let stem = safeStem(from: docTitle, fallback: "studio-document")
        let outURL = uniqueURL(in: outDir, filename: "\(stem).docx")
        try docxData.write(to: outURL, options: .atomic)
        let wordCount = blocks.reduce(0) { $0 + $1.text.split(whereSeparator: \.isWhitespace).count }
        onSubProgress?(1.0)
        return WordOperationResult(
            output: makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
            wordCount: wordCount,
            blockCount: blocks.count,
            summaryText: String(localized: "Built styled Word document '\(outURL.lastPathComponent)' (\(wordCount) words, \(blocks.count) blocks).")
        )
    }

    private static func markdownToDOCXBlocks(_ md: String) -> [StudioParsedDOCXBlock] {
        var blocks: [StudioParsedDOCXBlock] = []
        let lines = md.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var pendingTable: [[String]] = []

        func flushTable() {
            guard !pendingTable.isEmpty else { return }
            blocks.append(StudioParsedDOCXBlock(id: blocks.count, kind: .table(pendingTable), text: ""))
            pendingTable = []
        }

        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                flushTable()
                continue
            }
            if line.hasPrefix("|") && line.hasSuffix("|") && line.count > 2 {
                let cells = line.dropFirst().dropLast().split(separator: "|", omittingEmptySubsequences: false).map {
                    String($0).trimmingCharacters(in: .whitespaces)
                }
                let isSeparator = cells.allSatisfy { c in
                    !c.isEmpty && c.allSatisfy { $0 == "-" || $0 == ":" || $0 == " " }
                }
                if !isSeparator { pendingTable.append(cells) }
                continue
            }
            flushTable()
            if line.hasPrefix("### ") {
                blocks.append(StudioParsedDOCXBlock(id: blocks.count, kind: .heading3, text: String(line.dropFirst(4))))
            } else if line.hasPrefix("## ") {
                blocks.append(StudioParsedDOCXBlock(id: blocks.count, kind: .heading2, text: String(line.dropFirst(3))))
            } else if line.hasPrefix("# ") {
                blocks.append(StudioParsedDOCXBlock(id: blocks.count, kind: .heading1, text: String(line.dropFirst(2))))
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ") {
                blocks.append(StudioParsedDOCXBlock(id: blocks.count, kind: .bullet, text: String(line.dropFirst(2))))
            } else {
                let cleaned = line.replacingOccurrences(of: "**", with: "")
                blocks.append(StudioParsedDOCXBlock(id: blocks.count, kind: .paragraph, text: cleaned))
            }
        }
        flushTable()
        return blocks
    }

    private static func buildStyledDOCXData(blocks: [StudioParsedDOCXBlock]) -> Data {
        var bodyXML = ""
        for blk in blocks {
            switch blk.kind {
            case .heading1:
                bodyXML += "<w:p><w:pPr><w:pStyle w:val=\"Heading1\"/></w:pPr><w:r><w:t xml:space=\"preserve\">\(xmlEscape(blk.text))</w:t></w:r></w:p>"
            case .heading2:
                bodyXML += "<w:p><w:pPr><w:pStyle w:val=\"Heading2\"/></w:pPr><w:r><w:t xml:space=\"preserve\">\(xmlEscape(blk.text))</w:t></w:r></w:p>"
            case .heading3:
                bodyXML += "<w:p><w:pPr><w:pStyle w:val=\"Heading3\"/></w:pPr><w:r><w:t xml:space=\"preserve\">\(xmlEscape(blk.text))</w:t></w:r></w:p>"
            case .bullet:
                bodyXML += "<w:p><w:pPr><w:pStyle w:val=\"ListParagraph\"/><w:ind w:left=\"420\" w:hanging=\"200\"/></w:pPr><w:r><w:t xml:space=\"preserve\">•  \(xmlEscape(blk.text))</w:t></w:r></w:p>"
            case .paragraph:
                bodyXML += "<w:p><w:pPr><w:spacing w:after=\"140\" w:line=\"276\" w:lineRule=\"auto\"/></w:pPr><w:r><w:t xml:space=\"preserve\">\(xmlEscape(blk.text))</w:t></w:r></w:p>"
            case .table(let rows):
                bodyXML += "<w:tbl><w:tblPr><w:tblW w:w=\"9000\" w:type=\"dxa\"/><w:tblBorders><w:top w:val=\"single\" w:sz=\"4\" w:color=\"CBD5E1\"/><w:bottom w:val=\"single\" w:sz=\"4\" w:color=\"CBD5E1\"/><w:insideH w:val=\"single\" w:sz=\"4\" w:color=\"E2E8F0\"/></w:tblBorders></w:tblPr>"
                for (rIdx, row) in rows.enumerated() {
                    bodyXML += "<w:tr>"
                    for cell in row {
                        let shade = rIdx == 0 ? "<w:shd w:val=\"clear\" w:fill=\"1F4E78\"/>" : (rIdx % 2 == 0 ? "<w:shd w:val=\"clear\" w:fill=\"F4F7FB\"/>" : "")
                        let rPr = rIdx == 0 ? "<w:rPr><w:b/><w:color w:val=\"FFFFFF\"/></w:rPr>" : ""
                        bodyXML += "<w:tc><w:tcPr>\(shade)<w:tcMar><w:top w:w=\"80\" w:type=\"dxa\"/><w:bottom w:w=\"80\" w:type=\"dxa\"/><w:left w:w=\"120\" w:type=\"dxa\"/><w:right w:w=\"120\" w:type=\"dxa\"/></w:tcMar></w:tcPr><w:p><w:r>\(rPr)<w:t xml:space=\"preserve\">\(xmlEscape(cell))</w:t></w:r></w:p></w:tc>"
                    }
                    bodyXML += "</w:tr>"
                }
                bodyXML += "</w:tbl><w:p/>"
            }
        }

        let contentTypes = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
        <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
        <Default Extension="xml" ContentType="application/xml"/>
        <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
        <Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>
        </Types>
        """
        let rootRels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
        <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
        </Relationships>
        """
        let docRels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
        <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>
        </Relationships>
        """
        let stylesXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
        <w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="Helvetica Neue" w:hAnsi="Helvetica Neue"/><w:sz w:val="22"/><w:color w:val="1C1C1E"/></w:rPr></w:rPrDefault></w:docDefaults>
        <w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/><w:pPr><w:spacing w:before="240" w:after="160"/></w:pPr><w:rPr><w:b/><w:sz w:val="40"/><w:color w:val="0F2942"/></w:rPr></w:style>
        <w:style w:type="paragraph" w:styleId="Heading2"><w:name w:val="heading 2"/><w:pPr><w:spacing w:before="220" w:after="100"/></w:pPr><w:rPr><w:b/><w:sz w:val="29"/><w:color w:val="1F4E78"/></w:rPr></w:style>
        <w:style w:type="paragraph" w:styleId="Heading3"><w:name w:val="heading 3"/><w:pPr><w:spacing w:before="160" w:after="80"/></w:pPr><w:rPr><w:b/><w:sz w:val="24"/><w:color w:val="334155"/></w:rPr></w:style>
        <w:style w:type="paragraph" w:styleId="ListParagraph"><w:name w:val="List Paragraph"/><w:pPr><w:spacing w:after="80"/></w:pPr></w:style>
        </w:styles>
        """
        let docXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
        <w:body>
        \(bodyXML)
        <w:sectPr><w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1440" w:right="1300" w:bottom="1440" w:left="1300"/></w:sectPr>
        </w:body>
        </w:document>
        """
        return StudioAuroraZIPHelper.buildZIP(entries: [
            ("[Content_Types].xml", Data(contentTypes.utf8), false),
            ("_rels/.rels", Data(rootRels.utf8), false),
            ("word/_rels/document.xml.rels", Data(docRels.utf8), false),
            ("word/styles.xml", Data(stylesXML.utf8), false),
            ("word/document.xml", Data(docXML.utf8), false)
        ])
    }

    // MARK: Engine 2A — Zero-Knowledge AES-256-GCM File Vault (.myvault)

    struct VaultOperationResult: Sendable {
        let outputs: [StudioOutputFile]
        let generatedPassphrase: String?
        let isEncrypted: Bool
        let summaryText: String
        let detailText: String?
    }

    private static let kdfIterations: Int = 200_000

    private static func deriveAES256Key(passphrase: String, salt: Data, iterations: Int) throws -> SymmetricKey {
        let passData = Data(passphrase.utf8)
        var keyBytes = [UInt8](repeating: 0, count: 32)
        let status = passData.withUnsafeBytes { passRaw in
            salt.withUnsafeBytes { saltRaw in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    passRaw.baseAddress?.assumingMemoryBound(to: Int8.self),
                    passData.count,
                    saltRaw.baseAddress?.assumingMemoryBound(to: UInt8.self),
                    salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                    UInt32(max(10_000, iterations)),
                    &keyBytes,
                    keyBytes.count
                )
            }
        }
        guard status == kCCSuccess else {
            throw StudioNebulaEngineError.vaultEncryptionFailed
        }
        return SymmetricKey(data: Data(keyBytes))
    }

    private static func generateMemorablePassphrase() -> String {
        let words = [
            "amber", "atlas", "aurora", "breeze", "cedar", "cinder", "cobalt", "comet",
            "coral", "crystal", "cypress", "dawn", "delta", "drift", "echo", "ember",
            "falcon", "fjord", "flint", "frost", "glacier", "harbor", "hazel", "horizon",
            "indigo", "iris", "ivory", "jasper", "kelp", "lagoon", "lapis", "laurel",
            "lunar", "maple", "meadow", "meteor", "mist", "nebula", "nova", "obsidian",
            "olive", "onyx", "opal", "orbit", "osprey", "pebble", "phoenix", "pine",
            "prism", "quartz", "raven", "reef", "ridge", "river", "saffron", "sage",
            "sierra", "silver", "solstice", "spark", "spruce", "starlight", "summit", "zephyr"
        ]
        var bytes = [UInt8](repeating: 0, count: 5)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let chosen = (0..<4).map { words[Int(bytes[$0]) % words.count] }
        let digits = String(format: "%02d", Int(bytes[4]) % 100)
        return chosen.joined(separator: "-") + "-" + digits
    }

    static func encryptOrDecryptVault(
        _ files: [IntentFile],
        mode: String = "auto",
        passphrase: String? = nil,
        hint: String? = nil,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VaultOperationResult {
        guard !files.isEmpty else { throw StudioNebulaEngineError.unsupportedInput }
        onSubProgress?(0.10)
        let normMode = mode.lowercased()
        let isSingleVault = files.count == 1 && URL(filePath: files[0].filename).pathExtension.lowercased() == "myvault"

        if normMode == "decrypt" || normMode == "unlock" || (normMode == "auto" && isSingleVault) {
            let (inURL, owns) = try materialize(files[0], fallbackExtension: "myvault")
            defer { if owns { try? FileManager.default.removeItem(at: inURL) } }
            let trimmedPass = passphrase?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if trimmedPass.isEmpty {
                // Surface the vault file inside the interactive Liquid Glass Vault Stage so user can unlock directly in-UI
                guard let manifest = StudioParsedVaultManifest.inspect(url: inURL) else {
                    throw StudioNebulaEngineError.vaultInvalidContainer
                }
                let outDir = try studioOutputDirectory()
                let outURL = uniqueURL(in: outDir, filename: files[0].filename)
                try FileManager.default.copyItem(at: inURL, to: outURL)
                onSubProgress?(1.0)
                return VaultOperationResult(
                    outputs: [makeOutputFile(url: outURL, filename: outURL.lastPathComponent)],
                    generatedPassphrase: nil,
                    isEncrypted: true,
                    summaryText: String(localized: "Vault '\(manifest.originalFilename)' ready — enter your passphrase below to decrypt."),
                    detailText: nil
                )
            }
            onSubProgress?(0.35)
            let unlocked = try unlockVaultInPlace(vaultURL: inURL, passphrase: trimmedPass)
            onSubProgress?(1.0)
            return VaultOperationResult(
                outputs: unlocked,
                generatedPassphrase: nil,
                isEncrypted: false,
                summaryText: String(localized: "Verified AES-256-GCM tag and unlocked \(unlocked.count) file(s)."),
                detailText: nil
            )
        }

        // Encrypt single or multiple files
        let supplied = passphrase?.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectivePass = (supplied?.isEmpty == false) ? supplied! : generateMemorablePassphrase()
        let autoGenerated = (supplied?.isEmpty != false) ? effectivePass : nil

        let payloadData: Data
        let originalFilename: String
        let isMulti = files.count > 1

        if isMulti {
            var zipEntries: [(path: String, data: Data, storeUncompressed: Bool)] = []
            for f in files {
                let (u, owns) = try materialize(f, fallbackExtension: "bin")
                defer { if owns { try? FileManager.default.removeItem(at: u) } }
                let d = try Data(contentsOf: u)
                zipEntries.append((f.filename, d, false))
            }
            payloadData = StudioAuroraZIPHelper.buildZIP(entries: zipEntries)
            originalFilename = "vault-bundle-\(files.count)-files.zip"
        } else {
            let (u, owns) = try materialize(files[0], fallbackExtension: "bin")
            defer { if owns { try? FileManager.default.removeItem(at: u) } }
            payloadData = try Data(contentsOf: u)
            originalFilename = files[0].filename
        }
        onSubProgress?(0.35)

        var saltBytes = [UInt8](repeating: 0, count: 16)
        guard SecRandomCopyBytes(kSecRandomDefault, saltBytes.count, &saltBytes) == errSecSuccess else {
            throw StudioNebulaEngineError.vaultEncryptionFailed
        }
        let salt = Data(saltBytes)
        let nonce = AES.GCM.Nonce()
        let key = try deriveAES256Key(passphrase: effectivePass, salt: salt, iterations: kdfIterations)
        onSubProgress?(0.65)

        let shaPrefix = SHA256.hash(data: payloadData).map { String(format: "%02x", $0) }.joined().prefix(16)
        let manifest = StudioParsedVaultManifest(
            version: 1,
            originalFilename: originalFilename,
            originalByteCount: Int64(payloadData.count),
            isMultiFileArchive: isMulti,
            fileCount: files.count,
            cipherSuite: "AES-256-GCM",
            kdfAlgorithm: "PBKDF2-HMAC-SHA256",
            kdfIterations: kdfIterations,
            createdISO8601: ISO8601DateFormatter().string(from: .now),
            plaintextSHA256Prefix: String(shaPrefix),
            hint: hint?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? hint : nil,
            saltBase64: salt.base64EncodedString(),
            nonceBase64: Data(nonce).base64EncodedString()
        )
        let headerData = try JSONEncoder().encode(manifest)
        let sealed = try AES.GCM.seal(payloadData, using: key, nonce: nonce, authenticating: headerData)

        var container = Data()
        container.append(contentsOf: StudioParsedVaultManifest.magicBytes)
        var headerLenLE = UInt32(headerData.count).littleEndian
        withUnsafeBytes(of: &headerLenLE) { container.append(contentsOf: $0) }
        container.append(headerData)
        container.append(sealed.ciphertext)
        container.append(sealed.tag)

        let outDir = try studioOutputDirectory()
        let outName = isMulti ? "studio-vault-\(files.count)-files.myvault" : "\(originalFilename).myvault"
        let outURL = uniqueURL(in: outDir, filename: outName)
        try container.write(to: outURL, options: .atomic)
        onSubProgress?(1.0)

        let detail: String? = autoGenerated.map {
            String(localized: "Generated Passphrase (save securely — zero-knowledge, cannot be recovered):\n`\($0)`\n\nCipher: AES-256-GCM · KDF: PBKDF2-HMAC-SHA256 (200,000 rounds) · SHA-256: \(shaPrefix)…")
        }
        return VaultOperationResult(
            outputs: [makeOutputFile(url: outURL, filename: outURL.lastPathComponent)],
            generatedPassphrase: autoGenerated,
            isEncrypted: true,
            summaryText: String(localized: "Sealed \(files.count) file(s) inside AES-256-GCM encrypted vault '\(outURL.lastPathComponent)'."),
            detailText: detail
        )
    }

    static func unlockVaultInPlace(vaultURL: URL, passphrase: String) throws -> [StudioOutputFile] {
        let trimmed = passphrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw StudioNebulaEngineError.vaultPassphraseRequired }
        let raw = try Data(contentsOf: vaultURL)
        guard raw.count > 12 + 16, Array(raw[0..<8]) == StudioParsedVaultManifest.magicBytes else {
            throw StudioNebulaEngineError.vaultInvalidContainer
        }
        let headerLen = Int(UInt32(raw[8]) | (UInt32(raw[9]) << 8) | (UInt32(raw[10]) << 16) | (UInt32(raw[11]) << 24))
        let headerEnd = 12 + headerLen
        guard headerLen >= 16, headerEnd + 16 <= raw.count else {
            throw StudioNebulaEngineError.vaultInvalidContainer
        }
        let headerData = raw[12..<headerEnd]
        let manifest = try JSONDecoder().decode(StudioParsedVaultManifest.self, from: headerData)
        guard let salt = Data(base64Encoded: manifest.saltBase64),
              let nonceData = Data(base64Encoded: manifest.nonceBase64),
              let nonce = try? AES.GCM.Nonce(data: nonceData) else {
            throw StudioNebulaEngineError.vaultInvalidContainer
        }
        let ciphertext = raw[headerEnd..<(raw.count - 16)]
        let tag = raw[(raw.count - 16)..<raw.count]
        let key = try deriveAES256Key(passphrase: trimmed, salt: salt, iterations: manifest.kdfIterations)
        let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tag)
        let plaintext: Data
        do {
            plaintext = try AES.GCM.open(box, using: key, authenticating: headerData)
        } catch {
            throw StudioNebulaEngineError.vaultWrongPassphraseOrTampered
        }

        let outDir = try studioOutputDirectory()
        if manifest.isMultiFileArchive {
            let entries = StudioZIPCentralDirectoryParser.parseEntries(from: plaintext, maxEntries: 120)
            var outFiles: [StudioOutputFile] = []
            for e in entries where !e.name.hasSuffix("/") {
                if let d = StudioAuroraZIPHelper.extractEntry(e, from: plaintext, maxOutputBytes: 64 * 1024 * 1024) {
                    let base = URL(filePath: e.name).lastPathComponent
                    let dest = uniqueURL(in: outDir, filename: base.isEmpty ? "file.bin" : base)
                    try d.write(to: dest, options: .atomic)
                    outFiles.append(makeOutputFile(url: dest, filename: dest.lastPathComponent))
                }
            }
            if !outFiles.isEmpty { return outFiles }
        }
        let safeName = URL(filePath: manifest.originalFilename).lastPathComponent
        let dest = uniqueURL(in: outDir, filename: safeName.isEmpty ? "unlocked.bin" : safeName)
        try plaintext.write(to: dest, options: .atomic)
        return [makeOutputFile(url: dest, filename: dest.lastPathComponent)]
    }

    // MARK: Engine 2B — Invisible PNG Provenance Watermark Seal (3× Majority-Voted LSB)

    struct ImageSealResult: Sendable {
        let output: StudioOutputFile?
        let seal: StudioParsedInvisibleSeal
        let summaryText: String
    }

    static func applyOrInspectInvisibleImageSeal(
        _ file: IntentFile,
        mode: String = "auto",
        message: String? = nil,
        author: String? = nil,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) throws -> ImageSealResult {
        onSubProgress?(0.12)
        let (inURL, owns) = try materialize(file, fallbackExtension: "png")
        defer { if owns { try? FileManager.default.removeItem(at: inURL) } }
        let normMode = mode.lowercased()

        if normMode == "inspect" || normMode == "verify" || normMode == "read" || (normMode == "auto" && (message?.isEmpty ?? true)) {
            if let existing = StudioParsedInvisibleSeal.inspect(url: inURL) {
                onSubProgress?(1.0)
                let badge = existing.verified ? "SHA-256 Verified" : "Integrity Mismatch"
                return ImageSealResult(
                    output: nil,
                    seal: existing,
                    summaryText: String(localized: "Invisible seal found (\(badge)) — Author: \(existing.author) · Message: \"\(existing.message)\" · Timestamp: \(existing.timestampISO8601)")
                )
            } else if normMode == "inspect" || normMode == "verify" || normMode == "read" {
                throw StudioNebulaEngineError.imageSealNotFound
            }
        }

        guard let cg = loadOrientedCGImage(from: inURL, maxDimension: 4096) else {
            throw StudioNebulaEngineError.imageSealEncodeFailed
        }
        let cleanAuthor = (author?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "MyConverter Studio"
        let cleanMsg = (message?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "© \(Calendar.current.component(.year, from: .now)) Verified Original"
        let ts = ISO8601DateFormatter().string(from: .now)
        let body = "\(cleanAuthor)\u{1F}\(ts)\u{1F}\(cleanMsg)"
        let hashHex = String(SHA256.hash(data: Data(body.utf8)).map { String(format: "%02x", $0) }.joined().prefix(16))
        let payload = Data("\(body)\u{1F}\(hashHex)".utf8)
        guard payload.count <= 1200 else { throw StudioNebulaEngineError.imageSealEncodeFailed }

        var packet = Data(StudioParsedInvisibleSeal.magic.utf8)
        packet.append(UInt8((payload.count >> 8) & 0xFF))
        packet.append(UInt8(payload.count & 0xFF))
        packet.append(payload)

        let neededPixels = packet.count * 8 * 3
        let w = cg.width
        let h = cg.height
        guard w * h >= neededPixels else { throw StudioNebulaEngineError.imageSealEncodeFailed }
        onSubProgress?(0.45)

        let bytesPerRow = w * 4
        var rgba = [UInt8](repeating: 0, count: h * bytesPerRow)
        guard let ctx = CGContext(
            data: &rgba, width: w, height: h, bitsPerComponent: 8, bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw StudioNebulaEngineError.imageSealEncodeFailed }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))

        var logicalBit = 0
        for byte in packet {
            for shift in (0..<8).reversed() {
                let bit = (byte >> shift) & 1
                let basePx = logicalBit * 3
                for copy in 0..<3 {
                    let bIdx = (basePx + copy) * 4 + 2
                    rgba[bIdx] = (rgba[bIdx] & 0xFE) | bit
                }
                logicalBit += 1
            }
        }
        guard let sealedCG = ctx.makeImage() else { throw StudioNebulaEngineError.imageSealEncodeFailed }
        let outDir = try studioOutputDirectory()
        let stem = safeStem(from: file.filename, fallback: "sealed-image")
        let outURL = uniqueURL(in: outDir, filename: "\(stem)-sealed.png")
        let pngData = encodePNG(sealedCG)
        try pngData.write(to: outURL, options: .atomic)
        onSubProgress?(1.0)

        let seal = StudioParsedInvisibleSeal(message: cleanMsg, author: cleanAuthor, timestampISO8601: ts, sha256Prefix: hashHex, verified: true)
        return ImageSealResult(
            output: makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
            seal: seal,
            summaryText: String(localized: "Embedded invisible SHA-256 provenance seal into '\(outURL.lastPathComponent)' (visually lossless PNG).")
        )
    }

    // MARK: Engine 3 — X.509 SSL/TLS Certificate Lab

    struct CertificateOperationResult: Sendable {
        let output: StudioOutputFile
        let cert: StudioParsedX509Certificate
        let summaryText: String
        let detailMarkdown: String
    }

    static func inspectOrConvertCertificate(
        _ file: IntentFile,
        targetFormat: String = "inspect",
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) throws -> CertificateOperationResult {
        onSubProgress?(0.15)
        let (inURL, owns) = try materialize(file, fallbackExtension: "pem")
        defer { if owns { try? FileManager.default.removeItem(at: inURL) } }
        guard let cert = StudioParsedX509Certificate.inspect(url: inURL) else {
            throw StudioNebulaEngineError.certificateParseFailed
        }
        onSubProgress?(0.65)
        let outDir = try studioOutputDirectory()
        let stem = safeStem(from: file.filename, fallback: cert.commonName)
        let norm = targetFormat.lowercased()

        let outURL: URL
        if norm == "der" || norm == "cer" {
            let ext = norm == "cer" ? "cer" : "der"
            outURL = uniqueURL(in: outDir, filename: "\(stem).\(ext)")
            try cert.derData.write(to: outURL, options: .atomic)
        } else {
            outURL = uniqueURL(in: outDir, filename: "\(stem).pem")
            try StudioParsedX509Certificate.encodePEM(fromDER: cert.derData).write(to: outURL, atomically: true, encoding: .utf8)
        }
        onSubProgress?(1.0)

        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .short
        let expiryNote: String
        if let d = cert.daysRemaining {
            if d < 0 { expiryNote = "Expired \(-d) day(s) ago" }
            else { expiryNote = "Valid · \(d) day(s) remaining" }
        } else {
            expiryNote = "Validity date parsed"
        }

        let md = """
        **\(cert.commonName)** (\(expiryNote))
        - Subject: `\(cert.subjectDN)`
        - Issuer: `\(cert.issuerDN)`
        - Key: `\(cert.keyAlgorithm) \(cert.keyBitSize > 0 ? "\(cert.keyBitSize)-bit" : "")` · Signature: `\(cert.signatureAlgorithm)`
        - Not Before: \(cert.notBefore.map { df.string(from: $0) } ?? "—")
        - Not After: \(cert.notAfter.map { df.string(from: $0) } ?? "—")
        - SANs: \(cert.sanEntries.isEmpty ? "None" : cert.sanEntries.prefix(12).joined(separator: ", "))
        - SHA-256: `\(cert.sha256Fingerprint)`
        """
        let summary = (norm == "der" || norm == "cer" || norm == "pem")
            ? String(localized: "Converted X.509 certificate '\(cert.commonName)' to .\(outURL.pathExtension.uppercased()) (\(expiryNote)).")
            : String(localized: "Audited X.509 certificate '\(cert.commonName)' · \(cert.keyAlgorithm) \(cert.keyBitSize)-bit · \(expiryNote).")
        return CertificateOperationResult(
            output: makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
            cert: cert,
            summaryText: summary,
            detailMarkdown: md
        )
    }

    // MARK: Engine 4 — Jupyter Notebook (.ipynb) Lab & CSV EDA Builder

    struct NotebookOperationResult: Sendable {
        let output: StudioOutputFile
        let cellCount: Int
        let plotCount: Int
        let summaryText: String
    }

    static func processOrCreateJupyterNotebook(
        _ files: [IntentFile],
        targetFormat: String = "ipynb",
        promptTopic: String? = nil,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> NotebookOperationResult {
        onSubProgress?(0.10)
        let norm = targetFormat.lowercased()

        if let nbFile = files.first(where: { URL(filePath: $0.filename).pathExtension.lowercased() == "ipynb" }) {
            let (inURL, owns) = try materialize(nbFile, fallbackExtension: "ipynb")
            defer { if owns { try? FileManager.default.removeItem(at: inURL) } }
            guard let nb = StudioParsedNotebook.inspect(url: inURL, includeImages: norm == "pdf") else {
                throw StudioNebulaEngineError.notebookParseFailed
            }
            onSubProgress?(0.55)
            let outDir = try studioOutputDirectory()
            let stem = safeStem(from: nbFile.filename, fallback: "notebook")

            if norm == "py" || norm == "script" {
                let ext = nb.language.lowercased().contains("swift") ? "swift" : "py"
                let comment = ext == "swift" ? "//" : "#"
                let script = nb.cells.map { cell -> String in
                    if cell.cellType == "markdown" {
                        return cell.source.components(separatedBy: .newlines).map { "\(comment) \($0)" }.joined(separator: "\n")
                    }
                    let tag = cell.executionCount.map { "In [\($0)]" } ?? "Cell \(cell.id + 1)"
                    return "\(comment) %% \(tag)\n\(cell.source)"
                }.joined(separator: "\n\n")
                let outURL = uniqueURL(in: outDir, filename: "\(stem).\(ext)")
                try script.write(to: outURL, atomically: true, encoding: .utf8)
                onSubProgress?(1.0)
                return NotebookOperationResult(
                    output: makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
                    cellCount: nb.cells.count,
                    plotCount: nb.plotCount,
                    summaryText: String(localized: "Extracted \(nb.codeCellCount) code cell(s) from '\(nb.title)' into clean .\(ext) script.")
                )
            } else if norm == "md" || norm == "markdown" {
                let md = nb.cells.map { cell -> String in
                    if cell.cellType == "markdown" { return cell.source }
                    var block = "```\(nb.language)\n\(cell.source)\n```"
                    if !cell.textOutputs.isEmpty {
                        block += "\n\n> Output:\n```text\n\(cell.textOutputs.joined(separator: "\n"))\n```"
                    }
                    return block
                }.joined(separator: "\n\n")
                let outURL = uniqueURL(in: outDir, filename: "\(stem).md")
                try md.write(to: outURL, atomically: true, encoding: .utf8)
                onSubProgress?(1.0)
                return NotebookOperationResult(
                    output: makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
                    cellCount: nb.cells.count,
                    plotCount: nb.plotCount,
                    summaryText: String(localized: "Exported Jupyter notebook '\(nb.title)' (\(nb.cells.count) cells) to Markdown.")
                )
            } else if norm == "pdf" {
                let blocks: [StudioParsedDOCXBlock] = nb.cells.enumerated().flatMap { idx, c -> [StudioParsedDOCXBlock] in
                    if c.cellType == "markdown" {
                        return markdownToDOCXBlocks(c.source)
                    }
                    var list = [StudioParsedDOCXBlock(id: idx * 2, kind: .heading3, text: "In [\(c.executionCount.map(String.init) ?? " ")] (\(nb.language))")]
                    list.append(StudioParsedDOCXBlock(id: idx * 2 + 1, kind: .paragraph, text: c.source))
                    if !c.textOutputs.isEmpty {
                        list.append(StudioParsedDOCXBlock(id: idx * 2 + 2, kind: .bullet, text: c.textOutputs.joined(separator: " | ")))
                    }
                    return list
                }
                let outURL = uniqueURL(in: outDir, filename: "\(stem).pdf")
                try renderBlocksToPDF(title: nb.title, subtitle: "\(nb.kernelName) · \(nb.cells.count) cells · \(nb.plotCount) plots", blocks: blocks).write(to: outURL, options: .atomic)
                onSubProgress?(1.0)
                return NotebookOperationResult(
                    output: makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
                    cellCount: nb.cells.count,
                    plotCount: nb.plotCount,
                    summaryText: String(localized: "Published Jupyter notebook '\(nb.title)' (\(nb.cells.count) cells) to PDF.")
                )
            } else {
                let outURL = uniqueURL(in: outDir, filename: "\(stem).ipynb")
                try FileManager.default.copyItem(at: inURL, to: outURL)
                onSubProgress?(1.0)
                return NotebookOperationResult(
                    output: makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
                    cellCount: nb.cells.count,
                    plotCount: nb.plotCount,
                    summaryText: String(localized: "Opened Jupyter notebook '\(nb.title)' (\(nb.codeCellCount) code, \(nb.markdownCellCount) markdown, \(nb.plotCount) plots).")
                )
            }
        }

        // Generate a tailored Python EDA starter .ipynb from an attached CSV/JSON or topic
        var datasetName = "dataset.csv"
        var columns: [String] = []
        var numericCols: [String] = []
        var rowCount = 0
        if let csvFile = files.first(where: {
            let e = URL(filePath: $0.filename).pathExtension.lowercased()
            return e == "csv" || e == "tsv"
        }) {
            datasetName = csvFile.filename
            let (u, owns) = try materialize(csvFile, fallbackExtension: "csv")
            defer { if owns { try? FileManager.default.removeItem(at: u) } }
            if let text = try? String(contentsOf: u, encoding: .utf8) {
                let delim: Character = URL(filePath: csvFile.filename).pathExtension.lowercased() == "tsv" ? "\t" : ","
                let rows = parseDelimitedRows(text, delimiter: delim)
                rowCount = max(0, rows.count - 1)
                columns = rows.first ?? []
                if rows.count > 1 {
                    let sample = rows[1]
                    for (i, col) in columns.enumerated() where i < sample.count {
                        if parsePlainNumber(sample[i].trimmingCharacters(in: .whitespaces)) != nil {
                            numericCols.append(col)
                        }
                    }
                }
            }
        }
        onSubProgress?(0.55)

        let title = promptTopic?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? promptTopic!
            : "Exploratory Data Analysis — \(datasetName)"
        let colSummary = columns.isEmpty ? "No attached columns — template ready." : "Detected **\(columns.count)** columns across **\(rowCount)** rows: `\(columns.prefix(12).joined(separator: "`, `"))`."
        let primaryPlotCol = numericCols.first ?? columns.first ?? "value"

        func mkCell(type: String, lines: [String]) -> [String: Any] {
            var d: [String: Any] = [
                "cell_type": type,
                "metadata": [:],
                "source": lines.enumerated().map { $0.offset == lines.count - 1 ? $0.element : $0.element + "\n" }
            ]
            if type == "code" {
                d["execution_count"] = NSNull()
                d["outputs"] = []
            }
            return d
        }

        let nbDict: [String: Any] = [
            "nbformat": 4,
            "nbformat_minor": 5,
            "metadata": [
                "kernelspec": ["display_name": "Python 3", "language": "python", "name": "python3"],
                "language_info": ["name": "python", "version": "3.12"]
            ],
            "cells": [
                mkCell(type: "markdown", lines: ["# \(title)", "", colSummary]),
                mkCell(type: "code", lines: [
                    "import pandas as pd",
                    "import matplotlib.pyplot as plt",
                    "",
                    "df = pd.read_csv(\"\(datasetName)\")",
                    "print(f\"Shape: {df.shape}\")",
                    "df.head(10)"
                ]),
                mkCell(type: "markdown", lines: ["## Summary Statistics & Missing Values"]),
                mkCell(type: "code", lines: [
                    "missing = df.isna().sum()",
                    "display(missing[missing > 0] if missing.any() else \"No missing values found.\")",
                    "df.describe(include=\"all\").T"
                ]),
                mkCell(type: "markdown", lines: ["## Distribution & Correlation Visuals"]),
                mkCell(type: "code", lines: [
                    "fig, ax = plt.subplots(figsize=(9, 4.5))",
                    "col = \"\(primaryPlotCol)\"",
                    "if col in df.columns and pd.api.types.is_numeric_dtype(df[col]):",
                    "    df[col].dropna().plot(kind=\"hist\", bins=24, ax=ax, title=f\"Distribution of {col}\")",
                    "elif col in df.columns:",
                    "    df[col].value_counts().head(12).plot(kind=\"bar\", ax=ax, title=f\"Top {col}\")",
                    "plt.tight_layout()",
                    "plt.show()"
                ])
            ]
        ]

        let data = try JSONSerialization.data(withJSONObject: nbDict, options: [.prettyPrinted, .sortedKeys])
        let outDir = try studioOutputDirectory()
        let stem = safeStem(from: files.first?.filename ?? title, fallback: "eda-notebook")
        let outURL = uniqueURL(in: outDir, filename: "\(stem)-eda.ipynb")
        try data.write(to: outURL, options: .atomic)
        onSubProgress?(1.0)
        return NotebookOperationResult(
            output: makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
            cellCount: 6,
            plotCount: 0,
            summaryText: String(localized: "Generated Python 3 EDA Jupyter notebook '\(outURL.lastPathComponent)' tailored to \(datasetName).")
        )
    }

    // MARK: Engine 5 — RFC 5322 Email (.eml) Inspector, Attachment Extractor & Archiver

    struct EmailOperationResult: Sendable {
        let outputs: [StudioOutputFile]
        let email: StudioParsedEmail
        let summaryText: String
        let textOutput: String?
    }

    static func processEmailEML(
        _ file: IntentFile,
        mode: String = "inspect",
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> EmailOperationResult {
        onSubProgress?(0.12)
        let (inURL, owns) = try materialize(file, fallbackExtension: "eml")
        defer { if owns { try? FileManager.default.removeItem(at: inURL) } }
        let norm = mode.lowercased()
        let needData = norm.contains("extract") || norm.contains("attach")
        guard let email = StudioParsedEmail.inspect(url: inURL, includeAttachmentData: needData) else {
            throw StudioNebulaEngineError.emailParseFailed
        }
        onSubProgress?(0.55)
        let outDir = try studioOutputDirectory()
        let stem = safeStem(from: email.subject, fallback: "email")

        if needData {
            guard !email.attachments.isEmpty else { throw StudioNebulaEngineError.emailNoAttachments }
            var extracted: [StudioOutputFile] = []
            for att in email.attachments {
                let safeName = URL(filePath: att.filename).lastPathComponent
                let dest = uniqueURL(in: outDir, filename: safeName.isEmpty ? "attachment.bin" : safeName)
                try att.data.write(to: dest, options: .atomic)
                extracted.append(makeOutputFile(url: dest, filename: dest.lastPathComponent))
            }
            onSubProgress?(1.0)
            return EmailOperationResult(
                outputs: extracted,
                email: email,
                summaryText: String(localized: "Extracted \(extracted.count) attachment(s) from '\(email.subject)'."),
                textOutput: nil
            )
        } else if norm == "pdf" || norm.contains("archive") {
            let authLine = [
                email.spfStatus.map { "SPF: \($0)" },
                email.dkimStatus.map { "DKIM: \($0)" },
                email.dmarcStatus.map { "DMARC: \($0)" }
            ].compactMap { $0 }.joined(separator: " · ")
            var blocks: [StudioParsedDOCXBlock] = [
                StudioParsedDOCXBlock(id: 0, kind: .heading1, text: email.subject),
                StudioParsedDOCXBlock(id: 1, kind: .bullet, text: "From: \(email.fromName) <\(email.fromAddress)>"),
                StudioParsedDOCXBlock(id: 2, kind: .bullet, text: "To: \(email.toList.joined(separator: ", "))"),
                StudioParsedDOCXBlock(id: 3, kind: .bullet, text: "Date: \(email.dateText)")
            ]
            if !authLine.isEmpty {
                blocks.append(StudioParsedDOCXBlock(id: 4, kind: .bullet, text: "Auth: \(authLine)"))
            }
            if !email.attachments.isEmpty {
                let attNames = email.attachments.map { "\($0.filename) (\(ByteCountFormatter.string(fromByteCount: Int64($0.byteCount), countStyle: .file)))" }.joined(separator: ", ")
                blocks.append(StudioParsedDOCXBlock(id: 5, kind: .bullet, text: "Attachments: \(attNames)"))
            }
            for para in email.plainBody.components(separatedBy: "\n\n") {
                let t = para.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty {
                    blocks.append(StudioParsedDOCXBlock(id: blocks.count, kind: .paragraph, text: t))
                }
            }
            let outURL = uniqueURL(in: outDir, filename: "\(stem).pdf")
            try renderBlocksToPDF(title: email.subject, subtitle: "\(email.fromName) · \(email.dateText)", blocks: blocks).write(to: outURL, options: .atomic)
            onSubProgress?(1.0)
            return EmailOperationResult(
                outputs: [makeOutputFile(url: outURL, filename: outURL.lastPathComponent)],
                email: email,
                summaryText: String(localized: "Archived email '\(email.subject)' as a clean PDF document."),
                textOutput: nil
            )
        } else {
            var aiText: String?
            if norm.contains("reply") || norm.contains("summar") {
                #if canImport(FoundationModels)
                if SystemLanguageModel.default.isAvailable {
                    let langName = activeLocalizedLanguageName()
                    let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(
                        instructions: "Summarize this email concisely, list action items, and draft a helpful reply in \(langName)."
                    )
                    let prompt = "Subject: \(email.subject)\nFrom: \(email.fromName) <\(email.fromAddress)>\n\n\(String(email.plainBody.prefix(3000)))"
                    if let resp = try? await session.respond(to: prompt, generating: GenerableEmailBrief.self) {
                        let g = resp.content
                        let items = g.actionItems.map { "- \($0)" }.joined(separator: "\n")
                        aiText = "### Summary\n\(g.summary)\n\n" + (items.isEmpty ? "" : "### Action Items\n\(items)\n\n") + "### Reply Draft\n\(g.replyDraft)"
                    }
                }
                #endif
            }
            let outURL = uniqueURL(in: outDir, filename: "\(stem).eml")
            try FileManager.default.copyItem(at: inURL, to: outURL)
            onSubProgress?(1.0)
            return EmailOperationResult(
                outputs: [makeOutputFile(url: outURL, filename: outURL.lastPathComponent)],
                email: email,
                summaryText: String(localized: "Parsed email '\(email.subject)' from \(email.fromName) (\(email.attachments.count) attachment(s))."),
                textOutput: aiText
            )
        }
    }

    // MARK: Engine 6 — Accelerate vDSP Forensic Audio Spectrogram & Lossless Authenticity Lab

    struct SpectrogramOperationResult: Sendable {
        let output: StudioOutputFile
        let report: StudioAcousticForensicReport
        let summaryText: String
    }

    static func computeCompactSpectrogramGrid(
        url: URL,
        columns: Int = 128,
        rows: Int = 40,
        logScale: Bool = true
    ) async -> StudioAcousticForensicReport? {
        await Task.detached(priority: .utility) {
            try? await runFFTSpectrogram(url: url, columns: columns, rows: rows, logScale: logScale)
        }.value
    }

    static func analyzeAudioSpectrogram(
        _ file: IntentFile,
        colorMap: String = "magma",
        scale: String = "log",
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> SpectrogramOperationResult {
        onSubProgress?(0.10)
        let (inURL, owns) = try materialize(file, fallbackExtension: "m4a")
        defer { if owns { try? FileManager.default.removeItem(at: inURL) } }

        let logScale = !scale.lowercased().contains("lin")
        let report = try await runFFTSpectrogram(url: inURL, columns: 640, rows: 256, logScale: logScale)
        onSubProgress?(0.68)

        let cg = renderSpectrogramImage(
            report: report,
            title: file.filename,
            colorMap: colorMap.lowercased(),
            logScale: logScale
        )
        guard let cg else { throw StudioNebulaEngineError.spectrogramAnalysisFailed }

        let outDir = try studioOutputDirectory()
        let stem = safeStem(from: file.filename, fallback: "audio")
        let outURL = uniqueURL(in: outDir, filename: "\(stem)-spectrogram.png")
        try encodePNG(cg).write(to: outURL, options: .atomic)
        onSubProgress?(1.0)

        let cutoffKHz = String(format: "%.1f kHz", report.estimatedCutoffHz / 1000.0)
        let peakStr = String(format: "%.1f dBFS", report.peakDBFS)
        let crestStr = String(format: "%.1f dB", report.crestFactorDB)
        let verdictLabel: String = switch report.verdict {
        case .trueLossless: String(localized: "Full-band / True Lossless")
        case .highBitrate: String(localized: "High-Bitrate Master")
        case .likelyLossyTranscode: String(localized: "Lossy Brickwall Cutoff")
        case .voiceBand: String(localized: "Voice-Band Recording")
        }
        return SpectrogramOperationResult(
            output: makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
            report: report,
            summaryText: String(localized: "Forensic spectrogram rendered · \(verdictLabel) (cutoff ~\(cutoffKHz), peak \(peakStr), crest \(crestStr), \(report.clippedSamples) clipped).")
        )
    }

    private static func runFFTSpectrogram(
        url: URL,
        columns: Int,
        rows: Int,
        logScale: Bool
    ) async throws -> StudioAcousticForensicReport {
        let asset = AVURLAsset(url: url)
        let audioTrack = try? await asset.loadTracks(withMediaType: .audio).first

        // Fallback directly via AVAudioFile when AVAssetTrack loads cleanly or is native audio
        let pcmSamples: [Float]
        let sampleRate: Double
        let channels: Int
        let duration: Double

        if let af = try? AVAudioFile(forReading: url) {
            let fmt = af.processingFormat
            sampleRate = fmt.sampleRate
            channels = Int(fmt.channelCount)
            let totalFrames = AVAudioFrameCount(af.length)
            duration = sampleRate > 0 ? Double(totalFrames) / sampleRate : 0
            // Analyze up to 90 seconds evenly or full short file (cap 4M frames to keep RAM snappy)
            let maxRead = min(totalFrames, AVAudioFrameCount(max(4096, min(4_000_000, Int(sampleRate * 90)))))
            guard let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: maxRead) else {
                throw StudioNebulaEngineError.spectrogramAnalysisFailed
            }
            try af.read(into: buf, frameCount: maxRead)
            let count = Int(buf.frameLength)
            guard count >= 1024, let chData = buf.floatChannelData else {
                throw StudioNebulaEngineError.spectrogramAnalysisFailed
            }
            if channels >= 2 {
                var mono = [Float](repeating: 0, count: count)
                vDSP_vadd(chData[0], 1, chData[1], 1, &mono, 1, vDSP_Length(count))
                var half: Float = 0.5
                vDSP_vsmul(mono, 1, &half, &mono, 1, vDSP_Length(count))
                pcmSamples = mono
            } else {
                pcmSamples = Array(UnsafeBufferPointer(start: chData[0], count: count))
            }
        } else if let track = audioTrack,
                  let reader = try? AVAssetReader(asset: asset) {
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
                AVNumberOfChannelsKey: 1,
                AVSampleRateKey: 44_100
            ]
            let out = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
            reader.add(out)
            reader.startReading()
            var mono: [Float] = []
            mono.reserveCapacity(44_100 * 30)
            let cap = 44_100 * 60
            while let sampleBuf = out.copyNextSampleBuffer(), mono.count < cap {
                if let block = CMSampleBufferGetDataBuffer(sampleBuf) {
                    var len = 0
                    var ptr: UnsafeMutablePointer<Int8>?
                    if CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &len, dataPointerOut: &ptr) == kCMBlockBufferNoErr,
                       let ptr {
                        let fCount = min(len / MemoryLayout<Float>.size, cap - mono.count)
                        ptr.withMemoryRebound(to: Float.self, capacity: fCount) { fPtr in
                            mono.append(contentsOf: UnsafeBufferPointer(start: fPtr, count: fCount))
                        }
                    }
                }
            }
            guard mono.count >= 1024 else { throw StudioNebulaEngineError.spectrogramAnalysisFailed }
            pcmSamples = mono
            sampleRate = 44_100
            channels = 1
            duration = Double(mono.count) / sampleRate
        } else {
            throw StudioNebulaEngineError.spectrogramAnalysisFailed
        }

        // Peak, RMS, clipping via Accelerate vDSP
        var maxMag: Float = 0
        vDSP_maxmgv(pcmSamples, 1, &maxMag, vDSP_Length(pcmSamples.count))
        var rmsVal: Float = 0
        vDSP_rmsqv(pcmSamples, 1, &rmsVal, vDSP_Length(pcmSamples.count))
        let clipped = pcmSamples.reduce(0) { $0 + (abs($1) >= 0.999 ? 1 : 0) }
        let peakDB = 20.0 * log10(max(Double(maxMag), 1e-6))
        let rmsDB = 20.0 * log10(max(Double(rmsVal), 1e-6))
        let crestDB = max(0, peakDB - rmsDB)

        // FFT setup (N = 2048)
        let log2n: vDSP_Length = 11
        let fftN = 1 << log2n
        let halfN = fftN / 2
        guard let fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else {
            throw StudioNebulaEngineError.spectrogramAnalysisFailed
        }
        defer { vDSP_destroy_fftsetup(fftSetup) }

        var window = [Float](repeating: 0, count: fftN)
        vDSP_hann_window(&window, vDSP_Length(fftN), Int32(vDSP_HANN_NORM))

        var windowed = [Float](repeating: 0, count: fftN)
        var realBuf = [Float](repeating: 0, count: halfN)
        var imagBuf = [Float](repeating: 0, count: halfN)
        var mags = [Float](repeating: 0, count: halfN)
        var avgSpectrum = [Double](repeating: 0, count: halfN)

        let safeCols = max(16, columns)
        let safeRows = max(12, rows)
        let nyquist = sampleRate * 0.5
        let minFreq = 32.0
        var grid = Array(repeating: [Float](repeating: 0, count: safeRows), count: safeCols)
        let maxStart = max(0, pcmSamples.count - fftN)

        // Precompute bin index mapping for each spectrogram row
        let rowBins: [Int] = (0..<safeRows).map { r in
            let t = Double(r) / Double(max(1, safeRows - 1))
            let freq = logScale
                ? minFreq * pow(max(nyquist, minFreq * 2) / minFreq, t)
                : t * nyquist
            let bin = Int((freq / max(1, nyquist)) * Double(halfN - 1))
            return max(1, min(halfN - 1, bin))
        }

        let normScale = Float(1.0 / Double(fftN))
        for col in 0..<safeCols {
            let start = safeCols > 1 ? Int((Double(col) / Double(safeCols - 1)) * Double(maxStart)) : 0
            pcmSamples.withUnsafeBufferPointer { src in
                guard let base = src.baseAddress else { return }
                vDSP_vmul(base.advanced(by: start), 1, window, 1, &windowed, 1, vDSP_Length(fftN))
            }
            realBuf.withUnsafeMutableBufferPointer { rPtr in
                imagBuf.withUnsafeMutableBufferPointer { iPtr in
                    var split = DSPSplitComplex(realp: rPtr.baseAddress!, imagp: iPtr.baseAddress!)
                    windowed.withUnsafeBytes { wRaw in
                        let cPtr = wRaw.bindMemory(to: DSPComplex.self).baseAddress!
                        vDSP_ctoz(cPtr, 2, &split, 1, vDSP_Length(halfN))
                    }
                    vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                    vDSP_zvabs(&split, 1, &mags, 1, vDSP_Length(halfN))
                }
            }
            for b in 0..<halfN {
                avgSpectrum[b] += Double(mags[b] * normScale)
            }
            for r in 0..<safeRows {
                let b0 = rowBins[r]
                let b1 = r + 1 < safeRows ? max(b0, rowBins[r + 1]) : b0
                var localMax: Float = 0
                for b in b0...b1 {
                    let m = mags[b] * normScale
                    if m > localMax { localMax = m }
                }
                let db = 20.0 * log10(max(localMax, 1e-6))
                // Map [-92 dB, -8 dB] -> [0, 1]
                grid[col][r] = max(0, min(1, Float((db + 92.0) / 84.0)))
            }
        }

        let invCols = 1.0 / Double(safeCols)
        var weightedFreq = 0.0
        var totalMag = 0.0
        var peakAvg = 1e-9
        for b in 1..<halfN {
            avgSpectrum[b] *= invCols
            let f = (Double(b) / Double(halfN)) * nyquist
            weightedFreq += f * avgSpectrum[b]
            totalMag += avgSpectrum[b]
            if avgSpectrum[b] > peakAvg { peakAvg = avgSpectrum[b] }
        }
        let centroidHz = totalMag > 0 ? weightedFreq / totalMag : 0

        // Estimate upper frequency cutoff where smoothed energy stays above -64 dB relative to peak
        let threshold = peakAvg * pow(10.0, -64.0 / 20.0)
        var cutoffBin = halfN - 1
        var streak = 0
        for b in stride(from: halfN - 1, through: 8, by: -1) {
            if avgSpectrum[b] >= threshold {
                streak += 1
                if streak >= 4 {
                    cutoffBin = b + 3
                    break
                }
            } else {
                streak = 0
            }
        }
        let cutoffHz = min(nyquist, (Double(cutoffBin) / Double(halfN)) * nyquist)

        let verdict: StudioAcousticForensicReport.AuthenticityVerdict = {
            if cutoffHz < 9_500 { return .voiceBand }
            if sampleRate >= 44_100 && cutoffHz >= 19_800 { return .trueLossless }
            if cutoffHz >= 17_200 { return .highBitrate }
            return .likelyLossyTranscode
        }()

        return StudioAcousticForensicReport(
            sampleRateHz: sampleRate,
            channelCount: channels,
            durationSeconds: duration,
            peakDBFS: peakDB,
            rmsDBFS: rmsDB,
            crestFactorDB: crestDB,
            clippedSamples: clipped,
            estimatedCutoffHz: cutoffHz,
            spectralCentroidHz: centroidHz,
            verdict: verdict,
            grid: grid
        )
    }

    static func colorMapRGB(_ value: Float, palette: String) -> (UInt8, UInt8, UInt8) {
        let t = max(0, min(1, Double(value)))
        let stops: [(Double, Double, Double)]
        switch palette {
        case "aurora":
            stops = [(0.03, 0.05, 0.12), (0.07, 0.24, 0.42), (0.08, 0.64, 0.66), (0.45, 0.90, 0.64), (0.96, 0.99, 0.95)]
        case "viridis":
            stops = [(0.26, 0.01, 0.33), (0.23, 0.32, 0.55), (0.13, 0.57, 0.55), (0.37, 0.79, 0.38), (0.99, 0.91, 0.15)]
        case "ice":
            stops = [(0.03, 0.05, 0.11), (0.10, 0.22, 0.48), (0.18, 0.56, 0.88), (0.58, 0.86, 0.99), (1.00, 1.00, 1.00)]
        default: // magma
            stops = [(0.02, 0.02, 0.06), (0.28, 0.06, 0.44), (0.72, 0.21, 0.47), (0.97, 0.55, 0.30), (0.99, 0.96, 0.72)]
        }
        let scaled = t * Double(stops.count - 1)
        let i = min(stops.count - 2, Int(floor(scaled)))
        let f = scaled - Double(i)
        let a = stops[i], b = stops[i + 1]
        let r = UInt8(max(0, min(255, ((a.0 + (b.0 - a.0) * f) * 255.0).rounded())))
        let g = UInt8(max(0, min(255, ((a.1 + (b.1 - a.1) * f) * 255.0).rounded())))
        let bl = UInt8(max(0, min(255, ((a.2 + (b.2 - a.2) * f) * 255.0).rounded())))
        return (r, g, bl)
    }

    private static func renderSpectrogramImage(
        report: StudioAcousticForensicReport,
        title: String,
        colorMap: String,
        logScale: Bool
    ) -> CGImage? {
        let width = 1600
        let height = 820
        let padL = 96
        let padR = 44
        let padT = 84
        let padB = 96
        let plotW = width - padL - padR
        let plotH = height - padT - padB

        guard let ctx = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        // Deep obsidian studio backdrop
        ctx.setFillColor(red: 0.05, green: 0.06, blue: 0.09, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        // Build raw spectrogram bitmap
        let cols = report.grid.count
        let rows = report.grid.first?.count ?? 0
        if cols > 0 && rows > 0 {
            var pix = [UInt8](repeating: 255, count: cols * rows * 4)
            for c in 0..<cols {
                for r in 0..<rows {
                    let (cr, cg, cb) = colorMapRGB(report.grid[c][r], palette: colorMap)
                    let flippedY = (rows - 1 - r)
                    let idx = (flippedY * cols + c) * 4
                    pix[idx] = cr
                    pix[idx + 1] = cg
                    pix[idx + 2] = cb
                    pix[idx + 3] = 255
                }
            }
            if let provider = CGDataProvider(data: Data(pix) as CFData),
               let specCG = CGImage(
                width: cols, height: rows, bitsPerComponent: 8, bitsPerPixel: 32,
                bytesPerRow: cols * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
               ) {
                let plotRect = CGRect(x: padL, y: padB, width: plotW, height: plotH)
                ctx.saveGState()
                ctx.addPath(CGPath(roundedRect: plotRect, cornerWidth: 14, cornerHeight: 14, transform: nil))
                ctx.clip()
                ctx.interpolationQuality = .high
                ctx.draw(specCG, in: plotRect)
                ctx.restoreGState()

                // Subtle specular border around spectrogram
                ctx.setStrokeColor(red: 1, green: 1, blue: 1, alpha: 0.22)
                ctx.setLineWidth(1.5)
                ctx.addPath(CGPath(roundedRect: plotRect, cornerWidth: 14, cornerHeight: 14, transform: nil))
                ctx.strokePath()
            }
        }

        // Draw crisp CoreText labels & rulers
        func drawText(_ s: String, x: CGFloat, y: CGFloat, size: CGFloat, bold: Bool = false, alpha: CGFloat = 0.92) {
            let font = CTFontCreateWithName((bold ? "HelveticaNeue-Bold" : "HelveticaNeue-Medium") as CFString, size, nil)
            let color = CGColor(red: 1, green: 1, blue: 1, alpha: alpha)
            let attr = NSAttributedString(string: s, attributes: [
                kCTFontAttributeName as NSAttributedString.Key: font,
                kCTForegroundColorAttributeName as NSAttributedString.Key: color
            ])
            let line = CTLineCreateWithAttributedString(attr)
            ctx.textPosition = CGPoint(x: x, y: y)
            CTLineDraw(line, ctx)
        }

        let nyquist = report.sampleRateHz * 0.5
        let freqTicks: [Double] = logScale ? [60, 150, 400, 1000, 2500, 6000, 12000, 20000] : [2000, 5000, 10000, 15000, 20000]
        for f in freqTicks where f <= nyquist {
            let t = logScale
                ? log(f / 32.0) / log(max(nyquist, 64.0) / 32.0)
                : f / max(1, nyquist)
            let y = CGFloat(padB) + CGFloat(t) * CGFloat(plotH)
            ctx.setStrokeColor(red: 1, green: 1, blue: 1, alpha: 0.14)
            ctx.setLineWidth(1)
            ctx.move(to: CGPoint(x: CGFloat(padL), y: y))
            ctx.addLine(to: CGPoint(x: CGFloat(padL + plotW), y: y))
            ctx.strokePath()
            let lbl = f >= 1000 ? String(format: "%.0fk", f / 1000) : String(format: "%.0f", f)
            drawText(lbl, x: 26, y: y - 6, size: 15, alpha: 0.65)
        }

        // Cutoff dashed guide line
        let cutT = logScale
            ? log(max(32.0, report.estimatedCutoffHz) / 32.0) / log(max(nyquist, 64.0) / 32.0)
            : report.estimatedCutoffHz / max(1, nyquist)
        let cutY = CGFloat(padB) + CGFloat(max(0, min(1, cutT))) * CGFloat(plotH)
        ctx.saveGState()
        ctx.setStrokeColor(red: 0.25, green: 0.94, blue: 0.80, alpha: 0.72)
        ctx.setLineWidth(1.5)
        ctx.setLineDash(phase: 0, lengths: [8, 6])
        ctx.move(to: CGPoint(x: CGFloat(padL), y: cutY))
        ctx.addLine(to: CGPoint(x: CGFloat(padL + plotW), y: cutY))
        ctx.strokePath()
        ctx.restoreGState()

        // Time axis ticks
        for step in 0...6 {
            let frac = Double(step) / 6.0
            let sec = frac * report.durationSeconds
            let x = CGFloat(padL) + CGFloat(frac) * CGFloat(plotW)
            let mm = Int(sec) / 60
            let ss = Int(sec) % 60
            drawText(String(format: "%d:%02d", mm, ss), x: max(CGFloat(padL), x - 18), y: CGFloat(padB) - 28, size: 14, alpha: 0.65)
        }

        drawText("ACOUSTIC SPECTROGRAM · \(title)", x: CGFloat(padL), y: CGFloat(height - 46), size: 22, bold: true, alpha: 0.95)
        let verdictTag: String = switch report.verdict {
        case .trueLossless: "TRUE LOSSLESS BAND"
        case .highBitrate: "HIGH BITRATE"
        case .likelyLossyTranscode: "LOSSY CUTOFF DETECTED"
        case .voiceBand: "VOICE BAND"
        }
        let footer = String(
            format: "%@  ·  %.1f kHz Sample Rate  ·  Cutoff ~%.1f kHz  ·  Peak %.1f dBFS  ·  Crest %.1f dB  ·  Centroid %.0f Hz  ·  Clipped %d",
            verdictTag, report.sampleRateHz / 1000.0, report.estimatedCutoffHz / 1000.0,
            report.peakDBFS, report.crestFactorDB, report.spectralCentroidHz, report.clippedSamples
        )
        drawText(footer, x: CGFloat(padL), y: 26, size: 15, alpha: 0.78)
        return ctx.makeImage()
    }

    // MARK: Engine 7A — Comic / Manga Archive (.cbz) Studio

    struct ComicOperationResult: Sendable {
        let output: StudioOutputFile
        let pageCount: Int
        let isMangaRTL: Bool
        let summaryText: String
    }

    static func createOrInspectComicCBZ(
        _ files: [IntentFile],
        titleHint: String? = nil,
        isMangaRTL: Bool = false,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> ComicOperationResult {
        onSubProgress?(0.10)
        if let existing = files.first(where: { URL(filePath: $0.filename).pathExtension.lowercased() == "cbz" }) {
            let (inURL, owns) = try materialize(existing, fallbackExtension: "cbz")
            defer { if owns { try? FileManager.default.removeItem(at: inURL) } }
            guard let comic = StudioParsedComicBook.inspect(url: inURL) else {
                throw StudioNebulaEngineError.comicParseFailed
            }
            let outDir = try studioOutputDirectory()
            let outURL = uniqueURL(in: outDir, filename: existing.filename)
            try FileManager.default.copyItem(at: inURL, to: outURL)
            onSubProgress?(1.0)
            return ComicOperationResult(
                output: makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
                pageCount: comic.pageCount,
                isMangaRTL: comic.isMangaRTL,
                summaryText: String(localized: "Opened comic book '\(comic.title)' (\(comic.pageCount) pages).")
            )
        }

        var zipEntries: [(path: String, data: Data, storeUncompressed: Bool)] = []
        var pageNum = 1
        let sortedFiles = files.sorted { $0.filename.localizedStandardCompare($1.filename) == .orderedAscending }

        for (fIdx, f) in sortedFiles.enumerated() {
            let ext = URL(filePath: f.filename).pathExtension.lowercased()
            let (u, owns) = try materialize(f, fallbackExtension: ext.isEmpty ? "png" : ext)
            defer { if owns { try? FileManager.default.removeItem(at: u) } }

            if ext == "pdf", let pdf = PDFDocument(url: u) {
                let cap = min(pdf.pageCount, 80)
                for p in 0..<cap {
                    guard let page = pdf.page(at: p),
                          let cg = renderPDFPage(page, maxSide: 1800),
                          let jpg = encodeJPEG(cg, quality: 0.86) else { continue }
                    zipEntries.append((String(format: "page_%03d.jpg", pageNum), jpg, true))
                    pageNum += 1
                }
            } else if ["jpg", "jpeg", "png", "webp"].contains(ext) {
                if let d = try? Data(contentsOf: u), !d.isEmpty {
                    zipEntries.append((String(format: "page_%03d.\(ext)", pageNum), d, true))
                    pageNum += 1
                }
            } else if let cg = loadOrientedCGImage(from: u, maxDimension: 2200),
                      let jpg = encodeJPEG(cg, quality: 0.88) {
                zipEntries.append((String(format: "page_%03d.jpg", pageNum), jpg, true))
                pageNum += 1
            }
            onSubProgress?(0.15 + 0.65 * (Double(fIdx + 1) / Double(max(1, sortedFiles.count))))
        }

        let totalPages = pageNum - 1
        guard totalPages >= 1 else { throw StudioNebulaEngineError.comicBuildFailed }

        let title = titleHint?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? titleHint!
            : safeStem(from: sortedFiles.first?.filename ?? "Studio-Comic", fallback: "Studio-Comic")
        let comicInfoXML = """
        <?xml version="1.0" encoding="utf-8"?>
        <ComicInfo xmlns:xsd="http://www.w3.org/2001/XMLSchema" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
          <Title>\(xmlEscape(title))</Title>
          <PageCount>\(totalPages)</PageCount>
          <Manga>\(isMangaRTL ? "YesAndRightToLeft" : "No")</Manga>
          <Notes>Created offline with MyConverter Studio</Notes>
        </ComicInfo>
        """
        zipEntries.insert(("ComicInfo.xml", Data(comicInfoXML.utf8), false), at: 0)

        let cbzData = StudioAuroraZIPHelper.buildZIP(entries: zipEntries)
        let outDir = try studioOutputDirectory()
        let outURL = uniqueURL(in: outDir, filename: "\(safeStem(from: title, fallback: "comic")).cbz")
        try cbzData.write(to: outURL, options: .atomic)
        onSubProgress?(1.0)
        return ComicOperationResult(
            output: makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
            pageCount: totalPages,
            isMangaRTL: isMangaRTL,
            summaryText: String(localized: "Published \(isMangaRTL ? "RTL Manga" : "Comic") archive '\(outURL.lastPathComponent)' (\(totalPages) pages).")
        )
    }

    // MARK: Engine 7B — Offline Mermaid Diagram (.mmd) Studio

    struct MermaidOperationResult: Sendable {
        let output: StudioOutputFile
        let diagram: StudioParsedMermaidDiagram
        let summaryText: String
    }

    static func createOrInspectMermaidDiagram(
        _ files: [IntentFile],
        diagramType: String = "flowchart",
        promptTopic: String? = nil,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> MermaidOperationResult {
        onSubProgress?(0.10)
        if let existing = files.first(where: {
            let e = URL(filePath: $0.filename).pathExtension.lowercased()
            return e == "mmd" || e == "mermaid"
        }) {
            let (u, owns) = try materialize(existing, fallbackExtension: "mmd")
            defer { if owns { try? FileManager.default.removeItem(at: u) } }
            guard let parsed = StudioParsedMermaidDiagram.parse(url: u) else {
                throw StudioNebulaEngineError.mermaidGenerationFailed
            }
            let outDir = try studioOutputDirectory()
            let outURL = uniqueURL(in: outDir, filename: existing.filename)
            try FileManager.default.copyItem(at: u, to: outURL)
            onSubProgress?(1.0)
            return MermaidOperationResult(
                output: makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
                diagram: parsed,
                summaryText: String(localized: "Rendered Mermaid diagram (\(parsed.nodes.count) nodes, \(parsed.edges.count) links).")
            )
        }

        let sourceText = await collectReadableText(from: files, maxChars: 5000)
        let topic = promptTopic?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let headerHint: String = {
            let t = diagramType.lowercased()
            if t.contains("seq") { return "sequenceDiagram" }
            if t.contains("state") { return "stateDiagram-v2" }
            if t.contains("lr") || t.contains("horiz") { return "flowchart LR" }
            return "flowchart TD"
        }()
        onSubProgress?(0.35)

        var code = ""
        var title = files.first.map { URL(filePath: $0.filename).deletingPathExtension().lastPathComponent } ?? "studio-diagram"

        #if canImport(FoundationModels)
        if SystemLanguageModel.default.isAvailable {
            let langName = activeLocalizedLanguageName()
            let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(
                instructions: "Create a clean, well-structured Mermaid diagram starting with '\(headerHint)'. Use human-readable labels in \(langName), ASCII node IDs (A, B, C...), and no markdown fences."
            )
            let userPrompt = "Goal: \(topic.isEmpty ? "Visualize architecture/workflow" : topic)\n\nSource:\n\(String(sourceText.prefix(2800)))"
            if let resp = try? await session.respond(to: userPrompt, generating: GenerableMermaidDiagram.self) {
                let raw = resp.content.mermaidCode
                    .replacingOccurrences(of: "```mermaid", with: "")
                    .replacingOccurrences(of: "```", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !raw.isEmpty {
                    code = raw
                    if !resp.content.title.isEmpty { title = resp.content.title }
                }
            }
        }
        #endif

        // Deterministic offline fallback from source text headings / code functions / lines
        if code.isEmpty {
            let lines = (sourceText.isEmpty ? topic : sourceText)
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " #*-•\t")) }
                .filter { $0.count >= 2 }
            let picked = Array(lines.prefix(8))
            if picked.count >= 2 {
                var built = [headerHint]
                if headerHint == "sequenceDiagram" {
                    for i in 0..<(picked.count - 1) {
                        built.append("Step\(i + 1)->>Step\(i + 2): \(String(picked[i].prefix(32)))")
                    }
                } else {
                    for (i, label) in picked.enumerated() {
                        let safe = String(label.prefix(34)).replacingOccurrences(of: "\"", with: "'")
                        built.append("N\(i + 1)[\"\(safe)\"]")
                        if i > 0 { built.append("N\(i) --> N\(i + 1)") }
                    }
                }
                code = built.joined(separator: "\n")
            } else {
                let label = topic.isEmpty ? "Studio Workflow" : String(topic.prefix(32)).replacingOccurrences(of: "\"", with: "'")
                code = """
                flowchart TD
                    A(["Input: \(label)"]) --> B["Analyze & Probe"]
                    B --> C{"Decision"}
                    C -->|Transform| D["Process On-Device"]
                    C -->|Summarize| E["Apple Intelligence"]
                    D --> F(["Export Result"])
                    E --> F
                """
            }
        }

        let parsed = StudioParsedMermaidDiagram.parse(text: code, fallbackTitle: title)
        let outDir = try studioOutputDirectory()
        let outURL = uniqueURL(in: outDir, filename: "\(safeStem(from: title, fallback: "diagram")).mmd")
        try code.write(to: outURL, atomically: true, encoding: .utf8)
        onSubProgress?(1.0)
        return MermaidOperationResult(
            output: makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
            diagram: parsed,
            summaryText: String(localized: "Generated offline Mermaid diagram '\(outURL.lastPathComponent)' (\(parsed.nodes.count) nodes, \(parsed.edges.count) links).")
        )
    }

    // MARK: Engine 7C — Pure-Swift YAML ↔ TOML ↔ JSON Config Transcoder

    struct ConfigTranscodeResult: Sendable {
        let output: StudioOutputFile
        let sourceFormat: String
        let targetFormat: String
        let summaryText: String
    }

    static func convertStructuredConfig(
        _ file: IntentFile,
        targetFormat: String,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) throws -> ConfigTranscodeResult {
        onSubProgress?(0.15)
        let srcExt = URL(filePath: file.filename).pathExtension.lowercased()
        let (u, owns) = try materialize(file, fallbackExtension: srcExt.isEmpty ? "yaml" : srcExt)
        defer { if owns { try? FileManager.default.removeItem(at: u) } }
        let raw = try String(contentsOf: u, encoding: .utf8)

        let parsed: Any
        let srcLabel: String
        if srcExt == "json" || raw.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{") || raw.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("[") {
            guard let data = raw.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) else {
                throw StudioNebulaEngineError.configParseFailed
            }
            parsed = obj
            srcLabel = "JSON"
        } else if srcExt == "toml" {
            parsed = parseSimpleTOML(raw)
            srcLabel = "TOML"
        } else {
            parsed = parseSimpleYAML(raw)
            srcLabel = "YAML"
        }
        onSubProgress?(0.60)

        let normTarget = targetFormat.lowercased()
        let outExt: String
        let outText: String
        if normTarget == "yaml" || normTarget == "yml" {
            outExt = "yaml"
            outText = serializeYAML(parsed, indent: 0)
        } else if normTarget == "toml" {
            outExt = "toml"
            outText = serializeTOML(parsed)
        } else {
            outExt = "json"
            let data = try JSONSerialization.data(withJSONObject: parsed, options: [.prettyPrinted, .sortedKeys])
            outText = String(data: data, encoding: .utf8) ?? "{}"
        }

        let outDir = try studioOutputDirectory()
        let stem = safeStem(from: file.filename, fallback: "config")
        let outURL = uniqueURL(in: outDir, filename: "\(stem).\(outExt)")
        try outText.write(to: outURL, atomically: true, encoding: .utf8)
        onSubProgress?(1.0)
        return ConfigTranscodeResult(
            output: makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
            sourceFormat: srcLabel,
            targetFormat: outExt.uppercased(),
            summaryText: String(localized: "Converted \(srcLabel) configuration to \(outExt.uppercased()) ('\(outURL.lastPathComponent)').")
        )
    }

    private static func parseScalar(_ raw: String) -> Any {
        let t = raw.trimmingCharacters(in: .whitespaces)
        if t.isEmpty || t == "null" || t == "~" { return NSNull() }
        if (t.hasPrefix("\"") && t.hasSuffix("\"") && t.count >= 2) || (t.hasPrefix("'") && t.hasSuffix("'") && t.count >= 2) {
            return String(t.dropFirst().dropLast())
                .replacingOccurrences(of: "\\n", with: "\n")
                .replacingOccurrences(of: "\\\"", with: "\"")
        }
        if t.lowercased() == "true" { return true }
        if t.lowercased() == "false" { return false }
        if let i = Int(t) { return i }
        if let d = Double(t), d.isFinite { return d }
        if t.hasPrefix("[") && t.hasSuffix("]") {
            let inner = String(t.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
            if inner.isEmpty { return [Any]() }
            return splitTopLevelComma(inner).map { parseScalar($0) }
        }
        return t
    }

    private static func splitTopLevelComma(_ s: String) -> [String] {
        var out: [String] = []
        var cur = ""
        var inQuotes: Character?
        var depth = 0
        for ch in s {
            if let q = inQuotes {
                cur.append(ch)
                if ch == q { inQuotes = nil }
            } else if ch == "\"" || ch == "'" {
                inQuotes = ch
                cur.append(ch)
            } else if ch == "[" || ch == "{" {
                depth += 1; cur.append(ch)
            } else if ch == "]" || ch == "}" {
                depth = max(0, depth - 1); cur.append(ch)
            } else if ch == "," && depth == 0 {
                out.append(cur.trimmingCharacters(in: .whitespaces))
                cur = ""
            } else {
                cur.append(ch)
            }
        }
        let rem = cur.trimmingCharacters(in: .whitespaces)
        if !rem.isEmpty { out.append(rem) }
        return out
    }

    private static func stripInlineComment(_ line: String) -> String {
        var inQ: Character?
        var prev: Character = " "
        for (i, ch) in line.enumerated() {
            if let q = inQ {
                if ch == q && prev != "\\" { inQ = nil }
            } else if ch == "\"" || ch == "'" {
                inQ = ch
            } else if ch == "#" && (i == 0 || prev.isWhitespace) {
                return String(line.prefix(i)).trimmingCharacters(in: .whitespaces)
            }
            prev = ch
        }
        return line
    }

    private static func parseSimpleTOML(_ text: String) -> [String: Any] {
        var root: [String: Any] = [:]
        var currentPath: [String] = []
        func setNested(_ dict: inout [String: Any], path: [String], key: String, value: Any) {
            if path.isEmpty { dict[key] = value; return }
            let head = path[0]
            var sub = (dict[head] as? [String: Any]) ?? [:]
            setNested(&sub, path: Array(path.dropFirst()), key: key, value: value)
            dict[head] = sub
        }

        for rawLine in text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let line = stripInlineComment(rawLine).trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("[[") && line.hasSuffix("]]") {
                let name = String(line.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces)
                currentPath = name.split(separator: ".").map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: " \"'")) }
            } else if line.hasPrefix("[") && line.hasSuffix("]") {
                let name = String(line.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
                currentPath = name.split(separator: ".").map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: " \"'")) }
            } else if let eq = line.firstIndex(of: "=") {
                let key = line[..<eq].trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                let valStr = String(line[line.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
                setNested(&root, path: currentPath, key: key, value: parseScalar(valStr))
            }
        }
        return root
    }

    private static func parseSimpleYAML(_ text: String) -> Any {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .compactMap { raw -> (indent: Int, content: String)? in
                let stripped = stripInlineComment(raw)
                let trimmed = stripped.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty || trimmed == "---" || trimmed == "..." { return nil }
                let indent = raw.prefix(while: { $0 == " " }).count
                return (indent, trimmed)
            }
        guard !lines.isEmpty else { return [String: Any]() }
        var idx = 0
        func parseBlock(minIndent: Int) -> Any {
            if idx < lines.count && lines[idx].content.hasPrefix("- ") {
                var arr: [Any] = []
                let listIndent = lines[idx].indent
                while idx < lines.count && lines[idx].indent == listIndent && lines[idx].content.hasPrefix("- ") {
                    let rest = String(lines[idx].content.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                    idx += 1
                    if rest.contains(": ") || rest.hasSuffix(":") {
                        var itemDict: [String: Any] = [:]
                        if let colon = rest.firstIndex(of: ":") {
                            let k = rest[..<colon].trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                            let v = rest[rest.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                            itemDict[k] = v.isEmpty && idx < lines.count && lines[idx].indent > listIndent
                                ? parseBlock(minIndent: lines[idx].indent)
                                : parseScalar(v)
                        }
                        if idx < lines.count && lines[idx].indent > listIndent,
                           let extra = parseBlock(minIndent: lines[idx].indent) as? [String: Any] {
                            for (ek, ev) in extra { itemDict[ek] = ev }
                        }
                        arr.append(itemDict)
                    } else {
                        arr.append(parseScalar(rest))
                    }
                }
                return arr
            }
            var dict: [String: Any] = [:]
            while idx < lines.count && lines[idx].indent >= minIndent {
                let line = lines[idx]
                if line.content.hasPrefix("- ") { break }
                guard let colon = line.content.firstIndex(of: ":") else { idx += 1; continue }
                let k = line.content[..<colon].trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                let v = line.content[line.content.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                idx += 1
                if v.isEmpty && idx < lines.count && lines[idx].indent > line.indent {
                    dict[k] = parseBlock(minIndent: lines[idx].indent)
                } else {
                    dict[k] = parseScalar(v)
                }
            }
            return dict
        }
        return parseBlock(minIndent: lines[0].indent)
    }

    private static func serializeYAML(_ value: Any, indent: Int) -> String {
        let pad = String(repeating: "  ", count: indent)
        if let dict = value as? [String: Any] {
            if dict.isEmpty { return "{}" }
            return dict.keys.sorted().map { k -> String in
                let v = dict[k]!
                if let subDict = v as? [String: Any], !subDict.isEmpty {
                    return "\(pad)\(k):\n\(serializeYAML(subDict, indent: indent + 1))"
                } else if let subArr = v as? [Any], !subArr.isEmpty {
                    return "\(pad)\(k):\n\(serializeYAML(subArr, indent: indent + 1))"
                }
                return "\(pad)\(k): \(formatYAMLScalar(v))"
            }.joined(separator: "\n")
        }
        if let arr = value as? [Any] {
            if arr.isEmpty { return "[]" }
            return arr.map { elem -> String in
                if let subDict = elem as? [String: Any], !subDict.isEmpty {
                    let rendered = serializeYAML(subDict, indent: indent + 1)
                    let lines = rendered.components(separatedBy: "\n")
                    let first = lines[0].trimmingCharacters(in: .whitespaces)
                    let rest = lines.dropFirst().joined(separator: "\n")
                    return rest.isEmpty ? "\(pad)- \(first)" : "\(pad)- \(first)\n\(rest)"
                }
                return "\(pad)- \(formatYAMLScalar(elem))"
            }.joined(separator: "\n")
        }
        return "\(pad)\(formatYAMLScalar(value))"
    }

    private static func formatYAMLScalar(_ v: Any) -> String {
        if v is NSNull { return "null" }
        if let num = v as? NSNumber {
            if CFGetTypeID(num) == CFBooleanGetTypeID() { return num.boolValue ? "true" : "false" }
            return "\(num)"
        }
        let s = "\(v)"
        if s.isEmpty || s.contains(":") || s.contains("#") || s.contains("\n") || s == "true" || s == "false" || s == "null" {
            let escaped = s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "\\n")
            return "\"\(escaped)\""
        }
        return s
    }

    private static func serializeTOML(_ value: Any) -> String {
        guard let root = value as? [String: Any] else {
            return "value = \(formatTOMLScalar(value))\n"
        }
        var lines: [String] = []
        var tables: [(String, [String: Any])] = []

        func dumpTable(_ dict: [String: Any], prefix: String?) {
            if let prefix { lines.append("\n[\(prefix)]") }
            var subTables: [(String, [String: Any])] = []
            for k in dict.keys.sorted() {
                let v = dict[k]!
                if let sub = v as? [String: Any] {
                    let nextKey = prefix.map { "\($0).\(k)" } ?? k
                    subTables.append((nextKey, sub))
                } else {
                    let safeK = k.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }) ? k : "\"\(k)\""
                    lines.append("\(safeK) = \(formatTOMLScalar(v))")
                }
            }
            for (tk, td) in subTables {
                tables.append((tk, td))
            }
        }

        dumpTable(root, prefix: nil)
        var cursor = 0
        while cursor < tables.count {
            let (tk, td) = tables[cursor]
            cursor += 1
            dumpTable(td, prefix: tk)
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    private static func formatTOMLScalar(_ v: Any) -> String {
        if v is NSNull { return "\"\"" }
        if let num = v as? NSNumber {
            if CFGetTypeID(num) == CFBooleanGetTypeID() { return num.boolValue ? "true" : "false" }
            return "\(num)"
        }
        if let arr = v as? [Any] {
            return "[" + arr.map { formatTOMLScalar($0) }.joined(separator: ", ") + "]"
        }
        let s = "\(v)".replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "\\n")
        return "\"\(s)\""
    }

    // MARK: Shared Utility Helpers

    private static func collectReadableText(from files: [IntentFile], maxChars: Int) async -> String {
        var chunks: [String] = []
        var total = 0
        for file in files where total < maxChars {
            let ext = URL(filePath: file.filename).pathExtension.lowercased()
            guard let (u, owns) = try? materialize(file, fallbackExtension: ext.isEmpty ? "txt" : ext) else { continue }
            defer { if owns { try? FileManager.default.removeItem(at: u) } }

            var piece = ""
            if ext == "pdf", let pdf = PDFDocument(url: u) {
                for i in 0..<min(pdf.pageCount, 24) {
                    if let t = pdf.page(at: i)?.string { piece += t + "\n" }
                    if piece.count >= maxChars { break }
                }
            } else if ext == "docx", let doc = StudioParsedDOCXDocument.inspect(url: u) {
                piece = doc.plainText
            } else if ext == "eml", let mail = StudioParsedEmail.inspect(url: u) {
                piece = "Subject: \(mail.subject)\nFrom: \(mail.fromName)\n\n\(mail.plainBody)"
            } else if ["png", "jpg", "jpeg", "heic", "webp", "tiff", "tif"].contains(ext),
                      let cg = loadOrientedCGImage(from: u, maxDimension: 2048) {
                piece = recognizeText(in: cg)
            } else if let txt = try? String(contentsOf: u, encoding: .utf8) {
                piece = txt
            }
            let trimmed = piece.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                let take = String(trimmed.prefix(maxChars - total))
                chunks.append(take)
                total += take.count
            }
        }
        return chunks.joined(separator: "\n\n")
    }

    private static func recognizeText(in cgImage: CGImage) -> String {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try? handler.perform([req])
        return (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    private static func renderBlocksToPDF(title: String, subtitle: String?, blocks: [StudioParsedDOCXBlock]) -> Data {
        let pageW: CGFloat = 595.28 // A4
        let pageH: CGFloat = 841.89
        let marginX: CGFloat = 52
        let marginTop: CGFloat = 54
        let marginBottom: CGFloat = 52
        let contentW = pageW - marginX * 2

        let data = NSMutableData()
        var mediaBox = CGRect(x: 0, y: 0, width: pageW, height: pageH)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            return Data()
        }

        var pageNumber = 0
        var cursorY: CGFloat = 0

        func beginPage() {
            pageNumber += 1
            ctx.beginPDFPage(nil)
            ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            ctx.fill(mediaBox)
            cursorY = pageH - marginTop
        }

        func endPage() {
            let footerFont = CTFontCreateWithName("HelveticaNeue" as CFString, 9, nil)
            let footerAttr = NSAttributedString(string: "MyConverter Studio  ·  Page \(pageNumber)", attributes: [
                kCTFontAttributeName as NSAttributedString.Key: footerFont,
                kCTForegroundColorAttributeName as NSAttributedString.Key: CGColor(gray: 0.52, alpha: 1)
            ])
            let line = CTLineCreateWithAttributedString(footerAttr)
            ctx.textPosition = CGPoint(x: marginX, y: 26)
            CTLineDraw(line, ctx)
            ctx.endPDFPage()
        }

        func drawWrapped(_ text: String, fontName: String, size: CGFloat, color: CGColor, spacingAfter: CGFloat, indent: CGFloat = 0) {
            let font = CTFontCreateWithName(fontName as CFString, size, nil)
            var lineSpacing = size * 0.28
            let pStyle = withUnsafePointer(to: &lineSpacing) { ptr -> CTParagraphStyle in
                var setting = CTParagraphStyleSetting(
                    spec: .lineSpacingAdjustment,
                    valueSize: MemoryLayout<CGFloat>.size,
                    value: ptr
                )
                return CTParagraphStyleCreate(&setting, 1)
            }
            let attr = NSAttributedString(string: text, attributes: [
                kCTFontAttributeName as NSAttributedString.Key: font,
                kCTForegroundColorAttributeName as NSAttributedString.Key: color,
                kCTParagraphStyleAttributeName as NSAttributedString.Key: pStyle
            ])
            let framesetter = CTFramesetterCreateWithAttributedString(attr)
            let availW = max(80, contentW - indent)
            var rangeStart = 0
            let totalLen = attr.length
            while rangeStart < totalLen {
                let availH = cursorY - marginBottom
                if availH < size * 1.8 {
                    endPage()
                    beginPage()
                }
                let drawH = cursorY - marginBottom
                let rect = CGRect(x: marginX + indent, y: marginBottom, width: availW, height: drawH)
                let path = CGPath(rect: rect, transform: nil)
                let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: rangeStart, length: 0), path, nil)
                let vis = CTFrameGetVisibleStringRange(frame)
                if vis.length <= 0 { break }
                let needed = CTFramesetterSuggestFrameSizeWithConstraints(
                    framesetter, vis, nil, CGSize(width: availW, height: drawH), nil
                ).height
                CTFrameDraw(frame, ctx)
                cursorY -= (needed + (rangeStart + vis.length >= totalLen ? spacingAfter : 6))
                rangeStart += vis.length
                if rangeStart < totalLen {
                    endPage()
                    beginPage()
                }
            }
        }

        beginPage()
        if let subtitle, !subtitle.isEmpty {
            drawWrapped(subtitle, fontName: "HelveticaNeue-Medium", size: 10, color: CGColor(red: 0.35, green: 0.42, blue: 0.50, alpha: 1), spacingAfter: 10)
        }
        let hasH1 = blocks.first.map { if case .heading1 = $0.kind { return true }; return false } ?? false
        if !hasH1 {
            drawWrapped(title, fontName: "HelveticaNeue-Bold", size: 20, color: CGColor(red: 0.08, green: 0.16, blue: 0.28, alpha: 1), spacingAfter: 14)
        }

        for blk in blocks {
            switch blk.kind {
            case .heading1:
                drawWrapped(blk.text, fontName: "HelveticaNeue-Bold", size: 20, color: CGColor(red: 0.08, green: 0.16, blue: 0.28, alpha: 1), spacingAfter: 12)
            case .heading2:
                cursorY -= 4
                drawWrapped(blk.text, fontName: "HelveticaNeue-Bold", size: 14.5, color: CGColor(red: 0.12, green: 0.31, blue: 0.47, alpha: 1), spacingAfter: 8)
            case .heading3:
                drawWrapped(blk.text, fontName: "HelveticaNeue-Bold", size: 12, color: CGColor(red: 0.20, green: 0.26, blue: 0.34, alpha: 1), spacingAfter: 6)
            case .bullet:
                drawWrapped("•  \(blk.text)", fontName: "HelveticaNeue", size: 10.5, color: CGColor(gray: 0.14, alpha: 1), spacingAfter: 5, indent: 12)
            case .paragraph:
                drawWrapped(blk.text, fontName: "HelveticaNeue", size: 10.5, color: CGColor(gray: 0.14, alpha: 1), spacingAfter: 9)
            case .table(let rows):
                for (rIdx, row) in rows.prefix(60).enumerated() {
                    let line = row.joined(separator: "   |   ")
                    drawWrapped(line, fontName: rIdx == 0 ? "HelveticaNeue-Bold" : "HelveticaNeue", size: 9.5, color: CGColor(gray: rIdx == 0 ? 0.08 : 0.22, alpha: 1), spacingAfter: 4, indent: 6)
                }
                cursorY -= 8
            }
        }
        endPage()
        ctx.closePDF()
        return data as Data
    }

    private static func stringifyJSONValue(_ v: Any?) -> String {
        guard let v, !(v is NSNull) else { return "" }
        if let s = v as? String { return s }
        if let n = v as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue ? "true" : "false" }
            return "\(n)"
        }
        if let d = try? JSONSerialization.data(withJSONObject: v), let s = String(data: d, encoding: .utf8) {
            return s
        }
        return "\(v)"
    }

    private static func csvEscape(_ s: String) -> String {
        if s.contains(",") || s.contains("\"") || s.contains("\n") || s.contains("\r") {
            return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return s
    }

    private static func parseDelimitedRows(_ text: String, delimiter: Character) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        let chars = Array(text.replacingOccurrences(of: "\r\n", with: "\n"))
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if inQuotes {
                if c == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" { field.append("\""); i += 2; continue }
                    inQuotes = false
                } else { field.append(c) }
            } else {
                if c == "\"" { inQuotes = true }
                else if c == delimiter { row.append(field); field = "" }
                else if c == "\n" {
                    row.append(field); field = ""
                    if row.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) { rows.append(row) }
                    row = []
                } else { field.append(c) }
            }
            i += 1
        }
        row.append(field)
        if row.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) { rows.append(row) }
        return rows
    }

    private static func encodePNG(_ cg: CGImage) -> Data {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return Data() }
        CGImageDestinationAddImage(dest, cg, nil)
        CGImageDestinationFinalize(dest)
        return data as Data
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
        let scale = min(maxSide / max(box.width, box.height), 2.5)
        let w = max(64, Int((box.width * scale).rounded()))
        let h = max(64, Int((box.height * scale).rounded()))
        guard let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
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
        let tmp = URL.temporaryDirectory.appending(path: "studio-nebula-in-\(UUID().uuidString).\(ext)")
        try file.data.write(to: tmp, options: .atomic)
        return (tmp, true)
    }
}
