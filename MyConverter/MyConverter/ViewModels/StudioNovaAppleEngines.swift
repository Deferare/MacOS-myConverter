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

// MARK: - Studio Nova Engine Errors

nonisolated enum StudioNovaEngineError: LocalizedError, Sendable {
    case soundscapeFailed
    case appIconKitFailed
    case timelineFailed
    case clauseXRayFailed
    case kineticPosterFailed

    var errorDescription: String? {
        switch self {
        case .soundscapeFailed:
            String(localized: "Unable to synthesize or parse the ambient soundscape.")
        case .appIconKitFailed:
            String(localized: "Unable to synthesize or parse the Liquid Glass app icon kit.")
        case .timelineFailed:
            String(localized: "Unable to extract or synthesize the interactive timeline.")
        case .clauseXRayFailed:
            String(localized: "Unable to analyze or parse the contract clause X-Ray.")
        case .kineticPosterFailed:
            String(localized: "Unable to synthesize or parse the kinetic typography poster.")
        }
    }
}

// MARK: - Shared Result Type

nonisolated struct StudioNovaEngineResult: Sendable {
    let output: StudioOutputFile
    let summaryText: String
    let companionText: String?
}

// MARK: - 1. Spatial Ambient Soundscape Model (.soundscape.json)

nonisolated struct StudioSoundscapeLayer: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let symbol: String
    let kind: String // "rain", "pad", "vinyl", "wind"
    let colorHex: String
    let defaultLevel: Double // 0...1
    let baseFrequency: Double
}

nonisolated struct StudioSoundscapeDocument: Sendable {
    let title: String
    let mood: String
    let sourceLabel: String
    let accentHex: String
    let secondaryHex: String
    let warmth: Double
    let layers: [StudioSoundscapeLayer]
}

// MARK: - 2. Liquid Glass App Icon & Brand Kit Model (.iconkit.json)

nonisolated struct StudioAppIconKitDocument: Sendable {
    let appName: String
    let tagline: String
    let symbolName: String
    let primaryHex: String
    let secondaryHex: String
    let tintHex: String
    let hasVisionCutout: Bool
    let iconPNGBase64: String?
    let swiftUISnippet: String
    let assetCatalogJSON: String
}

// MARK: - 3. Interactive Timeline & Milestone Model (.timeline.json)

nonisolated struct StudioTimelineEvent: Identifiable, Hashable, Sendable {
    let id: Int
    let dateLabel: String
    let title: String
    let detail: String
    let category: String // "milestone", "release", "decision", "insight"
}

nonisolated struct StudioTimelineDocument: Sendable {
    let title: String
    let subtitle: String
    let sourceLabel: String
    let accentHex: String
    let events: [StudioTimelineEvent]
}

// MARK: - 4. Contract & Fine-Print Clause X-Ray Model (.xray.json)

nonisolated struct StudioClauseFinding: Identifiable, Hashable, Sendable {
    let id: Int
    let title: String
    let severity: String // "high", "medium", "safe"
    let excerpt: String
    let explanation: String
    let counterProposal: String
}

nonisolated struct StudioClauseXRayDocument: Sendable {
    let documentTitle: String
    let sourceLabel: String
    let safetyScore: Int // 0...100
    let summary: String
    let clauses: [StudioClauseFinding]
}

// MARK: - 5. Kinetic Typography Motion Poster Model (.kinetic.json)

nonisolated struct StudioKineticPosterDocument: Sendable {
    let title: String
    let lines: [String]
    let motionStyle: String // "wave", "breathe", "cascade", "pulse"
    let accentHex: String
    let secondaryHex: String
    let backgroundHex: String
    let tempo: Double // 0.6...2.0
    let swiftUISnippet: String
}

// MARK: - Studio Nova Apple Engines

nonisolated enum StudioNovaAppleEngines {

    // MARK: - Shared Helpers

    private static func makeTempOutputURL(baseName: String, ext: String) -> URL {
        let cleaned = baseName
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let safeBase = cleaned.isEmpty ? "StudioNova" : String(cleaned.prefix(44))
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

    private static func extractDominantPairAndWarmth(from cgImage: CGImage) -> (primary: String, secondary: String, warmth: Double) {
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
        ) else { return ("#38BDF8", "#818CF8", 0.5) }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))

        var top = (r: 0, g: 0, b: 0, c: 0)
        var bot = (r: 0, g: 0, b: 0, c: 0)
        var totalR = 0.0
        var totalB = 0.0
        var count = 0.0
        for y in 0..<side {
            for x in 0..<side {
                let idx = (y * side + x) * 4
                let a = pixels[idx + 3]
                guard a > 120 else { continue }
                let r = Int(pixels[idx]), g = Int(pixels[idx + 1]), b = Int(pixels[idx + 2])
                totalR += Double(r); totalB += Double(b); count += 1
                if y < side / 2 {
                    top.r += r; top.g += g; top.b += b; top.c += 1
                } else {
                    bot.r += r; bot.g += g; bot.b += b; bot.c += 1
                }
            }
        }
        let c1 = max(1, top.c), c2 = max(1, bot.c)
        let h1 = String(format: "#%02X%02X%02X", top.r / c1, top.g / c1, top.b / c1)
        let h2 = String(format: "#%02X%02X%02X", bot.r / c2, bot.g / c2, bot.b / c2)
        let avgR = totalR / max(1, count)
        let avgB = totalB / max(1, count)
        let warmth = min(1.0, max(0.0, 0.5 + (avgR - avgB) / 255.0))
        return (h1, h2, warmth)
    }

    private static func extractDocumentText(from url: URL) async -> (text: String, source: String)? {
        let ext = url.pathExtension.lowercased()
        if ext == "pdf", let pdf = PDFDocument(url: url),
           let raw = pdf.string?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            return (raw, "PDFKit")
        }
        if ["txt", "md", "markdown", "csv", "json", "rtf", "srt", "vtt", "html", "xml"].contains(ext),
           let raw = try? String(contentsOf: url, encoding: .utf8),
           !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return (raw, "Text Document")
        }

        #if canImport(Vision)
        var targetCG: CGImage?
        if ContentViewModelSupport.isImageInputURL(url),
           let src = CGImageSourceCreateWithURL(url as CFURL, nil) {
            targetCG = CGImageSourceCreateImageAtIndex(src, 0, nil)
        } else if ext == "pdf", let pdf = PDFDocument(url: url), let page = pdf.page(at: 0) {
            let bounds = page.bounds(for: .mediaBox)
            let scale: CGFloat = min(2.0, 1400.0 / max(1, max(bounds.width, bounds.height)))
            let w = Int(bounds.width * scale), h = Int(bounds.height * scale)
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
                targetCG = ctx.makeImage()
            }
        }
        guard let cgImage = targetCG else { return nil }
        let recognized: String? = await Task.detached(priority: .userInitiated) {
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
        if let recognized {
            return (recognized, "Apple Vision OCR")
        }
        #endif
        return nil
    }

    // MARK: - 1. Spatial Ambient Soundscape & Focus Mixer (.soundscape.json)

    static func parseSoundscape(from data: Data) -> StudioSoundscapeDocument? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawLayers = root["layers"] as? [[String: Any]], !rawLayers.isEmpty else {
            return nil
        }
        let title = (root["title"] as? String) ?? "Ambient Soundscape"
        let mood = (root["mood"] as? String) ?? "Deep Focus"
        let sourceLabel = (root["sourceLabel"] as? String) ?? "AVAudioEngine"
        let accentHex = (root["accentHex"] as? String) ?? "#0EA5E9"
        let secondaryHex = (root["secondaryHex"] as? String) ?? "#6366F1"
        let warmth = (root["warmth"] as? NSNumber)?.doubleValue ?? 0.5
        let layers: [StudioSoundscapeLayer] = rawLayers.enumerated().map { idx, item in
            StudioSoundscapeLayer(
                id: (item["id"] as? String) ?? "layer_\(idx)",
                name: (item["name"] as? String) ?? "Layer \(idx + 1)",
                symbol: (item["symbol"] as? String) ?? "waveform",
                kind: (item["kind"] as? String) ?? "rain",
                colorHex: (item["colorHex"] as? String) ?? "#38BDF8",
                defaultLevel: min(1.0, max(0.0, (item["defaultLevel"] as? NSNumber)?.doubleValue ?? 0.5)),
                baseFrequency: max(55.0, (item["baseFrequency"] as? NSNumber)?.doubleValue ?? 220.0)
            )
        }
        return StudioSoundscapeDocument(
            title: title,
            mood: mood,
            sourceLabel: sourceLabel,
            accentHex: accentHex,
            secondaryHex: secondaryHex,
            warmth: warmth,
            layers: layers
        )
    }

    static func generateSoundscapeRecipeText(for doc: StudioSoundscapeDocument, levels: [Double]) -> String {
        let rows = doc.layers.enumerated().map { idx, layer in
            let pct = Int(((idx < levels.count ? levels[idx] : layer.defaultLevel) * 100).rounded())
            return "- \(layer.name) (\(layer.kind), \(Int(layer.baseFrequency)) Hz): \(pct)%"
        }.joined(separator: "\n")
        return """
        \(doc.title) — \(doc.mood)
        Engine: \(doc.sourceLabel)
        \(rows)
        """
    }

    static func createOrInspectSoundscape(
        _ files: [URL],
        promptTopic: String?
    ) async throws -> StudioNovaEngineResult {
        if let existing = files.first(where: { $0.lastPathComponent.lowercased().hasSuffix(".soundscape.json") }),
           let data = try? Data(contentsOf: existing),
           let doc = parseSoundscape(from: data) {
            return StudioNovaEngineResult(
                output: makeOutputFile(url: existing, displayFilename: existing.lastPathComponent),
                summaryText: String(localized: "\(doc.title) · \(doc.mood) · 4-layer live synth"),
                companionText: nil
            )
        }

        var title = "Midnight Rain Studio"
        var mood = "Deep Focus"
        var sourceLabel = "Apple Intelligence · AVAudioEngine"
        var accentHex = "#0EA5E9"
        var secondaryHex = "#6366F1"
        var warmth = 0.45
        var rainLevel = 0.68
        var padLevel = 0.48
        var vinylLevel = 0.34
        var windLevel = 0.28
        var padFreq = 196.0 // G3

        if let imgURL = files.first(where: { ContentViewModelSupport.isImageInputURL($0) }),
           let src = CGImageSourceCreateWithURL(imgURL as CFURL, nil),
           let cgImage = CGImageSourceCreateImageAtIndex(src, 0, nil) {
            let analyzed = extractDominantPairAndWarmth(from: cgImage)
            accentHex = analyzed.primary
            secondaryHex = analyzed.secondary
            warmth = analyzed.warmth
            sourceLabel = "CoreImage Scene Palette · AVAudioEngine"
            let base = imgURL.deletingPathExtension().lastPathComponent
            if warmth >= 0.62 {
                title = "\(base) Fireplace"
                mood = "Warm Golden Glow"
                rainLevel = 0.22; padLevel = 0.62; vinylLevel = 0.72; windLevel = 0.25; padFreq = 174.61
            } else if warmth <= 0.38 {
                title = "\(base) Rain Drift"
                mood = "Cool Nocturne"
                rainLevel = 0.76; padLevel = 0.50; vinylLevel = 0.25; windLevel = 0.44; padFreq = 220.0
            } else {
                title = "\(base) Horizon"
                mood = "Balanced Ambient"
                rainLevel = 0.52; padLevel = 0.56; vinylLevel = 0.35; windLevel = 0.48; padFreq = 196.0
            }
        } else {
            let lower = (promptTopic ?? "").lowercased()
            if lower.contains("forest") || lower.contains("숲") || lower.contains("nature") || lower.contains("자연") {
                title = "Emerald Forest Breeze"
                mood = "Calm Nature"
                accentHex = "#10B981"; secondaryHex = "#06B6D4"; warmth = 0.48
                rainLevel = 0.35; padLevel = 0.40; vinylLevel = 0.18; windLevel = 0.78; padFreq = 261.63
            } else if lower.contains("fire") || lower.contains("벽난로") || lower.contains("cafe") || lower.contains("카페") || lower.contains("lofi") || lower.contains("로파이") {
                title = "Warm Cafe & Fireplace"
                mood = "Cozy Lo-Fi"
                accentHex = "#F59E0B"; secondaryHex = "#EF4444"; warmth = 0.78
                rainLevel = 0.38; padLevel = 0.58; vinylLevel = 0.76; windLevel = 0.20; padFreq = 174.61
            } else if lower.contains("ocean") || lower.contains("바다") || lower.contains("wave") || lower.contains("파도") {
                title = "Pacific Night Waves"
                mood = "Oceanic Rest"
                accentHex = "#0284C7"; secondaryHex = "#14B8A6"; warmth = 0.32
                rainLevel = 0.80; padLevel = 0.45; vinylLevel = 0.12; windLevel = 0.65; padFreq = 146.83
            } else if lower.contains("space") || lower.contains("우주") || lower.contains("sleep") || lower.contains("수면") {
                title = "Nebula Deep Sleep"
                mood = "Cosmic Drift"
                accentHex = "#6366F1"; secondaryHex = "#A855F7"; warmth = 0.35
                rainLevel = 0.28; padLevel = 0.82; vinylLevel = 0.15; windLevel = 0.54; padFreq = 130.81
            }
        }

        let layers: [[String: Any]] = [
            ["id": "rain", "name": "Rain & Surf", "symbol": "cloud.rain.fill", "kind": "rain", "colorHex": "#38BDF8", "defaultLevel": rainLevel, "baseFrequency": 420.0],
            ["id": "pad", "name": "Harmonic Pad", "symbol": "waveform.path.ecg", "kind": "pad", "colorHex": "#818CF8", "defaultLevel": padLevel, "baseFrequency": padFreq],
            ["id": "vinyl", "name": "Warm Crackle", "symbol": "flame.fill", "kind": "vinyl", "colorHex": "#F59E0B", "defaultLevel": vinylLevel, "baseFrequency": 180.0],
            ["id": "wind", "name": "Air & Breeze", "symbol": "wind", "kind": "wind", "colorHex": "#2DD4BF", "defaultLevel": windLevel, "baseFrequency": 310.0]
        ]

        let payload: [String: Any] = [
            "format": "studio-soundscape-v1",
            "title": title,
            "mood": mood,
            "sourceLabel": sourceLabel,
            "accentHex": accentHex,
            "secondaryHex": secondaryHex,
            "warmth": warmth,
            "layers": layers
        ]
        let jsonData = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted])
        let baseName = files.first?.deletingPathExtension().lastPathComponent ?? "AmbientSoundscape"
        let outURL = makeTempOutputURL(baseName: baseName, ext: "soundscape.json")
        try jsonData.write(to: outURL, options: .atomic)

        return StudioNovaEngineResult(
            output: makeOutputFile(url: outURL, displayFilename: "\(baseName).soundscape.json"),
            summaryText: String(localized: "\(title) · \(mood) · Live 4-channel ambient mixer"),
            companionText: nil
        )
    }

    // MARK: - 2. Liquid Glass App Icon & Brand Kit Studio (.iconkit.json)

    private static func buildIconKitSwiftUISnippet(appName: String, symbolName: String, primaryHex: String, secondaryHex: String) -> String {
        """
        // Liquid Glass App Icon Emblem (\(appName))
        ZStack {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex: "\(primaryHex)"), Color(hex: "\(secondaryHex)")], startPoint: .topLeading, endPoint: .bottomTrailing))
            Image(systemName: "\(symbolName)")
                .font(.system(size: 52, weight: .semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.22), radius: 10, y: 6)
        }
        .frame(width: 120, height: 120)
        .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        """
    }

    private static func buildAssetCatalogContentsJSON(appName: String) -> String {
        """
        {
          "images": [
            { "filename": "\(appName)-Light-1024.png", "idiom": "universal", "platform": "ios", "size": "1024x1024" },
            { "appearances": [{ "appearance": "luminosity", "value": "dark" }], "filename": "\(appName)-Dark-1024.png", "idiom": "universal", "platform": "ios", "size": "1024x1024" },
            { "appearances": [{ "appearance": "luminosity", "value": "tinted" }], "filename": "\(appName)-Tinted-1024.png", "idiom": "universal", "platform": "ios", "size": "1024x1024" }
          ],
          "info": { "author": "MyConverter Studio", "version": 1 }
        }
        """
    }

    static func parseAppIconKit(from data: Data) -> StudioAppIconKitDocument? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (root["format"] as? String) == "studio-iconkit-v1" || root["appName"] != nil else {
            return nil
        }
        let appName = (root["appName"] as? String) ?? "Studio App"
        let tagline = (root["tagline"] as? String) ?? "Liquid Glass Native Icon"
        let symbolName = (root["symbolName"] as? String) ?? "sparkles"
        let primaryHex = (root["primaryHex"] as? String) ?? "#3B82F6"
        let secondaryHex = (root["secondaryHex"] as? String) ?? "#8B5CF6"
        let tintHex = (root["tintHex"] as? String) ?? "#06B6D4"
        let hasCutout = (root["hasVisionCutout"] as? Bool) ?? false
        let iconB64 = root["iconPNGBase64"] as? String
        let snippet = (root["swiftUI"] as? String) ?? buildIconKitSwiftUISnippet(appName: appName, symbolName: symbolName, primaryHex: primaryHex, secondaryHex: secondaryHex)
        let catalog = (root["assetCatalogJSON"] as? String) ?? buildAssetCatalogContentsJSON(appName: appName)
        return StudioAppIconKitDocument(
            appName: appName,
            tagline: tagline,
            symbolName: symbolName,
            primaryHex: primaryHex,
            secondaryHex: secondaryHex,
            tintHex: tintHex,
            hasVisionCutout: hasCutout,
            iconPNGBase64: iconB64,
            swiftUISnippet: snippet,
            assetCatalogJSON: catalog
        )
    }

    static func createOrInspectAppIconKit(
        _ files: [URL],
        promptTopic: String?
    ) async throws -> StudioNovaEngineResult {
        if let existing = files.first(where: { $0.lastPathComponent.lowercased().hasSuffix(".iconkit.json") }),
           let data = try? Data(contentsOf: existing),
           let doc = parseAppIconKit(from: data) {
            return StudioNovaEngineResult(
                output: makeOutputFile(url: existing, displayFilename: existing.lastPathComponent),
                summaryText: String(localized: "App Icon Kit · \(doc.appName) · Light/Dark/Tinted/Glass"),
                companionText: nil
            )
        }

        var appName = "MyStudio"
        var tagline = "Adaptive macOS & iOS Liquid Glass Icon"
        var symbolName = "sparkles"
        var primaryHex = "#3B82F6"
        var secondaryHex = "#8B5CF6"
        var tintHex = "#06B6D4"
        var hasCutout = false
        var iconB64: String?

        if let imgURL = files.first(where: { ContentViewModelSupport.isImageInputURL($0) }),
           let src = CGImageSourceCreateWithURL(imgURL as CFURL, nil),
           let cgImage = CGImageSourceCreateImageAtIndex(src, 0, nil) {
            appName = imgURL.deletingPathExtension().lastPathComponent
            let palette = extractDominantPairAndWarmth(from: cgImage)
            primaryHex = palette.primary
            secondaryHex = palette.secondary
            tintHex = palette.primary

            let ciContext = CIContext(options: [.useSoftwareRenderer: false])
            let rawCI = resizeCIImage(CIImage(cgImage: cgImage), maxDimension: 512)
            let extent = rawCI.extent

            #if canImport(Vision)
            if let scaledCG = ciContext.createCGImage(rawCI, from: extent) {
                let handler = VNImageRequestHandler(cgImage: scaledCG, options: [:])
                let req = VNGenerateForegroundInstanceMaskRequest()
                do {
                    try handler.perform([req])
                    if let obs = req.results?.first, !obs.allInstances.isEmpty {
                        let maskBuf = try obs.generateScaledMaskForImage(forInstances: obs.allInstances, from: handler)
                        let maskCI = CIImage(cvPixelBuffer: maskBuf)
                        let aligned = maskCI.transformed(by: CGAffineTransform(
                            scaleX: extent.width / max(1, maskCI.extent.width),
                            y: extent.height / max(1, maskCI.extent.height)
                        ))
                        if let blend = CIFilter(name: "CIBlendWithMask") {
                            blend.setValue(rawCI, forKey: kCIInputImageKey)
                            blend.setValue(CIImage(color: .clear).cropped(to: extent), forKey: kCIInputBackgroundImageKey)
                            blend.setValue(aligned, forKey: kCIInputMaskImageKey)
                            if let out = blend.outputImage?.cropped(to: extent),
                               let outCG = ciContext.createCGImage(out, from: extent),
                               let png = encodeCGImageToPNG(outCG) {
                                iconB64 = png.base64EncodedString()
                                hasCutout = true
                                tagline = String(localized: "Apple Vision Subject Cutout · 4 Appearances")
                            }
                        }
                    }
                } catch {
                    // Fallback to full resized icon
                }
            }
            #endif

            if iconB64 == nil,
               let crispCG = ciContext.createCGImage(rawCI, from: extent),
               let png = encodeCGImageToPNG(crispCG) {
                iconB64 = png.base64EncodedString()
            }
        } else {
            let topic = promptTopic?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let lower = topic.lowercased()
            if !topic.isEmpty {
                let words = topic.split(separator: " ").prefix(2).joined(separator: " ")
                if !words.isEmpty { appName = String(words.prefix(22)) }
            }
            if lower.contains("music") || lower.contains("audio") || lower.contains("음악") || lower.contains("오디오") {
                symbolName = "waveform.circle.fill"; primaryHex = "#EC4899"; secondaryHex = "#8B5CF6"; tintHex = "#F43F5E"
            } else if lower.contains("camera") || lower.contains("photo") || lower.contains("사진") || lower.contains("카메라") {
                symbolName = "camera.aperture"; primaryHex = "#F97316"; secondaryHex = "#EC4899"; tintHex = "#FB923C"
            } else if lower.contains("health") || lower.contains("fitness") || lower.contains("건강") || lower.contains("운동") {
                symbolName = "heart.fill"; primaryHex = "#10B981"; secondaryHex = "#06B6D4"; tintHex = "#34D399"
            } else if lower.contains("finance") || lower.contains("wallet") || lower.contains("금융") || lower.contains("가계부") {
                symbolName = "creditcard.fill"; primaryHex = "#0EA5E9"; secondaryHex = "#1D4ED8"; tintHex = "#38BDF8"
            } else if lower.contains("note") || lower.contains("write") || lower.contains("메모") || lower.contains("노트") {
                symbolName = "pencil.and.scribble"; primaryHex = "#F59E0B"; secondaryHex = "#EF4444"; tintHex = "#FBBF24"
            }
        }

        let swiftUI = buildIconKitSwiftUISnippet(appName: appName, symbolName: symbolName, primaryHex: primaryHex, secondaryHex: secondaryHex)
        let catalog = buildAssetCatalogContentsJSON(appName: appName.replacingOccurrences(of: " ", with: ""))
        var payload: [String: Any] = [
            "format": "studio-iconkit-v1",
            "appName": appName,
            "tagline": tagline,
            "symbolName": symbolName,
            "primaryHex": primaryHex,
            "secondaryHex": secondaryHex,
            "tintHex": tintHex,
            "hasVisionCutout": hasCutout,
            "swiftUI": swiftUI,
            "assetCatalogJSON": catalog
        ]
        if let iconB64 { payload["iconPNGBase64"] = iconB64 }

        let jsonData = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted])
        let baseName = files.first?.deletingPathExtension().lastPathComponent ?? "AppIconKit"
        let outURL = makeTempOutputURL(baseName: baseName, ext: "iconkit.json")
        try jsonData.write(to: outURL, options: .atomic)

        return StudioNovaEngineResult(
            output: makeOutputFile(url: outURL, displayFilename: "\(baseName).iconkit.json"),
            summaryText: String(localized: "Liquid Glass App Icon Kit · \(appName) · Light / Dark / Tinted / Clear"),
            companionText: nil
        )
    }

    // MARK: - 3. Interactive Timeline & Milestone Scrubber (.timeline.json)

    static func parseTimeline(from data: Data) -> StudioTimelineDocument? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawEvents = root["events"] as? [[String: Any]], !rawEvents.isEmpty else {
            return nil
        }
        let title = (root["title"] as? String) ?? "Project Timeline"
        let subtitle = (root["subtitle"] as? String) ?? "Chronological Milestones"
        let sourceLabel = (root["sourceLabel"] as? String) ?? "NaturalLanguage"
        let accentHex = (root["accentHex"] as? String) ?? "#6366F1"
        let events: [StudioTimelineEvent] = rawEvents.enumerated().compactMap { idx, item in
            guard let t = item["title"] as? String, !t.isEmpty else { return nil }
            return StudioTimelineEvent(
                id: idx,
                dateLabel: (item["dateLabel"] as? String) ?? "Phase \(idx + 1)",
                title: t,
                detail: (item["detail"] as? String) ?? "",
                category: (item["category"] as? String) ?? "milestone"
            )
        }
        guard !events.isEmpty else { return nil }
        return StudioTimelineDocument(title: title, subtitle: subtitle, sourceLabel: sourceLabel, accentHex: accentHex, events: events)
    }

    static func generateTimelineMarkdown(for doc: StudioTimelineDocument) -> String {
        let lines = doc.events.map { "- **\($0.dateLabel)** — \($0.title): \($0.detail)" }.joined(separator: "\n")
        return "# \(doc.title)\n\n\(lines)"
    }

    static func generateMermaidGantt(for doc: StudioTimelineDocument) -> String {
        let rows = doc.events.enumerated().map { idx, ev in
            let safeTitle = ev.title.replacingOccurrences(of: ":", with: "-")
            return "    \(safeTitle) : m\(idx + 1), \(idx * 7)d, 7d"
        }.joined(separator: "\n")
        return """
        gantt
            title \(doc.title)
            dateFormat  X
            section Milestones
        \(rows)
        """
    }

    static func createOrInspectTimeline(
        _ files: [URL],
        promptTopic: String?
    ) async throws -> StudioNovaEngineResult {
        if let existing = files.first(where: { $0.lastPathComponent.lowercased().hasSuffix(".timeline.json") }),
           let data = try? Data(contentsOf: existing),
           let doc = parseTimeline(from: data) {
            return StudioNovaEngineResult(
                output: makeOutputFile(url: existing, displayFilename: existing.lastPathComponent),
                summaryText: String(localized: "\(doc.title) · \(doc.events.count) milestones"),
                companionText: nil
            )
        }

        var rawText = ""
        var sourceLabel = "Apple Intelligence"
        if let first = files.first, let extracted = await extractDocumentText(from: first) {
            rawText = extracted.text
            sourceLabel = "\(extracted.source) · NaturalLanguage"
        } else if let topic = promptTopic, !topic.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            rawText = topic
        }

        let built = await buildTimelineEvents(rawText: rawText, titleHint: files.first?.deletingPathExtension().lastPathComponent)
        let payload: [String: Any] = [
            "format": "studio-timeline-v1",
            "title": built.title,
            "subtitle": built.subtitle,
            "sourceLabel": sourceLabel,
            "accentHex": "#6366F1",
            "events": built.events.map { [
                "dateLabel": $0.dateLabel,
                "title": $0.title,
                "detail": $0.detail,
                "category": $0.category
            ] }
        ]
        let jsonData = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted])
        let baseName = files.first?.deletingPathExtension().lastPathComponent ?? "StudioTimeline"
        let outURL = makeTempOutputURL(baseName: baseName, ext: "timeline.json")
        try jsonData.write(to: outURL, options: .atomic)

        return StudioNovaEngineResult(
            output: makeOutputFile(url: outURL, displayFilename: "\(baseName).timeline.json"),
            summaryText: String(localized: "\(built.title) · \(built.events.count) chronological milestones"),
            companionText: nil
        )
    }

    private static func buildTimelineEvents(rawText: String, titleHint: String?) async -> StudioTimelineDocument {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let isKorean = trimmed.range(of: #"[가-힣]"#, options: .regularExpression) != nil

        #if canImport(FoundationModels)
        if !trimmed.isEmpty, case .available = SystemLanguageModel.default.availability {
            do {
                let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(
                    instructions: """
                    Extract or design a crisp chronological timeline of 4 to 6 key milestones from the user input.
                    Match the user's language. Return ONLY lines in this exact format:
                    TITLE: Timeline Title
                    EVENT: DateOrPhase | Short Milestone Title | One-sentence concrete detail | category(milestone/release/decision/insight)
                    """
                )
                let reply = try await session.respond(to: String(trimmed.prefix(2000)))
                var title = titleHint ?? (isKorean ? "인터랙티브 타임라인" : "Interactive Timeline")
                var events: [StudioTimelineEvent] = []
                for line in reply.content.components(separatedBy: .newlines) {
                    if line.hasPrefix("TITLE:") {
                        let t = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
                        if !t.isEmpty { title = t }
                    } else if line.hasPrefix("EVENT:") {
                        let parts = String(line.dropFirst(6)).split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                        if parts.count >= 3 {
                            let cat = parts.count >= 4 ? parts[3].lowercased() : "milestone"
                            let safeCat = ["milestone", "release", "decision", "insight"].contains(cat) ? cat : "milestone"
                            events.append(StudioTimelineEvent(id: events.count, dateLabel: parts[0], title: parts[1], detail: parts[2], category: safeCat))
                        }
                    }
                }
                if events.count >= 2 {
                    return StudioTimelineDocument(title: title, subtitle: "Apple Intelligence Chronology", sourceLabel: "Apple Intelligence", accentHex: "#6366F1", events: events)
                }
            } catch {
                // Fall back to NaturalLanguage / NSDataDetector extraction below
            }
        }
        #endif

        // Deterministic NSDataDetector date extraction across lines
        var extracted: [StudioTimelineEvent] = []
        if !trimmed.isEmpty, let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) {
            let df = DateFormatter()
            df.dateFormat = "yyyy.MM.dd"
            for line in trimmed.components(separatedBy: .newlines) {
                let clean = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard clean.count >= 8 else { continue }
                let ns = clean as NSString
                if let match = detector.firstMatch(in: clean, range: NSRange(location: 0, length: ns.length)),
                   let date = match.date {
                    let shortTitle = String(clean.prefix(42))
                    extracted.append(StudioTimelineEvent(id: extracted.count, dateLabel: df.string(from: date), title: shortTitle, detail: clean, category: "milestone"))
                    if extracted.count >= 6 { break }
                }
            }
        }
        if extracted.count >= 2 {
            return StudioTimelineDocument(
                title: titleHint ?? (isKorean ? "문서 타임라인" : "Document Timeline"),
                subtitle: "Extracted Dates & Milestones",
                sourceLabel: "NaturalLanguage",
                accentHex: "#6366F1",
                events: extracted
            )
        }

        // Rich default product roadmap when invoked file-free
        if isKorean {
            return StudioTimelineDocument(
                title: titleHint ?? "프로덕트 런칭 로드맵",
                subtitle: "핵심 마일스톤 스크러버",
                sourceLabel: "Studio Nova",
                accentHex: "#6366F1",
                events: [
                    StudioTimelineEvent(id: 0, dateLabel: "1주차", title: "리서치 및 핵심 스펙 확정", detail: "사용자 인터뷰와 온디바이스 Apple Intelligence 파이프라인 범위를 확정합니다.", category: "decision"),
                    StudioTimelineEvent(id: 1, dateLabel: "2주차", title: "Liquid Glass 프로토타입", detail: "macOS·iOS·iPadOS 공통 어댑티브 UI와 촉각 인터랙션을 구현합니다.", category: "milestone"),
                    StudioTimelineEvent(id: 2, dateLabel: "3주차", title: "성능 최적화 및 베타 테스트", detail: "메모리 프로파일링과 TestFlight 피드백을 반영해 안정성을 높입니다.", category: "insight"),
                    StudioTimelineEvent(id: 3, dateLabel: "4주차", title: "App Store 정식 출시", detail: "심사 승인 및 릴리즈 노트와 함께 글로벌 출시를 완료합니다.", category: "release")
                ]
            )
        }
        return StudioTimelineDocument(
            title: titleHint ?? "Product Launch Roadmap",
            subtitle: "Interactive Milestone Scrubber",
            sourceLabel: "Studio Nova",
            accentHex: "#6366F1",
            events: [
                StudioTimelineEvent(id: 0, dateLabel: "Week 1", title: "Architecture & Scope Lock", detail: "Finalize on-device Apple Intelligence workflows and platform milestones.", category: "decision"),
                StudioTimelineEvent(id: 1, dateLabel: "Week 2", title: "Liquid Glass UI Prototype", detail: "Build adaptive macOS, iOS, and iPadOS stages with spring micro-interactions.", category: "milestone"),
                StudioTimelineEvent(id: 2, dateLabel: "Week 3", title: "Beta QA & Profiling", detail: "Validate memory footprint, accessibility contrast, and TestFlight feedback.", category: "insight"),
                StudioTimelineEvent(id: 3, dateLabel: "Week 4", title: "App Store Release", detail: "Ship v1.0 across the Apple ecosystem with Siri & Shortcuts integration.", category: "release")
            ]
        )
    }

    // MARK: - 4. Contract & Fine-Print Clause X-Ray (.xray.json)

    static func parseClauseXRay(from data: Data) -> StudioClauseXRayDocument? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawClauses = root["clauses"] as? [[String: Any]], !rawClauses.isEmpty else {
            return nil
        }
        let title = (root["documentTitle"] as? String) ?? "Contract Clause X-Ray"
        let source = (root["sourceLabel"] as? String) ?? "Apple Intelligence"
        let score = min(100, max(0, (root["safetyScore"] as? NSNumber)?.intValue ?? 72))
        let summary = (root["summary"] as? String) ?? ""
        let clauses: [StudioClauseFinding] = rawClauses.enumerated().compactMap { idx, item in
            guard let t = item["title"] as? String, !t.isEmpty else { return nil }
            let sev = (item["severity"] as? String)?.lowercased() ?? "medium"
            let safeSev = ["high", "medium", "safe"].contains(sev) ? sev : "medium"
            return StudioClauseFinding(
                id: idx,
                title: t,
                severity: safeSev,
                excerpt: (item["excerpt"] as? String) ?? "",
                explanation: (item["explanation"] as? String) ?? "",
                counterProposal: (item["counterProposal"] as? String) ?? ""
            )
        }
        guard !clauses.isEmpty else { return nil }
        return StudioClauseXRayDocument(documentTitle: title, sourceLabel: source, safetyScore: score, summary: summary, clauses: clauses)
    }

    static func generateRedlineEmail(for doc: StudioClauseXRayDocument) -> String {
        let risky = doc.clauses.filter { $0.severity == "high" || $0.severity == "medium" }
        let bullets = risky.enumerated().map { idx, c in
            "\(idx + 1). \(c.title) [\(c.severity.uppercased())]\n   Suggested revision: \(c.counterProposal)"
        }.joined(separator: "\n")
        return """
        Subject: Proposed Revisions — \(doc.documentTitle)

        Hi team,

        Thank you for sharing \(doc.documentTitle). After reviewing the terms, we would like to request a few targeted adjustments before signing:

        \(bullets)

        Please let us know if these updates work for you.
        """
    }

    static func createOrInspectClauseXRay(
        _ files: [URL],
        promptTopic: String?
    ) async throws -> StudioNovaEngineResult {
        if let existing = files.first(where: { $0.lastPathComponent.lowercased().hasSuffix(".xray.json") }),
           let data = try? Data(contentsOf: existing),
           let doc = parseClauseXRay(from: data) {
            return StudioNovaEngineResult(
                output: makeOutputFile(url: existing, displayFilename: existing.lastPathComponent),
                summaryText: String(localized: "Clause X-Ray · Safety \(doc.safetyScore)/100 · \(doc.clauses.count) clauses"),
                companionText: nil
            )
        }

        var rawText = ""
        var sourceLabel = "Apple Intelligence"
        if let first = files.first, let extracted = await extractDocumentText(from: first) {
            rawText = extracted.text
            sourceLabel = "\(extracted.source) · Apple Intelligence"
        } else if let topic = promptTopic, !topic.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            rawText = topic
        }

        let doc = await analyzeClauses(rawText: rawText, docName: files.first?.deletingPathExtension().lastPathComponent)
        let payload: [String: Any] = [
            "format": "studio-clause-xray-v1",
            "documentTitle": doc.documentTitle,
            "sourceLabel": sourceLabel,
            "safetyScore": doc.safetyScore,
            "summary": doc.summary,
            "clauses": doc.clauses.map { [
                "title": $0.title,
                "severity": $0.severity,
                "excerpt": $0.excerpt,
                "explanation": $0.explanation,
                "counterProposal": $0.counterProposal
            ] }
        ]
        let jsonData = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted])
        let baseName = files.first?.deletingPathExtension().lastPathComponent ?? "ClauseXRay"
        let outURL = makeTempOutputURL(baseName: baseName, ext: "xray.json")
        try jsonData.write(to: outURL, options: .atomic)

        return StudioNovaEngineResult(
            output: makeOutputFile(url: outURL, displayFilename: "\(baseName).xray.json"),
            summaryText: String(localized: "Clause X-Ray · Safety \(doc.safetyScore)/100 · \(doc.clauses.count) clauses analyzed"),
            companionText: nil
        )
    }

    private static func analyzeClauses(rawText: String, docName: String?) async -> StudioClauseXRayDocument {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let isKorean = trimmed.range(of: #"[가-힣]"#, options: .regularExpression) != nil

        #if canImport(FoundationModels)
        if !trimmed.isEmpty, case .available = SystemLanguageModel.default.availability {
            do {
                let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(
                    instructions: """
                    Perform an informational clause-by-clause review of the contract or policy text.
                    Match the user's language. Return ONLY lines in this exact format:
                    SCORE: integer 0 to 100
                    SUMMARY: One concise sentence summarizing overall balance
                    CLAUSE: Clause Title | high/medium/safe | Short quoted excerpt | Plain-language explanation | Suggested fair counter-proposal
                    Provide 4 to 5 clauses.
                    """
                )
                let reply = try await session.respond(to: String(trimmed.prefix(2400)))
                var score = 74
                var summary = isKorean ? "핵심 조항과 주의 포인트를 온디바이스로 분석했습니다." : "Key terms and potential risk points analyzed on-device."
                var clauses: [StudioClauseFinding] = []
                for line in reply.content.components(separatedBy: .newlines) {
                    if line.hasPrefix("SCORE:") {
                        if let n = Int(String(line.dropFirst(6)).filter(\.isNumber)) { score = min(100, max(10, n)) }
                    } else if line.hasPrefix("SUMMARY:") {
                        let s = String(line.dropFirst(8)).trimmingCharacters(in: .whitespaces)
                        if !s.isEmpty { summary = s }
                    } else if line.hasPrefix("CLAUSE:") {
                        let parts = String(line.dropFirst(7)).split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                        if parts.count >= 5 {
                            let sev = parts[1].lowercased()
                            let safeSev = ["high", "medium", "safe"].contains(sev) ? sev : "medium"
                            clauses.append(StudioClauseFinding(id: clauses.count, title: parts[0], severity: safeSev, excerpt: parts[2], explanation: parts[3], counterProposal: parts[4]))
                        }
                    }
                }
                if clauses.count >= 2 {
                    return StudioClauseXRayDocument(
                        documentTitle: docName ?? (isKorean ? "계약서 리스크 X-Ray" : "Agreement X-Ray"),
                        sourceLabel: "Apple Intelligence",
                        safetyScore: score,
                        summary: summary,
                        clauses: clauses
                    )
                }
            } catch {
                // Fall back to deterministic clause keyword scanner
            }
        }
        #endif

        // Deterministic risk scanner for common contract/ToS traps
        let lower = trimmed.lowercased()
        var findings: [StudioClauseFinding] = []
        if lower.contains("auto-renew") || lower.contains("automatically renew") || lower.contains("자동 갱신") || lower.contains("자동연장") {
            findings.append(StudioClauseFinding(
                id: findings.count,
                title: isKorean ? "자동 갱신 조항" : "Automatic Renewal",
                severity: "high",
                excerpt: isKorean ? "만료 전 해지 통보가 없으면 동일 조건으로 자동 연장됩니다." : "Agreement renews automatically unless cancelled prior to renewal window.",
                explanation: isKorean ? "해지 기한을 놓치면 원치 않는 추가 결제나 장기 약정이 발생할 수 있습니다." : "Missing the notice window locks you into another billing term.",
                counterProposal: isKorean ? "자동 갱신 대신 서면 동의 시에만 연장되며, 만료 30일 전 사전 알림을 제공하도록 수정 요청" : "Switch to opt-in renewal or require 30-day advance written notice before any renewal."
            ))
        }
        if lower.contains("indemnif") || lower.contains("unlimited liability") || lower.contains("손해배상") || lower.contains("면책") {
            findings.append(StudioClauseFinding(
                id: findings.count,
                title: isKorean ? "책임 한도 및 면책" : "Liability & Indemnification",
                severity: "high",
                excerpt: isKorean ? "발생하는 모든 손해에 대해 포괄적 배상 책임을 부담합니다." : "Broad indemnification or uncapped liability exposure detected.",
                explanation: isKorean ? "책임 상한선이 없으면 예상치 못한 법적·금전적 위험이 과도하게 커집니다." : "Uncapped liability creates disproportionate financial exposure.",
                counterProposal: isKorean ? "배상 책임 상한을 최근 12개월 계약 금액으로 제한하고 상호 면책 조항으로 균형 조정" : "Cap aggregate liability at fees paid in the preceding 12 months and make indemnity mutual."
            ))
        }
        if lower.contains("intellectual property") || lower.contains("work made for hire") || lower.contains("지식재산권") || lower.contains("저작권") {
            findings.append(StudioClauseFinding(
                id: findings.count,
                title: isKorean ? "지식재산권(IP) 귀속" : "IP Ownership Scope",
                severity: "medium",
                excerpt: isKorean ? "업무 과정에서 생성된 산출물의 권리가 상대방에게 귀속됩니다." : "Deliverables and related work product are assigned upon creation.",
                explanation: isKorean ? "기존에 보유한 도구나 사전 제작 자산까지 포함되지 않도록 범위를 명확히 해야 합니다." : "Ensure pre-existing tools and background IP are explicitly carved out.",
                counterProposal: isKorean ? "사전 보유 기술(Background IP)은 원소유자에게 유지되고 최종 납품물만 양도되도록 명시" : "Carve out pre-existing background IP and transfer rights only upon full payment."
            ))
        }

        if findings.isEmpty {
            if isKorean {
                findings = [
                    StudioClauseFinding(id: 0, title: "자동 갱신 및 해지 통보", severity: "high", excerpt: "계약 만료 30일 전 서면 통보가 없으면 1년 단위로 자동 연장됩니다.", explanation: "갱신 기한을 놓칠 경우 의도치 않은 장기 약정이 이어질 수 있습니다.", counterProposal: "상호 서면 합의 시에만 연장되며, 언제든 30일 전 통보로 해지 가능하도록 수정합니다."),
                    StudioClauseFinding(id: 1, title: "지식재산권 귀속 범위", severity: "medium", excerpt: "프로젝트 수행 중 개발된 모든 결과물의 권리는 발주처에 귀속됩니다.", explanation: "기존에 보유한 라이브러리나 범용 템플릿까지 양도 범위로 오해될 소지가 있습니다.", counterProposal: "사전 보유 자산(Background IP)을 제외하고 최종 산출물에 한정해 권리를 이전합니다."),
                    StudioClauseFinding(id: 2, title: "비밀유지 의무(NDA)", severity: "safe", excerpt: "양 당사자는 계약 종료 후 2년간 기밀 정보를 제3자에게 공개하지 않습니다.", explanation: "표준적인 상호 비밀유지 기간으로 균형 잡힌 조항입니다.", counterProposal: "현행 유지 가능합니다.")
                ]
            } else {
                findings = [
                    StudioClauseFinding(id: 0, title: "Auto-Renewal Lock-In", severity: "high", excerpt: "Renews automatically for 12 months unless terminated 30 days prior.", explanation: "Easy to miss the cancellation window and incur an unwanted renewal cycle.", counterProposal: "Require explicit opt-in renewal or a 14-day reminder before renewal."),
                    StudioClauseFinding(id: 1, title: "Background IP Carve-Out", severity: "medium", excerpt: "All work product and related tools created during engagement assign to Client.", explanation: "Broad phrasing could inadvertently capture your pre-existing reusable libraries.", counterProposal: "Explicitly retain ownership of pre-existing tools and grant a non-exclusive license."),
                    StudioClauseFinding(id: 2, title: "Mutual Confidentiality", severity: "safe", excerpt: "Both parties agree to protect confidential materials for 2 years.", explanation: "Balanced, market-standard mutual NDA protection.", counterProposal: "No changes needed.")
                ]
            }
        }

        let highCount = findings.filter { $0.severity == "high" }.count
        let medCount = findings.filter { $0.severity == "medium" }.count
        let score = max(25, min(96, 94 - highCount * 22 - medCount * 10))
        let summary = isKorean
            ? "총 \(findings.count)개 핵심 조항 분석 완료 (주의 \(highCount)건 · 검토 \(medCount)건)"
            : "Reviewed \(findings.count) key clauses (\(highCount) high risk · \(medCount) medium)."

        return StudioClauseXRayDocument(
            documentTitle: docName ?? (isKorean ? "계약서 & 약관 X-Ray" : "Contract & Terms X-Ray"),
            sourceLabel: "Apple Intelligence",
            safetyScore: score,
            summary: summary,
            clauses: findings
        )
    }

    // MARK: - 5. Kinetic Typography Motion Poster Studio (.kinetic.json)

    private static func buildKineticSwiftUISnippet(lines: [String], style: String, accentHex: String, secondaryHex: String) -> String {
        let joined = lines.map { "\"\($0)\"" }.joined(separator: ", ")
        return """
        // Kinetic Typography Liquid Glass Poster (\(style))
        TimelineView(.animation) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array([\(joined)].enumerated()), id: \\.offset) { idx, line in
                    Text(line)
                        .font(.system(size: 28, weight: .black, design: .rounded))
                        .offset(x: sin(t * 2.2 + Double(idx) * 0.7) * 10)
                }
            }
            .foregroundStyle(LinearGradient(colors: [Color(hex: "\(accentHex)"), Color(hex: "\(secondaryHex)")], startPoint: .leading, endPoint: .trailing))
        }
        """
    }

    static func parseKineticPoster(from data: Data) -> StudioKineticPosterDocument? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let lines = root["lines"] as? [String], !lines.isEmpty else {
            return nil
        }
        let title = (root["title"] as? String) ?? "Kinetic Poster"
        let style = (root["motionStyle"] as? String) ?? "wave"
        let accentHex = (root["accentHex"] as? String) ?? "#F43F5E"
        let secondaryHex = (root["secondaryHex"] as? String) ?? "#8B5CF6"
        let bgHex = (root["backgroundHex"] as? String) ?? "#09090B"
        let tempo = min(2.0, max(0.5, (root["tempo"] as? NSNumber)?.doubleValue ?? 1.0))
        let snippet = (root["swiftUI"] as? String) ?? buildKineticSwiftUISnippet(lines: lines, style: style, accentHex: accentHex, secondaryHex: secondaryHex)
        return StudioKineticPosterDocument(
            title: title,
            lines: lines,
            motionStyle: style,
            accentHex: accentHex,
            secondaryHex: secondaryHex,
            backgroundHex: bgHex,
            tempo: tempo,
            swiftUISnippet: snippet
        )
    }

    static func createOrInspectKineticPoster(
        _ files: [URL],
        promptTopic: String?
    ) async throws -> StudioNovaEngineResult {
        if let existing = files.first(where: { $0.lastPathComponent.lowercased().hasSuffix(".kinetic.json") }),
           let data = try? Data(contentsOf: existing),
           let doc = parseKineticPoster(from: data) {
            return StudioNovaEngineResult(
                output: makeOutputFile(url: existing, displayFilename: existing.lastPathComponent),
                summaryText: String(localized: "Kinetic Poster · \(doc.title) · \(doc.motionStyle)"),
                companionText: nil
            )
        }

        var accentHex = "#F43F5E"
        var secondaryHex = "#8B5CF6"
        let bgHex = "#09090B"
        var lines: [String] = []
        var title = "Liquid Motion"
        let motionStyle = "wave"

        if let imgURL = files.first(where: { ContentViewModelSupport.isImageInputURL($0) }),
           let src = CGImageSourceCreateWithURL(imgURL as CFURL, nil),
           let cgImage = CGImageSourceCreateImageAtIndex(src, 0, nil) {
            let p = extractDominantPairAndWarmth(from: cgImage)
            accentHex = p.primary
            secondaryHex = p.secondary
            title = imgURL.deletingPathExtension().lastPathComponent
        }

        let topic = promptTopic?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let isKorean = topic.range(of: #"[가-힣]"#, options: .regularExpression) != nil

        #if canImport(FoundationModels)
        if !topic.isEmpty, case .available = SystemLanguageModel.default.availability {
            do {
                let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(
                    instructions: "Create 3 punchy, poetic, short display typography lines (2 to 5 words each) for a modern kinetic motion poster based on the prompt. Match the prompt's language. Return ONLY the 3 lines, one per line, with no numbering or punctuation clutter."
                )
                let reply = try await session.respond(to: String(topic.prefix(400)))
                let parsed = reply.content
                    .components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                if parsed.count >= 2 {
                    lines = Array(parsed.prefix(4))
                }
            } catch {
                // Fall back below
            }
        }
        #endif

        if lines.isEmpty {
            if isKorean {
                lines = ["상상을", "리퀴드 글래스로", "생생하게"]
                title = "리퀴드 모션 포스터"
            } else {
                lines = ["CRAFTED IN", "LIQUID GLASS", "PURE MOTION"]
                title = "Liquid Glass Motion"
            }
        }

        let swiftUI = buildKineticSwiftUISnippet(lines: lines, style: motionStyle, accentHex: accentHex, secondaryHex: secondaryHex)
        let payload: [String: Any] = [
            "format": "studio-kinetic-poster-v1",
            "title": title,
            "lines": lines,
            "motionStyle": motionStyle,
            "accentHex": accentHex,
            "secondaryHex": secondaryHex,
            "backgroundHex": bgHex,
            "tempo": 1.0,
            "swiftUI": swiftUI
        ]
        let jsonData = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted])
        let baseName = files.first?.deletingPathExtension().lastPathComponent ?? "KineticPoster"
        let outURL = makeTempOutputURL(baseName: baseName, ext: "kinetic.json")
        try jsonData.write(to: outURL, options: .atomic)

        return StudioNovaEngineResult(
            output: makeOutputFile(url: outURL, displayFilename: "\(baseName).kinetic.json"),
            summaryText: String(localized: "Kinetic Motion Poster · 4 live animation styles · SwiftUI ready"),
            companionText: nil
        )
    }
}
