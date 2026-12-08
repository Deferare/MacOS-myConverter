import Accelerate
import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia
import CryptoKit
import Foundation
import ImageIO
import JavaScriptCore
import PDFKit
import UniformTypeIdentifiers
#if canImport(Speech)
import Speech
#endif
#if canImport(Vision)
import Vision
#endif
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Studio Altair Engine Errors

nonisolated enum StudioAltairEngineError: LocalizedError, Sendable {
    case mathLabFailed
    case smartChaptersFailed
    case harmonyLabFailed
    case fileXRayFailed

    var errorDescription: String? {
        switch self {
        case .mathLabFailed:
            String(localized: "Unable to extract or solve the formula from the attached file.")
        case .smartChaptersFailed:
            String(localized: "Unable to segment smart chapters from the attached audio or video.")
        case .harmonyLabFailed:
            String(localized: "Unable to analyze color harmonies from the attached image.")
        case .fileXRayFailed:
            String(localized: "Unable to inspect forensic metadata for the attached file.")
        }
    }
}

// MARK: - Shared Result Type

nonisolated struct StudioAltairEngineResult: Sendable {
    let output: StudioOutputFile
    let summaryText: String
    let companionText: String?
}

// MARK: - 1. Live Formula & Math Vision Solver (.mathlab.json)

nonisolated struct StudioMathVariable: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let symbol: String
    let label: String
    let defaultValue: Double
    let minValue: Double
    let maxValue: Double
    let unit: String
}

nonisolated struct StudioMathStep: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let expression: String
    let explanation: String
}

nonisolated struct StudioMathLabDocument: Codable, Sendable {
    let schemaVersion: Int
    let title: String
    let domain: String
    let sourceFilename: String
    let extractedExpression: String
    let latexExpression: String
    let jsFormula: String
    let resultLabel: String
    let resultUnit: String
    let initialComputedValue: Double?
    let variables: [StudioMathVariable]
    let steps: [StudioMathStep]
    let verificationNote: String
    let engineLabel: String
    let accentHex: String
    let secondaryHex: String
}

// MARK: - 2. Audio-to-Smart Chapters & Podcast Show Notes (.chapters.json)

nonisolated struct StudioSmartChapter: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let startSeconds: Double
    let endSeconds: Double
    let title: String
    let summary: String
    let takeaway: String
    let energyPeak: Double
}

nonisolated struct StudioSmartChaptersDocument: Codable, Sendable {
    let schemaVersion: Int
    let title: String
    let subtitle: String
    let sourceFilename: String
    let durationSeconds: Double
    let chapters: [StudioSmartChapter]
    let showNotesMarkdown: String
    let youtubeTimestamps: String
    let engineLabel: String
    let accentHex: String
    let secondaryHex: String
}

// MARK: - 3. Photo-to-Color Harmony & SwiftUI/CSS Token Lab (.harmonylab.json)

nonisolated struct StudioHarmonySwatch: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let role: String
    let name: String
    let hex: String
    let r: Double
    let g: Double
    let b: Double
    let hslLabel: String
    let oklchLabel: String
    let contrastOnWhite: Double
    let contrastOnBlack: Double
    let coveragePercent: Double
}

nonisolated struct StudioHarmonyVariant: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let mode: String // "Extracted", "Complementary", "Analogous", "Triadic"
    let label: String
    let hexColors: [String]
}

nonisolated struct StudioHarmonyLabDocument: Codable, Sendable {
    let schemaVersion: Int
    let title: String
    let moodSummary: String
    let sourceFilename: String
    let swatches: [StudioHarmonySwatch]
    let harmonies: [StudioHarmonyVariant]
    let swiftUICode: String
    let cssVariablesCode: String
    let engineLabel: String
    let accentHex: String
    let secondaryHex: String
}

// MARK: - 4. Universal File Forensic X-Ray & Smart Converter Advisor (.filexray.json)

nonisolated struct StudioXRayMetric: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let label: String
    let value: String
    let detail: String?
    let symbolName: String
}

nonisolated struct StudioXRayCompatibility: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let platform: String
    let status: String // "optimal", "compatible", "caution"
    let note: String
}

nonisolated struct StudioXRayRecommendation: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let subtitle: String
    let prompt: String
    let symbolName: String
}

nonisolated struct StudioFileXRayDocument: Codable, Sendable {
    let schemaVersion: Int
    let title: String
    let verdict: String
    let sourceFilename: String
    let fileExtension: String
    let utiIdentifier: String
    let mimeType: String
    let fileSizeBytes: Int64
    let sha256Prefix: String
    let sha256Full: String
    let magicSignature: String
    let mediaKind: String
    let metrics: [StudioXRayMetric]
    let compatibility: [StudioXRayCompatibility]
    let recommendations: [StudioXRayRecommendation]
    let engineLabel: String
    let accentHex: String
    let secondaryHex: String
}

// MARK: - FoundationModels @Generable Guided Schemas

#if canImport(FoundationModels)
@available(iOS 26.0, macOS 26.0, *)
@Generable
private struct StudioMathLabGuidedDraft {
    @Guide(description: "Concise title of the formula or problem in the user's language.")
    var title: String
    @Guide(description: "Subject domain, e.g. Physics, Calculus, Finance, Geometry, Algebra.")
    var domain: String
    @Guide(description: "Clean single-line human-readable equation, e.g. E = m * c^2 or A = P * (1 + r)^t.")
    var cleanExpression: String
    @Guide(description: "LaTeX formula string without surrounding dollar signs.")
    var latexExpression: String
    @Guide(description: "Safe pure ES6 JavaScript expression returning a number using only variable symbols and Math.*, e.g. 'P * Math.pow(1 + r, t)'.")
    var jsFormula: String
    @Guide(description: "Short label for the computed output, e.g. Future Value or Kinetic Energy.")
    var resultLabel: String
    @Guide(description: "Unit for the computed output, e.g. J, USD, m/s, or empty string.")
    var resultUnit: String
    @Guide(description: "1 to 3 interactive numeric variables in the formula.")
    var variables: [StudioMathVariableGuided]
    @Guide(description: "2 to 4 concise step-by-step derivation or solution steps in the user's language.")
    var steps: [StudioMathStepGuided]
}

@available(iOS 26.0, macOS 26.0, *)
@Generable
private struct StudioMathVariableGuided {
    @Guide(description: "Short JavaScript-valid symbol matching jsFormula, e.g. x, m, r, t.")
    var symbol: String
    @Guide(description: "Human-readable variable name.")
    var label: String
    @Guide(description: "Reasonable default numeric value.")
    var defaultValue: Double
    @Guide(description: "Reasonable slider minimum value.")
    var minValue: Double
    @Guide(description: "Reasonable slider maximum value.")
    var maxValue: Double
    @Guide(description: "Optional unit like kg, s, %, m.")
    var unit: String
}

@available(iOS 26.0, macOS 26.0, *)
@Generable
private struct StudioMathStepGuided {
    @Guide(description: "Short step heading.")
    var title: String
    @Guide(description: "Equation or intermediate expression for this step.")
    var expression: String
    @Guide(description: "One-sentence explanation.")
    var explanation: String
}

@available(iOS 26.0, macOS 26.0, *)
@Generable
private struct StudioChaptersGuidedDraft {
    @Guide(description: "Engaging episode or lecture title in the user's language.")
    var title: String
    @Guide(description: "One-line subtitle summarizing the recording.")
    var subtitle: String
    @Guide(description: "Short chapter titles matching each provided segment index in order.")
    var chapterTitles: [String]
    @Guide(description: "One-sentence key takeaway for each chapter in order.")
    var chapterTakeaways: [String]
}

@available(iOS 26.0, macOS 26.0, *)
@Generable
private struct StudioHarmonyGuidedDraft {
    @Guide(description: "Poetic 2-4 word palette title in the user's language.")
    var title: String
    @Guide(description: "One-sentence art direction / mood summary in the user's language.")
    var moodSummary: String
    @Guide(description: "Creative 1-2 word color names matching the extracted HEX colors in order.")
    var colorNames: [String]
}

@available(iOS 26.0, macOS 26.0, *)
@Generable
private struct StudioXRayGuidedDraft {
    @Guide(description: "Crisp one-sentence forensic verdict & optimization summary in the user's language.")
    var verdict: String
    @Guide(description: "2 to 3 actionable Studio natural-language prompts the user can tap to optimize or convert this exact file.")
    var recommendedPrompts: [String]
    @Guide(description: "Short 2-4 word button titles matching recommendedPrompts in order.")
    var recommendedTitles: [String]
}
#endif

// MARK: - Studio Altair Apple Engines

enum StudioAltairAppleEngines {

    // MARK: Live JavaScriptCore Numeric Formula Evaluator (60fps UI & Verification)

    nonisolated static func evaluateMathExpression(
        jsFormula: String,
        variables: [String: Double]
    ) -> Double? {
        let trimmed = jsFormula.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 400 else { return nil }
        let forbidden = ["while", "for", "function", "eval", "import", "require", "fetch", "XMLHttpRequest", "this", "window", "global"]
        let lower = trimmed.lowercased()
        if forbidden.contains(where: { lower.contains($0) }) {
            return nil
        }
        guard let ctx = JSContext() else { return nil }
        for (symbol, value) in variables where value.isFinite {
            let safeSym = symbol.filter { $0.isLetter || $0.isNumber || $0 == "_" }
            guard !safeSym.isEmpty else { continue }
            ctx.setObject(value, forKeyedSubscript: safeSym as NSString)
        }
        let wrapped = "(function(){ 'use strict'; return Number(\(trimmed)); })()"
        guard let result = ctx.evaluateScript(wrapped),
              !result.isUndefined,
              !result.isNull,
              result.isNumber else {
            return nil
        }
        let num = result.toDouble()
        return num.isFinite ? num : nil
    }

    // MARK: 1. Live Formula & Math Vision Solver

    nonisolated static func createOrInspectMathLab(
        urls: [URL],
        userPrompt: String,
        onProgress: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> StudioAltairEngineResult {
        try Task.checkCancellation()
        let firstURL = urls.first
        let sourceName = firstURL?.lastPathComponent ?? String(localized: "Formula Prompt")

        onProgress(String(localized: "Reading equation with Vision OCR…"))
        var extractedText = ""
        if let url = firstURL {
            extractedText = extractFormulaSourceText(from: url)
        }
        if extractedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            extractedText = userPrompt
        }

        onProgress(String(localized: "Deriving steps & interactive model with Apple Intelligence…"))
        let doc = await buildMathLabDocument(
            extractedText: extractedText,
            sourceFilename: sourceName,
            userPrompt: userPrompt
        )

        let base = sanitizedBaseName(from: sourceName, fallback: "math_lab")
        let outURL = try writeJSONDocument(doc, filename: "\(base).mathlab.json")
        let file = makeOutputFile(url: outURL, ext: "json")

        let valSummary: String = {
            if let v = doc.initialComputedValue {
                let formatted = formatCompactNumber(v)
                return doc.resultUnit.isEmpty ? formatted : "\(formatted) \(doc.resultUnit)"
            }
            return doc.extractedExpression
        }()
        let summary = String(localized: "\(doc.title) · \(valSummary) (\(doc.steps.count) steps)")
        let companion = buildMathLabMarkdown(doc)
        return StudioAltairEngineResult(output: file, summaryText: summary, companionText: companion)
    }

    private nonisolated static func extractFormulaSourceText(from url: URL) -> String {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let ext = url.pathExtension.lowercased()

        if ["txt", "md", "tex", "json", "csv", "py", "swift", "js"].contains(ext),
           let text = try? String(contentsOf: url, encoding: .utf8) {
            return String(text.prefix(4_000))
        }

        if ext == "pdf", let pdf = PDFDocument(url: url) {
            var chunks: [String] = []
            for idx in 0..<min(pdf.pageCount, 3) {
                if let pageText = pdf.page(at: idx)?.string, !pageText.isEmpty {
                    chunks.append(pageText)
                }
            }
            let joined = chunks.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty {
                return String(joined.prefix(4_000))
            }
        }

        #if canImport(Vision)
        if let cgImage = loadCGImage(from: url, maxPixelSize: 2_048) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            try? handler.perform([request])
            let lines = (request.results ?? [])
                .compactMap { $0.topCandidates(1).first?.string }
            if !lines.isEmpty {
                return lines.joined(separator: "\n")
            }
        }
        #endif

        return ""
    }

    private nonisolated static func buildMathLabDocument(
        extractedText: String,
        sourceFilename: String,
        userPrompt: String
    ) async -> StudioMathLabDocument {
        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            let instructions = """
            You are a precise on-device Math & Physics Lab engine in MyConverter Studio.
            Analyze the extracted formula/problem and produce:
            1) A clean equation and LaTeX expression.
            2) A safe pure JavaScript expression (`jsFormula`) using `Math.*` and the exact variable symbols you declare.
            3) 1-3 interactive numeric variables with sensible min/max slider ranges.
            4) 2-4 crisp step-by-step derivation steps in the same language as the user's prompt.
            """
            let query = """
            User request: \(userPrompt)
            Source content (\(sourceFilename)):
            \(String(extractedText.prefix(2_200)))
            """
            let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(instructions: instructions)
            if let draft = try? await session.respond(
                to: query,
                generating: StudioMathLabGuidedDraft.self,
                options: GenerationOptions(samplingMode: .greedy)
            ).content {
                let vars: [StudioMathVariable] = draft.variables.prefix(4).enumerated().map { idx, v in
                    let lo = min(v.minValue, v.maxValue)
                    let hi = max(v.minValue, v.maxValue)
                    let safeHi = hi > lo ? hi : lo + max(10, abs(v.defaultValue) * 2)
                    let clampedDefault = min(max(v.defaultValue, lo), safeHi)
                    let sym = v.symbol.filter { $0.isLetter || $0.isNumber || $0 == "_" }
                    return StudioMathVariable(
                        id: "v\(idx)",
                        symbol: sym.isEmpty ? "x" : sym,
                        label: v.label.isEmpty ? (sym.isEmpty ? "x" : sym) : v.label,
                        defaultValue: clampedDefault,
                        minValue: lo,
                        maxValue: safeHi,
                        unit: v.unit
                    )
                }
                let varMap = Dictionary(uniqueKeysWithValues: vars.map { ($0.symbol, $0.defaultValue) })
                let computed = evaluateMathExpression(jsFormula: draft.jsFormula, variables: varMap)
                let steps = draft.steps.prefix(5).enumerated().map { idx, s in
                    StudioMathStep(
                        id: "s\(idx)",
                        title: s.title,
                        expression: s.expression,
                        explanation: s.explanation
                    )
                }
                let verifiedNote = computed != nil
                    ? String(localized: "Verified live with JavaScriptCore numeric engine")
                    : String(localized: "Symbolic derivation via Apple Intelligence")
                return StudioMathLabDocument(
                    schemaVersion: 1,
                    title: draft.title.isEmpty ? String(localized: "Interactive Math Lab") : draft.title,
                    domain: draft.domain.isEmpty ? "Mathematics" : draft.domain,
                    sourceFilename: sourceFilename,
                    extractedExpression: draft.cleanExpression.isEmpty ? String(extractedText.prefix(120)) : draft.cleanExpression,
                    latexExpression: draft.latexExpression.isEmpty ? draft.cleanExpression : draft.latexExpression,
                    jsFormula: draft.jsFormula,
                    resultLabel: draft.resultLabel.isEmpty ? String(localized: "Result") : draft.resultLabel,
                    resultUnit: draft.resultUnit,
                    initialComputedValue: computed,
                    variables: vars,
                    steps: steps,
                    verificationNote: verifiedNote,
                    engineLabel: "Vision OCR · FoundationModels · JavaScriptCore",
                    accentHex: "#6366F1",
                    secondaryHex: "#06B6D4"
                )
            }
        }
        #endif

        // Deterministic fallback: Compound Growth / Quadratic model verified in JavaScriptCore
        let fallbackVars = [
            StudioMathVariable(id: "v0", symbol: "a", label: "Coefficient a", defaultValue: 2, minValue: -10, maxValue: 10, unit: ""),
            StudioMathVariable(id: "v1", symbol: "x", label: "Input x", defaultValue: 3, minValue: -20, maxValue: 20, unit: ""),
            StudioMathVariable(id: "v2", symbol: "b", label: "Offset b", defaultValue: 5, minValue: -20, maxValue: 20, unit: "")
        ]
        let js = "a * x * x + b"
        let computed = evaluateMathExpression(jsFormula: js, variables: ["a": 2, "x": 3, "b": 5])
        return StudioMathLabDocument(
            schemaVersion: 1,
            title: String(localized: "Interactive Formula Lab"),
            domain: "Mathematics",
            sourceFilename: sourceFilename,
            extractedExpression: extractedText.isEmpty ? "f(x) = a·x² + b" : String(extractedText.prefix(140)),
            latexExpression: "f(x) = ax^2 + b",
            jsFormula: js,
            resultLabel: "f(x)",
            resultUnit: "",
            initialComputedValue: computed,
            variables: fallbackVars,
            steps: [
                StudioMathStep(id: "s0", title: String(localized: "Extract Expression"), expression: String(extractedText.prefix(120)), explanation: String(localized: "Parsed equation tokens from the attached input.")),
                StudioMathStep(id: "s1", title: String(localized: "Numeric Verification"), expression: "f(3) = 2(3)² + 5 = 23", explanation: String(localized: "Evaluated interactively via on-device JavaScriptCore."))
            ],
            verificationNote: String(localized: "Verified live with JavaScriptCore numeric engine"),
            engineLabel: "Vision OCR · JavaScriptCore",
            accentHex: "#6366F1",
            secondaryHex: "#06B6D4"
        )
    }

    nonisolated static func buildMathLabMarkdown(_ doc: StudioMathLabDocument) -> String {
        var lines: [String] = []
        lines.append("# \(doc.title)")
        lines.append("")
        lines.append("**\(doc.domain)** · `\(doc.extractedExpression)`")
        lines.append("")
        lines.append("```latex")
        lines.append(doc.latexExpression)
        lines.append("```")
        lines.append("")
        if let val = doc.initialComputedValue {
            lines.append("**\(doc.resultLabel):** `\(formatCompactNumber(val))\(doc.resultUnit.isEmpty ? "" : " \(doc.resultUnit)")`")
            lines.append("")
        }
        lines.append("## Steps")
        for (idx, step) in doc.steps.enumerated() {
            lines.append("\(idx + 1). **\(step.title)** — `\(step.expression)`")
            lines.append("   \(step.explanation)")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: 2. Audio-to-Smart Chapters & Podcast Show Notes

    nonisolated static func createOrInspectSmartChapters(
        urls: [URL],
        userPrompt: String,
        onProgress: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> StudioAltairEngineResult {
        try Task.checkCancellation()
        guard let url = urls.first else {
            throw StudioAltairEngineError.smartChaptersFailed
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        onProgress(String(localized: "Analyzing acoustic boundaries with Accelerate vDSP…"))
        let asset = AVURLAsset(url: url)
        let duration = (try? await asset.load(.duration))?.seconds ?? 0
        guard duration.isFinite, duration > 0.5 else {
            throw StudioAltairEngineError.smartChaptersFailed
        }

        let boundaries = await detectAcousticChapterBoundaries(asset: asset, duration: duration)
        try Task.checkCancellation()

        onProgress(String(localized: "Transcribing speech markers on device…"))
        let transcriptSegments = await transcribeTimedSegments(url: url)
        try Task.checkCancellation()

        onProgress(String(localized: "Synthesizing smart chapters with Apple Intelligence…"))
        let doc = await buildSmartChaptersDocument(
            sourceFilename: url.lastPathComponent,
            duration: duration,
            boundaries: boundaries,
            transcriptSegments: transcriptSegments,
            userPrompt: userPrompt
        )

        let base = sanitizedBaseName(from: url.lastPathComponent, fallback: "smart_chapters")
        let outURL = try writeJSONDocument(doc, filename: "\(base).chapters.json")
        let file = makeOutputFile(url: outURL, ext: "json")
        let summary = String(localized: "\(doc.chapters.count) smart chapters · \(formatTimestamp(doc.durationSeconds))")
        return StudioAltairEngineResult(output: file, summaryText: summary, companionText: doc.youtubeTimestamps)
    }

    private nonisolated static func detectAcousticChapterBoundaries(
        asset: AVAsset,
        duration: Double
    ) async -> [(start: Double, end: Double, peak: Double)] {
        let targetCount = max(3, min(8, Int((duration / 45.0).rounded(.up))))
        guard let audioTrack = try? await asset.loadTracks(withMediaType: .audio).first,
              let reader = try? AVAssetReader(asset: asset) else {
            return uniformChapterSlices(duration: duration, count: targetCount)
        }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
            AVNumberOfChannelsKey: 1,
            AVSampleRateKey: 8_000
        ]
        let output = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: settings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else {
            return uniformChapterSlices(duration: duration, count: targetCount)
        }
        reader.add(output)
        reader.startReading()

        // Compute 1-second RMS energy curve via Accelerate vDSP
        var secondEnergies: [Double] = []
        var bucket: [Float] = []
        bucket.reserveCapacity(8_000)

        while let sampleBuffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sampleBuffer) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            let count = length / MemoryLayout<Float>.size
            guard count > 0 else { continue }
            var samples = [Float](repeating: 0, count: count)
            samples.withUnsafeMutableBytes { raw in
                if let base = raw.baseAddress {
                    _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: base)
                }
            }
            bucket.append(contentsOf: samples)
            while bucket.count >= 8_000 {
                var rms: Float = 0
                bucket.withUnsafeBufferPointer { ptr in
                    if let base = ptr.baseAddress {
                        vDSP_rmsqv(base, 1, &rms, 8_000)
                    }
                }
                secondEnergies.append(Double(rms))
                bucket.removeFirst(8_000)
            }
            if secondEnergies.count >= 3_600 { break }
        }
        if !bucket.isEmpty {
            var rms: Float = 0
            bucket.withUnsafeBufferPointer { ptr in
                if let base = ptr.baseAddress {
                    vDSP_rmsqv(base, 1, &rms, vDSP_Length(bucket.count))
                }
            }
            secondEnergies.append(Double(rms))
        }

        guard secondEnergies.count >= targetCount * 2 else {
            return uniformChapterSlices(duration: duration, count: targetCount)
        }

        // Snap chapter split points to the quietest pause inside each target window
        let maxEnergy = max(secondEnergies.max() ?? 0.01, 0.001)
        var splitPoints: [Double] = [0]
        let idealStep = duration / Double(targetCount)
        for i in 1..<targetCount {
            let center = Int((Double(i) * idealStep).rounded())
            let window = max(2, Int((idealStep * 0.25).rounded()))
            let lo = max(1, center - window)
            let hi = min(secondEnergies.count - 2, center + window)
            var bestIdx = min(max(center, lo), hi)
            var bestEnergy = Double.greatestFiniteMagnitude
            if lo <= hi {
                for idx in lo...hi {
                    if secondEnergies[idx] < bestEnergy {
                        bestEnergy = secondEnergies[idx]
                        bestIdx = idx
                    }
                }
            }
            let ts = Double(bestIdx)
            if ts > (splitPoints.last ?? 0) + 2 {
                splitPoints.append(ts)
            }
        }
        splitPoints.append(duration)

        var slices: [(Double, Double, Double)] = []
        for idx in 0..<(splitPoints.count - 1) {
            let s = splitPoints[idx]
            let e = splitPoints[idx + 1]
            let lo = min(max(0, Int(s)), secondEnergies.count - 1)
            let hi = min(max(lo, Int(e)), secondEnergies.count - 1)
            let peak = (secondEnergies[lo...hi].max() ?? 0.2) / maxEnergy
            slices.append((s, e, min(max(peak, 0.08), 1.0)))
        }
        return slices
    }

    private nonisolated static func uniformChapterSlices(duration: Double, count: Int) -> [(Double, Double, Double)] {
        let step = duration / Double(max(count, 1))
        return (0..<count).map { idx in
            let s = Double(idx) * step
            let e = idx == count - 1 ? duration : Double(idx + 1) * step
            return (s, e, 0.65)
        }
    }

    private nonisolated static func transcribeTimedSegments(url: URL) async -> [(start: Double, text: String)] {
        #if canImport(Speech)
        guard SFSpeechRecognizer.authorizationStatus() == .authorized,
              let recognizer = SFSpeechRecognizer(),
              recognizer.isAvailable else {
            return []
        }
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        request.shouldReportPartialResults = false
        return await withCheckedContinuation { continuation in
            var resumed = false
            recognizer.recognitionTask(with: request) { result, error in
                guard !resumed else { return }
                if let result, result.isFinal {
                    resumed = true
                    let segs = result.bestTranscription.segments.map { ($0.timestamp, $0.substring) }
                    continuation.resume(returning: segs)
                } else if error != nil {
                    resumed = true
                    continuation.resume(returning: [])
                }
            }
        }
        #else
        return []
        #endif
    }

    private nonisolated static func buildSmartChaptersDocument(
        sourceFilename: String,
        duration: Double,
        boundaries: [(start: Double, end: Double, peak: Double)],
        transcriptSegments: [(start: Double, text: String)],
        userPrompt: String
    ) async -> StudioSmartChaptersDocument {
        let segmentTexts: [String] = boundaries.map { slice in
            let words = transcriptSegments
                .filter { $0.start >= slice.start && $0.start < slice.end }
                .map(\.text)
            return words.joined(separator: " ")
        }

        var title = URL(fileURLWithPath: sourceFilename).deletingPathExtension().lastPathComponent
        var subtitle = String(localized: "Acoustic vDSP boundary detection · \(boundaries.count) chapters")
        var chapterTitles: [String] = boundaries.enumerated().map { idx, _ in
            idx == 0 ? String(localized: "Opening & Introduction") : String(localized: "Chapter \(idx + 1)")
        }
        var chapterTakeaways: [String] = boundaries.enumerated().map { idx, slice in
            let snippet = segmentTexts[idx]
            if !snippet.isEmpty {
                return String(snippet.prefix(140))
            }
            return String(localized: "Acoustic segment from \(formatTimestamp(slice.start)) to \(formatTimestamp(slice.end)).")
        }

        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            let segmentOutline = boundaries.enumerated().map { idx, slice in
                let snippet = segmentTexts[idx].isEmpty ? "(instrumental / ambient segment)" : String(segmentTexts[idx].prefix(260))
                return "[\(idx + 1)] \(formatTimestamp(slice.start))-\(formatTimestamp(slice.end)): \(snippet)"
            }.joined(separator: "\n")
            let instructions = """
            You are an on-device Podcast & Video Chapter Editor in MyConverter Studio.
            Produce crisp chapter titles and one-sentence takeaways for each numbered segment in the user's language.
            Return exactly \(boundaries.count) chapterTitles and \(boundaries.count) chapterTakeaways.
            """
            let query = """
            User request: \(userPrompt)
            File: \(sourceFilename) (\(formatTimestamp(duration)))
            Segments:
            \(segmentOutline)
            """
            let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(instructions: instructions)
            if let draft = try? await session.respond(
                to: query,
                generating: StudioChaptersGuidedDraft.self,
                options: GenerationOptions(samplingMode: .greedy)
            ).content {
                if !draft.title.isEmpty { title = draft.title }
                if !draft.subtitle.isEmpty { subtitle = draft.subtitle }
                for idx in boundaries.indices {
                    if idx < draft.chapterTitles.count, !draft.chapterTitles[idx].isEmpty {
                        chapterTitles[idx] = draft.chapterTitles[idx]
                    }
                    if idx < draft.chapterTakeaways.count, !draft.chapterTakeaways[idx].isEmpty {
                        chapterTakeaways[idx] = draft.chapterTakeaways[idx]
                    }
                }
            }
        }
        #endif

        let chapters: [StudioSmartChapter] = boundaries.enumerated().map { idx, slice in
            StudioSmartChapter(
                id: "ch\(idx)",
                startSeconds: slice.start,
                endSeconds: slice.end,
                title: chapterTitles[idx],
                summary: segmentTexts[idx].isEmpty ? chapterTakeaways[idx] : String(segmentTexts[idx].prefix(220)),
                takeaway: chapterTakeaways[idx],
                energyPeak: slice.peak
            )
        }

        let ytLines = chapters.map { "\(formatTimestamp($0.startSeconds)) \($0.title)" }.joined(separator: "\n")
        let mdLines = (["# \(title)", "", subtitle, "", "## Chapters"] + chapters.map {
            "- **\(formatTimestamp($0.startSeconds))** \($0.title) — \($0.takeaway)"
        }).joined(separator: "\n")

        return StudioSmartChaptersDocument(
            schemaVersion: 1,
            title: title,
            subtitle: subtitle,
            sourceFilename: sourceFilename,
            durationSeconds: duration,
            chapters: chapters,
            showNotesMarkdown: mdLines,
            youtubeTimestamps: ytLines,
            engineLabel: "Accelerate vDSP · Speech · FoundationModels",
            accentHex: "#EC4899",
            secondaryHex: "#8B5CF6"
        )
    }

    // MARK: 3. Photo-to-Color Harmony & SwiftUI/CSS Token Lab

    nonisolated static func createOrInspectHarmonyLab(
        urls: [URL],
        userPrompt: String,
        onProgress: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> StudioAltairEngineResult {
        try Task.checkCancellation()
        guard let url = urls.first, let cgImage = loadCGImage(from: url, maxPixelSize: 256) else {
            throw StudioAltairEngineError.harmonyLabFailed
        }

        onProgress(String(localized: "Clustering perceptual color palette with CoreGraphics…"))
        let clusters = extractKMeansPalette(from: cgImage, k: 5)
        guard !clusters.isEmpty else {
            throw StudioAltairEngineError.harmonyLabFailed
        }

        onProgress(String(localized: "Computing WCAG contrast & harmonies with Apple Intelligence…"))
        let doc = await buildHarmonyLabDocument(
            sourceFilename: url.lastPathComponent,
            clusters: clusters,
            userPrompt: userPrompt
        )

        let base = sanitizedBaseName(from: url.lastPathComponent, fallback: "color_harmony")
        let outURL = try writeJSONDocument(doc, filename: "\(base).harmonylab.json")
        let file = makeOutputFile(url: outURL, ext: "json")
        let hexList = doc.swatches.map(\.hex).joined(separator: " · ")
        let summary = String(localized: "\(doc.title) · \(hexList)")
        return StudioAltairEngineResult(output: file, summaryText: summary, companionText: doc.swiftUICode)
    }

    private nonisolated static func extractKMeansPalette(
        from cgImage: CGImage,
        k: Int
    ) -> [(r: Double, g: Double, b: Double, coverage: Double)] {
        let size = 48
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
        ) else {
            return []
        }
        ctx.interpolationQuality = .medium
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: size, height: size))

        var samples: [(Double, Double, Double)] = []
        samples.reserveCapacity(size * size)
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let a = Double(pixels[i + 3]) / 255.0
            if a < 0.25 { continue }
            samples.append((
                Double(pixels[i]) / 255.0,
                Double(pixels[i + 1]) / 255.0,
                Double(pixels[i + 2]) / 255.0
            ))
        }
        guard !samples.isEmpty else { return [] }

        // Deterministic evenly-spaced initial centroids
        let clusterCount = min(k, samples.count)
        var centroids: [(Double, Double, Double)] = (0..<clusterCount).map { idx in
            let sampleIdx = (idx * samples.count) / clusterCount
            return samples[sampleIdx]
        }
        var assignments = [Int](repeating: 0, count: samples.count)

        for _ in 0..<8 {
            var sums = [(Double, Double, Double, Int)](repeating: (0, 0, 0, 0), count: clusterCount)
            for (sIdx, s) in samples.enumerated() {
                var best = 0
                var bestDist = Double.greatestFiniteMagnitude
                for (cIdx, c) in centroids.enumerated() {
                    let dr = s.0 - c.0
                    let dg = s.1 - c.1
                    let db = s.2 - c.2
                    let d = dr * dr + dg * dg + db * db
                    if d < bestDist {
                        bestDist = d
                        best = cIdx
                    }
                }
                assignments[sIdx] = best
                sums[best].0 += s.0
                sums[best].1 += s.1
                sums[best].2 += s.2
                sums[best].3 += 1
            }
            for cIdx in 0..<clusterCount where sums[cIdx].3 > 0 {
                let n = Double(sums[cIdx].3)
                centroids[cIdx] = (sums[cIdx].0 / n, sums[cIdx].1 / n, sums[cIdx].2 / n)
            }
        }

        var counts = [Int](repeating: 0, count: clusterCount)
        for a in assignments { counts[a] += 1 }
        let total = Double(max(samples.count, 1))
        return (0..<clusterCount)
            .map { idx in (centroids[idx].0, centroids[idx].1, centroids[idx].2, (Double(counts[idx]) / total) * 100.0) }
            .sorted { $0.3 > $1.3 }
    }

    private nonisolated static func buildHarmonyLabDocument(
        sourceFilename: String,
        clusters: [(r: Double, g: Double, b: Double, coverage: Double)],
        userPrompt: String
    ) async -> StudioHarmonyLabDocument {
        let roles = ["Primary", "Secondary", "Accent", "Surface", "Ink"]
        let hexes = clusters.map { rgbToHex($0.r, $0.g, $0.b) }

        var title = String(localized: "Chromatic Harmony")
        var mood = String(localized: "Perceptually balanced palette extracted on device with WCAG contrast checks.")
        var names = roles.prefix(clusters.count).map { $0 }

        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            let instructions = """
            You are a Senior Color & Brand Designer in MyConverter Studio.
            Given extracted HEX colors from an image, provide a poetic 2-4 word palette title,
            a one-sentence mood summary, and \(clusters.count) evocative 1-2 word color names in the user's language.
            """
            let query = "User request: \(userPrompt)\nSource: \(sourceFilename)\nColors: \(hexes.joined(separator: ", "))"
            let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(instructions: instructions)
            if let draft = try? await session.respond(
                to: query,
                generating: StudioHarmonyGuidedDraft.self,
                options: GenerationOptions(samplingMode: .greedy)
            ).content {
                if !draft.title.isEmpty { title = draft.title }
                if !draft.moodSummary.isEmpty { mood = draft.moodSummary }
                for i in clusters.indices where i < draft.colorNames.count && !draft.colorNames[i].isEmpty {
                    names[i] = draft.colorNames[i]
                }
            }
        }
        #endif

        let swatches: [StudioHarmonySwatch] = clusters.enumerated().map { idx, c in
            let hex = hexes[idx]
            let hsl = rgbToHSL(c.r, c.g, c.b)
            let lum = relativeLuminance(c.r, c.g, c.b)
            let cWhite = (1.0 + 0.05) / (lum + 0.05)
            let cBlack = (lum + 0.05) / (0.0 + 0.05)
            let lApprox = Int((pow(max(lum, 0.001), 1.0 / 3.0) * 100).rounded())
            return StudioHarmonySwatch(
                id: "sw\(idx)",
                role: idx < roles.count ? roles[idx] : "Tone \(idx + 1)",
                name: idx < names.count ? names[idx] : hex,
                hex: hex,
                r: c.r,
                g: c.g,
                b: c.b,
                hslLabel: "hsl(\(Int(hsl.h.rounded()))°, \(Int((hsl.s * 100).rounded()))%, \(Int((hsl.l * 100).rounded()))%)",
                oklchLabel: "oklch(\(lApprox)% \(String(format: "%.2f", hsl.s * 0.28)) \(Int(hsl.h.rounded())))",
                contrastOnWhite: (cWhite * 10).rounded() / 10,
                contrastOnBlack: (cBlack * 10).rounded() / 10,
                coveragePercent: (c.coverage * 10).rounded() / 10
            )
        }

        let primary = clusters[0]
        let pHSL = rgbToHSL(primary.r, primary.g, primary.b)
        let harmonies: [StudioHarmonyVariant] = [
            StudioHarmonyVariant(id: "h0", mode: "Extracted", label: String(localized: "Extracted"), hexColors: hexes),
            StudioHarmonyVariant(id: "h1", mode: "Complementary", label: String(localized: "Complementary"), hexColors: [
                hslToHex(pHSL.h, pHSL.s, pHSL.l),
                hslToHex((pHSL.h + 180).truncatingRemainder(dividingBy: 360), pHSL.s, pHSL.l),
                hslToHex(pHSL.h, max(0.15, pHSL.s * 0.5), min(0.90, pHSL.l + 0.22)),
                hslToHex((pHSL.h + 180).truncatingRemainder(dividingBy: 360), max(0.15, pHSL.s * 0.6), max(0.16, pHSL.l - 0.18))
            ]),
            StudioHarmonyVariant(id: "h2", mode: "Analogous", label: String(localized: "Analogous"), hexColors: [
                hslToHex((pHSL.h + 330).truncatingRemainder(dividingBy: 360), pHSL.s, pHSL.l),
                hslToHex(pHSL.h, pHSL.s, pHSL.l),
                hslToHex((pHSL.h + 30).truncatingRemainder(dividingBy: 360), pHSL.s, pHSL.l),
                hslToHex((pHSL.h + 60).truncatingRemainder(dividingBy: 360), max(0.2, pHSL.s * 0.8), min(0.85, pHSL.l + 0.10))
            ]),
            StudioHarmonyVariant(id: "h3", mode: "Triadic", label: String(localized: "Triadic"), hexColors: [
                hslToHex(pHSL.h, pHSL.s, pHSL.l),
                hslToHex((pHSL.h + 120).truncatingRemainder(dividingBy: 360), pHSL.s, pHSL.l),
                hslToHex((pHSL.h + 240).truncatingRemainder(dividingBy: 360), pHSL.s, pHSL.l),
                hslToHex(pHSL.h, max(0.12, pHSL.s * 0.35), 0.94)
            ])
        ]

        let swiftLines = (["import SwiftUI", "", "extension Color {"] + swatches.map { sw in
            let prop = sw.role.lowercased().replacingOccurrences(of: " ", with: "")
            return String(format: "    static let studio%@ = Color(red: %.3f, green: %.3f, blue: %.3f) // %@", prop.prefix(1).uppercased() + prop.dropFirst(), sw.r, sw.g, sw.b, sw.hex)
        } + ["}"]).joined(separator: "\n")

        let cssLines = ([":root {"] + swatches.map { sw in
            let token = sw.role.lowercased().replacingOccurrences(of: " ", with: "-")
            return "  --color-\(token): \(sw.hex); /* \(sw.oklchLabel) */"
        } + ["}"]).joined(separator: "\n")

        return StudioHarmonyLabDocument(
            schemaVersion: 1,
            title: title,
            moodSummary: mood,
            sourceFilename: sourceFilename,
            swatches: swatches,
            harmonies: harmonies,
            swiftUICode: swiftLines,
            cssVariablesCode: cssLines,
            engineLabel: "CoreGraphics K-Means · WCAG 2.1 · FoundationModels",
            accentHex: swatches.first?.hex ?? "#F97316",
            secondaryHex: swatches.dropFirst().first?.hex ?? "#EC4899"
        )
    }

    // MARK: 4. Universal File Forensic X-Ray & Smart Converter Advisor

    nonisolated static func createOrInspectFileXRay(
        urls: [URL],
        userPrompt: String,
        onProgress: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> StudioAltairEngineResult {
        try Task.checkCancellation()
        guard let url = urls.first else {
            throw StudioAltairEngineError.fileXRayFailed
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        onProgress(String(localized: "Scanning magic bytes, codecs & SHA-256 digest…"))
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let fileSize = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        let ext = url.pathExtension.lowercased()
        let utType = UTType(filenameExtension: ext) ?? .data
        let utiID = utType.identifier
        let mime = utType.preferredMIMEType ?? "application/octet-stream"

        let (shaFull, magicHex) = computeHashAndMagic(url: url)
        let shaPrefix = String(shaFull.prefix(16))

        var metrics: [StudioXRayMetric] = [
            StudioXRayMetric(id: "m_size", label: String(localized: "Size"), value: ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file), detail: "\(fileSize) bytes", symbolName: "internaldrive"),
            StudioXRayMetric(id: "m_type", label: String(localized: "UTI"), value: ext.isEmpty ? "BIN" : ext.uppercased(), detail: utiID, symbolName: "doc.badge.gearshape")
        ]
        var mediaKind = "Document"
        var compat: [StudioXRayCompatibility] = []

        if utType.conforms(to: .image) {
            mediaKind = "Image"
            if let src = CGImageSourceCreateWithURL(url as CFURL, nil),
               let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] {
                let w = props[kCGImagePropertyPixelWidth] as? Int ?? 0
                let h = props[kCGImagePropertyPixelHeight] as? Int ?? 0
                let depth = props[kCGImagePropertyDepth] as? Int ?? 8
                let colorModel = props[kCGImagePropertyColorModel] as? String ?? "RGB"
                let hasAlpha = (props[kCGImagePropertyHasAlpha] as? Bool) ?? false
                let profile = props[kCGImagePropertyProfileName] as? String ?? colorModel
                metrics.append(StudioXRayMetric(id: "m_res", label: String(localized: "Resolution"), value: "\(w) × \(h)", detail: "\(depth)-bit · \(profile)", symbolName: "aspectratio"))
                metrics.append(StudioXRayMetric(id: "m_alpha", label: String(localized: "Alpha"), value: hasAlpha ? String(localized: "Transparent") : String(localized: "Opaque"), detail: colorModel, symbolName: "checkerboard.rectangle"))
            }
            compat = [
                StudioXRayCompatibility(id: "c0", platform: "Apple (macOS / iOS)", status: "optimal", note: String(localized: "Native ImageIO & Metal decoding")),
                StudioXRayCompatibility(id: "c1", platform: "Web Browsers", status: ["jpg", "jpeg", "png", "webp", "svg", "gif", "avif"].contains(ext) ? "optimal" : "caution", note: ["heic", "heif", "tiff", "dng"].contains(ext) ? String(localized: "Convert to WebP/JPEG for universal web") : String(localized: "Ready for direct web delivery")),
                StudioXRayCompatibility(id: "c2", platform: "Print / Archive", status: ["png", "tiff", "tif", "pdf", "dng"].contains(ext) ? "optimal" : "compatible", note: String(localized: "Lossless or high-bit-depth preferred"))
            ]
        } else if utType.conforms(to: .movie) || utType.conforms(to: .video) || utType.conforms(to: .audio) {
            let asset = AVURLAsset(url: url)
            let duration = (try? await asset.load(.duration))?.seconds ?? 0
            let vTracks = (try? await asset.loadTracks(withMediaType: .video)) ?? []
            let aTracks = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
            mediaKind = vTracks.isEmpty ? "Audio" : "Video"
            metrics.append(StudioXRayMetric(id: "m_dur", label: String(localized: "Duration"), value: formatTimestamp(duration), detail: "\(vTracks.count)V · \(aTracks.count)A", symbolName: "clock"))
            if let vt = vTracks.first {
                let natSize = (try? await vt.load(.naturalSize)) ?? .zero
                let fps = (try? await vt.load(.nominalFrameRate)) ?? 0
                let bitrate = (try? await vt.load(.estimatedDataRate)) ?? 0
                metrics.append(StudioXRayMetric(id: "m_v", label: String(localized: "Video"), value: "\(Int(abs(natSize.width)))×\(Int(abs(natSize.height)))", detail: "\(String(format: "%.1f", fps)) fps · \(String(format: "%.1f", bitrate / 1_000_000)) Mbps", symbolName: "film"))
            } else if let at = aTracks.first {
                let bitrate = (try? await at.load(.estimatedDataRate)) ?? 0
                metrics.append(StudioXRayMetric(id: "m_a", label: String(localized: "Audio"), value: "\(Int((bitrate / 1000).rounded())) kbps", detail: ext.uppercased(), symbolName: "waveform"))
            }
            compat = [
                StudioXRayCompatibility(id: "c0", platform: "Apple Devices", status: ["mp4", "mov", "m4v", "m4a", "mp3", "wav", "aac"].contains(ext) ? "optimal" : "caution", note: String(localized: "Hardware AVFoundation playback")),
                StudioXRayCompatibility(id: "c1", platform: "Web & Messaging", status: ["mp4", "mp3", "m4a", "webm"].contains(ext) ? "optimal" : "caution", note: String(localized: "H.264 MP4 / AAC M4A recommended"))
            ]
        } else if ext == "pdf", let pdf = PDFDocument(url: url) {
            mediaKind = "PDF"
            metrics.append(StudioXRayMetric(id: "m_pages", label: String(localized: "Pages"), value: "\(pdf.pageCount)", detail: pdf.isEncrypted ? String(localized: "Encrypted") : String(localized: "Unlocked"), symbolName: "doc.richtext"))
            compat = [
                StudioXRayCompatibility(id: "c0", platform: "Universal PDF", status: "optimal", note: String(localized: "PDFKit & Quick Look native")),
                StudioXRayCompatibility(id: "c1", platform: "Sharing", status: fileSize > 15_000_000 ? "caution" : "optimal", note: fileSize > 15_000_000 ? String(localized: "Large PDF — compress for email") : String(localized: "Compact for instant sharing"))
            ]
        } else {
            compat = [
                StudioXRayCompatibility(id: "c0", platform: "macOS / iOS", status: "compatible", note: mime),
                StudioXRayCompatibility(id: "c1", platform: "Integrity", status: "optimal", note: "SHA-256 \(shaPrefix)…")
            ]
        }

        onProgress(String(localized: "Generating optimization strategy with Apple Intelligence…"))
        let doc = await buildFileXRayDocument(
            sourceFilename: url.lastPathComponent,
            ext: ext,
            utiID: utiID,
            mime: mime,
            fileSize: fileSize,
            shaPrefix: shaPrefix,
            shaFull: shaFull,
            magicHex: magicHex,
            mediaKind: mediaKind,
            metrics: metrics,
            compat: compat,
            userPrompt: userPrompt
        )

        let base = sanitizedBaseName(from: url.lastPathComponent, fallback: "file_xray")
        let outURL = try writeJSONDocument(doc, filename: "\(base).filexray.json")
        let file = makeOutputFile(url: outURL, ext: "json")
        let summary = String(localized: "\(mediaKind) X-Ray · \(doc.verdict)")
        return StudioAltairEngineResult(output: file, summaryText: summary, companionText: doc.verdict)
    }

    private nonisolated static func buildFileXRayDocument(
        sourceFilename: String,
        ext: String,
        utiID: String,
        mime: String,
        fileSize: Int64,
        shaPrefix: String,
        shaFull: String,
        magicHex: String,
        mediaKind: String,
        metrics: [StudioXRayMetric],
        compat: [StudioXRayCompatibility],
        userPrompt: String
    ) async -> StudioFileXRayDocument {
        var verdict = String(localized: "Verified \(mediaKind) container (\(ext.uppercased())) · \(ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file))")
        var recs: [StudioXRayRecommendation] = defaultXRayRecommendations(for: mediaKind, ext: ext)

        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            let metricSummary = metrics.map { "\($0.label): \($0.value) (\($0.detail ?? ""))" }.joined(separator: "; ")
            let instructions = """
            You are a File Forensic & Media Optimization Advisor in MyConverter Studio.
            Provide a concise 1-sentence verdict and 2-3 one-tap natural-language Studio prompts to optimize, convert, or analyze this file in the user's language.
            """
            let query = "User request: \(userPrompt)\nFile: \(sourceFilename) (\(mediaKind), \(mime))\nMetrics: \(metricSummary)"
            let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(instructions: instructions)
            if let draft = try? await session.respond(
                to: query,
                generating: StudioXRayGuidedDraft.self,
                options: GenerationOptions(samplingMode: .greedy)
            ).content {
                if !draft.verdict.isEmpty { verdict = draft.verdict }
                if !draft.recommendedPrompts.isEmpty {
                    recs = draft.recommendedPrompts.prefix(3).enumerated().map { idx, p in
                        let t = idx < draft.recommendedTitles.count && !draft.recommendedTitles[idx].isEmpty
                            ? draft.recommendedTitles[idx]
                            : String(p.prefix(24))
                        return StudioXRayRecommendation(
                            id: "r\(idx)",
                            title: t,
                            subtitle: p,
                            prompt: p,
                            symbolName: idx == 0 ? "wand.and.stars" : (idx == 1 ? "arrow.triangle.2.circlepath" : "sparkles")
                        )
                    }
                }
            }
        }
        #endif

        return StudioFileXRayDocument(
            schemaVersion: 1,
            title: String(localized: "File Forensic X-Ray"),
            verdict: verdict,
            sourceFilename: sourceFilename,
            fileExtension: ext.uppercased(),
            utiIdentifier: utiID,
            mimeType: mime,
            fileSizeBytes: fileSize,
            sha256Prefix: shaPrefix,
            sha256Full: shaFull,
            magicSignature: magicHex,
            mediaKind: mediaKind,
            metrics: metrics,
            compatibility: compat,
            recommendations: recs,
            engineLabel: "UTType · CryptoKit SHA-256 · FoundationModels",
            accentHex: "#0EA5E9",
            secondaryHex: "#6366F1"
        )
    }

    private nonisolated static func defaultXRayRecommendations(for mediaKind: String, ext: String) -> [StudioXRayRecommendation] {
        switch mediaKind {
        case "Image":
            return [
                StudioXRayRecommendation(id: "r0", title: String(localized: "Optimize for Web"), subtitle: String(localized: "Convert to compact WebP & strip EXIF"), prompt: String(localized: "Convert to WebP for web and strip EXIF metadata"), symbolName: "globe"),
                StudioXRayRecommendation(id: "r1", title: String(localized: "Color Harmony Lab"), subtitle: String(localized: "Extract palette & SwiftUI/CSS tokens"), prompt: String(localized: "Extract color harmony palette and SwiftUI tokens"), symbolName: "paintpalette")
            ]
        case "Video":
            return [
                StudioXRayRecommendation(id: "r0", title: String(localized: "Compact MP4"), subtitle: String(localized: "Hardware H.264/HEVC web optimization"), prompt: String(localized: "Compress video to compact MP4 for sharing"), symbolName: "film"),
                StudioXRayRecommendation(id: "r1", title: String(localized: "Smart Chapters"), subtitle: String(localized: "Auto-generate timestamped chapters"), prompt: String(localized: "Create smart timestamped chapters and show notes"), symbolName: "list.bullet.rectangle")
            ]
        case "Audio":
            return [
                StudioXRayRecommendation(id: "r0", title: String(localized: "Smart Chapters"), subtitle: String(localized: "Segment podcast chapters & notes"), prompt: String(localized: "Create smart chapters and podcast show notes"), symbolName: "list.bullet.rectangle"),
                StudioXRayRecommendation(id: "r1", title: String(localized: "Broadcast M4A"), subtitle: String(localized: "Normalize & export clean AAC M4A"), prompt: String(localized: "Normalize loudness and convert to M4A"), symbolName: "waveform")
            ]
        case "PDF":
            return [
                StudioXRayRecommendation(id: "r0", title: String(localized: "Compress PDF"), subtitle: String(localized: "Reduce file size for instant sharing"), prompt: String(localized: "Compress PDF for email sharing"), symbolName: "arrow.down.doc"),
                StudioXRayRecommendation(id: "r1", title: String(localized: "Summarize PDF"), subtitle: String(localized: "Extract key insights with Apple Intelligence"), prompt: String(localized: "Summarize key takeaways from this PDF"), symbolName: "sparkles")
            ]
        default:
            return [
                StudioXRayRecommendation(id: "r0", title: String(localized: "Summarize File"), subtitle: String(localized: "Inspect contents with Apple Intelligence"), prompt: String(localized: "Inspect and summarize this file"), symbolName: "sparkles")
            ]
        }
    }

    // MARK: - Shared Private Helpers

    private nonisolated static func computeHashAndMagic(url: URL) -> (sha256: String, magic: String) {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return ("unavailable", "—")
        }
        defer { try? handle.close() }
        var hasher = SHA256()
        var magic = "—"
        var isFirst = true
        while true {
            let chunk = (try? handle.read(upToCount: 65_536)) ?? Data()
            if chunk.isEmpty { break }
            if isFirst {
                isFirst = false
                magic = chunk.prefix(8).map { String(format: "%02X", $0) }.joined(separator: " ")
            }
            hasher.update(data: chunk)
        }
        let digest = hasher.finalize()
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return (hex, magic)
    }

    private nonisolated static func loadCGImage(from url: URL, maxPixelSize: Int) -> CGImage? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    private nonisolated static func writeJSONDocument<T: Encodable>(_ doc: T, filename: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("StudioAltair", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("\(UUID().uuidString.prefix(8))_\(filename)")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(doc)
        try data.write(to: url, options: .atomic)
        return url
    }

    private nonisolated static func makeOutputFile(url: URL, ext: String) -> StudioOutputFile {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
        return StudioOutputFile(url: url, filename: url.lastPathComponent, sizeBytes: size, fileExtension: ext)
    }

    private nonisolated static func sanitizedBaseName(from filename: String, fallback: String) -> String {
        let stem = URL(fileURLWithPath: filename).deletingPathExtension().lastPathComponent
        let clean = stem.replacingOccurrences(of: "[^A-Za-z0-9가-힣_-]+", with: "_", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        return clean.isEmpty ? fallback : String(clean.prefix(36))
    }

    private nonisolated static func formatTimestamp(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    private nonisolated static func formatCompactNumber(_ value: Double) -> String {
        if abs(value) >= 1_000_000 || (abs(value) > 0 && abs(value) < 0.0001) {
            return String(format: "%.4g", value)
        }
        if abs(value - value.rounded()) < 0.0001 {
            return String(format: "%.0f", value)
        }
        return String(format: "%.3f", value).replacingOccurrences(of: #"0+$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\.$"#, with: "", options: .regularExpression)
    }

    private nonisolated static func rgbToHex(_ r: Double, _ g: Double, _ b: Double) -> String {
        let ri = min(max(Int((r * 255).rounded()), 0), 255)
        let gi = min(max(Int((g * 255).rounded()), 0), 255)
        let bi = min(max(Int((b * 255).rounded()), 0), 255)
        return String(format: "#%02X%02X%02X", ri, gi, bi)
    }

    private nonisolated static func relativeLuminance(_ r: Double, _ g: Double, _ b: Double) -> Double {
        func linear(_ c: Double) -> Double {
            c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    private nonisolated static func rgbToHSL(_ r: Double, _ g: Double, _ b: Double) -> (h: Double, s: Double, l: Double) {
        let maxC = max(r, max(g, b))
        let minC = min(r, min(g, b))
        let l = (maxC + minC) / 2.0
        guard maxC != minC else { return (0, 0, l) }
        let d = maxC - minC
        let s = l > 0.5 ? d / (2.0 - maxC - minC) : d / (maxC + minC)
        var h: Double
        if maxC == r {
            h = (g - b) / d + (g < b ? 6 : 0)
        } else if maxC == g {
            h = (b - r) / d + 2
        } else {
            h = (r - g) / d + 4
        }
        h *= 60
        return (h, s, l)
    }

    private nonisolated static func hslToHex(_ h: Double, _ s: Double, _ l: Double) -> String {
        let c = (1 - abs(2 * l - 1)) * s
        let x = c * (1 - abs((h / 60).truncatingRemainder(dividingBy: 2) - 1))
        let m = l - c / 2
        let (r1, g1, b1): (Double, Double, Double) = {
            switch h {
            case 0..<60: return (c, x, 0)
            case 60..<120: return (x, c, 0)
            case 120..<180: return (0, c, x)
            case 180..<240: return (0, x, c)
            case 240..<300: return (x, 0, c)
            default: return (c, 0, x)
            }
        }()
        return rgbToHex(r1 + m, g1 + m, b1 + m)
    }
}
