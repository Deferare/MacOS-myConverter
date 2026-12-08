import Accelerate
import AVFoundation
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import NaturalLanguage
import PDFKit
import UniformTypeIdentifiers
#if canImport(Vision)
import Vision
#endif
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Studio Aether Engine Errors

nonisolated enum StudioAetherEngineError: LocalizedError, Sendable {
    case parallaxCardFailed
    case receiptLedgerFailed
    case beatGridFailed
    case sqlSchemaFailed
    case contrastLabFailed

    var errorDescription: String? {
        switch self {
        case .parallaxCardFailed:
            String(localized: "Unable to synthesize or parse the 3D spatial parallax card.")
        case .receiptLedgerFailed:
            String(localized: "Unable to extract or parse the smart receipt ledger.")
        case .beatGridFailed:
            String(localized: "Unable to analyze or synthesize the interactive beat grid.")
        case .sqlSchemaFailed:
            String(localized: "Unable to synthesize or parse the SQL database schema.")
        case .contrastLabFailed:
            String(localized: "Unable to analyze or synthesize the WCAG color contrast audit.")
        }
    }
}

// MARK: - Shared Result Type

nonisolated struct StudioAetherEngineResult: Sendable {
    let output: StudioOutputFile
    let summaryText: String
    let companionText: String?
}

// MARK: - 1. Spatial 3D Parallax Card Model (.parallax.json)

nonisolated struct StudioParallaxCardDocument: Sendable {
    let title: String
    let subtitle: String
    let themeName: String
    let accentHex: String
    let secondaryHex: String
    let depthScale: Double
    let hasVisionCutout: Bool
    let foregroundPNGBase64: String?
    let backgroundPNGBase64: String?
    let maskPNGBase64: String?
    let swiftUISnippet: String
}

// MARK: - 2. Smart Receipt & Bill Splitter Model (.receipt.json)

nonisolated struct StudioReceiptLineItem: Identifiable, Hashable, Sendable {
    let id: Int
    let name: String
    let quantity: Int
    let price: Double
}

nonisolated struct StudioReceiptLedgerDocument: Sendable {
    let merchant: String
    let dateText: String
    let currencySymbol: String
    let items: [StudioReceiptLineItem]
    let taxAmount: Double
    let sourceLabel: String

    var subtotal: Double {
        items.reduce(0) { $0 + ($1.price * Double(max(1, $1.quantity))) }
    }

    var grandTotal: Double {
        subtotal + taxAmount
    }
}

// MARK: - 3. Audio BPM & Interactive Beat Grid Model (.beatgrid.json)

nonisolated struct StudioBeatTrack: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let symbol: String
    let colorHex: String
    let steps: [Bool] // 16 steps
}

nonisolated struct StudioBeatGridDocument: Sendable {
    let title: String
    let genre: String
    let bpm: Int
    let musicalKey: String
    let swing: Double
    let tracks: [StudioBeatTrack]
}

// MARK: - 4. SQL Schema & ER Diagram Model (.sql)

nonisolated struct StudioSQLColumn: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let dataType: String
    let isPrimaryKey: Bool
    let isForeignKey: Bool
    let isNullable: Bool
    let referencesTable: String?
}

nonisolated struct StudioSQLTable: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let columns: [StudioSQLColumn]
}

nonisolated struct StudioSQLRelation: Identifiable, Hashable, Sendable {
    let id: String
    let fromTable: String
    let fromColumn: String
    let toTable: String
    let toColumn: String
}

nonisolated struct StudioSQLSchemaDocument: Sendable {
    let dialect: String
    let tables: [StudioSQLTable]
    let relations: [StudioSQLRelation]
    let rawSQL: String
}

// MARK: - 5. WCAG Accessibility & Color Contrast Lab Model (.a11y.json)

nonisolated struct StudioContrastPair: Identifiable, Hashable, Sendable {
    let id: Int
    let label: String
    let foregroundHex: String
    let backgroundHex: String
    let ratio: Double
    let passesAA: Bool
    let passesAAA: Bool
    let passesLargeAA: Bool
}

nonisolated struct StudioContrastLabDocument: Sendable {
    let title: String
    let sourceName: String
    let pairs: [StudioContrastPair]
    let swiftUISnippet: String
}

// MARK: - Studio Aether Apple Engines

nonisolated enum StudioAetherAppleEngines {

    // MARK: - Shared Helpers

    private static func makeTempOutputURL(baseName: String, ext: String) -> URL {
        let cleaned = baseName
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let safeBase = cleaned.isEmpty ? "StudioAether" : String(cleaned.prefix(44))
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

    private static func encodeCGImageToPNG(_ cgImage: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data as CFMutableData, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    private static func resizeCIImage(_ image: CIImage, maxDimension: CGFloat) -> CIImage {
        let extent = image.extent
        let maxSide = max(extent.width, extent.height)
        guard maxSide > maxDimension, maxSide > 0 else { return image }
        let scale = maxDimension / maxSide
        return image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
    }

    static func hexToRGB(_ hex: String) -> (r: Double, g: Double, b: Double) {
        let clean = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        guard clean.count == 6, let val = UInt64(clean, radix: 16) else {
            return (0.20, 0.56, 0.98)
        }
        return (
            Double((val >> 16) & 0xFF) / 255.0,
            Double((val >> 8) & 0xFF) / 255.0,
            Double(val & 0xFF) / 255.0
        )
    }

    private static func relativeLuminance(hex: String) -> Double {
        let (r, g, b) = hexToRGB(hex)
        func linearize(_ c: Double) -> Double {
            c <= 0.03928 ? (c / 12.92) : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linearize(r) + 0.7152 * linearize(g) + 0.0722 * linearize(b)
    }

    static func computeWCAGContrastRatio(fgHex: String, bgHex: String) -> Double {
        let l1 = relativeLuminance(hex: fgHex)
        let l2 = relativeLuminance(hex: bgHex)
        let lighter = max(l1, l2)
        let darker = min(l1, l2)
        return (lighter + 0.05) / (darker + 0.05)
    }

    // MARK: - 1. Spatial 3D Parallax Card Studio (.parallax.json)

    private static func buildParallaxSwiftUISnippet(title: String, accentHex: String) -> String {
        """
        // Spatial 3D Liquid Glass Parallax Card (\(title))
        ZStack {
            Image("backgroundLayer").resizable().scaledToFill()
                .offset(x: tiltX * -12, y: tiltY * -12)
            Image("foregroundSubject").resizable().scaledToFit()
                .offset(x: tiltX * 18, y: tiltY * 18)
                .shadow(color: .black.opacity(0.28), radius: 18, y: 12)
        }
        .rotation3DEffect(.degrees(tiltX * 10), axis: (x: 0, y: 1, z: 0))
        .rotation3DEffect(.degrees(tiltY * -10), axis: (x: 1, y: 0, z: 0))
        .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 24))
        // Accent Token: \(accentHex)
        """
    }

    static func parseParallaxCard(from data: Data) -> StudioParallaxCardDocument? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (root["format"] as? String) == "studio-parallax-card-v1" || root["accentHex"] != nil else {
            return nil
        }
        let title = (root["title"] as? String) ?? "Spatial Parallax Card"
        let subtitle = (root["subtitle"] as? String) ?? "Apple Vision Depth Layer"
        let themeName = (root["themeName"] as? String) ?? "Liquid Depth"
        let accentHex = (root["accentHex"] as? String) ?? "#38BDF8"
        let secondaryHex = (root["secondaryHex"] as? String) ?? "#818CF8"
        let depthScale = (root["depthScale"] as? NSNumber)?.doubleValue ?? 1.0
        let hasCutout = (root["hasVisionCutout"] as? Bool) ?? false
        let fg = root["foregroundPNGBase64"] as? String
        let bg = root["backgroundPNGBase64"] as? String
        let mask = root["maskPNGBase64"] as? String
        let snippet = (root["swiftUI"] as? String) ?? buildParallaxSwiftUISnippet(title: title, accentHex: accentHex)
        return StudioParallaxCardDocument(
            title: title,
            subtitle: subtitle,
            themeName: themeName,
            accentHex: accentHex,
            secondaryHex: secondaryHex,
            depthScale: depthScale,
            hasVisionCutout: hasCutout,
            foregroundPNGBase64: fg,
            backgroundPNGBase64: bg,
            maskPNGBase64: mask,
            swiftUISnippet: snippet
        )
    }

    private static func extractDominantPairHex(from cgImage: CGImage) -> (String, String) {
        let side = 24
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let ctx = CGContext(
            data: &pixels,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return ("#38BDF8", "#818CF8") }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))

        var topSum = (r: 0, g: 0, b: 0, c: 0)
        var botSum = (r: 0, g: 0, b: 0, c: 0)
        for y in 0..<side {
            for x in 0..<side {
                let idx = (y * side + x) * 4
                let a = pixels[idx + 3]
                guard a > 120 else { continue }
                if y < side / 2 {
                    topSum.r += Int(pixels[idx]); topSum.g += Int(pixels[idx + 1]); topSum.b += Int(pixels[idx + 2]); topSum.c += 1
                } else {
                    botSum.r += Int(pixels[idx]); botSum.g += Int(pixels[idx + 1]); botSum.b += Int(pixels[idx + 2]); botSum.c += 1
                }
            }
        }
        let c1 = max(1, topSum.c)
        let c2 = max(1, botSum.c)
        let h1 = String(format: "#%02X%02X%02X", topSum.r / c1, topSum.g / c1, topSum.b / c1)
        let h2 = String(format: "#%02X%02X%02X", botSum.r / c2, botSum.g / c2, botSum.b / c2)
        return (h1, h2)
    }

    /// Uses Apple Vision `VNGenerateForegroundInstanceMaskRequest` + CoreImage to separate
    /// subject, soft-bokeh atmospheric background, and depth matte into a live 3D parallax card.
    static func createOrInspectParallaxCard(
        _ files: [URL],
        promptTopic: String?
    ) async throws -> StudioAetherEngineResult {
        if let existing = files.first(where: { $0.lastPathComponent.lowercased().hasSuffix(".parallax.json") }),
           let data = try? Data(contentsOf: existing),
           let doc = parseParallaxCard(from: data) {
            return StudioAetherEngineResult(
                output: makeOutputFile(url: existing, displayFilename: existing.lastPathComponent),
                summaryText: String(localized: "3D Spatial Parallax Card · \(doc.title)"),
                companionText: nil
            )
        }

        var title = "Spatial Liquid Card"
        var subtitle = "Interactive 3D Depth Layer"
        var themeName = "Apple Vision Depth"
        var accentHex = "#38BDF8"
        var secondaryHex = "#818CF8"
        var hasVisionCutout = false
        var fgB64: String?
        var bgB64: String?
        var maskB64: String?

        if let imgURL = files.first(where: { ContentViewModelSupport.isImageInputURL($0) }),
           let src = CGImageSourceCreateWithURL(imgURL as CFURL, nil),
           let cgImage = CGImageSourceCreateImageAtIndex(src, 0, nil) {
            title = imgURL.deletingPathExtension().lastPathComponent
            let pair = extractDominantPairHex(from: cgImage)
            accentHex = pair.0
            secondaryHex = pair.1

            let ciContext = CIContext(options: [.useSoftwareRenderer: false])
            let rawCI = resizeCIImage(CIImage(cgImage: cgImage), maxDimension: 720)
            let targetExtent = rawCI.extent

            // Background layer: subtle optical depth bokeh blur
            let blurredBG = rawCI
                .clampedToExtent()
                .applyingGaussianBlur(sigma: 8.5)
                .cropped(to: targetExtent)
            if let bgCG = ciContext.createCGImage(blurredBG, from: targetExtent),
               let bgData = encodeCGImageToPNG(bgCG) {
                bgB64 = bgData.base64EncodedString()
            }

            #if canImport(Vision)
            if let scaledCG = ciContext.createCGImage(rawCI, from: targetExtent) {
                let handler = VNImageRequestHandler(cgImage: scaledCG, options: [:])
                let request = VNGenerateForegroundInstanceMaskRequest()
                do {
                    try handler.perform([request])
                    if let observation = request.results?.first {
                        let allInstances = observation.allInstances
                        if !allInstances.isEmpty {
                            let maskPixelBuffer = try observation.generateScaledMaskForImage(forInstances: allInstances, from: handler)
                            let maskCI = CIImage(cvPixelBuffer: maskPixelBuffer)
                            let scaleX = targetExtent.width / max(1, maskCI.extent.width)
                            let scaleY = targetExtent.height / max(1, maskCI.extent.height)
                            let alignedMask = maskCI.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))

                            let transparentBG = CIImage(color: .clear).cropped(to: targetExtent)
                            if let blend = CIFilter(name: "CIBlendWithMask") {
                                blend.setValue(rawCI, forKey: kCIInputImageKey)
                                blend.setValue(transparentBG, forKey: kCIInputBackgroundImageKey)
                                blend.setValue(alignedMask, forKey: kCIInputMaskImageKey)
                                if let fgOut = blend.outputImage?.cropped(to: targetExtent),
                                   let fgCG = ciContext.createCGImage(fgOut, from: targetExtent),
                                   let fgData = encodeCGImageToPNG(fgCG) {
                                    fgB64 = fgData.base64EncodedString()
                                    hasVisionCutout = true
                                    subtitle = String(localized: "Vision Subject Lift · \(allInstances.count) foreground mask")
                                }
                            }
                            if let maskCG = ciContext.createCGImage(alignedMask, from: targetExtent),
                               let mData = encodeCGImageToPNG(maskCG) {
                                maskB64 = mData.base64EncodedString()
                            }
                        }
                    }
                } catch {
                    // Fallback to full crisp image as foreground layer if Vision finds no distinct instance
                }
            }
            #endif

            if fgB64 == nil,
               let crispCG = ciContext.createCGImage(rawCI, from: targetExtent),
               let crispData = encodeCGImageToPNG(crispCG) {
                fgB64 = crispData.base64EncodedString()
                subtitle = String(localized: "Optical Depth Parallax Card")
            }
        } else {
            let topic = promptTopic?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !topic.isEmpty {
                title = String(topic.prefix(34))
            }
            themeName = "Liquid Prism 3D"
            subtitle = String(localized: "Interactive 3D Spatial Glass Card")
            let lower = topic.lowercased()
            if lower.contains("sunset") || lower.contains("노을") || lower.contains("warm") {
                accentHex = "#FB7185"; secondaryHex = "#F59E0B"
            } else if lower.contains("emerald") || lower.contains("숲") || lower.contains("mint") {
                accentHex = "#10B981"; secondaryHex = "#06B6D4"
            } else if lower.contains("purple") || lower.contains("보라") || lower.contains("cosmos") || lower.contains("우주") {
                accentHex = "#8B5CF6"; secondaryHex = "#EC4899"
            }
        }

        let snippet = buildParallaxSwiftUISnippet(title: title, accentHex: accentHex)
        var payload: [String: Any] = [
            "format": "studio-parallax-card-v1",
            "title": title,
            "subtitle": subtitle,
            "themeName": themeName,
            "accentHex": accentHex,
            "secondaryHex": secondaryHex,
            "depthScale": 1.0,
            "hasVisionCutout": hasVisionCutout,
            "swiftUI": snippet
        ]
        if let fgB64 { payload["foregroundPNGBase64"] = fgB64 }
        if let bgB64 { payload["backgroundPNGBase64"] = bgB64 }
        if let maskB64 { payload["maskPNGBase64"] = maskB64 }

        let jsonData = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted])
        let baseName = files.first?.deletingPathExtension().lastPathComponent ?? "SpatialCard"
        let outURL = makeTempOutputURL(baseName: baseName, ext: "parallax.json")
        try jsonData.write(to: outURL, options: .atomic)

        return StudioAetherEngineResult(
            output: makeOutputFile(url: outURL, displayFilename: "\(baseName).parallax.json"),
            summaryText: hasVisionCutout
                ? String(localized: "3D Spatial Parallax · Vision subject cutout ready")
                : String(localized: "3D Spatial Parallax · Interactive Liquid Glass card"),
            companionText: nil
        )
    }

    // MARK: - 2. Apple Vision Smart Receipt & Bill Splitter (.receipt.json)

    static func parseReceiptLedger(from data: Data) -> StudioReceiptLedgerDocument? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawItems = root["items"] as? [[String: Any]] else {
            return nil
        }
        let merchant = (root["merchant"] as? String) ?? "Studio Receipt"
        let dateText = (root["date"] as? String) ?? "Today"
        let currency = (root["currencySymbol"] as? String) ?? "₩"
        let tax = (root["tax"] as? NSNumber)?.doubleValue ?? 0
        let sourceLabel = (root["sourceLabel"] as? String) ?? "Apple Vision"
        let items: [StudioReceiptLineItem] = rawItems.enumerated().compactMap { idx, item in
            guard let name = item["name"] as? String, !name.isEmpty else { return nil }
            let qty = (item["quantity"] as? NSNumber)?.intValue ?? 1
            let price = (item["price"] as? NSNumber)?.doubleValue ?? 0
            return StudioReceiptLineItem(id: idx, name: name, quantity: max(1, qty), price: max(0, price))
        }
        guard !items.isEmpty else { return nil }
        return StudioReceiptLedgerDocument(
            merchant: merchant,
            dateText: dateText,
            currencySymbol: currency,
            items: items,
            taxAmount: max(0, tax),
            sourceLabel: sourceLabel
        )
    }

    static func formatMoney(_ amount: Double, currencySymbol: String) -> String {
        if currencySymbol == "₩" || currencySymbol == "¥" {
            let rounded = Int(amount.rounded())
            return "\(currencySymbol)\(rounded.formatted())"
        }
        return String(format: "%@%.2f", currencySymbol, amount)
    }

    static func generateReceiptCSV(for doc: StudioReceiptLedgerDocument) -> String {
        var lines = ["Item,Quantity,UnitPrice,LineTotal"]
        for item in doc.items {
            let escaped = item.name.replacingOccurrences(of: "\"", with: "\"\"")
            let total = item.price * Double(item.quantity)
            lines.append("\"\(escaped)\",\(item.quantity),\(item.price),\(total)")
        }
        if doc.taxAmount > 0 {
            lines.append("\"Tax\",1,\(doc.taxAmount),\(doc.taxAmount)")
        }
        lines.append("\"Total\",1,\(doc.grandTotal),\(doc.grandTotal)")
        return lines.joined(separator: "\n")
    }

    static func generateSplitSummary(for doc: StudioReceiptLedgerDocument, people: Int, tipPercent: Int) -> String {
        let count = max(1, people)
        let tipAmount = doc.grandTotal * (Double(tipPercent) / 100.0)
        let finalTotal = doc.grandTotal + tipAmount
        let perPerson = finalTotal / Double(count)
        let itemLines = doc.items.map { item in
            "- \(item.name) ×\(item.quantity): \(formatMoney(item.price * Double(item.quantity), currencySymbol: doc.currencySymbol))"
        }.joined(separator: "\n")
        return """
        \(doc.merchant) (\(doc.dateText))
        \(itemLines)
        Total (incl. \(tipPercent)% tip): \(formatMoney(finalTotal, currencySymbol: doc.currencySymbol))
        Split (\(count) people): \(formatMoney(perPerson, currencySymbol: doc.currencySymbol)) / person
        """
    }

    private static func recognizeReceiptText(from url: URL) async -> String? {
        let ext = url.pathExtension.lowercased()
        if ext == "pdf", let pdf = PDFDocument(url: url) {
            if let text = pdf.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                return text
            }
        }
        if ["txt", "md", "csv", "json"].contains(ext),
           let raw = try? String(contentsOf: url, encoding: .utf8), !raw.isEmpty {
            return raw
        }

        #if canImport(Vision)
        var targetCGImage: CGImage?
        if ContentViewModelSupport.isImageInputURL(url),
           let src = CGImageSourceCreateWithURL(url as CFURL, nil) {
            targetCGImage = CGImageSourceCreateImageAtIndex(src, 0, nil)
        } else if ext == "pdf", let pdf = PDFDocument(url: url), let page = pdf.page(at: 0) {
            let bounds = page.bounds(for: .mediaBox)
            let scale: CGFloat = min(2.0, 1400.0 / max(1, max(bounds.width, bounds.height)))
            let w = Int(bounds.width * scale)
            let h = Int(bounds.height * scale)
            if let ctx = CGContext(
                data: nil, width: max(1, w), height: max(1, h),
                bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) {
                ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
                ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
                ctx.scaleBy(x: scale, y: scale)
                page.draw(with: .mediaBox, to: ctx)
                targetCGImage = ctx.makeImage()
            }
        }
        guard let cgImage = targetCGImage else { return nil }
        return await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.recognitionLanguages = ["ko-KR", "en-US", "ja-JP"]
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            try? handler.perform([request])
            let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            let joined = lines.joined(separator: "\n")
            return joined.isEmpty ? nil : joined
        }.value
        #else
        return nil
        #endif
    }

    static func createOrInspectReceiptLedger(
        _ files: [URL],
        promptTopic: String?
    ) async throws -> StudioAetherEngineResult {
        if let existing = files.first(where: { $0.lastPathComponent.lowercased().hasSuffix(".receipt.json") }),
           let data = try? Data(contentsOf: existing),
           let doc = parseReceiptLedger(from: data) {
            return StudioAetherEngineResult(
                output: makeOutputFile(url: existing, displayFilename: existing.lastPathComponent),
                summaryText: String(localized: "\(doc.merchant) · \(doc.items.count) items · \(formatMoney(doc.grandTotal, currencySymbol: doc.currencySymbol))"),
                companionText: nil
            )
        }

        var rawSourceText = ""
        var sourceLabel = "Apple Intelligence"
        if let first = files.first, let recognized = await recognizeReceiptText(from: first) {
            rawSourceText = recognized
            sourceLabel = "Apple Vision OCR"
        } else if let topic = promptTopic, !topic.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            rawSourceText = topic
        }

        let parsed = await structureReceiptWithAIOrHeuristics(rawText: rawSourceText)
        let payload: [String: Any] = [
            "format": "studio-receipt-ledger-v1",
            "merchant": parsed.merchant,
            "date": parsed.dateText,
            "currencySymbol": parsed.currencySymbol,
            "tax": parsed.taxAmount,
            "sourceLabel": sourceLabel,
            "items": parsed.items.map { ["name": $0.name, "quantity": $0.quantity, "price": $0.price] }
        ]
        let jsonData = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
        let baseName = files.first?.deletingPathExtension().lastPathComponent ?? "SmartReceipt"
        let outURL = makeTempOutputURL(baseName: baseName, ext: "receipt.json")
        try jsonData.write(to: outURL, options: .atomic)

        let totalStr = formatMoney(parsed.grandTotal, currencySymbol: parsed.currencySymbol)
        return StudioAetherEngineResult(
            output: makeOutputFile(url: outURL, displayFilename: "\(baseName).receipt.json"),
            summaryText: String(localized: "\(parsed.merchant) · \(parsed.items.count) items · \(totalStr)"),
            companionText: nil
        )
    }

    private static func structureReceiptWithAIOrHeuristics(rawText: String) async -> StudioReceiptLedgerDocument {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefersKRW = trimmed.contains("원") || trimmed.contains("₩") || trimmed.range(of: #"[가-힣]"#, options: .regularExpression) != nil
        let defaultCurrency = prefersKRW ? "₩" : "$"

        #if canImport(FoundationModels)
        if !trimmed.isEmpty, case .available = SystemLanguageModel.default.availability {
            do {
                let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(
                    instructions: """
                    Parse the receipt/expense text into a clean line-item list.
                    Return ONLY lines in this exact format:
                    MERCHANT: Store Name
                    CURRENCY: ₩ or $ or € or ¥
                    TAX: numeric tax amount (0 if none)
                    ITEM: Item Name | quantity_int | unit_price_number
                    """
                )
                let reply = try await session.respond(to: String(trimmed.prefix(1800)))
                var merchant = "Studio Receipt"
                var currency = defaultCurrency
                var tax: Double = 0
                var items: [StudioReceiptLineItem] = []
                for line in reply.content.components(separatedBy: .newlines) {
                    if line.hasPrefix("MERCHANT:") {
                        let v = String(line.dropFirst(9)).trimmingCharacters(in: .whitespaces)
                        if !v.isEmpty { merchant = v }
                    } else if line.hasPrefix("CURRENCY:") {
                        let v = String(line.dropFirst(9)).trimmingCharacters(in: .whitespaces)
                        if !v.isEmpty { currency = String(v.prefix(2)) }
                    } else if line.hasPrefix("TAX:") {
                        let num = String(line.dropFirst(4)).filter { "0123456789.".contains($0) }
                        tax = Double(num) ?? 0
                    } else if line.hasPrefix("ITEM:") {
                        let parts = String(line.dropFirst(5)).split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                        if parts.count >= 3 {
                            let name = parts[0]
                            let qty = max(1, Int(parts[1].filter(\.isNumber)) ?? 1)
                            let price = Double(parts[2].filter { "0123456789.".contains($0) }) ?? 0
                            if !name.isEmpty && price > 0 {
                                items.append(StudioReceiptLineItem(id: items.count, name: name, quantity: qty, price: price))
                            }
                        }
                    }
                }
                if !items.isEmpty {
                    let df = DateFormatter(); df.dateFormat = "yyyy.MM.dd"
                    return StudioReceiptLedgerDocument(
                        merchant: merchant,
                        dateText: df.string(from: .now),
                        currencySymbol: currency,
                        items: items,
                        taxAmount: tax,
                        sourceLabel: "Apple Intelligence"
                    )
                }
            } catch {
                // Fall back to deterministic parser below
            }
        }
        #endif

        // Deterministic regex fallback for OCR text lines containing prices
        var items: [StudioReceiptLineItem] = []
        let lines = trimmed.components(separatedBy: .newlines)
        let pricePattern = #"([0-9]{1,3}(?:,[0-9]{3})+|[0-9]+(?:\.[0-9]{1,2})?)\s*(?:원|KRW|USD|\$)?"#
        if let rx = try? NSRegularExpression(pattern: pricePattern) {
            for line in lines {
                let t = line.trimmingCharacters(in: .whitespaces)
                guard t.count >= 3 else { continue }
                let lower = t.lowercased()
                if lower.contains("total") || lower.contains("합계") || lower.contains("부가세") || lower.contains("tax") { continue }
                let ns = t as NSString
                let matches = rx.matches(in: t, range: NSRange(location: 0, length: ns.length))
                if let last = matches.last, let valRange = Range(last.range(at: 1), in: t) {
                    let rawNum = String(t[valRange]).replacingOccurrences(of: ",", with: "")
                    if let price = Double(rawNum), price > 0 {
                        let namePart = String(t[..<valRange.lowerBound])
                            .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "₩$:-·•")))
                        if !namePart.isEmpty {
                            items.append(StudioReceiptLineItem(id: items.count, name: namePart, quantity: 1, price: price))
                        }
                    }
                }
            }
        }

        let df = DateFormatter(); df.dateFormat = "yyyy.MM.dd"
        if !items.isEmpty {
            let merchant = lines.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Receipt"
            return StudioReceiptLedgerDocument(
                merchant: String(merchant.prefix(32)),
                dateText: df.string(from: .now),
                currencySymbol: defaultCurrency,
                items: Array(items.prefix(16)),
                taxAmount: 0,
                sourceLabel: "Apple Vision"
            )
        }

        // Curated interactive sample when invoked without receipt input
        if prefersKRW {
            return StudioReceiptLedgerDocument(
                merchant: "스튜디오 카페 & 브런치",
                dateText: df.string(from: .now),
                currencySymbol: "₩",
                items: [
                    StudioReceiptLineItem(id: 0, name: "아이스 아메리카노", quantity: 2, price: 5000),
                    StudioReceiptLineItem(id: 1, name: "트러플 크루아상", quantity: 1, price: 6800),
                    StudioReceiptLineItem(id: 2, name: "바질 리코타 샐러드", quantity: 1, price: 14500),
                    StudioReceiptLineItem(id: 3, name: "말차 라떼", quantity: 1, price: 6200)
                ],
                taxAmount: 0,
                sourceLabel: "Smart Ledger"
            )
        }
        return StudioReceiptLedgerDocument(
            merchant: "Studio Cafe & Kitchen",
            dateText: df.string(from: .now),
            currencySymbol: "$",
            items: [
                StudioReceiptLineItem(id: 0, name: "Iced Cortado", quantity: 2, price: 5.50),
                StudioReceiptLineItem(id: 1, name: "Avocado Sourdough Toast", quantity: 1, price: 14.00),
                StudioReceiptLineItem(id: 2, name: "Matcha Croissant", quantity: 1, price: 6.50)
            ],
            taxAmount: 2.60,
            sourceLabel: "Smart Ledger"
        )
    }

    // MARK: - 3. Audio BPM, Key & Interactive Beat Grid Studio (.beatgrid.json)

    static func parseBeatGrid(from data: Data) -> StudioBeatGridDocument? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawTracks = root["tracks"] as? [[String: Any]], !rawTracks.isEmpty else {
            return nil
        }
        let title = (root["title"] as? String) ?? "Studio Groove"
        let genre = (root["genre"] as? String) ?? "Electronic"
        let bpm = max(60, min(190, (root["bpm"] as? NSNumber)?.intValue ?? 118))
        let key = (root["musicalKey"] as? String) ?? "C Minor"
        let swing = (root["swing"] as? NSNumber)?.doubleValue ?? 0.0
        let tracks: [StudioBeatTrack] = rawTracks.enumerated().map { idx, t in
            let id = (t["id"] as? String) ?? "track_\(idx)"
            let name = (t["name"] as? String) ?? "Track \(idx + 1)"
            let symbol = (t["symbol"] as? String) ?? "waveform"
            let hex = (t["colorHex"] as? String) ?? "#38BDF8"
            let rawSteps = (t["steps"] as? [Bool]) ?? Array(repeating: false, count: 16)
            var padded = Array(rawSteps.prefix(16))
            while padded.count < 16 { padded.append(false) }
            return StudioBeatTrack(id: id, name: name, symbol: symbol, colorHex: hex, steps: padded)
        }
        return StudioBeatGridDocument(title: title, genre: genre, bpm: bpm, musicalKey: key, swing: swing, tracks: tracks)
    }

    /// Uses AVFoundation + Accelerate (vDSP) to analyze real audio energy envelopes and onset periodicity.
    private static func analyzeAudioBPMAndGroove(from url: URL) async -> (bpm: Int, kickSteps: [Bool], snareSteps: [Bool], hatSteps: [Bool])? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
              let reader = try? AVAssetReader(asset: asset) else {
            return nil
        }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
            AVSampleRateKey: 22050,
            AVNumberOfChannelsKey: 1
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        reader.startReading()

        var samples: [Float] = []
        let maxSamples = 22050 * 24 // analyze up to 24s for crisp speed
        while samples.count < maxSamples, let buf = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buf) else { continue }
            let len = CMBlockBufferGetDataLength(block)
            var data = Data(count: len)
            data.withUnsafeMutableBytes { raw in
                if let base = raw.baseAddress {
                    _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: len, destination: base)
                }
            }
            data.withUnsafeBytes { ptr in
                let floats = ptr.bindMemory(to: Float.self)
                samples.append(contentsOf: floats)
            }
        }
        guard samples.count > 4096 else { return nil }

        // Compute RMS energy envelope in 512-sample windows using Accelerate vDSP
        let hop = 512
        let frameCount = samples.count / hop
        var energies = [Float](repeating: 0, count: frameCount)
        samples.withUnsafeBufferPointer { buf in
            for i in 0..<frameCount {
                var rms: Float = 0
                vDSP_rmsqv(buf.baseAddress! + (i * hop), 1, &rms, vDSP_Length(hop))
                energies[i] = rms
            }
        }
        // Positive first-order flux (onsets)
        var flux = [Float](repeating: 0, count: frameCount)
        for i in 1..<frameCount {
            flux[i] = max(0, energies[i] - energies[i - 1])
        }

        // Autocorrelation over BPM range [72...168]
        let framesPerSec = 22050.0 / Double(hop)
        var bestBPM = 118
        var bestScore: Float = -1
        for bpm in 72...168 {
            let lag = Int(((60.0 / Double(bpm)) * framesPerSec).rounded())
            guard lag > 2, lag < frameCount / 2 else { continue }
            var score: Float = 0
            let limit = frameCount - lag
            vDSP_dotpr(flux, 1, Array(flux[lag..<(lag + limit)]), 1, &score, vDSP_Length(limit))
            if score > bestScore {
                bestScore = score
                bestBPM = bpm
            }
        }

        // Map first bar (4 beats = 16 sixteenth-notes) into tactile pad steps
        let barFrames = max(16, Int(((240.0 / Double(bestBPM)) * framesPerSec).rounded()))
        let stepSpan = max(1, barFrames / 16)
        var stepPeaks = [Float](repeating: 0, count: 16)
        var maxPeak: Float = 0.0001
        for s in 0..<16 {
            let start = s * stepSpan
            let end = min(frameCount, start + stepSpan)
            if start < end {
                let p = energies[start..<end].max() ?? 0
                stepPeaks[s] = p
                if p > maxPeak { maxPeak = p }
            }
        }
        let norm = stepPeaks.map { $0 / maxPeak }
        let kicks = (0..<16).map { idx in (idx % 4 == 0 && norm[idx] > 0.35) || norm[idx] > 0.78 }
        let snares = (0..<16).map { idx in (idx == 4 || idx == 12) || (idx % 4 == 2 && norm[idx] > 0.62) }
        let hats = (0..<16).map { idx in idx % 2 == 0 || norm[idx] > 0.45 }
        return (bestBPM, kicks, snares, hats)
    }

    static func createOrInspectBeatGrid(
        _ files: [URL],
        promptTopic: String?
    ) async throws -> StudioAetherEngineResult {
        if let existing = files.first(where: { $0.lastPathComponent.lowercased().hasSuffix(".beatgrid.json") }),
           let data = try? Data(contentsOf: existing),
           let doc = parseBeatGrid(from: data) {
            return StudioAetherEngineResult(
                output: makeOutputFile(url: existing, displayFilename: existing.lastPathComponent),
                summaryText: String(localized: "\(doc.title) · \(doc.bpm) BPM · \(doc.musicalKey)"),
                companionText: nil
            )
        }

        var title = "Liquid Glass Groove"
        var genre = "House"
        var bpm = 122
        var key = "F Minor"
        var kick =  [true, false, false, false, true, false, false, false, true, false, false, false, true, false, false, false]
        var snare = [false, false, false, false, true, false, false, false, false, false, false, false, true, false, false, false]
        var hat =   [false, false, true, false, false, false, true, false, false, false, true, false, false, false, true, true]
        var synth = [true, false, false, true, false, false, true, false, false, false, true, false, false, true, false, false]

        if let audioURL = files.first(where: { StudioWorkspaceModel.isPureAudioURL($0) || ContentViewModelSupport.isVideoInputURL($0) }),
           let analyzed = await analyzeAudioBPMAndGroove(from: audioURL) {
            title = audioURL.deletingPathExtension().lastPathComponent
            genre = "Accelerate vDSP"
            bpm = analyzed.bpm
            kick = analyzed.kickSteps
            snare = analyzed.snareSteps
            hat = analyzed.hatSteps
        } else {
            let lower = (promptTopic ?? "").lowercased()
            if lower.contains("lofi") || lower.contains("lo-fi") || lower.contains("로파이") || lower.contains("chill") {
                title = "Midnight Lo-Fi"
                genre = "Lo-Fi Hip-Hop"
                bpm = 84
                key = "Eb Major"
                kick =  [true, false, false, false, false, false, false, true, false, false, true, false, false, false, false, false]
                snare = [false, false, false, false, true, false, false, false, false, false, false, false, true, false, false, false]
                hat =   [true, false, true, false, true, false, true, false, true, false, true, false, true, false, true, false]
                synth = [true, false, false, false, false, false, true, false, false, true, false, false, false, false, true, false]
            } else if lower.contains("trap") || lower.contains("트랩") || lower.contains("hip") || lower.contains("힙합") {
                title = "Neon 808 Trap"
                genre = "Trap"
                bpm = 140
                key = "G Minor"
                kick =  [true, false, false, false, false, false, true, false, false, false, true, false, false, false, false, false]
                snare = [false, false, false, false, false, false, false, false, true, false, false, false, false, false, false, false]
                hat =   [true, true, true, false, true, true, true, true, true, false, true, true, true, true, true, false]
                synth = [true, false, false, false, false, true, false, false, false, false, true, false, false, false, true, false]
            } else if lower.contains("synth") || lower.contains("신스") || lower.contains("80s") || lower.contains("retro") {
                title = "Outrun Synthwave"
                genre = "Synthwave"
                bpm = 110
                key = "A Minor"
                kick =  [true, false, false, false, true, false, false, false, true, false, false, false, true, false, false, false]
                snare = [false, false, false, false, true, false, false, false, false, false, false, false, true, false, false, false]
                hat =   [true, false, true, false, true, false, true, false, true, false, true, false, true, false, true, false]
                synth = [true, false, true, false, false, true, false, true, true, false, true, false, false, true, true, false]
            }
            if let rx = try? NSRegularExpression(pattern: #"\b([6-9]\d|1[0-8]\d)\s*bpm\b"#, options: .caseInsensitive),
               let topic = promptTopic,
               let m = rx.firstMatch(in: topic, range: NSRange(location: 0, length: (topic as NSString).length)),
               let r = Range(m.range(at: 1), in: topic),
               let parsedBPM = Int(topic[r]) {
                bpm = parsedBPM
            }
        }

        let tracks: [[String: Any]] = [
            ["id": "kick", "name": "Kick", "symbol": "circle.inset.filled", "colorHex": "#F43F5E", "steps": kick],
            ["id": "snare", "name": "Snare", "symbol": "sparkles", "colorHex": "#F59E0B", "steps": snare],
            ["id": "hat", "name": "Hi-Hat", "symbol": "waveform.path", "colorHex": "#06B6D4", "steps": hat],
            ["id": "synth", "name": "Pluck", "symbol": "music.note", "colorHex": "#8B5CF6", "steps": synth]
        ]
        let payload: [String: Any] = [
            "format": "studio-beat-grid-v1",
            "title": title,
            "genre": genre,
            "bpm": bpm,
            "musicalKey": key,
            "swing": 0.08,
            "tracks": tracks
        ]
        let jsonData = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted])
        let baseName = files.first?.deletingPathExtension().lastPathComponent ?? "StudioBeat"
        let outURL = makeTempOutputURL(baseName: baseName, ext: "beatgrid.json")
        try jsonData.write(to: outURL, options: .atomic)

        return StudioAetherEngineResult(
            output: makeOutputFile(url: outURL, displayFilename: "\(baseName).beatgrid.json"),
            summaryText: String(localized: "\(title) · \(bpm) BPM · \(key) · 16-step live synth"),
            companionText: nil
        )
    }

    // MARK: - 4. Interactive SQL Schema & ER Diagram Studio (.sql)

    static func parseSQLSchema(from sql: String) -> StudioSQLSchemaDocument {
        var tables: [StudioSQLTable] = []
        var relations: [StudioSQLRelation] = []
        let tablePattern = #"CREATE\s+TABLE\s+(?:IF\s+NOT\s+EXISTS\s+)?["`]?([A-Za-z_][A-Za-z0-9_]*)["`]?\s*\(([^;]+?)\);"#
        if let rx = try? NSRegularExpression(pattern: tablePattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) {
            let ns = sql as NSString
            for m in rx.matches(in: sql, range: NSRange(location: 0, length: ns.length)) {
                guard let nameR = Range(m.range(at: 1), in: sql),
                      let bodyR = Range(m.range(at: 2), in: sql) else { continue }
                let tableName = String(sql[nameR])
                let body = String(sql[bodyR])
                var columns: [StudioSQLColumn] = []

                for rawLine in body.components(separatedBy: .newlines) {
                    let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: ","))
                    guard !line.isEmpty, !line.hasPrefix("--") else { continue }
                    let upper = line.uppercased()

                    if upper.hasPrefix("FOREIGN KEY") {
                        let fkPat = #"FOREIGN\s+KEY\s*\(["`]?([A-Za-z_][A-Za-z0-9_]*)["`]?\)\s*REFERENCES\s+["`]?([A-Za-z_][A-Za-z0-9_]*)["`]?\s*\(["`]?([A-Za-z_][A-Za-z0-9_]*)["`]?\)"#
                        if let fkRx = try? NSRegularExpression(pattern: fkPat, options: [.caseInsensitive]),
                           let fm = fkRx.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)),
                           let fromR = Range(fm.range(at: 1), in: line),
                           let toTableR = Range(fm.range(at: 2), in: line),
                           let toColR = Range(fm.range(at: 3), in: line) {
                            let fromCol = String(line[fromR])
                            let toTable = String(line[toTableR])
                            let toCol = String(line[toColR])
                            relations.append(StudioSQLRelation(id: "\(tableName).\(fromCol)->\(toTable).\(toCol)", fromTable: tableName, fromColumn: fromCol, toTable: toTable, toColumn: toCol))
                        }
                        continue
                    }
                    if upper.hasPrefix("PRIMARY KEY") || upper.hasPrefix("CONSTRAINT") || upper.hasPrefix("UNIQUE") || upper.hasPrefix("CHECK") {
                        continue
                    }

                    let parts = line.split(whereSeparator: \.isWhitespace).map(String.init)
                    guard parts.count >= 2 else { continue }
                    let colName = parts[0].trimmingCharacters(in: CharacterSet(charactersIn: "\"`"))
                    let dataType = parts[1].trimmingCharacters(in: CharacterSet(charactersIn: ","))
                    let isPK = upper.contains("PRIMARY KEY")
                    let isNullable = !upper.contains("NOT NULL") && !isPK
                    var refTable: String?
                    if let refRx = try? NSRegularExpression(pattern: #"REFERENCES\s+["`]?([A-Za-z_][A-Za-z0-9_]*)["`]?\s*\(["`]?([A-Za-z_][A-Za-z0-9_]*)["`]?\)"#, options: [.caseInsensitive]),
                       let rm = refRx.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)),
                       let rtR = Range(rm.range(at: 1), in: line),
                       let rcR = Range(rm.range(at: 2), in: line) {
                        let rt = String(line[rtR])
                        let rc = String(line[rcR])
                        refTable = rt
                        relations.append(StudioSQLRelation(id: "\(tableName).\(colName)->\(rt).\(rc)", fromTable: tableName, fromColumn: colName, toTable: rt, toColumn: rc))
                    }
                    columns.append(
                        StudioSQLColumn(
                            id: "\(tableName).\(colName)",
                            name: colName,
                            dataType: dataType,
                            isPrimaryKey: isPK,
                            isForeignKey: refTable != nil || colName.hasSuffix("_id"),
                            isNullable: isNullable,
                            referencesTable: refTable
                        )
                    )
                }

                if !columns.isEmpty {
                    tables.append(StudioSQLTable(id: tableName, name: tableName, columns: columns))
                }
            }
        }
        return StudioSQLSchemaDocument(dialect: "PostgreSQL / SQLite", tables: tables, relations: relations, rawSQL: sql)
    }

    static func generateSwiftDataModel(for table: StudioSQLTable) -> String {
        let className = table.name
            .split(separator: "_")
            .map { $0.capitalized }
            .joined()
        let props = table.columns.map { col -> String in
            let upper = col.dataType.uppercased()
            let swiftType: String
            if upper.contains("INT") { swiftType = "Int" }
            else if upper.contains("BOOL") { swiftType = "Bool" }
            else if upper.contains("DECIMAL") || upper.contains("FLOAT") || upper.contains("DOUBLE") || upper.contains("NUMERIC") { swiftType = "Double" }
            else if upper.contains("TIME") || upper.contains("DATE") { swiftType = "Date" }
            else if upper.contains("UUID") { swiftType = "UUID" }
            else { swiftType = "String" }
            let opt = col.isNullable ? "?" : ""
            let attr = col.isPrimaryKey ? "    @Attribute(.unique) " : "    "
            return "\(attr)var \(col.name): \(swiftType)\(opt)"
        }.joined(separator: "\n")

        return """
        import Foundation
        import SwiftData

        @Model
        final class \(className) {
        \(props)
        }
        """
    }

    static func createOrInspectSQLSchema(
        _ files: [URL],
        promptTopic: String?
    ) async throws -> StudioAetherEngineResult {
        if let existing = files.first(where: { $0.pathExtension.lowercased() == "sql" }),
           let raw = try? String(contentsOf: existing, encoding: .utf8), !raw.isEmpty {
            let doc = parseSQLSchema(from: raw)
            return StudioAetherEngineResult(
                output: makeOutputFile(url: existing, displayFilename: existing.lastPathComponent),
                summaryText: String(localized: "SQL Schema · \(doc.tables.count) tables · \(doc.relations.count) relations"),
                companionText: nil
            )
        }

        var sqlSource = ""
        if let csvURL = files.first(where: { $0.pathExtension.lowercased() == "csv" }),
           let raw = try? String(contentsOf: csvURL, encoding: .utf8),
           let firstLine = raw.components(separatedBy: .newlines).first, !firstLine.isEmpty {
            let tableName = csvURL.deletingPathExtension().lastPathComponent.lowercased().replacingOccurrences(of: " ", with: "_")
            let cols = firstLine.split(separator: ",").map { $0.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\""))) }
            let colDefs = cols.enumerated().map { idx, c -> String in
                let safe = c.isEmpty ? "col_\(idx)" : c.replacingOccurrences(of: " ", with: "_").lowercased()
                return idx == 0 ? "  \(safe) INTEGER PRIMARY KEY," : "  \(safe) TEXT NOT NULL,"
            }
            var lines = colDefs
            if let last = lines.popLast() { lines.append(String(last.dropLast())) }
            sqlSource = "CREATE TABLE \(tableName) (\n\(lines.joined(separator: "\n"))\n);\n"
        }

        if sqlSource.isEmpty {
            sqlSource = await synthesizeSQLWithAI(files: files, promptTopic: promptTopic)
        }

        let baseName = files.first?.deletingPathExtension().lastPathComponent ?? "StudioSchema"
        let outURL = makeTempOutputURL(baseName: baseName, ext: "sql")
        try sqlSource.write(to: outURL, atomically: true, encoding: .utf8)
        let parsed = parseSQLSchema(from: sqlSource)

        return StudioAetherEngineResult(
            output: makeOutputFile(url: outURL, displayFilename: "\(baseName).sql"),
            summaryText: String(localized: "SQL ER Schema · \(max(1, parsed.tables.count)) tables · SwiftData ready"),
            companionText: nil
        )
    }

    private static func synthesizeSQLWithAI(files: [URL], promptTopic: String?) async -> String {
        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            var context = promptTopic ?? "Modern SaaS workspace with users, projects, and conversion jobs"
            if let first = files.first, let raw = try? String(contentsOf: first, encoding: .utf8), !raw.isEmpty {
                context = String(raw.prefix(1400))
            }
            do {
                let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(
                    instructions: "Generate a clean relational SQL DDL schema (.sql) with 3 to 4 CREATE TABLE statements including PRIMARY KEY and REFERENCES foreign keys. Return raw SQL only without markdown fences."
                )
                let reply = try await session.respond(to: context)
                let cleaned = reply.content
                    .replacingOccurrences(of: "```sql", with: "")
                    .replacingOccurrences(of: "```", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if cleaned.uppercased().contains("CREATE TABLE") {
                    return cleaned
                }
            } catch {
                // Fall back to clean template
            }
        }
        #endif

        return """
        CREATE TABLE users (
          id UUID PRIMARY KEY,
          email TEXT NOT NULL UNIQUE,
          display_name TEXT NOT NULL,
          plan_tier TEXT NOT NULL,
          created_at TIMESTAMP NOT NULL
        );

        CREATE TABLE workspaces (
          id UUID PRIMARY KEY,
          owner_id UUID NOT NULL REFERENCES users(id),
          title TEXT NOT NULL,
          accent_hex TEXT NOT NULL,
          created_at TIMESTAMP NOT NULL
        );

        CREATE TABLE studio_jobs (
          id UUID PRIMARY KEY,
          workspace_id UUID NOT NULL REFERENCES workspaces(id),
          source_format TEXT NOT NULL,
          target_format TEXT NOT NULL,
          status TEXT NOT NULL,
          duration_ms INTEGER NOT NULL
        );
        """
    }

    // MARK: - 5. WCAG Color Contrast & Accessibility Lab (.a11y.json)

    static func parseContrastLab(from data: Data) -> StudioContrastLabDocument? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawPairs = root["pairs"] as? [[String: Any]], !rawPairs.isEmpty else {
            return nil
        }
        let title = (root["title"] as? String) ?? "WCAG Contrast Audit"
        let sourceName = (root["sourceName"] as? String) ?? "Studio Palette"
        let pairs: [StudioContrastPair] = rawPairs.enumerated().compactMap { idx, item in
            guard let fg = item["fg"] as? String, let bg = item["bg"] as? String else { return nil }
            let label = (item["label"] as? String) ?? "Pair \(idx + 1)"
            let ratio = computeWCAGContrastRatio(fgHex: fg, bgHex: bg)
            return StudioContrastPair(
                id: idx,
                label: label,
                foregroundHex: fg.uppercased(),
                backgroundHex: bg.uppercased(),
                ratio: ratio,
                passesAA: ratio >= 4.5,
                passesAAA: ratio >= 7.0,
                passesLargeAA: ratio >= 3.0
            )
        }
        guard !pairs.isEmpty else { return nil }
        let snippet = generateSwiftUIColorTokens(for: pairs)
        return StudioContrastLabDocument(title: title, sourceName: sourceName, pairs: pairs, swiftUISnippet: snippet)
    }

    static func generateSwiftUIColorTokens(for pairs: [StudioContrastPair]) -> String {
        let lines = pairs.enumerated().map { idx, pair in
            let (fr, fg, fb) = hexToRGB(pair.foregroundHex)
            let (br, bg, bb) = hexToRGB(pair.backgroundHex)
            return String(
                format: "    static let pair%dForeground = Color(red: %.3f, green: %.3f, blue: %.3f) // %@\n    static let pair%dBackground = Color(red: %.3f, green: %.3f, blue: %.3f) // %@ (%.2f:1)",
                idx + 1, fr, fg, fb, pair.foregroundHex,
                idx + 1, br, bg, bb, pair.backgroundHex, pair.ratio
            )
        }.joined(separator: "\n")
        return "extension Color {\n\(lines)\n}"
    }

    static func createOrInspectContrastLab(
        _ files: [URL],
        promptTopic: String?
    ) async throws -> StudioAetherEngineResult {
        if let existing = files.first(where: { $0.lastPathComponent.lowercased().hasSuffix(".a11y.json") }),
           let data = try? Data(contentsOf: existing),
           let doc = parseContrastLab(from: data) {
            let passing = doc.pairs.filter(\.passesAA).count
            return StudioAetherEngineResult(
                output: makeOutputFile(url: existing, displayFilename: existing.lastPathComponent),
                summaryText: String(localized: "WCAG Audit · \(passing)/\(doc.pairs.count) pairs pass AA"),
                companionText: nil
            )
        }

        var sourceName = "Liquid Glass UI"
        var rawPairs: [(label: String, fg: String, bg: String)] = []

        if let imgURL = files.first(where: { ContentViewModelSupport.isImageInputURL($0) }),
           let src = CGImageSourceCreateWithURL(imgURL as CFURL, nil),
           let cgImage = CGImageSourceCreateImageAtIndex(src, 0, nil) {
            sourceName = imgURL.deletingPathExtension().lastPathComponent
            let (topHex, botHex) = extractDominantPairHex(from: cgImage)
            rawPairs = [
                ("Primary on Light", topHex, "#FFFFFF"),
                ("Primary on Dark", topHex, "#0F172A"),
                ("Secondary on Light", botHex, "#F8FAFC"),
                ("White on Primary", "#FFFFFF", topHex)
            ]
        } else if let topic = promptTopic {
            let hexRx = try? NSRegularExpression(pattern: #"#[0-9A-Fa-f]{6}"#)
            let ns = topic as NSString
            let found = hexRx?.matches(in: topic, range: NSRange(location: 0, length: ns.length))
                .compactMap { Range($0.range, in: topic).map { String(topic[$0]).uppercased() } } ?? []
            if found.count >= 2 {
                rawPairs = [
                    ("Custom Pair", found[0], found[1]),
                    ("Inverted Pair", found[1], found[0]),
                    ("On Pure White", found[0], "#FFFFFF"),
                    ("On Midnight", found[0], "#0B1120")
                ]
            }
        }

        if rawPairs.isEmpty {
            rawPairs = [
                ("Primary Ink", "#0F172A", "#F8FAFC"),
                ("Liquid Ocean", "#FFFFFF", "#0369A1"),
                ("Electric Violet", "#FFFFFF", "#6D28D9"),
                ("Warm Amber Accent", "#1C1917", "#F59E0B")
            ]
        }

        let payload: [String: Any] = [
            "format": "studio-wcag-contrast-v1",
            "title": "WCAG 2.1 Contrast Lab",
            "sourceName": sourceName,
            "pairs": rawPairs.map { ["label": $0.label, "fg": $0.fg, "bg": $0.bg] }
        ]
        let jsonData = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted])
        let baseName = files.first?.deletingPathExtension().lastPathComponent ?? "ContrastAudit"
        let outURL = makeTempOutputURL(baseName: baseName, ext: "a11y.json")
        try jsonData.write(to: outURL, options: .atomic)

        let doc = parseContrastLab(from: jsonData)
        let passing = doc?.pairs.filter(\.passesAA).count ?? rawPairs.count
        return StudioAetherEngineResult(
            output: makeOutputFile(url: outURL, displayFilename: "\(baseName).a11y.json"),
            summaryText: String(localized: "WCAG 2.1 Contrast Lab · \(passing)/\(rawPairs.count) AA pass · Vision Simulator"),
            companionText: nil
        )
    }
}
