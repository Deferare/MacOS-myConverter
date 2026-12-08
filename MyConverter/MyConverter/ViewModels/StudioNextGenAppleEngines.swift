import Accelerate
import AppIntents
import AVFoundation
import CoreGraphics
import CoreImage
import CoreLocation
import CoreText
import Foundation
import ImageIO
import NaturalLanguage
import PDFKit
import SceneKit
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

// MARK: - Next-Gen Studio Apple Framework Engines (3D AR USDZ, Two-Host AI Podcast, Geospatial GPX Atlas, Interactive Code Architecture, Visual/Spectral Probers)

nonisolated enum StudioNextGenEngineError: LocalizedError {
    case unsupportedInput
    case usdzExportFailed
    case noGPSCoordinatesFound
    case podcastSynthesisFailed
    case emptySourceCode

    var errorDescription: String? {
        switch self {
        case .unsupportedInput:
            String(localized: "Attach a supported file to run this Studio workflow.")
        case .usdzExportFailed:
            String(localized: "Could not export the 3D spatial USDZ model.")
        case .noGPSCoordinatesFound:
            String(localized: "No GPS location coordinates were found in the attached photos or videos.")
        case .podcastSynthesisFailed:
            String(localized: "Could not synthesize the two-host AI podcast audio.")
        case .emptySourceCode:
            String(localized: "No readable source code or technical specification was found.")
        }
    }
}

#if canImport(FoundationModels)
@Generable(description: "Minimalist engraved plaque metadata for a 3D spatial photo sculpture.")
fileprivate struct GenerableSpatialPlaque {
    @Guide(description: "Short evocative gallery title (2-5 words) matching the photo.")
    var title: String

    @Guide(description: "Concise subtitle or mood caption (3-7 words).")
    var subtitle: String
}

@Generable(description: "A single spoken turn in a lively two-host podcast conversation.")
fileprivate struct GenerablePodcastTurn {
    @Guide(description: "Speaker identifier: either 'A' (curious anchor) or 'B' (insightful analyst).", .anyOf(["A", "B"]))
    var speaker: String

    @Guide(description: "Natural conversational spoken line (1-2 crisp sentences, no markdown symbols, asterisks, or bullet characters).")
    var line: String
}

@Generable(description: "A natural, engaging two-host AI podcast episode summarizing a document or recording.")
fileprivate struct GenerableTwoHostPodcast {
    @Guide(description: "Catchy, concise podcast episode title.")
    var episodeTitle: String

    @Guide(description: "Short friendly first name for Host A (curious anchor) appropriate for the target language.")
    var hostAName: String

    @Guide(description: "Short friendly first name for Host B (insightful analyst) appropriate for the target language.")
    var hostBName: String

    @Guide(description: "8 to 11 alternating conversational turns between Host A and Host B covering the core insights clearly.")
    var turns: [GenerablePodcastTurn]

    @Guide(description: "3 concise key takeaways for the episode show notes.")
    var keyTakeaways: [String]
}

@Generable(description: "Concise travel narrative and stop labels for a GPS photo route.")
fileprivate struct GenerableGeoRouteNarrative {
    @Guide(description: "Evocative trip or route title (3-7 words).")
    var routeTitle: String

    @Guide(description: "Short one-sentence overview of the route.")
    var routeSummary: String

    @Guide(description: "Crisp stop names (2-5 words each) matching the chronological order of the provided stops.")
    var stopTitles: [String]
}

@Generable(description: "Architectural explanation for a source code file or technical spec.")
fileprivate struct GenerableCodeArchitectureInsight {
    @Guide(description: "Clear architectural title for this module or file.")
    var title: String

    @Guide(description: "High-level 2-sentence architectural summary of responsibilities and data flow.")
    var overview: String

    @Guide(description: "Architectural pattern or layer label (e.g. MVVM ViewModel, Async Actor Pipeline, UI Component, Data Engine).")
    var layerRole: String

    @Guide(description: "3 to 5 concise architectural strengths, key data flows, or potential edge-case review notes.")
    var reviewNotes: [String]
}
#endif

nonisolated enum StudioNextGenAppleEngines {

    // MARK: - Pre-Typing Intelligence Prober A: Fast Single-Frame Video Visual & QuickTime GPS Probe

    struct VideoVisualProbeSignals: Sendable {
        var hasTalkingFace: Bool = false
        var hasOnScreenText: Bool = false
        var sceneLabel: String? = nil
        var hasGPSLocation: Bool = false
    }

    /// Samples a single lightweight frame (~20% into the video, max 384px) and QuickTime metadata
    /// to detect talking-head portraits, screen recordings/slides, scenes, and GPS coordinates in < 80ms.
    static func probeVideoVisualAndGPSSignals(url: URL) async -> VideoVisualProbeSignals {
        await SecurityScopedResourceAccess.withAccess(to: url) {
            var signals = VideoVisualProbeSignals()
            let asset = AVURLAsset(url: url)

            // 1. Check QuickTime / Common ISO6709 GPS metadata
            if let commonMeta = try? await asset.load(.commonMetadata) {
                for item in commonMeta where item.commonKey == .commonKeyLocation {
                    if let locStr = try? await item.load(.stringValue), parseISO6709(locStr) != nil {
                        signals.hasGPSLocation = true
                        break
                    }
                }
            }
            if !signals.hasGPSLocation,
               let qtMeta = try? await asset.loadMetadata(for: .quickTimeMetadata) {
                for item in qtMeta where item.identifier == .quickTimeMetadataLocationISO6709 {
                    if let locStr = try? await item.load(.stringValue), parseISO6709(locStr) != nil {
                        signals.hasGPSLocation = true
                        break
                    }
                }
            }

            // 2. Sample a single representative frame for fast Vision analysis
            guard let dur = try? await asset.load(.duration) else { return signals }
            let sec = CMTimeGetSeconds(dur)
            let sampleSec = (sec.isFinite && sec > 0.5) ? min(max(sec * 0.20, 0.2), 12.0) : 0.1
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 384, height: 384)
            generator.requestedTimeToleranceBefore = CMTime(seconds: 0.6, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 0.6, preferredTimescale: 600)

            guard let cgImage = (try? await generator.image(at: CMTime(seconds: sampleSec, preferredTimescale: 600)))?.image else {
                return signals
            }

            async let faceProbe: Bool = {
                let faces = (try? await DetectFaceRectanglesRequest().perform(on: cgImage)) ?? []
                return !faces.isEmpty
            }()
            async let textProbe: Bool = {
                var req = RecognizeTextRequest()
                req.recognitionLevel = .fast
                guard let obs = try? await req.perform(on: cgImage), obs.count >= 2 else { return false }
                let chars = obs.compactMap { $0.topCandidates(1).first?.string.count }.reduce(0, +)
                return chars >= 22
            }()
            async let sceneProbe: String? = {
                guard let labels = try? await ClassifyImageRequest().perform(on: cgImage),
                      let top = labels.first(where: { $0.confidence >= 0.36 }) else { return nil }
                return top.identifier.replacingOccurrences(of: "_", with: " ")
            }()

            let (hasFace, hasText, scene) = await (faceProbe, textProbe, sceneProbe)
            signals.hasTalkingFace = hasFace
            signals.hasOnScreenText = hasText
            signals.sceneLabel = scene
            return signals
        }
    }

    // MARK: - Pre-Typing Intelligence Prober B: Accelerate Spectral Music-vs-Speech Differentiator

    struct AudioSpectralProfile: Sendable {
        var isLikelyMusicOrInstrumental: Bool = false
        var hasMultiSpeakerDynamics: Bool = false
    }

    /// Lightweight `Accelerate` (`vDSP`) acoustic texture analysis on the first ~10 seconds of audio:
    /// separates continuous harmonic music tracks (low pause ratio + stereo + steady energy) from
    /// natural spoken voice (frequent inter-syllable/phrase pauses + higher RMS modulation variance).
    static func probeAudioSpectralProfile(url: URL) async -> AudioSpectralProfile {
        await SecurityScopedResourceAccess.withAccess(to: url) {
            let asset = AVURLAsset(url: url)
            guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
                  let reader = try? AVAssetReader(asset: asset) else {
                return AudioSpectralProfile()
            }

            let descriptions = (try? await track.load(.formatDescriptions)) ?? []
            var channels = 2
            if let desc = descriptions.first,
               let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee {
                channels = Int(asbd.mChannelsPerFrame)
            }

            reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: 10.0, preferredTimescale: 600))
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
                AVSampleRateKey: 16_000,
                AVNumberOfChannelsKey: 1
            ]
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
            guard reader.canAdd(output) else { return AudioSpectralProfile() }
            reader.add(output)
            reader.startReading()

            var samples: [Float] = []
            samples.reserveCapacity(120_000)
            while let buffer = output.copyNextSampleBuffer() {
                if Task.isCancelled { break }
                guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
                let len = CMBlockBufferGetDataLength(block)
                let floatCount = len / MemoryLayout<Float>.size
                guard floatCount > 0 else { continue }
                var chunk = [Float](repeating: 0, count: floatCount)
                chunk.withUnsafeMutableBytes { raw in
                    if let base = raw.baseAddress {
                        _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: floatCount * MemoryLayout<Float>.size, destination: base)
                    }
                }
                samples.append(contentsOf: chunk)
                if samples.count >= 120_000 { break }
            }
            guard samples.count >= 16_000 else { return AudioSpectralProfile() }

            // Compute short-time RMS energy per 100ms frame (1,600 samples) using vDSP
            let frameSize = 1_600
            let frameCount = samples.count / frameSize
            var frameRMS: [Float] = []
            frameRMS.reserveCapacity(frameCount)
            var silentFrames = 0

            samples.withUnsafeBufferPointer { buf in
                guard let base = buf.baseAddress else { return }
                for f in 0..<frameCount {
                    var rms: Float = 0
                    vDSP_rmsqv(base.advanced(by: f * frameSize), 1, &rms, vDSP_Length(frameSize))
                    frameRMS.append(rms)
                    if rms < 0.018 { silentFrames += 1 }
                }
            }
            guard !frameRMS.isEmpty else { return AudioSpectralProfile() }

            var meanRMS: Float = 0
            vDSP_meanv(frameRMS, 1, &meanRMS, vDSP_Length(frameRMS.count))
            guard meanRMS > 0.008 else { return AudioSpectralProfile() }

            // Variance & coefficient of variation of frame RMS
            var sqDiffSum: Float = 0
            for r in frameRMS {
                let d = r - meanRMS
                sqDiffSum += d * d
            }
            let stdDev = sqrt(sqDiffSum / Float(frameRMS.count))
            let coeffVar = stdDev / max(meanRMS, 0.001)
            let silenceRatio = Float(silentFrames) / Float(frameRMS.count)

            // Music tracks typically have stereo channels, continuous dense energy (low silence ratio),
            // and lower envelope modulation variance compared to conversational speech.
            let isLikelyMusic = (channels >= 2 && silenceRatio < 0.09 && coeffVar < 0.52)
                || (silenceRatio < 0.04 && coeffVar < 0.40)

            // Multi-speaker / interview recordings exhibit distinct alternating RMS plateaus & regular pauses
            let hasMultiSpeaker = !isLikelyMusic && silenceRatio >= 0.14 && silenceRatio <= 0.55 && coeffVar >= 0.62

            return AudioSpectralProfile(
                isLikelyMusicOrInstrumental: isLikelyMusic,
                hasMultiSpeakerDynamics: hasMultiSpeaker
            )
        }
    }

    // MARK: - 177. Vision Foreground Mask + CoreImage + SceneKit -> True 3D AR Spatial Diorama (.usdz)

    /// Separates the photo's foreground subject with Vision, composes a multi-layered PBR 3D spatial
    /// gallery diorama in `SceneKit` (anodized brushed titanium chassis, recessed depth backdrop,
    /// floating alpha cutout subject plane, subtle shadow layer, and engraved caption bezel), and
    /// exports a genuine universal `.usdz` 3D / AR Quick Look file.
    static func generateSpatial3DUSDZ(
        _ files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, title: String, hasSeparatedSubject: Bool) {
        guard let first = files.first else { throw StudioNextGenEngineError.unsupportedInput }
        let (url, ownsTemp) = try materialize(first, fallbackExtension: "png")
        defer { if ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: url) } }
        let stem = safeStem(from: first.filename, fallback: "SpatialDiorama")
        onSubProgress?(0.10)

        let ciContext = CIContext(options: [.useSoftwareRenderer: false])
        guard let orientedCG = SecurityScopedResourceAccess.withAccess(to: url, operation: {
            loadOrientedCGImage(from: url, context: ciContext)
        }) else {
            throw StudioNextGenEngineError.unsupportedInput
        }

        // Extract optional EXIF metadata for the engraved metallic plaque
        let exifSubtitle: String? = SecurityScopedResourceAccess.withAccess(to: url) {
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
                  let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] else { return nil }
            var bits: [String] = []
            if let lens = exif[kCGImagePropertyExifLensModel] as? String, !lens.isEmpty {
                bits.append(lens)
            }
            if let fNum = exif[kCGImagePropertyExifFNumber] as? Double {
                bits.append(String(format: "f/%.1f", fNum))
            }
            if let isoArr = exif[kCGImagePropertyExifISOSpeedRatings] as? [Int], let iso = isoArr.first {
                bits.append("ISO \(iso)")
            }
            return bits.isEmpty ? nil : bits.prefix(3).joined(separator: " · ")
        }
        onSubProgress?(0.22)

        // Downscale to crisp 1024px max side for fast, high-res AR textures
        let maxSide: CGFloat = 1024
        let srcW = CGFloat(orientedCG.width)
        let srcH = CGFloat(orientedCG.height)
        let scaleFactor = min(1.0, maxSide / max(srcW, srcH))
        let baseCI = CIImage(cgImage: orientedCG).transformed(by: CGAffineTransform(scaleX: scaleFactor, y: scaleFactor))
        let extent = baseCI.extent.integral
        guard let baseCG = ciContext.createCGImage(baseCI, from: extent) else {
            throw StudioNextGenEngineError.usdzExportFailed
        }

        // Vision foreground subject isolation + subtle background depth bokeh
        var foregroundCutoutCG: CGImage? = nil
        var backdropCG: CGImage = baseCG
        var sceneLabel = ""

        let handler = VNImageRequestHandler(cgImage: baseCG, options: [:])
        let maskReq = VNGenerateForegroundInstanceMaskRequest()
        try? handler.perform([maskReq])
        if let obs = maskReq.results?.first, !obs.allInstances.isEmpty,
           let maskPixelBuf = try? obs.generateScaledMaskForImage(forInstances: obs.allInstances, from: handler) {
            let maskCI = CIImage(cvPixelBuffer: maskPixelBuf)
            let sx = extent.width / max(maskCI.extent.width, 1)
            let sy = extent.height / max(maskCI.extent.height, 1)
            let scaledMask = maskCI.transformed(by: CGAffineTransform(scaleX: sx, y: sy))

            let clearBg = CIImage(color: .clear).cropped(to: extent)
            if let blend = CIFilter(name: "CIBlendWithMask") {
                blend.setValue(baseCI, forKey: kCIInputImageKey)
                blend.setValue(clearBg, forKey: kCIInputBackgroundImageKey)
                blend.setValue(scaledMask, forKey: kCIInputMaskImageKey)
                if let out = blend.outputImage,
                   let fg = ciContext.createCGImage(out, from: extent) {
                    foregroundCutoutCG = fg
                }
            }

            // Soft cinematic depth blur on the recessed background plane
            let blurred = baseCI
                .clampedToExtent()
                .applyingGaussianBlur(sigma: 8.5)
                .cropped(to: extent)
            if let bg = ciContext.createCGImage(blurred, from: extent) {
                backdropCG = bg
            }
        }
        onSubProgress?(0.48)

        if let labels = try? await ClassifyImageRequest().perform(on: baseCG) {
            sceneLabel = labels.prefix(3).filter { $0.confidence >= 0.25 }
                .map { $0.identifier.replacingOccurrences(of: "_", with: " ") }
                .joined(separator: ", ")
        }

        var plaqueTitle = stem.replacingOccurrences(of: "_", with: " ")
        var plaqueSub = exifSubtitle ?? "MyConverter Spatial Studio"

        #if canImport(FoundationModels)
        if SystemLanguageModel.default.availability == .available {
            let langName = activeLocalizedLanguageName()
            let prompt = """
            Write an evocative minimalist museum plaque title and subtitle for a 3D AR spatial photo sculpture.
            Detected scene tags: \(sceneLabel.isEmpty ? "photograph" : sceneLabel).
            Camera detail: \(exifSubtitle ?? "Studio Capture").
            Write strictly in \(langName).
            """
            if let resp = try? await StudioOnDeviceModelProvider.makePermissiveLocalSession().respond(to: prompt, generating: GenerableSpatialPlaque.self) {
                let t = resp.content.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let s = resp.content.subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { plaqueTitle = t }
                if !s.isEmpty { plaqueSub = exifSubtitle ?? s }
            }
        }
        #endif
        onSubProgress?(0.68)

        // Build physically-based 3D Gallery Glass Spatial Diorama in SceneKit
        let aspect = max(0.55, min(1.85, Double(extent.width) / max(Double(extent.height), 1.0)))
        let photoHeight: CGFloat = aspect >= 1.0 ? 0.34 : 0.42
        let photoWidth: CGFloat = photoHeight * CGFloat(aspect)
        let borderPad: CGFloat = 0.026
        let bottomPlaqueHeight: CGFloat = 0.056
        let frameWidth = photoWidth + borderPad * 2
        let frameHeight = photoHeight + borderPad + bottomPlaqueHeight + 0.016
        let frameDepth: CGFloat = 0.028

        let scene = SCNScene()
        let rootDiorama = SCNNode()
        rootDiorama.name = "SpatialDiorama"

        // 1. Brushed Anodized Titanium / Deep Slate Metallic Chassis
        let chassisGeo = SCNBox(width: frameWidth, height: frameHeight, length: frameDepth, chamferRadius: 0.008)
        let chassisMat = SCNMaterial()
        chassisMat.lightingModel = .physicallyBased
        chassisMat.diffuse.contents = platformColor(r: 0.14, g: 0.16, b: 0.21, a: 1.0)
        chassisMat.metalness.contents = NSNumber(value: 0.78)
        chassisMat.roughness.contents = NSNumber(value: 0.28)
        chassisGeo.materials = [chassisMat]
        let chassisNode = SCNNode(geometry: chassisGeo)
        chassisNode.position = SCNVector3(0, 0, -frameDepth * 0.5)
        rootDiorama.addChildNode(chassisNode)

        // Subtle luminous accent edge rim behind the frame
        let rimGeo = SCNBox(width: frameWidth + 0.005, height: frameHeight + 0.005, length: 0.006, chamferRadius: 0.004)
        let rimMat = SCNMaterial()
        rimMat.lightingModel = .physicallyBased
        rimMat.diffuse.contents = platformColor(r: 0.36, g: 0.58, b: 0.98, a: 1.0)
        rimMat.metalness.contents = NSNumber(value: 0.65)
        rimMat.roughness.contents = NSNumber(value: 0.18)
        rimGeo.materials = [rimMat]
        let rimNode = SCNNode(geometry: rimGeo)
        rimNode.position = SCNVector3(0, 0, -frameDepth * 0.52)
        rootDiorama.addChildNode(rimNode)

        // Vertical offset so the photo sits cleanly above the engraved caption plaque
        let photoCenterY = Float((bottomPlaqueHeight - borderPad) * 0.5)

        // 2. Recessed Background Photo Plane
        let bgPlane = SCNPlane(width: photoWidth, height: photoHeight)
        bgPlane.cornerRadius = 0.010
        let bgMat = SCNMaterial()
        bgMat.lightingModel = .physicallyBased
        bgMat.diffuse.contents = platformImage(from: backdropCG)
        bgMat.roughness.contents = NSNumber(value: 0.42)
        bgMat.metalness.contents = NSNumber(value: 0.04)
        bgPlane.materials = [bgMat]
        let bgNode = SCNNode(geometry: bgPlane)
        bgNode.position = SCNVector3(0, photoCenterY, 0.002)
        rootDiorama.addChildNode(bgNode)

        // 3. Floating Pop-Out Foreground Subject Layer (True Spatial Parallax Depth!)
        if let fgCG = foregroundCutoutCG {
            let fgScale: CGFloat = 1.03
            let fgPlane = SCNPlane(width: photoWidth * fgScale, height: photoHeight * fgScale)
            let fgImg = platformImage(from: fgCG)
            let fgMat = SCNMaterial()
            fgMat.lightingModel = .physicallyBased
            fgMat.diffuse.contents = fgImg
            fgMat.transparent.contents = fgImg
            fgMat.transparencyMode = .aOne
            fgMat.roughness.contents = NSNumber(value: 0.30)
            fgMat.metalness.contents = NSNumber(value: 0.02)
            fgMat.writesToDepthBuffer = true
            fgMat.readsFromDepthBuffer = true
            fgPlane.materials = [fgMat]

            let fgNode = SCNNode(geometry: fgPlane)
            fgNode.position = SCNVector3(0, photoCenterY, 0.026)
            rootDiorama.addChildNode(fgNode)
        }

        // 4. Engraved Minimalist Gallery Caption Plaque
        if let plaqueCG = renderPlaqueTexture(title: plaqueTitle, subtitle: plaqueSub) {
            let plaquePlane = SCNPlane(width: photoWidth * 0.94, height: bottomPlaqueHeight * 0.72)
            plaquePlane.cornerRadius = 0.005
            let plaqueMat = SCNMaterial()
            plaqueMat.lightingModel = .physicallyBased
            plaqueMat.diffuse.contents = platformImage(from: plaqueCG)
            plaqueMat.roughness.contents = NSNumber(value: 0.35)
            plaqueMat.metalness.contents = NSNumber(value: 0.15)
            plaquePlane.materials = [plaqueMat]
            let plaqueNode = SCNNode(geometry: plaquePlane)
            let plaqueY = Float(-frameHeight * 0.5 + bottomPlaqueHeight * 0.56)
            plaqueNode.position = SCNVector3(0, plaqueY, 0.003)
            rootDiorama.addChildNode(plaqueNode)
        }

        // 5. Sleek Sculpted Pedestal Base
        let standWidth = frameWidth * 0.62
        let standGeo = SCNBox(width: standWidth, height: 0.014, length: 0.088, chamferRadius: 0.005)
        let standMat = SCNMaterial()
        standMat.lightingModel = .physicallyBased
        standMat.diffuse.contents = platformColor(r: 0.18, g: 0.20, b: 0.25, a: 1.0)
        standMat.metalness.contents = NSNumber(value: 0.85)
        standMat.roughness.contents = NSNumber(value: 0.22)
        standGeo.materials = [standMat]
        let standNode = SCNNode(geometry: standGeo)
        standNode.position = SCNVector3(0, Float(-frameHeight * 0.5 - 0.007), 0.0)
        rootDiorama.addChildNode(standNode)

        // Position diorama so its base rests cleanly on y = 0 for AR Quick Look tabletop placement!
        rootDiorama.position = SCNVector3(0, Float(frameHeight * 0.5 + 0.014), 0)
        scene.rootNode.addChildNode(rootDiorama)
        onSubProgress?(0.84)

        let outDir = try studioOutputDirectory()
        let outFilename = "\(stem)_Spatial3D.usdz"
        let outURL = outDir.appending(path: "\(stem)_Spatial3D_\(UUID().uuidString.prefix(5)).usdz", directoryHint: .notDirectory)
        let ok = scene.write(to: outURL, options: nil, delegate: nil, progressHandler: nil)
        guard ok, FileManager.default.fileExists(atPath: outURL.path) else {
            throw StudioNextGenEngineError.usdzExportFailed
        }
        onSubProgress?(1.0)

        return (
            output: makeOutputFile(url: outURL, filename: outFilename),
            title: plaqueTitle,
            hasSeparatedSubject: foregroundCutoutCG != nil
        )
    }

    private static func renderPlaqueTexture(title: String, subtitle: String) -> CGImage? {
        let w = 960
        let h = 140
        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        // Deep liquid-slate metallic plaque background
        let colors = [
            CGColor(red: 0.11, green: 0.13, blue: 0.18, alpha: 1.0),
            CGColor(red: 0.07, green: 0.09, blue: 0.13, alpha: 1.0)
        ] as CFArray
        if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
            ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: CGFloat(h)), end: CGPoint(x: CGFloat(w), y: 0), options: [])
        }

        // Subtle luminous top hairline
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.18))
        ctx.fill(CGRect(x: 24, y: h - 3, width: w - 48, height: 2))

        func drawLine(_ text: String, fontSize: CGFloat, weight: CTFontSymbolicTraits, color: CGColor, y: CGFloat) {
            let baseFont = CTFontCreateWithName("HelveticaNeue" as CFString, fontSize, nil)
            let font = CTFontCreateCopyWithSymbolicTraits(baseFont, fontSize, nil, weight, weight) ?? baseFont
            let attrs: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
            ]
            let attrStr = NSAttributedString(string: text, attributes: attrs)
            let line = CTLineCreateWithAttributedString(attrStr)
            let bounds = CTLineGetBoundsWithOptions(line, [])
            let x = max(32, (CGFloat(w) - bounds.width) * 0.5)
            ctx.textPosition = CGPoint(x: x, y: y)
            CTLineDraw(line, ctx)
        }

        drawLine(String(title.prefix(46)), fontSize: 38, weight: .boldTrait, color: CGColor(red: 0.96, green: 0.97, blue: 1.0, alpha: 0.96), y: 74)
        drawLine(String(subtitle.prefix(64)), fontSize: 23, weight: [], color: CGColor(red: 0.68, green: 0.76, blue: 0.90, alpha: 0.85), y: 30)
        return ctx.makeImage()
    }

    // MARK: - 178. Two-Host AI Podcast Dialogue Studio (.m4a + Timestamped Speaker Script)

    /// Transforms any PDF, document, scanned image, subtitle file, or media recording into a lively,
    /// natural two-host conversational AI podcast (`.m4a`) with contrasting on-device neural voices,
    /// DSP-synthesized Liquid Glass intro/outro harmonic chime, and an exact timestamped speaker transcript.
    static func generateTwoHostAIPodcast(
        _ files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, title: String, transcriptMarkdown: String, turnCount: Int) {
        guard let first = files.first else { throw StudioNextGenEngineError.unsupportedInput }
        let stem = safeStem(from: first.filename, fallback: "StudioPodcast")
        onSubProgress?(0.08)

        let sourceText = await extractCombinedSourceText(from: files)
        guard !sourceText.isEmpty else { throw StudioModernAppleEngineError.emptyDocument }
        onSubProgress?(0.24)

        let targetLangCode = resolvedActiveAppLanguageCode()
        let langName = Locale(identifier: "en").localizedString(forIdentifier: targetLangCode) ?? "English"

        var episodeTitle = "\(stem) — Studio Podcast"
        var hostA = defaultHostNames(for: targetLangCode).0
        var hostB = defaultHostNames(for: targetLangCode).1
        var dialogueTurns: [(speaker: String, name: String, line: String)] = []
        var takeaways: [String] = []

        #if canImport(FoundationModels)
        if SystemLanguageModel.default.availability == .available {
            let prompt = """
            Transform the source material below into an engaging, warm, insightful two-host podcast discussion between Host A (curious anchor) and Host B (sharp analyst).
            Rules:
            - Write strictly in natural \(langName).
            - Alternate naturally between speaker A and speaker B for 8 to 10 crisp turns.
            - Write purely for spoken voice: NO markdown symbols, NO asterisks, NO bullet characters, NO raw URLs.
            - Keep each turn punchy (1-2 clear sentences) so listeners stay captivated.

            Source content:
            \(String(sourceText.prefix(4600)))
            """
            if let resp = try? await StudioOnDeviceModelProvider.makePermissiveLocalSession().respond(to: prompt, generating: GenerableTwoHostPodcast.self) {
                let g = resp.content
                if !g.episodeTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    episodeTitle = g.episodeTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                let cleanA = g.hostAName.trimmingCharacters(in: .whitespacesAndNewlines)
                let cleanB = g.hostBName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleanA.isEmpty { hostA = cleanA }
                if !cleanB.isEmpty { hostB = cleanB }
                for t in g.turns {
                    let cleanLine = sanitizeForSpeech(t.line)
                    guard !cleanLine.isEmpty else { continue }
                    let isA = t.speaker.uppercased() != "B"
                    dialogueTurns.append((isA ? "A" : "B", isA ? hostA : hostB, cleanLine))
                }
                takeaways = g.keyTakeaways
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
            }
        }
        #endif

        // Deterministic multi-turn fallback when FoundationModels is unavailable
        if dialogueTurns.count < 2 {
            let sentences = sourceText
                .replacingOccurrences(of: "\n", with: " ")
                .components(separatedBy: CharacterSet(charactersIn: ".!?。"))
                .map { sanitizeForSpeech($0) }
                .filter { $0.count >= 16 }
            let picked = Array(sentences.prefix(8))
            guard !picked.isEmpty else { throw StudioNextGenEngineError.podcastSynthesisFailed }
            for (idx, sent) in picked.enumerated() {
                let isA = idx.isMultiple(of: 2)
                dialogueTurns.append((isA ? "A" : "B", isA ? hostA : hostB, sent))
            }
        }
        onSubProgress?(0.45)

        // Pick two contrasting neural voices for Host A and Host B
        let voicePair = selectContrastingVoices(forLanguageCode: targetLangCode)
        let stagingDir = URL.temporaryDirectory.appending(path: "StudioPodcast_\(UUID().uuidString.prefix(6))", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: stagingDir) }

        // Synthesize warm Liquid Glass harmonic chime (1.1s intro + 1.1s outro)
        let chimeURL = stagingDir.appending(path: "chime.caf")
        let hasChime = synthesizeHarmonicChimeCAF(to: chimeURL, durationSeconds: 1.15)

        // Synthesize each speaker turn cleanly into temporary CAF segments
        var turnClips: [(speakerName: String, line: String, url: URL, duration: Double)] = []
        for (idx, turn) in dialogueTurns.enumerated() {
            try Task.checkCancellation()
            let segURL = stagingDir.appending(path: "turn_\(idx).caf")
            let isA = turn.speaker == "A"
            let voice = isA ? voicePair.hostA : voicePair.hostB
            let pitch: Float = isA ? voicePair.pitchA : voicePair.pitchB
            let rate: Float = isA ? 0.51 : 0.50
            try await synthesizeUtteranceToCAF(
                text: turn.line,
                voice: voice,
                languageFallback: targetLangCode,
                pitch: pitch,
                rate: rate,
                destinationURL: segURL
            )
            let dur = await loadAudioDurationSeconds(url: segURL)
            if dur > 0.08 {
                turnClips.append((turn.name, turn.line, segURL, dur))
            }
            let frac = 0.45 + 0.38 * (Double(idx + 1) / Double(max(dialogueTurns.count, 1)))
            onSubProgress?(frac)
        }
        guard !turnClips.isEmpty else { throw StudioNextGenEngineError.podcastSynthesisFailed }

        // Assemble multi-turn studio composition with exact conversational pacing + chapter timestamps
        let composition = AVMutableComposition()
        guard let audioTrack = composition.addMutableTrack(
            withMediaType: .audio,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw StudioNextGenEngineError.podcastSynthesisFailed
        }

        var cursor = CMTime.zero
        if hasChime {
            let chimeAsset = AVURLAsset(url: chimeURL)
            if let track = try? await chimeAsset.loadTracks(withMediaType: .audio).first,
               let dur = try? await chimeAsset.load(.duration) {
                try? audioTrack.insertTimeRange(CMTimeRange(start: .zero, duration: dur), of: track, at: cursor)
                cursor = CMTimeAdd(cursor, CMTime(seconds: max(0.75, CMTimeGetSeconds(dur) - 0.15), preferredTimescale: 600))
            }
        }

        var timedTranscriptLines: [String] = []
        for (idx, clip) in turnClips.enumerated() {
            let startSec = max(0, CMTimeGetSeconds(cursor))
            timedTranscriptLines.append("\(formatTimestamp(startSec)) **\(clip.speakerName)**: \(clip.line)")

            let segAsset = AVURLAsset(url: clip.url)
            if let track = try? await segAsset.loadTracks(withMediaType: .audio).first,
               let dur = try? await segAsset.load(.duration) {
                try? audioTrack.insertTimeRange(CMTimeRange(start: .zero, duration: dur), of: track, at: cursor)
                let pauseGap: Double = idx + 1 < turnClips.count ? 0.26 : 0.35
                cursor = CMTimeAdd(cursor, CMTime(seconds: CMTimeGetSeconds(dur) + pauseGap, preferredTimescale: 600))
            }
        }

        if hasChime {
            let chimeAsset = AVURLAsset(url: chimeURL)
            if let track = try? await chimeAsset.loadTracks(withMediaType: .audio).first,
               let dur = try? await chimeAsset.load(.duration) {
                try? audioTrack.insertTimeRange(CMTimeRange(start: .zero, duration: dur), of: track, at: cursor)
            }
        }
        onSubProgress?(0.88)

        let outDir = try studioOutputDirectory()
        let outFilename = "\(stem)_Podcast.m4a"
        let outURL = outDir.appending(path: "\(stem)_Podcast_\(UUID().uuidString.prefix(5)).m4a", directoryHint: .notDirectory)
        guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetAppleM4A) else {
            throw StudioNextGenEngineError.podcastSynthesisFailed
        }
        try await exporter.export(to: outURL, as: .m4a)
        onSubProgress?(1.0)

        var md: [String] = ["# \(episodeTitle)"]
        if !takeaways.isEmpty {
            md.append("## \(String(localized: "Key Takeaways"))")
            for item in takeaways { md.append("- \(item)") }
        }
        md.append("## \(String(localized: "Podcast Dialogue"))")
        md.append(timedTranscriptLines.joined(separator: "\n"))

        return (
            output: makeOutputFile(url: outURL, filename: outFilename),
            title: episodeTitle,
            transcriptMarkdown: md.joined(separator: "\n\n"),
            turnCount: turnClips.count
        )
    }

    private static func defaultHostNames(for langCode: String) -> (String, String) {
        let lower = langCode.lowercased()
        if lower.hasPrefix("ko") { return ("민아", "지훈") }
        if lower.hasPrefix("ja") { return ("ハルカ", "ケンジ") }
        if lower.hasPrefix("zh") { return ("晓晴", "明远") }
        if lower.hasPrefix("de") { return ("Clara", "Lukas") }
        if lower.hasPrefix("es") { return ("Sofía", "Mateo") }
        if lower.hasPrefix("fr") { return ("Camille", "Lucas") }
        if lower.hasPrefix("it") { return ("Giulia", "Marco") }
        if lower.hasPrefix("pt") { return ("Helena", "Lucas") }
        return ("Maya", "Liam")
    }

    private static func selectContrastingVoices(forLanguageCode code: String) -> (hostA: AVSpeechSynthesisVoice?, hostB: AVSpeechSynthesisVoice?, pitchA: Float, pitchB: Float) {
        let prefix = code.lowercased().split(separator: "-").first.map(String.init) ?? "en"
        let all = AVSpeechSynthesisVoice.speechVoices()
        let matching = all.filter { $0.language.lowercased().hasPrefix(prefix) }
            .sorted { lhs, rhs in
                if lhs.quality.rawValue != rhs.quality.rawValue {
                    return lhs.quality.rawValue > rhs.quality.rawValue
                }
                return lhs.name < rhs.name
            }

        guard !matching.isEmpty else {
            let fallback = AVSpeechSynthesisVoice(language: code)
            return (fallback, fallback, 1.05, 0.90)
        }

        let female = matching.first(where: { $0.gender == .female })
        let male = matching.first(where: { $0.gender == .male })
        if let f = female, let m = male, f.identifier != m.identifier {
            return (f, m, 1.02, 0.98)
        }
        if matching.count >= 2 {
            return (matching[0], matching[1], 1.04, 0.94)
        }
        return (matching[0], matching[0], 1.08, 0.88)
    }

    private static func synthesizeUtteranceToCAF(
        text: String,
        voice: AVSpeechSynthesisVoice?,
        languageFallback: String,
        pitch: Float,
        rate: Float,
        destinationURL: URL
    ) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            final class WriteBox: @unchecked Sendable {
                let lock = NSLock()
                var file: AVAudioFile?
                var finished = false
                var synth: AVSpeechSynthesizer?
            }
            let box = WriteBox()
            let synth = AVSpeechSynthesizer()
            box.synth = synth

            let utterance = AVSpeechUtterance(string: text)
            utterance.voice = voice ?? AVSpeechSynthesisVoice(language: languageFallback)
            utterance.pitchMultiplier = max(0.7, min(pitch, 1.4))
            utterance.rate = max(AVSpeechUtteranceMinimumSpeechRate, min(rate, AVSpeechUtteranceMaximumSpeechRate))

            synth.write(utterance) { buffer in
                box.lock.lock()
                defer { box.lock.unlock() }
                guard !box.finished else { return }

                guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else {
                    box.finished = true
                    box.file = nil
                    box.synth = nil
                    continuation.resume(returning: ())
                    return
                }
                do {
                    if box.file == nil {
                        box.file = try AVAudioFile(
                            forWriting: destinationURL,
                            settings: pcm.format.settings,
                            commonFormat: pcm.format.commonFormat,
                            interleaved: pcm.format.isInterleaved
                        )
                    }
                    try box.file?.write(from: pcm)
                } catch {
                    box.finished = true
                    box.file = nil
                    box.synth = nil
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// Pure DSP warm major-9th Liquid Glass intro/outro harmonic chime (zero external assets).
    private static func synthesizeHarmonicChimeCAF(to url: URL, durationSeconds: Double) -> Bool {
        let sampleRate: Double = 44_100
        let frameCount = AVAudioFrameCount(sampleRate * durationSeconds)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else {
            return false
        }
        buffer.frameLength = frameCount
        guard let left = buffer.floatChannelData?[0], let right = buffer.floatChannelData?[1] else {
            return false
        }

        // Warm Cmaj9 shimmer arpeggio (C4, E4, G4, B4, D5)
        let notes: [(freq: Double, onset: Double, gain: Double)] = [
            (261.63, 0.00, 0.14),
            (329.63, 0.08, 0.11),
            (392.00, 0.16, 0.10),
            (493.88, 0.24, 0.08),
            (587.33, 0.32, 0.06)
        ]

        for i in 0..<Int(frameCount) {
            let t = Double(i) / sampleRate
            var sampleL: Double = 0
            var sampleR: Double = 0
            for (idx, note) in notes.enumerated() {
                let dt = t - note.onset
                guard dt >= 0 else { continue }
                let attack = min(1.0, dt / 0.025)
                let decay = exp(-dt * 3.4)
                let env = attack * decay
                let fundamental = sin(2.0 * .pi * note.freq * dt)
                let overtone = 0.22 * sin(2.0 * .pi * (note.freq * 2.0) * dt)
                let val = (fundamental + overtone) * note.gain * env
                let pan = Double(idx) / Double(max(notes.count - 1, 1))
                sampleL += val * (0.75 - 0.25 * pan)
                sampleR += val * (0.50 + 0.25 * pan)
            }
            let masterFadeOut = t > (durationSeconds - 0.18) ? max(0, (durationSeconds - t) / 0.18) : 1.0
            left[i] = Float(sampleL * masterFadeOut)
            right[i] = Float(sampleR * masterFadeOut)
        }

        do {
            let outFile = try AVAudioFile(forWriting: url, settings: format.settings)
            try outFile.write(from: buffer)
            return true
        } catch {
            return false
        }
    }

    // MARK: - 179. ImageIO EXIF/GPS + AVFoundation ISO6709 + Vision + FoundationModels -> Geospatial Route (.gpx)

    struct GeoPhotoStop: Sendable {
        let filename: String
        let latitude: Double
        let longitude: Double
        let altitudeMeters: Double?
        let capturedAt: Date?
        let sceneLabel: String?
        let cameraModel: String?
    }

    /// Reads real EXIF GPS coordinates from photos and QuickTime ISO6709 GPS from videos,
    /// classifies each stop with Vision, computes total Haversine route distance & elevation gain,
    /// enriches stop titles with Apple Intelligence (`FoundationModels`), and exports a universal
    /// standards-compliant `.gpx` 1.1 file that renders natively in Studio's interactive Apple Maps stage!
    static func generateGeospatialRouteGPX(
        _ files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, title: String, stopCount: Int, totalDistanceKM: Double, summaryMarkdown: String) {
        guard !files.isEmpty else { throw StudioNextGenEngineError.unsupportedInput }
        onSubProgress?(0.10)

        var stops: [GeoPhotoStop] = []
        let exifDateFormatter: DateFormatter = {
            let df = DateFormatter()
            df.dateFormat = "yyyy:MM:dd HH:mm:ss"
            df.locale = Locale(identifier: "en_US_POSIX")
            return df
        }()

        for (idx, file) in files.prefix(24).enumerated() {
            try Task.checkCancellation()
            let (url, ownsTemp) = try materialize(file, fallbackExtension: "jpg")
            defer { if ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: url) } }

            let ext = url.pathExtension.lowercased()
            if ContentViewModelSupport.isImageInputURL(url) {
                let parsed: (lat: Double, lon: Double, alt: Double?, date: Date?, cam: String?, thumb: CGImage?)? =
                    SecurityScopedResourceAccess.withAccess(to: url) {
                        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
                              let gps = props[kCGImagePropertyGPSDictionary] as? [CFString: Any],
                              let latVal = gps[kCGImagePropertyGPSLatitude] as? Double,
                              let lonVal = gps[kCGImagePropertyGPSLongitude] as? Double else {
                            return nil
                        }
                        let latRef = (gps[kCGImagePropertyGPSLatitudeRef] as? String)?.uppercased() ?? "N"
                        let lonRef = (gps[kCGImagePropertyGPSLongitudeRef] as? String)?.uppercased() ?? "E"
                        let lat = latRef == "S" ? -abs(latVal) : abs(latVal)
                        let lon = lonRef == "W" ? -abs(lonVal) : abs(lonVal)
                        var alt = gps[kCGImagePropertyGPSAltitude] as? Double
                        if let altRef = gps[kCGImagePropertyGPSAltitudeRef] as? Int, altRef == 1, let a = alt {
                            alt = -abs(a)
                        }
                        var capDate: Date? = nil
                        var camModel: String? = nil
                        if let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any],
                           let ds = exif[kCGImagePropertyExifDateTimeOriginal] as? String {
                            capDate = exifDateFormatter.date(from: ds)
                        }
                        if let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
                            camModel = tiff[kCGImagePropertyTIFFModel] as? String
                        }
                        let thumbOpts: [CFString: Any] = [
                            kCGImageSourceCreateThumbnailFromImageAlways: true,
                            kCGImageSourceThumbnailMaxPixelSize: 320,
                            kCGImageSourceCreateThumbnailWithTransform: true
                        ]
                        let thumb = CGImageSourceCreateThumbnailAtIndex(src, 0, thumbOpts as CFDictionary)
                        return (lat, lon, alt, capDate, camModel, thumb)
                    }

                if let p = parsed {
                    var scene: String? = nil
                    if let thumb = p.thumb,
                       let labels = try? await ClassifyImageRequest().perform(on: thumb),
                       let top = labels.first(where: { $0.confidence >= 0.30 }) {
                        scene = top.identifier.replacingOccurrences(of: "_", with: " ")
                    }
                    stops.append(GeoPhotoStop(
                        filename: file.filename,
                        latitude: p.lat,
                        longitude: p.lon,
                        altitudeMeters: p.alt,
                        capturedAt: p.date,
                        sceneLabel: scene,
                        cameraModel: p.cam
                    ))
                }
            } else if ContentViewModelSupport.isVideoInputURL(url) || ["mp4", "mov", "m4v"].contains(ext) {
                let videoCoord: (Double, Double, Double?, Date?)? = await SecurityScopedResourceAccess.withAccess(to: url) {
                    let asset = AVURLAsset(url: url)
                    var foundLoc: (Double, Double, Double?)? = nil
                    if let common = try? await asset.load(.commonMetadata) {
                        for item in common where item.commonKey == .commonKeyLocation {
                            if let s = try? await item.load(.stringValue), let c = parseISO6709(s) {
                                foundLoc = c
                                break
                            }
                        }
                    }
                    if foundLoc == nil, let qt = try? await asset.loadMetadata(for: .quickTimeMetadata) {
                        for item in qt where item.identifier == .quickTimeMetadataLocationISO6709 {
                            if let s = try? await item.load(.stringValue), let c = parseISO6709(s) {
                                foundLoc = c
                                break
                            }
                        }
                    }
                    guard let loc = foundLoc else { return nil }
                    let creationDate = try? await asset.load(.creationDate)?.load(.dateValue)
                    return (loc.0, loc.1, loc.2, creationDate)
                }
                if let vc = videoCoord {
                    stops.append(GeoPhotoStop(
                        filename: file.filename,
                        latitude: vc.0,
                        longitude: vc.1,
                        altitudeMeters: vc.2,
                        capturedAt: vc.3,
                        sceneLabel: "video capture",
                        cameraModel: nil
                    ))
                }
            }
            onSubProgress?(0.10 + 0.45 * (Double(idx + 1) / Double(max(files.prefix(24).count, 1))))
        }

        guard !stops.isEmpty else {
            throw StudioNextGenEngineError.noGPSCoordinatesFound
        }

        // Sort chronologically when timestamps exist
        stops.sort { lhs, rhs in
            switch (lhs.capturedAt, rhs.capturedAt) {
            case let (a?, b?): return a < b
            case (_?, nil): return true
            case (nil, _?): return false
            default: return lhs.filename < rhs.filename
            }
        }

        // Compute total route distance (Haversine km) and elevation gain
        var totalMeters: Double = 0
        var elevationGain: Double = 0
        for i in 1..<stops.count {
            totalMeters += haversineMeters(
                lat1: stops[i - 1].latitude, lon1: stops[i - 1].longitude,
                lat2: stops[i].latitude, lon2: stops[i].longitude
            )
            if let prevAlt = stops[i - 1].altitudeMeters, let curAlt = stops[i].altitudeMeters, curAlt > prevAlt {
                elevationGain += (curAlt - prevAlt)
            }
        }
        let totalKM = totalMeters / 1000.0
        onSubProgress?(0.68)

        var routeTitle = stops.count == 1
            ? String(localized: "Pinned Photo Location")
            : String(localized: "Photo Journey Route (\(stops.count) Stops)")
        var routeSummary = String(format: "%.2f km · %d stops", totalKM, stops.count)
        var stopNames: [String] = stops.enumerated().map { idx, stop in
            if let scene = stop.sceneLabel, !scene.isEmpty {
                return "Stop \(idx + 1) · \(scene.capitalized)"
            }
            return "Stop \(idx + 1)"
        }

        #if canImport(FoundationModels)
        if SystemLanguageModel.default.availability == .available {
            let langName = activeLocalizedLanguageName()
            let stopLines = stops.enumerated().map { idx, s -> String in
                let coord = String(format: "%.4f, %.4f", s.latitude, s.longitude)
                return "\(idx + 1). coords=(\(coord)), scene=\(s.sceneLabel ?? "photo"), camera=\(s.cameraModel ?? "unknown")"
            }.joined(separator: "\n")
            let prompt = """
            Name this GPS photo journey route and give each stop a crisp, natural label.
            Total stops: \(stops.count), distance: \(String(format: "%.2f", totalKM)) km.
            Write strictly in \(langName).

            Stops:
            \(stopLines)
            """
            if let resp = try? await StudioOnDeviceModelProvider.makePermissiveLocalSession().respond(to: prompt, generating: GenerableGeoRouteNarrative.self) {
                let g = resp.content
                if !g.routeTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { routeTitle = g.routeTitle }
                if !g.routeSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { routeSummary = g.routeSummary }
                if g.stopTitles.count == stops.count {
                    stopNames = g.stopTitles.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                }
            }
        }
        #endif
        onSubProgress?(0.85)

        // Build standards-compliant GPX 1.1 XML
        let iso = ISO8601DateFormatter()
        var gpx: [String] = [
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?>",
            "<gpx version=\"1.1\" creator=\"MyConverter Studio\" xmlns=\"http://www.topografix.com/GPX/1/1\">",
            "  <metadata>",
            "    <name>\(xmlEscape(routeTitle))</name>",
            "    <desc>\(xmlEscape(routeSummary))</desc>",
            "    <time>\(iso.string(from: .now))</time>",
            "  </metadata>"
        ]
        for (idx, stop) in stops.enumerated() {
            let label = idx < stopNames.count && !stopNames[idx].isEmpty ? stopNames[idx] : "Stop \(idx + 1)"
            let descParts = [stop.sceneLabel?.capitalized, stop.cameraModel, stop.filename].compactMap { $0 }.filter { !$0.isEmpty }
            gpx.append(String(format: "  <wpt lat=\"%.6f\" lon=\"%.6f\">", stop.latitude, stop.longitude))
            if let alt = stop.altitudeMeters {
                gpx.append(String(format: "    <ele>%.1f</ele>", alt))
            }
            if let t = stop.capturedAt {
                gpx.append("    <time>\(iso.string(from: t))</time>")
            }
            gpx.append("    <name>\(xmlEscape(label))</name>")
            if !descParts.isEmpty {
                gpx.append("    <desc>\(xmlEscape(descParts.joined(separator: " · ")))</desc>")
            }
            gpx.append("  </wpt>")
        }
        gpx.append("  <trk>")
        gpx.append("    <name>\(xmlEscape(routeTitle))</name>")
        gpx.append("    <trkseg>")
        for stop in stops {
            gpx.append(String(format: "      <trkpt lat=\"%.6f\" lon=\"%.6f\">", stop.latitude, stop.longitude))
            if let alt = stop.altitudeMeters {
                gpx.append(String(format: "        <ele>%.1f</ele>", alt))
            }
            if let t = stop.capturedAt {
                gpx.append("        <time>\(iso.string(from: t))</time>")
            }
            gpx.append("      </trkpt>")
        }
        gpx.append("    </trkseg>")
        gpx.append("  </trk>")
        gpx.append("</gpx>")

        let stem = safeStem(from: files[0].filename, fallback: "TravelRoute")
        let outDir = try studioOutputDirectory()
        let outFilename = "\(stem)_GeoRoute.gpx"
        let outURL = outDir.appending(path: "\(stem)_GeoRoute_\(UUID().uuidString.prefix(5)).gpx", directoryHint: .notDirectory)
        try gpx.joined(separator: "\n").write(to: outURL, atomically: true, encoding: .utf8)
        onSubProgress?(1.0)

        var mdLines: [String] = [
            "# \(routeTitle)",
            routeSummary,
            ""
        ]
        if elevationGain >= 1 {
            mdLines.append(String(format: "- **Distance**: %.2f km · **Elevation Gain**: +%.0f m", totalKM, elevationGain))
        } else {
            mdLines.append(String(format: "- **Distance**: %.2f km · **Stops**: %d", totalKM, stops.count))
        }
        for (idx, stop) in stops.enumerated() {
            let label = idx < stopNames.count ? stopNames[idx] : "Stop \(idx + 1)"
            mdLines.append(String(format: "%d. **%@** (`%.4f, %.4f`)", idx + 1, label, stop.latitude, stop.longitude))
        }

        return (
            output: makeOutputFile(url: outURL, filename: outFilename),
            title: routeTitle,
            stopCount: stops.count,
            totalDistanceKM: totalKM,
            summaryMarkdown: mdLines.joined(separator: "\n")
        )
    }

    // MARK: - 180. AST-Lite Parser + FoundationModels -> Interactive Code Architecture Blueprint (.html)

    struct ParsedCodeSymbol: Sendable {
        let kind: String // class, struct, enum, actor, protocol, func, def, interface
        let name: String
        let lineNumber: Int
    }

    /// Parses source code files (Swift, Python, TypeScript, JavaScript, Go, Rust, Kotlin, Java, SQL, etc.)
    /// into deterministic symbols, imports, and call edges, enriches architectural layers & review insights
    /// with Apple Intelligence (`FoundationModels`), and builds a self-contained Liquid Glass interactive
    /// Code Architecture Blueprint (`.html`) with filterable symbol map, dependency graph, and copyable Mermaid.
    static func generateCodeArchitectureBlueprintHTML(
        _ files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, title: String, symbolCount: Int, importCount: Int) {
        guard let first = files.first else { throw StudioNextGenEngineError.emptySourceCode }
        let stem = safeStem(from: first.filename, fallback: "CodeArchitecture")
        onSubProgress?(0.12)

        var combinedCode = ""
        var fileLabels: [String] = []
        for file in files.prefix(4) {
            if let txt = try? StudioAdvancedEngines.readTextFile(file), !txt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                fileLabels.append(file.filename)
                combinedCode += "\n// === \(file.filename) ===\n" + txt
            }
        }
        let trimmed = combinedCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw StudioNextGenEngineError.emptySourceCode }

        let lines = trimmed.components(separatedBy: .newlines)
        let imports = extractCodeImports(from: lines)
        let symbols = extractCodeSymbols(from: lines)
        onSubProgress?(0.42)

        // Compute deterministic type-to-type reference edges
        let typeNames = symbols.filter { ["class", "struct", "enum", "actor", "protocol", "interface"].contains($0.kind) }.map(\.name)
        var edges: [(from: String, to: String)] = []
        if typeNames.count >= 2 {
            var currentType: String? = nil
            var seenEdges = Set<String>()
            for line in lines.prefix(1500) {
                for t in typeNames {
                    if line.contains(" \(t)") && (line.contains("struct \(t)") || line.contains("class \(t)") || line.contains("actor \(t)") || line.contains("enum \(t)") || line.contains("protocol \(t)") || line.contains("interface \(t)")) {
                        currentType = t
                    }
                }
                if let active = currentType {
                    for target in typeNames where target != active && target.count >= 3 {
                        if line.contains(target) && seenEdges.insert("\(active)->\(target)").inserted {
                            edges.append((active, target))
                            if edges.count >= 24 { break }
                        }
                    }
                }
            }
        }

        var archTitle = "\(stem) Architecture"
        var overview = "Analyzed \(lines.count) lines across \(fileLabels.count) file(s): \(symbols.count) symbols and \(imports.count) module imports."
        var layerRole = first.filename.split(separator: ".").last.map { String($0).uppercased() + " Module" } ?? "Source Module"
        var reviewNotes: [String] = [
            "\(symbols.count) declared types & functions mapped deterministically.",
            "\(imports.count) external/system framework dependencies identified."
        ]

        #if canImport(FoundationModels)
        if SystemLanguageModel.default.availability == .available {
            let langName = activeLocalizedLanguageName()
            let symList = symbols.prefix(24).map { "\($0.kind) \($0.name) (L\($0.lineNumber))" }.joined(separator: ", ")
            let impList = imports.prefix(16).joined(separator: ", ")
            let prompt = """
            Analyze this source code module and produce a crisp architectural blueprint summary.
            Files: \(fileLabels.joined(separator: ", "))
            Imports: \(impList.isEmpty ? "none" : impList)
            Symbols: \(symList.isEmpty ? "script" : symList)
            Write strictly in \(langName).

            Code excerpt:
            \(String(trimmed.prefix(3800)))
            """
            if let resp = try? await StudioOnDeviceModelProvider.makePermissiveLocalSession().respond(to: prompt, generating: GenerableCodeArchitectureInsight.self) {
                let g = resp.content
                if !g.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { archTitle = g.title }
                if !g.overview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { overview = g.overview }
                if !g.layerRole.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { layerRole = g.layerRole }
                let notes = g.reviewNotes.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                if !notes.isEmpty { reviewNotes = notes }
            }
        }
        #endif
        onSubProgress?(0.78)

        // Build Mermaid code block for 1-tap copy
        var mermaidLines = ["flowchart LR"]
        let rootID = "MOD"
        mermaidLines.append("  \(rootID)[\"\(stem)\"]")
        for (i, imp) in imports.prefix(6).enumerated() {
            mermaidLines.append("  IMP\(i)(\"\(imp)\") --> \(rootID)")
        }
        for (i, sym) in symbols.prefix(10).enumerated() {
            mermaidLines.append("  \(rootID) --> SYM\(i)[\"\(sym.kind) \(sym.name)\"]")
        }
        let mermaidCode = mermaidLines.joined(separator: "\n")

        let html = buildCodeBlueprintHTML(
            title: archTitle,
            layerRole: layerRole,
            overview: overview,
            lineCount: lines.count,
            imports: imports,
            symbols: symbols,
            edges: edges,
            reviewNotes: reviewNotes,
            mermaidCode: mermaidCode
        )

        let outDir = try studioOutputDirectory()
        let outFilename = "\(stem)_Architecture.html"
        let outURL = outDir.appending(path: "\(stem)_Architecture_\(UUID().uuidString.prefix(5)).html", directoryHint: .notDirectory)
        try html.write(to: outURL, atomically: true, encoding: .utf8)
        onSubProgress?(1.0)

        return (
            output: makeOutputFile(url: outURL, filename: outFilename),
            title: archTitle,
            symbolCount: symbols.count,
            importCount: imports.count
        )
    }

    private static func extractCodeImports(from lines: [String]) -> [String] {
        var found: [String] = []
        var seen = Set<String>()
        let patterns = [
            #"^\s*import\s+(?:@\w+\s+)?([A-Za-z0-9_.\-/]+)"#,
            #"^\s*from\s+([A-Za-z0-9_.]+)\s+import\b"#,
            #"^\s*#include\s*[<\"]([^>\"]+)[>\"]"#,
            #"^\s*use\s+([A-Za-z0-9_:]+)"#
        ]
        for line in lines.prefix(600) {
            for pat in patterns {
                if let rx = try? NSRegularExpression(pattern: pat),
                   let m = rx.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)),
                   let r = Range(m.range(at: 1), in: line) {
                    let mod = String(line[r]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !mod.isEmpty, seen.insert(mod).inserted {
                        found.append(mod)
                    }
                    break
                }
            }
        }
        return Array(found.prefix(24))
    }

    private static func extractCodeSymbols(from lines: [String]) -> [ParsedCodeSymbol] {
        var found: [ParsedCodeSymbol] = []
        let pat = #"^\s*(?:(?:public|private|internal|fileprivate|open|final|nonisolated|static|async|export|default|abstract|@MainActor)\s+)*(class|struct|enum|actor|protocol|interface|func|function|def|fn)\s+([A-Za-z_][A-Za-z0-9_]*)"#
        guard let rx = try? NSRegularExpression(pattern: pat) else { return [] }
        for (idx, line) in lines.prefix(2000).enumerated() {
            let ns = line as NSString
            if let m = rx.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)),
               let kindR = Range(m.range(at: 1), in: line),
               let nameR = Range(m.range(at: 2), in: line) {
                found.append(ParsedCodeSymbol(
                    kind: String(line[kindR]),
                    name: String(line[nameR]),
                    lineNumber: idx + 1
                ))
                if found.count >= 48 { break }
            }
        }
        return found
    }

    private static func buildCodeBlueprintHTML(
        title: String,
        layerRole: String,
        overview: String,
        lineCount: Int,
        imports: [String],
        symbols: [ParsedCodeSymbol],
        edges: [(from: String, to: String)],
        reviewNotes: [String],
        mermaidCode: String
    ) -> String {
        let importBadges = imports.prefix(16).map {
            "<span class=\"pill imp\">\(htmlEscape($0))</span>"
        }.joined(separator: "")

        let symbolCards = symbols.prefix(32).map { sym -> String in
            let kindClass = ["class", "struct", "actor", "enum", "protocol", "interface"].contains(sym.kind) ? "type" : "fn"
            return """
            <div class="sym \(kindClass)" data-name="\(htmlEscape(sym.name.lowercased()))">
              <span class="k">\(htmlEscape(sym.kind))</span>
              <span class="n">\(htmlEscape(sym.name))</span>
              <span class="ln">L\(sym.lineNumber)</span>
            </div>
            """
        }.joined(separator: "\n")

        let noteItems = reviewNotes.map { "<li>\(htmlEscape($0))</li>" }.joined(separator: "\n")

        // Build clean radial SVG dependency diagram
        let typeSymbols = Array(symbols.filter { ["class", "struct", "actor", "enum", "protocol", "interface"].contains($0.kind) }.prefix(8))
        let displayNodes: [String] = typeSymbols.isEmpty ? Array(symbols.prefix(6).map(\.name)) : typeSymbols.map(\.name)
        var svgEdges = ""
        var svgNodes = ""
        let cx = 290.0, cy = 128.0, rx = 195.0, ry = 82.0
        var coords: [String: (Double, Double)] = [:]
        for (idx, name) in displayNodes.enumerated() {
            let angle = (Double(idx) / Double(max(displayNodes.count, 1))) * 2.0 * .pi - .pi / 2.0
            let nx = cx + cos(angle) * rx
            let ny = cy + sin(angle) * ry
            coords[name] = (nx, ny)
            svgEdges += "<line x1=\"\(Int(cx))\" y1=\"\(Int(cy))\" x2=\"\(Int(nx))\" y2=\"\(Int(ny))\" stroke=\"rgba(99,102,241,0.38)\" stroke-width=\"1.4\" stroke-dasharray=\"4 4\"/>"
        }
        for edge in edges.prefix(14) {
            if let a = coords[edge.from], let b = coords[edge.to] {
                svgEdges += "<line x1=\"\(Int(a.0))\" y1=\"\(Int(a.1))\" x2=\"\(Int(b.0))\" y2=\"\(Int(b.1))\" stroke=\"rgba(56,189,248,0.75)\" stroke-width=\"1.8\"/>"
            }
        }
        for name in displayNodes {
            if let (nx, ny) = coords[name] {
                let label = String(name.prefix(18))
                svgNodes += """
                <g transform="translate(\(Int(nx)),\(Int(ny)))">
                  <rect x="-56" y="-15" width="112" height="30" rx="15" fill="rgba(255,255,255,0.10)" stroke="rgba(125,211,252,0.55)" stroke-width="1.2"/>
                  <text text-anchor="middle" dy="4" fill="#f8fafc" font-size="11" font-weight="600">\(htmlEscape(label))</text>
                </g>
                """
            }
        }
        let hubLabel = String(title.prefix(16))

        return """
        <!DOCTYPE html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <meta name="theme-color" content="#6366F1">
        <title>\(htmlEscape(title))</title>
        <style>
          :root { --accent:#6366F1; --secondary:#06B6D4; }
          * { box-sizing:border-box; }
          body {
            margin:0; font-family:-apple-system,BlinkMacSystemFont,'SF Pro Display',system-ui,sans-serif;
            background: radial-gradient(circle at 15% 15%, rgba(99,102,241,0.28), transparent 46%),
                        radial-gradient(circle at 85% 85%, rgba(6,182,212,0.24), transparent 48%),
                        #090d16;
            color:#eef2ff; padding:22px; line-height:1.5;
          }
          .wrap { max-width:860px; margin:0 auto; display:grid; gap:14px; }
          .glass {
            background:rgba(255,255,255,0.06); backdrop-filter:blur(22px); -webkit-backdrop-filter:blur(22px);
            border:1px solid rgba(255,255,255,0.14); border-radius:20px; padding:18px 20px;
            box-shadow:0 16px 40px rgba(0,0,0,0.32);
          }
          .top { display:flex; align-items:center; justify-content:space-between; gap:10px; flex-wrap:wrap; }
          .badge { background:rgba(99,102,241,0.24); border:1px solid rgba(129,140,248,0.45); color:#c7d2fe; padding:4px 10px; border-radius:999px; font-size:11px; font-weight:700; }
          h1 { margin:6px 0 4px; font-size:21px; letter-spacing:-0.02em; }
          p.lead { margin:0; color:#cbd5e1; font-size:13.5px; }
          .metrics { display:flex; gap:8px; flex-wrap:wrap; margin-top:12px; }
          .pill { padding:4px 10px; border-radius:999px; font-size:11.5px; font-weight:600; background:rgba(255,255,255,0.08); border:1px solid rgba(255,255,255,0.12); color:#e2e8f0; }
          .pill.imp { color:#7dd3fc; border-color:rgba(56,189,248,0.32); background:rgba(56,189,248,0.11); }
          .svgbox { width:100%; overflow:hidden; border-radius:14px; background:rgba(15,23,42,0.55); border:1px solid rgba(255,255,255,0.09); }
          svg { width:100%; height:auto; display:block; }
          .search { width:100%; padding:9px 14px; border-radius:999px; border:1px solid rgba(255,255,255,0.16); background:rgba(255,255,255,0.06); color:#fff; font-size:13px; outline:none; margin-bottom:10px; }
          .grid { display:grid; grid-template-columns:repeat(auto-fill,minmax(190px,1fr)); gap:8px; }
          .sym { display:flex; align-items:center; gap:6px; padding:8px 10px; border-radius:12px; background:rgba(255,255,255,0.05); border:1px solid rgba(255,255,255,0.10); font-size:12px; }
          .sym.type { border-color:rgba(129,140,248,0.38); }
          .sym .k { font-family:ui-monospace,SFMono-Regular,Menlo,monospace; font-size:10px; padding:2px 6px; border-radius:6px; background:rgba(99,102,241,0.22); color:#a5b4fc; }
          .sym.fn .k { background:rgba(6,182,212,0.20); color:#67e8f9; }
          .sym .n { font-weight:600; overflow:hidden; text-overflow:ellipsis; white-space:nowrap; flex:1; }
          .sym .ln { font-family:ui-monospace,SFMono-Regular,Menlo,monospace; font-size:10px; color:#94a3b8; }
          ul { margin:8px 0 0; padding-left:18px; color:#cbd5e1; font-size:13px; display:grid; gap:5px; }
          .btn { cursor:pointer; border:none; border-radius:999px; padding:7px 14px; font-size:12px; font-weight:600; color:#fff; background:linear-gradient(135deg,#6366F1,#06B6D4); }
          pre { margin:10px 0 0; padding:12px; border-radius:12px; background:rgba(2,6,23,0.72); border:1px solid rgba(255,255,255,0.08); font-size:11.5px; color:#93c5fd; overflow:auto; }
        </style>
        </head>
        <body>
        <div class="wrap">
          <section class="glass">
            <div class="top">
              <span class="badge">\(htmlEscape(layerRole))</span>
              <button class="btn" onclick="copyMermaid(this)">Copy Mermaid</button>
            </div>
            <h1>\(htmlEscape(title))</h1>
            <p class="lead">\(htmlEscape(overview))</p>
            <div class="metrics">
              <span class="pill">\(lineCount) lines</span>
              <span class="pill">\(symbols.count) symbols</span>
              <span class="pill">\(imports.count) imports</span>
              \(importBadges)
            </div>
          </section>
          <section class="glass">
            <div class="svgbox">
              <svg viewBox="0 0 580 256">
                \(svgEdges)
                <g transform="translate(290,128)">
                  <rect x="-70" y="-19" width="140" height="38" rx="19" fill="url(#hubG)" stroke="rgba(255,255,255,0.4)" stroke-width="1.4"/>
                  <text text-anchor="middle" dy="4" fill="#fff" font-size="12" font-weight="700">\(htmlEscape(hubLabel))</text>
                </g>
                <defs>
                  <linearGradient id="hubG" x1="0" y1="0" x2="1" y2="1">
                    <stop offset="0%" stop-color="#6366F1"/>
                    <stop offset="100%" stop-color="#06B6D4"/>
                  </linearGradient>
                </defs>
                \(svgNodes)
              </svg>
            </div>
          </section>
          <section class="glass">
            <input class="search" placeholder="Filter symbols…" oninput="filterSyms(this.value)">
            <div class="grid" id="symGrid">\(symbolCards)</div>
          </section>
          <section class="glass">
            <strong>Architectural Notes</strong>
            <ul>\(noteItems)</ul>
            <pre id="mermaidSrc">\(htmlEscape(mermaidCode))</pre>
          </section>
        </div>
        <script>
          function filterSyms(q) {
            const k = q.trim().toLowerCase();
            document.querySelectorAll('#symGrid .sym').forEach(el => {
              el.style.display = (!k || el.dataset.name.includes(k)) ? 'flex' : 'none';
            });
          }
          function copyMermaid(btn) {
            const txt = document.getElementById('mermaidSrc').innerText;
            if (navigator.clipboard) navigator.clipboard.writeText(txt);
            btn.innerText = 'Copied ✓';
            setTimeout(() => btn.innerText = 'Copy Mermaid', 1400);
          }
        </script>
        </body>
        </html>
        """
    }

    // MARK: - Shared Private Helpers

    private static func extractCombinedSourceText(from files: [IntentFile]) async -> String {
        var parts: [String] = []
        for file in files.prefix(3) {
            let ext = file.fileURL?.pathExtension.lowercased() ?? URL(filePath: file.filename).pathExtension.lowercased()
            if ext == "pdf" {
                if let txt = try? await StudioAdvancedEngines.extractPDFText(file), !txt.isEmpty { parts.append(txt) }
            } else if ["png", "jpg", "jpeg", "webp", "heic", "tiff"].contains(ext) {
                if let md = try? await StudioModernAppleEngines.convertDocumentToMarkdown([file]), !md.markdown.isEmpty {
                    parts.append(md.markdown)
                }
            } else if ["mp3", "m4a", "wav", "flac", "mp4", "mov"].contains(ext) {
                let tr = TranscribeMediaIntent()
                tr.inputFile = file
                if let res = try? await tr.perform(), let txt = res.value, !txt.isEmpty { parts.append(txt) }
            } else {
                if let txt = try? StudioAdvancedEngines.readTextFile(file), !txt.isEmpty { parts.append(txt) }
            }
        }
        return parts.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func parseISO6709(_ raw: String) -> (Double, Double, Double?)? {
        let pattern = #"([+-]\d+(?:\.\d+)?)([+-]\d+(?:\.\d+)?)([+-]\d+(?:\.\d+)?)?"#
        guard let rx = try? NSRegularExpression(pattern: pattern),
              let m = rx.firstMatch(in: raw, range: NSRange(location: 0, length: (raw as NSString).length)),
              let latR = Range(m.range(at: 1), in: raw),
              let lonR = Range(m.range(at: 2), in: raw),
              let lat = Double(raw[latR]),
              let lon = Double(raw[lonR]),
              abs(lat) <= 90, abs(lon) <= 180 else {
            return nil
        }
        var alt: Double? = nil
        if m.range(at: 3).location != NSNotFound, let altR = Range(m.range(at: 3), in: raw) {
            alt = Double(raw[altR])
        }
        return (lat, lon, alt)
    }

    private static func haversineMeters(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Double {
        let r = 6_371_000.0
        let dLat = (lat2 - lat1) * .pi / 180.0
        let dLon = (lon2 - lon1) * .pi / 180.0
        let a = sin(dLat / 2) * sin(dLat / 2)
            + cos(lat1 * .pi / 180.0) * cos(lat2 * .pi / 180.0)
            * sin(dLon / 2) * sin(dLon / 2)
        return r * 2.0 * atan2(sqrt(a), sqrt(max(0, 1.0 - a)))
    }

    private static func loadAudioDurationSeconds(url: URL) async -> Double {
        let asset = AVURLAsset(url: url)
        guard let dur = try? await asset.load(.duration) else { return 0 }
        let sec = CMTimeGetSeconds(dur)
        return sec.isFinite ? max(0, sec) : 0
    }

    private static func formatTimestamp(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        return String(format: "[%02d:%02d]", total / 60, total % 60)
    }

    private static func sanitizeForSpeech(_ text: String) -> String {
        text.replacingOccurrences(of: #"[*_`#>\[\]]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func activeLocalizedLanguageName() -> String {
        let code = resolvedActiveAppLanguageCode()
        return Locale(identifier: "en").localizedString(forIdentifier: code) ?? "English"
    }

    private static func resolvedActiveAppLanguageCode() -> String {
        Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en"
    }

    private static func xmlEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func htmlEscape(_ s: String) -> String {
        xmlEscape(s)
    }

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

    private static func materialize(_ file: IntentFile, fallbackExtension: String) throws -> (url: URL, ownsTemp: Bool) {
        if let fileURL = file.fileURL { return (fileURL, false) }
        let ext = URL(filePath: file.filename).pathExtension.isEmpty
            ? (file.type?.preferredFilenameExtension ?? fallbackExtension)
            : URL(filePath: file.filename).pathExtension
        let tempURL = OutputPathUtilities.workingDirectoryURL()
            .appending(path: "studio_ng_\(UUID().uuidString).\(ext)", directoryHint: .notDirectory)
        try FileManager.default.createDirectory(at: tempURL.deletingLastPathComponent(), withIntermediateDirectories: true)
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

    #if os(macOS)
    private static func platformImage(from cgImage: CGImage) -> NSImage {
        NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }

    private static func platformColor(r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat) -> NSColor {
        NSColor(srgbRed: r, green: g, blue: b, alpha: a)
    }
    #else
    private static func platformImage(from cgImage: CGImage) -> UIImage {
        UIImage(cgImage: cgImage)
    }

    private static func platformColor(r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat) -> UIColor {
        UIColor(red: r, green: g, blue: b, alpha: a)
    }
    #endif
}
