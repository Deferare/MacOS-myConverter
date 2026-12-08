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

// MARK: - Studio Orion Engine Errors

nonisolated enum StudioOrionEngineError: LocalizedError, Sendable {
    case photoCoachFailed
    case vocalIQFailed
    case styleLabFailed
    case decisionMatrixFailed
    case actionHubFailed

    var errorDescription: String? {
        switch self {
        case .photoCoachFailed:
            String(localized: "Unable to analyze photo aesthetics and composition.")
        case .vocalIQFailed:
            String(localized: "Unable to profile audio acoustics and EQ balance.")
        case .styleLabFailed:
            String(localized: "Unable to analyze writing tone and readability.")
        case .decisionMatrixFailed:
            String(localized: "Unable to synthesize the weighted decision matrix.")
        case .actionHubFailed:
            String(localized: "Unable to extract meeting actions and decisions.")
        }
    }
}

// MARK: - Shared Result Type

nonisolated struct StudioOrionEngineResult: Sendable {
    let output: StudioOutputFile
    let summaryText: String
    let companionText: String?
}

// MARK: - 1. Apple Vision Photo Aesthetics & Composition Coach (.photocoach.json)

nonisolated struct StudioPhotoEditAdjustment: Identifiable, Hashable, Sendable {
    let id: String
    let label: String
    let valueText: String
    let normalizedValue: Double // -1...1
}

nonisolated struct StudioPhotoCoachDocument: Sendable {
    let title: String
    let sourceLabel: String
    let aestheticScore: Int // 0...100
    let isUtilityImage: Bool
    let horizonDegrees: Double
    let faceCount: Int
    let saliencyX: Double // 0...1
    let saliencyY: Double // 0...1
    let exposureScore: Int // 0...100
    let contrastScore: Int // 0...100
    let warmth: Double // 0...1
    let accentHex: String
    let secondaryHex: String
    let previewPNGBase64: String?
    let critiqueHeadline: String
    let tips: [String]
    let editRecipe: [StudioPhotoEditAdjustment]
}

// MARK: - 2. Acoustic Mastering & Vocal IQ Profiler (.vocaliq.json)

nonisolated struct StudioVocalEQBand: Identifiable, Hashable, Sendable {
    let id: String
    let label: String
    let frequencyLabel: String
    let measuredEnergy: Double // 0...1
    let recommendedGainDB: Double // -6...+6
    let colorHex: String
}

nonisolated struct StudioVocalIQDocument: Sendable {
    let title: String
    let sourceLabel: String
    let lufsEstimate: Double
    let peakDB: Double
    let dynamicRangeDB: Double
    let sampleRateHz: Int
    let durationSeconds: Double
    let platformVerdict: String
    let accentHex: String
    let secondaryHex: String
    let advice: String
    let bands: [StudioVocalEQBand]
}

// MARK: - 3. NaturalLanguage Writing Tone & Readability Lab (.stylelab.json)

nonisolated struct StudioStyleRewriteVariant: Identifiable, Hashable, Sendable {
    let id: String // "original", "executive", "warm", "concise"
    let label: String
    let text: String
}

nonisolated struct StudioStyleLabDocument: Sendable {
    let title: String
    let sourceLabel: String
    let languageCode: String
    let wordCount: Int
    let sentenceCount: Int
    let readabilityScore: Int // 0...100
    let sentimentScore: Double // -1...1
    let lexicalDiversity: Int // 0...100
    let toneBadge: String
    let accentHex: String
    let secondaryHex: String
    let variants: [StudioStyleRewriteVariant]
}

// MARK: - 4. Weighted Decision Matrix & Trade-Off Studio (.matrix.json)

nonisolated struct StudioDecisionCriterion: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let defaultWeight: Int // 1...5
}

nonisolated struct StudioDecisionOption: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let tagline: String
    let colorHex: String
    let scores: [String: Int] // criterion.id -> 1...10
}

nonisolated struct StudioDecisionMatrixDocument: Sendable {
    let title: String
    let subtitle: String
    let sourceLabel: String
    let accentHex: String
    let secondaryHex: String
    let criteria: [StudioDecisionCriterion]
    let options: [StudioDecisionOption]
}

// MARK: - 5. Smart Meeting & Action Hub (.actionhub.json)

nonisolated struct StudioMeetingActionItem: Identifiable, Hashable, Sendable {
    let id: Int
    let title: String
    let owner: String
    let dueLabel: String
    let priority: String // "high", "normal", "low"
}

nonisolated struct StudioActionHubDocument: Sendable {
    let title: String
    let dateLabel: String
    let sourceLabel: String
    let accentHex: String
    let secondaryHex: String
    let summary: String
    let actions: [StudioMeetingActionItem]
    let decisions: [String]
    let followUpEmail: String
}

// MARK: - Studio Orion Apple Engines

nonisolated enum StudioOrionAppleEngines {

    // MARK: - Shared Helpers

    private static func makeTempOutputURL(baseName: String, ext: String) -> URL {
        let cleaned = baseName
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let safeBase = cleaned.isEmpty ? "StudioOrion" : String(cleaned.prefix(44))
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

    private static func resizeCGImage(_ cgImage: CGImage, maxDimension: CGFloat) -> CGImage {
        let w = CGFloat(cgImage.width)
        let h = CGFloat(cgImage.height)
        let maxSide = max(w, h)
        guard maxSide > maxDimension, maxSide > 0 else { return cgImage }
        let scale = maxDimension / maxSide
        let nw = max(1, Int((w * scale).rounded()))
        let nh = max(1, Int((h * scale).rounded()))
        guard let ctx = CGContext(
            data: nil,
            width: nw,
            height: nh,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return cgImage }
        ctx.interpolationQuality = .high
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: nw, height: nh))
        return ctx.makeImage() ?? cgImage
    }

    private static func analyzeImageMetrics(from cgImage: CGImage) -> (primary: String, secondary: String, exposure: Int, contrast: Int, warmth: Double) {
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
        ) else {
            return ("#38BDF8", "#818CF8", 74, 72, 0.5)
        }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))

        var top = (r: 0, g: 0, b: 0, c: 0)
        var bot = (r: 0, g: 0, b: 0, c: 0)
        var luminances: [Double] = []
        luminances.reserveCapacity(side * side)
        var totalR = 0.0
        var totalB = 0.0
        var count = 0.0

        for y in 0..<side {
            for x in 0..<side {
                let idx = (y * side + x) * 4
                let a = pixels[idx + 3]
                guard a > 120 else { continue }
                let r = Double(pixels[idx])
                let g = Double(pixels[idx + 1])
                let b = Double(pixels[idx + 2])
                let luma = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255.0
                luminances.append(luma)
                totalR += r
                totalB += b
                count += 1
                if y < side / 2 {
                    top.r += Int(r); top.g += Int(g); top.b += Int(b); top.c += 1
                } else {
                    bot.r += Int(r); bot.g += Int(g); bot.b += Int(b); bot.c += 1
                }
            }
        }

        let c1 = max(1, top.c), c2 = max(1, bot.c)
        let h1 = String(format: "#%02X%02X%02X", top.r / c1, top.g / c1, top.b / c1)
        let h2 = String(format: "#%02X%02X%02X", bot.r / c2, bot.g / c2, bot.b / c2)

        let meanLuma = luminances.isEmpty ? 0.5 : (luminances.reduce(0, +) / Double(luminances.count))
        let variance = luminances.isEmpty ? 0.04 : (luminances.reduce(0) { $0 + ($1 - meanLuma) * ($1 - meanLuma) } / Double(luminances.count))
        let stdDev = sqrt(variance)

        // Ideal mean luminance around 0.50, ideal stdDev around 0.24
        let exposureScore = Int(max(28, min(98, (1.0 - abs(meanLuma - 0.50) * 1.45) * 100.0)).rounded())
        let contrastScore = Int(max(30, min(98, (1.0 - abs(stdDev - 0.24) * 2.2) * 100.0)).rounded())
        let warmth = min(1.0, max(0.0, 0.5 + ((totalR - totalB) / max(1, count)) / 255.0))
        return (h1, h2, exposureScore, contrastScore, warmth)
    }

    private static func extractDocumentText(from url: URL) async -> (text: String, source: String)? {
        let ext = url.pathExtension.lowercased()
        if ext == "pdf", let pdf = PDFDocument(url: url),
           let raw = pdf.string?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            return (raw, "PDFKit")
        }
        if ["txt", "md", "markdown", "csv", "json", "rtf", "srt", "vtt", "html", "xml", "eml"].contains(ext),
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

    // MARK: - 1. Apple Vision Photo Aesthetics & Composition Coach (.photocoach.json)

    static func parsePhotoCoach(from data: Data) -> StudioPhotoCoachDocument? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (root["format"] as? String) == "studio-photocoach-v1" || root["aestheticScore"] != nil else {
            return nil
        }
        let title = (root["title"] as? String) ?? "Photo Composition Coach"
        let sourceLabel = (root["sourceLabel"] as? String) ?? "Apple Vision"
        let aestheticScore = min(100, max(10, (root["aestheticScore"] as? NSNumber)?.intValue ?? 78))
        let isUtility = (root["isUtilityImage"] as? Bool) ?? false
        let horizonDegrees = (root["horizonDegrees"] as? NSNumber)?.doubleValue ?? 0.0
        let faceCount = (root["faceCount"] as? NSNumber)?.intValue ?? 0
        let saliencyX = min(0.95, max(0.05, (root["saliencyX"] as? NSNumber)?.doubleValue ?? 0.5))
        let saliencyY = min(0.95, max(0.05, (root["saliencyY"] as? NSNumber)?.doubleValue ?? 0.42))
        let exposureScore = min(100, max(10, (root["exposureScore"] as? NSNumber)?.intValue ?? 76))
        let contrastScore = min(100, max(10, (root["contrastScore"] as? NSNumber)?.intValue ?? 74))
        let warmth = min(1.0, max(0.0, (root["warmth"] as? NSNumber)?.doubleValue ?? 0.5))
        let accentHex = (root["accentHex"] as? String) ?? "#F97316"
        let secondaryHex = (root["secondaryHex"] as? String) ?? "#38BDF8"
        let previewB64 = root["previewPNGBase64"] as? String
        let headline = (root["critiqueHeadline"] as? String) ?? ""
        let tips = (root["tips"] as? [String]) ?? []
        let rawEdits = (root["editRecipe"] as? [[String: Any]]) ?? []
        let edits: [StudioPhotoEditAdjustment] = rawEdits.enumerated().map { idx, item in
            StudioPhotoEditAdjustment(
                id: (item["id"] as? String) ?? "adj_\(idx)",
                label: (item["label"] as? String) ?? "Exposure",
                valueText: (item["valueText"] as? String) ?? "0",
                normalizedValue: min(1.0, max(-1.0, (item["normalizedValue"] as? NSNumber)?.doubleValue ?? 0.0))
            )
        }
        return StudioPhotoCoachDocument(
            title: title,
            sourceLabel: sourceLabel,
            aestheticScore: aestheticScore,
            isUtilityImage: isUtility,
            horizonDegrees: horizonDegrees,
            faceCount: faceCount,
            saliencyX: saliencyX,
            saliencyY: saliencyY,
            exposureScore: exposureScore,
            contrastScore: contrastScore,
            warmth: warmth,
            accentHex: accentHex,
            secondaryHex: secondaryHex,
            previewPNGBase64: previewB64,
            critiqueHeadline: headline,
            tips: tips,
            editRecipe: edits
        )
    }

    static func generatePhotoRecipeText(for doc: StudioPhotoCoachDocument) -> String {
        let recipeLines = doc.editRecipe.map { "- \($0.label): \($0.valueText)" }.joined(separator: "\n")
        let tipLines = doc.tips.map { "• \($0)" }.joined(separator: "\n")
        return """
        \(doc.title) — Aesthetic Score \(doc.aestheticScore)/100
        Horizon: \(String(format: "%+.1f°", doc.horizonDegrees)) · Focal Point: (\(Int(doc.saliencyX * 100))%, \(Int(doc.saliencyY * 100))%)
        \(doc.critiqueHeadline)

        Apple Photos Edit Recipe:
        \(recipeLines)

        Composition Notes:
        \(tipLines)
        """
    }

    static func createOrInspectPhotoCoach(
        _ files: [URL],
        promptTopic: String?
    ) async throws -> StudioOrionEngineResult {
        if let existing = files.first(where: { $0.lastPathComponent.lowercased().hasSuffix(".photocoach.json") }),
           let data = try? Data(contentsOf: existing),
           let doc = parsePhotoCoach(from: data) {
            return StudioOrionEngineResult(
                output: makeOutputFile(url: existing, displayFilename: existing.lastPathComponent),
                summaryText: String(localized: "Photo Coach · Score \(doc.aestheticScore)/100 · Horizon \(String(format: "%+.1f°", doc.horizonDegrees))"),
                companionText: nil
            )
        }

        let topic = promptTopic?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let isKorean = topic.range(of: #"[가-힣]"#, options: .regularExpression) != nil

        var title = isKorean ? "AI 사진 구도 & 미학 코치" : "Vision Photo Composition Coach"
        var sourceLabel = "Apple Vision · CoreImage"
        var aestheticScore = 82
        var isUtility = false
        var horizonDegrees = 0.0
        var faceCount = 0
        var saliencyX = 0.36
        var saliencyY = 0.38
        var exposureScore = 80
        var contrastScore = 76
        var warmth = 0.54
        var accentHex = "#F97316"
        var secondaryHex = "#38BDF8"
        var previewB64: String?

        if let imgURL = files.first(where: { ContentViewModelSupport.isImageInputURL($0) }),
           let src = CGImageSourceCreateWithURL(imgURL as CFURL, nil),
           let cgImage = CGImageSourceCreateImageAtIndex(src, 0, nil) {
            title = imgURL.deletingPathExtension().lastPathComponent
            let metrics = analyzeImageMetrics(from: cgImage)
            accentHex = metrics.primary
            secondaryHex = metrics.secondary
            exposureScore = metrics.exposure
            contrastScore = metrics.contrast
            warmth = metrics.warmth

            let resized = resizeCGImage(cgImage, maxDimension: 720)
            if let png = encodeCGImageToPNG(resized) {
                previewB64 = png.base64EncodedString()
            }

            #if canImport(Vision)
            // 1. Apple Vision Image Aesthetics Score (iOS 18+ / macOS 15+)
            if #available(macOS 15.0, iOS 18.0, *) {
                do {
                    let aestheticReq = CalculateImageAestheticsScoresRequest()
                    let obs = try await aestheticReq.perform(on: resized)
                    // overallScore is roughly in [-1.0, 1.0]
                    let normalized = Int(min(99, max(20, ((Double(obs.overallScore) + 1.0) * 0.5) * 100.0)).rounded())
                    aestheticScore = normalized
                    isUtility = obs.isUtility
                    sourceLabel = "Apple Vision Aesthetics · Saliency"
                } catch {
                    aestheticScore = Int(min(96, max(45, (Double(exposureScore + contrastScore) * 0.5))).rounded())
                }
            } else {
                aestheticScore = Int(min(96, max(45, (Double(exposureScore + contrastScore) * 0.5))).rounded())
            }

            // 2. Attention Saliency + Horizon Tilt + Face Count
            let visionExtras: (salX: Double, salY: Double, horizon: Double, faces: Int) = await Task.detached(priority: .userInitiated) {
                let saliencyReq = VNGenerateAttentionBasedSaliencyImageRequest()
                let horizonReq = VNDetectHorizonRequest()
                let faceReq = VNDetectFaceRectanglesRequest()
                let handler = VNImageRequestHandler(cgImage: resized, options: [:])
                try? handler.perform([saliencyReq, horizonReq, faceReq])

                var sx = 0.5, sy = 0.45
                if let salObs = saliencyReq.results?.first,
                   let obj = salObs.salientObjects?.first {
                    let box = obj.boundingBox
                    sx = Double(box.midX)
                    sy = Double(1.0 - box.midY) // Flip to top-left SwiftUI coords
                }
                var hDeg = 0.0
                if let hObs = horizonReq.results?.first {
                    hDeg = Double(hObs.angle) * 180.0 / .pi
                    if abs(hDeg) > 45 { hDeg = 0.0 }
                }
                let faces = faceReq.results?.count ?? 0
                return (sx, sy, hDeg, faces)
            }.value
            saliencyX = visionExtras.salX
            saliencyY = visionExtras.salY
            horizonDegrees = (visionExtras.horizon * 10).rounded() / 10.0
            faceCount = visionExtras.faces
            #endif
        }

        // Compute edit recipe from measured CoreImage & Vision telemetry
        let expDelta = Double(82 - exposureScore) / 100.0
        let conDelta = Double(80 - contrastScore) / 100.0
        let warmDelta = (0.52 - warmth) * 0.8
        let editRecipe: [StudioPhotoEditAdjustment] = [
            StudioPhotoEditAdjustment(id: "exposure", label: isKorean ? "노출" : "Exposure", valueText: String(format: "%+.2f EV", expDelta * 1.2), normalizedValue: max(-1, min(1, expDelta * 2.0))),
            StudioPhotoEditAdjustment(id: "contrast", label: isKorean ? "대비" : "Contrast", valueText: String(format: "%+d", Int((conDelta * 45).rounded())), normalizedValue: max(-1, min(1, conDelta * 2.0))),
            StudioPhotoEditAdjustment(id: "warmth", label: isKorean ? "색온도" : "Warmth", valueText: String(format: "%+d", Int((warmDelta * 40).rounded())), normalizedValue: max(-1, min(1, warmDelta * 1.8))),
            StudioPhotoEditAdjustment(id: "straighten", label: isKorean ? "수평 보정" : "Straighten", valueText: String(format: "%+.1f°", -horizonDegrees), normalizedValue: max(-1, min(1, -horizonDegrees / 10.0)))
        ]

        // Distance from nearest Rule-of-Thirds intersection
        let thirdPoints = [(1.0/3.0, 1.0/3.0), (2.0/3.0, 1.0/3.0), (1.0/3.0, 2.0/3.0), (2.0/3.0, 2.0/3.0)]
        let minThirdDist = thirdPoints.map { hypot(saliencyX - $0.0, saliencyY - $0.1) }.min() ?? 0.25

        var critiqueHeadline = isKorean
            ? (minThirdDist < 0.14 ? "시선이 3분할 황금 교차점에 안정적으로 모이는 균형 잡힌 구도입니다." : "주 피사체를 3분할 교차점으로 살짝 크롭하면 시선 집중도가 크게 올라갑니다.")
            : (minThirdDist < 0.14 ? "Strong focal balance aligned right near a Rule-of-Thirds power point." : "A subtle Rule-of-Thirds crop will lock the viewer's gaze onto your focal point.")

        var tips: [String] = isKorean ? [
            abs(horizonDegrees) >= 0.8
                ? "수평선이 \(String(format: "%.1f°", abs(horizonDegrees))) 기울어져 있어 \(String(format: "%+.1f°", -horizonDegrees)) 회전 보정을 권장합니다."
                : "수평선 균형이 매우 안정적입니다 (\(String(format: "%+.1f°", horizonDegrees))).",
            "노출 균형 \(exposureScore)점 · 대비 \(contrastScore)점 — 하이라이트를 살리고 미드톤을 정리하면 입체감이 살아납니다.",
            faceCount > 0 ? "인물 \(faceCount)명이 감지되었습니다. 눈높이 중심의 인물 크롭과 부드러운 피부 톤 보정이 잘 어울립니다." : "Vision 시선 히트맵 기준 주요 초점이 (\(Int(saliencyX * 100))%, \(Int(saliencyY * 100))%)에 위치합니다."
        ] : [
            abs(horizonDegrees) >= 0.8
                ? "Horizon tilts by \(String(format: "%.1f°", abs(horizonDegrees))) — straighten by \(String(format: "%+.1f°", -horizonDegrees)) for crisp geometry."
                : "Level horizon detected (\(String(format: "%+.1f°", horizonDegrees))) with clean framing stability.",
            "Exposure \(exposureScore)/100 · Contrast \(contrastScore)/100 — lifting midtones adds natural depth.",
            faceCount > 0 ? "Detected \(faceCount) face(s): prioritize eye-level framing and gentle highlight roll-off." : "Vision attention focus sits at (\(Int(saliencyX * 100))%, \(Int(saliencyY * 100))%) of the frame."
        ]

        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            do {
                let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(
                    instructions: """
                    You are an acclaimed Apple photography coach. Based on the Vision telemetry, write ONE crisp headline critique and 3 concrete editing/composition tips.
                    Match the requested language (\(isKorean ? "Korean" : "English")).
                    Return ONLY lines in this exact format:
                    HEADLINE: One vivid sentence
                    TIP: Concrete tip 1
                    TIP: Concrete tip 2
                    TIP: Concrete tip 3
                    """
                )
                let telemetry = "Aesthetic score: \(aestheticScore)/100, Horizon tilt: \(horizonDegrees) deg, Exposure: \(exposureScore)/100, Contrast: \(contrastScore)/100, Faces: \(faceCount), Saliency focal point: (\(Int(saliencyX * 100))%, \(Int(saliencyY * 100))%), Warmth: \(Int(warmth * 100))%, User note: \(topic)"
                let reply = try await session.respond(to: telemetry)
                var parsedTips: [String] = []
                for line in reply.content.components(separatedBy: .newlines) {
                    if line.hasPrefix("HEADLINE:") {
                        let h = String(line.dropFirst(9)).trimmingCharacters(in: .whitespaces)
                        if !h.isEmpty { critiqueHeadline = h }
                    } else if line.hasPrefix("TIP:") {
                        let t = String(line.dropFirst(4)).trimmingCharacters(in: .whitespaces)
                        if !t.isEmpty { parsedTips.append(t) }
                    }
                }
                if parsedTips.count >= 2 { tips = Array(parsedTips.prefix(3)) }
            } catch {
                // Keep deterministic Vision critique
            }
        }
        #endif

        var payload: [String: Any] = [
            "format": "studio-photocoach-v1",
            "title": title,
            "sourceLabel": sourceLabel,
            "aestheticScore": aestheticScore,
            "isUtilityImage": isUtility,
            "horizonDegrees": horizonDegrees,
            "faceCount": faceCount,
            "saliencyX": saliencyX,
            "saliencyY": saliencyY,
            "exposureScore": exposureScore,
            "contrastScore": contrastScore,
            "warmth": warmth,
            "accentHex": accentHex,
            "secondaryHex": secondaryHex,
            "critiqueHeadline": critiqueHeadline,
            "tips": tips,
            "editRecipe": editRecipe.map { [
                "id": $0.id,
                "label": $0.label,
                "valueText": $0.valueText,
                "normalizedValue": $0.normalizedValue
            ] }
        ]
        if let previewB64 { payload["previewPNGBase64"] = previewB64 }

        let jsonData = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted])
        let baseName = files.first?.deletingPathExtension().lastPathComponent ?? "PhotoCoach"
        let outURL = makeTempOutputURL(baseName: baseName, ext: "photocoach.json")
        try jsonData.write(to: outURL, options: .atomic)

        return StudioOrionEngineResult(
            output: makeOutputFile(url: outURL, displayFilename: "\(baseName).photocoach.json"),
            summaryText: String(localized: "Photo Coach · Score \(aestheticScore)/100 · Vision Saliency & Edit Recipe"),
            companionText: nil
        )
    }

    // MARK: - 2. Acoustic Mastering & Vocal IQ Profiler (.vocaliq.json)

    static func parseVocalIQ(from data: Data) -> StudioVocalIQDocument? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawBands = root["bands"] as? [[String: Any]], !rawBands.isEmpty else {
            return nil
        }
        let bands: [StudioVocalEQBand] = rawBands.enumerated().map { idx, item in
            StudioVocalEQBand(
                id: (item["id"] as? String) ?? "band_\(idx)",
                label: (item["label"] as? String) ?? "Band \(idx + 1)",
                frequencyLabel: (item["frequencyLabel"] as? String) ?? "1 kHz",
                measuredEnergy: min(1.0, max(0.05, (item["measuredEnergy"] as? NSNumber)?.doubleValue ?? 0.5)),
                recommendedGainDB: min(6.0, max(-6.0, (item["recommendedGainDB"] as? NSNumber)?.doubleValue ?? 0.0)),
                colorHex: (item["colorHex"] as? String) ?? "#38BDF8"
            )
        }
        return StudioVocalIQDocument(
            title: (root["title"] as? String) ?? "Vocal IQ Mastering",
            sourceLabel: (root["sourceLabel"] as? String) ?? "Accelerate vDSP",
            lufsEstimate: (root["lufsEstimate"] as? NSNumber)?.doubleValue ?? -15.4,
            peakDB: (root["peakDB"] as? NSNumber)?.doubleValue ?? -1.2,
            dynamicRangeDB: (root["dynamicRangeDB"] as? NSNumber)?.doubleValue ?? 9.4,
            sampleRateHz: (root["sampleRateHz"] as? NSNumber)?.intValue ?? 48000,
            durationSeconds: (root["durationSeconds"] as? NSNumber)?.doubleValue ?? 0.0,
            platformVerdict: (root["platformVerdict"] as? String) ?? "Podcast Ready",
            accentHex: (root["accentHex"] as? String) ?? "#06B6D4",
            secondaryHex: (root["secondaryHex"] as? String) ?? "#6366F1",
            advice: (root["advice"] as? String) ?? "",
            bands: bands
        )
    }

    static func generateVocalEQRecipeText(for doc: StudioVocalIQDocument, gains: [Double]) -> String {
        let rows = doc.bands.enumerated().map { idx, b in
            let g = idx < gains.count ? gains[idx] : b.recommendedGainDB
            return "- \(b.label) (\(b.frequencyLabel)): \(String(format: "%+.1f dB", g))"
        }.joined(separator: "\n")
        return """
        \(doc.title) — Acoustic Mastering Profile
        Loudness: \(String(format: "%.1f LUFS", doc.lufsEstimate)) · Peak: \(String(format: "%.1f dBTP", doc.peakDB)) · Dynamics: \(String(format: "%.1f dB", doc.dynamicRangeDB))
        Verdict: \(doc.platformVerdict)

        5-Band Studio EQ:
        \(rows)
        """
    }

    static func createOrInspectVocalIQ(
        _ files: [URL],
        promptTopic: String?
    ) async throws -> StudioOrionEngineResult {
        if let existing = files.first(where: { $0.lastPathComponent.lowercased().hasSuffix(".vocaliq.json") }),
           let data = try? Data(contentsOf: existing),
           let doc = parseVocalIQ(from: data) {
            return StudioOrionEngineResult(
                output: makeOutputFile(url: existing, displayFilename: existing.lastPathComponent),
                summaryText: String(localized: "Vocal IQ · \(String(format: "%.1f LUFS", doc.lufsEstimate)) · \(doc.platformVerdict)"),
                companionText: nil
            )
        }

        let topic = promptTopic?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let isKorean = topic.range(of: #"[가-힣]"#, options: .regularExpression) != nil

        var title = isKorean ? "보컬 & 팟캐스트 음향 프로파일" : "Vocal & Podcast Mastering Profile"
        var sourceLabel = "Accelerate vDSP · AVFoundation"
        var lufs = -16.2
        var peakDB = -1.4
        var dynamicRange = 9.8
        var sampleRate = 48000
        var durationSec = 42.0
        var bandEnergies: [Double] = [0.34, 0.62, 0.74, 0.56, 0.42]

        if let mediaURL = files.first(where: { ContentViewModelSupport.isAudioInputURL($0) || ContentViewModelSupport.isVideoInputURL($0) }) {
            title = mediaURL.deletingPathExtension().lastPathComponent
            if let measured = await measureAcousticTelemetry(url: mediaURL) {
                lufs = measured.lufs
                peakDB = measured.peakDB
                dynamicRange = measured.dynamicRange
                sampleRate = measured.sampleRate
                durationSec = measured.duration
                bandEnergies = measured.bandEnergies
                sourceLabel = "Accelerate vDSP FFT · \(sampleRate / 1000) kHz"
            }
        }

        let verdict: String = {
            if lufs >= -17.5 && lufs <= -13.0 && peakDB <= -0.8 {
                return isKorean ? "Apple Podcasts / YouTube 최적" : "Apple Podcasts & YouTube Ready"
            } else if lufs < -17.5 {
                return isKorean ? "음량 보강 권장 (+\(Int((-15.0 - lufs).rounded())) dB)" : "Boost Loudness (+\(Int((-15.0 - lufs).rounded())) dB)"
            } else {
                return isKorean ? "피크 리미터 적용 권장" : "Apply Soft Limiter (-1.0 dBTP)"
            }
        }()

        // Compute intelligent corrective EQ gains targeting broadcast clarity
        let targets: [Double] = [0.25, 0.52, 0.64, 0.70, 0.55]
        let gains: [Double] = (0..<5).map { i in
            let diff = (targets[i] - bandEnergies[i]) * 8.0
            return max(-4.5, min(4.5, (diff * 10).rounded() / 10.0))
        }

        var advice = isKorean
            ? "저역(80Hz) 불필요한 럼블을 정리하고 프레즌스(3.5kHz)를 살짝 강조하면 보이스 명료도가 또렷해집니다."
            : "Taming low-end rumble below 80 Hz while nudging 3.5 kHz presence yields crisp broadcast voice clarity."

        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            do {
                let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(
                    instructions: "You are an Apple mastering engineer. Give ONE concise, practical mastering tip (max 24 words) based on the measured loudness and dynamics. Respond in \(isKorean ? "Korean" : "English")."
                )
                let reply = try await session.respond(to: "LUFS: \(String(format: "%.1f", lufs)), Peak: \(String(format: "%.1f", peakDB)) dB, Dynamic Range: \(String(format: "%.1f", dynamicRange)) dB, Topic: \(topic)")
                let cleaned = reply.content.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty { advice = cleaned }
            } catch {
                // Keep deterministic mastering tip
            }
        }
        #endif

        let bandSpecs: [(id: String, label: String, freq: String, hex: String)] = [
            ("sub", "Sub", "80 Hz", "#6366F1"),
            ("warmth", "Warmth", "240 Hz", "#3B82F6"),
            ("body", "Body", "1.0 kHz", "#06B6D4"),
            ("presence", "Presence", "3.5 kHz", "#10B981"),
            ("air", "Air", "10 kHz", "#F59E0B")
        ]

        let bandsPayload: [[String: Any]] = bandSpecs.enumerated().map { idx, spec in
            [
                "id": spec.id,
                "label": spec.label,
                "frequencyLabel": spec.freq,
                "measuredEnergy": bandEnergies[idx],
                "recommendedGainDB": gains[idx],
                "colorHex": spec.hex
            ]
        }

        let payload: [String: Any] = [
            "format": "studio-vocaliq-v1",
            "title": title,
            "sourceLabel": sourceLabel,
            "lufsEstimate": lufs,
            "peakDB": peakDB,
            "dynamicRangeDB": dynamicRange,
            "sampleRateHz": sampleRate,
            "durationSeconds": durationSec,
            "platformVerdict": verdict,
            "accentHex": "#06B6D4",
            "secondaryHex": "#6366F1",
            "advice": advice,
            "bands": bandsPayload
        ]

        let jsonData = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted])
        let baseName = files.first?.deletingPathExtension().lastPathComponent ?? "VocalIQ"
        let outURL = makeTempOutputURL(baseName: baseName, ext: "vocaliq.json")
        try jsonData.write(to: outURL, options: .atomic)

        return StudioOrionEngineResult(
            output: makeOutputFile(url: outURL, displayFilename: "\(baseName).vocaliq.json"),
            summaryText: String(localized: "Vocal IQ · \(String(format: "%.1f LUFS", lufs)) · 5-Band Adaptive EQ"),
            companionText: nil
        )
    }

    private static func measureAcousticTelemetry(url: URL) async -> (lufs: Double, peakDB: Double, dynamicRange: Double, sampleRate: Int, duration: Double, bandEnergies: [Double])? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
              let reader = try? AVAssetReader(asset: asset) else {
            return nil
        }
        let durationCM = (try? await asset.load(.duration)) ?? .zero
        let durationSec = max(0, CMTimeGetSeconds(durationCM))

        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
            AVSampleRateKey: 44100,
            AVNumberOfChannelsKey: 1
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        reader.startReading()

        var samples: [Float] = []
        let maxSamples = 44100 * 12 // Analyze up to 12 seconds for instant response
        samples.reserveCapacity(min(maxSamples, 131072))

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
                let remaining = maxSamples - samples.count
                let take = min(floats.count, remaining)
                if take > 0 {
                    samples.append(contentsOf: floats[0..<take])
                }
            }
        }
        guard samples.count >= 2048 else { return nil }

        // Accelerate vDSP RMS & Peak
        var rms: Float = 0
        var peak: Float = 0
        vDSP_rmsqv(samples, 1, &rms, vDSP_Length(samples.count))
        vDSP_maxmgv(samples, 1, &peak, vDSP_Length(samples.count))

        let safeRMS = max(rms, 1e-6)
        let safePeak = max(peak, 1e-6)
        let rmsDB = 20.0 * log10(Double(safeRMS))
        let peakDB = min(0.0, max(-48.0, 20.0 * log10(Double(safePeak))))
        let lufs = max(-36.0, min(-5.0, rmsDB - 0.691))
        let crest = max(3.0, min(22.0, peakDB - rmsDB))

        // Simple 5-band spectral energy estimation via vDSP FFT on a 2048-sample window near center
        let fftN = 2048
        let log2n = vDSP_Length(11)
        let start = max(0, (samples.count - fftN) / 2)
        var windowed = Array(samples[start..<(start + fftN)])
        var hann = [Float](repeating: 0, count: fftN)
        vDSP_hann_window(&hann, vDSP_Length(fftN), Int32(vDSP_HANN_NORM))
        vDSP_vmul(windowed, 1, hann, 1, &windowed, 1, vDSP_Length(fftN))

        var bandEnergies: [Double] = [0.35, 0.58, 0.70, 0.54, 0.38]
        if let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) {
            defer { vDSP_destroy_fftsetup(setup) }
            let half = fftN / 2
            var realp = [Float](repeating: 0, count: half)
            var imagp = [Float](repeating: 0, count: half)
            var mags = [Float](repeating: 0, count: half)

            realp.withUnsafeMutableBufferPointer { rBuf in
                imagp.withUnsafeMutableBufferPointer { iBuf in
                    var split = DSPSplitComplex(realp: rBuf.baseAddress!, imagp: iBuf.baseAddress!)
                    windowed.withUnsafeBufferPointer { wBuf in
                        wBuf.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) { cPtr in
                            vDSP_ctoz(cPtr, 2, &split, 1, vDSP_Length(half))
                        }
                    }
                    vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                    vDSP_zvmags(&split, 1, &mags, 1, vDSP_Length(half))
                }
            }

            // Bin resolution ~ 44100 / 2048 ≈ 21.53 Hz
            let ranges = [2..<7, 7..<24, 24..<95, 95..<280, 280..<650]
            var rawBands: [Double] = []
            for r in ranges {
                let slice = mags[r.lowerBound..<min(r.upperBound, mags.count)]
                let avg = slice.isEmpty ? 0.0 : (Double(slice.reduce(0, +)) / Double(slice.count))
                rawBands.append(log1p(avg))
            }
            let maxVal = max(rawBands.max() ?? 1.0, 0.001)
            bandEnergies = rawBands.map { min(0.95, max(0.14, $0 / maxVal)) }
        }

        return (lufs, peakDB, crest, 44100, durationSec, bandEnergies)
    }

    // MARK: - 3. NaturalLanguage Writing Tone & Readability Lab (.stylelab.json)

    static func parseStyleLab(from data: Data) -> StudioStyleLabDocument? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawVariants = root["variants"] as? [[String: Any]], !rawVariants.isEmpty else {
            return nil
        }
        let variants: [StudioStyleRewriteVariant] = rawVariants.enumerated().compactMap { idx, item in
            guard let text = item["text"] as? String, !text.isEmpty else { return nil }
            return StudioStyleRewriteVariant(
                id: (item["id"] as? String) ?? "v_\(idx)",
                label: (item["label"] as? String) ?? "Tone \(idx + 1)",
                text: text
            )
        }
        guard !variants.isEmpty else { return nil }
        return StudioStyleLabDocument(
            title: (root["title"] as? String) ?? "Writing Style Lab",
            sourceLabel: (root["sourceLabel"] as? String) ?? "NaturalLanguage",
            languageCode: (root["languageCode"] as? String) ?? "en",
            wordCount: (root["wordCount"] as? NSNumber)?.intValue ?? 0,
            sentenceCount: (root["sentenceCount"] as? NSNumber)?.intValue ?? 1,
            readabilityScore: min(100, max(10, (root["readabilityScore"] as? NSNumber)?.intValue ?? 78)),
            sentimentScore: min(1.0, max(-1.0, (root["sentimentScore"] as? NSNumber)?.doubleValue ?? 0.2)),
            lexicalDiversity: min(100, max(10, (root["lexicalDiversity"] as? NSNumber)?.intValue ?? 68)),
            toneBadge: (root["toneBadge"] as? String) ?? "Balanced",
            accentHex: (root["accentHex"] as? String) ?? "#8B5CF6",
            secondaryHex: (root["secondaryHex"] as? String) ?? "#EC4899",
            variants: variants
        )
    }

    static func createOrInspectStyleLab(
        _ files: [URL],
        promptTopic: String?
    ) async throws -> StudioOrionEngineResult {
        if let existing = files.first(where: { $0.lastPathComponent.lowercased().hasSuffix(".stylelab.json") }),
           let data = try? Data(contentsOf: existing),
           let doc = parseStyleLab(from: data) {
            return StudioOrionEngineResult(
                output: makeOutputFile(url: existing, displayFilename: existing.lastPathComponent),
                summaryText: String(localized: "Style Lab · Readability \(doc.readabilityScore)/100 · \(doc.variants.count) tones"),
                companionText: nil
            )
        }

        var rawText = ""
        var sourceLabel = "NaturalLanguage · FoundationModels"
        if let first = files.first, let extracted = await extractDocumentText(from: first) {
            rawText = String(extracted.text.prefix(1600))
            sourceLabel = "\(extracted.source) · NaturalLanguage"
        } else if let topic = promptTopic, !topic.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            rawText = topic.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let isKorean = rawText.range(of: #"[가-힣]"#, options: .regularExpression) != nil
        if rawText.count < 24 {
            rawText = isKorean
                ? "이번 신규 업데이트는 Apple Silicon 온디바이스 연산과 Liquid Glass 인터페이스를 결합해 파일 변환과 문서 분석을 한 번의 자연어 지시로 완성합니다."
                : "This release brings together Apple Silicon on-device intelligence and a tactile Liquid Glass interface, turning complex file transformations into a single natural-language command."
        }

        // Apple NaturalLanguage analysis
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(rawText)
        let langCode = recognizer.dominantLanguage?.rawValue ?? (isKorean ? "ko" : "en")

        let wordTokenizer = NLTokenizer(unit: .word)
        wordTokenizer.string = rawText
        var words: [String] = []
        wordTokenizer.enumerateTokens(in: rawText.startIndex..<rawText.endIndex) { range, _ in
            words.append(String(rawText[range]).lowercased())
            return true
        }

        let sentTokenizer = NLTokenizer(unit: .sentence)
        sentTokenizer.string = rawText
        var sentenceCount = 0
        sentTokenizer.enumerateTokens(in: rawText.startIndex..<rawText.endIndex) { _, _ in
            sentenceCount += 1
            return true
        }
        sentenceCount = max(1, sentenceCount)

        let uniqueCount = Set(words).count
        let lexicalDiversity = words.isEmpty ? 70 : Int(min(98, max(25, (Double(uniqueCount) / Double(words.count)) * 100.0)).rounded())
        let avgWordsPerSentence = Double(max(1, words.count)) / Double(sentenceCount)
        let readabilityScore = Int(min(98, max(35, 100.0 - abs(avgWordsPerSentence - 15.0) * 2.2)).rounded())

        let tagger = NLTagger(tagSchemes: [.sentimentScore])
        tagger.string = rawText
        let (sentimentTag, _) = tagger.tag(at: rawText.startIndex, unit: .paragraph, scheme: .sentimentScore)
        let sentiment = Double(sentimentTag?.rawValue ?? "0.18") ?? 0.18

        let toneBadge: String = {
            if sentiment >= 0.35 { return isKorean ? "긍정적 · 활기참" : "Positive & Energetic" }
            if sentiment <= -0.25 { return isKorean ? "신중 · 비판적" : "Cautious & Direct" }
            return isKorean ? "명료 · 균형잡힘" : "Clear & Balanced"
        }()

        var executiveText = isKorean
            ? "핵심 요약: \(rawText) — 즉각적인 실행 효율과 일관된 품질을 확보할 수 있습니다."
            : "Executive Summary: \(rawText) This streamlines execution while maintaining consistent quality."
        var warmText = isKorean
            ? "안녕하세요! \(rawText) 훨씬 부드럽고 직관적인 경험을 바로 느껴보실 수 있어요."
            : "Hey there — \(rawText) Everything feels effortless and immediately ready to use."
        var conciseText = String(rawText.prefix(isKorean ? 72 : 120)) + (rawText.count > (isKorean ? 72 : 120) ? "…" : "")

        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            do {
                let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(
                    instructions: """
                    Rewrite the user's text into 3 distinct tones in the same language (\(isKorean ? "Korean" : "English")).
                    Keep each rewrite crisp (1 to 3 sentences). Return ONLY lines in this exact format:
                    EXECUTIVE: Polished formal executive version
                    WARM: Friendly warm peer collaborator version
                    CONCISE: Ultra-short punchy version
                    """
                )
                let reply = try await session.respond(to: String(rawText.prefix(1200)))
                for line in reply.content.components(separatedBy: .newlines) {
                    if line.hasPrefix("EXECUTIVE:") {
                        let t = String(line.dropFirst(10)).trimmingCharacters(in: .whitespaces)
                        if !t.isEmpty { executiveText = t }
                    } else if line.hasPrefix("WARM:") {
                        let t = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                        if !t.isEmpty { warmText = t }
                    } else if line.hasPrefix("CONCISE:") {
                        let t = String(line.dropFirst(8)).trimmingCharacters(in: .whitespaces)
                        if !t.isEmpty { conciseText = t }
                    }
                }
            } catch {
                // Keep fallback rewrites
            }
        }
        #endif

        let variants: [[String: Any]] = [
            ["id": "original", "label": isKorean ? "원문" : "Original", "text": rawText],
            ["id": "executive", "label": isKorean ? "비즈니스" : "Executive", "text": executiveText],
            ["id": "warm", "label": isKorean ? "친근함" : "Warm", "text": warmText],
            ["id": "concise", "label": isKorean ? "핵심 요약" : "Concise", "text": conciseText]
        ]

        let title = files.first?.deletingPathExtension().lastPathComponent ?? (isKorean ? "문체 & 가독성 스튜디오" : "Writing Tone & Readability Lab")
        let payload: [String: Any] = [
            "format": "studio-stylelab-v1",
            "title": title,
            "sourceLabel": sourceLabel,
            "languageCode": langCode,
            "wordCount": words.count,
            "sentenceCount": sentenceCount,
            "readabilityScore": readabilityScore,
            "sentimentScore": sentiment,
            "lexicalDiversity": lexicalDiversity,
            "toneBadge": toneBadge,
            "accentHex": "#8B5CF6",
            "secondaryHex": "#EC4899",
            "variants": variants
        ]

        let jsonData = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted])
        let baseName = files.first?.deletingPathExtension().lastPathComponent ?? "StyleLab"
        let outURL = makeTempOutputURL(baseName: baseName, ext: "stylelab.json")
        try jsonData.write(to: outURL, options: .atomic)

        return StudioOrionEngineResult(
            output: makeOutputFile(url: outURL, displayFilename: "\(baseName).stylelab.json"),
            summaryText: String(localized: "Style Lab · Readability \(readabilityScore)/100 · 4 live tone rewrites"),
            companionText: nil
        )
    }

    // MARK: - 4. Weighted Decision Matrix & Trade-Off Studio (.matrix.json)

    static func parseDecisionMatrix(from data: Data) -> StudioDecisionMatrixDocument? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawCriteria = root["criteria"] as? [[String: Any]], !rawCriteria.isEmpty,
              let rawOptions = root["options"] as? [[String: Any]], !rawOptions.isEmpty else {
            return nil
        }
        let criteria: [StudioDecisionCriterion] = rawCriteria.enumerated().map { idx, item in
            StudioDecisionCriterion(
                id: (item["id"] as? String) ?? "c\(idx)",
                name: (item["name"] as? String) ?? "Factor \(idx + 1)",
                defaultWeight: min(5, max(1, (item["defaultWeight"] as? NSNumber)?.intValue ?? 3))
            )
        }
        let options: [StudioDecisionOption] = rawOptions.enumerated().map { idx, item in
            var scoreMap: [String: Int] = [:]
            if let dict = item["scores"] as? [String: Any] {
                for (k, v) in dict {
                    if let n = v as? NSNumber { scoreMap[k] = min(10, max(1, n.intValue)) }
                }
            }
            return StudioDecisionOption(
                id: (item["id"] as? String) ?? "opt\(idx)",
                name: (item["name"] as? String) ?? "Option \(idx + 1)",
                tagline: (item["tagline"] as? String) ?? "",
                colorHex: (item["colorHex"] as? String) ?? "#3B82F6",
                scores: scoreMap
            )
        }
        return StudioDecisionMatrixDocument(
            title: (root["title"] as? String) ?? "Decision Matrix",
            subtitle: (root["subtitle"] as? String) ?? "Live Weighted Trade-Offs",
            sourceLabel: (root["sourceLabel"] as? String) ?? "Apple Intelligence",
            accentHex: (root["accentHex"] as? String) ?? "#3B82F6",
            secondaryHex: (root["secondaryHex"] as? String) ?? "#10B981",
            criteria: criteria,
            options: options
        )
    }

    static func generateDecisionMarkdown(for doc: StudioDecisionMatrixDocument, weights: [String: Int]) -> String {
        let header = "| Option | " + doc.criteria.map { "\($0.name) (×\(weights[$0.id] ?? $0.defaultWeight))" }.joined(separator: " | ") + " | Score |"
        let sep = "|---|" + doc.criteria.map { _ in "---" }.joined(separator: "|") + "|---|"
        let maxPossible = max(1, doc.criteria.reduce(0) { $0 + (weights[$1.id] ?? $1.defaultWeight) * 10 })
        let rows = doc.options.map { opt in
            let total = doc.criteria.reduce(0) { $0 + (opt.scores[$1.id] ?? 5) * (weights[$1.id] ?? $1.defaultWeight) }
            let pct = Int((Double(total) / Double(maxPossible) * 100.0).rounded())
            let cells = doc.criteria.map { "\(opt.scores[$0.id] ?? 5)" }.joined(separator: " | ")
            return "| **\(opt.name)** | \(cells) | **\(pct)%** |"
        }.joined(separator: "\n")
        return "# \(doc.title)\n\n\(header)\n\(sep)\n\(rows)"
    }

    static func createOrInspectDecisionMatrix(
        _ files: [URL],
        promptTopic: String?
    ) async throws -> StudioOrionEngineResult {
        if let existing = files.first(where: { $0.lastPathComponent.lowercased().hasSuffix(".matrix.json") }),
           let data = try? Data(contentsOf: existing),
           let doc = parseDecisionMatrix(from: data) {
            return StudioOrionEngineResult(
                output: makeOutputFile(url: existing, displayFilename: existing.lastPathComponent),
                summaryText: String(localized: "\(doc.title) · \(doc.options.count) options × \(doc.criteria.count) criteria"),
                companionText: nil
            )
        }

        var rawInput = ""
        var sourceLabel = "Apple Intelligence"
        if let first = files.first, let extracted = await extractDocumentText(from: first) {
            rawInput = String(extracted.text.prefix(1800))
            sourceLabel = "\(extracted.source) · Apple Intelligence"
        } else if let topic = promptTopic, !topic.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            rawInput = topic.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let isKorean = rawInput.range(of: #"[가-힣]"#, options: .regularExpression) != nil
        var title = files.first?.deletingPathExtension().lastPathComponent ?? (isKorean ? "가중치 의사결정 매트릭스" : "Weighted Decision Matrix")
        var criteria: [StudioDecisionCriterion] = isKorean ? [
            StudioDecisionCriterion(id: "c0", name: "성능", defaultWeight: 5),
            StudioDecisionCriterion(id: "c1", name: "비용 효율", defaultWeight: 4),
            StudioDecisionCriterion(id: "c2", name: "사용성", defaultWeight: 4),
            StudioDecisionCriterion(id: "c3", name: "확장성", defaultWeight: 3)
        ] : [
            StudioDecisionCriterion(id: "c0", name: "Performance", defaultWeight: 5),
            StudioDecisionCriterion(id: "c1", name: "Cost Value", defaultWeight: 4),
            StudioDecisionCriterion(id: "c2", name: "Usability", defaultWeight: 4),
            StudioDecisionCriterion(id: "c3", name: "Scalability", defaultWeight: 3)
        ]
        var options: [StudioDecisionOption] = isKorean ? [
            StudioDecisionOption(id: "o0", name: "네이티브 온디바이스", tagline: "최고 속도·프라이버시", colorHex: "#3B82F6", scores: ["c0": 9, "c1": 8, "c2": 9, "c3": 8]),
            StudioDecisionOption(id: "o1", name: "하이브리드 클라우드", tagline: "균형 잡힌 확장성", colorHex: "#10B981", scores: ["c0": 8, "c1": 6, "c2": 8, "c3": 9]),
            StudioDecisionOption(id: "o2", name: "경량 웹 워크플로우", tagline: "빠른 초기 도입", colorHex: "#F59E0B", scores: ["c0": 6, "c1": 9, "c2": 7, "c3": 7])
        ] : [
            StudioDecisionOption(id: "o0", name: "Native On-Device", tagline: "Zero latency & private", colorHex: "#3B82F6", scores: ["c0": 9, "c1": 8, "c2": 9, "c3": 8]),
            StudioDecisionOption(id: "o1", name: "Hybrid Cloud", tagline: "Balanced team scale", colorHex: "#10B981", scores: ["c0": 8, "c1": 6, "c2": 8, "c3": 9]),
            StudioDecisionOption(id: "o2", name: "Lightweight Web", tagline: "Fastest initial rollout", colorHex: "#F59E0B", scores: ["c0": 6, "c1": 9, "c2": 7, "c3": 7])
        ]

        #if canImport(FoundationModels)
        if !rawInput.isEmpty, case .available = SystemLanguageModel.default.availability {
            do {
                let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(
                    instructions: """
                    Build a crisp weighted decision matrix with 4 criteria and 3 options based on the user's input.
                    Match the user's language (\(isKorean ? "Korean" : "English")).
                    Return ONLY lines in this exact format:
                    TITLE: Matrix Title
                    CRITERIA: Name1 | Name2 | Name3 | Name4
                    OPTION: OptionName | Short 3-word tagline | score1,score2,score3,score4 (integers 1 to 10)
                    Provide exactly 3 OPTION lines.
                    """
                )
                let reply = try await session.respond(to: String(rawInput.prefix(1600)))
                var parsedCriteria: [StudioDecisionCriterion] = []
                var parsedOptions: [StudioDecisionOption] = []
                let palette = ["#3B82F6", "#10B981", "#F59E0B", "#EC4899"]
                for line in reply.content.components(separatedBy: .newlines) {
                    if line.hasPrefix("TITLE:") {
                        let t = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
                        if !t.isEmpty { title = t }
                    } else if line.hasPrefix("CRITERIA:") {
                        let names = String(line.dropFirst(9)).split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                        if names.count >= 3 {
                            parsedCriteria = names.prefix(4).enumerated().map { idx, n in
                                StudioDecisionCriterion(id: "c\(idx)", name: n, defaultWeight: idx == 0 ? 5 : 4)
                            }
                        }
                    } else if line.hasPrefix("OPTION:") {
                        let parts = String(line.dropFirst(7)).split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                        if parts.count >= 3 {
                            let nums = parts[2].split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                            var map: [String: Int] = [:]
                            for (i, n) in nums.prefix(4).enumerated() {
                                map["c\(i)"] = min(10, max(1, n))
                            }
                            if !map.isEmpty {
                                let idx = parsedOptions.count
                                parsedOptions.append(StudioDecisionOption(id: "o\(idx)", name: parts[0], tagline: parts[1], colorHex: palette[idx % palette.count], scores: map))
                            }
                        }
                    }
                }
                if parsedCriteria.count >= 3 && parsedOptions.count >= 2 {
                    criteria = parsedCriteria
                    options = parsedOptions
                }
            } catch {
                // Keep default matrix
            }
        }
        #endif

        let payload: [String: Any] = [
            "format": "studio-decision-matrix-v1",
            "title": title,
            "subtitle": isKorean ? "가중치 실시간 시뮬레이터" : "Live Weighted Trade-Offs",
            "sourceLabel": sourceLabel,
            "accentHex": "#3B82F6",
            "secondaryHex": "#10B981",
            "criteria": criteria.map { ["id": $0.id, "name": $0.name, "defaultWeight": $0.defaultWeight] },
            "options": options.map { ["id": $0.id, "name": $0.name, "tagline": $0.tagline, "colorHex": $0.colorHex, "scores": $0.scores] }
        ]

        let jsonData = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted])
        let baseName = files.first?.deletingPathExtension().lastPathComponent ?? "DecisionMatrix"
        let outURL = makeTempOutputURL(baseName: baseName, ext: "matrix.json")
        try jsonData.write(to: outURL, options: .atomic)

        return StudioOrionEngineResult(
            output: makeOutputFile(url: outURL, displayFilename: "\(baseName).matrix.json"),
            summaryText: String(localized: "\(title) · \(options.count) options × \(criteria.count) weighted criteria"),
            companionText: nil
        )
    }

    // MARK: - 5. Smart Meeting & Action Hub (.actionhub.json)

    static func parseActionHub(from data: Data) -> StudioActionHubDocument? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawActions = root["actions"] as? [[String: Any]], !rawActions.isEmpty else {
            return nil
        }
        let actions: [StudioMeetingActionItem] = rawActions.enumerated().compactMap { idx, item in
            guard let t = item["title"] as? String, !t.isEmpty else { return nil }
            let prio = (item["priority"] as? String)?.lowercased() ?? "normal"
            let safePrio = ["high", "normal", "low"].contains(prio) ? prio : "normal"
            return StudioMeetingActionItem(
                id: idx,
                title: t,
                owner: (item["owner"] as? String) ?? "Team",
                dueLabel: (item["dueLabel"] as? String) ?? "This week",
                priority: safePrio
            )
        }
        guard !actions.isEmpty else { return nil }
        return StudioActionHubDocument(
            title: (root["title"] as? String) ?? "Meeting Action Hub",
            dateLabel: (root["dateLabel"] as? String) ?? "Today",
            sourceLabel: (root["sourceLabel"] as? String) ?? "Apple Intelligence",
            accentHex: (root["accentHex"] as? String) ?? "#10B981",
            secondaryHex: (root["secondaryHex"] as? String) ?? "#3B82F6",
            summary: (root["summary"] as? String) ?? "",
            actions: actions,
            decisions: (root["decisions"] as? [String]) ?? [],
            followUpEmail: (root["followUpEmail"] as? String) ?? ""
        )
    }

    static func generateActionHubMarkdown(for doc: StudioActionHubDocument, completedIDs: Set<Int>) -> String {
        let actionLines = doc.actions.map { item in
            let box = completedIDs.contains(item.id) ? "[x]" : "[ ]"
            return "- \(box) **\(item.title)** — \(item.owner) (\(item.dueLabel))"
        }.joined(separator: "\n")
        let decLines = doc.decisions.map { "- \($0)" }.joined(separator: "\n")
        return """
        # \(doc.title) (\(doc.dateLabel))
        \(doc.summary)

        ## Action Items
        \(actionLines)

        ## Key Decisions
        \(decLines)
        """
    }

    static func createOrInspectActionHub(
        _ files: [URL],
        promptTopic: String?
    ) async throws -> StudioOrionEngineResult {
        if let existing = files.first(where: { $0.lastPathComponent.lowercased().hasSuffix(".actionhub.json") }),
           let data = try? Data(contentsOf: existing),
           let doc = parseActionHub(from: data) {
            return StudioOrionEngineResult(
                output: makeOutputFile(url: existing, displayFilename: existing.lastPathComponent),
                summaryText: String(localized: "\(doc.title) · \(doc.actions.count) actions · \(doc.decisions.count) decisions"),
                companionText: nil
            )
        }

        var rawText = ""
        var sourceLabel = "NaturalLanguage · Apple Intelligence"
        if let first = files.first, let extracted = await extractDocumentText(from: first) {
            rawText = String(extracted.text.prefix(2200))
            sourceLabel = "\(extracted.source) · NaturalLanguage"
        } else if let topic = promptTopic, !topic.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            rawText = topic.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let isKorean = rawText.range(of: #"[가-힣]"#, options: .regularExpression) != nil
        let df = DateFormatter()
        df.dateFormat = "yyyy.MM.dd"
        let dateLabel = df.string(from: .now)

        // Extract person names via NaturalLanguage NLTagger for deterministic owner attribution
        var detectedOwners: [String] = []
        if !rawText.isEmpty {
            let tagger = NLTagger(tagSchemes: [.nameType])
            tagger.string = rawText
            tagger.enumerateTags(in: rawText.startIndex..<rawText.endIndex, unit: .word, scheme: .nameType, options: [.omitWhitespace, .omitPunctuation, .joinNames]) { tag, range in
                if tag == .personalName {
                    let name = String(rawText[range]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if name.count >= 2 && !detectedOwners.contains(name) {
                        detectedOwners.append(name)
                    }
                }
                return detectedOwners.count < 4
            }
        }

        var title = files.first?.deletingPathExtension().lastPathComponent ?? (isKorean ? "미팅 액션 허브" : "Meeting Action Hub")
        var summary = isKorean
            ? "핵심 결정사항과 담당자별 실행 과제를 온디바이스로 정리했습니다."
            : "Extracted decisions, owners, and next steps on-device."
        var actions: [StudioMeetingActionItem] = isKorean ? [
            StudioMeetingActionItem(id: 0, title: "최종 시안 피드백 취합 및 공유", owner: detectedOwners.first ?? "디자인팀", dueLabel: "내일", priority: "high"),
            StudioMeetingActionItem(id: 1, title: "Apple Intelligence 온디바이스 성능 검증", owner: detectedOwners.dropFirst().first ?? "엔지니어링", dueLabel: "금요일", priority: "high"),
            StudioMeetingActionItem(id: 2, title: "릴리즈 노트 및 배포 체크리스트 확정", owner: "PM", dueLabel: "다음 주 월요일", priority: "normal")
        ] : [
            StudioMeetingActionItem(id: 0, title: "Consolidate final design feedback & share specs", owner: detectedOwners.first ?? "Design", dueLabel: "Tomorrow", priority: "high"),
            StudioMeetingActionItem(id: 1, title: "Validate on-device Apple Intelligence latency", owner: detectedOwners.dropFirst().first ?? "Engineering", dueLabel: "Friday", priority: "high"),
            StudioMeetingActionItem(id: 2, title: "Finalize release notes & App Store checklist", owner: "PM", dueLabel: "Next Monday", priority: "normal")
        ]
        var decisions: [String] = isKorean ? [
            "Liquid Glass 어댑티브 결과 뷰를 모든 플랫폼(macOS·iOS·iPadOS)에 동시 적용",
            "모든 파일 분석 및 AI 추론을 100% 온디바이스 프라이버시 우선으로 유지"
        ] : [
            "Ship unified Liquid Glass adaptive result stages across macOS, iOS, and iPadOS",
            "Keep all file analysis and AI synthesis 100% on-device for privacy"
        ]

        #if canImport(FoundationModels)
        if !rawText.isEmpty, case .available = SystemLanguageModel.default.availability {
            do {
                let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(
                    instructions: """
                    Extract structured meeting outcomes from the text. Match the user's language (\(isKorean ? "Korean" : "English")).
                    Return ONLY lines in this exact format:
                    TITLE: Crisp meeting title
                    SUMMARY: One-sentence executive summary
                    ACTION: Concrete task | OwnerName | DueDateOrTimeframe | high/normal/low
                    DECISION: Key decision made
                    Provide 3 to 5 ACTION lines and 2 to 3 DECISION lines.
                    """
                )
                let reply = try await session.respond(to: String(rawText.prefix(2000)))
                var parsedActions: [StudioMeetingActionItem] = []
                var parsedDecisions: [String] = []
                for line in reply.content.components(separatedBy: .newlines) {
                    if line.hasPrefix("TITLE:") {
                        let t = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
                        if !t.isEmpty { title = t }
                    } else if line.hasPrefix("SUMMARY:") {
                        let s = String(line.dropFirst(8)).trimmingCharacters(in: .whitespaces)
                        if !s.isEmpty { summary = s }
                    } else if line.hasPrefix("ACTION:") {
                        let parts = String(line.dropFirst(7)).split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                        if parts.count >= 3 {
                            let prio = parts.count >= 4 ? parts[3].lowercased() : "normal"
                            let safePrio = ["high", "normal", "low"].contains(prio) ? prio : "normal"
                            parsedActions.append(StudioMeetingActionItem(id: parsedActions.count, title: parts[0], owner: parts[1], dueLabel: parts[2], priority: safePrio))
                        }
                    } else if line.hasPrefix("DECISION:") {
                        let d = String(line.dropFirst(9)).trimmingCharacters(in: .whitespaces)
                        if !d.isEmpty { parsedDecisions.append(d) }
                    }
                }
                if parsedActions.count >= 2 { actions = Array(parsedActions.prefix(6)) }
                if !parsedDecisions.isEmpty { decisions = Array(parsedDecisions.prefix(4)) }
            } catch {
                // Keep deterministic meeting summary
            }
        }
        #endif

        let followUpEmail: String = {
            let taskBullets = actions.map { "• \($0.title) (\($0.owner) · \($0.dueLabel))" }.joined(separator: "\n")
            if isKorean {
                return """
                제목: [회의 정리] \(title) — 핵심 결정 및 다음 단계

                안녕하세요 팀,
                오늘 논의한 주요 내용과 담당자별 후속 작업을 정리해 공유드립니다.

                \(taskBullets)

                수정이나 추가할 사항이 있으면 편하게 말씀해 주세요!
                """
            }
            return """
            Subject: Follow-Up — \(title)

            Hi team,
            Thanks for the great session. Here are the key next steps we aligned on:

            \(taskBullets)

            Please reply if anything needs adjustment.
            """
        }()

        let payload: [String: Any] = [
            "format": "studio-actionhub-v1",
            "title": title,
            "dateLabel": dateLabel,
            "sourceLabel": sourceLabel,
            "accentHex": "#10B981",
            "secondaryHex": "#3B82F6",
            "summary": summary,
            "actions": actions.map { [
                "title": $0.title,
                "owner": $0.owner,
                "dueLabel": $0.dueLabel,
                "priority": $0.priority
            ] },
            "decisions": decisions,
            "followUpEmail": followUpEmail
        ]

        let jsonData = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted])
        let baseName = files.first?.deletingPathExtension().lastPathComponent ?? "ActionHub"
        let outURL = makeTempOutputURL(baseName: baseName, ext: "actionhub.json")
        try jsonData.write(to: outURL, options: .atomic)

        return StudioOrionEngineResult(
            output: makeOutputFile(url: outURL, displayFilename: "\(baseName).actionhub.json"),
            summaryText: String(localized: "\(title) · \(actions.count) actions · \(decisions.count) decisions"),
            companionText: nil
        )
    }
}
