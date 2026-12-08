import Accelerate
import AppIntents
import AVFoundation
import Compression
import CoreGraphics
import CoreImage
import CoreMedia
import CoreText
import CryptoKit
import Foundation
import ImageIO
import PDFKit
import SQLite3
import UniformTypeIdentifiers
import Vision
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Aurora Apple Framework Studio Engines
// 1. Camera RAW Film Lab (CIRAWFilter Metal pipeline + HDR Gain Map & vImage RGB histogram inspector)
// 2. Apple Wallet Pass Studio (.pkpass builder & inspector via Vision + FoundationModels + CryptoKit + ZIP)
// 3. MusicXML 4.0 Sheet Music Transcriber & Parser (.musicxml / .mxl via Accelerate/MIDI + Krumhansl-Schmuckler key detection)
// 4. Anki Spaced-Repetition Flashcard Deck Studio (.apkg SQLite3 + ZIP compiler & reader via FoundationModels)
// 5. Computational Long-Exposure & Action Chrono-Sequence Camera (.png via Vision registration + Accelerate vDSP + CoreImage)
// 6. Unified Diff Patch Generator (.diff) & Apple Property List / Xcode String Catalog Studio (.plist / .xcstrings)

nonisolated enum StudioAuroraEngineError: LocalizedError {
    case unsupportedInput
    case rawDecodeFailed
    case walletPassBuildFailed
    case walletPassParseFailed
    case musicXMLGenerationFailed
    case ankiDeckGenerationFailed
    case ankiNoSourceContent
    case longExposureInsufficientFrames
    case longExposureRenderFailed
    case diffRequiresTwoFiles
    case plistParseFailed
    case catalogParseFailed

    var errorDescription: String? {
        switch self {
        case .unsupportedInput:
            String(localized: "Attach a supported file to run this Studio workflow.")
        case .rawDecodeFailed:
            String(localized: "Could not decode the attached Camera RAW image through Core Image.")
        case .walletPassBuildFailed:
            String(localized: "Could not assemble the Apple Wallet pass (.pkpass) bundle.")
        case .walletPassParseFailed:
            String(localized: "Could not inspect a valid Apple Wallet pass (.pkpass) archive.")
        case .musicXMLGenerationFailed:
            String(localized: "Could not transcribe musical notes into a MusicXML sheet score.")
        case .ankiDeckGenerationFailed:
            String(localized: "Could not compile the Anki flashcard deck (.apkg) SQLite database.")
        case .ankiNoSourceContent:
            String(localized: "No readable text or study content was found to create Anki flashcards.")
        case .longExposureInsufficientFrames:
            String(localized: "Attach a video or at least 2 photos to blend a long-exposure or motion sequence.")
        case .longExposureRenderFailed:
            String(localized: "Could not render the computational long-exposure composite.")
        case .diffRequiresTwoFiles:
            String(localized: "Attach two text, code, or configuration files to generate a unified diff patch.")
        case .plistParseFailed:
            String(localized: "Could not parse the attached Apple Property List (.plist) file.")
        case .catalogParseFailed:
            String(localized: "Could not parse the attached Xcode String Catalog (.xcstrings) file.")
        }
    }
}

#if canImport(FoundationModels)
@Generable(description: "Structured Apple Wallet pass (.pkpass) extracted from a ticket, boarding pass, coupon, or event.")
fileprivate struct GenerableWalletPassSpec {
    @Guide(description: "Wallet pass layout style.", .anyOf(["boardingPass", "eventTicket", "coupon", "storeCard", "generic"]))
    var style: String

    @Guide(description: "Issuer or brand organization name (1-4 words).")
    var organizationName: String

    @Guide(description: "Short display header text next to logo (1-4 words).")
    var logoText: String

    @Guide(description: "Concise accessibility description of the pass (2-6 words).")
    var passDescription: String

    @Guide(description: "Header label (e.g. 'GATE', 'DATE', 'OFFER', 'TIER'). Empty if none.")
    var headerLabel: String

    @Guide(description: "Header value (e.g. 'B14', 'DEC 20', '20% OFF', 'GOLD'). Empty if none.")
    var headerValue: String

    @Guide(description: "Primary field label (e.g. 'SEOUL', 'EVENT', 'DISCOUNT').")
    var primaryLabel: String

    @Guide(description: "Primary hero value (e.g. 'ICN', 'Symphony Night', '25% OFF').")
    var primaryValue: String

    @Guide(description: "Optional second primary label (used as destination city for boarding passes, e.g. 'TOKYO'). Empty otherwise.")
    var primarySecondLabel: String

    @Guide(description: "Optional second primary value (destination airport code for boarding passes, e.g. 'HND'). Empty otherwise.")
    var primarySecondValue: String

    @Guide(description: "Up to 3 secondary fields formatted as 'LABEL::VALUE' (e.g. 'SEAT::14A').")
    var secondaryFields: [String]

    @Guide(description: "Up to 3 auxiliary fields formatted as 'LABEL::VALUE' (e.g. 'TERMINAL::2').")
    var auxiliaryFields: [String]

    @Guide(description: "Up to 4 back-of-pass detail rows formatted as 'LABEL::VALUE' (confirmation code, terms, address, notes).")
    var backFields: [String]

    @Guide(description: "Rich dark or vibrant background hex color like '#152238' matching the brand or event mood.")
    var backgroundHex: String

    @Guide(description: "Optional barcode text payload if visible (confirmation code, URL, or ticket ID). Empty if none.")
    var barcodePayload: String
}

@Generable(description: "A single spaced-repetition Anki flashcard.")
fileprivate struct GenerableAnkiCard {
    @Guide(description: "Focused, clear active-recall question or prompt for the front of the card.")
    var front: String

    @Guide(description: "Concise, accurate answer for the back of the card (1-3 sentences).")
    var back: String

    @Guide(description: "Optional brief memory hint or mnemonic (3-10 words). Empty string if unnecessary.")
    var hint: String

    @Guide(description: "One lowercase hyphenated topic tag (e.g. 'swift-concurrency', 'biology').")
    var tag: String
}

@Generable(description: "A curated spaced-repetition Anki flashcard deck synthesized from study content.")
fileprivate struct GenerableAnkiDeck {
    @Guide(description: "Clean concise deck title (2-6 words).")
    var deckTitle: String

    @Guide(description: "High-retention active-recall Q&A flashcards covering key concepts, definitions, formulas, and facts.")
    var cards: [GenerableAnkiCard]
}
#endif

// MARK: - Shared Pure-Swift ZIP Helpers (Reuses StudioZIPCentralDirectoryParser + Apple Compression)

nonisolated enum StudioAuroraZIPHelper {
    private static let crc32Table: [UInt32] = {
        (0..<256).map { i -> UInt32 in
            var c = UInt32(i)
            for _ in 0..<8 {
                c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
            }
            return c
        }
    }()

    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        data.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            for b in bytes {
                crc = crc32Table[Int((crc ^ UInt32(b)) & 0xFF)] ^ (crc >> 8)
            }
        }
        return crc ^ 0xFFFFFFFF
    }

    static func extractEntry(
        _ entry: StudioZIPCentralDirectoryParser.Entry,
        from zipData: Data,
        maxOutputBytes: Int = 16 * 1024 * 1024
    ) -> Data? {
        let start = entry.dataOffset
        let end = start + entry.compressedSize
        guard start >= 0, end <= zipData.count, entry.compressedSize >= 0 else { return nil }
        let slice = zipData[start..<end]
        if entry.method == 0 {
            guard slice.count <= maxOutputBytes else { return nil }
            return Data(slice)
        }
        if entry.method == 8 {
            if entry.compressedSize == 0 { return Data() }
            let initialCap = min(max(entry.uncompressedSize + 1024, entry.compressedSize * 6, 4096), maxOutputBytes)
            var dst = Data(count: initialCap)
            let decoded = dst.withUnsafeMutableBytes { dstPtr -> Int in
                slice.withUnsafeBytes { srcPtr -> Int in
                    guard let dstBase = dstPtr.baseAddress?.assumingMemoryBound(to: UInt8.self),
                          let srcBase = srcPtr.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
                        return 0
                    }
                    return compression_decode_buffer(
                        dstBase,
                        initialCap,
                        srcBase,
                        slice.count,
                        nil,
                        COMPRESSION_ZLIB
                    )
                }
            }
            guard decoded > 0 else { return nil }
            dst.count = decoded
            return dst
        }
        return nil
    }

    static func buildZIP(entries: [(path: String, data: Data, storeUncompressed: Bool)]) -> Data {
        var zip = Data()
        var centralDir = Data()

        func appendU16(_ d: inout Data, _ v: UInt16) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { d.append(contentsOf: $0) }
        }
        func appendU32(_ d: inout Data, _ v: UInt32) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { d.append(contentsOf: $0) }
        }

        for entry in entries {
            let nameData = Data(entry.path.utf8)
            let raw = entry.data
            let crc = crc32(raw)
            let localOffset = UInt32(zip.count)

            var method: UInt16 = 0
            var payload = raw
            if !entry.storeUncompressed && raw.count >= 64 {
                let dstCap = raw.count + 128
                var compressed = Data(count: dstCap)
                let outLen = compressed.withUnsafeMutableBytes { dstPtr -> Int in
                    raw.withUnsafeBytes { srcPtr -> Int in
                        guard let dstBase = dstPtr.baseAddress?.assumingMemoryBound(to: UInt8.self),
                              let srcBase = srcPtr.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
                            return 0
                        }
                        return compression_encode_buffer(
                            dstBase,
                            dstCap,
                            srcBase,
                            raw.count,
                            nil,
                            COMPRESSION_ZLIB
                        )
                    }
                }
                if outLen > 0 && outLen < raw.count {
                    compressed.count = outLen
                    payload = compressed
                    method = 8
                }
            }

            // Local file header
            appendU32(&zip, 0x04034B50)
            appendU16(&zip, 20)
            appendU16(&zip, 0x0800) // UTF-8 filename flag
            appendU16(&zip, method)
            appendU16(&zip, 0)
            appendU16(&zip, 0x5421)
            appendU32(&zip, crc)
            appendU32(&zip, UInt32(payload.count))
            appendU32(&zip, UInt32(raw.count))
            appendU16(&zip, UInt16(nameData.count))
            appendU16(&zip, 0)
            zip.append(nameData)
            zip.append(payload)

            // Central directory header
            appendU32(&centralDir, 0x02014B50)
            appendU16(&centralDir, 20)
            appendU16(&centralDir, 20)
            appendU16(&centralDir, 0x0800)
            appendU16(&centralDir, method)
            appendU16(&centralDir, 0)
            appendU16(&centralDir, 0x5421)
            appendU32(&centralDir, crc)
            appendU32(&centralDir, UInt32(payload.count))
            appendU32(&centralDir, UInt32(raw.count))
            appendU16(&centralDir, UInt16(nameData.count))
            appendU16(&centralDir, 0)
            appendU16(&centralDir, 0)
            appendU16(&centralDir, 0)
            appendU16(&centralDir, 0)
            appendU32(&centralDir, 0)
            appendU32(&centralDir, localOffset)
            centralDir.append(nameData)
        }

        let centralOffset = UInt32(zip.count)
        let centralSize = UInt32(centralDir.count)
        zip.append(centralDir)

        // End of Central Directory (EOCD)
        appendU32(&zip, 0x06054B50)
        appendU16(&zip, 0)
        appendU16(&zip, 0)
        appendU16(&zip, UInt16(entries.count))
        appendU16(&zip, UInt16(entries.count))
        appendU32(&zip, centralSize)
        appendU32(&zip, centralOffset)
        appendU16(&zip, 0)
        return zip
    }
}

// MARK: - 1. Camera RAW & HDR Gain Map / RGB Histogram Models

nonisolated struct StudioRGBTuple: Sendable, Hashable {
    let r: Double
    let g: Double
    let b: Double
}

nonisolated struct StudioImageOpticalInfo: Sendable, Equatable {
    let isCameraRAW: Bool
    let hasHDRGainMap: Bool
    let cameraModel: String?
    let bitDepth: Int
    let baselineEV: Double?
    let isoValue: Int?
    let redBins: [Double]
    let greenBins: [Double]
    let blueBins: [Double]
    let lumaBins: [Double]

    static let cameraRAWExtensions: Set<String> = [
        "dng", "cr2", "cr3", "nef", "nrw", "arw", "srf", "sr2", "raf", "orf", "rw2", "pef", "srw", "iiq", "3fr"
    ]

    static func isCameraRAWExtension(_ ext: String) -> Bool {
        cameraRAWExtensions.contains(ext.lowercased())
    }

    static func probeOpticalSignals(url: URL) -> (isRAW: Bool, hasHDRGainMap: Bool, cameraModel: String?, bitDepth: Int, baselineEV: Double?, iso: Int?) {
        let ext = url.pathExtension.lowercased()
        let isRAW = isCameraRAWExtension(ext)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return (isRAW, false, nil, 8, nil, nil)
        }

        var hasGainMap = false
        if CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, kCGImageAuxiliaryDataTypeHDRGainMap) != nil {
            hasGainMap = true
        } else if CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, kCGImageAuxiliaryDataTypeISOGainMap) != nil {
            hasGainMap = true
        }

        let props = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]) ?? [:]
        let depth = (props[kCGImagePropertyDepth as String] as? Int) ?? (isRAW ? 12 : 8)
        let tiff = props[kCGImagePropertyTIFFDictionary as String] as? [String: Any]
        let exif = props[kCGImagePropertyExifDictionary as String] as? [String: Any]
        let make = (tiff?[kCGImagePropertyTIFFMake as String] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = (tiff?[kCGImagePropertyTIFFModel as String] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let combinedModel: String? = {
            if let model, !model.isEmpty {
                if let make, !make.isEmpty, !model.localizedCaseInsensitiveContains(make) {
                    return "\(make) \(model)"
                }
                return model
            }
            return make
        }()
        let iso = (exif?[kCGImagePropertyExifISOSpeedRatings as String] as? [Int])?.first

        var baselineEV: Double?
        if isRAW, let rawFilter = CIRAWFilter(imageURL: url) {
            baselineEV = Double(rawFilter.baselineExposure)
        }
        return (isRAW, hasGainMap, combinedModel, depth, baselineEV, iso)
    }

    /// Computes normalized 48-bin RGB + Luma histograms via Accelerate `vImageHistogramCalculation_ARGB8888`.
    static func computeHistogram(from cgImage: CGImage, binCount: Int = 48) -> (r: [Double], g: [Double], b: [Double], luma: [Double]) {
        let side = 160
        let w = min(side, max(16, cgImage.width))
        let h = min(side, max(16, cgImage.height))
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(
            data: &pixels,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
        ) else {
            return ([], [], [], [])
        }
        ctx.interpolationQuality = .low
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))

        var histA = [vImagePixelCount](repeating: 0, count: 256)
        var histR = [vImagePixelCount](repeating: 0, count: 256)
        var histG = [vImagePixelCount](repeating: 0, count: 256)
        var histB = [vImagePixelCount](repeating: 0, count: 256)

        let err: vImage_Error = pixels.withUnsafeMutableBytes { buf in
            var vBuf = vImage_Buffer(
                data: buf.baseAddress,
                height: vImagePixelCount(h),
                width: vImagePixelCount(w),
                rowBytes: w * 4
            )
            return histA.withUnsafeMutableBufferPointer { aPtr in
                histR.withUnsafeMutableBufferPointer { rPtr in
                    histG.withUnsafeMutableBufferPointer { gPtr in
                        histB.withUnsafeMutableBufferPointer { bPtr in
                            var ptrs: [UnsafeMutablePointer<vImagePixelCount>?] = [
                                aPtr.baseAddress,
                                rPtr.baseAddress,
                                gPtr.baseAddress,
                                bPtr.baseAddress
                            ]
                            return vImageHistogramCalculation_ARGB8888(&vBuf, &ptrs, vImage_Flags(kvImageNoFlags))
                        }
                    }
                }
            }
        }
        guard err == kvImageNoError else { return ([], [], [], []) }

        let target = max(16, min(64, binCount))
        var rOut = [Double](repeating: 0, count: target)
        var gOut = [Double](repeating: 0, count: target)
        var bOut = [Double](repeating: 0, count: target)
        var lOut = [Double](repeating: 0, count: target)
        for i in 0..<256 {
            let bucket = min(target - 1, (i * target) / 256)
            let rv = Double(histR[i])
            let gv = Double(histG[i])
            let bv = Double(histB[i])
            rOut[bucket] += rv
            gOut[bucket] += gv
            bOut[bucket] += bv
            lOut[bucket] += rv * 0.2126 + gv * 0.7152 + bv * 0.0722
        }
        // Trim extreme edge spikes slightly for aesthetically smooth photography histogram curves
        func peak(_ arr: [Double]) -> Double {
            guard arr.count > 4 else { return max(1, arr.max() ?? 1) }
            let inner = arr[1..<(arr.count - 1)].max() ?? 1
            let edge = max(arr.first ?? 0, arr.last ?? 0)
            return max(1, min(max(inner, edge * 0.65), max(inner * 1.45, 1)))
        }
        let scale = max(peak(rOut), peak(gOut), peak(bOut), peak(lOut), 1)
        return (
            rOut.map { min(1, $0 / scale) },
            gOut.map { min(1, $0 / scale) },
            bOut.map { min(1, $0 / scale) },
            lOut.map { min(1, $0 / scale) }
        )
    }

    static func inspect(url: URL, cgImage: CGImage?) -> StudioImageOpticalInfo {
        let probed = probeOpticalSignals(url: url)
        let hist: (r: [Double], g: [Double], b: [Double], luma: [Double]) = cgImage.map {
            computeHistogram(from: $0, binCount: 48)
        } ?? ([], [], [], [])
        return StudioImageOpticalInfo(
            isCameraRAW: probed.isRAW,
            hasHDRGainMap: probed.hasHDRGainMap,
            cameraModel: probed.cameraModel,
            bitDepth: probed.bitDepth,
            baselineEV: probed.baselineEV,
            isoValue: probed.iso,
            redBins: hist.r,
            greenBins: hist.g,
            blueBins: hist.b,
            lumaBins: hist.luma
        )
    }
}

// MARK: - 2. Shared Apple Wallet Pass (.pkpass) Model & Parser

nonisolated enum StudioWalletPassStyle: String, Sendable, Hashable {
    case boardingPass
    case eventTicket
    case coupon
    case storeCard
    case generic

    var displayLabel: String {
        switch self {
        case .boardingPass: String(localized: "Boarding Pass")
        case .eventTicket: String(localized: "Event Ticket")
        case .coupon: String(localized: "Coupon")
        case .storeCard: String(localized: "Store Card")
        case .generic: String(localized: "Wallet Pass")
        }
    }

    var symbolName: String {
        switch self {
        case .boardingPass: "airplane"
        case .eventTicket: "ticket.fill"
        case .coupon: "tag.fill"
        case .storeCard: "creditcard.fill"
        case .generic: "wallet.pass.fill"
        }
    }
}

nonisolated struct StudioWalletPassField: Identifiable, Sendable, Hashable {
    let id: String
    let label: String
    let value: String
}

nonisolated struct StudioWalletPassBarcode: Sendable, Hashable {
    let message: String
    let format: String // PKBarcodeFormatQR, PKBarcodeFormatPDF417, PKBarcodeFormatAztec, PKBarcodeFormatCode128
    let altText: String?

    var shortFormatName: String {
        switch format {
        case "PKBarcodeFormatPDF417": "PDF417"
        case "PKBarcodeFormatAztec": "Aztec"
        case "PKBarcodeFormatCode128": "Code 128"
        default: "QR"
        }
    }
}

nonisolated struct StudioParsedWalletPass: Sendable {
    let style: StudioWalletPassStyle
    let transitType: String?
    let organizationName: String
    let descriptionText: String
    let logoText: String?
    let serialNumber: String?
    let relevantDateText: String?
    let backgroundRGB: StudioRGBTuple
    let foregroundRGB: StudioRGBTuple
    let labelRGB: StudioRGBTuple
    let headerFields: [StudioWalletPassField]
    let primaryFields: [StudioWalletPassField]
    let secondaryFields: [StudioWalletPassField]
    let auxiliaryFields: [StudioWalletPassField]
    let backFields: [StudioWalletPassField]
    let barcode: StudioWalletPassBarcode?
    let isSigned: Bool
    let manifestEntryCount: Int
    let iconPNGData: Data?
    let logoPNGData: Data?
    let stripPNGData: Data?
    let thumbnailPNGData: Data?
    let rawJSONText: String

    static func parse(url: URL) -> StudioParsedWalletPass? {
        guard let zipData = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return parse(zipData: zipData)
    }

    static func parse(zipData: Data) -> StudioParsedWalletPass? {
        let entries = StudioZIPCentralDirectoryParser.parseEntries(from: zipData, maxEntries: 120)
        guard !entries.isEmpty else { return nil }

        func findEntry(_ candidates: [String]) -> StudioZIPCentralDirectoryParser.Entry? {
            for name in candidates {
                if let match = entries.first(where: { $0.name.lowercased() == name.lowercased() }) {
                    return match
                }
            }
            return nil
        }

        guard let passEntry = findEntry(["pass.json"]),
              let passData = StudioAuroraZIPHelper.extractEntry(passEntry, from: zipData, maxOutputBytes: 2 * 1024 * 1024),
              let json = (try? JSONSerialization.jsonObject(with: passData)) as? [String: Any] else {
            return nil
        }

        let isSigned: Bool = {
            guard let sig = findEntry(["signature"]) else { return false }
            return sig.uncompressedSize > 32 || sig.compressedSize > 32
        }()

        let manifestCount: Int = {
            guard let man = findEntry(["manifest.json"]),
                  let data = StudioAuroraZIPHelper.extractEntry(man, from: zipData, maxOutputBytes: 512 * 1024),
                  let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                return 0
            }
            return dict.count
        }()

        let stylePairs: [(String, StudioWalletPassStyle)] = [
            ("boardingPass", .boardingPass),
            ("eventTicket", .eventTicket),
            ("coupon", .coupon),
            ("storeCard", .storeCard),
            ("generic", .generic)
        ]
        var detectedStyle: StudioWalletPassStyle = .generic
        var structureDict: [String: Any] = [:]
        for (key, style) in stylePairs {
            if let dict = json[key] as? [String: Any] {
                detectedStyle = style
                structureDict = dict
                break
            }
        }

        func parseFields(_ key: String) -> [StudioWalletPassField] {
            guard let arr = structureDict[key] as? [[String: Any]] else { return [] }
            return arr.enumerated().compactMap { idx, item in
                let fieldKey = (item["key"] as? String) ?? "\(key)-\(idx)"
                let label = (item["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let rawValue = item["value"]
                let valueStr: String = {
                    if let s = rawValue as? String { return s }
                    if let n = rawValue as? NSNumber { return n.stringValue }
                    return ""
                }().trimmingCharacters(in: .whitespacesAndNewlines)
                guard !valueStr.isEmpty || !label.isEmpty else { return nil }
                return StudioWalletPassField(id: "\(key)-\(fieldKey)-\(idx)", label: label, value: valueStr)
            }
        }

        let barcode: StudioWalletPassBarcode? = {
            let candidates: [[String: Any]] = {
                if let list = json["barcodes"] as? [[String: Any]], !list.isEmpty { return list }
                if let single = json["barcode"] as? [String: Any] { return [single] }
                return []
            }()
            guard let first = candidates.first,
                  let msg = first["message"] as? String, !msg.isEmpty else {
                return nil
            }
            let fmt = (first["format"] as? String) ?? "PKBarcodeFormatQR"
            let alt = (first["altText"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return StudioWalletPassBarcode(message: msg, format: fmt, altText: alt?.isEmpty == true ? nil : alt)
        }()

        let bg = parseCSSColor(json["backgroundColor"] as? String) ?? StudioRGBTuple(r: 0.10, g: 0.16, b: 0.29)
        let fg = parseCSSColor(json["foregroundColor"] as? String) ?? StudioRGBTuple(r: 1.0, g: 1.0, b: 1.0)
        let lbl = parseCSSColor(json["labelColor"] as? String) ?? StudioRGBTuple(r: 0.72, g: 0.84, b: 1.0)

        let org = ((json["organizationName"] as? String) ?? "Studio Pass").trimmingCharacters(in: .whitespacesAndNewlines)
        let desc = ((json["description"] as? String) ?? org).trimmingCharacters(in: .whitespacesAndNewlines)
        let logoText = (json["logoText"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let serial = (json["serialNumber"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let relDate = (json["relevantDate"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let transit = structureDict["transitType"] as? String

        let iconData = findEntry(["icon@3x.png", "icon@2x.png", "icon.png"]).flatMap {
            StudioAuroraZIPHelper.extractEntry($0, from: zipData, maxOutputBytes: 2 * 1024 * 1024)
        }
        let logoData = findEntry(["logo@3x.png", "logo@2x.png", "logo.png"]).flatMap {
            StudioAuroraZIPHelper.extractEntry($0, from: zipData, maxOutputBytes: 2 * 1024 * 1024)
        }
        let stripData = findEntry(["strip@3x.png", "strip@2x.png", "strip.png"]).flatMap {
            StudioAuroraZIPHelper.extractEntry($0, from: zipData, maxOutputBytes: 4 * 1024 * 1024)
        }
        let thumbData = findEntry(["thumbnail@3x.png", "thumbnail@2x.png", "thumbnail.png"]).flatMap {
            StudioAuroraZIPHelper.extractEntry($0, from: zipData, maxOutputBytes: 2 * 1024 * 1024)
        }

        let prettyJSON: String = {
            if let pretty = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]),
               let text = String(data: pretty, encoding: .utf8) {
                return text
            }
            return String(decoding: passData, as: UTF8.self)
        }()

        return StudioParsedWalletPass(
            style: detectedStyle,
            transitType: transit,
            organizationName: org.isEmpty ? "Studio Pass" : org,
            descriptionText: desc.isEmpty ? org : desc,
            logoText: logoText?.isEmpty == true ? nil : logoText,
            serialNumber: serial?.isEmpty == true ? nil : serial,
            relevantDateText: relDate?.isEmpty == true ? nil : relDate,
            backgroundRGB: bg,
            foregroundRGB: fg,
            labelRGB: lbl,
            headerFields: parseFields("headerFields"),
            primaryFields: parseFields("primaryFields"),
            secondaryFields: parseFields("secondaryFields"),
            auxiliaryFields: parseFields("auxiliaryFields"),
            backFields: parseFields("backFields"),
            barcode: barcode,
            isSigned: isSigned,
            manifestEntryCount: manifestCount,
            iconPNGData: iconData,
            logoPNGData: logoData,
            stripPNGData: stripData,
            thumbnailPNGData: thumbData,
            rawJSONText: prettyJSON
        )
    }

    static func parseCSSColor(_ raw: String?) -> StudioRGBTuple? {
        guard let raw else { return nil }
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.hasPrefix("rgb") {
            let nums = s.components(separatedBy: CharacterSet(charactersIn: "0123456789.").inverted)
                .compactMap { Double($0) }
            if nums.count >= 3 {
                return StudioRGBTuple(
                    r: min(max(nums[0] / 255.0, 0), 1),
                    g: min(max(nums[1] / 255.0, 0), 1),
                    b: min(max(nums[2] / 255.0, 0), 1)
                )
            }
        }
        let hex = s.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        if hex.count == 6, let val = UInt64(hex, radix: 16) {
            return StudioRGBTuple(
                r: Double((val >> 16) & 0xFF) / 255.0,
                g: Double((val >> 8) & 0xFF) / 255.0,
                b: Double(val & 0xFF) / 255.0
            )
        }
        return nil
    }
}

// MARK: - 3. Shared MusicXML 4.0 Sheet Music Model & Parser (.musicxml / .mxl)

nonisolated struct StudioParsedMusicXMLNote: Identifiable, Sendable, Hashable {
    let id: Int
    let measureIndex: Int
    let startBeat: Double
    let durationBeats: Double
    let isRest: Bool
    let isChord: Bool
    let step: String     // C, D, E, F, G, A, B
    let alter: Int       // -1 flat, 0 natural, +1 sharp
    let octave: Int      // 0...8
    let midiNote: Int    // 0...127 (-1 for rest)
    let noteType: String // whole, half, quarter, eighth, 16th
    let lyric: String?

    var pitchLabel: String {
        guard !isRest else { return "Rest" }
        let acc = alter > 0 ? "♯" : (alter < 0 ? "♭" : "")
        return "\(step)\(acc)\(octave)"
    }

    /// Diatonic staff step relative to C4 (Middle C = 0, D4 = 1, E4 = 2 ... B4 = 6, C5 = 7).
    var diatonicStepFromC4: Int {
        let map: [String: Int] = ["C": 0, "D": 1, "E": 2, "F": 3, "G": 4, "A": 5, "B": 6]
        return (octave - 4) * 7 + (map[step] ?? 0)
    }
}

nonisolated struct StudioParsedMusicXMLScore: Sendable {
    let title: String
    let composer: String?
    let clefSign: String      // "G" (treble) or "F" (bass)
    let fifths: Int           // -7...7
    let beatsPerMeasure: Int
    let beatType: Int
    let tempoBPM: Int
    let measureCount: Int
    let totalBeats: Double
    let notes: [StudioParsedMusicXMLNote]

    var keyName: String {
        let majorKeys: [Int: String] = [
            -7: "C♭", -6: "G♭", -5: "D♭", -4: "A♭", -3: "E♭", -2: "B♭", -1: "F",
             0: "C", 1: "G", 2: "D", 3: "A", 4: "E", 5: "B", 6: "F♯", 7: "C♯"
        ]
        return "\(majorKeys[fifths] ?? "C") Major"
    }

    var durationSeconds: Double {
        let bpm = max(40, tempoBPM)
        return totalBeats * (60.0 / Double(bpm))
    }

    func toCompactNotationText() -> String {
        var lines: [String] = [
            "Title: \(title)",
            "Key: \(keyName) · Time: \(beatsPerMeasure)/\(beatType) · Tempo: \(tempoBPM) BPM",
            ""
        ]
        var grouped: [Int: [String]] = [:]
        for n in notes {
            let label = n.isRest ? "z" : n.pitchLabel
            grouped[n.measureIndex, default: []].append(label)
        }
        for m in 0..<measureCount {
            let bar = (grouped[m] ?? []).joined(separator: " ")
            lines.append("M\(m + 1): | \(bar) |")
        }
        return lines.joined(separator: "\n")
    }

    static func parse(url: URL) -> StudioParsedMusicXMLScore? {
        guard let rawData = try? Data(contentsOf: url, options: .mappedIfSafe), !rawData.isEmpty else {
            return nil
        }
        let ext = url.pathExtension.lowercased()
        let xmlData: Data
        if ext == "mxl" || (rawData.count >= 4 && rawData[0] == 0x50 && rawData[1] == 0x4B) {
            let entries = StudioZIPCentralDirectoryParser.parseEntries(from: rawData, maxEntries: 60)
            guard let target = entries.first(where: {
                let lower = $0.name.lowercased()
                return (lower.hasSuffix(".musicxml") || lower.hasSuffix(".xml")) && !lower.contains("meta-inf/")
            }), let extracted = StudioAuroraZIPHelper.extractEntry(target, from: rawData, maxOutputBytes: 6 * 1024 * 1024) else {
                return nil
            }
            xmlData = extracted
        } else {
            xmlData = rawData
        }
        let delegate = MusicXMLParserDelegate(fallbackTitle: url.deletingPathExtension().lastPathComponent)
        let parser = XMLParser(data: xmlData)
        parser.delegate = delegate
        guard parser.parse() else {
            return delegate.buildScoreIfNonEmpty()
        }
        return delegate.buildScoreIfNonEmpty()
    }

    private final class MusicXMLParserDelegate: NSObject, XMLParserDelegate {
        let fallbackTitle: String
        var title: String = ""
        var composer: String = ""
        var clefSign: String = "G"
        var fifths: Int = 0
        var beatsPerMeasure: Int = 4
        var beatType: Int = 4
        var tempoBPM: Int = 120
        var divisions: Double = 4.0

        var stack: [String] = []
        var textBuffer: String = ""
        var inFirstPartOnly = true
        var parsedParts = 0
        var measureIndex = -1
        var measureCursorBeats: Double = 0
        var lastNoteStartBeat: Double = 0
        var inNote = false
        var noteIsRest = false
        var noteIsChord = false
        var noteStep = "C"
        var noteAlter = 0
        var noteOctave = 4
        var noteDurationDiv: Double = 4
        var noteType = "quarter"
        var noteLyric = ""
        var isCreatorComposer = false
        var notes: [StudioParsedMusicXMLNote] = []

        init(fallbackTitle: String) {
            self.fallbackTitle = fallbackTitle
        }

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            let name = elementName.lowercased()
            stack.append(name)
            textBuffer = ""

            if name == "part" {
                parsedParts += 1
                inFirstPartOnly = (parsedParts == 1)
            } else if name == "measure", inFirstPartOnly {
                measureIndex += 1
                measureCursorBeats = Double(measureIndex) * Double(max(1, beatsPerMeasure))
                lastNoteStartBeat = measureCursorBeats
            } else if name == "sound", let tempoStr = attributeDict["tempo"], let bpm = Double(tempoStr), bpm >= 30, bpm <= 300 {
                tempoBPM = Int(bpm.rounded())
            } else if name == "creator" {
                isCreatorComposer = (attributeDict["type"]?.lowercased() == "composer")
            } else if name == "note", inFirstPartOnly {
                inNote = true
                noteIsRest = false
                noteIsChord = false
                noteStep = "C"
                noteAlter = 0
                noteOctave = 4
                noteDurationDiv = divisions
                noteType = "quarter"
                noteLyric = ""
            } else if name == "rest", inNote {
                noteIsRest = true
            } else if name == "chord", inNote {
                noteIsChord = true
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            textBuffer.append(string)
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            let name = elementName.lowercased()
            let trimmed = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)

            if (name == "work-title" || name == "movement-title"), title.isEmpty, !trimmed.isEmpty {
                title = trimmed
            } else if name == "creator", isCreatorComposer, composer.isEmpty, !trimmed.isEmpty {
                composer = trimmed
                isCreatorComposer = false
            } else if inFirstPartOnly {
                if name == "divisions", let d = Double(trimmed), d > 0 {
                    divisions = d
                } else if name == "fifths", let f = Int(trimmed) {
                    fifths = max(-7, min(7, f))
                } else if name == "beats", let b = Int(trimmed), b >= 1, b <= 16 {
                    beatsPerMeasure = b
                } else if name == "beat-type", let bt = Int(trimmed), bt >= 1, bt <= 16 {
                    beatType = bt
                } else if name == "sign", stack.contains("clef"), (trimmed == "G" || trimmed == "F") {
                    clefSign = trimmed
                } else if name == "per-minute", let bpm = Double(trimmed), bpm >= 30, bpm <= 300 {
                    tempoBPM = Int(bpm.rounded())
                } else if inNote {
                    switch name {
                    case "step":
                        if let first = trimmed.uppercased().first, "CDEFGAB".contains(first) {
                            noteStep = String(first)
                        }
                    case "alter":
                        noteAlter = max(-2, min(2, Int(Double(trimmed) ?? 0)))
                    case "octave":
                        noteOctave = max(0, min(8, Int(trimmed) ?? 4))
                    case "duration":
                        if let d = Double(trimmed), d > 0 { noteDurationDiv = d }
                    case "type":
                        if !trimmed.isEmpty { noteType = trimmed.lowercased() }
                    case "text":
                        if stack.contains("lyric") && !trimmed.isEmpty { noteLyric = trimmed }
                    case "note":
                        if notes.count < 600 {
                            let durBeats = max(0.125, noteDurationDiv / max(1, divisions))
                            let startBeat = noteIsChord ? lastNoteStartBeat : measureCursorBeats
                            let midi = noteIsRest ? -1 : Self.toMIDI(step: noteStep, alter: noteAlter, octave: noteOctave)
                            let inferredType = noteType.isEmpty ? Self.inferType(beats: durBeats) : noteType
                            notes.append(
                                StudioParsedMusicXMLNote(
                                    id: notes.count,
                                    measureIndex: max(0, measureIndex),
                                    startBeat: startBeat,
                                    durationBeats: durBeats,
                                    isRest: noteIsRest,
                                    isChord: noteIsChord,
                                    step: noteStep,
                                    alter: noteAlter,
                                    octave: noteOctave,
                                    midiNote: midi,
                                    noteType: inferredType,
                                    lyric: noteLyric.isEmpty ? nil : noteLyric
                                )
                            )
                            if !noteIsChord {
                                lastNoteStartBeat = measureCursorBeats
                                measureCursorBeats += durBeats
                            }
                        }
                        inNote = false
                    default:
                        break
                    }
                }
            }

            if !stack.isEmpty { stack.removeLast() }
            textBuffer = ""
        }

        func buildScoreIfNonEmpty() -> StudioParsedMusicXMLScore? {
            guard !notes.isEmpty else { return nil }
            let mCount = max(1, (notes.map(\.measureIndex).max() ?? 0) + 1)
            let total = max(
                Double(mCount * beatsPerMeasure),
                notes.map { $0.startBeat + $0.durationBeats }.max() ?? Double(beatsPerMeasure)
            )
            return StudioParsedMusicXMLScore(
                title: title.isEmpty ? fallbackTitle : title,
                composer: composer.isEmpty ? nil : composer,
                clefSign: clefSign,
                fifths: fifths,
                beatsPerMeasure: beatsPerMeasure,
                beatType: beatType,
                tempoBPM: tempoBPM,
                measureCount: mCount,
                totalBeats: total,
                notes: notes
            )
        }

        private static func toMIDI(step: String, alter: Int, octave: Int) -> Int {
            let base: [String: Int] = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11]
            let raw = (octave + 1) * 12 + (base[step] ?? 0) + alter
            return max(12, min(115, raw))
        }

        private static func inferType(beats: Double) -> String {
            if beats >= 3.5 { return "whole" }
            if beats >= 1.75 { return "half" }
            if beats >= 0.85 { return "quarter" }
            if beats >= 0.4 { return "eighth" }
            return "16th"
        }
    }
}

// MARK: - 4. Shared Anki Flashcard Deck Model & Parser (.apkg)

nonisolated struct StudioParsedAnkiCard: Identifiable, Sendable, Hashable {
    let id: Int
    let front: String
    let back: String
    let hint: String?
    let tags: [String]
}

nonisolated struct StudioParsedAnkiDeck: Sendable {
    let deckName: String
    let cards: [StudioParsedAnkiCard]
    let uniqueTags: [String]

    func toCSVText() -> String {
        func csvEscape(_ s: String) -> String {
            let escaped = s.replacingOccurrences(of: "\"", with: "\"\"")
            return "\"\(escaped)\""
        }
        var lines = ["Front,Back,Hint,Tags"]
        for c in cards {
            lines.append([
                csvEscape(c.front),
                csvEscape(c.back),
                csvEscape(c.hint ?? ""),
                csvEscape(c.tags.joined(separator: " "))
            ].joined(separator: ","))
        }
        return lines.joined(separator: "\n")
    }

    static func parse(url: URL, maxCards: Int = 200) -> StudioParsedAnkiDeck? {
        guard let zipData = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        let entries = StudioZIPCentralDirectoryParser.parseEntries(from: zipData, maxEntries: 80)
        guard let dbEntry = entries.first(where: { $0.name == "collection.anki21" })
            ?? entries.first(where: { $0.name == "collection.anki2" }),
              let dbData = StudioAuroraZIPHelper.extractEntry(dbEntry, from: zipData, maxOutputBytes: 24 * 1024 * 1024) else {
            return nil
        }

        let tmpURL = URL.temporaryDirectory.appending(path: "studio-anki-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: tmpURL) }
        guard (try? dbData.write(to: tmpURL, options: .atomic)) != nil else { return nil }

        var db: OpaquePointer?
        guard sqlite3_open_v2(tmpURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return nil
        }
        defer { sqlite3_close(db) }

        var deckName = url.deletingPathExtension().lastPathComponent
        var colStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT decks FROM col LIMIT 1;", -1, &colStmt, nil) == SQLITE_OK, let colStmt {
            defer { sqlite3_finalize(colStmt) }
            if sqlite3_step(colStmt) == SQLITE_ROW, let cStr = sqlite3_column_text(colStmt, 0) {
                let rawJSON = String(cString: cStr)
                if let d = rawJSON.data(using: .utf8),
                   let dict = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] {
                    let names = dict.values.compactMap { ($0 as? [String: Any])?["name"] as? String }
                        .filter { !$0.isEmpty }
                    if let nonDefault = names.first(where: { $0.lowercased() != "default" }) {
                        deckName = nonDefault
                    } else if let first = names.first {
                        deckName = first
                    }
                }
            }
        }

        var cards: [StudioParsedAnkiCard] = []
        var tagSet = Set<String>()
        var noteStmt: OpaquePointer?
        let sql = "SELECT id, flds, tags FROM notes ORDER BY id ASC LIMIT \(max(1, min(maxCards, 500)));"
        if sqlite3_prepare_v2(db, sql, -1, &noteStmt, nil) == SQLITE_OK, let noteStmt {
            defer { sqlite3_finalize(noteStmt) }
            while sqlite3_step(noteStmt) == SQLITE_ROW {
                let fldsRaw = sqlite3_column_text(noteStmt, 1).map { String(cString: $0) } ?? ""
                let tagsRaw = sqlite3_column_text(noteStmt, 2).map { String(cString: $0) } ?? ""
                let parts = fldsRaw.components(separatedBy: "\u{001F}")
                let rawFront = cleanAnkiHTML(parts.first ?? "")
                let rawBack = parts.count >= 2 ? cleanAnkiHTML(parts[1]) : ""
                let rawHint = parts.count >= 3 ? cleanAnkiHTML(parts[2]) : ""

                // Handle Anki cloze deletions `{{c1::answer::hint}}` gracefully
                let (front, back): (String, String) = {
                    if rawFront.contains("{{c") && rawBack.isEmpty {
                        let prompt = rawFront.replacingOccurrences(
                            of: #"\{\{c\d+::([^:}]+)(?:::([^}]+))?\}\}"#,
                            with: "[ … ]",
                            options: .regularExpression
                        )
                        let reveal = rawFront.replacingOccurrences(
                            of: #"\{\{c\d+::([^:}]+)(?:::[^}]+)?\}\}"#,
                            with: "$1",
                            options: .regularExpression
                        )
                        return (prompt, reveal)
                    }
                    return (rawFront, rawBack.isEmpty ? rawFront : rawBack)
                }()

                guard !front.isEmpty else { continue }
                let tags = tagsRaw.split(whereSeparator: \.isWhitespace).map(String.init).filter { !$0.isEmpty }
                for t in tags { tagSet.insert(t) }
                cards.append(
                    StudioParsedAnkiCard(
                        id: cards.count,
                        front: front,
                        back: back,
                        hint: rawHint.isEmpty ? nil : rawHint,
                        tags: tags
                    )
                )
            }
        }

        guard !cards.isEmpty else { return nil }
        return StudioParsedAnkiDeck(
            deckName: deckName,
            cards: cards,
            uniqueTags: tagSet.sorted()
        )
    }

    private static func cleanAnkiHTML(_ raw: String) -> String {
        var s = raw
            .replacingOccurrences(of: #"(?i)<br\s*/?>"#, with: "\n", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)</(div|p|li|tr)>"#, with: "\n", options: .regularExpression)
            .replacingOccurrences(of: #"<style[\s\S]*?</style>"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        let entities: [(String, String)] = [
            ("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'")
        ]
        for (k, v) in entities { s = s.replacingOccurrences(of: k, with: v) }
        return s.replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - 5. Shared Unified Diff Model & Parser (.diff / .patch)

nonisolated enum StudioDiffLineKind: String, Sendable, Hashable {
    case context
    case addition
    case deletion
    case meta
}

nonisolated struct StudioParsedDiffLine: Identifiable, Sendable, Hashable {
    let id: Int
    let kind: StudioDiffLineKind
    let oldLineNumber: Int?
    let newLineNumber: Int?
    let text: String
    /// Character range inside `text` that changed when paired with an adjacent deletion/addition line.
    let highlightStart: Int?
    let highlightLength: Int?
}

nonisolated struct StudioParsedDiffHunk: Identifiable, Sendable {
    let id: Int
    let header: String
    let oldStart: Int
    let newStart: Int
    let lines: [StudioParsedDiffLine]
}

nonisolated struct StudioParsedDiffFile: Identifiable, Sendable {
    let id: Int
    let oldPath: String
    let newPath: String
    let additions: Int
    let deletions: Int
    let hunks: [StudioParsedDiffHunk]

    var displayName: String {
        let candidate = newPath != "/dev/null" ? newPath : oldPath
        return candidate
            .replacingOccurrences(of: #"^[ab]/"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

nonisolated struct StudioParsedUnifiedDiff: Sendable {
    let files: [StudioParsedDiffFile]
    let totalAdditions: Int
    let totalDeletions: Int
    let rawText: String

    static func parse(url: URL) -> StudioParsedUnifiedDiff? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              data.count <= 4 * 1024 * 1024 else { return nil }
        let text = String(decoding: data, as: UTF8.self)
        return parse(text: text, fallbackName: url.deletingPathExtension().lastPathComponent)
    }

    static func parse(text: String, fallbackName: String = "patch") -> StudioParsedUnifiedDiff? {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
        guard !lines.isEmpty else { return nil }

        var files: [StudioParsedDiffFile] = []
        var curOld = fallbackName
        var curNew = fallbackName
        var curHunks: [StudioParsedDiffHunk] = []
        var curHeader: String?
        var curOldLine = 1
        var curNewLine = 1
        var curHunkOldStart = 1
        var curHunkNewStart = 1
        var curLines: [StudioParsedDiffLine] = []
        var curAdds = 0
        var curDels = 0
        var globalLineID = 0

        func flushHunk() {
            guard let hdr = curHeader, !curLines.isEmpty else {
                curLines.removeAll()
                curHeader = nil
                return
            }
            let enriched = computeInlineHighlights(for: curLines)
            curHunks.append(
                StudioParsedDiffHunk(
                    id: curHunks.count,
                    header: hdr,
                    oldStart: curHunkOldStart,
                    newStart: curHunkNewStart,
                    lines: enriched
                )
            )
            curLines.removeAll()
            curHeader = nil
        }

        func flushFile() {
            flushHunk()
            guard !curHunks.isEmpty else { return }
            files.append(
                StudioParsedDiffFile(
                    id: files.count,
                    oldPath: curOld,
                    newPath: curNew,
                    additions: curAdds,
                    deletions: curDels,
                    hunks: curHunks
                )
            )
            curHunks.removeAll()
            curAdds = 0
            curDels = 0
        }

        let hunkRegex = try? NSRegularExpression(pattern: #"^@@\s+-(\d+)(?:,\d+)?\s+\+(\d+)(?:,\d+)?\s+@@"#)

        for rawLine in lines.prefix(6000) {
            if rawLine.hasPrefix("diff --git ") {
                flushFile()
                let parts = rawLine.split(separator: " ")
                if parts.count >= 4 {
                    curOld = String(parts[2])
                    curNew = String(parts[3])
                }
            } else if rawLine.hasPrefix("--- ") {
                if !curHunks.isEmpty { flushFile() }
                curOld = String(rawLine.dropFirst(4)).components(separatedBy: "\t").first ?? fallbackName
            } else if rawLine.hasPrefix("+++ ") {
                curNew = String(rawLine.dropFirst(4)).components(separatedBy: "\t").first ?? fallbackName
            } else if rawLine.hasPrefix("@@") {
                flushHunk()
                curHeader = rawLine
                if let regex = hunkRegex,
                   let match = regex.firstMatch(in: rawLine, range: NSRange(location: 0, length: (rawLine as NSString).length)),
                   match.numberOfRanges >= 3 {
                    let ns = rawLine as NSString
                    curHunkOldStart = Int(ns.substring(with: match.range(at: 1))) ?? 1
                    curHunkNewStart = Int(ns.substring(with: match.range(at: 2))) ?? 1
                } else {
                    curHunkOldStart = 1
                    curHunkNewStart = 1
                }
                curOldLine = curHunkOldStart
                curNewLine = curHunkNewStart
            } else if curHeader != nil {
                globalLineID += 1
                if rawLine.hasPrefix("+") {
                    curAdds += 1
                    curLines.append(StudioParsedDiffLine(id: globalLineID, kind: .addition, oldLineNumber: nil, newLineNumber: curNewLine, text: String(rawLine.dropFirst()), highlightStart: nil, highlightLength: nil))
                    curNewLine += 1
                } else if rawLine.hasPrefix("-") {
                    curDels += 1
                    curLines.append(StudioParsedDiffLine(id: globalLineID, kind: .deletion, oldLineNumber: curOldLine, newLineNumber: nil, text: String(rawLine.dropFirst()), highlightStart: nil, highlightLength: nil))
                    curOldLine += 1
                } else if rawLine.hasPrefix("\\") {
                    curLines.append(StudioParsedDiffLine(id: globalLineID, kind: .meta, oldLineNumber: nil, newLineNumber: nil, text: rawLine, highlightStart: nil, highlightLength: nil))
                } else {
                    let body = rawLine.hasPrefix(" ") ? String(rawLine.dropFirst()) : rawLine
                    curLines.append(StudioParsedDiffLine(id: globalLineID, kind: .context, oldLineNumber: curOldLine, newLineNumber: curNewLine, text: body, highlightStart: nil, highlightLength: nil))
                    curOldLine += 1
                    curNewLine += 1
                }
            }
        }
        flushFile()

        // Fallback for simple headerless +/- diff snippets
        if files.isEmpty {
            var adds = 0
            var dels = 0
            var fallbackLines: [StudioParsedDiffLine] = []
            for (idx, line) in lines.prefix(400).enumerated() {
                if line.hasPrefix("+") {
                    adds += 1
                    fallbackLines.append(StudioParsedDiffLine(id: idx, kind: .addition, oldLineNumber: nil, newLineNumber: idx + 1, text: String(line.dropFirst()), highlightStart: nil, highlightLength: nil))
                } else if line.hasPrefix("-") {
                    dels += 1
                    fallbackLines.append(StudioParsedDiffLine(id: idx, kind: .deletion, oldLineNumber: idx + 1, newLineNumber: nil, text: String(line.dropFirst()), highlightStart: nil, highlightLength: nil))
                } else {
                    fallbackLines.append(StudioParsedDiffLine(id: idx, kind: .context, oldLineNumber: idx + 1, newLineNumber: idx + 1, text: line, highlightStart: nil, highlightLength: nil))
                }
            }
            guard adds > 0 || dels > 0 else { return nil }
            files.append(
                StudioParsedDiffFile(
                    id: 0,
                    oldPath: fallbackName,
                    newPath: fallbackName,
                    additions: adds,
                    deletions: dels,
                    hunks: [StudioParsedDiffHunk(id: 0, header: "@@ -1 +\(1) @@", oldStart: 1, newStart: 1, lines: computeInlineHighlights(for: fallbackLines))]
                )
            )
        }

        let totalA = files.reduce(0) { $0 + $1.additions }
        let totalD = files.reduce(0) { $0 + $1.deletions }
        return StudioParsedUnifiedDiff(files: files, totalAdditions: totalA, totalDeletions: totalD, rawText: text)
    }

    private static func computeInlineHighlights(for lines: [StudioParsedDiffLine]) -> [StudioParsedDiffLine] {
        var result = lines
        var i = 0
        while i < result.count {
            if result[i].kind == .deletion {
                var delEnd = i
                while delEnd < result.count && result[delEnd].kind == .deletion { delEnd += 1 }
                var addEnd = delEnd
                while addEnd < result.count && result[addEnd].kind == .addition { addEnd += 1 }
                let pairCount = min(delEnd - i, addEnd - delEnd)
                if pairCount > 0 {
                    for p in 0..<pairCount {
                        let a = Array(result[i + p].text)
                        let b = Array(result[delEnd + p].text)
                        var prefix = 0
                        while prefix < a.count && prefix < b.count && a[prefix] == b[prefix] { prefix += 1 }
                        var suffix = 0
                        while suffix < (a.count - prefix) && suffix < (b.count - prefix)
                            && a[a.count - 1 - suffix] == b[b.count - 1 - suffix] {
                            suffix += 1
                        }
                        let aLen = a.count - prefix - suffix
                        let bLen = b.count - prefix - suffix
                        if aLen > 0 && aLen < a.count {
                            let d = result[i + p]
                            result[i + p] = StudioParsedDiffLine(id: d.id, kind: d.kind, oldLineNumber: d.oldLineNumber, newLineNumber: d.newLineNumber, text: d.text, highlightStart: prefix, highlightLength: aLen)
                        }
                        if bLen > 0 && bLen < b.count {
                            let ad = result[delEnd + p]
                            result[delEnd + p] = StudioParsedDiffLine(id: ad.id, kind: ad.kind, oldLineNumber: ad.oldLineNumber, newLineNumber: ad.newLineNumber, text: ad.text, highlightStart: prefix, highlightLength: bLen)
                        }
                    }
                }
                i = addEnd
            } else {
                i += 1
            }
        }
        return result
    }
}

// MARK: - 6. Shared Apple Property List (.plist) & Xcode String Catalog (.xcstrings) Model

nonisolated struct StudioParsedPlistNode: Identifiable, Sendable {
    let id: String
    let key: String
    let typeBadge: String // STR, INT, FLT, BOOL, DATE, DATA, ARR, DICT
    let valueSummary: String
    let depth: Int
    let childCount: Int
}

nonisolated struct StudioParsedCatalogLocaleStat: Identifiable, Sendable {
    let id: String // locale code e.g. "ko"
    let translatedCount: Int
    let totalCount: Int
    let needsReviewCount: Int

    var coverage: Double {
        guard totalCount > 0 else { return 1.0 }
        return Double(translatedCount) / Double(totalCount)
    }

    var coveragePercent: Int {
        Int((coverage * 100.0).rounded())
    }
}

nonisolated struct StudioParsedCatalogEntry: Identifiable, Sendable {
    let id: String
    let key: String
    let translatedLocales: Int
    let totalLocales: Int
    let missingLocales: [String]
    let sampleTranslations: [(locale: String, value: String)]
    let hasSpecifierMismatch: Bool
}

nonisolated struct StudioParsedPlistOrCatalog: Sendable {
    enum Kind: Sendable {
        case plist(isBinary: Bool, nodes: [StudioParsedPlistNode], prettyJSON: String, totalKeys: Int)
        case stringCatalog(
            sourceLanguage: String,
            totalKeys: Int,
            missingTotal: Int,
            mismatchCount: Int,
            localeStats: [StudioParsedCatalogLocaleStat],
            sampleEntries: [StudioParsedCatalogEntry]
        )
    }

    let title: String
    let kind: Kind

    static func parse(url: URL) -> StudioParsedPlistOrCatalog? {
        let ext = url.pathExtension.lowercased()
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              data.count <= 24 * 1024 * 1024 else { return nil }
        let title = url.lastPathComponent

        if ext == "xcstrings" {
            return parseStringCatalog(data: data, title: title)
        }
        return parsePlist(data: data, title: title)
    }

    static func parsePlist(data: Data, title: String) -> StudioParsedPlistOrCatalog? {
        var fmt: PropertyListSerialization.PropertyListFormat = .xml
        guard let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: &fmt) else {
            return nil
        }
        var nodes: [StudioParsedPlistNode] = []
        var totalKeys = 0
        let isoFmt = ISO8601DateFormatter()

        func walk(_ value: Any, key: String, path: String, depth: Int) {
            totalKeys += 1
            guard nodes.count < 240 else { return }
            if let dict = value as? [String: Any] {
                nodes.append(StudioParsedPlistNode(id: path, key: key, typeBadge: "DICT", valueSummary: "\(dict.count) keys", depth: depth, childCount: dict.count))
                for k in dict.keys.sorted().prefix(80) {
                    if let child = dict[k] {
                        walk(child, key: k, path: "\(path).\(k)", depth: depth + 1)
                    }
                }
            } else if let arr = value as? [Any] {
                nodes.append(StudioParsedPlistNode(id: path, key: key, typeBadge: "ARR", valueSummary: "\(arr.count) items", depth: depth, childCount: arr.count))
                for (i, child) in arr.prefix(40).enumerated() {
                    walk(child, key: "[\(i)]", path: "\(path)[\(i)]", depth: depth + 1)
                }
            } else if let str = value as? String {
                let clean = str.replacingOccurrences(of: "\n", with: " ")
                nodes.append(StudioParsedPlistNode(id: path, key: key, typeBadge: "STR", valueSummary: String(clean.prefix(160)), depth: depth, childCount: 0))
            } else if let date = value as? Date {
                nodes.append(StudioParsedPlistNode(id: path, key: key, typeBadge: "DATE", valueSummary: isoFmt.string(from: date), depth: depth, childCount: 0))
            } else if let bin = value as? Data {
                nodes.append(StudioParsedPlistNode(id: path, key: key, typeBadge: "DATA", valueSummary: "\(bin.count) bytes · \(bin.prefix(8).map { String(format: "%02X", $0) }.joined(separator: " "))", depth: depth, childCount: 0))
            } else if let num = value as? NSNumber {
                if CFGetTypeID(num) == CFBooleanGetTypeID() {
                    nodes.append(StudioParsedPlistNode(id: path, key: key, typeBadge: "BOOL", valueSummary: num.boolValue ? "true" : "false", depth: depth, childCount: 0))
                } else if CFNumberIsFloatType(num) {
                    nodes.append(StudioParsedPlistNode(id: path, key: key, typeBadge: "FLT", valueSummary: num.stringValue, depth: depth, childCount: 0))
                } else {
                    nodes.append(StudioParsedPlistNode(id: path, key: key, typeBadge: "INT", valueSummary: num.stringValue, depth: depth, childCount: 0))
                }
            }
        }

        if let rootDict = obj as? [String: Any] {
            for k in rootDict.keys.sorted() {
                if let child = rootDict[k] {
                    walk(child, key: k, path: k, depth: 0)
                }
            }
        } else {
            walk(obj, key: "Root", path: "Root", depth: 0)
        }

        let jsonReady = makeJSONSafe(obj, isoFormatter: isoFmt)
        let prettyJSON: String = {
            if let d = try? JSONSerialization.data(withJSONObject: jsonReady, options: [.prettyPrinted, .sortedKeys]),
               let s = String(data: d, encoding: .utf8) {
                return s
            }
            return "{}"
        }()

        return StudioParsedPlistOrCatalog(
            title: title,
            kind: .plist(isBinary: fmt == .binary, nodes: nodes, prettyJSON: prettyJSON, totalKeys: totalKeys)
        )
    }

    static func makeJSONSafe(_ value: Any, isoFormatter: ISO8601DateFormatter) -> Any {
        if let dict = value as? [String: Any] {
            var out: [String: Any] = [:]
            for (k, v) in dict { out[k] = makeJSONSafe(v, isoFormatter: isoFormatter) }
            return out
        }
        if let arr = value as? [Any] {
            return arr.map { makeJSONSafe($0, isoFormatter: isoFormatter) }
        }
        if let date = value as? Date {
            return isoFormatter.string(from: date)
        }
        if let data = value as? Data {
            return data.base64EncodedString()
        }
        if let num = value as? NSNumber {
            return num
        }
        if let str = value as? String {
            return str
        }
        return String(describing: value)
    }

    static func parseStringCatalog(data: Data, title: String) -> StudioParsedPlistOrCatalog? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let strings = root["strings"] as? [String: Any] else {
            return nil
        }
        let sourceLang = (root["sourceLanguage"] as? String) ?? "en"
        var allLocales = Set<String>([sourceLang])
        for (_, rawVal) in strings {
            guard let entry = rawVal as? [String: Any],
                  let locs = entry["localizations"] as? [String: Any] else { continue }
            for k in locs.keys { allLocales.insert(k) }
        }
        let sortedLocales = allLocales.sorted()

        var translatedCounts: [String: Int] = [:]
        var reviewCounts: [String: Int] = [:]
        var translatableKeyCount = 0
        var missingTotal = 0
        var mismatchCount = 0
        var missingEntries: [StudioParsedCatalogEntry] = []
        var translatedEntries: [StudioParsedCatalogEntry] = []

        let specRegex = try? NSRegularExpression(pattern: #"%(\d+\$)?[-+#0 ]*(\d+)?(\.\d+)?(ll|l|h)?[@dDuUxXoOfeEgGcCsSpaAf]"#)
        func specSignature(_ s: String) -> [String] {
            guard let specRegex else { return [] }
            let ns = s as NSString
            return specRegex.matches(in: s, range: NSRange(location: 0, length: ns.length))
                .map { ns.substring(with: $0.range) }
                .sorted()
        }

        for key in strings.keys.sorted() {
            guard !key.isEmpty, let entry = strings[key] as? [String: Any] else { continue }
            if (entry["shouldTranslate"] as? Bool) == false { continue }
            translatableKeyCount += 1
            let locs = (entry["localizations"] as? [String: Any]) ?? [:]
            let baseSpecs = specSignature(key)

            var missingForKey: [String] = []
            var samples: [(String, String)] = []
            var hasMismatch = false
            var okCount = 0

            for loc in sortedLocales {
                if loc == sourceLang {
                    let srcVal = ((locs[loc] as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String ?? key
                    translatedCounts[loc, default: 0] += 1
                    okCount += 1
                    if samples.count < 5 { samples.append((loc, srcVal)) }
                    continue
                }
                if let locObj = locs[loc] as? [String: Any] {
                    if let unit = locObj["stringUnit"] as? [String: Any],
                       let val = unit["value"] as? String, !val.isEmpty {
                        let state = (unit["state"] as? String) ?? "translated"
                        if state == "needs_review" {
                            reviewCounts[loc, default: 0] += 1
                        }
                        translatedCounts[loc, default: 0] += 1
                        okCount += 1
                        if samples.count < 5 { samples.append((loc, val)) }
                        if !baseSpecs.isEmpty && specSignature(val).count != baseSpecs.count {
                            hasMismatch = true
                        }
                    } else if locObj["variations"] != nil {
                        translatedCounts[loc, default: 0] += 1
                        okCount += 1
                    } else {
                        missingForKey.append(loc)
                        missingTotal += 1
                    }
                } else {
                    missingForKey.append(loc)
                    missingTotal += 1
                }
            }

            if hasMismatch { mismatchCount += 1 }
            if !missingForKey.isEmpty || hasMismatch {
                if missingEntries.count < 80 {
                    missingEntries.append(
                        StudioParsedCatalogEntry(
                            id: key,
                            key: key,
                            translatedLocales: okCount,
                            totalLocales: sortedLocales.count,
                            missingLocales: missingForKey,
                            sampleTranslations: samples,
                            hasSpecifierMismatch: hasMismatch
                        )
                    )
                }
            } else if translatedEntries.count < 80 {
                translatedEntries.append(
                    StudioParsedCatalogEntry(
                        id: key,
                        key: key,
                        translatedLocales: okCount,
                        totalLocales: sortedLocales.count,
                        missingLocales: [],
                        sampleTranslations: samples,
                        hasSpecifierMismatch: false
                    )
                )
            }
        }

        let stats = sortedLocales.map { loc in
            StudioParsedCatalogLocaleStat(
                id: loc,
                translatedCount: translatedCounts[loc, default: 0],
                totalCount: translatableKeyCount,
                needsReviewCount: reviewCounts[loc, default: 0]
            )
        }
        let combinedEntries = missingEntries + translatedEntries
        return StudioParsedPlistOrCatalog(
            title: title,
            kind: .stringCatalog(
                sourceLanguage: sourceLang,
                totalKeys: translatableKeyCount,
                missingTotal: missingTotal,
                mismatchCount: mismatchCount,
                localeStats: stats,
                sampleEntries: combinedEntries
            )
        )
    }
}

// MARK: - Aurora On-Device Engine Implementations

nonisolated enum StudioAuroraAppleEngines {
    private static let sharedCIContext: CIContext = {
        let colorSpace = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        return CIContext(options: [
            .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3) ?? colorSpace,
            .outputColorSpace: colorSpace,
            .useSoftwareRenderer: false
        ])
    }()

    // MARK: Engine 1 — Camera RAW Film Lab (CIRAWFilter Metal Pipeline)

    static func developCameraRAW(
        _ file: IntentFile,
        preset: String = "natural",
        exposureEV: Double = 0.0,
        outputFormat: String = "heic",
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, cameraModel: String, presetLabel: String, appliedEV: Double, dimensions: String) {
        onSubProgress?(0.10)
        let extFallback = URL(filePath: file.filename).pathExtension.isEmpty ? "dng" : URL(filePath: file.filename).pathExtension
        let src = try materialize(file, fallbackExtension: extFallback)
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let normalizedPreset = preset.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let clampedEV = min(max(exposureEV, -3.0), 3.0)
        let optical = StudioImageOpticalInfo.probeOpticalSignals(url: src.url)
        let cameraLabel = optical.cameraModel ?? URL(filePath: file.filename).pathExtension.uppercased()

        onSubProgress?(0.28)
        var ciImage: CIImage?
        var presetDisplay = String(localized: "Natural P3")

        SecurityScopedResourceAccess.withAccess(to: src.url) {
            if let rawFilter = CIRAWFilter(imageURL: src.url) {
                rawFilter.isGamutMappingEnabled = true
                rawFilter.scaleFactor = 1.0
                var ev = Float(clampedEV)

                switch normalizedPreset {
                case "vivid", "punchy", "chrome":
                    presetDisplay = String(localized: "Vivid Chrome")
                    rawFilter.boostAmount = 0.85
                    rawFilter.shadowBias = 0.22
                    rawFilter.sharpnessAmount = 0.55
                    rawFilter.luminanceNoiseReductionAmount = 0.18
                    ev += 0.15
                case "hdr", "hdrrecover", "recover", "dynamic":
                    presetDisplay = String(localized: "HDR Highlight Recovery")
                    rawFilter.boostAmount = 0.45
                    rawFilter.shadowBias = 0.55
                    rawFilter.extendedDynamicRangeAmount = 1.0
                    rawFilter.luminanceNoiseReductionAmount = 0.25
                    rawFilter.colorNoiseReductionAmount = 0.35
                case "warm", "filmic", "filmicwarm", "gold", "portra":
                    presetDisplay = String(localized: "Filmic Warm")
                    rawFilter.boostAmount = 0.65
                    rawFilter.shadowBias = 0.28
                    rawFilter.neutralTemperature = min(max(rawFilter.neutralTemperature + 650, 2500), 10000)
                    rawFilter.luminanceNoiseReductionAmount = 0.15
                case "mono", "bw", "editorialmono", "noir", "monochrome":
                    presetDisplay = String(localized: "Editorial Monochrome")
                    rawFilter.boostAmount = 0.78
                    rawFilter.shadowBias = -0.10
                    rawFilter.sharpnessAmount = 0.62
                    rawFilter.luminanceNoiseReductionAmount = 0.12
                case "highkey", "airy", "bright":
                    presetDisplay = String(localized: "Airy High-Key")
                    rawFilter.boostAmount = 0.55
                    rawFilter.shadowBias = 0.48
                    ev += 0.45
                default:
                    presetDisplay = String(localized: "Natural P3")
                    rawFilter.boostAmount = 0.65
                    rawFilter.shadowBias = 0.16
                    rawFilter.luminanceNoiseReductionAmount = 0.20
                    rawFilter.colorNoiseReductionAmount = 0.28
                    rawFilter.sharpnessAmount = 0.42
                }
                rawFilter.exposure = ev
                ciImage = rawFilter.outputImage
            } else {
                // Graceful fallback for non-Bayer DNG or HDR HEIC photos
                ciImage = CIImage(contentsOf: src.url, options: [.applyOrientationProperty: true])
                if let base = ciImage, abs(clampedEV) > 0.01, let exp = CIFilter(name: "CIExposureAdjust") {
                    exp.setValue(base, forKey: kCIInputImageKey)
                    exp.setValue(clampedEV, forKey: kCIInputEVKey)
                    ciImage = exp.outputImage ?? base
                }
            }
        }

        guard var developed = ciImage else { throw StudioAuroraEngineError.rawDecodeFailed }
        onSubProgress?(0.58)

        // Apply subtle finishing film curve per preset
        switch normalizedPreset {
        case "vivid", "punchy", "chrome":
            if let vib = CIFilter(name: "CIVibrance") {
                vib.setValue(developed, forKey: kCIInputImageKey)
                vib.setValue(0.32, forKey: "inputAmount")
                developed = vib.outputImage ?? developed
            }
        case "hdr", "hdrrecover", "recover", "dynamic":
            if let hl = CIFilter(name: "CIHighlightShadowAdjust") {
                hl.setValue(developed, forKey: kCIInputImageKey)
                hl.setValue(0.42, forKey: "inputHighlightAmount")
                hl.setValue(0.45, forKey: "inputShadowAmount")
                developed = hl.outputImage ?? developed
            }
        case "warm", "filmic", "filmicwarm", "gold", "portra":
            if let curve = CIFilter(name: "CIToneCurve") {
                curve.setValue(developed, forKey: kCIInputImageKey)
                curve.setValue(CIVector(x: 0.0, y: 0.03), forKey: "inputPoint0")
                curve.setValue(CIVector(x: 0.25, y: 0.24), forKey: "inputPoint1")
                curve.setValue(CIVector(x: 0.50, y: 0.52), forKey: "inputPoint2")
                curve.setValue(CIVector(x: 0.75, y: 0.78), forKey: "inputPoint3")
                curve.setValue(CIVector(x: 1.0, y: 0.97), forKey: "inputPoint4")
                developed = curve.outputImage ?? developed
            }
        case "mono", "bw", "editorialmono", "noir", "monochrome":
            if let noir = CIFilter(name: "CIPhotoEffectNoir") {
                noir.setValue(developed, forKey: kCIInputImageKey)
                developed = noir.outputImage ?? developed
            }
        default:
            break
        }

        let extent = developed.extent.integral
        guard extent.width >= 16, extent.height >= 16 else { throw StudioAuroraEngineError.rawDecodeFailed }
        let p3 = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        guard let cgOut = sharedCIContext.createCGImage(developed, from: extent, format: .RGBA16, colorSpace: p3) else {
            throw StudioAuroraEngineError.rawDecodeFailed
        }
        onSubProgress?(0.82)

        let fmt = outputFormat.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let targetExt: String
        let utType: UTType
        switch fmt {
        case "png":
            targetExt = "png"; utType = .png
        case "jpg", "jpeg":
            targetExt = "jpg"; utType = .jpeg
        case "tif", "tiff":
            targetExt = "tiff"; utType = .tiff
        default:
            targetExt = "heic"; utType = .heic
        }

        let dir = try studioOutputDirectory()
        let stem = safeStem(from: file.filename, fallback: "RAW-Developed")
        let slug = normalizedPreset.isEmpty ? "natural" : normalizedPreset
        let outFilename = "\(stem)-\(slug).\(targetExt)"
        let outURL = dir.appending(path: outFilename)
        try? FileManager.default.removeItem(at: outURL)

        guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, utType.identifier as CFString, 1, nil) else {
            throw StudioAuroraEngineError.rawDecodeFailed
        }
        let destOpts: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.93
        ]
        CGImageDestinationAddImage(dest, cgOut, destOpts as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw StudioAuroraEngineError.rawDecodeFailed
        }

        onSubProgress?(1.0)
        return (
            output: makeOutputFile(url: outURL, filename: outFilename),
            cameraModel: cameraLabel,
            presetLabel: presetDisplay,
            appliedEV: clampedEV,
            dimensions: "\(cgOut.width)×\(cgOut.height)"
        )
    }

    // MARK: Engine 2 — Apple Wallet Pass Studio (.pkpass)

    static func createWalletPassPKPass(
        _ files: [IntentFile],
        styleHint: String? = nil,
        titleHint: String? = nil,
        promptContext: String? = nil,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, parsed: StudioParsedWalletPass, summaryText: String) {
        onSubProgress?(0.10)

        // If the user attached an existing .pkpass, copy/inspect cleanly
        if let existing = files.first(where: { URL(filePath: $0.filename).pathExtension.lowercased() == "pkpass" }) {
            let mat = try materialize(existing, fallbackExtension: "pkpass")
            defer { if mat.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: mat.url) } }
            guard let parsed = StudioParsedWalletPass.parse(url: mat.url) else {
                throw StudioAuroraEngineError.walletPassParseFailed
            }
            let dir = try studioOutputDirectory()
            let outURL = dir.appending(path: "\(safeStem(from: existing.filename, fallback: "WalletPass")).pkpass")
            try? FileManager.default.removeItem(at: outURL)
            try FileManager.default.copyItem(at: mat.url, to: outURL)
            onSubProgress?(1.0)
            let summary = formatWalletSummary(parsed)
            return (makeOutputFile(url: outURL, filename: outURL.lastPathComponent), parsed, summary)
        }

        // Gather OCR text, barcodes, and dominant color from attached media/PDF/text
        var gatheredTextParts: [String] = []
        var detectedBarcode: StudioWalletPassBarcode?
        var sampledImage: CGImage?

        if let promptContext, !promptContext.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            gatheredTextParts.append("User request: \(promptContext)")
        }

        for file in files.prefix(3) {
            let ext = URL(filePath: file.filename).pathExtension.lowercased()
            let mat = try materialize(file, fallbackExtension: ext.isEmpty ? "dat" : ext)
            defer { if mat.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: mat.url) } }

            if ["png", "jpg", "jpeg", "heic", "heif", "webp", "tiff", "tif"].contains(ext) {
                if let cg = loadOrientedCGImage(from: mat.url) {
                    if sampledImage == nil { sampledImage = cg }
                    if detectedBarcode == nil {
                        detectedBarcode = await detectFirstBarcode(in: cg)
                    }
                    let ocr = await recognizeText(in: cg)
                    if !ocr.isEmpty { gatheredTextParts.append(ocr) }
                }
            } else if ext == "pdf" {
                if let pdf = PDFDocument(url: mat.url) {
                    var pdfText = ""
                    for i in 0..<min(pdf.pageCount, 3) {
                        if let page = pdf.page(at: i) {
                            if let s = page.string { pdfText += s + "\n" }
                            if i == 0 && (detectedBarcode == nil || sampledImage == nil) {
                                let thumb = renderPDFPage(page, maxSide: 1400)
                                if let thumb {
                                    if sampledImage == nil { sampledImage = thumb }
                                    if detectedBarcode == nil { detectedBarcode = await detectFirstBarcode(in: thumb) }
                                    if pdfText.trimmingCharacters(in: .whitespacesAndNewlines).count < 20 {
                                        pdfText += await recognizeText(in: thumb)
                                    }
                                }
                            }
                        }
                    }
                    if !pdfText.isEmpty { gatheredTextParts.append(pdfText) }
                }
            } else if let data = try? Data(contentsOf: mat.url, options: .mappedIfSafe), data.count <= 2 * 1024 * 1024 {
                let text = String(decoding: data, as: UTF8.self)
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    gatheredTextParts.append(String(text.prefix(4000)))
                }
            }
        }
        onSubProgress?(0.40)

        let combinedSource = gatheredTextParts.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let sourceSlice = String(combinedSource.prefix(3200))

        // Build pass specification using FoundationModels when available, with deterministic fallback
        var styleStr = (styleHint ?? "").lowercased()
        var orgName = titleHint?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var logoText = orgName
        var passDesc = orgName.isEmpty ? "Studio Wallet Pass" : orgName
        var headerFields: [[String: Any]] = []
        var primaryFields: [[String: Any]] = []
        var secondaryFields: [[String: Any]] = []
        var auxiliaryFields: [[String: Any]] = []
        var backFields: [[String: Any]] = []
        var bgRGB = sampledImage.map { sampleRichDarkBrandRGB(from: $0) } ?? StudioRGBTuple(r: 0.09, g: 0.15, b: 0.28)
        var barcode = detectedBarcode

        func splitFieldPair(_ raw: String, keyPrefix: String, idx: Int) -> [String: Any]? {
            let parts = raw.components(separatedBy: "::")
            guard parts.count >= 2 else { return nil }
            let lbl = parts[0].trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let val = parts.dropFirst().joined(separator: ":").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !val.isEmpty else { return nil }
            return ["key": "\(keyPrefix)_\(idx)", "label": lbl, "value": val]
        }

        #if canImport(FoundationModels)
        if !sourceSlice.isEmpty, SystemLanguageModel.default.isAvailable {
            let langName = activeLocalizedLanguageName()
            let instructions = """
            You are an Apple Wallet PassKit architect. Extract real ticket, boarding pass, coupon, event, membership, or calendar details from the provided text into structured pass fields. Never invent fake flight numbers or codes not present in the source; if a field is absent leave it empty. Match the user's language (\(langName)) for labels where natural.
            """
            let styleGuidance = styleStr.isEmpty ? "Infer the most accurate pass style." : "Use style '\(styleStr)'."
            let userPrompt = "\(styleGuidance)\n\nSOURCE CONTENT:\n\(sourceSlice)"
            let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(instructions: instructions)
            if let resp = try? await session.respond(to: userPrompt, generating: GenerableWalletPassSpec.self) {
                let spec = resp.content
                if styleStr.isEmpty { styleStr = spec.style }
                if !spec.organizationName.isEmpty { orgName = spec.organizationName }
                if !spec.logoText.isEmpty { logoText = spec.logoText }
                if !spec.passDescription.isEmpty { passDesc = spec.passDescription }
                if !spec.headerValue.isEmpty {
                    headerFields.append(["key": "hdr_0", "label": spec.headerLabel.uppercased(), "value": spec.headerValue])
                }
                if !spec.primaryValue.isEmpty {
                    primaryFields.append(["key": "pri_0", "label": spec.primaryLabel.uppercased(), "value": spec.primaryValue])
                }
                if !spec.primarySecondValue.isEmpty {
                    primaryFields.append(["key": "pri_1", "label": spec.primarySecondLabel.uppercased(), "value": spec.primarySecondValue])
                }
                secondaryFields = spec.secondaryFields.prefix(3).enumerated().compactMap { splitFieldPair($0.element, keyPrefix: "sec", idx: $0.offset) }
                auxiliaryFields = spec.auxiliaryFields.prefix(3).enumerated().compactMap { splitFieldPair($0.element, keyPrefix: "aux", idx: $0.offset) }
                backFields = spec.backFields.prefix(5).enumerated().compactMap { splitFieldPair($0.element, keyPrefix: "back", idx: $0.offset) }
                if let parsedHex = StudioParsedWalletPass.parseCSSColor(spec.backgroundHex) {
                    // Keep luminance rich enough for white foreground contrast
                    let lum = parsedHex.r * 0.299 + parsedHex.g * 0.587 + parsedHex.b * 0.114
                    if lum < 0.58 { bgRGB = parsedHex }
                }
                if barcode == nil, !spec.barcodePayload.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    barcode = StudioWalletPassBarcode(message: spec.barcodePayload.trimmingCharacters(in: .whitespacesAndNewlines), format: "PKBarcodeFormatQR", altText: spec.barcodePayload.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
        }
        #endif

        // Deterministic enrichment fallback when FoundationModels is unavailable or sparse
        let resolvedStyle: StudioWalletPassStyle = {
            let combinedLower = (styleStr + " " + sourceSlice).lowercased()
            if styleStr == "boardingpass" || combinedLower.contains("boarding") || combinedLower.contains("flight") || combinedLower.contains("탑승권") || combinedLower.contains("항공") || combinedLower.contains("搭乗券") || combinedLower.contains("登机牌") {
                return .boardingPass
            }
            if styleStr == "coupon" || combinedLower.contains("coupon") || combinedLower.contains("voucher") || combinedLower.contains("discount") || combinedLower.contains("쿠폰") || combinedLower.contains("할인") || combinedLower.contains("クーポン") {
                return .coupon
            }
            if styleStr == "storecard" || combinedLower.contains("member") || combinedLower.contains("loyalty") || combinedLower.contains("멤버십") || combinedLower.contains("회원") {
                return .storeCard
            }
            if styleStr == "eventticket" || combinedLower.contains("ticket") || combinedLower.contains("concert") || combinedLower.contains("seat") || combinedLower.contains("티켓") || combinedLower.contains("공연") || combinedLower.contains("예매") || combinedLower.contains("begin:vevent") {
                return .eventTicket
            }
            return .generic
        }()

        let nonEmptyLines = sourceSlice
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("User request:") }

        // Parse .ics VEVENT fields cleanly if present
        if sourceSlice.contains("BEGIN:VEVENT") {
            func icsVal(_ key: String) -> String? {
                for line in nonEmptyLines {
                    if line.uppercased().hasPrefix(key + ":") || line.uppercased().hasPrefix(key + ";") {
                        return line.components(separatedBy: ":").dropFirst().joined(separator: ":")
                            .replacingOccurrences(of: "\\,", with: ",")
                            .replacingOccurrences(of: "\\n", with: " ")
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }
                return nil
            }
            if primaryFields.isEmpty, let summary = icsVal("SUMMARY") {
                primaryFields.append(["key": "pri_0", "label": "EVENT", "value": summary])
                if orgName.isEmpty { orgName = summary }
            }
            if secondaryFields.isEmpty, let loc = icsVal("LOCATION"), !loc.isEmpty {
                secondaryFields.append(["key": "sec_0", "label": "LOCATION", "value": loc])
            }
            if headerFields.isEmpty, let dt = icsVal("DTSTART"), dt.count >= 8 {
                let formatted = "\(dt.prefix(4))-\(dt.dropFirst(4).prefix(2))-\(dt.dropFirst(6).prefix(2))"
                headerFields.append(["key": "hdr_0", "label": "DATE", "value": formatted])
            }
        }

        if orgName.isEmpty {
            orgName = files.first.map { URL(filePath: $0.filename).deletingPathExtension().lastPathComponent } ?? resolvedStyle.displayLabel
        }
        if logoText.isEmpty { logoText = orgName }
        if passDesc.isEmpty { passDesc = orgName }
        if primaryFields.isEmpty {
            let hero = nonEmptyLines.first.map { String($0.prefix(38)) } ?? orgName
            primaryFields.append(["key": "pri_0", "label": resolvedStyle.displayLabel.uppercased(), "value": hero])
        }
        if secondaryFields.isEmpty && nonEmptyLines.count >= 2 {
            for (idx, line) in nonEmptyLines.dropFirst().prefix(2).enumerated() {
                secondaryFields.append(["key": "sec_\(idx)", "label": idx == 0 ? "DETAIL" : "INFO", "value": String(line.prefix(42))])
            }
        }
        if backFields.isEmpty {
            let excerpt = String(sourceSlice.prefix(480))
            if !excerpt.isEmpty {
                backFields.append(["key": "back_notes", "label": "EXTRACTED DETAILS", "value": excerpt])
            }
        }
        backFields.append([
            "key": "back_studio",
            "label": "GENERATED BY",
            "value": "MyConverter Studio (Unsigned PassKit draft bundle — ready for Pass Type ID certificate signing)"
        ])

        let serial = "MC-\(UUID().uuidString.prefix(10).uppercased())"
        if barcode == nil {
            barcode = StudioWalletPassBarcode(message: serial, format: "PKBarcodeFormatQR", altText: serial)
        }
        onSubProgress?(0.68)

        let bgCSS = String(format: "rgb(%d, %d, %d)", Int((bgRGB.r * 255).rounded()), Int((bgRGB.g * 255).rounded()), Int((bgRGB.b * 255).rounded()))
        let lblRGB = StudioRGBTuple(
            r: min(1, bgRGB.r * 0.4 + 0.62),
            g: min(1, bgRGB.g * 0.4 + 0.68),
            b: min(1, bgRGB.b * 0.4 + 0.78)
        )
        let lblCSS = String(format: "rgb(%d, %d, %d)", Int((lblRGB.r * 255).rounded()), Int((lblRGB.g * 255).rounded()), Int((lblRGB.b * 255).rounded()))

        var styleBody: [String: Any] = [
            "headerFields": headerFields,
            "primaryFields": primaryFields,
            "secondaryFields": secondaryFields,
            "auxiliaryFields": auxiliaryFields,
            "backFields": backFields
        ]
        if resolvedStyle == .boardingPass {
            styleBody["transitType"] = "PKTransitTypeAir"
        }

        var passJSON: [String: Any] = [
            "formatVersion": 1,
            "passTypeIdentifier": "pass.com.myconverter.studio.draft",
            "teamIdentifier": "STUDIO0000",
            "serialNumber": serial,
            "organizationName": orgName,
            "description": passDesc,
            "logoText": logoText,
            "backgroundColor": bgCSS,
            "foregroundColor": "rgb(255, 255, 255)",
            "labelColor": lblCSS,
            resolvedStyle.rawValue: styleBody
        ]
        if let barcode {
            let bcObj: [String: Any] = [
                "message": barcode.message,
                "format": barcode.format,
                "messageEncoding": "iso-8859-1",
                "altText": barcode.altText ?? barcode.message
            ]
            passJSON["barcode"] = bcObj
            passJSON["barcodes"] = [bcObj]
        }

        let passData = try JSONSerialization.data(withJSONObject: passJSON, options: [.prettyPrinted, .sortedKeys])
        let icon1x = renderPassIconPNG(size: 58, rgb: bgRGB, initial: String(orgName.prefix(1)).uppercased())
        let icon2x = renderPassIconPNG(size: 116, rgb: bgRGB, initial: String(orgName.prefix(1)).uppercased())

        var rawEntries: [(String, Data)] = [
            ("pass.json", passData),
            ("icon.png", icon1x),
            ("icon@2x.png", icon2x),
            ("logo.png", icon1x),
            ("logo@2x.png", icon2x)
        ]
        if let sampledImage, resolvedStyle == .eventTicket || resolvedStyle == .coupon || resolvedStyle == .storeCard {
            if let strip = renderPassStripPNG(from: sampledImage, width: 750, height: 246) {
                rawEntries.append(("strip@2x.png", strip))
            }
        }

        // Apple PassKit manifest.json uses SHA-1 hex hashes of every bundled file
        var manifest: [String: String] = [:]
        for (path, data) in rawEntries {
            let digest = Insecure.SHA1.hash(data: data)
            manifest[path] = digest.map { String(format: "%02x", $0) }.joined()
        }
        let manifestData = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
        rawEntries.append(("manifest.json", manifestData))

        let zipBytes = StudioAuroraZIPHelper.buildZIP(
            entries: rawEntries.map { ($0.0, $0.1, false) }
        )

        let dir = try studioOutputDirectory()
        let stem = safeStem(from: orgName, fallback: "WalletPass")
        let outFilename = "\(stem).pkpass"
        let outURL = dir.appending(path: outFilename)
        try? FileManager.default.removeItem(at: outURL)
        try zipBytes.write(to: outURL, options: .atomic)

        guard let parsed = StudioParsedWalletPass.parse(zipData: zipBytes) else {
            throw StudioAuroraEngineError.walletPassBuildFailed
        }
        onSubProgress?(1.0)
        return (makeOutputFile(url: outURL, filename: outFilename), parsed, formatWalletSummary(parsed))
    }

    private static func formatWalletSummary(_ pass: StudioParsedWalletPass) -> String {
        let signNote = pass.isSigned
            ? String(localized: "Signed Apple Wallet pass")
            : String(localized: "Unsigned PassKit draft bundle (manifest SHA-1 verified)")
        let bcNote = pass.barcode.map { "\($0.shortFormatName): \($0.message)" } ?? String(localized: "No barcode")
        return "\(pass.organizationName) · \(pass.style.displayLabel) · \(signNote) · \(bcNote)"
    }

    // MARK: Engine 3 — MusicXML 4.0 Sheet Music Transcriber (.musicxml)

    static func generateMusicXMLScore(
        _ files: [IntentFile],
        titleHint: String? = nil,
        transposeSemitones: Int = 0,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, score: StudioParsedMusicXMLScore) {
        onSubProgress?(0.08)
        guard let first = files.first else { throw StudioAuroraEngineError.unsupportedInput }
        let ext = URL(filePath: first.filename).pathExtension.lowercased()
        let clampedTranspose = max(-12, min(12, transposeSemitones))

        let parsedMIDI: StudioParsedMIDIFile
        let baseTitle = titleHint?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? titleHint!.trimmingCharacters(in: .whitespacesAndNewlines)
            : URL(filePath: first.filename).deletingPathExtension().lastPathComponent

        if ext == "musicxml" || ext == "mxl" {
            let mat = try materialize(first, fallbackExtension: ext)
            defer { if mat.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: mat.url) } }
            guard let existing = StudioParsedMusicXMLScore.parse(url: mat.url) else {
                throw StudioAuroraEngineError.musicXMLGenerationFailed
            }
            let bpm = max(40, existing.tempoBPM)
            let secPerBeat = 60.0 / Double(bpm)
            let midiNotes: [StudioParsedMIDINote] = existing.notes.enumerated().compactMap { idx, n in
                guard !n.isRest, n.midiNote >= 0 else { return nil }
                return StudioParsedMIDINote(
                    id: idx,
                    noteNumber: max(24, min(108, n.midiNote + clampedTranspose)),
                    velocity: 88,
                    startSeconds: n.startBeat * secPerBeat,
                    durationSeconds: max(0.08, n.durationBeats * secPerBeat),
                    trackIndex: 0
                )
            }
            guard !midiNotes.isEmpty else { throw StudioAuroraEngineError.musicXMLGenerationFailed }
            parsedMIDI = StudioParsedMIDIFile(
                title: existing.title,
                bpm: bpm,
                keySignature: existing.keyName,
                durationSeconds: existing.durationSeconds,
                minNote: midiNotes.map(\.noteNumber).min() ?? 60,
                maxNote: midiNotes.map(\.noteNumber).max() ?? 72,
                trackCount: 1,
                notes: midiNotes,
                chordProgression: []
            )
            onSubProgress?(0.55)
        } else if ext == "mid" || ext == "midi" {
            let mat = try materialize(first, fallbackExtension: "mid")
            defer { if mat.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: mat.url) } }
            guard let midi = StudioParsedMIDIFile.parse(url: mat.url), !midi.notes.isEmpty else {
                throw StudioAuroraEngineError.musicXMLGenerationFailed
            }
            parsedMIDI = midi
            onSubProgress?(0.50)
        } else {
            // Reuse StudioQuantumAppleEngines pitch-detection pipeline on audio/video!
            let transcribed = try await StudioQuantumAppleEngines.transcribeAudioToMIDI(
                files,
                maxDurationSeconds: 60.0,
                onSubProgress: { p in onSubProgress?(0.10 + p * 0.55) }
            )
            defer { try? FileManager.default.removeItem(at: transcribed.output.url) }
            guard let midi = StudioParsedMIDIFile.parse(url: transcribed.output.url), !midi.notes.isEmpty else {
                throw StudioAuroraEngineError.musicXMLGenerationFailed
            }
            parsedMIDI = midi
        }

        // Transpose if needed (skip double-transpose for musicxml branch)
        let workingNotes: [StudioParsedMIDINote] = (ext == "musicxml" || ext == "mxl" || clampedTranspose == 0)
            ? parsedMIDI.notes
            : parsedMIDI.notes.map {
                StudioParsedMIDINote(
                    id: $0.id,
                    noteNumber: max(24, min(108, $0.noteNumber + clampedTranspose)),
                    velocity: $0.velocity,
                    startSeconds: $0.startSeconds,
                    durationSeconds: $0.durationSeconds,
                    trackIndex: $0.trackIndex
                )
            }

        let bpm = max(45, min(220, parsedMIDI.bpm))
        let secPerBeat = 60.0 / Double(bpm)
        let divisions = 2 // Eighth-note grid (2 divisions = 1 quarter beat, 8 divisions = 4/4 measure)
        let measureDivs = 8

        // Krumhansl-Schmuckler major key estimation -> MusicXML fifths (-5...6)
        let fifths = estimateKeyFifths(notes: workingNotes)
        let preferFlats = fifths < 0

        // Choose treble (G) or bass (F) clef from median pitch
        let sortedPitches = workingNotes.map(\.noteNumber).sorted()
        let medianPitch = sortedPitches[sortedPitches.count / 2]
        let clefSign = medianPitch < 55 ? "F" : "G"
        let clefLine = clefSign == "F" ? 4 : 2

        // Quantize notes onto eighth-note grid (grouped by onset so simultaneous notes become MusicXML <chord/>)
        var bySlot: [Int: [(midi: Int, durDiv: Int)]] = [:]
        var maxEndSlot = measureDivs
        for n in workingNotes.prefix(360) {
            let startSlot = max(0, Int((n.startSeconds / secPerBeat * Double(divisions)).rounded()))
            let durDiv = max(1, min(measureDivs, Int((n.durationSeconds / secPerBeat * Double(divisions)).rounded())))
            guard startSlot < 32 * measureDivs else { continue } // cap at 32 measures for crisp readability
            var bucket = bySlot[startSlot] ?? []
            if !bucket.contains(where: { $0.midi == n.noteNumber }) && bucket.count < 3 {
                bucket.append((n.midiNoteSafe(n.noteNumber), durDiv))
                bySlot[startSlot] = bucket
                maxEndSlot = max(maxEndSlot, startSlot + durDiv)
            }
        }
        let measureCount = max(1, min(32, (maxEndSlot + measureDivs - 1) / measureDivs))
        onSubProgress?(0.78)

        var xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE score-partwise PUBLIC "-//Recordare//DTD MusicXML 4.0 Partwise//EN" "http://www.musicxml.org/dtds/partwise.dtd">
        <score-partwise version="4.0">
          <work>
            <work-title>\(xmlEscape(baseTitle))</work-title>
          </work>
          <identification>
            <creator type="composer">MyConverter Studio AI</creator>
            <encoding>
              <software>MyConverter Studio</software>
            </encoding>
          </identification>
          <part-list>
            <score-part id="P1">
              <part-name>Piano</part-name>
            </score-part>
          </part-list>
          <part id="P1">
        """

        func spell(_ midi: Int) -> (step: String, alter: Int, octave: Int) {
            let sharpSpell: [(String, Int)] = [
                ("C", 0), ("C", 1), ("D", 0), ("D", 1), ("E", 0), ("F", 0),
                ("F", 1), ("G", 0), ("G", 1), ("A", 0), ("A", 1), ("B", 0)
            ]
            let flatSpell: [(String, Int)] = [
                ("C", 0), ("D", -1), ("D", 0), ("E", -1), ("E", 0), ("F", 0),
                ("G", -1), ("G", 0), ("A", -1), ("A", 0), ("B", -1), ("B", 0)
            ]
            let pc = ((midi % 12) + 12) % 12
            let octave = (midi / 12) - 1
            let pair = preferFlats ? flatSpell[pc] : sharpSpell[pc]
            return (pair.0, pair.1, octave)
        }

        func emitDurationParts(_ totalDiv: Int) -> [(div: Int, type: String, dotted: Bool)] {
            var rem = totalDiv
            var out: [(Int, String, Bool)] = []
            while rem > 0 {
                if rem >= 8 { out.append((8, "whole", false)); rem -= 8 }
                else if rem >= 6 { out.append((6, "half", true)); rem -= 6 }
                else if rem >= 4 { out.append((4, "half", false)); rem -= 4 }
                else if rem >= 3 { out.append((3, "quarter", true)); rem -= 3 }
                else if rem >= 2 { out.append((2, "quarter", false)); rem -= 2 }
                else { out.append((1, "eighth", false)); rem -= 1 }
            }
            return out
        }

        for m in 0..<measureCount {
            xml += "\n    <measure number=\"\(m + 1)\">"
            if m == 0 {
                xml += """
                
                      <attributes>
                        <divisions>\(divisions)</divisions>
                        <key><fifths>\(fifths)</fifths></key>
                        <time><beats>4</beats><beat-type>4</beat-type></time>
                        <clef><sign>\(clefSign)</sign><line>\(clefLine)</line></clef>
                      </attributes>
                      <direction placement="above">
                        <direction-type>
                          <metronome><beat-unit>quarter</beat-unit><per-minute>\(bpm)</per-minute></metronome>
                        </direction-type>
                        <sound tempo="\(bpm)"/>
                      </direction>
                """
            }

            let mStart = m * measureDivs
            let mEnd = mStart + measureDivs
            var cursor = mStart
            while cursor < mEnd {
                if let chordNotes = bySlot[cursor], !chordNotes.isEmpty {
                    // Find next onset within this measure so melody advances smoothly without overlapping beats
                    var nextOnset = mEnd
                    for probe in (cursor + 1)..<mEnd where bySlot[probe] != nil {
                        nextOnset = probe
                        break
                    }
                    let maxAllowed = nextOnset - cursor
                    let rawDur = chordNotes.map(\.durDiv).max() ?? 1
                    let usedDur = max(1, min(rawDur, maxAllowed))
                    let pieces = emitDurationParts(usedDur)
                    let primary = pieces.first ?? (1, "eighth", false)

                    for (idx, cn) in chordNotes.sorted(by: { $0.midi < $1.midi }).enumerated() {
                        let sp = spell(cn.midi)
                        xml += "\n      <note>"
                        if idx > 0 { xml += "<chord/>" }
                        xml += "<pitch><step>\(sp.step)</step>"
                        if sp.alter != 0 { xml += "<alter>\(sp.alter)</alter>" }
                        xml += "<octave>\(sp.octave)</octave></pitch>"
                        xml += "<duration>\(primary.div)</duration><type>\(primary.type)</type>"
                        if primary.dotted { xml += "<dot/>" }
                        xml += "</note>"
                    }
                    cursor += primary.div
                } else {
                    var nextOnset = mEnd
                    for probe in (cursor + 1)..<mEnd where bySlot[probe] != nil {
                        nextOnset = probe
                        break
                    }
                    let gap = nextOnset - cursor
                    for piece in emitDurationParts(gap) {
                        xml += "\n      <note><rest/><duration>\(piece.div)</duration><type>\(piece.type)</type>\(piece.dotted ? "<dot/>" : "")</note>"
                    }
                    cursor = nextOnset
                }
            }
            if m == measureCount - 1 {
                xml += "\n      <barline location=\"right\"><bar-style>light-heavy</bar-style></barline>"
            }
            xml += "\n    </measure>"
        }

        xml += "\n  </part>\n</score-partwise>\n"

        let dir = try studioOutputDirectory()
        let stem = safeStem(from: baseTitle, fallback: "SheetMusic")
        let suffix = clampedTranspose == 0 ? "" : (clampedTranspose > 0 ? "-plus\(clampedTranspose)" : "-minus\(abs(clampedTranspose))")
        let outFilename = "\(stem)\(suffix).musicxml"
        let outURL = dir.appending(path: outFilename)
        try? FileManager.default.removeItem(at: outURL)
        try Data(xml.utf8).write(to: outURL, options: .atomic)

        guard let parsedScore = StudioParsedMusicXMLScore.parse(url: outURL) else {
            throw StudioAuroraEngineError.musicXMLGenerationFailed
        }
        onSubProgress?(1.0)
        return (makeOutputFile(url: outURL, filename: outFilename), parsedScore)
    }

    private static func estimateKeyFifths(notes: [StudioParsedMIDINote]) -> Int {
        var hist = [Double](repeating: 0, count: 12)
        for n in notes {
            hist[((n.noteNumber % 12) + 12) % 12] += max(0.1, n.durationSeconds)
        }
        let majorProfile = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88]
        let pcToFifths = [0, -5, 2, -3, 4, -1, 6, 1, -4, 3, -2, 5]
        var bestPC = 0
        var bestScore = -Double.infinity
        for root in 0..<12 {
            var dot = 0.0
            for i in 0..<12 {
                dot += hist[(root + i) % 12] * majorProfile[i]
            }
            if dot > bestScore {
                bestScore = dot
                bestPC = root
            }
        }
        return pcToFifths[bestPC]
    }

    // MARK: Engine 4 — Anki Spaced-Repetition Flashcard Deck Compiler (.apkg)

    static func generateAnkiFlashcardDeck(
        _ files: [IntentFile],
        deckTitle: String? = nil,
        cardCount: Int = 12,
        promptTopic: String? = nil,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, deck: StudioParsedAnkiDeck) {
        onSubProgress?(0.08)
        let targetCount = max(3, min(40, cardCount))

        // If user dropped an existing .apkg, inspect & return cleanly
        if let existing = files.first(where: { URL(filePath: $0.filename).pathExtension.lowercased() == "apkg" }) {
            let mat = try materialize(existing, fallbackExtension: "apkg")
            defer { if mat.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: mat.url) } }
            guard let deck = StudioParsedAnkiDeck.parse(url: mat.url) else {
                throw StudioAuroraEngineError.ankiDeckGenerationFailed
            }
            let dir = try studioOutputDirectory()
            let outURL = dir.appending(path: "\(safeStem(from: existing.filename, fallback: "AnkiDeck")).apkg")
            try? FileManager.default.removeItem(at: outURL)
            try FileManager.default.copyItem(at: mat.url, to: outURL)
            onSubProgress?(1.0)
            return (makeOutputFile(url: outURL, filename: outURL.lastPathComponent), deck)
        }

        // Direct 2+ column CSV/TSV fast path for vocab lists
        var directCards: [(front: String, back: String, hint: String, tag: String)] = []
        var sourceChunks: [String] = []
        var fallbackTitle = deckTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        for file in files.prefix(4) {
            let ext = URL(filePath: file.filename).pathExtension.lowercased()
            if fallbackTitle.isEmpty {
                fallbackTitle = URL(filePath: file.filename).deletingPathExtension().lastPathComponent
            }
            let mat = try materialize(file, fallbackExtension: ext.isEmpty ? "txt" : ext)
            defer { if mat.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: mat.url) } }

            if ext == "csv" || ext == "tsv" {
                if let text = try? String(contentsOf: mat.url, encoding: .utf8) {
                    let delim: Character = ext == "tsv" ? "\t" : ","
                    let rows = parseDelimitedRows(text, delimiter: delim)
                    let startIdx: Int = {
                        guard let first = rows.first, first.count >= 2 else { return 0 }
                        let h = (first[0] + " " + first[1]).lowercased()
                        return (h.contains("front") || h.contains("question") || h.contains("term") || h.contains("word") || h.contains("질문") || h.contains("단어")) ? 1 : 0
                    }()
                    for row in rows.dropFirst(startIdx).prefix(120) where row.count >= 2 {
                        let f = row[0].trimmingCharacters(in: .whitespacesAndNewlines)
                        let b = row[1].trimmingCharacters(in: .whitespacesAndNewlines)
                        let hint = row.count >= 3 ? row[2].trimmingCharacters(in: .whitespacesAndNewlines) : ""
                        let tag = row.count >= 4 ? row[3].trimmingCharacters(in: .whitespacesAndNewlines) : "vocab"
                        if !f.isEmpty && !b.isEmpty {
                            directCards.append((f, b, hint, tag.isEmpty ? "study" : tag))
                        }
                    }
                    sourceChunks.append(String(text.prefix(4000)))
                }
            } else if ext == "pdf" {
                if let pdf = PDFDocument(url: mat.url) {
                    var txt = ""
                    for i in 0..<min(pdf.pageCount, 12) {
                        if let page = pdf.page(at: i) {
                            if let s = page.string, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                txt += s + "\n"
                            } else if i < 4, let cg = renderPDFPage(page, maxSide: 1400) {
                                txt += await recognizeText(in: cg) + "\n"
                            }
                        }
                        if txt.count >= 8000 { break }
                    }
                    if !txt.isEmpty { sourceChunks.append(txt) }
                }
            } else if ["png", "jpg", "jpeg", "heic", "heif", "webp", "tiff"].contains(ext) {
                if let cg = loadOrientedCGImage(from: mat.url) {
                    let ocr = await recognizeText(in: cg)
                    if !ocr.isEmpty { sourceChunks.append(ocr) }
                }
            } else if let text = try? String(contentsOf: mat.url, encoding: .utf8) {
                sourceChunks.append(String(text.prefix(8000)))
            }
        }
        onSubProgress?(0.36)

        var resolvedTitle = fallbackTitle.isEmpty ? (promptTopic?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Studio Study Deck") : fallbackTitle
        var finalCards: [(front: String, back: String, hint: String, tag: String)] = []

        if directCards.count >= 3 {
            finalCards = directCards
        } else {
            let combined = sourceChunks.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
            let topicOnly = promptTopic?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !combined.isEmpty || !topicOnly.isEmpty else {
                throw StudioAuroraEngineError.ankiNoSourceContent
            }

            #if canImport(FoundationModels)
            if SystemLanguageModel.default.isAvailable {
                let langName = activeLocalizedLanguageName()
                let instructions = """
                You are an expert spaced-repetition memory coach. Create exactly \(min(targetCount, 20)) crisp, atomic, active-recall Anki flashcards in \(langName).
                Each card tests ONE clear concept, fact, formula, or distinction with a direct, accurate back answer and a short optional hint.
                """
                let promptBody = combined.isEmpty
                    ? "Create a high-yield Anki deck about: \(topicOnly)"
                    : "Distill the following study material into high-yield Anki flashcards:\n\n\(String(combined.prefix(4800)))"
                let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(instructions: instructions)
                if let resp = try? await session.respond(to: promptBody, generating: GenerableAnkiDeck.self) {
                    if !resp.content.deckTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (deckTitle?.isEmpty ?? true) {
                        resolvedTitle = resp.content.deckTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    for c in resp.content.cards {
                        let f = c.front.trimmingCharacters(in: .whitespacesAndNewlines)
                        let b = c.back.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !f.isEmpty && !b.isEmpty else { continue }
                        let cleanTag = c.tag.trimmingCharacters(in: .whitespacesAndNewlines)
                            .replacingOccurrences(of: " ", with: "-")
                            .lowercased()
                        finalCards.append((f, b, c.hint.trimmingCharacters(in: .whitespacesAndNewlines), cleanTag.isEmpty ? "studio" : cleanTag))
                    }
                }
            }
            #endif

            // Deterministic structured extraction fallback (Markdown Q:/A:, Term: Definition, Headings, Sentences)
            if finalCards.isEmpty {
                let rawLines = combined.components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                for line in rawLines {
                    let clean = line.replacingOccurrences(of: #"^[-*•\d.)]+\s*"#, with: "", options: .regularExpression)
                    if let sep = clean.range(of: ": ") ?? clean.range(of: " — ") ?? clean.range(of: " - ") {
                        let term = String(clean[..<sep.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                        let def = String(clean[sep.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                        if term.count >= 2 && term.count <= 90 && def.count >= 4 {
                            finalCards.append((term, def, "", "studio"))
                        }
                    }
                    if finalCards.count >= targetCount { break }
                }
                if finalCards.isEmpty {
                    let sentences = combined.components(separatedBy: CharacterSet(charactersIn: ".!?\n"))
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { $0.count >= 18 }
                    for (idx, sent) in sentences.prefix(targetCount).enumerated() {
                        finalCards.append((
                            String(localized: "Key point #\(idx + 1) — \(resolvedTitle)"),
                            sent,
                            "",
                            "summary"
                        ))
                    }
                }
            }
        }

        guard !finalCards.isEmpty else { throw StudioAuroraEngineError.ankiNoSourceContent }
        onSubProgress?(0.72)

        let dbURL = URL.temporaryDirectory.appending(path: "collection-\(UUID().uuidString).anki2")
        defer { try? FileManager.default.removeItem(at: dbURL) }
        try buildAnkiSQLiteDatabase(at: dbURL, deckName: resolvedTitle, cards: finalCards)

        let dbData = try Data(contentsOf: dbURL)
        let mediaData = Data("{}".utf8)
        let zipData = StudioAuroraZIPHelper.buildZIP(entries: [
            ("collection.anki2", dbData, false),
            ("media", mediaData, false)
        ])

        let dir = try studioOutputDirectory()
        let stem = safeStem(from: resolvedTitle, fallback: "StudyDeck")
        let outFilename = "\(stem).apkg"
        let outURL = dir.appending(path: outFilename)
        try? FileManager.default.removeItem(at: outURL)
        try zipData.write(to: outURL, options: .atomic)

        guard let parsedDeck = StudioParsedAnkiDeck.parse(url: outURL) else {
            throw StudioAuroraEngineError.ankiDeckGenerationFailed
        }
        onSubProgress?(1.0)
        return (makeOutputFile(url: outURL, filename: outFilename), parsedDeck)
    }

    private static func buildAnkiSQLiteDatabase(
        at url: URL,
        deckName: String,
        cards: [(front: String, back: String, hint: String, tag: String)]
    ) throws {
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            throw StudioAuroraEngineError.ankiDeckGenerationFailed
        }
        defer { sqlite3_close(db) }

        let schema = """
        CREATE TABLE col (
            id integer primary key, crt integer not null, mod integer not null, scm integer not null,
            ver integer not null, dty integer not null, usn integer not null, ls integer not null,
            conf text not null, models text not null, decks text not null, dconf text not null, tags text not null
        );
        CREATE TABLE notes (
            id integer primary key, guid text not null, mid integer not null, mod integer not null,
            usn integer not null, tags text not null, flds text not null, sfld integer not null,
            csum integer not null, flags integer not null, data text not null
        );
        CREATE TABLE cards (
            id integer primary key, nid integer not null, did integer not null, ord integer not null,
            mod integer not null, usn integer not null, type integer not null, queue integer not null,
            due integer not null, ivl integer not null, factor integer not null, reps integer not null,
            lapses integer not null, left integer not null, odue integer not null, odid integer not null,
            flags integer not null, data text not null
        );
        CREATE TABLE revlog (
            id integer primary key, cid integer not null, usn integer not null, ease integer not null,
            ivl integer not null, lastIvl integer not null, factor integer not null, time integer not null, type integer not null
        );
        CREATE TABLE graves (usn integer not null, oid integer not null, type integer not null);
        CREATE INDEX ix_notes_usn on notes (usn);
        CREATE INDEX ix_cards_usn on cards (usn);
        CREATE INDEX ix_revlog_usn on revlog (usn);
        CREATE INDEX ix_cards_nid on cards (nid);
        CREATE INDEX ix_cards_sched on cards (did, queue, due);
        CREATE INDEX ix_revlog_cid on revlog (cid);
        CREATE INDEX ix_notes_csum on notes (csum);
        """
        guard sqlite3_exec(db, schema, nil, nil, nil) == SQLITE_OK else {
            throw StudioAuroraEngineError.ankiDeckGenerationFailed
        }

        let nowSec = Int64(Date().timeIntervalSince1970)
        let nowMs = nowSec * 1000
        let modelID: Int64 = 1_700_000_001_001
        let deckID: Int64 = 1_700_000_002_001
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

        func jsonString(_ obj: Any) -> String {
            guard let d = try? JSONSerialization.data(withJSONObject: obj),
                  let s = String(data: d, encoding: .utf8) else { return "{}" }
            return s
        }

        let confJSON = jsonString([
            "nextPos": 1, "estTimes": true, "activeDecks": [1], "sortType": "noteFld",
            "timeLim": 0, "sortBackwards": false, "addToCur": true, "curDeck": deckID,
            "newBury": true, "newSpread": 0, "dueCounts": true, "curModel": "\(modelID)", "collapseTime": 1200
        ])
        let modelDict: [String: Any] = [
            "\(modelID)": [
                "id": modelID,
                "name": "MyConverter Studio Basic",
                "type": 0,
                "mod": nowSec,
                "usn": 0,
                "sortf": 0,
                "did": deckID,
                "tmpls": [[
                    "name": "Card 1",
                    "ord": 0,
                    "qfmt": "<div class=\"q\">{{Front}}</div>{{#Hint}}<div class=\"h\">{{Hint}}</div>{{/Hint}}",
                    "afmt": "{{FrontSide}}<hr id=answer><div class=\"a\">{{Back}}</div>",
                    "bqfmt": "", "bafmt": "", "did": NSNull(), "bfont": "", "bsize": 0
                ]],
                "flds": [
                    ["name": "Front", "ord": 0, "sticky": false, "rtl": false, "font": "Helvetica Neue", "size": 20],
                    ["name": "Back", "ord": 1, "sticky": false, "rtl": false, "font": "Helvetica Neue", "size": 18],
                    ["name": "Hint", "ord": 2, "sticky": false, "rtl": false, "font": "Helvetica Neue", "size": 14]
                ],
                "css": ".card { font-family: -apple-system, sans-serif; font-size: 19px; text-align: center; color: #1c1c1e; background: #f8fafc; padding: 24px; } .h { font-size: 14px; color: #64748b; margin-top: 10px; }",
                "latexPre": "", "latexPost": "", "latexsvg": false, "req": [[0, "all", [0]]]
            ]
        ]
        let decksDict: [String: Any] = [
            "1": [
                "id": 1, "mod": nowSec, "name": "Default", "usn": 0,
                "lrnToday": [0, 0], "revToday": [0, 0], "newToday": [0, 0], "timeToday": [0, 0],
                "collapsed": false, "desc": "", "dyn": 0, "conf": 1, "extendNew": 10, "extendRev": 50
            ],
            "\(deckID)": [
                "id": deckID, "mod": nowSec, "name": deckName, "usn": 0,
                "lrnToday": [0, 0], "revToday": [0, 0], "newToday": [0, 0], "timeToday": [0, 0],
                "collapsed": false, "desc": "Generated on-device by MyConverter Studio", "dyn": 0, "conf": 1, "extendNew": 10, "extendRev": 50
            ]
        ]
        let dconfDict: [String: Any] = [
            "1": [
                "id": 1, "mod": 0, "name": "Default", "usn": 0, "maxTaken": 60, "autoplay": true, "timer": 0, "replayq": true,
                "new": ["bury": false, "delays": [1, 10], "initialFactor": 2500, "ints": [1, 4, 7], "order": 1, "perDay": 20],
                "rev": ["bury": false, "ease4": 1.3, "ivlFct": 1, "maxIvl": 36500, "perDay": 200, "hardFactor": 1.2],
                "lapse": ["delays": [10], "leechAction": 1, "leechFails": 8, "minInt": 1, "mult": 0]
            ]
        ]

        var colStmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "INSERT INTO col VALUES (1, ?, ?, ?, 11, 0, 0, 0, ?, ?, ?, ?, '{}');", -1, &colStmt, nil) == SQLITE_OK, let colStmt else {
            throw StudioAuroraEngineError.ankiDeckGenerationFailed
        }
        defer { sqlite3_finalize(colStmt) }
        sqlite3_bind_int64(colStmt, 1, nowSec)
        sqlite3_bind_int64(colStmt, 2, nowMs)
        sqlite3_bind_int64(colStmt, 3, nowMs)
        sqlite3_bind_text(colStmt, 4, confJSON, -1, transient)
        sqlite3_bind_text(colStmt, 5, jsonString(modelDict), -1, transient)
        sqlite3_bind_text(colStmt, 6, jsonString(decksDict), -1, transient)
        sqlite3_bind_text(colStmt, 7, jsonString(dconfDict), -1, transient)
        guard sqlite3_step(colStmt) == SQLITE_DONE else {
            throw StudioAuroraEngineError.ankiDeckGenerationFailed
        }

        var noteStmt: OpaquePointer?
        var cardStmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "INSERT INTO notes VALUES (?, ?, ?, ?, -1, ?, ?, ?, ?, 0, '');", -1, &noteStmt, nil) == SQLITE_OK,
              sqlite3_prepare_v2(db, "INSERT INTO cards VALUES (?, ?, ?, 0, ?, -1, 0, 0, ?, 0, 0, 0, 0, 0, 0, 0, 0, '');", -1, &cardStmt, nil) == SQLITE_OK,
              let noteStmt, let cardStmt else {
            if let noteStmt { sqlite3_finalize(noteStmt) }
            if let cardStmt { sqlite3_finalize(cardStmt) }
            throw StudioAuroraEngineError.ankiDeckGenerationFailed
        }
        defer {
            sqlite3_finalize(noteStmt)
            sqlite3_finalize(cardStmt)
        }

        for (idx, card) in cards.enumerated() {
            let noteID = nowMs + Int64(idx * 2 + 1)
            let cardID = nowMs + Int64(idx * 2 + 2)
            let guid = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(10))
            let tagsField = card.tag.isEmpty ? "" : " \(card.tag) "
            let flds = "\(htmlEscape(card.front))\u{001F}\(htmlEscape(card.back))\u{001F}\(htmlEscape(card.hint))"
            let sha = Insecure.SHA1.hash(data: Data(card.front.utf8))
            let csum = sha.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }

            sqlite3_reset(noteStmt)
            sqlite3_bind_int64(noteStmt, 1, noteID)
            sqlite3_bind_text(noteStmt, 2, guid, -1, transient)
            sqlite3_bind_int64(noteStmt, 3, modelID)
            sqlite3_bind_int64(noteStmt, 4, nowSec)
            sqlite3_bind_text(noteStmt, 5, tagsField, -1, transient)
            sqlite3_bind_text(noteStmt, 6, flds, -1, transient)
            sqlite3_bind_text(noteStmt, 7, card.front, -1, transient)
            sqlite3_bind_int64(noteStmt, 8, Int64(csum))
            guard sqlite3_step(noteStmt) == SQLITE_DONE else { continue }

            sqlite3_reset(cardStmt)
            sqlite3_bind_int64(cardStmt, 1, cardID)
            sqlite3_bind_int64(cardStmt, 2, noteID)
            sqlite3_bind_int64(cardStmt, 3, deckID)
            sqlite3_bind_int64(cardStmt, 4, nowSec)
            sqlite3_bind_int64(cardStmt, 5, Int64(idx + 1))
            _ = sqlite3_step(cardStmt)
        }
    }

    // MARK: Engine 5 — Computational Long-Exposure & Action Chrono-Sequence Camera

    static func createComputationalLongExposure(
        _ files: [IntentFile],
        mode: String = "silky",
        frameCount: Int = 18,
        stabilize: Bool = true,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, usedFrames: Int, modeLabel: String, simulatedSpanSeconds: Double) {
        onSubProgress?(0.06)
        let normMode = mode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let isLightTrails = normMode.contains("trail") || normMode.contains("light") || normMode.contains("star") || normMode.contains("neon") || normMode.contains("빛") || normMode.contains("궤적")
        let isChrono = normMode.contains("chrono") || normMode.contains("strobe") || normMode.contains("action") || normMode.contains("ghost") || normMode.contains("sequence") || normMode.contains("잔상") || normMode.contains("연속")
        let targetFrames = isChrono ? max(4, min(10, frameCount)) : max(4, min(28, frameCount))

        var rawFrames: [CGImage] = []
        var spanSeconds: Double = 0
        var baseStem = "LongExposure"

        if let videoFile = files.first(where: { StudioWorkspaceModel.isVideoFile($0) }) {
            baseStem = safeStem(from: videoFile.filename, fallback: "LongExposure")
            let mat = try materialize(videoFile, fallbackExtension: "mp4")
            defer { if mat.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: mat.url) } }

            try await SecurityScopedResourceAccess.withAccess(to: mat.url) {
                let asset = AVURLAsset(url: mat.url)
                let dur = (try? await asset.load(.duration)).map(CMTimeGetSeconds) ?? 0
                guard dur.isFinite, dur > 0.25 else { throw StudioAuroraEngineError.longExposureInsufficientFrames }
                spanSeconds = min(dur, 24.0)
                let generator = AVAssetImageGenerator(asset: asset)
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 1920, height: 1920)
                generator.requestedTimeToleranceBefore = CMTime(seconds: 0.08, preferredTimescale: 600)
                generator.requestedTimeToleranceAfter = CMTime(seconds: 0.08, preferredTimescale: 600)

                for i in 0..<targetFrames {
                    let frac = targetFrames > 1 ? Double(i) / Double(targetFrames - 1) : 0
                    let t = CMTime(seconds: 0.05 + frac * max(0.1, spanSeconds - 0.1), preferredTimescale: 600)
                    if let cg = try? await generator.image(at: t).image {
                        rawFrames.append(cg)
                    }
                    onSubProgress?(0.08 + 0.36 * (Double(i + 1) / Double(targetFrames)))
                }
            }
        } else {
            let imageFiles = files.filter { StudioWorkspaceModel.isImageFile($0) }
            guard imageFiles.count >= 2 else { throw StudioAuroraEngineError.longExposureInsufficientFrames }
            baseStem = safeStem(from: imageFiles[0].filename, fallback: "LongExposure")
            spanSeconds = Double(imageFiles.count) * 0.5
            for (idx, imgFile) in imageFiles.prefix(targetFrames).enumerated() {
                let mat = try materialize(imgFile, fallbackExtension: "jpg")
                defer { if mat.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: mat.url) } }
                if let cg = loadOrientedCGImage(from: mat.url, maxDimension: 1920) {
                    rawFrames.append(cg)
                }
                onSubProgress?(0.08 + 0.36 * (Double(idx + 1) / Double(min(imageFiles.count, targetFrames))))
            }
        }

        guard rawFrames.count >= 2, let anchor = rawFrames.first else {
            throw StudioAuroraEngineError.longExposureInsufficientFrames
        }

        // Normalize target canvas size (cap to 1600px max side for snappy memory-safe vDSP blending on iPhone)
        let maxSide = 1600.0
        let scale = min(1.0, maxSide / Double(max(anchor.width, anchor.height)))
        let width = max(32, Int((Double(anchor.width) * scale).rounded()) & ~1)
        let height = max(32, Int((Double(anchor.height) * scale).rounded()) & ~1)
        let pixelCount = width * height
        let floatCount = pixelCount * 4
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        func rasterize(_ cg: CGImage, offset: CGPoint = .zero) -> [UInt8]? {
            var buf = [UInt8](repeating: 0, count: floatCount)
            guard let ctx = CGContext(
                data: &buf,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return nil }
            ctx.interpolationQuality = .high
            // Fill border with anchor frame if shifted slightly by registration
            if offset != .zero {
                ctx.draw(anchor, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
            ctx.draw(cg, in: CGRect(x: offset.x, y: offset.y, width: CGFloat(width), height: CGFloat(height)))
            return buf
        }

        // Align frames using Vision translational image registration when stabilize == true
        var alignedBuffers: [[UInt8]] = []
        let anchorDownCG: CGImage? = stabilize ? downscaleCGImage(anchor, maxSide: 384) : nil
        for (idx, frame) in rawFrames.enumerated() {
            var shift = CGPoint.zero
            if stabilize && idx > 0, let refCG = anchorDownCG, let curDown = downscaleCGImage(frame, maxSide: 384) {
                let req = VNTranslationalImageRegistrationRequest(targetedCGImage: curDown, options: [:])
                let handler = VNImageRequestHandler(cgImage: refCG, options: [:])
                if (try? handler.perform([req])) != nil,
                   let obs = req.results?.first as? VNImageTranslationAlignmentObservation {
                    let tx = obs.alignmentTransform.tx * (CGFloat(width) / CGFloat(max(1, refCG.width)))
                    let ty = obs.alignmentTransform.ty * (CGFloat(height) / CGFloat(max(1, refCG.height)))
                    // Guard against huge outlier shifts caused by moving hero objects
                    if abs(tx) <= CGFloat(width) * 0.08 && abs(ty) <= CGFloat(height) * 0.08 {
                        shift = CGPoint(x: tx, y: ty)
                    }
                }
            }
            if let buf = rasterize(frame, offset: shift) {
                alignedBuffers.append(buf)
            }
            onSubProgress?(0.44 + 0.26 * (Double(idx + 1) / Double(rawFrames.count)))
        }
        guard alignedBuffers.count >= 2 else { throw StudioAuroraEngineError.longExposureRenderFailed }

        var outputRGBA = [UInt8](repeating: 255, count: floatCount)
        let n = vDSP_Length(floatCount)
        var acc = [Float](repeating: 0, count: floatCount)
        var scratch = [Float](repeating: 0, count: floatCount)
        let modeDisplay: String

        if isLightTrails {
            modeDisplay = String(localized: "Neon Light Trails")
            for buf in alignedBuffers {
                vDSP_vfltu8(buf, 1, &scratch, 1, n)
                vDSP_vmax(acc, 1, scratch, 1, &acc, 1, n)
            }
            vDSP_vfixu8(acc, 1, &outputRGBA, 1, n)
        } else if isChrono {
            modeDisplay = String(localized: "Action Chrono-Sequence")
            // Step 1: Temporal mean background plate
            for buf in alignedBuffers {
                vDSP_vfltu8(buf, 1, &scratch, 1, n)
                vDSP_vadd(acc, 1, scratch, 1, &acc, 1, n)
            }
            var divisor = Float(alignedBuffers.count)
            vDSP_vsdiv(acc, 1, &divisor, &acc, 1, n)
            let bgPlate = acc
            var canvas = bgPlate

            // Step 2: Composite motion ghost trails with escalating opacity toward the final hero pose
            let stepCount = min(alignedBuffers.count, 8)
            for s in 0..<stepCount {
                let frameIdx = stepCount > 1 ? Int((Double(s) / Double(stepCount - 1) * Double(alignedBuffers.count - 1)).rounded()) : 0
                let buf = alignedBuffers[frameIdx]
                let isHero = (s == stepCount - 1)
                let baseAlpha: Float = isHero ? 0.96 : (0.28 + 0.56 * Float(s) / Float(max(1, stepCount - 1)))

                for p in 0..<pixelCount {
                    let i = p * 4
                    let fr = Float(buf[i])
                    let fg = Float(buf[i + 1])
                    let fb = Float(buf[i + 2])
                    let diff = abs(fr - bgPlate[i]) + abs(fg - bgPlate[i + 1]) + abs(fb - bgPlate[i + 2])
                    // Soft threshold so static background stays crisp while moving subject pops cleanly
                    if diff > 42 {
                        let mask = min(1.0, (diff - 42.0) / 58.0) * baseAlpha
                        let inv = 1.0 - mask
                        canvas[i] = canvas[i] * inv + fr * mask
                        canvas[i + 1] = canvas[i + 1] * inv + fg * mask
                        canvas[i + 2] = canvas[i + 2] * inv + fb * mask
                    }
                }
            }
            vDSP_vfixu8(canvas, 1, &outputRGBA, 1, n)
        } else {
            modeDisplay = String(localized: "Silky ND Long Exposure")
            for buf in alignedBuffers {
                vDSP_vfltu8(buf, 1, &scratch, 1, n)
                vDSP_vadd(acc, 1, scratch, 1, &acc, 1, n)
            }
            var divisor = Float(alignedBuffers.count)
            vDSP_vsdiv(acc, 1, &divisor, &acc, 1, n)
            vDSP_vfixu8(acc, 1, &outputRGBA, 1, n)
        }

        // Keep alpha fully opaque
        for p in 0..<pixelCount { outputRGBA[p * 4 + 3] = 255 }
        onSubProgress?(0.88)

        guard let outCtx = CGContext(
            data: &outputRGBA,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let outCG = outCtx.makeImage() else {
            throw StudioAuroraEngineError.longExposureRenderFailed
        }

        let dir = try studioOutputDirectory()
        let slug = isLightTrails ? "light-trails" : (isChrono ? "chrono-sequence" : "long-exposure")
        let outFilename = "\(baseStem)-\(slug).png"
        let outURL = dir.appending(path: outFilename)
        try? FileManager.default.removeItem(at: outURL)

        guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw StudioAuroraEngineError.longExposureRenderFailed
        }
        CGImageDestinationAddImage(dest, outCG, nil)
        guard CGImageDestinationFinalize(dest) else {
            throw StudioAuroraEngineError.longExposureRenderFailed
        }
        onSubProgress?(1.0)
        return (makeOutputFile(url: outURL, filename: outFilename), alignedBuffers.count, modeDisplay, spanSeconds)
    }

    // MARK: Engine 6 — POSIX Unified Diff Patch Generator (.diff)

    static func generateUnifiedDiffPatch(
        _ firstFile: IntentFile,
        _ secondFile: IntentFile,
        contextLines: Int = 3
    ) throws -> (output: StudioOutputFile, additions: Int, deletions: Int, hunkCount: Int, summaryText: String) {
        let aMat = try materialize(firstFile, fallbackExtension: "txt")
        let bMat = try materialize(secondFile, fallbackExtension: "txt")
        defer {
            if aMat.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: aMat.url) }
            if bMat.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: bMat.url) }
        }

        let aRaw = (try? Data(contentsOf: aMat.url, options: .mappedIfSafe)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        let bRaw = (try? Data(contentsOf: bMat.url, options: .mappedIfSafe)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        let oldLines = aRaw.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        let newLines = bRaw.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")

        // Use Swift stdlib Myers-based CollectionDifference (capped for responsiveness on huge files)
        let capOld = Array(oldLines.prefix(2500))
        let capNew = Array(newLines.prefix(2500))
        let diff = capNew.difference(from: capOld)

        var removedOffsets = Set<Int>()
        var insertedOffsets: [Int: String] = [:]
        for change in diff {
            switch change {
            case .remove(let offset, _, _): removedOffsets.insert(offset)
            case .insert(let offset, let elem, _): insertedOffsets[offset] = elem
            }
        }

        // Build aligned edit script
        struct Op { let kind: Character; let oldIdx: Int?; let newIdx: Int?; let text: String }
        var ops: [Op] = []
        var oi = 0
        var ni = 0
        while oi < capOld.count || ni < capNew.count {
            if oi < capOld.count && removedOffsets.contains(oi) {
                ops.append(Op(kind: "-", oldIdx: oi + 1, newIdx: nil, text: capOld[oi]))
                oi += 1
            } else if ni < capNew.count, let ins = insertedOffsets[ni] {
                ops.append(Op(kind: "+", oldIdx: nil, newIdx: ni + 1, text: ins))
                ni += 1
            } else if oi < capOld.count && ni < capNew.count {
                ops.append(Op(kind: " ", oldIdx: oi + 1, newIdx: ni + 1, text: capOld[oi]))
                oi += 1
                ni += 1
            } else if oi < capOld.count {
                ops.append(Op(kind: "-", oldIdx: oi + 1, newIdx: nil, text: capOld[oi]))
                oi += 1
            } else {
                ops.append(Op(kind: "+", oldIdx: nil, newIdx: ni + 1, text: capNew[ni]))
                ni += 1
            }
        }

        let ctx = max(0, min(8, contextLines))
        let changeIndices = ops.indices.filter { ops[$0].kind != " " }
        var ranges: [ClosedRange<Int>] = []
        for idx in changeIndices {
            let lo = max(0, idx - ctx)
            let hi = min(ops.count - 1, idx + ctx)
            if let last = ranges.last, lo <= last.upperBound + 1 {
                ranges[ranges.count - 1] = last.lowerBound...max(last.upperBound, hi)
            } else {
                ranges.append(lo...hi)
            }
        }

        var patchLines: [String] = [
            "diff --git a/\(firstFile.filename) b/\(secondFile.filename)",
            "--- a/\(firstFile.filename)",
            "+++ b/\(secondFile.filename)"
        ]
        var additions = 0
        var deletions = 0
        for r in ranges {
            let slice = Array(ops[r])
            let oldStart = slice.compactMap(\.oldIdx).first ?? 1
            let newStart = slice.compactMap(\.newIdx).first ?? 1
            let oldCount = slice.filter { $0.kind != "+" }.count
            let newCount = slice.filter { $0.kind != "-" }.count
            patchLines.append("@@ -\(oldStart),\(oldCount) +\(newStart),\(newCount) @@")
            for op in slice {
                if op.kind == "+" { additions += 1 }
                else if op.kind == "-" { deletions += 1 }
                patchLines.append("\(op.kind)\(op.text)")
            }
        }

        let patchText = patchLines.joined(separator: "\n") + "\n"
        let dir = try studioOutputDirectory()
        let stemA = safeStem(from: firstFile.filename, fallback: "before")
        let stemB = safeStem(from: secondFile.filename, fallback: "after")
        let outFilename = "\(stemA)-vs-\(stemB).diff"
        let outURL = dir.appending(path: outFilename)
        try? FileManager.default.removeItem(at: outURL)
        try Data(patchText.utf8).write(to: outURL, options: .atomic)

        let summary = additions == 0 && deletions == 0
            ? String(localized: "Files are identical — 0 line differences found.")
            : String(localized: "+\(additions) additions, -\(deletions) deletions across \(ranges.count) hunks.")
        return (makeOutputFile(url: outURL, filename: outFilename), additions, deletions, ranges.count, summary)
    }

    // MARK: Engine 7 — Apple Property List (.plist) & Xcode String Catalog (.xcstrings) Studio

    static func convertOrAuditPlistOrCatalog(
        _ file: IntentFile,
        targetFormat: String = "inspect",
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, summaryText: String, badge: String) {
        onSubProgress?(0.15)
        let ext = URL(filePath: file.filename).pathExtension.lowercased()
        let mat = try materialize(file, fallbackExtension: ext.isEmpty ? "plist" : ext)
        defer { if mat.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: mat.url) } }

        let fmt = targetFormat.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let dir = try studioOutputDirectory()
        let stem = safeStem(from: file.filename, fallback: "Config")

        if ext == "xcstrings" {
            guard let parsed = StudioParsedPlistOrCatalog.parse(url: mat.url),
                  case .stringCatalog(let sourceLang, let totalKeys, let missingTotal, let mismatchCount, let stats, let entries) = parsed.kind else {
                throw StudioAuroraEngineError.catalogParseFailed
            }
            onSubProgress?(0.65)

            if fmt == "csv" {
                var csvLines = ["Key,TranslatedLocales,TotalLocales,MissingLocales,SpecifierMismatch"]
                func esc(_ s: String) -> String { "\"\(s.replacingOccurrences(of: "\"", with: "\"\""))\"" }
                for e in entries {
                    csvLines.append("\(esc(e.key)),\(e.translatedLocales),\(e.totalLocales),\(esc(e.missingLocales.joined(separator: " "))),\(e.hasSpecifierMismatch ? "YES" : "NO")")
                }
                let outFilename = "\(stem)-localization-audit.csv"
                let outURL = dir.appending(path: outFilename)
                try? FileManager.default.removeItem(at: outURL)
                try Data(csvLines.joined(separator: "\n").utf8).write(to: outURL, options: .atomic)
                onSubProgress?(1.0)
                let summary = String(localized: "Audited \(totalKeys) keys across \(stats.count) languages (\(missingTotal) missing, \(mismatchCount) specifier mismatches).")
                return (makeOutputFile(url: outURL, filename: outFilename), summary, "CSV")
            }

            // Copy .xcstrings directly so Chameleon StudioInteractivePlistCatalogStage renders the live coverage matrix!
            let outFilename = "\(stem).xcstrings"
            let outURL = dir.appending(path: outFilename)
            try? FileManager.default.removeItem(at: outURL)
            try FileManager.default.copyItem(at: mat.url, to: outURL)
            onSubProgress?(1.0)
            let summary = String(localized: "Source: \(sourceLang) · \(totalKeys) keys · \(stats.count) languages · \(missingTotal) missing · \(mismatchCount) format mismatches.")
            return (makeOutputFile(url: outURL, filename: outFilename), summary, "\(stats.count) locales")
        }

        // .plist conversion / inspection
        let data = try Data(contentsOf: mat.url, options: .mappedIfSafe)
        var detectedFmt: PropertyListSerialization.PropertyListFormat = .xml
        let obj: Any
        do {
            obj = try PropertyListSerialization.propertyList(from: data, options: [], format: &detectedFmt)
        } catch {
            // Also support JSON -> XML .plist conversion!
            if ext == "json", let jsonObj = try? JSONSerialization.jsonObject(with: data) {
                obj = jsonObj
            } else {
                throw StudioAuroraEngineError.plistParseFailed
            }
        }
        onSubProgress?(0.65)

        if fmt == "json" {
            let safe = StudioParsedPlistOrCatalog.makeJSONSafe(obj, isoFormatter: ISO8601DateFormatter())
            let jsonData = try JSONSerialization.data(withJSONObject: safe, options: [.prettyPrinted, .sortedKeys])
            let outFilename = "\(stem).json"
            let outURL = dir.appending(path: outFilename)
            try? FileManager.default.removeItem(at: outURL)
            try jsonData.write(to: outURL, options: .atomic)
            onSubProgress?(1.0)
            let fromKind = detectedFmt == .binary ? "Binary" : "XML"
            return (
                makeOutputFile(url: outURL, filename: outFilename),
                String(localized: "Converted \(fromKind) .plist to formatted JSON."),
                "JSON"
            )
        }

        if fmt == "binary" || fmt == "bplist" {
            let binData = try PropertyListSerialization.data(fromPropertyList: obj, format: .binary, options: 0)
            let outFilename = "\(stem)-binary.plist"
            let outURL = dir.appending(path: outFilename)
            try? FileManager.default.removeItem(at: outURL)
            try binData.write(to: outURL, options: .atomic)
            onSubProgress?(1.0)
            return (
                makeOutputFile(url: outURL, filename: outFilename),
                String(localized: "Encoded property list to compact Apple Binary .plist."),
                "Binary Plist"
            )
        }

        // Default: export clean readable XML .plist so it opens inside the interactive Chameleon Plist Tree Stage!
        let xmlData = try PropertyListSerialization.data(fromPropertyList: obj, format: .xml, options: 0)
        let outFilename = ext == "json" ? "\(stem).plist" : "\(stem)-xml.plist"
        let outURL = dir.appending(path: outFilename)
        try? FileManager.default.removeItem(at: outURL)
        try xmlData.write(to: outURL, options: .atomic)
        onSubProgress?(1.0)
        let summary = ext == "json"
            ? String(localized: "Converted JSON document to Apple XML .plist.")
            : String(localized: "Decoded \(detectedFmt == .binary ? "Binary" : "XML") .plist to readable XML property list.")
        return (makeOutputFile(url: outURL, filename: outFilename), summary, "XML Plist")
    }

    // MARK: - Internal Imaging / Vision / Text Utilities

    private static func recognizeText(in cgImage: CGImage) async -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        guard (try? handler.perform([request])) != nil else { return "" }
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        return lines.joined(separator: "\n")
    }

    private static func detectFirstBarcode(in cgImage: CGImage) async -> StudioWalletPassBarcode? {
        let request = VNDetectBarcodesRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        guard (try? handler.perform([request])) != nil,
              let obs = request.results?.first(where: { ($0.payloadStringValue?.isEmpty == false) }),
              let payload = obs.payloadStringValue else {
            return nil
        }
        let format: String = switch obs.symbology {
        case .pdf417: "PKBarcodeFormatPDF417"
        case .aztec: "PKBarcodeFormatAztec"
        case .code128: "PKBarcodeFormatCode128"
        default: "PKBarcodeFormatQR"
        }
        return StudioWalletPassBarcode(message: payload, format: format, altText: payload)
    }

    private static func sampleRichDarkBrandRGB(from cgImage: CGImage) -> StudioRGBTuple {
        let side = 18
        var buf = [UInt8](repeating: 0, count: side * side * 4)
        guard let ctx = CGContext(
            data: &buf, width: side, height: side, bitsPerComponent: 8,
            bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return StudioRGBTuple(r: 0.09, g: 0.16, b: 0.29)
        }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
        var bestScore = -1.0
        var best = StudioRGBTuple(r: 0.09, g: 0.16, b: 0.29)
        for i in stride(from: 0, to: buf.count, by: 4) where buf[i + 3] > 200 {
            let r = Double(buf[i]) / 255.0
            let g = Double(buf[i + 1]) / 255.0
            let b = Double(buf[i + 2]) / 255.0
            let mx = max(r, g, b), mn = min(r, g, b)
            let sat = mx > 0 ? (mx - mn) / mx : 0
            let lum = r * 0.299 + g * 0.587 + b * 0.114
            if sat > 0.22 && lum > 0.10 && lum < 0.78 {
                let score = sat * (1.0 - abs(lum - 0.34))
                if score > bestScore {
                    bestScore = score
                    // Deepen slightly so white pass text has effortless Apple HIG contrast
                    let scale = lum > 0.42 ? (0.38 / lum) : 1.0
                    best = StudioRGBTuple(r: r * scale, g: g * scale, b: b * scale)
                }
            }
        }
        return best
    }

    private static func renderPassIconPNG(size: Int, rgb: StudioRGBTuple, initial: String) -> Data {
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil, width: size, height: size, bitsPerComponent: 8,
            bytesPerRow: size * 4, space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return Data() }
        let rect = CGRect(x: 0, y: 0, width: size, height: size)
        ctx.setFillColor(red: min(1, rgb.r + 0.12), green: min(1, rgb.g + 0.16), blue: min(1, rgb.b + 0.22), alpha: 1)
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: CGFloat(size) * 0.24, cornerHeight: CGFloat(size) * 0.24, transform: nil))
        ctx.fillPath()

        let ch = initial.isEmpty ? "S" : initial
        let font = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, CGFloat(size) * 0.52, nil)
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 1, green: 1, blue: 1, alpha: 0.96)
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: ch, attributes: attrs))
        let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
        ctx.textPosition = CGPoint(
            x: (CGFloat(size) - bounds.width) / 2 - bounds.origin.x,
            y: (CGFloat(size) - bounds.height) / 2 - bounds.origin.y
        )
        CTLineDraw(line, ctx)
        guard let cg = ctx.makeImage() else { return Data() }
        return encodePNG(cg)
    }

    private static func renderPassStripPNG(from image: CGImage, width: Int, height: Int) -> Data? {
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        let iw = CGFloat(image.width), ih = CGFloat(image.height)
        let tw = CGFloat(width), th = CGFloat(height)
        let s = max(tw / max(1, iw), th / max(1, ih))
        let drawW = iw * s, drawH = ih * s
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: (tw - drawW) / 2, y: (th - drawH) / 2, width: drawW, height: drawH))
        guard let out = ctx.makeImage() else { return nil }
        return encodePNG(out)
    }

    private static func encodePNG(_ cg: CGImage) -> Data {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            return Data()
        }
        CGImageDestinationAddImage(dest, cg, nil)
        CGImageDestinationFinalize(dest)
        return data as Data
    }

    private static func renderPDFPage(_ page: PDFPage, maxSide: CGFloat) -> CGImage? {
        let box = page.bounds(for: .mediaBox)
        guard box.width > 0 && box.height > 0 else { return nil }
        let scale = min(maxSide / max(box.width, box.height), 2.5)
        let w = max(64, Int((box.width * scale).rounded()))
        let h = max(64, Int((box.height * scale).rounded()))
        guard let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8,
            bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: scale, y: scale)
        page.draw(with: .mediaBox, to: ctx)
        return ctx.makeImage()
    }

    private static func downscaleCGImage(_ cg: CGImage, maxSide: Int) -> CGImage? {
        let s = min(1.0, Double(maxSide) / Double(max(cg.width, cg.height)))
        let w = max(16, Int((Double(cg.width) * s).rounded()))
        let h = max(16, Int((Double(cg.height) * s).rounded()))
        guard let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8,
            bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    private static func loadOrientedCGImage(from url: URL, maxDimension: Int = 2048) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxDimension
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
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
                    if i + 1 < chars.count && chars[i + 1] == "\"" {
                        field.append("\""); i += 2; continue
                    }
                    inQuotes = false
                } else {
                    field.append(c)
                }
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

    private static func activeLocalizedLanguageName() -> String {
        let code = Locale.preferredLanguages.first ?? "en"
        return Locale(identifier: "en").localizedString(forIdentifier: code) ?? "English"
    }

    private static func xmlEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    private static func htmlEscape(_ s: String) -> String {
        xmlEscape(s).replacingOccurrences(of: "\n", with: "<br>")
    }

    private static func studioOutputDirectory() throws -> URL {
        let dir = URL.temporaryDirectory.appending(path: "StudioOutputs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: nil)
        return dir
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
        let tmp = URL.temporaryDirectory.appending(path: "studio-aurora-in-\(UUID().uuidString).\(ext)")
        try file.data.write(to: tmp, options: .atomic)
        return (tmp, true)
    }
}

private nonisolated extension StudioParsedMIDINote {
    func midiNoteSafe(_ value: Int) -> Int {
        max(24, min(108, value))
    }
}
