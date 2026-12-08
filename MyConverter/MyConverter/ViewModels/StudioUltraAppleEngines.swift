import Accelerate
import AppIntents
import AVFoundation
import Compression
import CoreGraphics
import CoreImage
import CoreMedia
import CoreText
import CoreVideo
import Foundation
import ImageIO
import NaturalLanguage
import PDFKit
import UniformTypeIdentifiers
import Vision
#if canImport(FoundationModels)
import FoundationModels
#endif
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

// MARK: - Ultra Apple Framework Studio Engines (Vision SVG Vectorizer, EPUB 3.3 eBook Publisher, 3D Film Color LUT Studio, Accelerate FFT Beat Visualizer, Interactive Kanban Board, Deep Probers)

nonisolated enum StudioUltraEngineError: LocalizedError {
    case unsupportedInput
    case svgVectorizationFailed
    case epubPublishFailed
    case lutExtractionFailed
    case invalidLUTFile
    case visualizerFailed
    case emptyContent

    var errorDescription: String? {
        switch self {
        case .unsupportedInput:
            String(localized: "Attach a supported file to run this Studio workflow.")
        case .svgVectorizationFailed:
            String(localized: "Could not vectorize the attached image into SVG paths.")
        case .epubPublishFailed:
            String(localized: "Could not package the Apple Books eBook (.epub) archive.")
        case .lutExtractionFailed:
            String(localized: "Could not analyze color zones to synthesize a 3D LUT.")
        case .invalidLUTFile:
            String(localized: "Could not read a valid 3D .cube LUT file.")
        case .visualizerFailed:
            String(localized: "Could not render the beat-synced audio visualizer video.")
        case .emptyContent:
            String(localized: "No readable text or visual content was found in the attached file.")
        }
    }
}

#if canImport(FoundationModels)
@Generable(description: "Semantic SVG title and accessible description for a vectorized graphic.")
fileprivate struct GenerableSVGMetadata {
    @Guide(description: "Short clean artwork title (2-5 words).")
    var title: String

    @Guide(description: "Concise accessible alt-description of the vector graphic (6-14 words).")
    var description: String
}

@Generable(description: "A single well-structured chapter inside a reflowable Apple Books eBook.")
fileprivate struct GenerableEBookChapter {
    @Guide(description: "Crisp editorial chapter title.")
    var title: String

    @Guide(description: "Short 1-sentence chapter deck or lead-in quote.")
    var leadIn: String

    @Guide(description: "2 to 4 clean, engaging narrative paragraphs summarizing or adapting this section cleanly for mobile reading.")
    var paragraphs: [String]

    @Guide(description: "1 concise key takeaway box sentence for the end of the chapter.")
    var takeaway: String
}

@Generable(description: "Structured Apple Books EPUB 3.3 editorial edition synthesized from a source document.")
fileprivate struct GenerableEBookEdition {
    @Guide(description: "Compelling book title (3-8 words).")
    var bookTitle: String

    @Guide(description: "Refined editorial subtitle (4-10 words).")
    var subtitle: String

    @Guide(description: "Short author or studio attribution label.")
    var author: String

    @Guide(description: "3 to 5 logically ordered chapters covering the document's core ideas.")
    var chapters: [GenerableEBookChapter]
}

@Generable(description: "Colorist look metadata for an extracted 3D cinematic film LUT.")
fileprivate struct GenerableFilmLUTProfile {
    @Guide(description: "Evocative cinema film-stock look name (2-4 words, e.g. 'Amber Dusk 400', 'Nordic Cobalt Cine').")
    var lookName: String

    @Guide(description: "Concise 1-sentence cinematographic description of the shadow, midtone, and highlight color mood.")
    var moodDescription: String

    @Guide(description: "3 short practical colorist tips for applying this LUT to footage or stills.")
    var usageTips: [String]
}

@Generable(description: "Kinetic title and mood palette for a beat-synced music visualizer video.")
fileprivate struct GenerableBeatVisualizerStyle {
    @Guide(description: "Short expressive track or mood headline (2-5 words).")
    var headline: String

    @Guide(description: "2-3 word atmospheric mood subtitle (e.g. 'MIDNIGHT PULSE', 'SOLAR DRIFT').")
    var moodBadge: String

    @Guide(description: "Visual palette preset matching the mood.", .anyOf(["aurora", "ember", "cyber", "emerald", "sunset"]))
    var palettePreset: String
}

@Generable(description: "A single actionable card for an interactive Kanban sprint board.")
fileprivate struct GenerableKanbanCard {
    @Guide(description: "Column category.", .anyOf(["todo", "inProgress", "decisions", "risks"]))
    var column: String

    @Guide(description: "Crisp actionable task or decision headline (4-10 words).")
    var title: String

    @Guide(description: "Brief 1-sentence context or acceptance detail.")
    var detail: String

    @Guide(description: "Priority level.", .anyOf(["high", "medium", "low"]))
    var priority: String

    @Guide(description: "Short owner role or category tag (1-2 words, e.g. 'Design', 'Ops', 'Team').")
    var tag: String
}

@Generable(description: "Interactive Kanban action & decision board distilled from documents, notes, or transcripts.")
fileprivate struct GenerableKanbanBoard {
    @Guide(description: "Clear project or meeting board title.")
    var boardTitle: String

    @Guide(description: "1-sentence executive mission or sprint objective.")
    var summary: String

    @Guide(description: "7 to 12 actionable cards distributed across todo, inProgress, decisions, and risks.")
    var cards: [GenerableKanbanCard]
}
#endif

// MARK: - Shared 3D .cube LUT Parser & Metal CIColorCube Builder (Used by Both Engine & Chameleon Result Stage)

nonisolated struct StudioParsedCubeLUT: Sendable {
    let title: String
    let dimension: Int
    let rgbaCubeData: Data // Float32 RGBA (dimension^3 * 4 floats) ready for CIColorCubeWithColorSpace
    let shadowRGB: (r: Double, g: Double, b: Double)
    let midtoneRGB: (r: Double, g: Double, b: Double)
    let highlightRGB: (r: Double, g: Double, b: Double)
    let diagonalR: [Double]
    let diagonalG: [Double]
    let diagonalB: [Double]
    let tripletCount: Int

    static func parse(url: URL) -> StudioParsedCubeLUT? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii) else {
            return nil
        }
        return parse(text: text, fallbackTitle: url.deletingPathExtension().lastPathComponent)
    }

    static func parse(text: String, fallbackTitle: String = "3D LUT") -> StudioParsedCubeLUT? {
        var title = fallbackTitle
        var dim = 0
        var triplets: [(Float, Float, Float)] = []
        triplets.reserveCapacity(5000)

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line.uppercased().hasPrefix("TITLE") {
                let cleaned = line.dropFirst(5).trimmingCharacters(in: CharacterSet(charactersIn: " \"'\t"))
                if !cleaned.isEmpty { title = cleaned }
                continue
            }
            if line.uppercased().hasPrefix("LUT_3D_SIZE") {
                let parts = line.split(whereSeparator: \.isWhitespace)
                if parts.count >= 2, let parsed = Int(parts[1]), parsed >= 2, parsed <= 65 {
                    dim = parsed
                }
                continue
            }
            if line.uppercased().hasPrefix("DOMAIN_") || line.uppercased().hasPrefix("LUT_1D_SIZE") {
                continue
            }
            let parts = line.split(whereSeparator: \.isWhitespace)
            if parts.count >= 3,
               let r = Float(parts[0]),
               let g = Float(parts[1]),
               let b = Float(parts[2]) {
                triplets.append((min(max(r, 0), 1), min(max(g, 0), 1), min(max(b, 0), 1)))
            }
        }

        if dim == 0 {
            let cubeRoot = Int(round(pow(Double(triplets.count), 1.0 / 3.0)))
            if cubeRoot >= 2 && cubeRoot * cubeRoot * cubeRoot == triplets.count {
                dim = cubeRoot
            }
        }
        let expected = dim * dim * dim
        guard dim >= 2, dim <= 65, triplets.count >= expected else { return nil }

        // Build Float32 RGBA buffer for CIColorCubeWithColorSpace (R varies fastest, then G, then B — matches .cube spec!)
        var rgba = [Float]()
        rgba.reserveCapacity(expected * 4)
        for i in 0..<expected {
            let t = triplets[i]
            rgba.append(t.0)
            rgba.append(t.1)
            rgba.append(t.2)
            rgba.append(1.0)
        }
        let cubeData = rgba.withUnsafeBufferPointer { Data(buffer: $0) }

        func sample(rIdx: Int, gIdx: Int, bIdx: Int) -> (Double, Double, Double) {
            let rr = min(max(rIdx, 0), dim - 1)
            let gg = min(max(gIdx, 0), dim - 1)
            let bb = min(max(bIdx, 0), dim - 1)
            let idx = (bb * dim * dim) + (gg * dim) + rr
            let t = triplets[idx]
            return (Double(t.0), Double(t.1), Double(t.2))
        }

        // Neutral diagonal RGB transfer curve
        var diagR: [Double] = []
        var diagG: [Double] = []
        var diagB: [Double] = []
        for i in 0..<dim {
            let s = sample(rIdx: i, gIdx: i, bIdx: i)
            diagR.append(s.0)
            diagG.append(s.1)
            diagB.append(s.2)
        }

        let shIdx = max(1, dim / 5)
        let midIdx = dim / 2
        let hiIdx = min(dim - 2, (dim * 4) / 5)
        let sh = sample(rIdx: shIdx, gIdx: shIdx, bIdx: shIdx)
        let mid = sample(rIdx: midIdx, gIdx: midIdx, bIdx: midIdx)
        let hi = sample(rIdx: hiIdx, gIdx: hiIdx, bIdx: hiIdx)

        return StudioParsedCubeLUT(
            title: title,
            dimension: dim,
            rgbaCubeData: cubeData,
            shadowRGB: sh,
            midtoneRGB: mid,
            highlightRGB: hi,
            diagonalR: diagR,
            diagonalG: diagG,
            diagonalB: diagB,
            tripletCount: expected
        )
    }

    func apply(to inputImage: CIImage, intensity: Double = 1.0) -> CIImage {
        let clampedIntensity = min(max(intensity, 0), 1)
        guard clampedIntensity > 0.005 else { return inputImage }
        guard let filter = CIFilter(name: "CIColorCubeWithColorSpace") else { return inputImage }
        filter.setValue(inputImage, forKey: kCIInputImageKey)
        filter.setValue(dimension, forKey: "inputCubeDimension")
        filter.setValue(rgbaCubeData, forKey: "inputCubeData")
        filter.setValue(CGColorSpaceCreateDeviceRGB(), forKey: "inputColorSpace")
        guard let graded = filter.outputImage else { return inputImage }
        if clampedIntensity >= 0.995 {
            return graded
        }
        guard let dissolve = CIFilter(name: "CIDissolveTransition") else { return graded }
        dissolve.setValue(inputImage, forKey: kCIInputImageKey)
        dissolve.setValue(graded, forKey: kCIInputTargetImageKey)
        dissolve.setValue(clampedIntensity, forKey: kCIInputTimeKey)
        return dissolve.outputImage ?? graded
    }
}

// MARK: - Shared EPUB 3.3 Lightweight Reader (Used by Chameleon Apple Books Result Stage)

nonisolated struct StudioParsedEPUBChapter: Identifiable, Sendable {
    let id: Int
    let title: String
    let excerpt: String
    let wordCount: Int
}

nonisolated struct StudioParsedEPUBPreview: Sendable {
    let title: String
    let author: String?
    let language: String?
    let coverImageData: Data?
    let chapters: [StudioParsedEPUBChapter]
    let totalWordCount: Int

    var estimatedReadingMinutes: Int {
        max(1, Int((Double(totalWordCount) / 210.0).rounded()))
    }

    static func parse(url: URL) -> StudioParsedEPUBPreview? {
        guard let zipData = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        let entries = StudioZIPCentralDirectoryParser.parseEntries(from: zipData, maxEntries: 120)
        guard !entries.isEmpty else { return nil }

        func extractEntry(_ entry: StudioZIPCentralDirectoryParser.Entry) -> Data? {
            let start = entry.dataOffset
            let end = start + entry.compressedSize
            guard start >= 0, end <= zipData.count, entry.compressedSize >= 0 else { return nil }
            let slice = zipData[start..<end]
            if entry.method == 0 {
                return Data(slice)
            }
            if entry.method == 8 {
                let targetCap = max(entry.uncompressedSize + 1024, entry.compressedSize * 5, 4096)
                let capped = min(targetCap, 8 * 1024 * 1024)
                var dst = Data(count: capped)
                let decodedSize = dst.withUnsafeMutableBytes { dstPtr -> Int in
                    slice.withUnsafeBytes { srcPtr -> Int in
                        guard let dstBase = dstPtr.baseAddress?.assumingMemoryBound(to: UInt8.self),
                              let srcBase = srcPtr.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
                            return 0
                        }
                        return compression_decode_buffer(
                            dstBase,
                            capped,
                            srcBase,
                            slice.count,
                            nil,
                            COMPRESSION_ZLIB
                        )
                    }
                }
                guard decodedSize > 0 else { return nil }
                dst.count = decodedSize
                return dst
            }
            return nil
        }

        func firstTagText(_ tag: String, in xml: String) -> String? {
            let pattern = "<(?:[a-zA-Z0-9_-]+:)?\(tag)[^>]*>([\\s\\S]*?)</(?:[a-zA-Z0-9_-]+:)?\(tag)>"
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let match = regex.firstMatch(in: xml, range: NSRange(location: 0, length: (xml as NSString).length)),
                  match.numberOfRanges >= 2 else { return nil }
            let raw = (xml as NSString).substring(with: match.range(at: 1))
            let stripped = stripHTML(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            return stripped.isEmpty ? nil : stripped
        }

        func stripHTML(_ html: String) -> String {
            var s = html
                .replacingOccurrences(of: #"<style[\s\S]*?</style>"#, with: " ", options: .regularExpression)
                .replacingOccurrences(of: #"<script[\s\S]*?</script>"#, with: " ", options: .regularExpression)
                .replacingOccurrences(of: #"</(p|div|h1|h2|h3|h4|li|blockquote|br)\s*>"#, with: "\n", options: .regularExpression)
                .replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
            let entities: [(String, String)] = [
                ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"),
                ("&quot;", "\""), ("&#39;", "'"), ("&nbsp;", " ")
            ]
            for (k, v) in entities { s = s.replacingOccurrences(of: k, with: v) }
            let lines = s.components(separatedBy: .newlines)
                .map { $0.replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            return lines.joined(separator: "\n\n")
        }

        var title = url.deletingPathExtension().lastPathComponent
        var author: String? = nil
        var language: String? = nil
        var coverData: Data? = nil

        // 1. Parse OPF metadata
        if let opfEntry = entries.first(where: { $0.name.lowercased().hasSuffix(".opf") }),
           let opfData = extractEntry(opfEntry),
           let opfText = String(data: opfData, encoding: .utf8) {
            if let t = firstTagText("title", in: opfText) { title = t }
            if let a = firstTagText("creator", in: opfText) { author = a }
            if let l = firstTagText("language", in: opfText) { language = l }
        }

        // 2. Find cover image
        if let coverEntry = entries.first(where: {
            let n = $0.name.lowercased()
            return (n.contains("cover") && (n.hasSuffix(".jpg") || n.hasSuffix(".jpeg") || n.hasSuffix(".png")))
        }) ?? entries.first(where: {
            let n = $0.name.lowercased()
            return n.hasSuffix(".jpg") || n.hasSuffix(".jpeg") || n.hasSuffix(".png")
        }) {
            coverData = extractEntry(coverEntry)
        }

        // 3. Extract chapter XHTML entries
        let chapterEntries = entries
            .filter { entry in
                let lower = entry.name.lowercased()
                let isHTML = lower.hasSuffix(".xhtml") || lower.hasSuffix(".html") || lower.hasSuffix(".htm")
                let isNavOrCover = lower.contains("nav.") || lower.contains("toc.") || lower.contains("cover.")
                return isHTML && !isNavOrCover
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

        var chapters: [StudioParsedEPUBChapter] = []
        var totalWords = 0
        for (idx, entry) in chapterEntries.prefix(16).enumerated() {
            guard let data = extractEntry(entry),
                  let html = String(data: data, encoding: .utf8) else { continue }
            let chTitle = firstTagText("h1", in: html)
                ?? firstTagText("h2", in: html)
                ?? firstTagText("title", in: html)
                ?? String(localized: "Chapter \(idx + 1)")
            let bodyMatch: String = {
                if let r = html.range(of: "<body", options: .caseInsensitive) {
                    return String(html[r.lowerBound...])
                }
                return html
            }()
            let plain = stripHTML(bodyMatch)
            let words = plain.split { $0.isWhitespace || $0.isNewline }.count
            totalWords += words
            let trimmedExcerpt = plain.count > 1600 ? String(plain.prefix(1600)) + "…" : plain
            chapters.append(
                StudioParsedEPUBChapter(
                    id: idx,
                    title: chTitle,
                    excerpt: trimmedExcerpt,
                    wordCount: words
                )
            )
        }

        return StudioParsedEPUBPreview(
            title: title,
            author: author,
            language: language,
            coverImageData: coverData,
            chapters: chapters,
            totalWordCount: totalWords
        )
    }
}

// MARK: - Studio Ultra Apple Engines

nonisolated enum StudioUltraAppleEngines {

    // MARK: - Pre-Typing Deep Signal Prober A: Image Graphic / Monochrome / Camera Telemetry Profile

    struct ImageVisualProfile: Sendable {
        var hasHighContrastFlatGraphic: Bool = false
        var isGrayscaleOrMonochromePhoto: Bool = false
        var hasCameraEXIFTelemetry: Bool = false
    }

    static func probeImageVisualProfile(cgImage: CGImage, props: [CFString: Any]?) -> ImageVisualProfile {
        var profile = ImageVisualProfile()
        if let exif = props?[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            let hasExposure = exif[kCGImagePropertyExifExposureTime] != nil || exif[kCGImagePropertyExifFNumber] != nil
            let hasFocal = exif[kCGImagePropertyExifFocalLength] != nil || exif[kCGImagePropertyExifISOSpeedRatings] != nil
            if hasExposure && hasFocal {
                profile.hasCameraEXIFTelemetry = true
            }
        }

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
            return profile
        }
        ctx.interpolationQuality = .low
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))

        var colorBuckets = Set<Int>()
        var opaqueCount = 0
        var lowChromaCount = 0
        var extremeLumCount = 0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let a = pixels[i + 3]
            guard a >= 180 else { continue }
            opaqueCount += 1
            let r = Int(pixels[i])
            let g = Int(pixels[i + 1])
            let b = Int(pixels[i + 2])
            let maxC = max(r, max(g, b))
            let minC = min(r, min(g, b))
            if (maxC - minC) <= 16 {
                lowChromaCount += 1
            }
            let lum = (299 * r + 587 * g + 114 * b) / 1000
            if lum <= 45 || lum >= 215 {
                extremeLumCount += 1
            }
            // Coarse 4-bit-per-channel color bucket
            let bucket = ((r >> 5) << 6) | ((g >> 5) << 3) | (b >> 5)
            colorBuckets.insert(bucket)
        }

        if opaqueCount >= 64 {
            let monoRatio = Double(lowChromaCount) / Double(opaqueCount)
            let extremeRatio = Double(extremeLumCount) / Double(opaqueCount)
            if monoRatio >= 0.90 {
                profile.isGrayscaleOrMonochromePhoto = true
            }
            // Flat vector-like graphic / logo / icon / sketch: limited distinct palette clusters or stark contrast
            if colorBuckets.count <= 14 || (colorBuckets.count <= 22 && extremeRatio >= 0.68) {
                profile.hasHighContrastFlatGraphic = true
            }
        }
        return profile
    }

    // MARK: - Pre-Typing Deep Signal Prober B: Accelerate vDSP Rhythmic BPM Estimator

    struct AudioBeatProfile: Sendable {
        var estimatedBPM: Int = 0
        var beatConfidence: Double = 0
    }

    static func probeAudioBeatProfile(url: URL) async -> AudioBeatProfile {
        let samples: (data: [Float], sampleRate: Double)? = await SecurityScopedResourceAccess.withAccess(to: url) {
            let asset = AVURLAsset(url: url)
            guard let track = try? await asset.loadTracks(withMediaType: .audio).first else { return nil }
            guard let reader = try? AVAssetReader(asset: asset) else { return nil }
            let sr = 11_025.0
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: sr,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else { return nil }
            reader.add(output)
            // Probe middle 14 seconds for clean beat detection
            let dur = (try? await asset.load(.duration)).map(CMTimeGetSeconds) ?? 0
            let startSec = dur > 22 ? min(dur * 0.25, 12.0) : 0
            reader.timeRange = CMTimeRange(
                start: CMTime(seconds: startSec, preferredTimescale: 600),
                duration: CMTime(seconds: 14.0, preferredTimescale: 600)
            )
            guard reader.startReading() else { return nil }
            var pcm: [Float] = []
            pcm.reserveCapacity(Int(sr * 14.5))
            while let sb = output.copyNextSampleBuffer(), pcm.count < Int(sr * 14.0) {
                if let block = CMSampleBufferGetDataBuffer(sb) {
                    let len = CMBlockBufferGetDataLength(block)
                    let count = len / MemoryLayout<Float>.size
                    var chunk = [Float](repeating: 0, count: count)
                    chunk.withUnsafeMutableBytes { ptr in
                        if let base = ptr.baseAddress {
                            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: len, destination: base)
                        }
                    }
                    pcm.append(contentsOf: chunk)
                }
            }
            reader.cancelReading()
            return pcm.count >= Int(sr * 4.0) ? (pcm, sr) : nil
        }

        guard let (pcm, sr) = samples else { return AudioBeatProfile() }

        // Compute ~86 Hz energy envelope (hop = 128 samples) via vDSP
        let hop = 128
        let frameCount = pcm.count / hop
        guard frameCount >= 256 else { return AudioBeatProfile() }

        var energies = [Float](repeating: 0, count: frameCount)
        pcm.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            for f in 0..<frameCount {
                var rms: Float = 0
                vDSP_rmsqv(base.advanced(by: f * hop), 1, &rms, vDSP_Length(hop))
                energies[f] = rms
            }
        }

        // Half-wave rectified onset strength function
        var onset = [Float](repeating: 0, count: frameCount)
        for i in 1..<frameCount {
            onset[i] = max(0, energies[i] - energies[i - 1])
        }
        var meanOnset: Float = 0
        vDSP_meanv(onset, 1, &meanOnset, vDSP_Length(frameCount))
        guard meanOnset > 0.002 else { return AudioBeatProfile() }

        var centered = [Float](repeating: 0, count: frameCount)
        var negMean = -meanOnset
        vDSP_vsadd(onset, 1, &negMean, &centered, 1, vDSP_Length(frameCount))

        var zeroLag: Float = 0
        vDSP_dotpr(centered, 1, centered, 1, &zeroLag, vDSP_Length(frameCount))
        guard zeroLag > 1e-6 else { return AudioBeatProfile() }

        // Autocorrelation over BPM range 68...176
        let envRate = sr / Double(hop)
        let minLag = max(1, Int((envRate * 60.0 / 176.0).rounded()))
        let maxLag = min(frameCount / 2, Int((envRate * 60.0 / 68.0).rounded()))
        guard minLag < maxLag else { return AudioBeatProfile() }

        var bestLag = 0
        var bestCorr: Float = 0
        centered.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            for lag in minLag...maxLag {
                let n = frameCount - lag
                var corr: Float = 0
                vDSP_dotpr(base, 1, base.advanced(by: lag), 1, &corr, vDSP_Length(n))
                let normalized = corr / (zeroLag * Float(n) / Float(frameCount))
                if normalized > bestCorr {
                    bestCorr = normalized
                    bestLag = lag
                }
            }
        }

        guard bestLag > 0, bestCorr >= 0.14 else { return AudioBeatProfile() }
        let bpm = Int((envRate * 60.0 / Double(bestLag)).rounded())
        return AudioBeatProfile(estimatedBPM: min(max(bpm, 60), 185), beatConfidence: Double(bestCorr))
    }

    // MARK: - Pre-Typing Deep Signal Prober C: Video Static Screen/Slide vs Dynamic Footage Probe

    static func probeIsStaticScreenOrSlideVideo(url: URL) async -> Bool {
        await SecurityScopedResourceAccess.withAccess(to: url) {
            let asset = AVURLAsset(url: url)
            guard let dur = try? await asset.load(.duration) else { return false }
            let sec = CMTimeGetSeconds(dur)
            guard sec.isFinite && sec >= 4.0 else { return false }

            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 48, height: 48)
            guard let f1 = try? await gen.image(at: CMTime(seconds: sec * 0.25, preferredTimescale: 600)).image,
                  let f2 = try? await gen.image(at: CMTime(seconds: sec * 0.65, preferredTimescale: 600)).image else {
                return false
            }
            let side = 32
            func sampleGray(_ img: CGImage) -> [Float]? {
                var px = [UInt8](repeating: 0, count: side * side * 4)
                guard let ctx = CGContext(
                    data: &px, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ) else { return nil }
                ctx.interpolationQuality = .low
                ctx.draw(img, in: CGRect(x: 0, y: 0, width: side, height: side))
                var out = [Float](repeating: 0, count: side * side)
                for i in 0..<(side * side) {
                    let o = i * 4
                    out[i] = (0.299 * Float(px[o]) + 0.587 * Float(px[o + 1]) + 0.114 * Float(px[o + 2])) / 255.0
                }
                return out
            }
            guard let g1 = sampleGray(f1), let g2 = sampleGray(f2) else { return false }
            var diff = [Float](repeating: 0, count: g1.count)
            vDSP_vsub(g2, 1, g1, 1, &diff, 1, vDSP_Length(g1.count))
            var absDiff = [Float](repeating: 0, count: g1.count)
            vDSP_vabs(diff, 1, &absDiff, 1, vDSP_Length(g1.count))
            var mae: Float = 0
            vDSP_meanv(absDiff, 1, &mae, vDSP_Length(g1.count))
            // Low average pixel delta across 40% of video duration strongly indicates slide deck / screen recording
            return mae < 0.085
        }
    }

    // MARK: - 181. Vision Contour + Multi-Tone Color-Layer Vectorizer -> Crisp Scalable SVG (.svg)

    static func vectorizeImageToSVG(
        _ files: [IntentFile],
        colorLayers: Int = 5,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, pathCount: Int, layerCount: Int, title: String) {
        guard let imageFile = files.first(where: { StudioWorkspaceModel.isImageFile($0) }) ?? files.first else {
            throw StudioUltraEngineError.unsupportedInput
        }
        onSubProgress?(0.10)
        let src = try materialize(imageFile, fallbackExtension: "png")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let ciContext = CIContext(options: [.useSoftwareRenderer: false])
        let loadedOrientedCG: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
            loadOrientedCGImage(from: src.url, context: ciContext)
        }
        guard let orientedCG = loadedOrientedCG else {
            throw StudioUltraEngineError.svgVectorizationFailed
        }

        // Normalize work canvas to max 720px for crisp contours & fast on-device vectorization
        let srcW = CGFloat(orientedCG.width)
        let srcH = CGFloat(orientedCG.height)
        let maxSide: CGFloat = 720
        let scale = min(1.0, maxSide / max(srcW, srcH, 1))
        let workW = max(64, Int((srcW * scale).rounded()))
        let workH = max(64, Int((srcH * scale).rounded()))

        var rgba = [UInt8](repeating: 0, count: workW * workH * 4)
        guard let bmpCtx = CGContext(
            data: &rgba,
            width: workW,
            height: workH,
            bitsPerComponent: 8,
            bytesPerRow: workW * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw StudioUltraEngineError.svgVectorizationFailed
        }
        bmpCtx.interpolationQuality = CGInterpolationQuality.high
        bmpCtx.draw(orientedCG, in: CGRect(x: 0, y: 0, width: workW, height: workH))
        guard let workCG = bmpCtx.makeImage() else {
            throw StudioUltraEngineError.svgVectorizationFailed
        }

        onSubProgress?(0.26)

        // Extract top dominant representative colors + detect if transparent background
        let kTarget = min(max(colorLayers, 3), 7)
        let quantized = quantizeImageColors(rgba: rgba, width: workW, height: workH, maxClusters: kTarget)
        let hasTransparency = quantized.transparentRatio > 0.08
        let bgColor = quantized.backgroundColor

        onSubProgress?(0.42)

        struct VectorLayer {
            let hex: String
            let lum: Double
            let paths: [String]
        }

        var vectorLayers: [VectorLayer] = []
        var totalPaths = 0

        // For each quantized color cluster (sorted lightest -> darkest so foreground detail layers cleanly on top),
        // synthesize a crisp binary mask image and trace vector contours via Apple Vision VNDetectContoursRequest!
        let orderedClusters = quantized.clusters.sorted { $0.luminance > $1.luminance }
        for (layerIdx, cluster) in orderedClusters.enumerated() {
            try Task.checkCancellation()
            guard let maskCG = buildClusterMaskImage(
                rgba: rgba,
                assignments: quantized.assignments,
                clusterIndex: cluster.index,
                width: workW,
                height: workH
            ) else { continue }

            let contourPaths = traceSmoothSVGPaths(
                fromMask: maskCG,
                canvasWidth: Double(workW),
                canvasHeight: Double(workH),
                epsilon: 1.45
            )
            if !contourPaths.isEmpty {
                vectorLayers.append(VectorLayer(hex: cluster.hex, lum: cluster.luminance, paths: contourPaths))
                totalPaths += contourPaths.count
            }
            let frac = Double(layerIdx + 1) / Double(max(orderedClusters.count, 1))
            onSubProgress?(0.42 + 0.42 * frac)
        }

        // Fallback single-pass high-contrast contour trace if color clustering yielded zero paths
        if vectorLayers.isEmpty {
            let fallbackPaths = traceSmoothSVGPaths(
                fromMask: workCG,
                canvasWidth: Double(workW),
                canvasHeight: Double(workH),
                epsilon: 1.5
            )
            guard !fallbackPaths.isEmpty else {
                throw StudioUltraEngineError.svgVectorizationFailed
            }
            vectorLayers.append(VectorLayer(hex: "#1C2434", lum: 0.15, paths: fallbackPaths))
            totalPaths = fallbackPaths.count
        }

        // Optional Vision scene label + FoundationModels semantic SVG title/description
        var svgTitle = safeStem(from: imageFile.filename, fallback: "VectorArtwork")
        var svgDesc = "On-device vectorized scalable SVG graphic with \(totalPaths) smooth Bézier paths across \(vectorLayers.count) color layers."

        let sceneHint: String = {
            let req = VNClassifyImageRequest()
            let handler = VNImageRequestHandler(cgImage: workCG, options: [:])
            try? handler.perform([req])
            let labels = (req.results ?? []).prefix(3).filter { $0.confidence >= 0.22 }.map {
                $0.identifier.replacingOccurrences(of: "_", with: " ")
            }
            return labels.joined(separator: ", ")
        }()

        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            let langName = activeLocalizedLanguageName()
            let prompt = """
            Write a short title and accessible alt-description strictly in \(langName) for a newly vectorized SVG graphic.
            Detected subjects: \(sceneHint.isEmpty ? "graphic artwork" : sceneHint)
            Palette HEX: \(vectorLayers.map(\.hex).joined(separator: ", "))
            Layers: \(vectorLayers.count), Paths: \(totalPaths)
            """
            if let resp = try? await StudioOnDeviceModelProvider.makePermissiveLocalSession(
                instructions: "You write crisp SVG metadata strictly in \(langName)."
            ).respond(to: prompt, generating: GenerableSVGMetadata.self, options: GenerationOptions(samplingMode: .greedy)) {
                let t = resp.content.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let d = resp.content.description.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { svgTitle = t }
                if !d.isEmpty { svgDesc = d }
            }
        }
        #endif

        onSubProgress?(0.92)

        // Assemble clean, standards-compliant, editable SVG 1.1 document
        var svg = """
        <?xml version="1.0" encoding="UTF-8"?>
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 \(workW) \(workH)" width="\(workW)" height="\(workH)" role="img" aria-label="\(xmlEscape(svgTitle))">
          <title>\(xmlEscape(svgTitle))</title>
          <desc>\(xmlEscape(svgDesc))</desc>
        """
        if !hasTransparency, let bgHex = bgColor {
            svg += "\n  <rect id=\"backdrop\" width=\"\(workW)\" height=\"\(workH)\" fill=\"\(bgHex)\" />"
        }
        for (idx, layer) in vectorLayers.enumerated() {
            svg += "\n  <g id=\"layer-\(idx + 1)-\(layer.hex.dropFirst())\" fill=\"\(layer.hex)\" fill-rule=\"evenodd\" stroke=\"\(layer.hex)\" stroke-width=\"0.65\" stroke-linejoin=\"round\">"
            for d in layer.paths {
                svg += "\n    <path d=\"\(d)\" />"
            }
            svg += "\n  </g>"
        }
        svg += "\n</svg>\n"

        let outputDir = try studioOutputDirectory()
        let stem = safeStem(from: imageFile.filename, fallback: "Vector")
        let destURL = outputDir.appending(path: "\(stem)_vector_\(UUID().uuidString.prefix(5)).svg", directoryHint: .notDirectory)
        guard let svgData = svg.data(using: .utf8) else {
            throw StudioUltraEngineError.svgVectorizationFailed
        }
        try svgData.write(to: destURL, options: .atomic)
        onSubProgress?(1.0)
        return (
            output: makeOutputFile(url: destURL, filename: "\(stem)_vector.svg"),
            pathCount: totalPaths,
            layerCount: vectorLayers.count,
            title: svgTitle
        )
    }

    private struct QuantizedColorCluster {
        let index: Int
        let r: Int
        let g: Int
        let b: Int
        let hex: String
        let luminance: Double
        let pixelCount: Int
    }

    private static func quantizeImageColors(
        rgba: [UInt8],
        width: Int,
        height: Int,
        maxClusters: Int
    ) -> (clusters: [QuantizedColorCluster], assignments: [Int], transparentRatio: Double, backgroundColor: String?) {
        let totalPixels = width * height
        var transparentCount = 0
        var borderCounts: [Int: Int] = [:]
        var histogram: [Int: (count: Int, rSum: Int, gSum: Int, bSum: Int)] = [:]

        // Coarse 4-bit quantization seed histogram (sampled every 2nd pixel for speed)
        for y in stride(from: 0, to: height, by: 2) {
            for x in stride(from: 0, to: width, by: 2) {
                let idx = (y * width + x) * 4
                let a = rgba[idx + 3]
                if a < 110 {
                    transparentCount += 1
                    continue
                }
                let r = Int(rgba[idx])
                let g = Int(rgba[idx + 1])
                let b = Int(rgba[idx + 2])
                let key = ((r >> 4) << 8) | ((g >> 4) << 4) | (b >> 4)
                var e = histogram[key] ?? (0, 0, 0, 0)
                e.count += 1
                e.rSum += r
                e.gSum += g
                e.bSum += b
                histogram[key] = e
                if x < 6 || y < 6 || x >= width - 6 || y >= height - 6 {
                    borderCounts[key, default: 0] += 1
                }
            }
        }

        let sampledTotal = max(1, (width / 2) * (height / 2))
        let transparentRatio = Double(transparentCount) / Double(sampledTotal)

        // Pick spatially distinct palette centroids (furthest-first greedy seeding from top histogram bins)
        let sortedBins = histogram.sorted { $0.value.count > $1.value.count }
        var centroids: [(r: Double, g: Double, b: Double)] = []
        for (_, bin) in sortedBins {
            let cr = Double(bin.rSum) / Double(bin.count)
            let cg = Double(bin.gSum) / Double(bin.count)
            let cb = Double(bin.bSum) / Double(bin.count)
            let tooClose = centroids.contains { c in
                let dr = c.r - cr, dg = c.g - cg, db = c.b - cb
                return (dr * dr + dg * dg + db * db) < 1_950
            }
            if !tooClose {
                centroids.append((cr, cg, cb))
                if centroids.count >= maxClusters + 1 { break }
            }
        }
        if centroids.isEmpty {
            centroids = [(28, 36, 52)]
        }

        // Assign every pixel to its nearest centroid
        var assignments = [Int](repeating: -1, count: totalPixels)
        var counts = [Int](repeating: 0, count: centroids.count)
        var rSums = [Double](repeating: 0, count: centroids.count)
        var gSums = [Double](repeating: 0, count: centroids.count)
        var bSums = [Double](repeating: 0, count: centroids.count)
        var borderClusterCounts = [Int](repeating: 0, count: centroids.count)

        for y in 0..<height {
            let isBorder = (y < 4 || y >= height - 4)
            for x in 0..<width {
                let p = y * width + x
                let o = p * 4
                guard rgba[o + 3] >= 110 else { continue }
                let r = Double(rgba[o])
                let g = Double(rgba[o + 1])
                let b = Double(rgba[o + 2])
                var bestIdx = 0
                var bestDist = Double.greatestFiniteMagnitude
                for cIdx in 0..<centroids.count {
                    let dr = r - centroids[cIdx].r
                    let dg = g - centroids[cIdx].g
                    let db = b - centroids[cIdx].b
                    let d = dr * dr + dg * dg + db * db
                    if d < bestDist {
                        bestDist = d
                        bestIdx = cIdx
                    }
                }
                assignments[p] = bestIdx
                counts[bestIdx] += 1
                rSums[bestIdx] += r
                gSums[bestIdx] += g
                bSums[bestIdx] += b
                if isBorder || x < 4 || x >= width - 4 {
                    borderClusterCounts[bestIdx] += 1
                }
            }
        }

        // Detect dominant border background color (skip tracing it as a separate foreground path when opaque)
        var bgClusterIndex: Int? = nil
        var bgHex: String? = nil
        if transparentRatio <= 0.08, centroids.count >= 2 {
            if let (topIdx, topBorder) = borderClusterCounts.enumerated().max(by: { $0.element < $1.element }),
               topBorder > (width + height) {
                bgClusterIndex = topIdx
                let c = max(1, counts[topIdx])
                let rr = Int((rSums[topIdx] / Double(c)).rounded())
                let gg = Int((gSums[topIdx] / Double(c)).rounded())
                let bb = Int((bSums[topIdx] / Double(c)).rounded())
                bgHex = String(format: "#%02X%02X%02X", rr, gg, bb)
            }
        }

        let minClusterPixels = max(48, totalPixels / 280)
        var clusters: [QuantizedColorCluster] = []
        for idx in 0..<centroids.count {
            if idx == bgClusterIndex { continue }
            guard counts[idx] >= minClusterPixels else { continue }
            let c = Double(counts[idx])
            let rr = min(255, max(0, Int((rSums[idx] / c).rounded())))
            let gg = min(255, max(0, Int((gSums[idx] / c).rounded())))
            let bb = min(255, max(0, Int((bSums[idx] / c).rounded())))
            let hex = String(format: "#%02X%02X%02X", rr, gg, bb)
            let lum = (0.299 * Double(rr) + 0.587 * Double(gg) + 0.114 * Double(bb)) / 255.0
            clusters.append(QuantizedColorCluster(index: idx, r: rr, g: gg, b: bb, hex: hex, luminance: lum, pixelCount: counts[idx]))
        }
        return (clusters, assignments, transparentRatio, bgHex)
    }

    private static func buildClusterMaskImage(
        rgba: [UInt8],
        assignments: [Int],
        clusterIndex: Int,
        width: Int,
        height: Int
    ) -> CGImage? {
        var gray = [UInt8](repeating: 255, count: width * height)
        var hits = 0
        for i in 0..<(width * height) {
            if assignments[i] == clusterIndex {
                gray[i] = 0 // Dark shapes on light canvas for VNDetectContoursRequest
                hits += 1
            }
        }
        guard hits >= 36 else { return nil }
        guard let provider = CGDataProvider(data: Data(gray) as CFData) else { return nil }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 8,
            bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }

    private static func traceSmoothSVGPaths(
        fromMask cgImage: CGImage,
        canvasWidth: Double,
        canvasHeight: Double,
        epsilon: Double
    ) -> [String] {
        let req = VNDetectContoursRequest()
        req.detectsDarkOnLight = true
        req.contrastAdjustment = 2.0
        req.maximumImageDimension = 512
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        guard (try? handler.perform([req])) != nil,
              let obs = req.results?.first else {
            return []
        }

        var pathStrings: [String] = []
        pathStrings.reserveCapacity(min(obs.contourCount, 120))

        let topCount = obs.topLevelContourCount
        for idx in 0..<topCount {
            guard let topContour = try? obs.contour(at: idx) else { continue }
            var subpaths: [String] = []

            if let outer = buildSmoothSVGSubpath(
                contour: topContour,
                width: canvasWidth,
                height: canvasHeight,
                epsilon: epsilon
            ) {
                subpaths.append(outer)
                // Include immediate inner hole contours so compound shapes (like letters 'O', 'A', rings) cut out cleanly via evenodd!
                for child in topContour.childContours.prefix(12) {
                    if let hole = buildSmoothSVGSubpath(
                        contour: child,
                        width: canvasWidth,
                        height: canvasHeight,
                        epsilon: epsilon
                    ) {
                        subpaths.append(hole)
                    }
                }
            }
            if !subpaths.isEmpty {
                pathStrings.append(subpaths.joined(separator: " "))
            }
            if pathStrings.count >= 95 { break }
        }
        return pathStrings
    }

    private static func buildSmoothSVGSubpath(
        contour: VNContour,
        width: Double,
        height: Double,
        epsilon: Double
    ) -> String? {
        let rawPoints = contour.normalizedPoints
        guard rawPoints.count >= 4 else { return nil }
        let pts: [CGPoint] = rawPoints.map { p in
            CGPoint(x: Double(p.x) * width, y: (1.0 - Double(p.y)) * height)
        }
        // Filter tiny noise specs (< 4px bounding box)
        var minX = Double.greatestFiniteMagnitude, maxX = -Double.greatestFiniteMagnitude
        var minY = Double.greatestFiniteMagnitude, maxY = -Double.greatestFiniteMagnitude
        for p in pts {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        if (maxX - minX) < 3.5 && (maxY - minY) < 3.5 { return nil }

        let simplified = douglasPeuckerSimplify(pts, epsilon: epsilon)
        guard simplified.count >= 3 else { return nil }

        // Smooth closed quadratic Bézier midpoint spline for silky vector curves
        func fmt(_ v: Double) -> String { String(format: "%.1f", v) }
        let n = simplified.count
        let firstMid = CGPoint(
            x: (simplified[n - 1].x + simplified[0].x) * 0.5,
            y: (simplified[n - 1].y + simplified[0].y) * 0.5
        )
        var d = "M\(fmt(firstMid.x)) \(fmt(firstMid.y))"
        for i in 0..<n {
            let p = simplified[i]
            let next = simplified[(i + 1) % n]
            let mid = CGPoint(x: (p.x + next.x) * 0.5, y: (p.y + next.y) * 0.5)
            d += " Q\(fmt(p.x)) \(fmt(p.y)) \(fmt(mid.x)) \(fmt(mid.y))"
        }
        d += " Z"
        return d
    }

    private static func douglasPeuckerSimplify(_ points: [CGPoint], epsilon: Double) -> [CGPoint] {
        guard points.count > 4 else { return points }
        var maxDist = 0.0
        var index = 0
        let first = points[0]
        let last = points[points.count - 1]
        for i in 1..<(points.count - 1) {
            let d = perpendicularDistance(points[i], lineStart: first, lineEnd: last)
            if d > maxDist {
                maxDist = d
                index = i
            }
        }
        if maxDist > epsilon {
            let left = douglasPeuckerSimplify(Array(points[0...index]), epsilon: epsilon)
            let right = douglasPeuckerSimplify(Array(points[index..<points.count]), epsilon: epsilon)
            return Array(left.dropLast()) + right
        }
        return [first, last]
    }

    private static func perpendicularDistance(_ p: CGPoint, lineStart a: CGPoint, lineEnd b: CGPoint) -> Double {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let lenSq = dx * dx + dy * dy
        if lenSq < 1e-6 {
            return hypot(p.x - a.x, p.y - a.y)
        }
        return abs(dy * p.x - dx * p.y + b.x * a.y - b.y * a.x) / sqrt(lenSq)
    }

    // MARK: - 182. Apple Books Native EPUB 3.3 eBook Publisher (.epub)

    static func publishEBookEPUB(
        _ files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, title: String, chapterCount: Int, wordCount: Int) {
        onSubProgress?(0.12)
        let sourceText = await extractCombinedSourceText(from: files)
        guard !sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw StudioUltraEngineError.emptyContent
        }

        let stem = safeStem(from: files.first?.filename ?? "StudioBook", fallback: "StudioBook")
        let langCode = resolvedActiveAppLanguageCode()
        let langName = activeLocalizedLanguageName()

        struct EBookChapterData {
            let title: String
            let leadIn: String
            let paragraphs: [String]
            let takeaway: String
        }

        var bookTitle = stem.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
        var subtitle = String(localized: "Apple Books Studio Edition")
        var author = "MyConverter Studio"
        var chapters: [EBookChapterData] = []

        onSubProgress?(0.28)
        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            let bounded = String(sourceText.prefix(5_200))
            let instructions = """
            You are an acclaimed Apple Books editorial designer.
            Transform the provided source content into a clean, deeply readable multi-chapter eBook strictly in \(langName).
            Do not invent fake statistics; faithfully preserve all core concepts, facts, and structure in clear prose.
            """
            let prompt = """
            Create an EPUB 3.3 book edition strictly in \(langName) from this material:

            \(bounded)
            """
            if let resp = try? await StudioOnDeviceModelProvider.makePermissiveLocalSession(instructions: instructions).respond(
                to: prompt,
                generating: GenerableEBookEdition.self,
                options: GenerationOptions(samplingMode: .greedy)
            ) {
                let c = resp.content
                if !c.bookTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    bookTitle = c.bookTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if !c.subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    subtitle = c.subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if !c.author.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    author = c.author.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                chapters = c.chapters.compactMap { ch in
                    let paras = ch.paragraphs.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                    guard !paras.isEmpty else { return nil }
                    return EBookChapterData(
                        title: ch.title.trimmingCharacters(in: .whitespacesAndNewlines),
                        leadIn: ch.leadIn.trimmingCharacters(in: .whitespacesAndNewlines),
                        paragraphs: paras,
                        takeaway: ch.takeaway.trimmingCharacters(in: .whitespacesAndNewlines)
                    )
                }
            }
        }
        #endif

        // Deterministic fallback segmentation when AI is unavailable or returned empty
        if chapters.isEmpty {
            let rawParas = sourceText
                .components(separatedBy: "\n\n")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { $0.count >= 20 }
            let effectiveParas = rawParas.isEmpty ? [sourceText.trimmingCharacters(in: .whitespacesAndNewlines)] : rawParas
            let chunkSize = max(3, (effectiveParas.count + 2) / 3)
            var idx = 0
            var chNum = 1
            while idx < effectiveParas.count && chNum <= 6 {
                let slice = Array(effectiveParas[idx..<min(idx + chunkSize, effectiveParas.count)])
                chapters.append(
                    EBookChapterData(
                        title: String(localized: "Chapter \(chNum)"),
                        leadIn: String(slice.first?.prefix(90) ?? ""),
                        paragraphs: slice,
                        takeaway: ""
                    )
                )
                idx += chunkSize
                chNum += 1
            }
        }

        onSubProgress?(0.58)
        // Render editorial Liquid Glass hardcover cover JPEG (900x1350)
        let coverJPEG = renderEBookCoverJPEG(title: bookTitle, subtitle: subtitle, author: author)

        onSubProgress?(0.74)
        let bookUUID = UUID().uuidString.lowercased()
        let isoNow = ISO8601DateFormatter().string(from: .now)
        let css = """
        :root { color-scheme: light dark; }
        body {
          font-family: -apple-system, "New York", Georgia, serif;
          line-height: 1.72;
          margin: 1.4em 1.2em;
          font-size: 1.04em;
        }
        h1 {
          font-family: -apple-system, "SF Pro Display", sans-serif;
          font-size: 1.7em;
          line-height: 1.2;
          letter-spacing: -0.02em;
          margin: 0 0 0.45em 0;
        }
        .chapter-kicker {
          font-family: -apple-system, sans-serif;
          font-size: 0.78em;
          font-weight: 700;
          letter-spacing: 0.1em;
          text-transform: uppercase;
          color: #2563EB;
          margin-bottom: 0.35em;
        }
        .lead {
          font-style: italic;
          opacity: 0.78;
          margin: 0 0 1.25em 0;
          padding-left: 0.85em;
          border-left: 3px solid #0EA5E9;
        }
        p { margin: 0 0 1.0em 0; text-align: left; }
        .takeaway {
          margin-top: 1.4em;
          padding: 0.9em 1.1em;
          border-radius: 12px;
          background: rgba(37, 99, 235, 0.08);
          border: 1px solid rgba(37, 99, 235, 0.22);
          font-family: -apple-system, sans-serif;
          font-size: 0.92em;
        }
        """

        let containerXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
          <rootfiles>
            <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
          </rootfiles>
        </container>
        """

        var manifestItems: [String] = [
            "    <item id=\"nav\" href=\"nav.xhtml\" media-type=\"application/xhtml+xml\" properties=\"nav\"/>",
            "    <item id=\"style\" href=\"style.css\" media-type=\"text/css\"/>",
            "    <item id=\"cover\" href=\"cover.xhtml\" media-type=\"application/xhtml+xml\"/>"
        ]
        if coverJPEG != nil {
            manifestItems.append("    <item id=\"cover-img\" href=\"cover.jpg\" media-type=\"image/jpeg\" properties=\"cover-image\"/>")
        }
        var spineItems: [String] = ["    <itemref idref=\"cover\"/>"]
        var navLinks: [String] = []
        var archiveFiles: [(path: String, data: Data, storeUncompressed: Bool)] = []

        // EPUB 3.3 Spec Requirement: Entry 0 MUST be `mimetype` stored uncompressed with no extra field
        archiveFiles.append(("mimetype", Data("application/epub+zip".utf8), true))
        archiveFiles.append(("META-INF/container.xml", Data(containerXML.utf8), false))
        archiveFiles.append(("OEBPS/style.css", Data(css.utf8), false))
        if let coverJPEG {
            archiveFiles.append(("OEBPS/cover.jpg", coverJPEG, true))
        }

        let coverXHTML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml" xml:lang="\(xmlEscape(langCode))">
        <head><title>\(xmlEscape(bookTitle))</title><link rel="stylesheet" type="text/css" href="style.css"/></head>
        <body style="text-align:center;margin:0;padding:1em;">
          \(coverJPEG != nil ? "<img src=\"cover.jpg\" alt=\"\(xmlEscape(bookTitle))\" style=\"max-width:100%;height:auto;border-radius:14px;\"/>" : "<h1>\(xmlEscape(bookTitle))</h1><p>\(xmlEscape(subtitle))</p>")
        </body>
        </html>
        """
        archiveFiles.append(("OEBPS/cover.xhtml", Data(coverXHTML.utf8), false))

        var totalWords = 0
        for (idx, ch) in chapters.enumerated() {
            let num = idx + 1
            let href = "ch\(num).xhtml"
            let itemID = "ch\(num)"
            manifestItems.append("    <item id=\"\(itemID)\" href=\"\(href)\" media-type=\"application/xhtml+xml\"/>")
            spineItems.append("    <itemref idref=\"\(itemID)\"/>")
            navLinks.append("      <li><a href=\"\(href)\">\(xmlEscape(ch.title))</a></li>")

            let parasHTML = ch.paragraphs.map { "<p>\(xmlEscape($0))</p>" }.joined(separator: "\n  ")
            totalWords += ch.paragraphs.joined(separator: " ").split { $0.isWhitespace || $0.isNewline }.count
            let leadHTML = ch.leadIn.isEmpty ? "" : "<p class=\"lead\">\(xmlEscape(ch.leadIn))</p>"
            let takeawayHTML = ch.takeaway.isEmpty ? "" : "<div class=\"takeaway\"><strong>Key Takeaway:</strong> \(xmlEscape(ch.takeaway))</div>"

            let xhtml = """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE html>
            <html xmlns="http://www.w3.org/1999/xhtml" xml:lang="\(xmlEscape(langCode))">
            <head>
              <title>\(xmlEscape(ch.title))</title>
              <link rel="stylesheet" type="text/css" href="style.css"/>
            </head>
            <body>
              <div class="chapter-kicker">Chapter \(num)</div>
              <h1>\(xmlEscape(ch.title))</h1>
              \(leadHTML)
              \(parasHTML)
              \(takeawayHTML)
            </body>
            </html>
            """
            archiveFiles.append(("OEBPS/\(href)", Data(xhtml.utf8), false))
        }

        let navXHTML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" xml:lang="\(xmlEscape(langCode))">
        <head><title>\(xmlEscape(bookTitle))</title><link rel="stylesheet" type="text/css" href="style.css"/></head>
        <body>
          <nav epub:type="toc" id="toc">
            <h1>\(xmlEscape(bookTitle))</h1>
            <ol>
        \(navLinks.joined(separator: "\n"))
            </ol>
          </nav>
        </body>
        </html>
        """
        archiveFiles.append(("OEBPS/nav.xhtml", Data(navXHTML.utf8), false))

        let contentOPF = """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="BookId" xml:lang="\(xmlEscape(langCode))">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:identifier id="BookId">urn:uuid:\(bookUUID)</dc:identifier>
            <dc:title>\(xmlEscape(bookTitle))</dc:title>
            <dc:creator>\(xmlEscape(author))</dc:creator>
            <dc:language>\(xmlEscape(langCode))</dc:language>
            <dc:description>\(xmlEscape(subtitle))</dc:description>
            <meta property="dcterms:modified">\(isoNow)</meta>
          </metadata>
          <manifest>
        \(manifestItems.joined(separator: "\n"))
          </manifest>
          <spine>
        \(spineItems.joined(separator: "\n"))
          </spine>
        </package>
        """
        archiveFiles.append(("OEBPS/content.opf", Data(contentOPF.utf8), false))

        let epubData = buildStandardZIPArchive(entries: archiveFiles)
        let outputDir = try studioOutputDirectory()
        let destURL = outputDir.appending(path: "\(stem)_ebook_\(UUID().uuidString.prefix(5)).epub", directoryHint: .notDirectory)
        try epubData.write(to: destURL, options: .atomic)
        onSubProgress?(1.0)
        return (
            output: makeOutputFile(url: destURL, filename: "\(stem).epub"),
            title: bookTitle,
            chapterCount: chapters.count,
            wordCount: max(totalWords, 1)
        )
    }

    private static func renderEBookCoverJPEG(title: String, subtitle: String, author: String) -> Data? {
        let w = 900, h = 1350
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        // Harmonic editorial cover palette seeded deterministically from title hash
        let palettes: [(top: [CGFloat], bot: [CGFloat], glow: [CGFloat])] = [
            ([0.07, 0.14, 0.30, 1], [0.03, 0.06, 0.14, 1], [0.08, 0.72, 0.92, 0.42]),
            ([0.22, 0.09, 0.24, 1], [0.07, 0.04, 0.12, 1], [0.95, 0.40, 0.34, 0.40]),
            ([0.06, 0.20, 0.19, 1], [0.03, 0.08, 0.10, 1], [0.14, 0.84, 0.66, 0.40]),
            ([0.24, 0.12, 0.06, 1], [0.09, 0.05, 0.06, 1], [0.98, 0.62, 0.22, 0.40])
        ]
        let pal = palettes[abs(title.hashValue) % palettes.count]

        if let bg = CGGradient(
            colorsSpace: cs,
            colors: [CGColor(colorSpace: cs, components: pal.top)!, CGColor(colorSpace: cs, components: pal.bot)!] as CFArray,
            locations: [0, 1]
        ) {
            ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: CGFloat(h)), end: CGPoint(x: CGFloat(w), y: 0), options: [])
        }
        if let orb = CGGradient(
            colorsSpace: cs,
            colors: [CGColor(colorSpace: cs, components: pal.glow)!, CGColor(red: 0, green: 0, blue: 0, alpha: 0)] as CFArray,
            locations: [0, 1]
        ) {
            ctx.drawRadialGradient(orb, startCenter: CGPoint(x: 680, y: 1020), startRadius: 20, endCenter: CGPoint(x: 680, y: 1020), endRadius: 560, options: [])
            ctx.drawRadialGradient(orb, startCenter: CGPoint(x: 180, y: 280), startRadius: 20, endCenter: CGPoint(x: 180, y: 280), endRadius: 480, options: [])
        }

        // Subtle Liquid Glass editorial frame & spine sheen
        let frameRect = CGRect(x: 72, y: 84, width: CGFloat(w) - 144, height: CGFloat(h) - 168)
        let framePath = CGPath(roundedRect: frameRect, cornerWidth: 36, cornerHeight: 36, transform: nil)
        ctx.addPath(framePath)
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.055))
        ctx.fillPath()
        ctx.addPath(framePath)
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.22))
        ctx.setLineWidth(2.2)
        ctx.strokePath()

        func drawWrapped(_ text: String, rect: CGRect, fontSize: CGFloat, bold: Bool, color: CGColor) {
            let baseFont = CTFontCreateWithName("HelveticaNeue" as CFString, fontSize, nil)
            let font = bold ? (CTFontCreateCopyWithSymbolicTraits(baseFont, fontSize, nil, .boldTrait, .boldTrait) ?? baseFont) : baseFont
            let attrs: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
            ]
            let attrStr = NSAttributedString(string: text, attributes: attrs)
            let framesetter = CTFramesetterCreateWithAttributedString(attrStr)
            let path = CGPath(rect: rect, transform: nil)
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil)
            CTFrameDraw(frame, ctx)
        }

        drawWrapped("STUDIO EDITION", rect: CGRect(x: 124, y: 1060, width: 652, height: 60), fontSize: 22, bold: true, color: CGColor(red: 1, green: 1, blue: 1, alpha: 0.62))
        drawWrapped(title, rect: CGRect(x: 124, y: 540, width: 652, height: 480), fontSize: 72, bold: true, color: CGColor(red: 1, green: 1, blue: 1, alpha: 0.96))
        drawWrapped(subtitle, rect: CGRect(x: 124, y: 340, width: 652, height: 170), fontSize: 32, bold: false, color: CGColor(red: 1, green: 1, blue: 1, alpha: 0.78))
        drawWrapped(author, rect: CGRect(x: 124, y: 150, width: 652, height: 70), fontSize: 28, bold: true, color: CGColor(red: 1, green: 1, blue: 1, alpha: 0.85))

        guard let cg = ctx.makeImage() else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: 0.86] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }

    /// Standards-compliant ZIP builder supporting uncompressed STORE (method 0) and raw DEFLATE (method 8)
    /// so EPUB 3.3 `mimetype` stays uncompressed as entry #0 with zero extra bytes.
    private static func buildStandardZIPArchive(entries: [(path: String, data: Data, storeUncompressed: Bool)]) -> Data {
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
                if let deflated = rawDeflate(raw), deflated.count < raw.count {
                    method = 8
                    payload = deflated
                }
            }

            // Local file header
            appendU32(&zip, 0x04034B50)
            appendU16(&zip, 20)
            appendU16(&zip, 0x0800) // UTF-8 filename flag
            appendU16(&zip, method)
            appendU16(&zip, 0)
            appendU16(&zip, 0)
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
            appendU16(&centralDir, 0)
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

        let cdOffset = UInt32(zip.count)
        let cdSize = UInt32(centralDir.count)
        zip.append(centralDir)

        // End of central directory
        appendU32(&zip, 0x06054B50)
        appendU16(&zip, 0)
        appendU16(&zip, 0)
        appendU16(&zip, UInt16(entries.count))
        appendU16(&zip, UInt16(entries.count))
        appendU32(&zip, cdSize)
        appendU32(&zip, cdOffset)
        appendU16(&zip, 0)
        return zip
    }

    private static func rawDeflate(_ data: Data) -> Data? {
        guard !data.isEmpty else { return nil }
        let dstCap = data.count + 512
        var dst = Data(count: dstCap)
        let written = dst.withUnsafeMutableBytes { dstPtr -> Int in
            data.withUnsafeBytes { srcPtr -> Int in
                guard let dstBase = dstPtr.baseAddress?.assumingMemoryBound(to: UInt8.self),
                      let srcBase = srcPtr.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
                    return 0
                }
                return compression_encode_buffer(dstBase, dstCap, srcBase, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written > 0 else { return nil }
        dst.count = written
        return dst
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        data.withUnsafeBytes { raw in
            for byte in raw {
                crc ^= UInt32(byte)
                for _ in 0..<8 {
                    let mask = UInt32(bitPattern: -Int32(crc & 1))
                    crc = (crc >> 1) ^ (0xEDB8_8320 & mask)
                }
            }
        }
        return ~crc
    }

    // MARK: - 183A. Cinematic Film Color DNA -> Industry-Standard 17×17×17 3D LUT (.cube)

    static func extractCinematicLUT(
        _ files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, lookName: String, summaryMarkdown: String) {
        guard let mediaFile = files.first(where: { StudioWorkspaceModel.isImageFile($0) || StudioWorkspaceModel.isVideoFile($0) }) ?? files.first else {
            throw StudioUltraEngineError.unsupportedInput
        }
        onSubProgress?(0.14)
        let src = try materialize(mediaFile, fallbackExtension: StudioWorkspaceModel.isVideoFile(mediaFile) ? "mp4" : "jpg")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let ciContext = CIContext()
        let cgImage: CGImage?
        if StudioWorkspaceModel.isVideoFile(mediaFile) {
            cgImage = await SecurityScopedResourceAccess.withAccess(to: src.url) {
                let asset = AVURLAsset(url: src.url)
                let dur = (try? await asset.load(.duration)).map(CMTimeGetSeconds) ?? 2.0
                let gen = AVAssetImageGenerator(asset: asset)
                gen.appliesPreferredTrackTransform = true
                gen.maximumSize = CGSize(width: 480, height: 480)
                let t = CMTime(seconds: max(0.3, min(dur * 0.35, 6.0)), preferredTimescale: 600)
                return try? await gen.image(at: t).image
            }
        } else {
            cgImage = SecurityScopedResourceAccess.withAccess(to: src.url) {
                loadOrientedCGImage(from: src.url, context: ciContext)
            }
        }
        guard let cgImage else {
            throw StudioUltraEngineError.lutExtractionFailed
        }

        onSubProgress?(0.36)
        // Analyze Shadow (<0.30), Midtone (0.30...0.72), Highlight (>0.72) color DNA & tonal dynamic curve
        let side = 96
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let ctx = CGContext(
            data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw StudioUltraEngineError.lutExtractionFailed
        }
        ctx.interpolationQuality = .medium
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))

        var shR = 0.0, shG = 0.0, shB = 0.0, shN = 0.0
        var midR = 0.0, midG = 0.0, midB = 0.0, midN = 0.0
        var hiR = 0.0, hiG = 0.0, hiB = 0.0, hiN = 0.0
        var lums: [Double] = []
        lums.reserveCapacity(side * side)
        var satSum = 0.0

        for i in stride(from: 0, to: pixels.count, by: 4) {
            guard pixels[i + 3] >= 180 else { continue }
            let r = Double(pixels[i]) / 255.0
            let g = Double(pixels[i + 1]) / 255.0
            let b = Double(pixels[i + 2]) / 255.0
            let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
            lums.append(lum)
            let mx = max(r, max(g, b)), mn = min(r, min(g, b))
            satSum += mx > 0.001 ? ((mx - mn) / mx) : 0
            if lum < 0.32 {
                shR += r; shG += g; shB += b; shN += 1
            } else if lum <= 0.72 {
                midR += r; midG += g; midB += b; midN += 1
            } else {
                hiR += r; hiG += g; hiB += b; hiN += 1
            }
        }
        guard !lums.isEmpty else { throw StudioUltraEngineError.lutExtractionFailed }
        lums.sort()
        let p05 = lums[Int(Double(lums.count - 1) * 0.05)]
        let p50 = lums[Int(Double(lums.count - 1) * 0.50)]
        let p95 = lums[Int(Double(lums.count - 1) * 0.95)]
        let avgSat = satSum / Double(lums.count)

        func normalizedTint(rSum: Double, gSum: Double, bSum: Double, count: Double) -> (Double, Double, Double) {
            guard count >= 12 else { return (0, 0, 0) }
            let r = rSum / count, g = gSum / count, b = bSum / count
            let avg = (r + g + b) / 3.0
            return (
                min(max((r - avg) * 0.65, -0.14), 0.14),
                min(max((g - avg) * 0.65, -0.14), 0.14),
                min(max((b - avg) * 0.65, -0.14), 0.14)
            )
        }

        let shTint = normalizedTint(rSum: shR, gSum: shG, bSum: shB, count: shN)
        let midTint = normalizedTint(rSum: midR, gSum: midG, bSum: midB, count: midN)
        let hiTint = normalizedTint(rSum: hiR, gSum: hiG, bSum: hiB, count: hiN)

        // Contrast & lifted-black cinema roll-off parameters derived from real image percentiles
        let blackFloor = min(max(p05 * 0.42, 0.0), 0.075)
        let highlightCap = min(max(1.0 - (1.0 - p95) * 0.22, 0.92), 1.0)
        let gammaShift = min(max(log(max(p50, 0.15)) / log(0.5), 0.78), 1.24)
        let satScale = min(max(0.75 + avgSat * 0.95, 0.72), 1.38)

        onSubProgress?(0.60)
        var lookName = "\(safeStem(from: mediaFile.filename, fallback: "Cinema")) Look"
        var moodDesc = "Extracted 3D film color grade balancing shadow, midtone, and highlight chromatic response."
        var tips: [String] = [
            "Import directly into Final Cut Pro, DaVinci Resolve, Premiere Pro, or Lightroom.",
            "Blend at 65%–85% intensity for natural skin tones on log or Rec.709 footage."
        ]

        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            let langName = activeLocalizedLanguageName()
            let prompt = """
            Name and describe this extracted cinematic 3D film LUT strictly in \(langName).
            Shadow RGB tint delta: (\(String(format: "%+.2f, %+.2f, %+.2f", shTint.0, shTint.1, shTint.2)))
            Midtone RGB tint delta: (\(String(format: "%+.2f, %+.2f, %+.2f", midTint.0, midTint.1, midTint.2)))
            Highlight RGB tint delta: (\(String(format: "%+.2f, %+.2f, %+.2f", hiTint.0, hiTint.1, hiTint.2)))
            Black lift: \(String(format: "%.3f", blackFloor)), Gamma: \(String(format: "%.2f", gammaShift)), Saturation factor: \(String(format: "%.2f", satScale))
            """
            if let resp = try? await StudioOnDeviceModelProvider.makePermissiveLocalSession(
                instructions: "You are a senior Hollywood film colorist writing strictly in \(langName)."
            ).respond(to: prompt, generating: GenerableFilmLUTProfile.self, options: GenerationOptions(samplingMode: .greedy)) {
                let n = resp.content.lookName.trimmingCharacters(in: .whitespacesAndNewlines)
                let m = resp.content.moodDescription.trimmingCharacters(in: .whitespacesAndNewlines)
                if !n.isEmpty { lookName = n }
                if !m.isEmpty { moodDesc = m }
                if !resp.content.usageTips.isEmpty { tips = resp.content.usageTips }
            }
        }
        #endif

        onSubProgress?(0.82)
        // Synthesize genuine 17x17x17 3D .cube LUT (4,913 entries, B outer, G middle, R inner)
        let dim = 17
        var lines: [String] = [
            "# Created on-device by MyConverter Studio Color DNA Engine",
            "TITLE \"\(lookName.replacingOccurrences(of: "\"", with: ""))\"",
            "DOMAIN_MIN 0.0 0.0 0.0",
            "DOMAIN_MAX 1.0 1.0 1.0",
            "LUT_3D_SIZE \(dim)"
        ]
        lines.reserveCapacity(dim * dim * dim + 8)

        let inv = 1.0 / Double(dim - 1)
        for bIdx in 0..<dim {
            let bIn = Double(bIdx) * inv
            for gIdx in 0..<dim {
                let gIn = Double(gIdx) * inv
                for rIdx in 0..<dim {
                    let rIn = Double(rIdx) * inv
                    let lum = 0.2126 * rIn + 0.7152 * gIn + 0.0722 * bIn

                    // Smooth S-curve + gamma + black floor/highlight roll-off
                    func toneMap(_ x: Double) -> Double {
                        let gMapped = pow(max(0, x), gammaShift)
                        let sCurve = gMapped * gMapped * (3.0 - 2.0 * gMapped)
                        let blended = gMapped * 0.72 + sCurve * 0.28
                        return blackFloor + blended * (highlightCap - blackFloor)
                    }

                    var r = toneMap(rIn)
                    var g = toneMap(gIn)
                    var b = toneMap(bIn)

                    // Smooth Gaussian weights for Shadows / Midtones / Highlights split-toning
                    let wSh = exp(-pow(lum / 0.28, 2.0))
                    let wMid = exp(-pow((lum - 0.50) / 0.26, 2.0))
                    let wHi = exp(-pow((1.0 - lum) / 0.28, 2.0))

                    r += shTint.0 * wSh + midTint.0 * wMid + hiTint.0 * wHi
                    g += shTint.1 * wSh + midTint.1 * wMid + hiTint.1 * wHi
                    b += shTint.2 * wSh + midTint.2 * wMid + hiTint.2 * wHi

                    // Preserve neutral saturation control around luminance
                    let outLum = 0.2126 * r + 0.7152 * g + 0.0722 * b
                    r = min(max(outLum + (r - outLum) * satScale, 0.0), 1.0)
                    g = min(max(outLum + (g - outLum) * satScale, 0.0), 1.0)
                    b = min(max(outLum + (b - outLum) * satScale, 0.0), 1.0)

                    lines.append(String(format: "%.6f %.6f %.6f", r, g, b))
                }
            }
        }

        let cubeText = lines.joined(separator: "\n") + "\n"
        let outputDir = try studioOutputDirectory()
        let stem = safeStem(from: mediaFile.filename, fallback: "FilmLook")
        let destURL = outputDir.appending(path: "\(stem)_LUT_\(UUID().uuidString.prefix(5)).cube", directoryHint: .notDirectory)
        try Data(cubeText.utf8).write(to: destURL, options: .atomic)

        let summaryMD = """
        ### \(lookName)
        \(moodDesc)

        - **3D Lattice**: `17 × 17 × 17` (4,913 color nodes · Final Cut Pro / DaVinci Resolve / Lightroom)
        - **Black Lift**: `\(String(format: "%.1f%%", blackFloor * 100))` · **Gamma**: `\(String(format: "%.2f", gammaShift))` · **Chroma**: `\(String(format: "%.0f%%", satScale * 100))`

        \(tips.map { "- \($0)" }.joined(separator: "\n"))
        """
        onSubProgress?(1.0)
        return (
            output: makeOutputFile(url: destURL, filename: "\(stem)_ColorDNA.cube"),
            lookName: lookName,
            summaryMarkdown: summaryMD
        )
    }

    // MARK: - 183B. Apply 3D .cube LUT (or Transfer Reference Photo Color Look) via Metal CIColorCube

    static func applyColorLUT(
        _ files: [IntentFile],
        intensity: Double = 0.90,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, lookName: String) {
        let imageFiles = files.filter { StudioWorkspaceModel.isImageFile($0) }
        let lutFile = files.first { $0.filename.lowercased().hasSuffix(".cube") }
        guard let targetImageFile = imageFiles.first else {
            throw StudioUltraEngineError.unsupportedInput
        }
        onSubProgress?(0.15)

        let parsedLUT: StudioParsedCubeLUT
        if let lutFile {
            let matLUT = try materialize(lutFile, fallbackExtension: "cube")
            defer { if matLUT.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: matLUT.url) } }
            let loadedLUT: StudioParsedCubeLUT? = SecurityScopedResourceAccess.withAccess(to: matLUT.url) {
                StudioParsedCubeLUT.parse(url: matLUT.url)
            }
            guard let loaded = loadedLUT else {
                throw StudioUltraEngineError.invalidLUTFile
            }
            parsedLUT = loaded
        } else if imageFiles.count >= 2 {
            // Color-transfer mode: extract 3D LUT from reference photo #2 and grade photo #1!
            let extracted = try await extractCinematicLUT([imageFiles[1]], onSubProgress: { onSubProgress?(0.15 + $0 * 0.35) })
            defer { try? OutputPathUtilities.removeFileIfExists(at: extracted.output.url) }
            guard let loaded = StudioParsedCubeLUT.parse(url: extracted.output.url) else {
                throw StudioUltraEngineError.invalidLUTFile
            }
            parsedLUT = loaded
        } else {
            throw StudioUltraEngineError.invalidLUTFile
        }

        onSubProgress?(0.62)
        let matImg = try materialize(targetImageFile, fallbackExtension: "jpg")
        defer { if matImg.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: matImg.url) } }

        let ciContext = CIContext(options: [.useSoftwareRenderer: false])
        let loadedGradedCG: CGImage? = SecurityScopedResourceAccess.withAccess(to: matImg.url) {
            guard let rawCI = CIImage(contentsOf: matImg.url, options: [.applyOrientationProperty: true]) else { return nil }
            let graded = parsedLUT.apply(to: rawCI, intensity: intensity)
            return ciContext.createCGImage(graded, from: rawCI.extent)
        }
        guard let gradedCG = loadedGradedCG else {
            throw StudioUltraEngineError.lutExtractionFailed
        }

        onSubProgress?(0.88)
        let outputDir = try studioOutputDirectory()
        let stem = safeStem(from: targetImageFile.filename, fallback: "Graded")
        let destURL = outputDir.appending(path: "\(stem)_graded_\(UUID().uuidString.prefix(5)).jpg", directoryHint: .notDirectory)
        guard let dest = CGImageDestinationCreateWithURL(destURL as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw StudioUltraEngineError.lutExtractionFailed
        }
        CGImageDestinationAddImage(dest, gradedCG, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw StudioUltraEngineError.lutExtractionFailed
        }
        onSubProgress?(1.0)
        return (output: makeOutputFile(url: destURL, filename: "\(stem)_graded.jpg"), lookName: parsedLUT.title)
    }

    // MARK: - 184. Accelerate vDSP 32-Band FFT Beat-Synced Kinetic Audio Visualizer Video (.mp4)

    static func createBeatSyncedVisualizerVideo(
        _ files: [IntentFile],
        maxDurationSeconds: Double = 30.0,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, bpm: Int, headline: String) {
        guard let mediaFile = files.first(where: { StudioWorkspaceModel.isAudioFile($0) || StudioWorkspaceModel.isVideoFile($0) }) ?? files.first else {
            throw StudioUltraEngineError.unsupportedInput
        }
        onSubProgress?(0.08)
        let src = try materialize(mediaFile, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: mediaFile.filename, fallback: "Track")
        let beatProfile = await probeAudioBeatProfile(url: src.url)
        let detectedBPM = beatProfile.estimatedBPM

        // Read audio PCM & compute 32-band FFT magnitudes at 30fps via Accelerate/vDSP
        let fps = 30
        let fftSize = 1024
        let bandCount = 32

        let analysis: (duration: Double, frames: [[Float]], bassPulse: [Float])? = await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            let rawDur = (try? await asset.load(.duration)).map(CMTimeGetSeconds) ?? 0
            guard rawDur.isFinite, rawDur > 0.5 else { return nil }
            let clipDur = min(rawDur, maxDurationSeconds)
            guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
                  let reader = try? AVAssetReader(asset: asset) else { return nil }
            let sr = 22_050.0
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: sr,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
            guard reader.canAdd(output) else { return nil }
            reader.add(output)
            reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: clipDur, preferredTimescale: 600))
            guard reader.startReading() else { return nil }

            var pcm: [Float] = []
            pcm.reserveCapacity(Int(sr * (clipDur + 0.5)))
            while let sb = output.copyNextSampleBuffer() {
                if let block = CMSampleBufferGetDataBuffer(sb) {
                    let len = CMBlockBufferGetDataLength(block)
                    let count = len / MemoryLayout<Float>.size
                    var chunk = [Float](repeating: 0, count: count)
                    chunk.withUnsafeMutableBytes { ptr in
                        if let base = ptr.baseAddress {
                            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: len, destination: base)
                        }
                    }
                    pcm.append(contentsOf: chunk)
                }
            }
            reader.cancelReading()
            guard pcm.count >= fftSize else { return nil }

            let totalFrames = max(30, Int((clipDur * Double(fps)).rounded()))
            let log2n = vDSP_Length(log2(Double(fftSize)))
            guard let fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else { return nil }
            defer { vDSP_destroy_fftsetup(fftSetup) }

            var window = [Float](repeating: 0, count: fftSize)
            vDSP_hann_window(&window, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))

            let halfN = fftSize / 2
            var realBuf = [Float](repeating: 0, count: halfN)
            var imagBuf = [Float](repeating: 0, count: halfN)
            var mags = [Float](repeating: 0, count: halfN)
            var windowed = [Float](repeating: 0, count: fftSize)

            var allBandFrames: [[Float]] = []
            allBandFrames.reserveCapacity(totalFrames)
            var bassEnvelopes: [Float] = []
            bassEnvelopes.reserveCapacity(totalFrames)
            var prevBands = [Float](repeating: 0, count: bandCount)

            for f in 0..<totalFrames {
                let sampleStart = min(max(0, Int((Double(f) / Double(fps)) * sr)), pcm.count - fftSize)
                pcm.withUnsafeBufferPointer { buf in
                    guard let base = buf.baseAddress else { return }
                    vDSP_vmul(base.advanced(by: sampleStart), 1, window, 1, &windowed, 1, vDSP_Length(fftSize))
                }
                realBuf.withUnsafeMutableBufferPointer { rPtr in
                    imagBuf.withUnsafeMutableBufferPointer { iPtr in
                        var split = DSPSplitComplex(realp: rPtr.baseAddress!, imagp: iPtr.baseAddress!)
                        windowed.withUnsafeBufferPointer { wPtr in
                            wPtr.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: halfN) { cPtr in
                                vDSP_ctoz(cPtr, 2, &split, 1, vDSP_Length(halfN))
                            }
                        }
                        vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                        vDSP_zvmags(&split, 1, &mags, 1, vDSP_Length(halfN))
                    }
                }

                // Log-spaced 32 frequency bands from ~45Hz to ~9kHz with smooth temporal decay
                var frameBands = [Float](repeating: 0, count: bandCount)
                for b in 0..<bandCount {
                    let loFrac = pow(Double(b) / Double(bandCount), 1.85)
                    let hiFrac = pow(Double(b + 1) / Double(bandCount), 1.85)
                    let loBin = max(1, Int(loFrac * Double(halfN - 2)))
                    let hiBin = max(loBin + 1, min(halfN - 1, Int(hiFrac * Double(halfN - 1))))
                    var sum: Float = 0
                    for k in loBin..<hiBin { sum += sqrt(max(0, mags[k])) }
                    let avg = sum / Float(max(1, hiBin - loBin))
                    let normalized = min(1.0, log1p(avg * 0.42) / 3.4)
                    // Silky liquid smoothing (fast attack, smooth release)
                    let smoothed = normalized > prevBands[b]
                        ? (prevBands[b] * 0.30 + normalized * 0.70)
                        : (prevBands[b] * 0.74 + normalized * 0.26)
                    frameBands[b] = smoothed
                    prevBands[b] = smoothed
                }
                let bass = (frameBands[0] + frameBands[1] + frameBands[2] + frameBands[3]) * 0.25
                allBandFrames.append(frameBands)
                bassEnvelopes.append(bass)
            }
            return (clipDur, allBandFrames, bassEnvelopes)
        }

        guard let (clipDuration, bandFrames, bassEnvelopes) = analysis, !bandFrames.isEmpty else {
            throw StudioUltraEngineError.visualizerFailed
        }

        onSubProgress?(0.28)
        var headline = stem.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
        var moodBadge = detectedBPM > 0 ? "\(detectedBPM) BPM · SPECTRUM" : "LIQUID SPECTRUM"
        var palettePreset = "aurora"

        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            let langName = activeLocalizedLanguageName()
            let avgBass = bassEnvelopes.reduce(0, +) / Float(max(1, bassEnvelopes.count))
            let prompt = """
            Style a beat-synced music visualizer video strictly in \(langName).
            Track filename: \(stem)
            Estimated tempo: \(detectedBPM > 0 ? "\(detectedBPM) BPM" : "ambient/free tempo")
            Low-end energy: \(String(format: "%.2f", avgBass))
            """
            if let resp = try? await StudioOnDeviceModelProvider.makePermissiveLocalSession(
                instructions: "You are a motion graphics creative director writing strictly in \(langName)."
            ).respond(to: prompt, generating: GenerableBeatVisualizerStyle.self, options: GenerationOptions(samplingMode: .greedy)) {
                let h = resp.content.headline.trimmingCharacters(in: .whitespacesAndNewlines)
                let m = resp.content.moodBadge.trimmingCharacters(in: .whitespacesAndNewlines)
                if !h.isEmpty { headline = h }
                if !m.isEmpty { moodBadge = detectedBPM > 0 ? "\(detectedBPM) BPM · \(m)" : m }
                palettePreset = resp.content.palettePreset
            }
        }
        #endif

        let paletteColors: (c1: (CGFloat, CGFloat, CGFloat), c2: (CGFloat, CGFloat, CGFloat), bgTop: (CGFloat, CGFloat, CGFloat), bgBot: (CGFloat, CGFloat, CGFloat)) = {
            switch palettePreset {
            case "ember": return ((0.98, 0.44, 0.22), (0.94, 0.22, 0.48), (0.09, 0.04, 0.06), (0.04, 0.02, 0.04))
            case "cyber": return ((0.18, 0.86, 0.96), (0.64, 0.28, 0.98), (0.04, 0.05, 0.13), (0.02, 0.02, 0.07))
            case "emerald": return ((0.10, 0.86, 0.64), (0.14, 0.56, 0.96), (0.03, 0.09, 0.10), (0.02, 0.04, 0.06))
            case "sunset": return ((0.98, 0.62, 0.24), (0.86, 0.30, 0.66), (0.10, 0.05, 0.12), (0.04, 0.02, 0.06))
            default: return ((0.16, 0.60, 1.00), (0.04, 0.86, 0.78), (0.04, 0.06, 0.12), (0.02, 0.03, 0.07))
            }
        }()

        let outputDir = try studioOutputDirectory()
        let videoOnlyURL = outputDir.appending(path: "\(stem)_vis_vid_\(UUID().uuidString.prefix(5)).mp4", directoryHint: .notDirectory)
        defer { try? OutputPathUtilities.removeFileIfExists(at: videoOnlyURL) }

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
        guard writer.canAdd(writerInput) else { throw StudioUltraEngineError.visualizerFailed }
        writer.add(writerInput)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        let cs = CGColorSpaceCreateDeviceRGB()
        let totalFrames = bandFrames.count
        for f in 0..<totalFrames {
            try Task.checkCancellation()
            while !writerInput.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(4))
            }
            var pb: CVPixelBuffer?
            if let pool = adaptor.pixelBufferPool {
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
            } else {
                CVPixelBufferCreate(nil, side, side, kCVPixelFormatType_32BGRA, nil, &pb)
            }
            guard let pixelBuffer = pb else { continue }
            CVPixelBufferLockBaseAddress(pixelBuffer, [])
            if let base = CVPixelBufferGetBaseAddress(pixelBuffer),
               let ctx = CGContext(
                data: base, width: side, height: side, bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer), space: cs,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
               ) {
                let w = CGFloat(side), h = CGFloat(side)
                let bands = bandFrames[f]
                let bass = CGFloat(bassEnvelopes[f])
                let t = Double(f) / Double(fps)
                let progress = CGFloat(f) / CGFloat(max(totalFrames - 1, 1))

                // Deep obsidian gradient backdrop
                if let bg = CGGradient(
                    colorsSpace: cs,
                    colors: [
                        CGColor(red: paletteColors.bgTop.0, green: paletteColors.bgTop.1, blue: paletteColors.bgTop.2, alpha: 1),
                        CGColor(red: paletteColors.bgBot.0, green: paletteColors.bgBot.1, blue: paletteColors.bgBot.2, alpha: 1)
                    ] as CFArray,
                    locations: [0, 1]
                ) {
                    ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: h), end: CGPoint(x: w, y: 0), options: [])
                }

                // Beat-reactive dual aurora orbs
                let c1 = paletteColors.c1
                let c2 = paletteColors.c2
                let orbR1 = 360 + bass * 220
                let orbCenter1 = CGPoint(x: w * 0.5 + CGFloat(cos(t * 0.7)) * 130, y: h * 0.56 + CGFloat(sin(t * 0.9)) * 90)
                if let g1 = CGGradient(
                    colorsSpace: cs,
                    colors: [CGColor(red: c1.0, green: c1.1, blue: c1.2, alpha: 0.30 + bass * 0.28), CGColor(red: c1.0, green: c1.1, blue: c1.2, alpha: 0)] as CFArray,
                    locations: [0, 1]
                ) {
                    ctx.drawRadialGradient(g1, startCenter: orbCenter1, startRadius: 12, endCenter: orbCenter1, endRadius: orbR1, options: [])
                }
                let orbCenter2 = CGPoint(x: w * 0.5 - CGFloat(sin(t * 0.6)) * 140, y: h * 0.44 - CGFloat(cos(t * 0.8)) * 90)
                if let g2 = CGGradient(
                    colorsSpace: cs,
                    colors: [CGColor(red: c2.0, green: c2.1, blue: c2.2, alpha: 0.26 + bass * 0.26), CGColor(red: c2.0, green: c2.1, blue: c2.2, alpha: 0)] as CFArray,
                    locations: [0, 1]
                ) {
                    ctx.drawRadialGradient(g2, startCenter: orbCenter2, startRadius: 12, endCenter: orbCenter2, endRadius: 340 + bass * 190, options: [])
                }

                // Central Liquid Glass Radial 32-Band Kinetic Ring
                let center = CGPoint(x: w * 0.5, y: h * 0.55)
                let baseRadius: CGFloat = 175 + bass * 26
                ctx.setLineCap(.round)
                for b in 0..<bandCount {
                    let amp = CGFloat(bands[b])
                    let frac = CGFloat(b) / CGFloat(bandCount)
                    let angle = (frac * CGFloat.pi * 2.0) - CGFloat.pi * 0.5 + CGFloat(t * 0.14)
                    let barLen = 18 + amp * 168
                    let p0 = CGPoint(x: center.x + cos(angle) * baseRadius, y: center.y + sin(angle) * baseRadius)
                    let p1 = CGPoint(x: center.x + cos(angle) * (baseRadius + barLen), y: center.y + sin(angle) * (baseRadius + barLen))
                    let rr = c1.0 * (1 - frac) + c2.0 * frac
                    let gg = c1.1 * (1 - frac) + c2.1 * frac
                    let bb = c1.2 * (1 - frac) + c2.2 * frac
                    ctx.setStrokeColor(CGColor(red: rr, green: gg, blue: bb, alpha: 0.72 + amp * 0.28))
                    ctx.setLineWidth(11.0)
                    ctx.move(to: p0)
                    ctx.addLine(to: p1)
                    ctx.strokePath()
                }

                // Translucent core glass lens pulsing with bass
                let lensRect = CGRect(x: center.x - baseRadius + 14, y: center.y - baseRadius + 14, width: (baseRadius - 14) * 2, height: (baseRadius - 14) * 2)
                ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.065 + bass * 0.05))
                ctx.fillEllipse(in: lensRect)
                ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.28))
                ctx.setLineWidth(2.2)
                ctx.strokeEllipse(in: lensRect)

                // Typography + bottom Liquid Glass progress hairline
                drawCenteredText(moodBadge.uppercased(), in: ctx, y: 214, maxWidth: w - 160, fontSize: 22, bold: true, color: CGColor(red: c2.0, green: c2.1, blue: c2.2, alpha: 0.92))
                drawCenteredText(headline, in: ctx, y: 146, maxWidth: w - 140, fontSize: 48, bold: true, color: CGColor(red: 1, green: 1, blue: 1, alpha: 0.96))

                let barRect = CGRect(x: 130, y: 84, width: w - 260, height: 8)
                ctx.addPath(CGPath(roundedRect: barRect, cornerWidth: 4, cornerHeight: 4, transform: nil))
                ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.14))
                ctx.fillPath()
                let fillRect = CGRect(x: 130, y: 84, width: max(12, (w - 260) * progress), height: 8)
                ctx.addPath(CGPath(roundedRect: fillRect, cornerWidth: 4, cornerHeight: 4, transform: nil))
                ctx.setFillColor(CGColor(red: c1.0, green: c1.1, blue: c1.2, alpha: 0.95))
                ctx.fillPath()
            }
            CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
            adaptor.append(pixelBuffer, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps)))
            if f % 15 == 0 {
                let frac = Double(f) / Double(totalFrames)
                onSubProgress?(0.32 + 0.50 * frac)
            }
        }

        writerInput.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw StudioUltraEngineError.visualizerFailed
        }

        onSubProgress?(0.86)
        // Mux rendered visualizer video with original audio track
        let finalURL = outputDir.appending(path: "\(stem)_BeatVisualizer_\(UUID().uuidString.prefix(5)).mp4", directoryHint: .notDirectory)
        let muxed: Bool = await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let comp = AVMutableComposition()
            let vidAsset = AVURLAsset(url: videoOnlyURL)
            let audAsset = AVURLAsset(url: src.url)
            guard let vTrack = try? await vidAsset.loadTracks(withMediaType: .video).first,
                  let compV = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                return false
            }
            let targetRange = CMTimeRange(start: .zero, duration: CMTime(seconds: clipDuration, preferredTimescale: 600))
            try? compV.insertTimeRange(targetRange, of: vTrack, at: .zero)
            if let aTrack = try? await audAsset.loadTracks(withMediaType: .audio).first,
               let compA = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                try? compA.insertTimeRange(targetRange, of: aTrack, at: .zero)
            }
            guard let exporter = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else {
                return false
            }
            do {
                try await exporter.export(to: finalURL, as: .mp4)
                return true
            } catch {
                return false
            }
        }
        if !muxed {
            try FileManager.default.copyItem(at: videoOnlyURL, to: finalURL)
        }
        onSubProgress?(1.0)
        return (
            output: makeOutputFile(url: finalURL, filename: "\(stem)_BeatVisualizer.mp4"),
            bpm: detectedBPM,
            headline: headline
        )
    }

    // MARK: - 185. Interactive Visual Kanban & Action-Plan Sprint Board (.html)

    static func generateInteractiveKanbanHTML(
        _ files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, title: String, cardCount: Int) {
        onSubProgress?(0.14)
        let sourceText = await extractCombinedSourceText(from: files)
        guard !sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw StudioUltraEngineError.emptyContent
        }

        let stem = safeStem(from: files.first?.filename ?? "SprintBoard", fallback: "SprintBoard")
        let langName = activeLocalizedLanguageName()

        struct KanbanItem {
            let column: String
            let title: String
            let detail: String
            let priority: String
            let tag: String
        }

        var boardTitle = stem.replacingOccurrences(of: "_", with: " ")
        var summary = String(localized: "Action items, decisions, and risks extracted on-device.")
        var cards: [KanbanItem] = []

        onSubProgress?(0.32)
        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            let bounded = String(sourceText.prefix(5_000))
            let prompt = """
            Distill this document, meeting transcript, or note into an actionable Kanban board strictly in \(langName).
            Extract concrete next steps (todo), active workstreams (inProgress), key decisions (decisions), and risks/open questions (risks).

            \(bounded)
            """
            if let resp = try? await StudioOnDeviceModelProvider.makePermissiveLocalSession(
                instructions: "You are a technical program manager creating concise Kanban boards strictly in \(langName)."
            ).respond(to: prompt, generating: GenerableKanbanBoard.self, options: GenerationOptions(samplingMode: .greedy)) {
                let c = resp.content
                if !c.boardTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    boardTitle = c.boardTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if !c.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    summary = c.summary.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                cards = c.cards.map {
                    KanbanItem(
                        column: $0.column,
                        title: $0.title.trimmingCharacters(in: .whitespacesAndNewlines),
                        detail: $0.detail.trimmingCharacters(in: .whitespacesAndNewlines),
                        priority: $0.priority,
                        tag: $0.tag.trimmingCharacters(in: .whitespacesAndNewlines)
                    )
                }.filter { !$0.title.isEmpty }
            }
        }
        #endif

        // Deterministic fallback card extractor if AI unavailable
        if cards.isEmpty {
            let lines = sourceText.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-*•[]"))) }
                .filter { $0.count >= 10 && $0.count <= 180 }
            let cols = ["todo", "inProgress", "decisions", "risks"]
            for (idx, line) in lines.prefix(10).enumerated() {
                cards.append(KanbanItem(column: cols[idx % cols.count], title: String(line.prefix(72)), detail: line, priority: idx < 3 ? "high" : "medium", tag: "Studio"))
            }
        }

        onSubProgress?(0.76)
        let cardsJSON: String = {
            let encoded = cards.enumerated().map { idx, c -> String in
                "{\"id\":\(idx + 1),\"col\":\"\(jsEscape(c.column))\",\"title\":\"\(jsEscape(c.title))\",\"detail\":\"\(jsEscape(c.detail))\",\"priority\":\"\(jsEscape(c.priority))\",\"tag\":\"\(jsEscape(c.tag))\",\"done\":false}"
            }.joined(separator: ",")
            return "[\(encoded)]"
        }()

        let html = """
        <!DOCTYPE html>
        <html lang="\(htmlEscape(resolvedActiveAppLanguageCode()))">
        <head>
        <meta charset="UTF-8"/>
        <meta name="viewport" content="width=device-width,initial-scale=1"/>
        <meta name="theme-color" content="#3B82F6"/>
        <meta name="theme-color-secondary" content="#14B8A6"/>
        <title>\(htmlEscape(boardTitle))</title>
        <style>
        :root{color-scheme:light dark;--bg:#f4f7fc;--card:rgba(255,255,255,.78);--border:rgba(15,23,42,.09);--text:#0f172a;--muted:#64748b;--accent:#2563eb;--accent2:#0d9488;}
        @media(prefers-color-scheme:dark){:root{--bg:#090d16;--card:rgba(24,33,52,.72);--border:rgba(255,255,255,.11);--text:#f8fafc;--muted:#94a3b8;--accent:#60a5fa;--accent2:#2dd4bf;}}
        *{box-sizing:border-box}
        body{margin:0;font-family:-apple-system,BlinkMacSystemFont,"SF Pro Display",sans-serif;background:radial-gradient(circle at 12% 8%,rgba(59,130,246,.16),transparent 42%),radial-gradient(circle at 88% 92%,rgba(20,184,166,.15),transparent 42%),var(--bg);color:var(--text);padding:20px}
        .header{display:flex;flex-wrap:wrap;justify-content:space-between;align-items:center;gap:12px;margin-bottom:16px}
        h1{margin:0;font-size:1.35rem;letter-spacing:-.02em}
        .sub{margin:4px 0 0;color:var(--muted);font-size:.86rem}
        .controls{display:flex;gap:8px;flex-wrap:wrap;align-items:center}
        .pill{border:1px solid var(--border);background:var(--card);backdrop-filter:blur(16px);color:var(--text);padding:6px 12px;border-radius:999px;font-size:.76rem;font-weight:600;cursor:pointer;transition:.18s}
        .pill.active{background:linear-gradient(135deg,var(--accent),var(--accent2));color:#fff;border-color:transparent}
        .progress{height:5px;border-radius:99px;background:var(--border);overflow:hidden;margin-bottom:16px}
        .progress>div{height:100%;background:linear-gradient(90deg,var(--accent),var(--accent2));transition:width .28s ease}
        .grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(220px,1fr));gap:12px}
        .col{background:var(--card);border:1px solid var(--border);border-radius:18px;padding:12px;backdrop-filter:blur(18px)}
        .col-head{display:flex;justify-content:space-between;align-items:center;font-size:.8rem;font-weight:700;margin-bottom:10px;padding-bottom:8px;border-bottom:1px solid var(--border)}
        .badge{padding:2px 8px;border-radius:999px;font-size:.7rem;background:rgba(59,130,246,.14);color:var(--accent)}
        .card{background:rgba(255,255,255,.45);border:1px solid var(--border);border-radius:13px;padding:10px 11px;margin-bottom:8px;transition:.2s}
        @media(prefers-color-scheme:dark){.card{background:rgba(255,255,255,.04)}}
        .card.done{opacity:.54;text-decoration:line-through}
        .card-title{font-weight:600;font-size:.84rem;margin:0 0 4px}
        .card-detail{font-size:.76rem;color:var(--muted);margin:0 0 8px;line-height:1.45}
        .meta{display:flex;justify-content:space-between;align-items:center;gap:6px;flex-wrap:wrap}
        .tag{font-size:.68rem;font-weight:700;padding:2px 7px;border-radius:999px;background:rgba(148,163,184,.16);color:var(--muted)}
        .prio-high{background:rgba(239,68,68,.16);color:#ef4444}
        .prio-medium{background:rgba(245,158,11,.16);color:#f59e0b}
        .prio-low{background:rgba(16,185,129,.16);color:#10b981}
        .btn-mini{border:1px solid var(--border);background:transparent;color:var(--text);font-size:.68rem;padding:2px 7px;border-radius:999px;cursor:pointer}
        </style>
        </head>
        <body>
        <div class="header">
          <div>
            <h1>\(htmlEscape(boardTitle))</h1>
            <p class="sub">\(htmlEscape(summary))</p>
          </div>
          <div class="controls">
            <button class="pill active" onclick="setFilter('all',this)">All</button>
            <button class="pill" onclick="setFilter('high',this)">High Priority</button>
            <button class="pill" onclick="exportMD()">Copy Markdown</button>
          </div>
        </div>
        <div class="progress"><div id="bar" style="width:0%"></div></div>
        <div class="grid" id="board"></div>
        <script>
        const STORAGE_KEY="studio_kanban_\(abs(boardTitle.hashValue))";
        let filter="all";
        let cards=\(cardsJSON);
        try{const saved=localStorage.getItem(STORAGE_KEY);if(saved){const parsed=JSON.parse(saved);if(Array.isArray(parsed)&&parsed.length)cards=parsed;}}catch(e){}
        const cols=[
          {id:"todo",label:"To Do"},
          {id:"inProgress",label:"In Progress"},
          {id:"decisions",label:"Decisions"},
          {id:"risks",label:"Risks & Blockers"}
        ];
        function save(){try{localStorage.setItem(STORAGE_KEY,JSON.stringify(cards));}catch(e){}}
        function setFilter(f,el){filter=f;document.querySelectorAll('.controls .pill').forEach(b=>b.classList.remove('active'));if(el)el.classList.add('active');render();}
        function toggleDone(id){const c=cards.find(x=>x.id===id);if(c){c.done=!c.done;save();render();}}
        function advance(id){const c=cards.find(x=>x.id===id);if(!c)return;const order=["todo","inProgress","decisions","risks"];const i=order.indexOf(c.col);c.col=order[(i+1)%order.length];save();render();}
        function exportMD(){
          const md=cols.map(col=>{
            const items=cards.filter(c=>c.col===col.id).map(c=>`- [${c.done?'x':' '}] **${c.title}** (${c.priority}) — ${c.detail}`).join('\\n');
            return `## ${col.label}\\n${items||'- None'}`;
          }).join('\\n\\n');
          if(navigator.clipboard)navigator.clipboard.writeText(md);
        }
        function render(){
          const doneCount=cards.filter(c=>c.done).length;
          document.getElementById('bar').style.width=(cards.length?Math.round(doneCount*100/cards.length):0)+'%';
          const root=document.getElementById('board');
          root.innerHTML='';
          cols.forEach(col=>{
            const list=cards.filter(c=>c.col===col.id&&(filter==='all'||c.priority===filter));
            const el=document.createElement('div');el.className='col';
            el.innerHTML=`<div class="col-head"><span>${col.label}</span><span class="badge">${list.length}</span></div>`;
            list.forEach(c=>{
              const card=document.createElement('div');card.className='card'+(c.done?' done':'');
              card.innerHTML=`<div class="card-title">${c.title}</div><div class="card-detail">${c.detail}</div>
              <div class="meta"><div><span class="tag prio-${c.priority}">${c.priority}</span> <span class="tag">${c.tag}</span></div>
              <div><button class="btn-mini" onclick="toggleDone(${c.id})">${c.done?'Undo':'Done'}</button> <button class="btn-mini" onclick="advance(${c.id})">Move →</button></div></div>`;
              el.appendChild(card);
            });
            root.appendChild(el);
          });
        }
        render();
        </script>
        </body>
        </html>
        """

        let outputDir = try studioOutputDirectory()
        let destURL = outputDir.appending(path: "\(stem)_Kanban_\(UUID().uuidString.prefix(5)).html", directoryHint: .notDirectory)
        try Data(html.utf8).write(to: destURL, options: .atomic)
        onSubProgress?(1.0)
        return (
            output: makeOutputFile(url: destURL, filename: "\(stem)_ActionBoard.html"),
            title: boardTitle,
            cardCount: cards.count
        )
    }

    // MARK: - Shared Private Helpers

    private static func drawCenteredText(
        _ text: String,
        in ctx: CGContext,
        y: CGFloat,
        maxWidth: CGFloat,
        fontSize: CGFloat,
        bold: Bool,
        color: CGColor
    ) {
        let base = CTFontCreateWithName("HelveticaNeue" as CFString, fontSize, nil)
        let font = bold ? (CTFontCreateCopyWithSymbolicTraits(base, fontSize, nil, .boldTrait, .boldTrait) ?? base) : base
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
        ]
        var line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
        let bounds = CTLineGetBoundsWithOptions(line, [])
        if bounds.width > maxWidth, bounds.width > 1 {
            let scaledSize = max(16, fontSize * (maxWidth / bounds.width))
            let scaledBase = CTFontCreateWithName("HelveticaNeue" as CFString, scaledSize, nil)
            let scaledFont = bold ? (CTFontCreateCopyWithSymbolicTraits(scaledBase, scaledSize, nil, .boldTrait, .boldTrait) ?? scaledBase) : scaledBase
            let scaledAttrs: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): scaledFont,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
            ]
            line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: scaledAttrs))
        }
        let finalBounds = CTLineGetBoundsWithOptions(line, [])
        ctx.textPosition = CGPoint(x: (CGFloat(ctx.width) - finalBounds.width) * 0.5, y: y)
        CTLineDraw(line, ctx)
    }

    private static func extractCombinedSourceText(from files: [IntentFile]) async -> String {
        var chunks: [String] = []
        for file in files.prefix(4) {
            if StudioWorkspaceModel.isPDFFile(file) {
                if let text = try? await StudioAdvancedEngines.extractPDFText(file), !text.isEmpty {
                    chunks.append(text)
                }
            } else if StudioWorkspaceModel.isTextDocumentFile(file) {
                if let text = try? StudioAdvancedEngines.readTextFile(file), !text.isEmpty {
                    chunks.append(text)
                }
            } else if StudioWorkspaceModel.isImageFile(file) {
                if let res = try? await StudioModernAppleEngines.convertDocumentToMarkdown([file]), !res.markdown.isEmpty {
                    chunks.append(res.markdown)
                }
            } else if StudioWorkspaceModel.isAudioFile(file) || StudioWorkspaceModel.isVideoFile(file) {
                let tr = TranscribeMediaIntent()
                tr.inputFile = file
                if let res = try? await tr.perform(), let text = res.value, !text.isEmpty {
                    chunks.append(text)
                }
            }
        }
        return chunks.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func resolvedActiveAppLanguageCode() -> String {
        Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en"
    }

    private static func activeLocalizedLanguageName() -> String {
        let code = resolvedActiveAppLanguageCode()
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
        xmlEscape(s)
    }

    private static func jsEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "<", with: "\\u003c")
            .replacingOccurrences(of: ">", with: "\\u003e")
    }

    private static func studioOutputDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(path: "MyConverterStudioOutputs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func safeStem(from filename: String, fallback: String) -> String {
        let base = URL(filePath: filename).deletingPathExtension().lastPathComponent
        let clean = base.replacingOccurrences(of: #"[^A-Za-z0-9가-힣ぁ-ゔァ-ヴー一-龥_-]"#, with: "_", options: .regularExpression)
        return clean.isEmpty ? fallback : String(clean.prefix(40))
    }

    private static func makeOutputFile(url: URL, filename: String) -> StudioOutputFile {
        let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
        let ext = url.pathExtension.uppercased()
        return StudioOutputFile(url: url, filename: filename, sizeBytes: bytes, fileExtension: ext)
    }

    private static func materialize(_ file: IntentFile, fallbackExtension: String) throws -> (url: URL, ownsTemp: Bool) {
        if let existingURL = file.fileURL, FileManager.default.fileExists(atPath: existingURL.path(percentEncoded: false)) {
            return (existingURL, false)
        }
        let ext = URL(filePath: file.filename).pathExtension.isEmpty ? fallbackExtension : URL(filePath: file.filename).pathExtension
        let tempURL = FileManager.default.temporaryDirectory.appending(path: "StudioUltraIn_\(UUID().uuidString.prefix(8)).\(ext)", directoryHint: .notDirectory)
        try file.data.write(to: tempURL, options: .atomic)
        return (tempURL, true)
    }

    private static func loadOrientedCGImage(from url: URL, context: CIContext) -> CGImage? {
        guard let ciImage = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else { return nil }
        return context.createCGImage(ciImage, from: ciImage.extent)
    }
}
