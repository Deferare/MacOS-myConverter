import Accelerate
import AppIntents
import AVFoundation
import Compression
import CoreGraphics
import CoreImage
import CoreMedia
import CoreText
import CoreVideo
import CryptoKit
import Foundation
import ImageIO
import NaturalLanguage
import PDFKit
#if canImport(SoundAnalysis)
import SoundAnalysis
#endif
import UniformTypeIdentifiers
import Vision
#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

// MARK: - Studio Native Advanced Media & Document Engines (macOS + iPadOS + iOS)

nonisolated enum StudioAdvancedEngineError: LocalizedError {
    case invalidPDF
    case needsAtLeastTwoPDFs
    case needsAtLeastTwoAudioClips
    case needsAtLeastTwoImages
    case noAudioTrackFound
    case noVideoTrackFound
    case exportFailed
    case imageProcessingFailed
    case missingRequiredFile(String)

    var errorDescription: String? {
        switch self {
        case .invalidPDF:
            String(localized: "Could not open or read the selected PDF file.")
        case .needsAtLeastTwoPDFs:
            String(localized: "Attach at least two PDF files to merge them.")
        case .needsAtLeastTwoAudioClips:
            String(localized: "Attach at least two audio files to merge them.")
        case .needsAtLeastTwoImages:
            String(localized: "Attach at least two images to build a collage.")
        case .noAudioTrackFound:
            String(localized: "No audio track was found in the selected file.")
        case .noVideoTrackFound:
            String(localized: "No video track was found in the selected file.")
        case .exportFailed:
            String(localized: "Could not export the processed file.")
        case .imageProcessingFailed:
            String(localized: "Could not process one or more image files.")
        case .missingRequiredFile(let expected):
            String(localized: "Please attach \(expected) to run this action.")
        }
    }
}

nonisolated enum StudioAdvancedEngines {
    // MARK: - 1. PDF -> Images (PNG / JPEG)

    static func renderPDFToImages(
        _ file: IntentFile,
        format: ThumbnailImageFormatChoice = .png,
        scale: CGFloat = 2.0,
        startPage: Int? = nil,
        endPage: Int? = nil
    ) async throws -> [StudioOutputFile] {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "pdf")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "page")

        return try SecurityScopedResourceAccess.withAccess(to: src.url) {
            guard let document = PDFDocument(url: src.url), document.pageCount > 0 else {
                throw StudioAdvancedEngineError.invalidPDF
            }

            var outputs: [StudioOutputFile] = []
            let firstIdx = max(0, min((startPage ?? 1) - 1, document.pageCount - 1))
            let lastIdx = max(firstIdx, min((endPage ?? document.pageCount) - 1, min(document.pageCount - 1, firstIdx + 49)))
            for pageIndex in firstIdx...lastIdx {
                try Task.checkCancellation()
                guard let page = document.page(at: pageIndex) else { continue }
                let bounds = page.bounds(for: .mediaBox)
                let pixelWidth = max(1, Int((bounds.width * scale).rounded()))
                let pixelHeight = max(1, Int((bounds.height * scale).rounded()))

                guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                      let ctx = CGContext(
                          data: nil,
                          width: pixelWidth,
                          height: pixelHeight,
                          bitsPerComponent: 8,
                          bytesPerRow: 0,
                          space: colorSpace,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                      ) else {
                    continue
                }

                ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
                ctx.fill(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
                ctx.scaleBy(x: scale, y: scale)
                ctx.translateBy(x: -bounds.origin.x, y: -bounds.origin.y)
                page.draw(with: .mediaBox, to: ctx)

                guard let cgImage = ctx.makeImage() else { continue }
                let destURL = outputDir.appending(
                    path: "\(stem)_p\(pageIndex + 1)_\(UUID().uuidString.prefix(5)).\(format.fileExtension)",
                    directoryHint: .notDirectory
                )
                if writeCGImage(cgImage, to: destURL, utType: format.utType) {
                    outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_page\(pageIndex + 1).\(format.fileExtension)"))
                }
            }

            if outputs.isEmpty { throw StudioAdvancedEngineError.invalidPDF }
            return outputs
        }
    }

    // MARK: - 2. Merge Multiple PDFs

    static func mergePDFs(_ files: [IntentFile]) async throws -> StudioOutputFile {
        guard files.count >= 2 else {
            throw StudioAdvancedEngineError.needsAtLeastTwoPDFs
        }

        let outputDir = try studioOutputDirectory()
        let merged = PDFDocument()
        var insertedPages = 0

        for file in files {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "pdf")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let doc = PDFDocument(url: src.url) else { return }
                for idx in 0..<doc.pageCount {
                    if let page = doc.page(at: idx) {
                        merged.insert(page, at: insertedPages)
                        insertedPages += 1
                    }
                }
            }
        }

        guard insertedPages > 0 else {
            throw StudioAdvancedEngineError.invalidPDF
        }

        let destURL = outputDir.appending(
            path: "MergedPDF_\(UUID().uuidString.prefix(6)).pdf",
            directoryHint: .notDirectory
        )
        guard merged.write(to: destURL) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        return makeOutputFile(url: destURL, filename: "MergedDocument.pdf")
    }

    // MARK: - 3. Extract Text from PDF (Native PDFKit + Vision OCR Fallback for Scanned PDFs)

    static func extractPDFText(
        _ file: IntentFile,
        startPage: Int? = nil,
        endPage: Int? = nil
    ) async throws -> String {
        let src = try materialize(file, fallbackExtension: "pdf")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        // Inspect page-by-page native text in the requested range so hybrid PDFs (some digital
        // pages + some scanned pages) get Vision OCR only on scanned pages without re-OCRing digital ones.
        let pageInfo: (totalPages: Int, rangeStart: Int, nativePages: [(pageIndex: Int, text: String)]) = SecurityScopedResourceAccess.withAccess(to: src.url) {
            guard let doc = PDFDocument(url: src.url), doc.pageCount > 0 else { return (0, 0, []) }
            let firstIdx = max(0, min((startPage ?? 1) - 1, doc.pageCount - 1))
            let lastIdx = max(firstIdx, min((endPage ?? doc.pageCount) - 1, doc.pageCount - 1))
            var pages: [(Int, String)] = []
            for idx in firstIdx...lastIdx {
                let text = (doc.page(at: idx)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                pages.append((idx, text))
            }
            return (doc.pageCount, firstIdx, pages)
        }

        guard pageInfo.totalPages > 0, !pageInfo.nativePages.isEmpty else { return "" }

        let scannedLocalIndices = pageInfo.nativePages.enumerated()
            .filter { $0.element.text.count < 12 }
            .map(\.offset)
            .prefix(15)

        if scannedLocalIndices.isEmpty {
            return pageInfo.nativePages
                .filter { !$0.text.isEmpty }
                .map { entry in
                    (pageInfo.totalPages > 1 && (startPage != nil || endPage != nil))
                        ? "--- Page \(entry.pageIndex + 1) ---\n\(entry.text)"
                        : entry.text
                }
                .joined(separator: "\n\n")
        }

        // Render only pages that need Vision OCR and clean up temporary page JPEGs afterward
        var resolvedPages = pageInfo.nativePages
        let ciContext = CIContext()
        for localIdx in scannedLocalIndices {
            try Task.checkCancellation()
            let pageIdx = resolvedPages[localIdx].pageIndex
            let rendered = try await renderPDFToImages(
                file,
                format: .jpeg,
                scale: 1.5,
                startPage: pageIdx + 1,
                endPage: pageIdx + 1
            )
            defer {
                for tmp in rendered { try? OutputPathUtilities.removeFileIfExists(at: tmp.url) }
            }
            guard let pageFile = rendered.first,
                  let ciImage = CIImage(contentsOf: pageFile.url),
                  let cgImage = ciContext.createCGImage(ciImage, from: ciImage.extent) else {
                continue
            }
            var request = RecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.automaticallyDetectsLanguage = true
            if let observations = try? await request.perform(on: cgImage) {
                let ocrText = observations
                    .compactMap { $0.topCandidates(1).first?.string }
                    .joined(separator: "\n")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !ocrText.isEmpty {
                    resolvedPages[localIdx].text = ocrText
                }
            }
        }

        let nonEmpty = resolvedPages.compactMap { entry -> String? in
            guard !entry.text.isEmpty else { return nil }
            return pageInfo.totalPages > 1 ? "--- Page \(entry.pageIndex + 1) ---\n\(entry.text)" : entry.text
        }
        return nonEmpty.joined(separator: "\n\n")
    }

    // MARK: - 4. Compress PDF (Balanced Rasterized Re-Pack)

    static func compressPDF(_ file: IntentFile) async throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "pdf")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "document")
        let destURL = outputDir.appending(
            path: "\(stem)_compressed_\(UUID().uuidString.prefix(6)).pdf",
            directoryHint: .notDirectory
        )

        let originalSize: Int64 = SecurityScopedResourceAccess.withAccess(to: src.url) {
            (try? src.url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        }

        func rasterize(to url: URL, renderScale: CGFloat, jpegQuality: Double) throws {
            try SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let document = PDFDocument(url: src.url), document.pageCount > 0 else {
                    throw StudioAdvancedEngineError.invalidPDF
                }

                var defaultBox = CGRect(x: 0, y: 0, width: 612, height: 792)
                guard let pdfContext = CGContext(url as CFURL, mediaBox: &defaultBox, nil) else {
                    throw StudioAdvancedEngineError.exportFailed
                }

                for idx in 0..<document.pageCount {
                    try Task.checkCancellation()
                    guard let page = document.page(at: idx) else { continue }
                    let bounds = page.bounds(for: .mediaBox)
                    let pw = max(1, Int((bounds.width * renderScale).rounded()))
                    let ph = max(1, Int((bounds.height * renderScale).rounded()))

                    guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                          let bmp = CGContext(
                              data: nil,
                              width: pw,
                              height: ph,
                              bitsPerComponent: 8,
                              bytesPerRow: 0,
                              space: colorSpace,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                          ) else {
                        continue
                    }
                    bmp.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
                    bmp.fill(CGRect(x: 0, y: 0, width: pw, height: ph))
                    bmp.scaleBy(x: renderScale, y: renderScale)
                    bmp.translateBy(x: -bounds.origin.x, y: -bounds.origin.y)
                    page.draw(with: .mediaBox, to: bmp)

                    guard let rawCG = bmp.makeImage(),
                          let jpegData = encodeJPEGData(from: rawCG, quality: jpegQuality),
                          let jpegSource = CGImageSourceCreateWithData(jpegData as CFData, nil),
                          let compressedCG = CGImageSourceCreateImageAtIndex(jpegSource, 0, nil) else {
                        continue
                    }

                    var mediaBox = CGRect(origin: .zero, size: bounds.size)
                    let boxData = Data(bytes: &mediaBox, count: MemoryLayout<CGRect>.size)
                    pdfContext.beginPDFPage([kCGPDFContextMediaBox: boxData] as CFDictionary)
                    pdfContext.draw(compressedCG, in: mediaBox)
                    pdfContext.endPDFPage()
                }
                pdfContext.closePDF()
            }
        }

        try rasterize(to: destURL, renderScale: 1.25, jpegQuality: 0.62)

        // Guard against inflating already-compact vector/text PDFs
        let firstPassSize = (try? destURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        if originalSize > 0 && firstPassSize >= originalSize {
            let tighterURL = outputDir.appending(
                path: "\(stem)_compressed2_\(UUID().uuidString.prefix(6)).pdf",
                directoryHint: .notDirectory
            )
            try? rasterize(to: tighterURL, renderScale: 1.0, jpegQuality: 0.45)
            let secondPassSize = (try? tighterURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? Int64.max
            if secondPassSize < originalSize {
                try? OutputPathUtilities.removeFileIfExists(at: destURL)
                try? FileManager.default.moveItem(at: tighterURL, to: destURL)
            } else {
                try? OutputPathUtilities.removeFileIfExists(at: tighterURL)
                try? OutputPathUtilities.removeFileIfExists(at: destURL)
                try SecurityScopedResourceAccess.withAccess(to: src.url) {
                    try FileManager.default.copyItem(at: src.url, to: destURL)
                }
            }
        }

        return makeOutputFile(url: destURL, filename: "\(stem)_compressed.pdf")
    }

    // MARK: - 5. Photo Collage / Grid Composer

    static func createImageCollage(
        _ files: [IntentFile],
        format: ThumbnailImageFormatChoice = .jpeg
    ) async throws -> StudioOutputFile {
        guard files.count >= 2 else {
            throw StudioAdvancedEngineError.needsAtLeastTwoImages
        }

        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext()
        var images: [CGImage] = []

        for file in files.prefix(12) {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "jpg")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let loaded: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                loadOrientedCGImage(from: src.url, context: ciContext)
            }
            if let loaded { images.append(loaded) }
        }

        guard images.count >= 2 else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let count = images.count
        let columns: Int = switch count {
        case 2: 2
        case 3: 3
        case 4: 2
        case 5...6: 3
        case 7...9: 3
        default: 4
        }
        let rows = Int(ceil(Double(count) / Double(columns)))
        let cellSize: CGFloat = 900
        let gap: CGFloat = 24
        let canvasW = Int(CGFloat(columns) * cellSize + CGFloat(columns + 1) * gap)
        let canvasH = Int(CGFloat(rows) * cellSize + CGFloat(rows + 1) * gap)

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: canvasW,
                  height: canvasH,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        ctx.setFillColor(CGColor(red: 0.97, green: 0.97, blue: 0.98, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: canvasW, height: canvasH))

        for (index, img) in images.enumerated() {
            let col = index % columns
            let rowFromTop = index / columns
            let rowFromBottom = (rows - 1) - rowFromTop
            let cellRect = CGRect(
                x: gap + CGFloat(col) * (cellSize + gap),
                y: gap + CGFloat(rowFromBottom) * (cellSize + gap),
                width: cellSize,
                height: cellSize
            )

            ctx.saveGState()
            let clipPath = CGPath(roundedRect: cellRect, cornerWidth: 28, cornerHeight: 28, transform: nil)
            ctx.addPath(clipPath)
            ctx.clip()

            // Aspect-fill into the cell
            let imgW = CGFloat(img.width)
            let imgH = CGFloat(img.height)
            let scale = max(cellRect.width / max(imgW, 1), cellRect.height / max(imgH, 1))
            let drawW = imgW * scale
            let drawH = imgH * scale
            let drawRect = CGRect(
                x: cellRect.midX - drawW / 2,
                y: cellRect.midY - drawH / 2,
                width: drawW,
                height: drawH
            )
            ctx.interpolationQuality = .high
            ctx.draw(img, in: drawRect)
            ctx.restoreGState()
        }

        guard let finalCG = ctx.makeImage() else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let destURL = outputDir.appending(
            path: "Collage_\(UUID().uuidString.prefix(6)).\(format.fileExtension)",
            directoryHint: .notDirectory
        )
        guard writeCGImage(finalCG, to: destURL, utType: format.utType) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        return makeOutputFile(url: destURL, filename: "Collage.\(format.fileExtension)")
    }

    // MARK: - 6. Add Clean Text Watermark to Images (CoreGraphics + CoreText)

    static func watermarkImages(
        _ files: [IntentFile],
        text: String
    ) async throws -> [StudioOutputFile] {
        let label = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let watermarkText = label.isEmpty ? "MyConverter Studio" : label
        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext()
        var outputs: [StudioOutputFile] = []

        for file in files {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let stem = safeStem(from: file.filename, fallback: "watermarked")
            let ext = src.url.pathExtension.lowercased() == "png" ? "png" : "jpg"
            let utType: UTType = ext == "png" ? .png : .jpeg
            let destURL = outputDir.appending(
                path: "\(stem)_watermark_\(UUID().uuidString.prefix(6)).\(ext)",
                directoryHint: .notDirectory
            )

            let ok: Bool = SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let cgImage = loadOrientedCGImage(from: src.url, context: ciContext),
                      let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                      let ctx = CGContext(
                          data: nil,
                          width: cgImage.width,
                          height: cgImage.height,
                          bitsPerComponent: 8,
                          bytesPerRow: 0,
                          space: colorSpace,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                      ) else {
                    return false
                }

                let width = CGFloat(cgImage.width)
                let height = CGFloat(cgImage.height)
                ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

                let fontSize = max(18, min(width, height) * 0.042)
                let font = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, fontSize, nil)
                let whiteColor = CGColor(red: 1, green: 1, blue: 1, alpha: 0.78)
                let attributes: [NSAttributedString.Key: Any] = [
                    NSAttributedString.Key(kCTFontAttributeName as String): font,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): whiteColor
                ]
                let attributed = NSAttributedString(string: watermarkText, attributes: attributes)
                let line = CTLineCreateWithAttributedString(attributed)
                let lineBounds = CTLineGetBoundsWithOptions(line, [])
                let margin = max(20, min(width, height) * 0.035)

                ctx.saveGState()
                ctx.setShadow(
                    offset: CGSize(width: 0, height: -2),
                    blur: 6,
                    color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.55)
                )
                ctx.textPosition = CGPoint(
                    x: max(margin, width - lineBounds.width - margin),
                    y: margin - lineBounds.origin.y
                )
                CTLineDraw(line, ctx)
                ctx.restoreGState()

                guard let resultCG = ctx.makeImage() else { return false }
                return writeCGImage(resultCG, to: destURL, utType: utType)
            }

            if ok {
                outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_watermarked.\(ext)"))
            }
        }

        if outputs.isEmpty { throw StudioAdvancedEngineError.imageProcessingFailed }
        return outputs
    }

    // MARK: - 7. Photo Slideshow Video (+ Optional Audio Soundtrack)

    static func createSlideshowVideo(
        imageFiles: [IntentFile],
        audioFile: IntentFile?,
        secondsPerPhoto: Double = 2.5
    ) async throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext()
        var images: [CGImage] = []

        for file in imageFiles {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "jpg")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }
            let loaded: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                loadOrientedCGImage(from: src.url, context: ciContext)
            }
            if let loaded { images.append(loaded) }
        }

        guard !images.isEmpty else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let videoSize = CGSize(width: 1920, height: 1080)
        let fps: Int32 = 30
        let clampedSeconds = max(0.5, min(secondsPerPhoto, 15.0))
        let framesPerImage = max(1, Int((clampedSeconds * Double(fps)).rounded()))

        let silentURL = outputDir.appending(
            path: "Slideshow_raw_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )
        try? OutputPathUtilities.removeFileIfExists(at: silentURL)

        let writer = try AVAssetWriter(outputURL: silentURL, fileType: .mp4)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(videoSize.width),
            AVVideoHeightKey: Int(videoSize.height)
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        input.expectsMediaDataInRealTime = false

        let pixelAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
            kCVPixelBufferWidthKey as String: Int(videoSize.width),
            kCVPixelBufferHeightKey as String: Int(videoSize.height)
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: pixelAttrs
        )
        guard writer.canAdd(input) else { throw StudioAdvancedEngineError.exportFailed }
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        var frameIndex: Int64 = 0
        for cgImage in images {
            try Task.checkCancellation()
            guard let pixelBuffer = makeLetterboxedPixelBuffer(from: cgImage, canvasSize: videoSize) else {
                continue
            }
            // Write start frame and end-hold frame for each slide (super fast encoding!)
            for offset in [0, max(1, framesPerImage - 1)] {
                while !input.isReadyForMoreMediaData {
                    try await Task.sleep(for: .milliseconds(8))
                }
                let pts = CMTime(value: frameIndex + Int64(offset), timescale: fps)
                adaptor.append(pixelBuffer, withPresentationTime: pts)
            }
            frameIndex += Int64(framesPerImage)
        }

        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw StudioAdvancedEngineError.exportFailed
        }

        // If an audio file was also attached, mux the soundtrack onto the slideshow!
        if let audioFile {
            let finalURL = outputDir.appending(
                path: "Slideshow_\(UUID().uuidString.prefix(6)).mp4",
                directoryHint: .notDirectory
            )
            let audioSrc = try materialize(audioFile, fallbackExtension: "m4a")
            defer {
                try? OutputPathUtilities.removeFileIfExists(at: silentURL)
                if audioSrc.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: audioSrc.url) }
            }

            try await SecurityScopedResourceAccess.withAccess(to: audioSrc.url) {
                let videoAsset = AVURLAsset(url: silentURL)
                let audioAsset = AVURLAsset(url: audioSrc.url)
                let vDur = try await videoAsset.load(.duration)
                let aDur = try await audioAsset.load(.duration)
                guard let vTrack = try await videoAsset.loadTracks(withMediaType: .video).first,
                      let aTrack = try await audioAsset.loadTracks(withMediaType: .audio).first else {
                    throw StudioAdvancedEngineError.exportFailed
                }

                let comp = AVMutableComposition()
                guard let cv = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
                      let ca = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                    throw StudioAdvancedEngineError.exportFailed
                }
                try cv.insertTimeRange(CMTimeRange(start: .zero, duration: vDur), of: vTrack, at: .zero)
                try ca.insertTimeRange(CMTimeRange(start: .zero, duration: CMTimeMinimum(vDur, aDur)), of: aTrack, at: .zero)

                guard let exporter = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else {
                    throw StudioAdvancedEngineError.exportFailed
                }
                exporter.shouldOptimizeForNetworkUse = true
                try await exporter.export(to: finalURL, as: .mp4)
            }
            return makeOutputFile(url: finalURL, filename: "Slideshow.mp4")
        }

        return makeOutputFile(url: silentURL, filename: "Slideshow.mp4")
    }

    // MARK: - 8. Merge Multiple Audio Clips

    static func mergeAudioClips(_ files: [IntentFile]) async throws -> StudioOutputFile {
        guard files.count >= 2 else {
            throw StudioAdvancedEngineError.needsAtLeastTwoAudioClips
        }

        let outputDir = try studioOutputDirectory()
        let composition = AVMutableComposition()
        guard let compAudio = composition.addMutableTrack(
            withMediaType: .audio,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw StudioAdvancedEngineError.exportFailed
        }

        var cursor = CMTime.zero
        for file in files {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "m4a")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            try await SecurityScopedResourceAccess.withAccess(to: src.url) {
                let asset = AVURLAsset(url: src.url)
                let duration = try await asset.load(.duration)
                guard duration.isValid, CMTimeGetSeconds(duration) > 0,
                      let track = try await asset.loadTracks(withMediaType: .audio).first else {
                    return
                }
                try compAudio.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: track, at: cursor)
                cursor = CMTimeAdd(cursor, duration)
            }
        }

        guard CMTimeGetSeconds(cursor) > 0 else {
            throw StudioAdvancedEngineError.noAudioTrackFound
        }

        let destURL = outputDir.appending(
            path: "MergedAudio_\(UUID().uuidString.prefix(6)).m4a",
            directoryHint: .notDirectory
        )
        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetAppleM4A) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        try await session.export(to: destURL, as: .m4a)
        return makeOutputFile(url: destURL, filename: "MergedAudio.m4a")
    }

    // MARK: - 9. Trim Audio Clip

    static func trimAudio(
        _ file: IntentFile,
        startSeconds: Double,
        endSeconds: Double
    ) async throws -> (output: StudioOutputFile, start: Double, end: Double) {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "audio")
        let destURL = outputDir.appending(
            path: "\(stem)_trim_\(UUID().uuidString.prefix(6)).m4a",
            directoryHint: .notDirectory
        )

        let (clampedStart, clampedEnd): (Double, Double) = try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            let duration = try await asset.load(.duration)
            let total = CMTimeGetSeconds(duration)
            guard total.isFinite, total > 0.1 else {
                throw StudioAdvancedEngineError.noAudioTrackFound
            }
            let s = max(0, min(startSeconds, total - 0.1))
            let e = max(s + 0.1, min(endSeconds, total))

            guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            session.timeRange = CMTimeRange(
                start: CMTime(seconds: s, preferredTimescale: 600),
                end: CMTime(seconds: e, preferredTimescale: 600)
            )
            try await session.export(to: destURL, as: .m4a)
            return (s, e)
        }

        return (makeOutputFile(url: destURL, filename: "\(stem)_trimmed.m4a"), clampedStart, clampedEnd)
    }

    // MARK: - 10. Rotate Video (90° / 180° / 270°)

    static func rotateVideo(
        _ file: IntentFile,
        clockwiseDegrees: Int
    ) async throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let normalizedDeg = ((clockwiseDegrees % 360) + 360) % 360
        let destURL = outputDir.appending(
            path: "\(stem)_rot\(normalizedDeg)_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            let duration = try await asset.load(.duration)
            guard let vTrack = try await asset.loadTracks(withMediaType: .video).first else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }
            let existingTransform = try await vTrack.load(.preferredTransform)
            let radians = CGFloat(normalizedDeg) * .pi / 180.0
            let rotatedTransform = existingTransform.concatenating(CGAffineTransform(rotationAngle: radians))

            let comp = AVMutableComposition()
            let fullRange = CMTimeRange(start: .zero, duration: duration)
            guard let cv = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            try cv.insertTimeRange(fullRange, of: vTrack, at: .zero)
            cv.preferredTransform = rotatedTransform

            if let aTrack = try await asset.loadTracks(withMediaType: .audio).first,
               let ca = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                try ca.insertTimeRange(fullRange, of: aTrack, at: .zero)
            }

            if let passthrough = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetPassthrough) {
                passthrough.shouldOptimizeForNetworkUse = true
                if (try? await passthrough.export(to: destURL, as: .mp4)) != nil {
                    return
                }
                try? OutputPathUtilities.removeFileIfExists(at: destURL)
            }

            guard let fallback = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            fallback.shouldOptimizeForNetworkUse = true
            try await fallback.export(to: destURL, as: .mp4)
        }

        return makeOutputFile(url: destURL, filename: "\(stem)_rot\(normalizedDeg).mp4")
    }

    // MARK: - 11. Extract PDF Page Range or Split Pages into Separate PDFs

    static func extractPDFPages(
        _ file: IntentFile,
        startPage: Int?,
        endPage: Int?,
        splitIndividually: Bool
    ) async throws -> [StudioOutputFile] {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "pdf")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "document")

        return try SecurityScopedResourceAccess.withAccess(to: src.url) {
            guard let doc = PDFDocument(url: src.url), doc.pageCount > 0 else {
                throw StudioAdvancedEngineError.invalidPDF
            }

            let totalPages = doc.pageCount
            let startIdx = max(0, min((startPage ?? 1) - 1, totalPages - 1))
            let endIdx = max(startIdx, min((endPage ?? totalPages) - 1, totalPages - 1))

            if splitIndividually {
                var outputs: [StudioOutputFile] = []
                let limitEnd = min(endIdx, startIdx + 49)
                for idx in startIdx...limitEnd {
                    try Task.checkCancellation()
                    guard let page = doc.page(at: idx) else { continue }
                    let single = PDFDocument()
                    single.insert(page, at: 0)
                    let destURL = outputDir.appending(
                        path: "\(stem)_p\(idx + 1)_\(UUID().uuidString.prefix(5)).pdf",
                        directoryHint: .notDirectory
                    )
                    if single.write(to: destURL) {
                        outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_page\(idx + 1).pdf"))
                    }
                }
                if outputs.isEmpty { throw StudioAdvancedEngineError.exportFailed }
                return outputs
            } else {
                let subset = PDFDocument()
                var insertPos = 0
                for idx in startIdx...endIdx {
                    try Task.checkCancellation()
                    if let page = doc.page(at: idx) {
                        subset.insert(page, at: insertPos)
                        insertPos += 1
                    }
                }
                guard insertPos > 0 else { throw StudioAdvancedEngineError.invalidPDF }
                let rangeTag = startIdx == endIdx ? "p\(startIdx + 1)" : "p\(startIdx + 1)-\(endIdx + 1)"
                let destURL = outputDir.appending(
                    path: "\(stem)_\(rangeTag)_\(UUID().uuidString.prefix(6)).pdf",
                    directoryHint: .notDirectory
                )
                guard subset.write(to: destURL) else {
                    throw StudioAdvancedEngineError.exportFailed
                }
                return [makeOutputFile(url: destURL, filename: "\(stem)_\(rangeTag).pdf")]
            }
        }
    }

    // MARK: - 12. Bundle Files into a Native ZIP Archive (macOS + iOS)

    static func createZIPArchive(
        _ files: [IntentFile],
        archiveName: String? = nil
    ) async throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let stagingDir = URL.temporaryDirectory.appending(
            path: "StudioZipStage_\(UUID().uuidString.prefix(8))",
            directoryHint: .isDirectory
        )
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true, attributes: nil)
        defer { try? FileManager.default.removeItem(at: stagingDir) }

        var usedNames = Set<String>()
        for (index, file) in files.enumerated() {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "dat")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let rawLeaf = URL(filePath: file.filename).lastPathComponent
            let rawName = rawLeaf.isEmpty || rawLeaf == "/" ? "file_\(index + 1)" : rawLeaf
            var targetName = rawName
            if usedNames.contains(targetName) {
                let stem = URL(filePath: rawName).deletingPathExtension().lastPathComponent
                let ext = URL(filePath: rawName).pathExtension
                targetName = ext.isEmpty ? "\(stem)_\(index + 1)" : "\(stem)_\(index + 1).\(ext)"
            }
            usedNames.insert(targetName)

            let stagedURL = stagingDir.appending(path: targetName, directoryHint: .notDirectory)
            try SecurityScopedResourceAccess.withAccess(to: src.url) {
                try FileManager.default.copyItem(at: src.url, to: stagedURL)
            }
        }

        let cleanName = (archiveName ?? "StudioArchive")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
        let baseName = cleanName.isEmpty ? "StudioArchive" : cleanName
        let finalBase = baseName.lowercased().hasSuffix(".zip") ? String(baseName.dropLast(4)) : baseName
        let destURL = outputDir.appending(
            path: "\(finalBase)_\(UUID().uuidString.prefix(6)).zip",
            directoryHint: .notDirectory
        )

        var coordinatorError: NSError?
        var copyError: Error?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(readingItemAt: stagingDir, options: .forUploading, error: &coordinatorError) { zippedURL in
            do {
                try? FileManager.default.removeItem(at: destURL)
                try FileManager.default.copyItem(at: zippedURL, to: destURL)
            } catch {
                copyError = error
            }
        }
        if let err = copyError ?? coordinatorError {
            throw err
        }
        return makeOutputFile(url: destURL, filename: "\(finalBase).zip")
    }

    // MARK: - 13. Save AI-Generated Text / Markdown Document

    static func saveTextDocument(
        title: String,
        content: String,
        fileExtension: String = "md"
    ) throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let allowedTextExts: Set<String> = ["txt", "md", "srt", "vtt", "json", "csv", "tsv", "xml", "yaml", "yml", "svg"]
        let lowerExt = fileExtension.lowercased()
        let ext = allowedTextExts.contains(lowerExt) ? lowerExt : "md"
        let cleanStem = title
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        let stem = cleanStem.isEmpty ? "StudioNote" : String(cleanStem.prefix(48))
        let destURL = outputDir.appending(
            path: "\(stem)_\(UUID().uuidString.prefix(6)).\(ext)",
            directoryHint: .notDirectory
        )
        try content.write(to: destURL, atomically: true, encoding: .utf8)
        return makeOutputFile(url: destURL, filename: "\(stem).\(ext)")
    }

    // MARK: - 14. Aspect-Fit Canvas Padding (Social Frames Without Cropping)

    static func padImagesToAspectRatio(
        _ files: [IntentFile],
        aspectRatio: String,
        backgroundStyle: String = "white"
    ) async throws -> [StudioOutputFile] {
        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext()
        var outputs: [StudioOutputFile] = []

        let targetRatio: CGFloat = switch aspectRatio {
        case "16:9": 16.0 / 9.0
        case "9:16": 9.0 / 16.0
        case "4:5": 4.0 / 5.0
        case "4:3": 4.0 / 3.0
        default: 1.0
        }

        for file in files {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "jpg")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let stem = safeStem(from: file.filename, fallback: "framed")
            let ext = src.url.pathExtension.lowercased() == "png" ? "png" : "jpg"
            let utType: UTType = ext == "png" ? .png : .jpeg
            let destURL = outputDir.appending(
                path: "\(stem)_fit_\(UUID().uuidString.prefix(6)).\(ext)",
                directoryHint: .notDirectory
            )

            let ok: Bool = SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let cgImage = loadOrientedCGImage(from: src.url, context: ciContext) else { return false }
                let imgW = CGFloat(cgImage.width)
                let imgH = CGFloat(cgImage.height)
                guard imgW > 0, imgH > 0 else { return false }

                let currentRatio = imgW / imgH
                let canvasW: CGFloat
                let canvasH: CGFloat
                if currentRatio > targetRatio {
                    canvasW = imgW
                    canvasH = imgW / targetRatio
                } else {
                    canvasH = imgH
                    canvasW = imgH * targetRatio
                }

                let pixelW = max(1, Int(canvasW.rounded()))
                let pixelH = max(1, Int(canvasH.rounded()))
                guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                      let ctx = CGContext(
                          data: nil,
                          width: pixelW,
                          height: pixelH,
                          bitsPerComponent: 8,
                          bytesPerRow: 0,
                          space: colorSpace,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                      ) else {
                    return false
                }

                let canvasRect = CGRect(x: 0, y: 0, width: CGFloat(pixelW), height: CGFloat(pixelH))
                let style = backgroundStyle.lowercased()
                if style == "blur",
                   let blurFilter = CIFilter(name: "CIGaussianBlur") {
                    let ciBase = CIImage(cgImage: cgImage)
                    blurFilter.setValue(ciBase.clampedToExtent(), forKey: kCIInputImageKey)
                    blurFilter.setValue(max(18.0, min(imgW, imgH) * 0.035), forKey: kCIInputRadiusKey)
                    if let blurredCI = blurFilter.outputImage?.cropped(to: ciBase.extent),
                       let blurredCG = ciContext.createCGImage(blurredCI, from: ciBase.extent) {
                        let fillScale = max(canvasRect.width / imgW, canvasRect.height / imgH)
                        let bgW = imgW * fillScale
                        let bgH = imgH * fillScale
                        let bgRect = CGRect(
                            x: (canvasRect.width - bgW) / 2,
                            y: (canvasRect.height - bgH) / 2,
                            width: bgW,
                            height: bgH
                        )
                        ctx.draw(blurredCG, in: bgRect)
                    } else {
                        ctx.setFillColor(CGColor(red: 0.08, green: 0.08, blue: 0.09, alpha: 1))
                        ctx.fill(canvasRect)
                    }
                } else if style == "black" {
                    ctx.setFillColor(CGColor(red: 0.04, green: 0.04, blue: 0.05, alpha: 1))
                    ctx.fill(canvasRect)
                } else {
                    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
                    ctx.fill(canvasRect)
                }

                let drawRect = CGRect(
                    x: (canvasRect.width - imgW) / 2,
                    y: (canvasRect.height - imgH) / 2,
                    width: imgW,
                    height: imgH
                )
                ctx.interpolationQuality = .high
                ctx.draw(cgImage, in: drawRect)

                guard let finalCG = ctx.makeImage() else { return false }
                return writeCGImage(finalCG, to: destURL, utType: utType)
            }

            if ok {
                outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_fit.\(ext)"))
            }
        }

        if outputs.isEmpty { throw StudioAdvancedEngineError.imageProcessingFailed }
        return outputs
    }

    // MARK: - 15. Adjust Audio Volume & Smooth Fade-In / Fade-Out (AVMutableAudioMix)

    static func adjustAudioVolume(
        _ file: IntentFile,
        volumeMultiplier: Float,
        fadeInSeconds: Double,
        fadeOutSeconds: Double
    ) async throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "audio")
        let destURL = outputDir.appending(
            path: "\(stem)_mix_\(UUID().uuidString.prefix(6)).m4a",
            directoryHint: .notDirectory
        )

        try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            let duration = try await asset.load(.duration)
            let totalSec = CMTimeGetSeconds(duration)
            guard totalSec.isFinite, totalSec > 0.1,
                  let audioTrack = try await asset.loadTracks(withMediaType: .audio).first else {
                throw StudioAdvancedEngineError.noAudioTrackFound
            }

            let clampedVolume = max(0.05, min(volumeMultiplier, 2.0))
            let params = AVMutableAudioMixInputParameters(track: audioTrack)
            params.setVolume(clampedVolume, at: .zero)

            let fadeIn = max(0, min(fadeInSeconds, totalSec / 2))
            if fadeIn > 0.05 {
                params.setVolumeRamp(
                    fromStartVolume: 0.0,
                    toEndVolume: clampedVolume,
                    timeRange: CMTimeRange(
                        start: .zero,
                        duration: CMTime(seconds: fadeIn, preferredTimescale: 600)
                    )
                )
            }

            let fadeOut = max(0, min(fadeOutSeconds, totalSec / 2))
            if fadeOut > 0.05 {
                let startFadeOut = max(0, totalSec - fadeOut)
                params.setVolumeRamp(
                    fromStartVolume: clampedVolume,
                    toEndVolume: 0.0,
                    timeRange: CMTimeRange(
                        start: CMTime(seconds: startFadeOut, preferredTimescale: 600),
                        duration: CMTime(seconds: fadeOut, preferredTimescale: 600)
                    )
                )
            }

            let mix = AVMutableAudioMix()
            mix.inputParameters = [params]

            guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            session.audioMix = mix
            try await session.export(to: destURL, as: .m4a)
        }

        return makeOutputFile(url: destURL, filename: "\(stem)_adjusted.m4a")
    }

    // MARK: - 16. Vision Privacy Face Blur / Mosaic (CoreImage + Vision)

    static func blurFacesInImages(
        _ files: [IntentFile],
        mosaic: Bool = true
    ) async throws -> (outputs: [StudioOutputFile], totalFacesDetected: Int) {
        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext()
        var outputs: [StudioOutputFile] = []
        var totalFaces = 0

        for file in files {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "jpg")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let stem = safeStem(from: file.filename, fallback: "redacted")
            let ext = src.url.pathExtension.lowercased() == "png" ? "png" : "jpg"
            let utType: UTType = ext == "png" ? .png : .jpeg
            let destURL = outputDir.appending(
                path: "\(stem)_redacted_\(UUID().uuidString.prefix(6)).\(ext)",
                directoryHint: .notDirectory
            )

            let loadedCG: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                loadOrientedCGImage(from: src.url, context: ciContext)
            }
            guard let cgImage = loadedCG else { continue }

            let request = DetectFaceRectanglesRequest()
            let observations = (try? await request.perform(on: cgImage)) ?? []
            totalFaces += observations.count

            let imgW = CGFloat(cgImage.width)
            let imgH = CGFloat(cgImage.height)
            let baseCI = CIImage(cgImage: cgImage)
            let outputCG: CGImage?

            if observations.isEmpty {
                outputCG = cgImage
            } else {
                // Build a soft oval mask covering every detected face
                guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                      let maskCtx = CGContext(
                          data: nil,
                          width: cgImage.width,
                          height: cgImage.height,
                          bitsPerComponent: 8,
                          bytesPerRow: 0,
                          space: colorSpace,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                      ) else {
                    continue
                }
                maskCtx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
                maskCtx.fill(CGRect(x: 0, y: 0, width: imgW, height: imgH))
                maskCtx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))

                for face in observations {
                    let box = face.boundingBox.toImageCoordinates(
                        CGSize(width: imgW, height: imgH),
                        origin: .lowerLeft
                    )
                    let padded = box.insetBy(dx: -box.width * 0.14, dy: -box.height * 0.18)
                    maskCtx.fillEllipse(in: padded)
                }

                guard let maskCG = maskCtx.makeImage() else { continue }
                let maskCI = CIImage(cgImage: maskCG)

                let anonymizedCI: CIImage
                if mosaic, let pixellate = CIFilter(name: "CIPixellate") {
                    pixellate.setValue(baseCI.clampedToExtent(), forKey: kCIInputImageKey)
                    pixellate.setValue(max(14.0, min(imgW, imgH) * 0.026), forKey: kCIInputScaleKey)
                    anonymizedCI = (pixellate.outputImage ?? baseCI).cropped(to: baseCI.extent)
                } else if let blur = CIFilter(name: "CIGaussianBlur") {
                    blur.setValue(baseCI.clampedToExtent(), forKey: kCIInputImageKey)
                    blur.setValue(max(16.0, min(imgW, imgH) * 0.028), forKey: kCIInputRadiusKey)
                    anonymizedCI = (blur.outputImage ?? baseCI).cropped(to: baseCI.extent)
                } else {
                    anonymizedCI = baseCI
                }

                let blended: CIImage
                if let blend = CIFilter(name: "CIBlendWithMask") {
                    blend.setValue(anonymizedCI, forKey: kCIInputImageKey)
                    blend.setValue(baseCI, forKey: kCIInputBackgroundImageKey)
                    blend.setValue(maskCI, forKey: kCIInputMaskImageKey)
                    blended = blend.outputImage ?? baseCI
                } else {
                    blended = baseCI
                }
                outputCG = ciContext.createCGImage(blended, from: baseCI.extent)
            }

            if let finalCG = outputCG, writeCGImage(finalCG, to: destURL, utType: utType) {
                outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_redacted.\(ext)"))
            }
        }

        if outputs.isEmpty { throw StudioAdvancedEngineError.imageProcessingFailed }
        return (outputs, totalFaces)
    }

    // MARK: - 17. Vision QR & Barcode Scanner

    static func scanBarcodes(_ files: [IntentFile]) async throws -> String {
        let ciContext = CIContext()
        var findings: [String] = []

        for file in files {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let loadedCG: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                loadOrientedCGImage(from: src.url, context: ciContext)
            }
            guard let cgImage = loadedCG else { continue }

            let request = DetectBarcodesRequest()
            let observations = (try? await request.perform(on: cgImage)) ?? []
            for obs in observations {
                if let payload = obs.payloadString, !payload.isEmpty {
                    let symbology = String(describing: obs.symbology)
                    if files.count > 1 {
                        findings.append("[\(file.filename) · \(symbology)] \(payload)")
                    } else {
                        findings.append(payload)
                    }
                }
            }
        }
        return findings.joined(separator: "\n")
    }

    // MARK: - 18. Generate High-Resolution QR Code PNG (CoreImage)

    static func generateQRCode(
        content: String,
        size: Int = 1024
    ) throws -> StudioOutputFile {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let data = trimmed.data(using: .utf8),
              let filter = CIFilter(name: "CIQRCodeGenerator") else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let qrCI = filter.outputImage else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let targetPx = max(256, min(size, 2048))
        let margin = CGFloat(targetPx) * 0.08
        let usable = CGFloat(targetPx) - margin * 2
        let scale = usable / max(qrCI.extent.width, 1)
        let scaledCI = qrCI.transformed(by: CGAffineTransform(scaleX: scale, y: scale))

        let ciContext = CIContext()
        guard let qrCG = ciContext.createCGImage(scaledCI, from: scaledCI.extent),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: targetPx,
                  height: targetPx,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: targetPx, height: targetPx))
        ctx.interpolationQuality = .none
        ctx.draw(qrCG, in: CGRect(x: margin, y: margin, width: usable, height: usable))

        guard let finalCG = ctx.makeImage() else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let outputDir = try studioOutputDirectory()
        let destURL = outputDir.appending(
            path: "QRCode_\(UUID().uuidString.prefix(6)).png",
            directoryHint: .notDirectory
        )
        guard writeCGImage(finalCG, to: destURL, utType: .png) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        return makeOutputFile(url: destURL, filename: "QRCode.png")
    }

    // MARK: - 19. Video Storyboard / Contact Sheet Grid

    static func createVideoStoryboard(
        _ file: IntentFile,
        frameCount: Int = 6,
        format: ThumbnailImageFormatChoice = .jpeg
    ) async throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "storyboard")
        let count = max(4, min(frameCount, 12))

        let frames: [CGImage] = try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            let duration = try await asset.load(.duration)
            let totalSec = CMTimeGetSeconds(duration)
            guard totalSec.isFinite, totalSec > 0.1 else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }

            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 960, height: 540)

            var captured: [CGImage] = []
            for idx in 0..<count {
                try Task.checkCancellation()
                let fraction = (Double(idx) + 0.5) / Double(count)
                let time = CMTime(seconds: totalSec * fraction, preferredTimescale: 600)
                if let result = try? await generator.image(at: time) {
                    captured.append(result.image)
                }
            }
            return captured
        }

        guard !frames.isEmpty else {
            throw StudioAdvancedEngineError.noVideoTrackFound
        }

        let cols = frames.count <= 4 ? 2 : (frames.count <= 9 ? 3 : 4)
        let rows = Int(ceil(Double(frames.count) / Double(cols)))
        let cellW: CGFloat = 640
        let cellH: CGFloat = 360
        let gap: CGFloat = 18
        let canvasW = Int(CGFloat(cols) * cellW + CGFloat(cols + 1) * gap)
        let canvasH = Int(CGFloat(rows) * cellH + CGFloat(rows + 1) * gap)

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: canvasW,
                  height: canvasH,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        ctx.setFillColor(CGColor(red: 0.08, green: 0.08, blue: 0.10, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: canvasW, height: canvasH))

        for (index, img) in frames.enumerated() {
            let col = index % cols
            let rowFromTop = index / cols
            let rowFromBottom = (rows - 1) - rowFromTop
            let rect = CGRect(
                x: gap + CGFloat(col) * (cellW + gap),
                y: gap + CGFloat(rowFromBottom) * (cellH + gap),
                width: cellW,
                height: cellH
            )
            ctx.saveGState()
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 16, cornerHeight: 16, transform: nil))
            ctx.clip()

            let imgW = CGFloat(img.width)
            let imgH = CGFloat(img.height)
            let scale = max(rect.width / max(imgW, 1), rect.height / max(imgH, 1))
            let drawW = imgW * scale
            let drawH = imgH * scale
            let drawRect = CGRect(
                x: rect.midX - drawW / 2,
                y: rect.midY - drawH / 2,
                width: drawW,
                height: drawH
            )
            ctx.interpolationQuality = .high
            ctx.draw(img, in: drawRect)
            ctx.restoreGState()
        }

        guard let finalCG = ctx.makeImage() else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        let destURL = outputDir.appending(
            path: "\(stem)_storyboard_\(UUID().uuidString.prefix(6)).\(format.fileExtension)",
            directoryHint: .notDirectory
        )
        guard writeCGImage(finalCG, to: destURL, utType: format.utType) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        return makeOutputFile(url: destURL, filename: "\(stem)_storyboard.\(format.fileExtension)")
    }

    // MARK: - 20. Reverse PDF Page Order or Remove Specific Page

    static func modifyPDFPages(
        _ file: IntentFile,
        reverseOrder: Bool,
        removePageNumber: Int?
    ) async throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "pdf")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "document")
        let suffix = reverseOrder ? "reversed" : "edited"
        let destURL = outputDir.appending(
            path: "\(stem)_\(suffix)_\(UUID().uuidString.prefix(6)).pdf",
            directoryHint: .notDirectory
        )

        try SecurityScopedResourceAccess.withAccess(to: src.url) {
            guard let doc = PDFDocument(url: src.url), doc.pageCount > 0 else {
                throw StudioAdvancedEngineError.invalidPDF
            }

            var indices = Array(0..<doc.pageCount)
            if let removeNum = removePageNumber, removeNum >= 1, removeNum <= doc.pageCount {
                indices.removeAll { $0 == removeNum - 1 }
            }
            if reverseOrder {
                indices.reverse()
            }
            guard !indices.isEmpty else {
                throw StudioAdvancedEngineError.invalidPDF
            }

            let outDoc = PDFDocument()
            for (pos, idx) in indices.enumerated() {
                if let page = doc.page(at: idx) {
                    outDoc.insert(page, at: pos)
                }
            }
            guard outDoc.write(to: destURL) else {
                throw StudioAdvancedEngineError.exportFailed
            }
        }

        return makeOutputFile(url: destURL, filename: "\(stem)_\(suffix).pdf")
    }

    // MARK: - 21. Read Attached Text / Subtitle / Markdown / JSON / CSV File

    static func readTextFile(_ file: IntentFile) throws -> String {
        let src = try materialize(file, fallbackExtension: "txt")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        return try SecurityScopedResourceAccess.withAccess(to: src.url) {
            let data = try Data(contentsOf: src.url)
            return decodeTextData(data)
        }
    }

    /// Codex-style targeted text reader supporting keyword search (`searchQuery`) and 1-based
    /// line-range slicing (`startLine`/`lineCount`) so Apple Intelligence can inspect large logs,
    /// CSVs, JSONs, or transcripts without overflowing the on-device context window.
    static func readTextFileExcerpt(
        _ file: IntentFile,
        searchQuery: String? = nil,
        startLine: Int? = nil,
        lineCount: Int? = nil
    ) throws -> String {
        let full = try readTextFile(file)
        let query = searchQuery?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !query.isEmpty || startLine != nil || lineCount != nil else {
            return full
        }

        let normalized = full.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let allLines = normalized.components(separatedBy: "\n")
        guard !allLines.isEmpty else { return "" }

        if !query.isEmpty {
            let lowerQuery = query.lowercased()
            var matched: [String] = []
            for (idx, line) in allLines.enumerated() {
                if line.lowercased().contains(lowerQuery) {
                    matched.append("L\(idx + 1): \(line)")
                    if matched.count >= 40 { break }
                }
            }
            if matched.isEmpty {
                return "No lines matching \"\(query)\" in \(file.filename) (\(allLines.count) lines total)."
            }
            return "Matches for \"\(query)\" in \(file.filename) (\(matched.count) shown of \(allLines.count) lines):\n"
                + matched.joined(separator: "\n")
        }

        let first = max(1, min(startLine ?? 1, allLines.count))
        let count = max(1, min(lineCount ?? 80, 200))
        let end = min(allLines.count, first + count - 1)
        let slice = (first...end).map { num in
            "L\(num): \(allLines[num - 1])"
        }
        return "Lines \(first)-\(end) of \(allLines.count) in \(file.filename):\n"
            + slice.joined(separator: "\n")
    }

    /// Decodes text files cleanly across UTF-8, UTF-16, Korean CP949/EUC-KR (Excel CSV & SRT),
    /// Shift-JIS, and ISO-Latin-1 so non-UTF-8 documents never render as garbled mojibake.
    static func decodeTextData(_ data: Data) -> String {
        func stripBOM(_ text: String) -> String {
            text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        }
        if let utf8 = String(data: data, encoding: .utf8) {
            return stripBOM(utf8)
        }
        // Check UTF-16 BOM or UTF-16 encoding
        if data.count >= 2, (data[0] == 0xFF && data[1] == 0xFE) || (data[0] == 0xFE && data[1] == 0xFF),
           let utf16 = String(data: data, encoding: .utf16) {
            return stripBOM(utf16)
        }
        let cp949 = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.dosKorean.rawValue)
            )
        )
        if let kr = String(data: data, encoding: cp949) {
            return kr
        }
        let eucKR = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.EUC_KR.rawValue)
            )
        )
        if let kr2 = String(data: data, encoding: eucKR) {
            return kr2
        }
        if let sjis = String(data: data, encoding: .shiftJIS) {
            return sjis
        }
        if let latin1 = String(data: data, encoding: .isoLatin1) {
            return latin1
        }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: - 22. Extract Dominant Color Palette + Render Swatch Card PNG

    static func extractColorPalette(
        _ file: IntentFile,
        colorCount: Int = 5
    ) async throws -> (output: StudioOutputFile, hexList: [String]) {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "png")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "palette")
        let targetCount = max(3, min(colorCount, 8))
        let ciContext = CIContext()

        let rgbColors: [(r: Int, g: Int, b: Int)] = try SecurityScopedResourceAccess.withAccess(to: src.url) {
            guard let cgImage = loadOrientedCGImage(from: src.url, context: ciContext) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }

            // Downsample to 48x48 for fast, deterministic quantized color clustering
            let sampleSize = 48
            var pixels = [UInt8](repeating: 0, count: sampleSize * sampleSize * 4)
            guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                  let ctx = CGContext(
                      data: &pixels,
                      width: sampleSize,
                      height: sampleSize,
                      bitsPerComponent: 8,
                      bytesPerRow: sampleSize * 4,
                      space: colorSpace,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            ctx.interpolationQuality = .medium
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: sampleSize, height: sampleSize))

            // 4-bit per channel quantization buckets
            var buckets: [Int: (count: Int, rSum: Int, gSum: Int, bSum: Int)] = [:]
            for idx in stride(from: 0, to: pixels.count, by: 4) {
                let a = Int(pixels[idx + 3])
                guard a > 40 else { continue }
                let r = Int(pixels[idx])
                let g = Int(pixels[idx + 1])
                let b = Int(pixels[idx + 2])
                let key = ((r >> 4) << 8) | ((g >> 4) << 4) | (b >> 4)
                var entry = buckets[key] ?? (0, 0, 0, 0)
                entry.count += 1
                entry.rSum += r
                entry.gSum += g
                entry.bSum += b
                buckets[key] = entry
            }

            let sorted = buckets.values
                .sorted { $0.count > $1.count }
                .map { (r: $0.rSum / max($0.count, 1), g: $0.gSum / max($0.count, 1), b: $0.bSum / max($0.count, 1)) }

            var distinct: [(r: Int, g: Int, b: Int)] = []
            for candidate in sorted {
                let tooClose = distinct.contains { existing in
                    let dr = existing.r - candidate.r
                    let dg = existing.g - candidate.g
                    let db = existing.b - candidate.b
                    return (dr * dr + dg * dg + db * db) < (42 * 42)
                }
                if !tooClose {
                    distinct.append(candidate)
                    if distinct.count >= targetCount { break }
                }
            }
            if distinct.isEmpty {
                distinct = Array(sorted.prefix(targetCount))
            }
            return distinct
        }

        guard !rgbColors.isEmpty else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let hexList = rgbColors.map { String(format: "#%02X%02X%02X", $0.r, $0.g, $0.b) }

        // Render a crisp Apple-style palette swatch card PNG with HEX labels
        let swatchW: CGFloat = 240
        let cardH: CGFloat = 340
        let pad: CGFloat = 24
        let gap: CGFloat = 14
        let canvasW = Int(pad * 2 + CGFloat(rgbColors.count) * swatchW + CGFloat(max(0, rgbColors.count - 1)) * gap)
        let canvasH = Int(cardH)

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: canvasW,
                  height: canvasH,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        ctx.setFillColor(CGColor(red: 0.98, green: 0.98, blue: 0.99, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: canvasW, height: canvasH))

        let labelFont = CTFontCreateWithName("Menlo-Bold" as CFString, 22, nil)
        let darkText = CGColor(red: 0.14, green: 0.14, blue: 0.16, alpha: 1)

        for (index, rgb) in rgbColors.enumerated() {
            let x = pad + CGFloat(index) * (swatchW + gap)
            let swatchRect = CGRect(x: x, y: 74, width: swatchW, height: cardH - 98)
            ctx.saveGState()
            ctx.addPath(CGPath(roundedRect: swatchRect, cornerWidth: 22, cornerHeight: 22, transform: nil))
            ctx.setFillColor(CGColor(
                red: CGFloat(rgb.r) / 255.0,
                green: CGFloat(rgb.g) / 255.0,
                blue: CGFloat(rgb.b) / 255.0,
                alpha: 1
            ))
            ctx.fillPath()
            ctx.restoreGState()

            let attrs: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): labelFont,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): darkText
            ]
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: hexList[index], attributes: attrs))
            let bounds = CTLineGetBoundsWithOptions(line, [])
            ctx.textPosition = CGPoint(x: x + (swatchW - bounds.width) / 2, y: 30)
            CTLineDraw(line, ctx)
        }

        guard let finalCG = ctx.makeImage() else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        let destURL = outputDir.appending(
            path: "\(stem)_palette_\(UUID().uuidString.prefix(6)).png",
            directoryHint: .notDirectory
        )
        guard writeCGImage(finalCG, to: destURL, utType: .png) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        return (makeOutputFile(url: destURL, filename: "\(stem)_palette.png"), hexList)
    }

    // MARK: - 23. GPU-Accelerated Video Aspect-Ratio Reframing (9:16 / 1:1 / 16:9)

    static func reframeVideo(
        _ file: IntentFile,
        aspectRatio: String,
        backgroundStyle: String = "blur"
    ) async throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let targetSize: CGSize = switch aspectRatio {
        case "9:16": CGSize(width: 1080, height: 1920)
        case "1:1": CGSize(width: 1080, height: 1080)
        case "4:5": CGSize(width: 1080, height: 1350)
        default: CGSize(width: 1920, height: 1080)
        }

        let safeRatioTag = aspectRatio.replacingOccurrences(of: ":", with: "x")
        let destURL = outputDir.appending(
            path: "\(stem)_\(safeRatioTag)_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )
        let style = backgroundStyle.lowercased()

        try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            guard !tracks.isEmpty else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }

            let videoComp = try await makeFilteredVideoComposition(for: asset, renderSize: targetSize) { request in
                let source = request.sourceImage
                let srcW = max(source.extent.width, 1)
                let srcH = max(source.extent.height, 1)
                let targetRect = CGRect(origin: .zero, size: targetSize)

                // Build canvas background (blurred fill, black, or white)
                let background: CIImage
                if style == "white" {
                    background = CIImage(color: CIColor(red: 1, green: 1, blue: 1, alpha: 1)).cropped(to: targetRect)
                } else if style == "black" {
                    background = CIImage(color: CIColor(red: 0.04, green: 0.04, blue: 0.05, alpha: 1)).cropped(to: targetRect)
                } else {
                    let fillScale = max(targetSize.width / srcW, targetSize.height / srcH)
                    let bgScaled = source
                        .transformed(by: CGAffineTransform(translationX: -source.extent.minX, y: -source.extent.minY))
                        .transformed(by: CGAffineTransform(scaleX: fillScale, y: fillScale))
                    let bgOffsetX = (targetSize.width - srcW * fillScale) / 2
                    let bgOffsetY = (targetSize.height - srcH * fillScale) / 2
                    let bgCentered = bgScaled.transformed(by: CGAffineTransform(translationX: bgOffsetX, y: bgOffsetY))
                    if let blur = CIFilter(name: "CIGaussianBlur") {
                        blur.setValue(bgCentered.clampedToExtent(), forKey: kCIInputImageKey)
                        blur.setValue(28.0, forKey: kCIInputRadiusKey)
                        background = (blur.outputImage ?? bgCentered).cropped(to: targetRect)
                    } else {
                        background = bgCentered.cropped(to: targetRect)
                    }
                }

                // Aspect-fit foreground video cleanly on top
                let fitScale = min(targetSize.width / srcW, targetSize.height / srcH)
                let fgW = srcW * fitScale
                let fgH = srcH * fitScale
                let fgX = (targetSize.width - fgW) / 2
                let fgY = (targetSize.height - fgH) / 2
                let foreground = source
                    .transformed(by: CGAffineTransform(translationX: -source.extent.minX, y: -source.extent.minY))
                    .transformed(by: CGAffineTransform(scaleX: fitScale, y: fitScale))
                    .transformed(by: CGAffineTransform(translationX: fgX, y: fgY))

                return foreground.composited(over: background).cropped(to: targetRect)
            }

            guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            exporter.videoComposition = videoComp
            exporter.shouldOptimizeForNetworkUse = true
            try await exporter.export(to: destURL, as: .mp4)
        }

        return makeOutputFile(url: destURL, filename: "\(stem)_\(safeRatioTag).mp4")
    }

    // MARK: - 24. Stamp Translucent Diagonal Watermark Across Every PDF Page

    static func watermarkPDF(
        _ file: IntentFile,
        text: String
    ) async throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "pdf")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "document")
        let label = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let watermarkText = label.isEmpty ? "CONFIDENTIAL" : label
        let destURL = outputDir.appending(
            path: "\(stem)_watermarked_\(UUID().uuidString.prefix(6)).pdf",
            directoryHint: .notDirectory
        )

        try SecurityScopedResourceAccess.withAccess(to: src.url) {
            guard let doc = PDFDocument(url: src.url), doc.pageCount > 0 else {
                throw StudioAdvancedEngineError.invalidPDF
            }

            var defaultBox = CGRect(x: 0, y: 0, width: 612, height: 792)
            guard let pdfCtx = CGContext(destURL as CFURL, mediaBox: &defaultBox, nil) else {
                throw StudioAdvancedEngineError.exportFailed
            }

            for idx in 0..<doc.pageCount {
                try Task.checkCancellation()
                guard let page = doc.page(at: idx) else { continue }
                let bounds = page.bounds(for: .mediaBox)
                var mediaBox = CGRect(origin: .zero, size: bounds.size)
                let boxData = Data(bytes: &mediaBox, count: MemoryLayout<CGRect>.size)

                pdfCtx.beginPDFPage([kCGPDFContextMediaBox: boxData] as CFDictionary)
                pdfCtx.saveGState()
                pdfCtx.translateBy(x: -bounds.origin.x, y: -bounds.origin.y)
                page.draw(with: .mediaBox, to: pdfCtx)
                pdfCtx.restoreGState()

                // Diagonal translucent watermark stamp
                pdfCtx.saveGState()
                pdfCtx.translateBy(x: bounds.width / 2, y: bounds.height / 2)
                pdfCtx.rotate(by: .pi / 6)

                let fontSize = max(28, min(bounds.width, bounds.height) * 0.085)
                let font = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, fontSize, nil)
                let stampColor = CGColor(red: 0.45, green: 0.45, blue: 0.50, alpha: 0.24)
                let attrs: [NSAttributedString.Key: Any] = [
                    NSAttributedString.Key(kCTFontAttributeName as String): font,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): stampColor
                ]
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: watermarkText, attributes: attrs))
                let lineBounds = CTLineGetBoundsWithOptions(line, [])
                pdfCtx.textPosition = CGPoint(x: -lineBounds.width / 2, y: -lineBounds.height / 2)
                CTLineDraw(line, pdfCtx)
                pdfCtx.restoreGState()

                pdfCtx.endPDFPage()
            }
            pdfCtx.closePDF()
        }

        return makeOutputFile(url: destURL, filename: "\(stem)_watermarked.pdf")
    }

    // MARK: - 25. Audio-to-Waveform Poster Video (MP4 with Real PCM Waveform)

    static func createWaveformPosterVideo(
        _ audioFile: IntentFile,
        title: String? = nil
    ) async throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(audioFile, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: audioFile.filename, fallback: "audio")
        let displayTitle = (title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? title!.trimmingCharacters(in: .whitespacesAndNewlines)
            : stem

        // 1. Sample audio duration & PCM waveform peaks
        let (durationSec, bars): (Double, [CGFloat]) = try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            let duration = try await asset.load(.duration)
            let totalSec = CMTimeGetSeconds(duration)
            guard totalSec.isFinite, totalSec > 0.1,
                  let audioTrack = try await asset.loadTracks(withMediaType: .audio).first else {
                throw StudioAdvancedEngineError.noAudioTrackFound
            }

            let barCount = 64
            var amplitudes = [CGFloat](repeating: 0.25, count: barCount)
            if let reader = try? AVAssetReader(asset: asset) {
                let outputSettings: [String: Any] = [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVLinearPCMBitDepthKey: 16,
                    AVLinearPCMIsBigEndianKey: false,
                    AVLinearPCMIsFloatKey: false,
                    AVLinearPCMIsNonInterleaved: false
                ]
                let trackOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: outputSettings)
                if reader.canAdd(trackOutput) {
                    reader.add(trackOutput)
                    reader.startReading()
                    var allSamples: [Float] = []
                    while let sampleBuffer = trackOutput.copyNextSampleBuffer() {
                        if let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) {
                            let length = CMBlockBufferGetDataLength(blockBuffer)
                            var data = Data(count: length)
                            data.withUnsafeMutableBytes { rawPtr in
                                if let base = rawPtr.baseAddress {
                                    _ = CMBlockBufferCopyDataBytes(blockBuffer, atOffset: 0, dataLength: length, destination: base)
                                }
                            }
                            data.withUnsafeBytes { ptr in
                                let int16Ptr = ptr.bindMemory(to: Int16.self)
                                let strideStep = max(1, int16Ptr.count / 120)
                                for i in stride(from: 0, to: int16Ptr.count, by: strideStep) {
                                    allSamples.append(abs(Float(int16Ptr[i])) / Float(Int16.max))
                                }
                            }
                        }
                    }
                    if !allSamples.isEmpty {
                        let chunkSize = max(1, allSamples.count / barCount)
                        var maxPeak: Float = 0.01
                        var rawPeaks = [Float](repeating: 0, count: barCount)
                        for b in 0..<barCount {
                            let start = b * chunkSize
                            let end = min(allSamples.count, start + chunkSize)
                            if start < end {
                                let peak = allSamples[start..<end].max() ?? 0
                                rawPeaks[b] = peak
                                if peak > maxPeak { maxPeak = peak }
                            }
                        }
                        amplitudes = rawPeaks.map { CGFloat(max(0.12, min(1.0, $0 / maxPeak))) }
                    }
                }
            }
            return (totalSec, amplitudes)
        }

        // 2. Render crisp 1920x1080 dark Liquid Glass waveform poster
        let videoSize = CGSize(width: 1920, height: 1080)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: Int(videoSize.width),
                  height: Int(videoSize.height),
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        // Deep charcoal-indigo gradient backdrop
        let gradColors = [
            CGColor(red: 0.06, green: 0.07, blue: 0.12, alpha: 1),
            CGColor(red: 0.12, green: 0.09, blue: 0.20, alpha: 1)
        ] as CFArray
        if let gradient = CGGradient(colorsSpace: colorSpace, colors: gradColors, locations: [0, 1]) {
            ctx.drawLinearGradient(
                gradient,
                start: CGPoint(x: 0, y: videoSize.height),
                end: CGPoint(x: videoSize.width, y: 0),
                options: []
            )
        }

        // Waveform bars centered horizontally
        let barAreaW: CGFloat = 1440
        let startX = (videoSize.width - barAreaW) / 2
        let centerY: CGFloat = 500
        let maxBarH: CGFloat = 340
        let stepX = barAreaW / CGFloat(bars.count)
        let barW = max(8, stepX * 0.56)

        for (i, amp) in bars.enumerated() {
            let h = max(16, amp * maxBarH)
            let rect = CGRect(x: startX + CGFloat(i) * stepX, y: centerY - h / 2, width: barW, height: h)
            let t = CGFloat(i) / CGFloat(max(1, bars.count - 1))
            ctx.setFillColor(CGColor(
                red: 0.98 - t * 0.35,
                green: 0.42 + t * 0.15,
                blue: 0.38 + t * 0.52,
                alpha: 0.92
            ))
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: barW / 2, cornerHeight: barW / 2, transform: nil))
            ctx.fillPath()
        }

        // Title caption at top-center
        let titleFont = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 56, nil)
        let titleAttrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): titleFont,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 1, green: 1, blue: 1, alpha: 0.94)
        ]
        let titleLine = CTLineCreateWithAttributedString(NSAttributedString(string: displayTitle, attributes: titleAttrs))
        let titleBounds = CTLineGetBoundsWithOptions(titleLine, [])
        ctx.textPosition = CGPoint(x: (videoSize.width - titleBounds.width) / 2, y: 780)
        CTLineDraw(titleLine, ctx)

        guard let posterCG = ctx.makeImage(),
              let pixelBuffer = makeLetterboxedPixelBuffer(from: posterCG, canvasSize: videoSize) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        // 3. Encode lightweight 2-frame hold video spanning full audio duration, then mux audio
        let silentURL = outputDir.appending(
            path: "\(stem)_wf_raw_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )
        defer { try? OutputPathUtilities.removeFileIfExists(at: silentURL) }

        let writer = try AVAssetWriter(outputURL: silentURL, fileType: .mp4)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(videoSize.width),
            AVVideoHeightKey: Int(videoSize.height)
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
                kCVPixelBufferWidthKey as String: Int(videoSize.width),
                kCVPixelBufferHeightKey as String: Int(videoSize.height)
            ]
        )
        guard writer.canAdd(input) else { throw StudioAdvancedEngineError.exportFailed }
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        let endPTS = CMTime(seconds: max(0.5, durationSec), preferredTimescale: 600)
        for pts in [CMTime.zero, endPTS] {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(8))
            }
            adaptor.append(pixelBuffer, withPresentationTime: pts)
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw StudioAdvancedEngineError.exportFailed
        }

        let finalURL = outputDir.appending(
            path: "\(stem)_waveform_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )
        try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let vAsset = AVURLAsset(url: silentURL)
            let aAsset = AVURLAsset(url: src.url)
            let aDur = try await aAsset.load(.duration)
            guard let vTrack = try await vAsset.loadTracks(withMediaType: .video).first,
                  let aTrack = try await aAsset.loadTracks(withMediaType: .audio).first else {
                throw StudioAdvancedEngineError.exportFailed
            }
            let comp = AVMutableComposition()
            guard let cv = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
                  let ca = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            try cv.insertTimeRange(CMTimeRange(start: .zero, duration: aDur), of: vTrack, at: .zero)
            try ca.insertTimeRange(CMTimeRange(start: .zero, duration: aDur), of: aTrack, at: .zero)

            guard let exporter = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            exporter.shouldOptimizeForNetworkUse = true
            try await exporter.export(to: finalURL, as: .mp4)
        }

        return makeOutputFile(url: finalURL, filename: "\(stem)_waveform.mp4")
    }

    // MARK: - 26. Mix Background Music with Original Video Audio (AVMutableAudioMix)

    static func mixBackgroundMusic(
        videoFile: IntentFile,
        audioFile: IntentFile,
        musicVolume: Float = 0.22
    ) async throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let videoSrc = try materialize(videoFile, fallbackExtension: "mp4")
        let audioSrc = try materialize(audioFile, fallbackExtension: "m4a")
        defer {
            if videoSrc.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: videoSrc.url) }
            if audioSrc.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: audioSrc.url) }
        }

        let stem = safeStem(from: videoFile.filename, fallback: "video")
        let destURL = outputDir.appending(
            path: "\(stem)_bgm_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )
        let clampedBGMVolume = max(0.05, min(musicVolume, 1.0))

        try await SecurityScopedResourceAccess.withAccess(to: videoSrc.url) {
            try await SecurityScopedResourceAccess.withAccess(to: audioSrc.url) {
                let videoAsset = AVURLAsset(url: videoSrc.url)
                let musicAsset = AVURLAsset(url: audioSrc.url)

                let videoDuration = try await videoAsset.load(.duration)
                let musicDuration = try await musicAsset.load(.duration)
                let videoSec = CMTimeGetSeconds(videoDuration)
                let musicSec = CMTimeGetSeconds(musicDuration)
                guard videoSec.isFinite, videoSec > 0.1,
                      let videoTrack = try await videoAsset.loadTracks(withMediaType: .video).first else {
                    throw StudioAdvancedEngineError.noVideoTrackFound
                }
                guard musicSec.isFinite, musicSec > 0.1,
                      let musicTrack = try await musicAsset.loadTracks(withMediaType: .audio).first else {
                    throw StudioAdvancedEngineError.noAudioTrackFound
                }

                let comp = AVMutableComposition()
                guard let compVideo = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                    throw StudioAdvancedEngineError.exportFailed
                }
                try compVideo.insertTimeRange(CMTimeRange(start: .zero, duration: videoDuration), of: videoTrack, at: .zero)
                compVideo.preferredTransform = try await videoTrack.load(.preferredTransform)

                var mixParams: [AVMutableAudioMixInputParameters] = []

                // Preserve original video audio at full volume if present
                if let originalAudio = try await videoAsset.loadTracks(withMediaType: .audio).first,
                   let compOrigAudio = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                    try compOrigAudio.insertTimeRange(CMTimeRange(start: .zero, duration: videoDuration), of: originalAudio, at: .zero)
                    let origParams = AVMutableAudioMixInputParameters(track: compOrigAudio)
                    origParams.setVolume(1.0, at: .zero)
                    mixParams.append(origParams)
                }

                // Layer background music (looping cleanly if shorter than video) with smooth fade-out
                guard let compBGM = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                    throw StudioAdvancedEngineError.exportFailed
                }
                var cursor = CMTime.zero
                while CMTimeCompare(cursor, videoDuration) < 0 {
                    let remaining = CMTimeSubtract(videoDuration, cursor)
                    let chunk = CMTimeMinimum(remaining, musicDuration)
                    if CMTimeGetSeconds(chunk) <= 0.02 { break }
                    try compBGM.insertTimeRange(CMTimeRange(start: .zero, duration: chunk), of: musicTrack, at: cursor)
                    cursor = CMTimeAdd(cursor, chunk)
                }

                let bgmParams = AVMutableAudioMixInputParameters(track: compBGM)
                bgmParams.setVolume(clampedBGMVolume, at: .zero)
                if videoSec > 3.0 {
                    let fadeOutDur = min(1.5, videoSec * 0.2)
                    let fadeStart = CMTime(seconds: max(0, videoSec - fadeOutDur), preferredTimescale: 600)
                    bgmParams.setVolumeRamp(
                        fromStartVolume: clampedBGMVolume,
                        toEndVolume: 0.0,
                        timeRange: CMTimeRange(start: fadeStart, duration: CMTime(seconds: fadeOutDur, preferredTimescale: 600))
                    )
                }
                mixParams.append(bgmParams)

                let audioMix = AVMutableAudioMix()
                audioMix.inputParameters = mixParams

                guard let exporter = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else {
                    throw StudioAdvancedEngineError.exportFailed
                }
                exporter.audioMix = audioMix
                exporter.shouldOptimizeForNetworkUse = true
                try await exporter.export(to: destURL, as: .mp4)
            }
        }

        return makeOutputFile(url: destURL, filename: "\(stem)_bgm.mp4")
    }

    // MARK: - 27. Replace Image Background with Solid Color (Vision Cutout + CoreGraphics)

    static func replaceImageBackgroundColor(
        _ files: [IntentFile],
        hexColor: String
    ) async throws -> [StudioOutputFile] {
        let outputDir = try studioOutputDirectory()
        let bgColor = parseSolidCGColor(from: hexColor)
        let cutoutIntent = RemoveImageBackgroundIntent()
        cutoutIntent.inputFiles = files
        cutoutIntent.cropToSubject = false
        let cutoutResult = try await cutoutIntent.perform()
        let cutouts = cutoutResult.value ?? []
        guard !cutouts.isEmpty else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let ciContext = CIContext()
        var outputs: [StudioOutputFile] = []

        for file in cutouts {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let stem = safeStem(from: file.filename, fallback: "photo")
                .replacingOccurrences(of: "_nobg", with: "")
            let destURL = outputDir.appending(
                path: "\(stem)_bg_\(UUID().uuidString.prefix(6)).jpg",
                directoryHint: .notDirectory
            )

            let ok: Bool = SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let fgCG = loadOrientedCGImage(from: src.url, context: ciContext),
                      let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                      let ctx = CGContext(
                          data: nil,
                          width: fgCG.width,
                          height: fgCG.height,
                          bitsPerComponent: 8,
                          bytesPerRow: 0,
                          space: colorSpace,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                      ) else {
                    return false
                }

                let rect = CGRect(x: 0, y: 0, width: fgCG.width, height: fgCG.height)
                ctx.setFillColor(bgColor)
                ctx.fill(rect)
                ctx.interpolationQuality = .high
                ctx.draw(fgCG, in: rect)

                guard let finalCG = ctx.makeImage() else { return false }
                return writeCGImage(finalCG, to: destURL, utType: .jpeg)
            }

            if ok {
                outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_solidbg.jpg"))
            }
        }

        if outputs.isEmpty { throw StudioAdvancedEngineError.imageProcessingFailed }
        return outputs
    }

    // MARK: - 28. Rotate PDF Pages (90° / 180° / 270°)

    static func rotatePDFPages(
        _ file: IntentFile,
        clockwiseDegrees: Int
    ) async throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "pdf")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "document")
        let normalizedDeg = (((clockwiseDegrees / 90) * 90) % 360 + 360) % 360
        let appliedDeg = normalizedDeg == 0 ? 90 : normalizedDeg
        let destURL = outputDir.appending(
            path: "\(stem)_rot\(appliedDeg)_\(UUID().uuidString.prefix(6)).pdf",
            directoryHint: .notDirectory
        )

        try SecurityScopedResourceAccess.withAccess(to: src.url) {
            guard let doc = PDFDocument(url: src.url), doc.pageCount > 0 else {
                throw StudioAdvancedEngineError.invalidPDF
            }
            for idx in 0..<doc.pageCount {
                if let page = doc.page(at: idx) {
                    page.rotation = (page.rotation + appliedDeg) % 360
                }
            }
            guard doc.write(to: destURL) else {
                throw StudioAdvancedEngineError.exportFailed
            }
        }

        return makeOutputFile(url: destURL, filename: "\(stem)_rot\(appliedDeg).pdf")
    }

    // MARK: - 29. Before/After Side-by-Side Comparison Image

    static func createSideBySideComparison(
        _ files: [IntentFile],
        format: ThumbnailImageFormatChoice = .jpeg
    ) async throws -> StudioOutputFile {
        guard files.count >= 2 else {
            throw StudioAdvancedEngineError.needsAtLeastTwoImages
        }

        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext()
        var loaded: [CGImage] = []

        for file in files.prefix(2) {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "jpg")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let img: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                loadOrientedCGImage(from: src.url, context: ciContext)
            }
            if let img { loaded.append(img) }
        }

        guard loaded.count == 2 else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let left = loaded[0]
        let right = loaded[1]
        let targetH = min(CGFloat(max(left.height, right.height)), 1600.0)
        let leftW = (CGFloat(left.width) * targetH / max(CGFloat(left.height), 1)).rounded()
        let rightW = (CGFloat(right.width) * targetH / max(CGFloat(right.height), 1)).rounded()
        let pad: CGFloat = 20
        let divider: CGFloat = 14
        let canvasW = Int(pad * 2 + leftW + divider + rightW)
        let canvasH = Int(pad * 2 + targetH)

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: canvasW,
                  height: canvasH,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        ctx.setFillColor(CGColor(red: 0.96, green: 0.96, blue: 0.97, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: canvasW, height: canvasH))

        let leftRect = CGRect(x: pad, y: pad, width: leftW, height: targetH)
        let rightRect = CGRect(x: pad + leftW + divider, y: pad, width: rightW, height: targetH)

        for (img, rect) in [(left, leftRect), (right, rightRect)] {
            ctx.saveGState()
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 18, cornerHeight: 18, transform: nil))
            ctx.clip()
            ctx.interpolationQuality = .high
            ctx.draw(img, in: rect)
            ctx.restoreGState()
        }

        guard let finalCG = ctx.makeImage() else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let destURL = outputDir.appending(
            path: "Comparison_\(UUID().uuidString.prefix(6)).\(format.fileExtension)",
            directoryHint: .notDirectory
        )
        guard writeCGImage(finalCG, to: destURL, utType: format.utType) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        return makeOutputFile(url: destURL, filename: "Comparison.\(format.fileExtension)")
    }

    private static func parseSolidCGColor(from raw: String) -> CGColor {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch lower {
        case "white", "흰색", "하얀색", "하양":
            return CGColor(red: 1, green: 1, blue: 1, alpha: 1)
        case "black", "검정", "검정색", "블랙":
            return CGColor(red: 0.04, green: 0.04, blue: 0.05, alpha: 1)
        case "blue", "idblue", "파란색", "파랑", "증명사진":
            return CGColor(red: 0.25, green: 0.56, blue: 0.89, alpha: 1)
        case "gray", "grey", "회색":
            return CGColor(red: 0.88, green: 0.89, blue: 0.91, alpha: 1)
        case "red", "빨간색", "빨강":
            return CGColor(red: 0.86, green: 0.22, blue: 0.22, alpha: 1)
        case "green", "초록색", "초록":
            return CGColor(red: 0.20, green: 0.68, blue: 0.42, alpha: 1)
        case "cream", "beige", "베이지", "크림":
            return CGColor(red: 0.97, green: 0.95, blue: 0.90, alpha: 1)
        default:
            break
        }

        let cleaned = lower.hasPrefix("#") ? String(lower.dropFirst()) : lower
        if cleaned.count == 6, let val = UInt32(cleaned, radix: 16) {
            let r = CGFloat((val >> 16) & 0xFF) / 255.0
            let g = CGFloat((val >> 8) & 0xFF) / 255.0
            let b = CGFloat(val & 0xFF) / 255.0
            return CGColor(red: r, green: g, blue: b, alpha: 1)
        }
        if cleaned.count == 3, let val = UInt32(cleaned, radix: 16) {
            let r = CGFloat(((val >> 8) & 0xF) * 17) / 255.0
            let g = CGFloat(((val >> 4) & 0xF) * 17) / 255.0
            let b = CGFloat((val & 0xF) * 17) / 255.0
            return CGColor(red: r, green: g, blue: b, alpha: 1)
        }
        return CGColor(red: 1, green: 1, blue: 1, alpha: 1)
    }

    // MARK: - 30. Render Clean Multi-Page PDF Document from Text / AI Report (CoreText)

    static func createTextPDF(
        title: String,
        content: String
    ) throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let cleanTitle = title
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        let displayTitle = cleanTitle.isEmpty ? "Studio Report" : cleanTitle
        let stem = String(displayTitle.prefix(48))
        let destURL = outputDir.appending(
            path: "\(stem)_\(UUID().uuidString.prefix(6)).pdf",
            directoryHint: .notDirectory
        )

        var mediaBox = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let pdfCtx = CGContext(destURL as CFURL, mediaBox: &mediaBox, nil) else {
            throw StudioAdvancedEngineError.exportFailed
        }

        let titleFont = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 20, nil)
        let h2Font = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 14.5, nil)
        let h3Font = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 12.5, nil)
        let bodyFont = CTFontCreateWithName("HelveticaNeue" as CFString, 11.5, nil)
        let boldBodyFont = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 11.5, nil)
        let footerFont = CTFontCreateWithName("HelveticaNeue" as CFString, 9, nil)
        let darkInk = CGColor(red: 0.10, green: 0.10, blue: 0.12, alpha: 1)
        let accentInk = CGColor(red: 0.16, green: 0.24, blue: 0.42, alpha: 1)
        let mutedInk = CGColor(red: 0.48, green: 0.48, blue: 0.52, alpha: 1)

        var lineSpacing: CGFloat = 5.0
        var paraSpacing: CGFloat = 6.0
        let bodyParaStyle = withUnsafePointer(to: &lineSpacing) { linePtr in
            withUnsafePointer(to: &paraSpacing) { paraPtr in
                let settings = [
                    CTParagraphStyleSetting(spec: .lineSpacingAdjustment, valueSize: MemoryLayout<CGFloat>.size, value: linePtr),
                    CTParagraphStyleSetting(spec: .paragraphSpacing, valueSize: MemoryLayout<CGFloat>.size, value: paraPtr)
                ]
                return CTParagraphStyleCreate(settings, settings.count)
            }
        }

        var headingBefore: CGFloat = 10.0
        var headingAfter: CGFloat = 4.0
        let headingParaStyle = withUnsafePointer(to: &headingBefore) { beforePtr in
            withUnsafePointer(to: &headingAfter) { afterPtr in
                let settings = [
                    CTParagraphStyleSetting(spec: .paragraphSpacingBefore, valueSize: MemoryLayout<CGFloat>.size, value: beforePtr),
                    CTParagraphStyleSetting(spec: .paragraphSpacing, valueSize: MemoryLayout<CGFloat>.size, value: afterPtr)
                ]
                return CTParagraphStyleCreate(settings, settings.count)
            }
        }

        var bulletIndent: CGFloat = 14.0
        let bulletParaStyle = withUnsafePointer(to: &lineSpacing) { linePtr in
            withUnsafePointer(to: &paraSpacing) { paraPtr in
                withUnsafePointer(to: &bulletIndent) { indentPtr in
                    let settings = [
                        CTParagraphStyleSetting(spec: .lineSpacingAdjustment, valueSize: MemoryLayout<CGFloat>.size, value: linePtr),
                        CTParagraphStyleSetting(spec: .paragraphSpacing, valueSize: MemoryLayout<CGFloat>.size, value: paraPtr),
                        CTParagraphStyleSetting(spec: .firstLineHeadIndent, valueSize: MemoryLayout<CGFloat>.size, value: indentPtr),
                        CTParagraphStyleSetting(spec: .headIndent, valueSize: MemoryLayout<CGFloat>.size, value: indentPtr)
                    ]
                    return CTParagraphStyleCreate(settings, settings.count)
                }
            }
        }

        func appendInlineMarkdown(
            _ line: String,
            to target: NSMutableAttributedString,
            regularFont: CTFont,
            boldFont: CTFont,
            color: CGColor,
            paraStyle: CTParagraphStyle
        ) {
            let parts = line.components(separatedBy: "**")
            for (idx, part) in parts.enumerated() where !part.isEmpty {
                let useBold = (idx % 2 == 1) && parts.count > 2
                target.append(NSAttributedString(
                    string: part,
                    attributes: [
                        NSAttributedString.Key(kCTFontAttributeName as String): useBold ? boldFont : regularFont,
                        NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
                        NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paraStyle
                    ]
                ))
            }
        }

        let fullText = NSMutableAttributedString()
        fullText.append(NSAttributedString(
            string: "\(displayTitle)\n\n",
            attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): titleFont,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): darkInk
            ]
        ))

        let lines = content.components(separatedBy: .newlines)
        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                fullText.append(NSAttributedString(string: "\n"))
            } else if trimmed.hasPrefix("### ") {
                let text = String(trimmed.dropFirst(4)).replacingOccurrences(of: "**", with: "")
                fullText.append(NSAttributedString(
                    string: "\(text)\n",
                    attributes: [
                        NSAttributedString.Key(kCTFontAttributeName as String): h3Font,
                        NSAttributedString.Key(kCTForegroundColorAttributeName as String): accentInk,
                        NSAttributedString.Key(kCTParagraphStyleAttributeName as String): headingParaStyle
                    ]
                ))
            } else if trimmed.hasPrefix("## ") || trimmed.hasPrefix("# ") {
                let dropCount = trimmed.hasPrefix("## ") ? 3 : 2
                let text = String(trimmed.dropFirst(dropCount)).replacingOccurrences(of: "**", with: "")
                fullText.append(NSAttributedString(
                    string: "\(text)\n",
                    attributes: [
                        NSAttributedString.Key(kCTFontAttributeName as String): h2Font,
                        NSAttributedString.Key(kCTForegroundColorAttributeName as String): accentInk,
                        NSAttributedString.Key(kCTParagraphStyleAttributeName as String): headingParaStyle
                    ]
                ))
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                let itemText = "• " + String(trimmed.dropFirst(2))
                appendInlineMarkdown(
                    itemText + "\n",
                    to: fullText,
                    regularFont: bodyFont,
                    boldFont: boldBodyFont,
                    color: darkInk,
                    paraStyle: bulletParaStyle
                )
            } else {
                appendInlineMarkdown(
                    trimmed + "\n",
                    to: fullText,
                    regularFont: bodyFont,
                    boldFont: boldBodyFont,
                    color: darkInk,
                    paraStyle: bodyParaStyle
                )
            }
        }

        let framesetter = CTFramesetterCreateWithAttributedString(fullText)
        let marginX: CGFloat = 54
        let marginTop: CGFloat = 56
        let marginBottom: CGFloat = 58
        let textRect = CGRect(
            x: marginX,
            y: marginBottom,
            width: mediaBox.width - marginX * 2,
            height: mediaBox.height - marginTop - marginBottom
        )

        var currentIndex = 0
        var pageNumber = 1
        let totalLength = fullText.length

        repeat {
            var box = mediaBox
            let boxData = Data(bytes: &box, count: MemoryLayout<CGRect>.size)
            pdfCtx.beginPDFPage([kCGPDFContextMediaBox: boxData] as CFDictionary)

            let path = CGPath(rect: textRect, transform: nil)
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: currentIndex, length: 0), path, nil)
            CTFrameDraw(frame, pdfCtx)

            let footerLine = CTLineCreateWithAttributedString(NSAttributedString(
                string: "Page \(pageNumber)",
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): footerFont,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): mutedInk
                ]
            ))
            let footerBounds = CTLineGetBoundsWithOptions(footerLine, [])
            pdfCtx.textPosition = CGPoint(x: mediaBox.width - marginX - footerBounds.width, y: 28)
            CTLineDraw(footerLine, pdfCtx)

            pdfCtx.endPDFPage()

            let visibleRange = CTFrameGetVisibleStringRange(frame)
            if visibleRange.length <= 0 { break }
            currentIndex += visibleRange.length
            pageNumber += 1
        } while currentIndex < totalLength && pageNumber <= 60

        pdfCtx.closePDF()
        return makeOutputFile(url: destURL, filename: "\(stem).pdf")
    }

    // MARK: - 31. Render Gradient Typography Poster / Social Cover Card PNG

    static func createGradientPosterImage(
        title: String,
        subtitle: String?,
        aspectRatio: String = "1:1",
        theme: String = "sunset"
    ) throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let size: CGSize = switch aspectRatio {
        case "16:9": CGSize(width: 1920, height: 1080)
        case "9:16": CGSize(width: 1080, height: 1920)
        case "4:5": CGSize(width: 1080, height: 1350)
        default: CGSize(width: 1080, height: 1080)
        }

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: Int(size.width),
                  height: Int(size.height),
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let lowerTheme = theme.lowercased()
        let isLight = lowerTheme == "minimallight" || lowerTheme == "light" || lowerTheme == "white"
        let gradientPair: [CGColor] = switch lowerTheme {
        case "ocean", "blue":
            [CGColor(red: 0.05, green: 0.24, blue: 0.56, alpha: 1), CGColor(red: 0.08, green: 0.56, blue: 0.72, alpha: 1)]
        case "midnight", "dark", "black":
            [CGColor(red: 0.06, green: 0.07, blue: 0.13, alpha: 1), CGColor(red: 0.18, green: 0.11, blue: 0.28, alpha: 1)]
        case "emerald", "green":
            [CGColor(red: 0.05, green: 0.34, blue: 0.28, alpha: 1), CGColor(red: 0.12, green: 0.62, blue: 0.45, alpha: 1)]
        case "minimallight", "light", "white":
            [CGColor(red: 0.98, green: 0.97, blue: 0.99, alpha: 1), CGColor(red: 0.92, green: 0.94, blue: 0.98, alpha: 1)]
        default: // sunset
            [CGColor(red: 0.94, green: 0.36, blue: 0.24, alpha: 1), CGColor(red: 0.78, green: 0.18, blue: 0.48, alpha: 1)]
        }

        if let gradient = CGGradient(colorsSpace: colorSpace, colors: gradientPair as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(
                gradient,
                start: CGPoint(x: 0, y: size.height),
                end: CGPoint(x: size.width, y: 0),
                options: []
            )
        }

        // Soft luminous ambient orb overlay
        let orbColors = [
            CGColor(red: 1, green: 1, blue: 1, alpha: isLight ? 0.45 : 0.18),
            CGColor(red: 1, green: 1, blue: 1, alpha: 0.0)
        ] as CFArray
        if let orb = CGGradient(colorsSpace: colorSpace, colors: orbColors, locations: [0, 1]) {
            let center = CGPoint(x: size.width * 0.22, y: size.height * 0.78)
            ctx.drawRadialGradient(
                orb,
                startCenter: center,
                startRadius: 10,
                endCenter: center,
                endRadius: max(size.width, size.height) * 0.55,
                options: []
            )
        }

        let inkColor = isLight
            ? CGColor(red: 0.10, green: 0.11, blue: 0.14, alpha: 1)
            : CGColor(red: 1, green: 1, blue: 1, alpha: 0.96)
        let subInkColor = isLight
            ? CGColor(red: 0.32, green: 0.34, blue: 0.40, alpha: 1)
            : CGColor(red: 1, green: 1, blue: 1, alpha: 0.78)

        var alignment = CTTextAlignment.center
        var lineSpace: CGFloat = 14
        let paraStyle = withUnsafePointer(to: &alignment) { alignPtr in
            withUnsafePointer(to: &lineSpace) { spacePtr in
                let settings = [
                    CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: alignPtr),
                    CTParagraphStyleSetting(spec: .lineSpacingAdjustment, valueSize: MemoryLayout<CGFloat>.size, value: spacePtr)
                ]
                return CTParagraphStyleCreate(settings, settings.count)
            }
        }

        let minDim = min(size.width, size.height)
        let headlineSize = max(56, minDim * 0.072)
        let subSize = max(28, minDim * 0.034)
        let headlineFont = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, headlineSize, nil)
        let subFont = CTFontCreateWithName("HelveticaNeue-Medium" as CFString, subSize, nil)

        let text = NSMutableAttributedString(
            string: title.trimmingCharacters(in: .whitespacesAndNewlines),
            attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): headlineFont,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): inkColor,
                NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paraStyle
            ]
        )
        if let subtitle, !subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            text.append(NSAttributedString(
                string: "\n\n\(subtitle.trimmingCharacters(in: .whitespacesAndNewlines))",
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): subFont,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): subInkColor,
                    NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paraStyle
                ]
            ))
        }

        let padX = size.width * 0.11
        let maxTextW = size.width - padX * 2
        let framesetter = CTFramesetterCreateWithAttributedString(text)
        let fitSize = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter,
            CFRange(location: 0, length: 0),
            nil,
            CGSize(width: maxTextW, height: size.height * 0.78),
            nil
        )
        let drawRect = CGRect(
            x: padX,
            y: (size.height - fitSize.height) / 2,
            width: maxTextW,
            height: fitSize.height + 16
        )
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), CGPath(rect: drawRect, transform: nil), nil)
        CTFrameDraw(frame, ctx)

        guard let finalCG = ctx.makeImage() else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        let destURL = outputDir.appending(
            path: "PosterCard_\(UUID().uuidString.prefix(6)).png",
            directoryHint: .notDirectory
        )
        guard writeCGImage(finalCG, to: destURL, utType: .png) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        return makeOutputFile(url: destURL, filename: "PosterCard.png")
    }

    // MARK: - 32. Seamless Video Loop (2x–10x Repeat via AVMutableComposition)

    static func loopVideo(
        _ file: IntentFile,
        repeatCount: Int = 3
    ) async throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let count = max(2, min(repeatCount, 10))
        let destURL = outputDir.appending(
            path: "\(stem)_loop\(count)x_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            let duration = try await asset.load(.duration)
            let totalSec = CMTimeGetSeconds(duration)
            guard totalSec.isFinite, totalSec > 0.1,
                  let vTrack = try await asset.loadTracks(withMediaType: .video).first else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }

            let aTrack = try await asset.loadTracks(withMediaType: .audio).first
            let comp = AVMutableComposition()
            guard let cv = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            cv.preferredTransform = try await vTrack.load(.preferredTransform)
            let ca = aTrack != nil
                ? comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
                : nil

            let range = CMTimeRange(start: .zero, duration: duration)
            var cursor = CMTime.zero
            for _ in 0..<count {
                try Task.checkCancellation()
                try cv.insertTimeRange(range, of: vTrack, at: cursor)
                if let aTrack, let ca {
                    try ca.insertTimeRange(range, of: aTrack, at: cursor)
                }
                cursor = CMTimeAdd(cursor, duration)
            }

            if let passthrough = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetPassthrough) {
                passthrough.shouldOptimizeForNetworkUse = true
                if (try? await passthrough.export(to: destURL, as: .mp4)) != nil {
                    return
                }
                try? OutputPathUtilities.removeFileIfExists(at: destURL)
            }

            guard let fallback = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            fallback.shouldOptimizeForNetworkUse = true
            try await fallback.export(to: destURL, as: .mp4)
        }

        return makeOutputFile(url: destURL, filename: "\(stem)_loop\(count)x.mp4")
    }

    // MARK: - 33. On-Device Vision Image Scene Classification (Feeds Visual Context to Apple Intelligence)

    static func classifyImages(_ files: [IntentFile]) async throws -> String {
        let ciContext = CIContext()
        var sections: [String] = []

        for file in files.prefix(6) {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "jpg")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let loadedCG: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                loadOrientedCGImage(from: src.url, context: ciContext)
            }
            guard let cgImage = loadedCG else { continue }

            let request = ClassifyImageRequest()
            let observations = (try? await request.perform(on: cgImage)) ?? []
            let topLabels = observations
                .filter { $0.confidence >= 0.12 }
                .prefix(8)
                .map { "\($0.identifier.replacingOccurrences(of: "_", with: " ")) (\(Int(($0.confidence * 100).rounded()))%)" }

            let orientation = cgImage.width > cgImage.height ? "landscape" : (cgImage.height > cgImage.width ? "portrait" : "square")
            let labelLine = topLabels.isEmpty ? "No confident scene labels detected." : topLabels.joined(separator: ", ")
            sections.append("\(file.filename) (\(cgImage.width)×\(cgImage.height), \(orientation)): \(labelLine)")
        }

        return sections.joined(separator: "\n")
    }

    // MARK: - 34. App Icon & Favicon Multi-Size PNG Set (Bundled as ZIP)

    static func createAppIconSet(_ file: IntentFile) async throws -> StudioOutputFile {
        let src = try materialize(file, fallbackExtension: "png")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "AppIcon")
        let ciContext = CIContext()
        let baseCG: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
            loadOrientedCGImage(from: src.url, context: ciContext)
        }
        guard let sourceImage = baseCG else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let stagingDir = URL.temporaryDirectory.appending(
            path: "StudioIconSet_\(UUID().uuidString.prefix(8))",
            directoryHint: .isDirectory
        )
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true, attributes: nil)
        defer { try? FileManager.default.removeItem(at: stagingDir) }

        let sizes = [1024, 512, 256, 180, 128, 64, 32, 16]
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        // Aspect-fill center square crop so rectangular logos render cleanly as icons
        let srcW = CGFloat(sourceImage.width)
        let srcH = CGFloat(sourceImage.height)
        for px in sizes {
            try Task.checkCancellation()
            guard let ctx = CGContext(
                data: nil,
                width: px,
                height: px,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                continue
            }
            let target = CGFloat(px)
            let scale = max(target / max(srcW, 1), target / max(srcH, 1))
            let drawW = srcW * scale
            let drawH = srcH * scale
            let drawRect = CGRect(x: (target - drawW) / 2, y: (target - drawH) / 2, width: drawW, height: drawH)
            ctx.interpolationQuality = .high
            ctx.draw(sourceImage, in: drawRect)
            if let iconCG = ctx.makeImage() {
                let iconURL = stagingDir.appending(path: "\(stem)_\(px)x\(px).png", directoryHint: .notDirectory)
                _ = writeCGImage(iconCG, to: iconURL, utType: .png)
            }
        }

        let outputDir = try studioOutputDirectory()
        let destURL = outputDir.appending(
            path: "\(stem)_IconSet_\(UUID().uuidString.prefix(6)).zip",
            directoryHint: .notDirectory
        )
        var coordinatorError: NSError?
        var copyError: Error?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(readingItemAt: stagingDir, options: .forUploading, error: &coordinatorError) { zippedURL in
            do {
                try? FileManager.default.removeItem(at: destURL)
                try FileManager.default.copyItem(at: zippedURL, to: destURL)
            } catch {
                copyError = error
            }
        }
        if let err = copyError ?? coordinatorError {
            throw err
        }
        return makeOutputFile(url: destURL, filename: "\(stem)_IconSet.zip")
    }

    // MARK: - 35. GPU-Accelerated Video Text Overlay / Watermark (Top / Center / Bottom)

    static func addVideoTextOverlay(
        _ file: IntentFile,
        text: String,
        position: String = "bottom"
    ) async throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let label = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let overlayText = label.isEmpty ? "MyConverter Studio" : label
        let pos = position.lowercased()
        let destURL = outputDir.appending(
            path: "\(stem)_titled_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            guard let vTrack = try await asset.loadTracks(withMediaType: .video).first else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }

            let naturalSize = try await vTrack.load(.naturalSize)
            let transform = try await vTrack.load(.preferredTransform)
            let transformed = naturalSize.applying(transform)
            let renderW = max(2, Int(abs(transformed.width).rounded()))
            let renderH = max(2, Int(abs(transformed.height).rounded()))

            // Pre-render transparent text overlay CGImage once for full-speed GPU compositing
            guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                  let ctx = CGContext(
                      data: nil,
                      width: renderW,
                      height: renderH,
                      bitsPerComponent: 8,
                      bytesPerRow: 0,
                      space: colorSpace,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }

            let w = CGFloat(renderW)
            let h = CGFloat(renderH)
            let fontSize = max(24, min(w, h) * 0.048)
            let font = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, fontSize, nil)
            let attrs: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 1, green: 1, blue: 1, alpha: 0.94)
            ]
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: overlayText, attributes: attrs))
            let bounds = CTLineGetBoundsWithOptions(line, [])
            let pillPadX: CGFloat = fontSize * 0.55
            let pillPadY: CGFloat = fontSize * 0.30
            let pillW = min(w * 0.88, bounds.width + pillPadX * 2)
            let pillH = bounds.height + pillPadY * 2
            let pillX = (w - pillW) / 2
            let pillY: CGFloat = switch pos {
            case "top": h - pillH - max(36, h * 0.06)
            case "center": (h - pillH) / 2
            default: max(36, h * 0.06)
            }

            let pillRect = CGRect(x: pillX, y: pillY, width: pillW, height: pillH)
            ctx.setFillColor(CGColor(red: 0.06, green: 0.06, blue: 0.08, alpha: 0.54))
            ctx.addPath(CGPath(roundedRect: pillRect, cornerWidth: pillH / 2, cornerHeight: pillH / 2, transform: nil))
            ctx.fillPath()

            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: 0, height: -2),
                blur: 6,
                color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.5)
            )
            ctx.textPosition = CGPoint(
                x: pillRect.midX - bounds.width / 2,
                y: pillRect.minY + pillPadY - bounds.origin.y
            )
            CTLineDraw(line, ctx)
            ctx.restoreGState()

            guard let overlayCG = ctx.makeImage() else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            let overlayCI = CIImage(cgImage: overlayCG)

            let videoComp = try await makeFilteredVideoComposition(for: asset) { request in
                let source = request.sourceImage
                let scaleX = source.extent.width / max(overlayCI.extent.width, 1)
                let scaleY = source.extent.height / max(overlayCI.extent.height, 1)
                let fittedOverlay = overlayCI
                    .transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
                    .transformed(by: CGAffineTransform(translationX: source.extent.minX, y: source.extent.minY))
                return fittedOverlay.composited(over: source).cropped(to: source.extent)
            }

            guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            exporter.videoComposition = videoComp
            exporter.shouldOptimizeForNetworkUse = true
            try await exporter.export(to: destURL, as: .mp4)
        }

        return makeOutputFile(url: destURL, filename: "\(stem)_titled.mp4")
    }

    // MARK: - 36. Vertical Long-Screenshot / Strip Image Stitcher

    static func stitchImagesVertically(
        _ files: [IntentFile],
        format: ThumbnailImageFormatChoice = .png
    ) async throws -> StudioOutputFile {
        guard files.count >= 2 else {
            throw StudioAdvancedEngineError.needsAtLeastTwoImages
        }

        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext()
        var images: [CGImage] = []

        for file in files.prefix(15) {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let loaded: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                loadOrientedCGImage(from: src.url, context: ciContext)
            }
            if let loaded { images.append(loaded) }
        }

        guard images.count >= 2 else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let targetW = min(CGFloat(images.map(\.width).max() ?? 1080), 1600.0)
        let scaledHeights = images.map { img -> CGFloat in
            (CGFloat(img.height) * targetW / max(CGFloat(img.width), 1)).rounded()
        }
        let totalH = scaledHeights.reduce(0, +)
        let canvasW = max(1, Int(targetW.rounded()))
        let canvasH = max(1, Int(totalH.rounded()))

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: canvasW,
                  height: canvasH,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: canvasW, height: canvasH))
        ctx.interpolationQuality = .high

        var currentTopY = CGFloat(canvasH)
        for (img, drawH) in zip(images, scaledHeights) {
            currentTopY -= drawH
            ctx.draw(img, in: CGRect(x: 0, y: currentTopY, width: CGFloat(canvasW), height: drawH))
        }

        guard let finalCG = ctx.makeImage() else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        let destURL = outputDir.appending(
            path: "Stitched_\(UUID().uuidString.prefix(6)).\(format.fileExtension)",
            directoryHint: .notDirectory
        )
        guard writeCGImage(finalCG, to: destURL, utType: format.utType) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        return makeOutputFile(url: destURL, filename: "Stitched.\(format.fileExtension)")
    }

    // MARK: - 37. Password-Protect PDF (AES-256 via PDFKit)

    static func encryptPDF(
        _ file: IntentFile,
        password: String
    ) async throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "pdf")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "document")
        let pwd = password.trimmingCharacters(in: .whitespacesAndNewlines)
        let appliedPwd = pwd.isEmpty ? "1234" : pwd
        let destURL = outputDir.appending(
            path: "\(stem)_locked_\(UUID().uuidString.prefix(6)).pdf",
            directoryHint: .notDirectory
        )

        try SecurityScopedResourceAccess.withAccess(to: src.url) {
            guard let doc = PDFDocument(url: src.url), doc.pageCount > 0 else {
                throw StudioAdvancedEngineError.invalidPDF
            }
            let options: [PDFDocumentWriteOption: Any] = [
                .userPasswordOption: appliedPwd,
                .ownerPasswordOption: appliedPwd
            ]
            guard doc.write(to: destURL, withOptions: options) else {
                throw StudioAdvancedEngineError.exportFailed
            }
        }

        return makeOutputFile(url: destURL, filename: "\(stem)_protected.pdf")
    }

    // MARK: - 38. iPhone Ringtone (.m4r, Max 30s with Smooth Fade)

    static func createRingtoneM4R(
        _ file: IntentFile,
        startSeconds: Double = 0,
        durationSeconds: Double = 30
    ) async throws -> (output: StudioOutputFile, start: Double, duration: Double) {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "ringtone")
        let tempM4A = outputDir.appending(
            path: "\(stem)_ring_tmp_\(UUID().uuidString.prefix(6)).m4a",
            directoryHint: .notDirectory
        )
        let destM4R = outputDir.appending(
            path: "\(stem)_ringtone_\(UUID().uuidString.prefix(6)).m4r",
            directoryHint: .notDirectory
        )
        defer { try? OutputPathUtilities.removeFileIfExists(at: tempM4A) }

        let (actualStart, actualDur): (Double, Double) = try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            let totalDuration = try await asset.load(.duration)
            let totalSec = CMTimeGetSeconds(totalDuration)
            guard totalSec.isFinite, totalSec > 0.2,
                  let audioTrack = try await asset.loadTracks(withMediaType: .audio).first else {
                throw StudioAdvancedEngineError.noAudioTrackFound
            }

            let clampedStart = max(0, min(startSeconds, max(0, totalSec - 1.0)))
            let clampedDur = max(1.0, min(min(durationSeconds, 30.0), totalSec - clampedStart))
            let startTime = CMTime(seconds: clampedStart, preferredTimescale: 600)
            let durTime = CMTime(seconds: clampedDur, preferredTimescale: 600)

            let comp = AVMutableComposition()
            guard let ca = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            try ca.insertTimeRange(CMTimeRange(start: startTime, duration: durTime), of: audioTrack, at: .zero)

            let mixParams = AVMutableAudioMixInputParameters(track: ca)
            mixParams.setVolume(1.0, at: .zero)
            if clampedDur > 2.5 {
                mixParams.setVolumeRamp(
                    fromStartVolume: 0.0,
                    toEndVolume: 1.0,
                    timeRange: CMTimeRange(start: .zero, duration: CMTime(seconds: 0.4, preferredTimescale: 600))
                )
                mixParams.setVolumeRamp(
                    fromStartVolume: 1.0,
                    toEndVolume: 0.0,
                    timeRange: CMTimeRange(
                        start: CMTime(seconds: clampedDur - 0.8, preferredTimescale: 600),
                        duration: CMTime(seconds: 0.8, preferredTimescale: 600)
                    )
                )
            }
            let mix = AVMutableAudioMix()
            mix.inputParameters = [mixParams]

            guard let exporter = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetAppleM4A) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            exporter.audioMix = mix
            try await exporter.export(to: tempM4A, as: .m4a)
            try? FileManager.default.removeItem(at: destM4R)
            try FileManager.default.moveItem(at: tempM4A, to: destM4R)
            return (clampedStart, clampedDur)
        }

        return (makeOutputFile(url: destM4R, filename: "\(stem).m4r"), actualStart, actualDur)
    }

    // MARK: - 39. Presentation Screenshot Mockup Card (Gradient Frame + Rounded Shadow)

    static func createScreenshotMockup(
        _ files: [IntentFile],
        theme: String = "sunset"
    ) async throws -> [StudioOutputFile] {
        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext()
        var outputs: [StudioOutputFile] = []

        let lowerTheme = theme.lowercased()
        let gradientPair: [CGColor] = switch lowerTheme {
        case "ocean", "blue":
            [CGColor(red: 0.06, green: 0.28, blue: 0.62, alpha: 1), CGColor(red: 0.12, green: 0.60, blue: 0.78, alpha: 1)]
        case "midnight", "dark", "black":
            [CGColor(red: 0.07, green: 0.08, blue: 0.14, alpha: 1), CGColor(red: 0.20, green: 0.12, blue: 0.30, alpha: 1)]
        case "emerald", "green":
            [CGColor(red: 0.06, green: 0.38, blue: 0.30, alpha: 1), CGColor(red: 0.15, green: 0.66, blue: 0.48, alpha: 1)]
        case "minimallight", "light", "white":
            [CGColor(red: 0.96, green: 0.96, blue: 0.98, alpha: 1), CGColor(red: 0.88, green: 0.91, blue: 0.96, alpha: 1)]
        default:
            [CGColor(red: 0.95, green: 0.40, blue: 0.26, alpha: 1), CGColor(red: 0.80, green: 0.22, blue: 0.50, alpha: 1)]
        }

        for file in files {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let stem = safeStem(from: file.filename, fallback: "mockup")
            let destURL = outputDir.appending(
                path: "\(stem)_mockup_\(UUID().uuidString.prefix(6)).png",
                directoryHint: .notDirectory
            )

            let ok: Bool = SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let cgImage = loadOrientedCGImage(from: src.url, context: ciContext) else { return false }
                let imgW = CGFloat(cgImage.width)
                let imgH = CGFloat(cgImage.height)
                let pad = max(48, min(imgW, imgH) * 0.11).rounded()
                let canvasW = Int((imgW + pad * 2).rounded())
                let canvasH = Int((imgH + pad * 2).rounded())

                guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                      let ctx = CGContext(
                          data: nil,
                          width: canvasW,
                          height: canvasH,
                          bitsPerComponent: 8,
                          bytesPerRow: 0,
                          space: colorSpace,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                      ) else {
                    return false
                }

                if let gradient = CGGradient(colorsSpace: colorSpace, colors: gradientPair as CFArray, locations: [0, 1]) {
                    ctx.drawLinearGradient(
                        gradient,
                        start: CGPoint(x: 0, y: CGFloat(canvasH)),
                        end: CGPoint(x: CGFloat(canvasW), y: 0),
                        options: []
                    )
                }

                let imgRect = CGRect(x: pad, y: pad, width: imgW, height: imgH)
                let radius = max(18, min(imgW, imgH) * 0.032)
                let roundedPath = CGPath(roundedRect: imgRect, cornerWidth: radius, cornerHeight: radius, transform: nil)

                // Soft elevation shadow behind the screenshot
                ctx.saveGState()
                ctx.setShadow(
                    offset: CGSize(width: 0, height: -pad * 0.16),
                    blur: pad * 0.55,
                    color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.34)
                )
                ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
                ctx.addPath(roundedPath)
                ctx.fillPath()
                ctx.restoreGState()

                // Clipped high-res screenshot
                ctx.saveGState()
                ctx.addPath(roundedPath)
                ctx.clip()
                ctx.interpolationQuality = .high
                ctx.draw(cgImage, in: imgRect)
                ctx.restoreGState()

                // Crisp hairline specular border
                ctx.saveGState()
                ctx.addPath(roundedPath)
                ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.28))
                ctx.setLineWidth(max(1.5, min(imgW, imgH) * 0.002))
                ctx.strokePath()
                ctx.restoreGState()

                guard let finalCG = ctx.makeImage() else { return false }
                return writeCGImage(finalCG, to: destURL, utType: .png)
            }

            if ok {
                outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_mockup.png"))
            }
        }

        if outputs.isEmpty { throw StudioAdvancedEngineError.imageProcessingFailed }
        return outputs
    }

    // MARK: - 40. Batch Smart File Rename (Sequential Prefix / Suffix / Clean Slug)

    static func batchRenameFiles(
        _ files: [IntentFile],
        prefix: String?,
        suffix: String?,
        startNumber: Int = 1,
        lowercaseSlug: Bool = false
    ) async throws -> [StudioOutputFile] {
        let outputDir = try studioOutputDirectory()
        var outputs: [StudioOutputFile] = []

        let cleanPrefix = sanitizeFilenameToken(prefix)
        let cleanSuffix = sanitizeFilenameToken(suffix)
        let padWidth = max(2, String(startNumber + files.count).count)

        for (offset, file) in files.enumerated() {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "dat")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let ext = URL(filePath: file.filename).pathExtension
            let numStr = String(format: "%0\(padWidth)d", max(0, startNumber + offset))
            var baseParts: [String] = []
            if !cleanPrefix.isEmpty {
                baseParts.append(cleanPrefix)
                baseParts.append(numStr)
            } else {
                let origStem = safeStem(from: file.filename, fallback: "file")
                baseParts.append(origStem)
                if files.count > 1 && cleanSuffix.isEmpty && !lowercaseSlug {
                    baseParts.append(numStr)
                }
            }
            if !cleanSuffix.isEmpty {
                baseParts.append(cleanSuffix)
            }

            var newStem = baseParts.joined(separator: "_")
            if lowercaseSlug {
                newStem = newStem
                    .lowercased()
                    .replacingOccurrences(of: " ", with: "-")
                    .replacingOccurrences(of: "_", with: "-")
            }
            let displayFilename = ext.isEmpty ? newStem : "\(newStem).\(ext)"
            let uniqueDiskName = ext.isEmpty
                ? "\(newStem)_\(UUID().uuidString.prefix(5))"
                : "\(newStem)_\(UUID().uuidString.prefix(5)).\(ext)"
            let destURL = outputDir.appending(path: uniqueDiskName, directoryHint: .notDirectory)

            try SecurityScopedResourceAccess.withAccess(to: src.url) {
                try? FileManager.default.removeItem(at: destURL)
                try FileManager.default.copyItem(at: src.url, to: destURL)
            }
            outputs.append(makeOutputFile(url: destURL, filename: displayFilename))
        }

        if outputs.isEmpty { throw StudioAdvancedEngineError.exportFailed }
        return outputs
    }

    private static func sanitizeFilenameToken(_ raw: String?) -> String {
        guard let raw else { return "" }
        return raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
    }

    // MARK: - 41. Unlock / Decrypt Password-Protected PDF (PDFKit)

    static func decryptPDF(
        _ file: IntentFile,
        password: String
    ) async throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "pdf")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "document")
        let destURL = outputDir.appending(
            path: "\(stem)_unlocked_\(UUID().uuidString.prefix(6)).pdf",
            directoryHint: .notDirectory
        )

        try SecurityScopedResourceAccess.withAccess(to: src.url) {
            guard let doc = PDFDocument(url: src.url) else {
                throw StudioAdvancedEngineError.invalidPDF
            }
            if doc.isLocked {
                guard doc.unlock(withPassword: password) else {
                    throw StudioAdvancedEngineError.invalidPDF
                }
            }
            guard doc.pageCount > 0, doc.write(to: destURL) else {
                throw StudioAdvancedEngineError.exportFailed
            }
        }

        return makeOutputFile(url: destURL, filename: "\(stem)_unlocked.pdf")
    }

    // MARK: - 42. Split Video into Equal-Length Clips (Lossless Passthrough)

    static func splitVideoIntoEqualClips(
        _ file: IntentFile,
        segmentCount: Int = 2
    ) async throws -> [StudioOutputFile] {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let count = max(2, min(segmentCount, 6))

        return try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            let duration = try await asset.load(.duration)
            let totalSec = CMTimeGetSeconds(duration)
            guard totalSec.isFinite, totalSec > 0.5 else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }

            let partDuration = totalSec / Double(count)
            var outputs: [StudioOutputFile] = []

            for idx in 0..<count {
                try Task.checkCancellation()
                let startSec = Double(idx) * partDuration
                let endSec = (idx == count - 1) ? totalSec : Double(idx + 1) * partDuration
                let timeRange = CMTimeRange(
                    start: CMTime(seconds: startSec, preferredTimescale: 600),
                    end: CMTime(seconds: endSec, preferredTimescale: 600)
                )
                let destURL = outputDir.appending(
                    path: "\(stem)_part\(idx + 1)_\(UUID().uuidString.prefix(5)).mp4",
                    directoryHint: .notDirectory
                )

                var exported = false
                if let passthrough = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) {
                    passthrough.timeRange = timeRange
                    passthrough.shouldOptimizeForNetworkUse = true
                    if (try? await passthrough.export(to: destURL, as: .mp4)) != nil {
                        exported = true
                    } else {
                        try? OutputPathUtilities.removeFileIfExists(at: destURL)
                    }
                }
                if !exported, let fallback = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) {
                    fallback.timeRange = timeRange
                    fallback.shouldOptimizeForNetworkUse = true
                    try await fallback.export(to: destURL, as: .mp4)
                    exported = true
                }
                if exported {
                    outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_part\(idx + 1).mp4"))
                }
            }

            if outputs.isEmpty { throw StudioAdvancedEngineError.exportFailed }
            return outputs
        }
    }

    // MARK: - 43. Multi-Up Photo Contact-Sheet PDF (2×2 or 3×3 Grid per Page)

    static func createImageContactSheetPDF(
        _ files: [IntentFile],
        columns: Int = 2
    ) async throws -> StudioOutputFile {
        guard !files.isEmpty else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext()
        var loaded: [(name: String, image: CGImage)] = []

        for file in files.prefix(36) {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "jpg")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let cg: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                loadOrientedCGImage(from: src.url, context: ciContext)
            }
            if let cg {
                loaded.append((file.filename, cg))
            }
        }

        guard !loaded.isEmpty else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let cols = max(2, min(columns, 3))
        let rows = cols
        let perPage = cols * rows
        var mediaBox = CGRect(x: 0, y: 0, width: 612, height: 792)
        let destURL = outputDir.appending(
            path: "ContactSheet_\(UUID().uuidString.prefix(6)).pdf",
            directoryHint: .notDirectory
        )

        guard let pdfCtx = CGContext(destURL as CFURL, mediaBox: &mediaBox, nil) else {
            throw StudioAdvancedEngineError.exportFailed
        }

        let margin: CGFloat = 36
        let gap: CGFloat = 16
        let labelH: CGFloat = 16
        let usableW = mediaBox.width - margin * 2 - CGFloat(cols - 1) * gap
        let usableH = mediaBox.height - margin * 2 - CGFloat(rows - 1) * gap
        let cellW = usableW / CGFloat(cols)
        let cellH = usableH / CGFloat(rows)
        let captionFont = CTFontCreateWithName("HelveticaNeue" as CFString, 8.5, nil)
        let captionColor = CGColor(red: 0.35, green: 0.35, blue: 0.40, alpha: 1)

        var pageStart = 0
        while pageStart < loaded.count {
            var box = mediaBox
            let boxData = Data(bytes: &box, count: MemoryLayout<CGRect>.size)
            pdfCtx.beginPDFPage([kCGPDFContextMediaBox: boxData] as CFDictionary)

            let slice = loaded[pageStart..<min(loaded.count, pageStart + perPage)]
            for (localIdx, entry) in slice.enumerated() {
                let col = localIdx % cols
                let rowFromTop = localIdx / cols
                let rowFromBottom = (rows - 1) - rowFromTop
                let cellX = margin + CGFloat(col) * (cellW + gap)
                let cellY = margin + CGFloat(rowFromBottom) * (cellH + gap)
                let imageArea = CGRect(x: cellX, y: cellY + labelH, width: cellW, height: cellH - labelH)

                // Aspect-fit image cleanly inside its grid cell
                let iw = CGFloat(entry.image.width)
                let ih = CGFloat(entry.image.height)
                let scale = min(imageArea.width / max(iw, 1), imageArea.height / max(ih, 1))
                let drawW = iw * scale
                let drawH = ih * scale
                let drawRect = CGRect(
                    x: imageArea.midX - drawW / 2,
                    y: imageArea.midY - drawH / 2,
                    width: drawW,
                    height: drawH
                )
                pdfCtx.saveGState()
                pdfCtx.addPath(CGPath(roundedRect: drawRect, cornerWidth: 6, cornerHeight: 6, transform: nil))
                pdfCtx.clip()
                pdfCtx.interpolationQuality = .high
                pdfCtx.draw(entry.image, in: drawRect)
                pdfCtx.restoreGState()

                let trimmedName = String(entry.name.prefix(26))
                let attrs: [NSAttributedString.Key: Any] = [
                    NSAttributedString.Key(kCTFontAttributeName as String): captionFont,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): captionColor
                ]
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: trimmedName, attributes: attrs))
                let lineBounds = CTLineGetBoundsWithOptions(line, [])
                pdfCtx.textPosition = CGPoint(x: cellX + max(0, (cellW - lineBounds.width) / 2), y: cellY + 3)
                CTLineDraw(line, pdfCtx)
            }

            pdfCtx.endPDFPage()
            pageStart += perPage
        }
        pdfCtx.closePDF()

        return makeOutputFile(url: destURL, filename: "ContactSheet.pdf")
    }

    // MARK: - 44. On-Device Text-to-Speech Voiceover Audio (AVSpeechSynthesizer -> M4A)

    static func synthesizeSpeechAudio(
        text: String,
        languageCode: String? = nil,
        rate: Float? = nil
    ) async throws -> StudioOutputFile {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw StudioAdvancedEngineError.exportFailed
        }

        let outputDir = try studioOutputDirectory()
        let rawCAF = outputDir.appending(
            path: "Voiceover_raw_\(UUID().uuidString.prefix(6)).caf",
            directoryHint: .notDirectory
        )
        let finalM4A = outputDir.appending(
            path: "Voiceover_\(UUID().uuidString.prefix(6)).m4a",
            directoryHint: .notDirectory
        )
        defer { try? OutputPathUtilities.removeFileIfExists(at: rawCAF) }

        let resolvedLang: String
        if let languageCode, !languageCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            resolvedLang = languageCode
        } else {
            let hasHangul = trimmed.unicodeScalars.contains { (0xAC00...0xD7AF).contains($0.value) }
            resolvedLang = hasHangul ? "ko-KR" : (Locale.preferredLanguages.first ?? "en-US")
        }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            final class SpeechWriteState: @unchecked Sendable {
                let lock = NSLock()
                var audioFile: AVAudioFile?
                var finished = false
                var synthesizer: AVSpeechSynthesizer?
            }

            let state = SpeechWriteState()
            let synthesizer = AVSpeechSynthesizer()
            state.synthesizer = synthesizer

            let utterance = AVSpeechUtterance(string: trimmed)
            utterance.voice = AVSpeechSynthesisVoice(language: resolvedLang)
            if let rate {
                utterance.rate = max(AVSpeechUtteranceMinimumSpeechRate, min(rate, AVSpeechUtteranceMaximumSpeechRate))
            }

            synthesizer.write(utterance) { buffer in
                state.lock.lock()
                defer { state.lock.unlock() }
                guard !state.finished else { return }

                guard let pcmBuffer = buffer as? AVAudioPCMBuffer else {
                    state.finished = true
                    state.audioFile = nil
                    state.synthesizer = nil
                    continuation.resume(returning: ())
                    return
                }

                if pcmBuffer.frameLength == 0 {
                    state.finished = true
                    state.audioFile = nil
                    state.synthesizer = nil
                    continuation.resume(returning: ())
                    return
                }

                do {
                    if state.audioFile == nil {
                        state.audioFile = try AVAudioFile(
                            forWriting: rawCAF,
                            settings: pcmBuffer.format.settings,
                            commonFormat: pcmBuffer.format.commonFormat,
                            interleaved: pcmBuffer.format.isInterleaved
                        )
                    }
                    try state.audioFile?.write(from: pcmBuffer)
                } catch {
                    state.finished = true
                    state.audioFile = nil
                    state.synthesizer = nil
                    continuation.resume(throwing: error)
                }
            }
        }

        // Convert raw CAF to universally playable M4A
        let asset = AVURLAsset(url: rawCAF)
        if let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) {
            try await exporter.export(to: finalM4A, as: .m4a)
            return makeOutputFile(url: finalM4A, filename: "Voiceover.m4a")
        }

        let fallbackCAF = outputDir.appending(
            path: "Voiceover_\(UUID().uuidString.prefix(6)).caf",
            directoryHint: .notDirectory
        )
        try FileManager.default.copyItem(at: rawCAF, to: fallbackCAF)
        return makeOutputFile(url: fallbackCAF, filename: "Voiceover.caf")
    }

    // MARK: - 45. SHA-256 File Checksum & Duplicate Verifier (CryptoKit)

    static func computeFileChecksums(_ files: [IntentFile]) async throws -> String {
        var lines: [String] = []
        var hashToFiles: [String: [String]] = [:]

        for file in files {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "dat")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let (hashHex, byteCount): (String, Int64) = try SecurityScopedResourceAccess.withAccess(to: src.url) {
                let data = try Data(contentsOf: src.url, options: .mappedIfSafe)
                let digest = SHA256.hash(data: data)
                let hex = digest.map { String(format: "%02x", $0) }.joined()
                return (hex, Int64(data.count))
            }

            let sizeStr = ByteCountFormatter.string(fromByteCount: byteCount, countStyle: .file)
            lines.append("\(file.filename) (\(sizeStr))\nSHA-256: \(hashHex)")
            hashToFiles[hashHex, default: []].append(file.filename)
        }

        let duplicates = hashToFiles.values.filter { $0.count >= 2 }
        if !duplicates.isEmpty {
            let dupSummary = duplicates
                .map { "Identical files: \($0.joined(separator: " == "))" }
                .joined(separator: "\n")
            lines.append("\n" + dupSummary)
        } else if files.count >= 2 {
            lines.append("\nAll \(files.count) files have unique SHA-256 checksums.")
        }

        return lines.joined(separator: "\n\n")
    }

    // MARK: - 46. Stamp Page Numbers ("1 / N") Across Every PDF Page

    static func addPDFPageNumbers(_ file: IntentFile) async throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "pdf")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "document")
        let destURL = outputDir.appending(
            path: "\(stem)_numbered_\(UUID().uuidString.prefix(6)).pdf",
            directoryHint: .notDirectory
        )

        try SecurityScopedResourceAccess.withAccess(to: src.url) {
            guard let doc = PDFDocument(url: src.url), doc.pageCount > 0 else {
                throw StudioAdvancedEngineError.invalidPDF
            }

            var defaultBox = CGRect(x: 0, y: 0, width: 612, height: 792)
            guard let pdfCtx = CGContext(destURL as CFURL, mediaBox: &defaultBox, nil) else {
                throw StudioAdvancedEngineError.exportFailed
            }

            let totalPages = doc.pageCount
            let font = CTFontCreateWithName("HelveticaNeue-Medium" as CFString, 10, nil)
            let ink = CGColor(red: 0.36, green: 0.36, blue: 0.42, alpha: 0.85)

            for idx in 0..<totalPages {
                try Task.checkCancellation()
                guard let page = doc.page(at: idx) else { continue }
                let bounds = page.bounds(for: .mediaBox)
                var mediaBox = CGRect(origin: .zero, size: bounds.size)
                let boxData = Data(bytes: &mediaBox, count: MemoryLayout<CGRect>.size)

                pdfCtx.beginPDFPage([kCGPDFContextMediaBox: boxData] as CFDictionary)
                pdfCtx.saveGState()
                pdfCtx.translateBy(x: -bounds.origin.x, y: -bounds.origin.y)
                page.draw(with: .mediaBox, to: pdfCtx)
                pdfCtx.restoreGState()

                let label = "\(idx + 1) / \(totalPages)"
                let attrs: [NSAttributedString.Key: Any] = [
                    NSAttributedString.Key(kCTFontAttributeName as String): font,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): ink
                ]
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: label, attributes: attrs))
                let lineBounds = CTLineGetBoundsWithOptions(line, [])
                pdfCtx.textPosition = CGPoint(x: (bounds.width - lineBounds.width) / 2, y: 20)
                CTLineDraw(line, pdfCtx)

                pdfCtx.endPDFPage()
            }
            pdfCtx.closePDF()
        }

        return makeOutputFile(url: destURL, filename: "\(stem)_numbered.pdf")
    }

    // MARK: - 47. Data-to-Chart High-Resolution Bar Chart PNG (CoreGraphics + CoreText)

    static func generateDataChartPNG(
        title: String,
        labels: [String],
        values: [Double],
        horizontal: Bool = false
    ) throws -> StudioOutputFile {
        let count = min(labels.count, values.count, 12)
        guard count >= 1 else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let trimmedLabels = Array(labels.prefix(count))
        let trimmedValues = Array(values.prefix(count))
        let maxVal = max(trimmedValues.map { abs($0) }.max() ?? 1.0, 0.0001)

        let canvasW = 1600
        let canvasH = 1000
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: canvasW,
                  height: canvasH,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        // Clean warm-white studio background
        let bgColors = [
            CGColor(red: 0.99, green: 0.99, blue: 1.0, alpha: 1),
            CGColor(red: 0.95, green: 0.96, blue: 0.98, alpha: 1)
        ] as CFArray
        if let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0, 1]) {
            ctx.drawLinearGradient(bgGrad, start: CGPoint(x: 0, y: CGFloat(canvasH)), end: CGPoint(x: 0, y: 0), options: [])
        }

        let darkInk = CGColor(red: 0.11, green: 0.12, blue: 0.15, alpha: 1)
        let mutedInk = CGColor(red: 0.42, green: 0.44, blue: 0.49, alpha: 1)
        let gridStroke = CGColor(red: 0.85, green: 0.87, blue: 0.90, alpha: 0.9)

        // Chart title
        let titleFont = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 42, nil)
        let displayTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Studio Chart" : title.trimmingCharacters(in: .whitespacesAndNewlines)
        let titleLine = CTLineCreateWithAttributedString(NSAttributedString(
            string: displayTitle,
            attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): titleFont,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): darkInk
            ]
        ))
        ctx.textPosition = CGPoint(x: 84, y: CGFloat(canvasH) - 104)
        CTLineDraw(titleLine, ctx)

        let labelFont = CTFontCreateWithName("HelveticaNeue-Medium" as CFString, 22, nil)
        let valueFont = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 22, nil)

        if horizontal {
            let plotLeft: CGFloat = 280
            let plotRight: CGFloat = CGFloat(canvasW) - 140
            let plotTop: CGFloat = CGFloat(canvasH) - 170
            let plotBottom: CGFloat = 90
            let plotW = plotRight - plotLeft
            let plotH = plotTop - plotBottom
            let rowStep = plotH / CGFloat(count)
            let barH = min(56, rowStep * 0.62)

            for i in 0..<count {
                let val = trimmedValues[i]
                let ratio = CGFloat(max(0, val) / maxVal)
                let barW = max(8, plotW * ratio)
                let centerY = plotTop - (CGFloat(i) + 0.5) * rowStep
                let barRect = CGRect(x: plotLeft, y: centerY - barH / 2, width: barW, height: barH)

                let t = CGFloat(i) / CGFloat(max(1, count - 1))
                ctx.setFillColor(CGColor(red: 0.95 - t * 0.25, green: 0.42 + t * 0.14, blue: 0.26 + t * 0.46, alpha: 0.94))
                ctx.addPath(CGPath(roundedRect: barRect, cornerWidth: 12, cornerHeight: 12, transform: nil))
                ctx.fillPath()

                let lbl = String(trimmedLabels[i].prefix(18))
                let lblLine = CTLineCreateWithAttributedString(NSAttributedString(
                    string: lbl,
                    attributes: [
                        NSAttributedString.Key(kCTFontAttributeName as String): labelFont,
                        NSAttributedString.Key(kCTForegroundColorAttributeName as String): darkInk
                    ]
                ))
                let lblBounds = CTLineGetBoundsWithOptions(lblLine, [])
                ctx.textPosition = CGPoint(x: max(40, plotLeft - lblBounds.width - 20), y: centerY - lblBounds.height / 2)
                CTLineDraw(lblLine, ctx)

                let valStr = formatChartNumber(val)
                let valLine = CTLineCreateWithAttributedString(NSAttributedString(
                    string: valStr,
                    attributes: [
                        NSAttributedString.Key(kCTFontAttributeName as String): valueFont,
                        NSAttributedString.Key(kCTForegroundColorAttributeName as String): mutedInk
                    ]
                ))
                let valBounds = CTLineGetBoundsWithOptions(valLine, [])
                ctx.textPosition = CGPoint(x: barRect.maxX + 14, y: centerY - valBounds.height / 2)
                CTLineDraw(valLine, ctx)
            }
        } else {
            let plotLeft: CGFloat = 100
            let plotRight: CGFloat = CGFloat(canvasW) - 90
            let plotBottom: CGFloat = 150
            let plotTop: CGFloat = CGFloat(canvasH) - 180
            let plotW = plotRight - plotLeft
            let plotH = plotTop - plotBottom

            // Subtle horizontal gridlines
            ctx.setStrokeColor(gridStroke)
            ctx.setLineWidth(1.5)
            for step in 0...4 {
                let y = plotBottom + plotH * (CGFloat(step) / 4.0)
                ctx.move(to: CGPoint(x: plotLeft, y: y))
                ctx.addLine(to: CGPoint(x: plotRight, y: y))
            }
            ctx.strokePath()

            let slotW = plotW / CGFloat(count)
            let barW = min(110, slotW * 0.56)

            for i in 0..<count {
                let val = trimmedValues[i]
                let ratio = CGFloat(max(0, val) / maxVal)
                let barH = max(8, plotH * ratio)
                let centerX = plotLeft + (CGFloat(i) + 0.5) * slotW
                let barRect = CGRect(x: centerX - barW / 2, y: plotBottom, width: barW, height: barH)

                let t = CGFloat(i) / CGFloat(max(1, count - 1))
                ctx.setFillColor(CGColor(red: 0.95 - t * 0.25, green: 0.42 + t * 0.14, blue: 0.26 + t * 0.46, alpha: 0.94))
                ctx.addPath(CGPath(roundedRect: barRect, cornerWidth: 14, cornerHeight: 14, transform: nil))
                ctx.fillPath()

                let valStr = formatChartNumber(val)
                let valLine = CTLineCreateWithAttributedString(NSAttributedString(
                    string: valStr,
                    attributes: [
                        NSAttributedString.Key(kCTFontAttributeName as String): valueFont,
                        NSAttributedString.Key(kCTForegroundColorAttributeName as String): darkInk
                    ]
                ))
                let valBounds = CTLineGetBoundsWithOptions(valLine, [])
                ctx.textPosition = CGPoint(x: centerX - valBounds.width / 2, y: barRect.maxY + 12)
                CTLineDraw(valLine, ctx)

                let lbl = String(trimmedLabels[i].prefix(14))
                let lblLine = CTLineCreateWithAttributedString(NSAttributedString(
                    string: lbl,
                    attributes: [
                        NSAttributedString.Key(kCTFontAttributeName as String): labelFont,
                        NSAttributedString.Key(kCTForegroundColorAttributeName as String): mutedInk
                    ]
                ))
                let lblBounds = CTLineGetBoundsWithOptions(lblLine, [])
                ctx.textPosition = CGPoint(x: centerX - lblBounds.width / 2, y: plotBottom - 44)
                CTLineDraw(lblLine, ctx)
            }
        }

        guard let finalCG = ctx.makeImage() else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        let outputDir = try studioOutputDirectory()
        let destURL = outputDir.appending(
            path: "Chart_\(UUID().uuidString.prefix(6)).png",
            directoryHint: .notDirectory
        )
        guard writeCGImage(finalCG, to: destURL, utType: .png) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        return makeOutputFile(url: destURL, filename: "Chart.png")
    }

    private static func formatChartNumber(_ value: Double) -> String {
        if value.truncatingRemainder(dividingBy: 1) == 0 {
            return String(format: "%.0f", value)
        }
        return String(format: "%.1f", value)
    }

    // MARK: - 48. Circular Transparent Profile Avatar PNG

    static func createCircularAvatar(
        _ files: [IntentFile],
        size: Int = 1024
    ) async throws -> [StudioOutputFile] {
        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext()
        let px = max(128, min(size, 2048))
        var outputs: [StudioOutputFile] = []

        for file in files {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let stem = safeStem(from: file.filename, fallback: "avatar")
            let destURL = outputDir.appending(
                path: "\(stem)_avatar_\(UUID().uuidString.prefix(6)).png",
                directoryHint: .notDirectory
            )

            let ok: Bool = SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let cgImage = loadOrientedCGImage(from: src.url, context: ciContext),
                      let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                      let ctx = CGContext(
                          data: nil,
                          width: px,
                          height: px,
                          bitsPerComponent: 8,
                          bytesPerRow: 0,
                          space: colorSpace,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                      ) else {
                    return false
                }

                let target = CGFloat(px)
                let rect = CGRect(x: 0, y: 0, width: target, height: target)
                ctx.addEllipse(in: rect)
                ctx.clip()

                let iw = CGFloat(cgImage.width)
                let ih = CGFloat(cgImage.height)
                let scale = max(target / max(iw, 1), target / max(ih, 1))
                let drawW = iw * scale
                let drawH = ih * scale
                let drawRect = CGRect(x: (target - drawW) / 2, y: (target - drawH) / 2, width: drawW, height: drawH)
                ctx.interpolationQuality = .high
                ctx.draw(cgImage, in: drawRect)

                guard let finalCG = ctx.makeImage() else { return false }
                return writeCGImage(finalCG, to: destURL, utType: .png)
            }

            if ok {
                outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_avatar.png"))
            }
        }

        if outputs.isEmpty { throw StudioAdvancedEngineError.imageProcessingFailed }
        return outputs
    }

    // MARK: - 49. Deterministic Structured Data Converter (JSON <-> CSV / Pretty JSON)

    static func convertStructuredData(
        _ file: IntentFile,
        targetFormat: String
    ) throws -> StudioOutputFile {
        let rawText = try readTextFile(file)
        let stem = safeStem(from: file.filename, fallback: "data")
        let target = targetFormat.lowercased()

        if target == "csv" {
            guard let data = rawText.data(using: .utf8),
                  let parsed = try? JSONSerialization.jsonObject(with: data),
                  let array = parsed as? [[String: Any]], !array.isEmpty else {
                throw StudioAdvancedEngineError.exportFailed
            }
            var headers: [String] = []
            for row in array {
                for key in row.keys.sorted() where !headers.contains(key) {
                    headers.append(key)
                }
            }
            var csvLines: [String] = [headers.map(escapeCSVCell).joined(separator: ",")]
            for row in array {
                let cells = headers.map { key -> String in
                    guard let val = row[key], !(val is NSNull) else { return "" }
                    return escapeCSVCell("\(val)")
                }
                csvLines.append(cells.joined(separator: ","))
            }
            return try saveTextDocument(title: stem, content: csvLines.joined(separator: "\n"), fileExtension: "csv")
        } else {
            // Either pretty-print JSON or convert CSV -> JSON
            if let data = rawText.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data),
               let pretty = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
               let prettyStr = String(data: pretty, encoding: .utf8) {
                return try saveTextDocument(title: "\(stem)_pretty", content: prettyStr, fileExtension: "json")
            }

            // Parse CSV rows into JSON array of objects
            let rows = rawText
                .split(whereSeparator: \.isNewline)
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            guard rows.count >= 2 else {
                throw StudioAdvancedEngineError.exportFailed
            }
            let headers = parseCSVLine(rows[0])
            var objects: [[String: String]] = []
            for row in rows.dropFirst() {
                let vals = parseCSVLine(row)
                var dict: [String: String] = [:]
                for (i, header) in headers.enumerated() {
                    dict[header] = i < vals.count ? vals[i] : ""
                }
                objects.append(dict)
            }
            let jsonData = try JSONSerialization.data(withJSONObject: objects, options: [.prettyPrinted, .sortedKeys])
            let jsonStr = String(data: jsonData, encoding: .utf8) ?? "[]"
            return try saveTextDocument(title: stem, content: jsonStr, fileExtension: "json")
        }
    }

    private static func escapeCSVCell(_ text: String) -> String {
        if text.contains(",") || text.contains("\"") || text.contains("\n") {
            return "\"\(text.replacingOccurrences(of: "\"", with: "\"\""))\""
        }
        return text
    }

    private static func parseCSVLine(_ line: String) -> [String] {
        var result: [String] = []
        var current = ""
        var inQuotes = false
        let chars = Array(line)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if ch == "\"" {
                if inQuotes && i + 1 < chars.count && chars[i + 1] == "\"" {
                    // RFC 4180 escaped quote ("") inside a quoted field
                    current.append("\"")
                    i += 1
                } else {
                    inQuotes.toggle()
                }
            } else if ch == "," && !inQuotes {
                result.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(ch)
            }
            i += 1
        }
        result.append(current.trimmingCharacters(in: .whitespaces))
        return result
    }

    // MARK: - 50. Polaroid / Gallery Print Frame with Optional Caption

    static func createPolaroidFrame(
        _ files: [IntentFile],
        caption: String? = nil
    ) async throws -> [StudioOutputFile] {
        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext()
        let cleanCaption = caption?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var outputs: [StudioOutputFile] = []

        for file in files {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "jpg")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let stem = safeStem(from: file.filename, fallback: "polaroid")
            let destURL = outputDir.appending(
                path: "\(stem)_polaroid_\(UUID().uuidString.prefix(6)).jpg",
                directoryHint: .notDirectory
            )

            let ok: Bool = SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let cgImage = loadOrientedCGImage(from: src.url, context: ciContext) else { return false }
                let imgW = CGFloat(cgImage.width)
                let imgH = CGFloat(cgImage.height)
                let sideBorder = max(44, min(imgW, imgH) * 0.065).rounded()
                let topBorder = sideBorder
                let bottomBorder = (sideBorder * 3.4).rounded()
                let canvasW = Int((imgW + sideBorder * 2).rounded())
                let canvasH = Int((imgH + topBorder + bottomBorder).rounded())

                guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                      let ctx = CGContext(
                          data: nil,
                          width: canvasW,
                          height: canvasH,
                          bitsPerComponent: 8,
                          bytesPerRow: 0,
                          space: colorSpace,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                      ) else {
                    return false
                }

                // Warm matte paper backdrop
                ctx.setFillColor(CGColor(red: 0.985, green: 0.982, blue: 0.972, alpha: 1))
                ctx.fill(CGRect(x: 0, y: 0, width: canvasW, height: canvasH))

                let photoRect = CGRect(x: sideBorder, y: bottomBorder, width: imgW, height: imgH)
                ctx.interpolationQuality = .high
                ctx.draw(cgImage, in: photoRect)

                // Subtle recessed print hairline
                ctx.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.08))
                ctx.setLineWidth(max(1, min(imgW, imgH) * 0.0018))
                ctx.stroke(photoRect)

                if !cleanCaption.isEmpty {
                    let fontSize = max(24, bottomBorder * 0.28)
                    let font = CTFontCreateWithName("Georgia-Italic" as CFString, fontSize, nil)
                    let ink = CGColor(red: 0.22, green: 0.21, blue: 0.20, alpha: 0.92)
                    let attrs: [NSAttributedString.Key: Any] = [
                        NSAttributedString.Key(kCTFontAttributeName as String): font,
                        NSAttributedString.Key(kCTForegroundColorAttributeName as String): ink
                    ]
                    let line = CTLineCreateWithAttributedString(NSAttributedString(string: cleanCaption, attributes: attrs))
                    let bounds = CTLineGetBoundsWithOptions(line, [])
                    ctx.textPosition = CGPoint(
                        x: (CGFloat(canvasW) - bounds.width) / 2,
                        y: (bottomBorder - bounds.height) / 2 - bounds.origin.y
                    )
                    CTLineDraw(line, ctx)
                }

                guard let finalCG = ctx.makeImage() else { return false }
                return writeCGImage(finalCG, to: destURL, utType: .jpeg)
            }

            if ok {
                outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_polaroid.jpg"))
            }
        }

        if outputs.isEmpty { throw StudioAdvancedEngineError.imageProcessingFailed }
        return outputs
    }

    // MARK: - 51. Encode Image as Base64 Data URI (HTML / CSS / Markdown Ready)

    static func convertImageToBase64DataURI(_ file: IntentFile) throws -> String {
        let src = try materialize(file, fallbackExtension: "png")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let ext = src.url.pathExtension.lowercased()
        let mime: String = switch ext {
        case "jpg", "jpeg": "image/jpeg"
        case "webp": "image/webp"
        case "gif": "image/gif"
        case "heic", "heif": "image/heic"
        case "svg": "image/svg+xml"
        default: "image/png"
        }

        let data: Data = try SecurityScopedResourceAccess.withAccess(to: src.url) {
            try Data(contentsOf: src.url)
        }
        return "data:\(mime);base64,\(data.base64EncodedString())"
    }

    // MARK: - 52. Adjust Audio Playback Speed (0.5× – 2.0× via AVMutableComposition)

    static func changeAudioSpeed(
        _ file: IntentFile,
        speedMultiplier: Double
    ) async throws -> (output: StudioOutputFile, appliedSpeed: Double) {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "audio")
        let clampedSpeed = max(0.5, min(speedMultiplier, 2.0))
        let speedTag = String(format: "%.2gx", clampedSpeed).replacingOccurrences(of: ".", with: "_")
        let destURL = outputDir.appending(
            path: "\(stem)_\(speedTag)_\(UUID().uuidString.prefix(6)).m4a",
            directoryHint: .notDirectory
        )

        try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            let duration = try await asset.load(.duration)
            let totalSec = CMTimeGetSeconds(duration)
            guard totalSec.isFinite, totalSec > 0.1,
                  let audioTrack = try await asset.loadTracks(withMediaType: .audio).first else {
                throw StudioAdvancedEngineError.noAudioTrackFound
            }

            let comp = AVMutableComposition()
            guard let ca = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            let fullRange = CMTimeRange(start: .zero, duration: duration)
            try ca.insertTimeRange(fullRange, of: audioTrack, at: .zero)
            let scaledDuration = CMTime(seconds: totalSec / clampedSpeed, preferredTimescale: 600)
            ca.scaleTimeRange(fullRange, toDuration: scaledDuration)

            guard let exporter = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetAppleM4A) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            try await exporter.export(to: destURL, as: .m4a)
        }

        return (makeOutputFile(url: destURL, filename: "\(stem)_\(speedTag).m4a"), clampedSpeed)
    }

    // MARK: - 53. Rounded-Corner Transparent PNG Clipper

    static func applyImageRoundedCorners(
        _ files: [IntentFile],
        cornerRadiusPercent: Double = 18.0
    ) async throws -> [StudioOutputFile] {
        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext()
        let pct = max(2.0, min(cornerRadiusPercent, 50.0)) / 100.0
        var outputs: [StudioOutputFile] = []

        for file in files {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let stem = safeStem(from: file.filename, fallback: "rounded")
            let destURL = outputDir.appending(
                path: "\(stem)_rounded_\(UUID().uuidString.prefix(6)).png",
                directoryHint: .notDirectory
            )

            let ok: Bool = SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let cgImage = loadOrientedCGImage(from: src.url, context: ciContext),
                      let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                      let ctx = CGContext(
                          data: nil,
                          width: cgImage.width,
                          height: cgImage.height,
                          bitsPerComponent: 8,
                          bytesPerRow: 0,
                          space: colorSpace,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                      ) else {
                    return false
                }

                let w = CGFloat(cgImage.width)
                let h = CGFloat(cgImage.height)
                let rect = CGRect(x: 0, y: 0, width: w, height: h)
                let radius = min(w, h) * CGFloat(pct)
                ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
                ctx.clip()
                ctx.interpolationQuality = .high
                ctx.draw(cgImage, in: rect)

                guard let finalCG = ctx.makeImage() else { return false }
                return writeCGImage(finalCG, to: destURL, utType: .png)
            }

            if ok {
                outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_rounded.png"))
            }
        }

        if outputs.isEmpty { throw StudioAdvancedEngineError.imageProcessingFailed }
        return outputs
    }

    // MARK: - 54. GPU-Accelerated CoreImage Video Filters (Mono / Vivid / Warm / Sepia / Enhance / Blur / Sharpen)

    static func applyVideoFilter(
        _ file: IntentFile,
        style: StudioImageFilterStyle
    ) async throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let destURL = outputDir.appending(
            path: "\(stem)_\(style.rawValue)_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            guard !tracks.isEmpty else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }

            let videoComp = try await makeFilteredVideoComposition(for: asset) { request in
                let base = request.sourceImage
                var processed = base

                switch style {
                case .mono:
                    if let f = CIFilter(name: "CIPhotoEffectMono") {
                        f.setValue(processed, forKey: kCIInputImageKey)
                        if let out = f.outputImage { processed = out }
                    }
                case .vivid:
                    if let f = CIFilter(name: "CIVibrance") {
                        f.setValue(processed, forKey: kCIInputImageKey)
                        f.setValue(0.65, forKey: kCIInputAmountKey)
                        if let out = f.outputImage { processed = out }
                    }
                case .warm:
                    if let f = CIFilter(name: "CITemperatureAndTint") {
                        f.setValue(processed, forKey: kCIInputImageKey)
                        f.setValue(CIVector(x: 7800, y: 0), forKey: "inputNeutral")
                        f.setValue(CIVector(x: 6500, y: 0), forKey: "inputTargetNeutral")
                        if let out = f.outputImage { processed = out }
                    }
                case .sepia:
                    if let f = CIFilter(name: "CISepiaTone") {
                        f.setValue(processed, forKey: kCIInputImageKey)
                        f.setValue(0.8, forKey: kCIInputIntensityKey)
                        if let out = f.outputImage { processed = out }
                    }
                case .autoEnhance:
                    for f in processed.autoAdjustmentFilters() {
                        f.setValue(processed, forKey: kCIInputImageKey)
                        if let out = f.outputImage { processed = out }
                    }
                case .blur:
                    if let f = CIFilter(name: "CIGaussianBlur") {
                        f.setValue(processed.clampedToExtent(), forKey: kCIInputImageKey)
                        f.setValue(6.0, forKey: kCIInputRadiusKey)
                        if let out = f.outputImage?.cropped(to: base.extent) { processed = out }
                    }
                case .sharpen:
                    if let f = CIFilter(name: "CIUnsharpMask") {
                        f.setValue(processed, forKey: kCIInputImageKey)
                        f.setValue(2.5, forKey: kCIInputRadiusKey)
                        f.setValue(0.65, forKey: kCIInputIntensityKey)
                        if let out = f.outputImage { processed = out }
                    }
                }

                return processed.cropped(to: base.extent)
            }

            guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            exporter.videoComposition = videoComp
            exporter.shouldOptimizeForNetworkUse = true
            try await exporter.export(to: destURL, as: .mp4)
        }

        return makeOutputFile(url: destURL, filename: "\(stem)_\(style.rawValue).mp4")
    }

    // MARK: - 55. Animated GIF Builder from Image Sequence (ImageIO)

    static func createAnimatedGIFFromImages(
        _ files: [IntentFile],
        frameDelaySeconds: Double = 0.45
    ) async throws -> StudioOutputFile {
        guard files.count >= 2 else {
            throw StudioAdvancedEngineError.needsAtLeastTwoImages
        }

        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext()
        var loaded: [CGImage] = []

        for file in files.prefix(30) {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }
            let cg: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                loadOrientedCGImage(from: src.url, context: ciContext)
            }
            if let cg { loaded.append(cg) }
        }

        guard loaded.count >= 2 else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        // Normalize all frames to a crisp max-960px canvas matching the first image's aspect ratio
        let firstW = CGFloat(loaded[0].width)
        let firstH = CGFloat(loaded[0].height)
        let scale = min(1.0, 960.0 / max(max(firstW, firstH), 1.0))
        let canvasW = max(2, Int((firstW * scale).rounded()))
        let canvasH = max(2, Int((firstH * scale).rounded()))
        let delay = max(0.08, min(frameDelaySeconds, 3.0))

        let destURL = outputDir.appending(
            path: "Animated_\(UUID().uuidString.prefix(6)).gif",
            directoryHint: .notDirectory
        )
        guard let dest = CGImageDestinationCreateWithURL(
            destURL as CFURL,
            UTType.gif.identifier as CFString,
            loaded.count,
            nil
        ), let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
            throw StudioAdvancedEngineError.exportFailed
        }

        let gifFileProps: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFLoopCount: 0
            ]
        ]
        CGImageDestinationSetProperties(dest, gifFileProps as CFDictionary)

        let frameProps: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFDelayTime: delay,
                kCGImagePropertyGIFUnclampedDelayTime: delay
            ]
        ]

        for img in loaded {
            try Task.checkCancellation()
            guard let ctx = CGContext(
                data: nil,
                width: canvasW,
                height: canvasH,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                continue
            }
            ctx.setFillColor(CGColor(red: 0.05, green: 0.05, blue: 0.06, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: canvasW, height: canvasH))

            let iw = CGFloat(img.width)
            let ih = CGFloat(img.height)
            let fit = min(CGFloat(canvasW) / max(iw, 1), CGFloat(canvasH) / max(ih, 1))
            let dw = iw * fit
            let dh = ih * fit
            ctx.interpolationQuality = .high
            ctx.draw(img, in: CGRect(x: (CGFloat(canvasW) - dw) / 2, y: (CGFloat(canvasH) - dh) / 2, width: dw, height: dh))

            if let normalized = ctx.makeImage() {
                CGImageDestinationAddImage(dest, normalized, frameProps as CFDictionary)
            }
        }

        guard CGImageDestinationFinalize(dest) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        return makeOutputFile(url: destURL, filename: "Animated.gif")
    }

    // MARK: - 56. Side-by-Side 2-Video Split-Screen Comparison (1080p MP4)

    static func createSplitScreenVideo(_ files: [IntentFile]) async throws -> StudioOutputFile {
        guard files.count >= 2 else {
            throw StudioAdvancedEngineError.noVideoTrackFound
        }

        let outputDir = try studioOutputDirectory()
        let leftSrc = try materialize(files[0], fallbackExtension: "mp4")
        let rightSrc = try materialize(files[1], fallbackExtension: "mp4")
        defer {
            if leftSrc.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: leftSrc.url) }
            if rightSrc.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: rightSrc.url) }
        }

        let destURL = outputDir.appending(
            path: "SplitScreen_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        try await SecurityScopedResourceAccess.withAccess(to: leftSrc.url) {
            try await SecurityScopedResourceAccess.withAccess(to: rightSrc.url) {
                let leftAsset = AVURLAsset(url: leftSrc.url)
                let rightAsset = AVURLAsset(url: rightSrc.url)
                let leftDur = try await leftAsset.load(.duration)
                let rightDur = try await rightAsset.load(.duration)
                let commonDur = CMTimeMinimum(leftDur, rightDur)
                guard CMTimeGetSeconds(commonDur) > 0.1,
                      let leftTrack = try await leftAsset.loadTracks(withMediaType: .video).first,
                      let rightTrack = try await rightAsset.loadTracks(withMediaType: .video).first else {
                    throw StudioAdvancedEngineError.noVideoTrackFound
                }

                let comp = AVMutableComposition()
                guard let compLeft = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
                      let compRight = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                    throw StudioAdvancedEngineError.exportFailed
                }

                let range = CMTimeRange(start: .zero, duration: commonDur)
                try compLeft.insertTimeRange(range, of: leftTrack, at: .zero)
                try compRight.insertTimeRange(range, of: rightTrack, at: .zero)

                if let audioTrack = try await leftAsset.loadTracks(withMediaType: .audio).first,
                   let compAudio = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                    try compAudio.insertTimeRange(range, of: audioTrack, at: .zero)
                }

                let renderSize = CGSize(width: 1920, height: 1080)
                let halfW: CGFloat = 960
                let leftSize = try await leftTrack.load(.naturalSize)
                let rightSize = try await rightTrack.load(.naturalSize)
                let leftPref = try await leftTrack.load(.preferredTransform)
                let rightPref = try await rightTrack.load(.preferredTransform)

                func fitTransform(natural: CGSize, preferred: CGAffineTransform, offsetX: CGFloat) -> CGAffineTransform {
                    let oriented = natural.applying(preferred)
                    let ow = max(abs(oriented.width), 1)
                    let oh = max(abs(oriented.height), 1)
                    let scale = min(halfW / ow, renderSize.height / oh)
                    let tx = offsetX + (halfW - ow * scale) / 2
                    let ty = (renderSize.height - oh * scale) / 2
                    return preferred
                        .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                        .concatenating(CGAffineTransform(translationX: tx, y: ty))
                }

                var leftConfig = AVVideoCompositionLayerInstruction.Configuration(assetTrack: compLeft)
                leftConfig.setTransform(fitTransform(natural: leftSize, preferred: leftPref, offsetX: 0), at: .zero)
                let leftInstr = AVVideoCompositionLayerInstruction(configuration: leftConfig)

                var rightConfig = AVVideoCompositionLayerInstruction.Configuration(assetTrack: compRight)
                rightConfig.setTransform(fitTransform(natural: rightSize, preferred: rightPref, offsetX: halfW), at: .zero)
                let rightInstr = AVVideoCompositionLayerInstruction(configuration: rightConfig)

                var mainInstrConfig = AVVideoCompositionInstruction.Configuration()
                mainInstrConfig.timeRange = range
                mainInstrConfig.layerInstructions = [leftInstr, rightInstr]
                let mainInstr = AVVideoCompositionInstruction(configuration: mainInstrConfig)

                var compConfig = AVVideoComposition.Configuration()
                compConfig.renderSize = renderSize
                compConfig.frameDuration = CMTime(value: 1, timescale: 30)
                compConfig.instructions = [mainInstr]
                let videoComp = AVVideoComposition(configuration: compConfig)

                guard let exporter = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else {
                    throw StudioAdvancedEngineError.exportFailed
                }
                exporter.videoComposition = videoComp
                exporter.shouldOptimizeForNetworkUse = true
                try await exporter.export(to: destURL, as: .mp4)
            }
        }

        return makeOutputFile(url: destURL, filename: "SplitScreenCompare.mp4")
    }

    // MARK: - 57. 2-Video Picture-in-Picture (PiP) Overlay (1080p MP4)

    static func createPictureInPictureVideo(
        _ files: [IntentFile],
        corner: String = "bottomRight"
    ) async throws -> StudioOutputFile {
        guard files.count >= 2 else {
            throw StudioAdvancedEngineError.noVideoTrackFound
        }

        let outputDir = try studioOutputDirectory()
        let mainSrc = try materialize(files[0], fallbackExtension: "mp4")
        let pipSrc = try materialize(files[1], fallbackExtension: "mp4")
        defer {
            if mainSrc.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: mainSrc.url) }
            if pipSrc.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: pipSrc.url) }
        }

        let destURL = outputDir.appending(
            path: "PictureInPicture_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )
        let cornerLower = corner.lowercased()

        try await SecurityScopedResourceAccess.withAccess(to: mainSrc.url) {
            try await SecurityScopedResourceAccess.withAccess(to: pipSrc.url) {
                let mainAsset = AVURLAsset(url: mainSrc.url)
                let pipAsset = AVURLAsset(url: pipSrc.url)
                let mainDur = try await mainAsset.load(.duration)
                let pipDur = try await pipAsset.load(.duration)
                let pipInsertDur = CMTimeMinimum(mainDur, pipDur)
                guard CMTimeGetSeconds(mainDur) > 0.1,
                      let mainTrack = try await mainAsset.loadTracks(withMediaType: .video).first,
                      let pipTrack = try await pipAsset.loadTracks(withMediaType: .video).first else {
                    throw StudioAdvancedEngineError.noVideoTrackFound
                }

                let comp = AVMutableComposition()
                guard let compPip = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
                      let compMain = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                    throw StudioAdvancedEngineError.exportFailed
                }

                try compMain.insertTimeRange(CMTimeRange(start: .zero, duration: mainDur), of: mainTrack, at: .zero)
                try compPip.insertTimeRange(CMTimeRange(start: .zero, duration: pipInsertDur), of: pipTrack, at: .zero)

                if let mainAudio = try await mainAsset.loadTracks(withMediaType: .audio).first,
                   let compAudio = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                    try compAudio.insertTimeRange(CMTimeRange(start: .zero, duration: mainDur), of: mainAudio, at: .zero)
                }

                let renderSize = CGSize(width: 1920, height: 1080)
                let mainNat = try await mainTrack.load(.naturalSize)
                let mainPref = try await mainTrack.load(.preferredTransform)
                let mainOriented = mainNat.applying(mainPref)
                let mainScale = min(renderSize.width / max(abs(mainOriented.width), 1), renderSize.height / max(abs(mainOriented.height), 1))
                let mainTx = (renderSize.width - abs(mainOriented.width) * mainScale) / 2
                let mainTy = (renderSize.height - abs(mainOriented.height) * mainScale) / 2
                let mainTransform = mainPref
                    .concatenating(CGAffineTransform(scaleX: mainScale, y: mainScale))
                    .concatenating(CGAffineTransform(translationX: mainTx, y: mainTy))

                let pipNat = try await pipTrack.load(.naturalSize)
                let pipPref = try await pipTrack.load(.preferredTransform)
                let pipOriented = pipNat.applying(pipPref)
                let targetPipW: CGFloat = 520
                let pipScale = targetPipW / max(abs(pipOriented.width), 1)
                let scaledPipW = abs(pipOriented.width) * pipScale
                let scaledPipH = abs(pipOriented.height) * pipScale
                let margin: CGFloat = 44

                let pipX: CGFloat = (cornerLower.contains("left")) ? margin : (renderSize.width - scaledPipW - margin)
                let pipY: CGFloat = (cornerLower.contains("top")) ? margin : (renderSize.height - scaledPipH - margin)
                let pipTransform = pipPref
                    .concatenating(CGAffineTransform(scaleX: pipScale, y: pipScale))
                    .concatenating(CGAffineTransform(translationX: pipX, y: pipY))

                var pipConfig = AVVideoCompositionLayerInstruction.Configuration(assetTrack: compPip)
                pipConfig.setTransform(pipTransform, at: .zero)
                let pipInstr = AVVideoCompositionLayerInstruction(configuration: pipConfig)

                var mainConfig = AVVideoCompositionLayerInstruction.Configuration(assetTrack: compMain)
                mainConfig.setTransform(mainTransform, at: .zero)
                let mainInstr = AVVideoCompositionLayerInstruction(configuration: mainConfig)

                var instrConfig = AVVideoCompositionInstruction.Configuration()
                instrConfig.timeRange = CMTimeRange(start: .zero, duration: mainDur)
                // First layer in layerInstructions is drawn on top
                instrConfig.layerInstructions = [pipInstr, mainInstr]
                let instruction = AVVideoCompositionInstruction(configuration: instrConfig)

                var compConfig = AVVideoComposition.Configuration()
                compConfig.renderSize = renderSize
                compConfig.frameDuration = CMTime(value: 1, timescale: 30)
                compConfig.instructions = [instruction]
                let videoComp = AVVideoComposition(configuration: compConfig)

                guard let exporter = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else {
                    throw StudioAdvancedEngineError.exportFailed
                }
                exporter.videoComposition = videoComp
                exporter.shouldOptimizeForNetworkUse = true
                try await exporter.export(to: destURL, as: .mp4)
            }
        }

        return makeOutputFile(url: destURL, filename: "PictureInPicture.mp4")
    }

    // MARK: - 58. Standalone High-Res Audio Waveform Image PNG (AVAssetReader PCM)

    static func renderAudioWaveformPNG(
        _ audioFile: IntentFile,
        title: String? = nil
    ) async throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(audioFile, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: audioFile.filename, fallback: "waveform")
        let displayTitle = (title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? title!.trimmingCharacters(in: .whitespacesAndNewlines)
            : stem

        let bars: [CGFloat] = try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            guard let audioTrack = try await asset.loadTracks(withMediaType: .audio).first else {
                throw StudioAdvancedEngineError.noAudioTrackFound
            }

            let barCount = 80
            var amplitudes = [CGFloat](repeating: 0.25, count: barCount)
            if let reader = try? AVAssetReader(asset: asset) {
                let settings: [String: Any] = [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVLinearPCMBitDepthKey: 16,
                    AVLinearPCMIsBigEndianKey: false,
                    AVLinearPCMIsFloatKey: false,
                    AVLinearPCMIsNonInterleaved: false
                ]
                let output = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: settings)
                if reader.canAdd(output) {
                    reader.add(output)
                    reader.startReading()
                    var samples: [Float] = []
                    while let buf = output.copyNextSampleBuffer() {
                        if let block = CMSampleBufferGetDataBuffer(buf) {
                            let len = CMBlockBufferGetDataLength(block)
                            var data = Data(count: len)
                            data.withUnsafeMutableBytes { raw in
                                if let base = raw.baseAddress {
                                    _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: len, destination: base)
                                }
                            }
                            data.withUnsafeBytes { ptr in
                                let int16Ptr = ptr.bindMemory(to: Int16.self)
                                let step = max(1, int16Ptr.count / 120)
                                for i in stride(from: 0, to: int16Ptr.count, by: step) {
                                    samples.append(abs(Float(int16Ptr[i])) / Float(Int16.max))
                                }
                            }
                        }
                    }
                    if !samples.isEmpty {
                        let chunk = max(1, samples.count / barCount)
                        var maxPeak: Float = 0.01
                        var rawPeaks = [Float](repeating: 0, count: barCount)
                        for b in 0..<barCount {
                            let s = b * chunk
                            let e = min(samples.count, s + chunk)
                            if s < e {
                                let p = samples[s..<e].max() ?? 0
                                rawPeaks[b] = p
                                if p > maxPeak { maxPeak = p }
                            }
                        }
                        amplitudes = rawPeaks.map { CGFloat(max(0.10, min(1.0, $0 / maxPeak))) }
                    }
                }
            }
            return amplitudes
        }

        let canvasW = 1600
        let canvasH = 520
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: canvasW,
                  height: canvasH,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let bgColors = [
            CGColor(red: 0.07, green: 0.08, blue: 0.14, alpha: 1),
            CGColor(red: 0.14, green: 0.10, blue: 0.22, alpha: 1)
        ] as CFArray
        if let grad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0, 1]) {
            ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: CGFloat(canvasH)), end: CGPoint(x: CGFloat(canvasW), y: 0), options: [])
        }

        let areaW: CGFloat = 1360
        let startX = (CGFloat(canvasW) - areaW) / 2
        let centerY: CGFloat = 230
        let maxBarH: CGFloat = 260
        let stepX = areaW / CGFloat(bars.count)
        let barW = max(7, stepX * 0.56)

        for (i, amp) in bars.enumerated() {
            let h = max(12, amp * maxBarH)
            let rect = CGRect(x: startX + CGFloat(i) * stepX, y: centerY - h / 2, width: barW, height: h)
            let t = CGFloat(i) / CGFloat(max(1, bars.count - 1))
            ctx.setFillColor(CGColor(red: 0.98 - t * 0.34, green: 0.42 + t * 0.18, blue: 0.34 + t * 0.54, alpha: 0.94))
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: barW / 2, cornerHeight: barW / 2, transform: nil))
            ctx.fillPath()
        }

        let titleFont = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 30, nil)
        let titleLine = CTLineCreateWithAttributedString(NSAttributedString(
            string: displayTitle,
            attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): titleFont,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 1, green: 1, blue: 1, alpha: 0.92)
            ]
        ))
        let bounds = CTLineGetBoundsWithOptions(titleLine, [])
        ctx.textPosition = CGPoint(x: (CGFloat(canvasW) - bounds.width) / 2, y: 425)
        CTLineDraw(titleLine, ctx)

        guard let finalCG = ctx.makeImage() else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        let destURL = outputDir.appending(
            path: "\(stem)_waveform_\(UUID().uuidString.prefix(6)).png",
            directoryHint: .notDirectory
        )
        guard writeCGImage(finalCG, to: destURL, utType: .png) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        return makeOutputFile(url: destURL, filename: "\(stem)_waveform.png")
    }

    // MARK: - 59. Native Cross-Platform ZIP Archive Extractor (Compression Framework)

    static func extractZIPArchive(_ file: IntentFile) async throws -> [StudioOutputFile] {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "zip")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let zipData: Data = try SecurityScopedResourceAccess.withAccess(to: src.url) {
            try Data(contentsOf: src.url, options: .mappedIfSafe)
        }

        // Parse via Central Directory first (handles macOS Finder & NSFileCoordinator data-descriptor ZIPs),
        // with automatic local-header fallback — zero-copy over memory-mapped Data.
        let entries = StudioZIPCentralDirectoryParser.parseEntries(from: zipData, maxEntries: 50)
        guard !entries.isEmpty else {
            throw StudioAdvancedEngineError.exportFailed
        }

        var outputs: [StudioOutputFile] = []
        let totalLen = zipData.count

        for entry in entries {
            try Task.checkCancellation()
            let dataStart = entry.dataOffset
            let dataEnd = dataStart + entry.compressedSize
            guard dataStart >= 0, dataEnd <= totalLen, entry.compressedSize >= 0 else { continue }

            let cleanLeaf = URL(filePath: entry.name).lastPathComponent
            guard !cleanLeaf.isEmpty else { continue }

            let extractedData: Data?
            if entry.uncompressedSize == 0 {
                extractedData = Data()
            } else if entry.method == 0 {
                extractedData = zipData.subdata(in: dataStart..<dataEnd)
            } else if entry.method == 8 && entry.uncompressedSize > 0 && entry.uncompressedSize <= 128 * 1024 * 1024 {
                var dst = Data(count: entry.uncompressedSize)
                let decodedCount = dst.withUnsafeMutableBytes { dstPtr -> Int in
                    guard let dstBase = dstPtr.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                    return zipData.withUnsafeBytes { srcRaw -> Int in
                        guard let srcBase = srcRaw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                        return compression_decode_buffer(
                            dstBase,
                            entry.uncompressedSize,
                            srcBase.advanced(by: dataStart),
                            entry.compressedSize,
                            nil,
                            COMPRESSION_ZLIB
                        )
                    }
                }
                extractedData = decodedCount > 0 ? dst.prefix(decodedCount) : nil
            } else {
                extractedData = nil
            }

            if let extractedData {
                let ext = URL(filePath: cleanLeaf).pathExtension
                let stem = URL(filePath: cleanLeaf).deletingPathExtension().lastPathComponent
                let safeStem = stem.isEmpty ? "item" : stem
                let diskName = ext.isEmpty
                    ? "\(safeStem)_\(UUID().uuidString.prefix(5))"
                    : "\(safeStem)_\(UUID().uuidString.prefix(5)).\(ext)"
                let destURL = outputDir.appending(path: diskName, directoryHint: .notDirectory)
                if (try? extractedData.write(to: destURL, options: .atomic)) != nil {
                    outputs.append(makeOutputFile(url: destURL, filename: cleanLeaf))
                }
            }
        }

        if outputs.isEmpty { throw StudioAdvancedEngineError.exportFailed }
        return outputs
    }

    // MARK: - 60. Cinematic GPU Video + Audio Fade-In / Fade-Out

    static func addVideoFadeInOut(
        _ file: IntentFile,
        fadeInSeconds: Double = 1.0,
        fadeOutSeconds: Double = 1.5
    ) async throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let destURL = outputDir.appending(
            path: "\(stem)_fade_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            let duration = try await asset.load(.duration)
            let totalSec = CMTimeGetSeconds(duration)
            guard totalSec.isFinite, totalSec > 0.2,
                  !(try await asset.loadTracks(withMediaType: .video)).isEmpty else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }

            let fadeIn = max(0, min(fadeInSeconds, totalSec * 0.45))
            let fadeOut = max(0, min(fadeOutSeconds, totalSec * 0.45))

            let videoComp = try await makeFilteredVideoComposition(for: asset) { request in
                let base = request.sourceImage
                let t = CMTimeGetSeconds(request.compositionTime)
                var alpha: CGFloat = 1.0
                if fadeIn > 0.05 && t < fadeIn {
                    alpha = min(alpha, CGFloat(max(0, t / fadeIn)))
                }
                if fadeOut > 0.05 && t > (totalSec - fadeOut) {
                    alpha = min(alpha, CGFloat(max(0, (totalSec - t) / fadeOut)))
                }

                if alpha < 0.999, let colorMatrix = CIFilter(name: "CIColorMatrix") {
                    colorMatrix.setValue(base, forKey: kCIInputImageKey)
                    colorMatrix.setValue(CIVector(x: 0, y: 0, z: 0, w: alpha), forKey: "inputAVector")
                    let faded = colorMatrix.outputImage ?? base
                    let black = CIImage(color: CIColor.black).cropped(to: base.extent)
                    return faded.composited(over: black).cropped(to: base.extent)
                }
                return base
            }

            var audioMix: AVMutableAudioMix?
            if let audioTrack = try await asset.loadTracks(withMediaType: .audio).first {
                let params = AVMutableAudioMixInputParameters(track: audioTrack)
                params.setVolume(1.0, at: .zero)
                if fadeIn > 0.05 {
                    params.setVolumeRamp(
                        fromStartVolume: 0.0,
                        toEndVolume: 1.0,
                        timeRange: CMTimeRange(start: .zero, duration: CMTime(seconds: fadeIn, preferredTimescale: 600))
                    )
                }
                if fadeOut > 0.05 {
                    params.setVolumeRamp(
                        fromStartVolume: 1.0,
                        toEndVolume: 0.0,
                        timeRange: CMTimeRange(
                            start: CMTime(seconds: max(0, totalSec - fadeOut), preferredTimescale: 600),
                            duration: CMTime(seconds: fadeOut, preferredTimescale: 600)
                        )
                    )
                }
                let mix = AVMutableAudioMix()
                mix.inputParameters = [params]
                audioMix = mix
            }

            guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            exporter.videoComposition = videoComp
            exporter.audioMix = audioMix
            exporter.shouldOptimizeForNetworkUse = true
            try await exporter.export(to: destURL, as: .mp4)
        }

        return makeOutputFile(url: destURL, filename: "\(stem)_faded.mp4")
    }

    // MARK: - 61. Styled Responsive Dark/Light HTML Document Exporter

    static func createStyledHTMLDocument(
        title: String,
        content: String
    ) throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let cleanTitle = title
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        let displayTitle = cleanTitle.isEmpty ? "Studio Document" : cleanTitle
        let stem = String(displayTitle.prefix(48))
        let destURL = outputDir.appending(
            path: "\(stem)_\(UUID().uuidString.prefix(6)).html",
            directoryHint: .notDirectory
        )

        func escapeHTML(_ raw: String) -> String {
            raw
                .replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
        }

        func renderInlineMarkdown(_ raw: String) -> String {
            var html = escapeHTML(raw)
            // Render inline `code` spans first
            let codeParts = html.components(separatedBy: "`")
            if codeParts.count >= 3 {
                var rebuilt = ""
                for (idx, part) in codeParts.enumerated() {
                    if idx % 2 == 1 && idx < codeParts.count - 1 {
                        rebuilt += "<code>\(part)</code>"
                    } else {
                        rebuilt += part
                    }
                }
                html = rebuilt
            }
            // Render **bold** spans
            let boldParts = html.components(separatedBy: "**")
            if boldParts.count >= 3 {
                var rebuilt = ""
                for (idx, part) in boldParts.enumerated() {
                    if idx % 2 == 1 && idx < boldParts.count - 1 {
                        rebuilt += "<strong>\(part)</strong>"
                    } else {
                        rebuilt += part
                    }
                }
                html = rebuilt
            }
            return html
        }

        func numberedListBody(_ line: String) -> String? {
            guard let dotIndex = line.firstIndex(of: ".") else { return nil }
            let prefix = line[..<dotIndex]
            guard !prefix.isEmpty, prefix.allSatisfy(\.isNumber) else { return nil }
            let afterDot = line.index(after: dotIndex)
            guard afterDot < line.endIndex, line[afterDot] == " " else { return nil }
            return String(line[line.index(after: afterDot)...])
        }

        let normalizedContent = content
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let allLines = normalizedContent.components(separatedBy: "\n")

        var blocks: [String] = []
        var paragraphBuffer: [String] = []
        var ulBuffer: [String] = []
        var olBuffer: [String] = []

        func flushBuffers() {
            if !paragraphBuffer.isEmpty {
                let joined = paragraphBuffer.map(renderInlineMarkdown).joined(separator: "<br>")
                blocks.append("<p>\(joined)</p>")
                paragraphBuffer.removeAll()
            }
            if !ulBuffer.isEmpty {
                let items = ulBuffer.map { "<li>\(renderInlineMarkdown($0))</li>" }.joined()
                blocks.append("<ul>\(items)</ul>")
                ulBuffer.removeAll()
            }
            if !olBuffer.isEmpty {
                let items = olBuffer.map { "<li>\(renderInlineMarkdown($0))</li>" }.joined()
                blocks.append("<ol>\(items)</ol>")
                olBuffer.removeAll()
            }
        }

        for rawLine in allLines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                flushBuffers()
            } else if trimmed == "---" || trimmed == "***" {
                flushBuffers()
                blocks.append("<hr>")
            } else if trimmed.hasPrefix("### ") {
                flushBuffers()
                blocks.append("<h3>\(renderInlineMarkdown(String(trimmed.dropFirst(4))))</h3>")
            } else if trimmed.hasPrefix("## ") {
                flushBuffers()
                blocks.append("<h2>\(renderInlineMarkdown(String(trimmed.dropFirst(3))))</h2>")
            } else if trimmed.hasPrefix("# ") {
                flushBuffers()
                blocks.append("<h1>\(renderInlineMarkdown(String(trimmed.dropFirst(2))))</h1>")
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("• ") {
                if !paragraphBuffer.isEmpty || !olBuffer.isEmpty { flushBuffers() }
                ulBuffer.append(String(trimmed.dropFirst(2)))
            } else if let olBody = numberedListBody(trimmed) {
                if !paragraphBuffer.isEmpty || !ulBuffer.isEmpty { flushBuffers() }
                olBuffer.append(olBody)
            } else {
                if !ulBuffer.isEmpty || !olBuffer.isEmpty { flushBuffers() }
                paragraphBuffer.append(trimmed)
            }
        }
        flushBuffers()
        let bodyHTML = blocks.joined(separator: "\n")

        let html = """
        <!DOCTYPE html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(escapeHTML(displayTitle))</title>
        <style>
        :root { color-scheme: light dark; }
        body {
            font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "Helvetica Neue", sans-serif;
            line-height: 1.65;
            max-width: 740px;
            margin: 48px auto;
            padding: 0 24px;
            color: #1d1d1f;
            background: #fbfbfd;
        }
        @media (prefers-color-scheme: dark) {
            body { color: #f5f5f7; background: #111114; }
            .card { background: #1c1c20; border-color: rgba(255,255,255,0.10); }
            code { background: rgba(255,255,255,0.10); }
            hr { border-color: rgba(255,255,255,0.12); }
        }
        .card {
            background: #ffffff;
            border: 1px solid rgba(0,0,0,0.08);
            border-radius: 20px;
            padding: 36px;
            box-shadow: 0 12px 32px rgba(0,0,0,0.06);
        }
        h1 { font-size: 1.75rem; margin-top: 0; letter-spacing: -0.02em; }
        h2 { font-size: 1.3rem; margin-top: 1.6rem; }
        h3 { font-size: 1.1rem; margin-top: 1.2rem; }
        ul, ol { padding-left: 1.45rem; }
        li { margin-bottom: 0.45rem; }
        code {
            font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
            font-size: 0.9em;
            padding: 0.12em 0.36em;
            border-radius: 6px;
            background: rgba(0,0,0,0.06);
        }
        hr { border: 0; border-top: 1px solid rgba(0,0,0,0.10); margin: 1.4rem 0; }
        </style>
        </head>
        <body>
        <main class="card">
        <h1>\(escapeHTML(displayTitle))</h1>
        \(bodyHTML)
        </main>
        </body>
        </html>
        """

        try html.write(to: destURL, atomically: true, encoding: .utf8)
        return makeOutputFile(url: destURL, filename: "\(stem).html")
    }

    // MARK: - 62. Typography Intro / Announcement MP4 Video (+ Optional Attached Audio)

    static func createIntroTitleVideo(
        title: String,
        subtitle: String?,
        aspectRatio: String = "16:9",
        theme: String = "sunset",
        durationSeconds: Double = 5.0,
        audioFile: IntentFile? = nil
    ) async throws -> StudioOutputFile {
        // 1. Render crisp high-res typography card PNG first
        let posterFile = try createGradientPosterImage(
            title: title,
            subtitle: subtitle,
            aspectRatio: aspectRatio,
            theme: theme
        )
        defer { try? OutputPathUtilities.removeFileIfExists(at: posterFile.url) }

        let ciContext = CIContext()
        guard let posterCG = loadOrientedCGImage(from: posterFile.url, context: ciContext) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let videoSize = CGSize(width: CGFloat(posterCG.width), height: CGFloat(posterCG.height))
        guard let pixelBuffer = makeLetterboxedPixelBuffer(from: posterCG, canvasSize: videoSize) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let outputDir = try studioOutputDirectory()
        let rawURL = outputDir.appending(
            path: "IntroTitle_raw_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )
        let clampedDur = max(1.5, min(durationSeconds, 20.0))

        let writer = try AVAssetWriter(outputURL: rawURL, fileType: .mp4)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(videoSize.width),
            AVVideoHeightKey: Int(videoSize.height)
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
                kCVPixelBufferWidthKey as String: Int(videoSize.width),
                kCVPixelBufferHeightKey as String: Int(videoSize.height)
            ]
        )
        guard writer.canAdd(input) else { throw StudioAdvancedEngineError.exportFailed }
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        let endPTS = CMTime(seconds: clampedDur, preferredTimescale: 600)
        for pts in [CMTime.zero, endPTS] {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(8))
            }
            adaptor.append(pixelBuffer, withPresentationTime: pts)
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw StudioAdvancedEngineError.exportFailed
        }

        // 2. If audio was attached, mux it; then apply smooth 0.6s fade-in/fade-out
        var intermediateURL = rawURL
        if let audioFile {
            let audioSrc = try materialize(audioFile, fallbackExtension: "m4a")
            let muxedURL = outputDir.appending(
                path: "IntroTitle_mux_\(UUID().uuidString.prefix(6)).mp4",
                directoryHint: .notDirectory
            )
            defer {
                try? OutputPathUtilities.removeFileIfExists(at: rawURL)
                if audioSrc.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: audioSrc.url) }
            }
            try await SecurityScopedResourceAccess.withAccess(to: audioSrc.url) {
                let vAsset = AVURLAsset(url: rawURL)
                let aAsset = AVURLAsset(url: audioSrc.url)
                let vDur = try await vAsset.load(.duration)
                let aDur = try await aAsset.load(.duration)
                guard let vTrack = try await vAsset.loadTracks(withMediaType: .video).first,
                      let aTrack = try await aAsset.loadTracks(withMediaType: .audio).first else {
                    throw StudioAdvancedEngineError.exportFailed
                }
                let comp = AVMutableComposition()
                guard let cv = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
                      let ca = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                    throw StudioAdvancedEngineError.exportFailed
                }
                try cv.insertTimeRange(CMTimeRange(start: .zero, duration: vDur), of: vTrack, at: .zero)
                try ca.insertTimeRange(CMTimeRange(start: .zero, duration: CMTimeMinimum(vDur, aDur)), of: aTrack, at: .zero)
                guard let exporter = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else {
                    throw StudioAdvancedEngineError.exportFailed
                }
                exporter.shouldOptimizeForNetworkUse = true
                try await exporter.export(to: muxedURL, as: .mp4)
            }
            intermediateURL = muxedURL
        }

        let fadeInput = IntentFile(fileURL: intermediateURL, filename: "IntroTitle.mp4", type: .mpeg4Movie)
        let faded = try await addVideoFadeInOut(fadeInput, fadeInSeconds: 0.6, fadeOutSeconds: 0.8)
        try? OutputPathUtilities.removeFileIfExists(at: intermediateURL)
        return makeOutputFile(url: faded.url, filename: "IntroTitle.mp4")
    }

    // MARK: - 63. Merge Multiple Text / Markdown / SRT / CSV Files into One Document

    static func mergeTextDocuments(_ files: [IntentFile]) throws -> (output: StudioOutputFile, combinedText: String) {
        var sections: [String] = []
        for file in files {
            let content = try readTextFile(file).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !content.isEmpty else { continue }
            sections.append("# \(file.filename)\n\n\(content)")
        }
        guard !sections.isEmpty else {
            throw StudioAdvancedEngineError.exportFailed
        }
        let combined = sections.joined(separator: "\n\n---\n\n")
        let saved = try saveTextDocument(title: "MergedDocument", content: combined, fileExtension: "md")
        return (saved, combined)
    }

    // MARK: - 64. Instagram Carousel / Grid Image Slicer (Columns × Rows PNG Tiles)

    static func createImageGridSplit(
        _ file: IntentFile,
        columns: Int = 3,
        rows: Int = 1
    ) async throws -> [StudioOutputFile] {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "png")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "tile")
        let clampedCols = max(1, min(columns, 4))
        let clampedRows = max(1, min(rows, 4))
        let finalCols = (clampedCols * clampedRows < 2) ? 3 : clampedCols
        let finalRows = clampedRows
        let ciContext = CIContext()

        return try SecurityScopedResourceAccess.withAccess(to: src.url) {
            guard let cgImage = loadOrientedCGImage(from: src.url, context: ciContext) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }

            let totalW = cgImage.width
            let totalH = cgImage.height
            guard totalW >= finalCols, totalH >= finalRows else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }

            let tileW = totalW / finalCols
            let tileH = totalH / finalRows
            var outputs: [StudioOutputFile] = []
            var tileIndex = 1

            for row in 0..<finalRows {
                for col in 0..<finalCols {
                    try Task.checkCancellation()
                    let x = col * tileW
                    let y = row * tileH
                    let w = (col == finalCols - 1) ? (totalW - x) : tileW
                    let h = (row == finalRows - 1) ? (totalH - y) : tileH
                    let cropRect = CGRect(x: x, y: y, width: w, height: h)
                    guard let tileCG = cgImage.cropping(to: cropRect) else { continue }
                    let destURL = outputDir.appending(
                        path: "\(stem)_tile\(tileIndex)_\(UUID().uuidString.prefix(5)).png",
                        directoryHint: .notDirectory
                    )
                    if writeCGImage(tileCG, to: destURL, utType: .png) {
                        outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_\(tileIndex).png"))
                        tileIndex += 1
                    }
                }
            }

            if outputs.isEmpty { throw StudioAdvancedEngineError.imageProcessingFailed }
            return outputs
        }
    }

    // MARK: - 65. Deterministic SRT / VTT Subtitle Timestamp Stripper

    static func stripSubtitleTimestamps(_ file: IntentFile) throws -> (output: StudioOutputFile, cleanText: String) {
        let raw = try readTextFile(file)
        let stem = safeStem(from: file.filename, fallback: "transcript")
        let lines = raw.components(separatedBy: .newlines)
        var kept: [String] = []

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            if trimmed.uppercased().hasPrefix("WEBVTT") { continue }
            if trimmed.hasPrefix("NOTE") { continue }
            if trimmed.contains("-->") { continue }
            if trimmed.allSatisfy(\.isNumber) { continue }
            kept.append(trimmed)
        }

        let cleanText = kept.joined(separator: "\n")
        guard !cleanText.isEmpty else {
            throw StudioAdvancedEngineError.exportFailed
        }
        let saved = try saveTextDocument(title: "\(stem)_script", content: cleanText, fileExtension: "txt")
        return (saved, cleanText)
    }

    // MARK: - 66. Vision Document Scanner & Perspective Deskew (DetectDocumentSegmentationRequest + CIPerspectiveCorrection)

    static func scanAndDeskewDocuments(
        _ files: [IntentFile],
        enhanceContrast: Bool = true
    ) async throws -> (outputs: [StudioOutputFile], detectedCount: Int) {
        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext()
        var outputs: [StudioOutputFile] = []
        var detectedCount = 0

        for file in files {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "jpg")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let stem = safeStem(from: file.filename, fallback: "scan")
            let destURL = outputDir.appending(
                path: "\(stem)_scanned_\(UUID().uuidString.prefix(6)).jpg",
                directoryHint: .notDirectory
            )

            let loadedCG: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                loadOrientedCGImage(from: src.url, context: ciContext)
            }
            guard let cgImage = loadedCG else { continue }

            let imgW = CGFloat(cgImage.width)
            let imgH = CGFloat(cgImage.height)
            var workingCI = CIImage(cgImage: cgImage)

            let request = DetectDocumentSegmentationRequest()
            if let doc = try? await request.perform(on: cgImage),
               let perspective = CIFilter(name: "CIPerspectiveCorrection") {
                detectedCount += 1
                perspective.setValue(workingCI, forKey: kCIInputImageKey)
                perspective.setValue(CIVector(x: doc.topLeft.x * imgW, y: doc.topLeft.y * imgH), forKey: "inputTopLeft")
                perspective.setValue(CIVector(x: doc.topRight.x * imgW, y: doc.topRight.y * imgH), forKey: "inputTopRight")
                perspective.setValue(CIVector(x: doc.bottomLeft.x * imgW, y: doc.bottomLeft.y * imgH), forKey: "inputBottomLeft")
                perspective.setValue(CIVector(x: doc.bottomRight.x * imgW, y: doc.bottomRight.y * imgH), forKey: "inputBottomRight")
                if let corrected = perspective.outputImage {
                    workingCI = corrected
                }
            }

            if enhanceContrast {
                if let controls = CIFilter(name: "CIColorControls") {
                    controls.setValue(workingCI, forKey: kCIInputImageKey)
                    controls.setValue(1.18, forKey: kCIInputContrastKey)
                    controls.setValue(0.03, forKey: kCIInputBrightnessKey)
                    controls.setValue(0.85, forKey: kCIInputSaturationKey)
                    if let out = controls.outputImage { workingCI = out }
                }
                if let sharpen = CIFilter(name: "CIUnsharpMask") {
                    sharpen.setValue(workingCI, forKey: kCIInputImageKey)
                    sharpen.setValue(1.8, forKey: kCIInputRadiusKey)
                    sharpen.setValue(0.45, forKey: kCIInputIntensityKey)
                    if let out = sharpen.outputImage { workingCI = out }
                }
            }

            if let finalCG = ciContext.createCGImage(workingCI, from: workingCI.extent),
               writeCGImage(finalCG, to: destURL, utType: .jpeg) {
                outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_scanned.jpg"))
            }
        }

        if outputs.isEmpty { throw StudioAdvancedEngineError.imageProcessingFailed }
        return (outputs, detectedCount)
    }

    // MARK: - 67. Horizontal Panorama / Strip Image Stitcher

    static func stitchImagesHorizontally(
        _ files: [IntentFile],
        format: ThumbnailImageFormatChoice = .png
    ) async throws -> StudioOutputFile {
        guard files.count >= 2 else {
            throw StudioAdvancedEngineError.needsAtLeastTwoImages
        }

        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext()
        var images: [CGImage] = []

        for file in files.prefix(15) {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let loaded: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                loadOrientedCGImage(from: src.url, context: ciContext)
            }
            if let loaded { images.append(loaded) }
        }

        guard images.count >= 2 else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let targetH = min(CGFloat(images.map(\.height).max() ?? 1080), 1600.0)
        let scaledWidths = images.map { img -> CGFloat in
            (CGFloat(img.width) * targetH / max(CGFloat(img.height), 1)).rounded()
        }
        let totalW = scaledWidths.reduce(0, +)
        let canvasW = max(1, Int(totalW.rounded()))
        let canvasH = max(1, Int(targetH.rounded()))

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: canvasW,
                  height: canvasH,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: canvasW, height: canvasH))
        ctx.interpolationQuality = .high

        var currentX: CGFloat = 0
        for (img, drawW) in zip(images, scaledWidths) {
            ctx.draw(img, in: CGRect(x: currentX, y: 0, width: drawW, height: CGFloat(canvasH)))
            currentX += drawW
        }

        guard let finalCG = ctx.makeImage() else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        let destURL = outputDir.appending(
            path: "HorizontalStrip_\(UUID().uuidString.prefix(6)).\(format.fileExtension)",
            directoryHint: .notDirectory
        )
        guard writeCGImage(finalCG, to: destURL, utType: format.utType) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        return makeOutputFile(url: destURL, filename: "HorizontalStrip.\(format.fileExtension)")
    }

    // MARK: - 68. High-Resolution Barcode Generator PNG (Code 128 / PDF417 / Aztec via CoreImage)

    static func generateBarcodePNG(
        content: String,
        symbology: String = "code128"
    ) throws -> StudioOutputFile {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let lower = symbology.lowercased()
        let filterName: String
        let encoding: String.Encoding
        let filenamePrefix: String

        switch lower {
        case "pdf417":
            filterName = "CIPDF417BarcodeGenerator"
            encoding = .isoLatin1
            filenamePrefix = "PDF417"
        case "aztec":
            filterName = "CIAztecCodeGenerator"
            encoding = .isoLatin1
            filenamePrefix = "Aztec"
        default:
            filterName = "CICode128BarcodeGenerator"
            encoding = .ascii
            filenamePrefix = "Barcode"
        }

        guard let data = trimmed.data(using: encoding) ?? trimmed.data(using: .utf8),
              let filter = CIFilter(name: filterName) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        filter.setValue(data, forKey: "inputMessage")
        guard let barcodeCI = filter.outputImage else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let targetW: CGFloat = (lower == "aztec") ? 1024 : 1400
        let pad: CGFloat = 72
        let usableW = targetW - pad * 2
        let scale = usableW / max(barcodeCI.extent.width, 1)
        let scaledCI = barcodeCI.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let canvasW = Int(targetW.rounded())
        let canvasH = Int((scaledCI.extent.height + pad * 2).rounded())

        let ciContext = CIContext()
        guard let barcodeCG = ciContext.createCGImage(scaledCI, from: scaledCI.extent),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: canvasW,
                  height: canvasH,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: canvasW, height: canvasH))
        ctx.interpolationQuality = .none
        ctx.draw(barcodeCG, in: CGRect(x: pad, y: pad, width: scaledCI.extent.width, height: scaledCI.extent.height))

        guard let finalCG = ctx.makeImage() else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        let outputDir = try studioOutputDirectory()
        let destURL = outputDir.appending(
            path: "\(filenamePrefix)_\(UUID().uuidString.prefix(6)).png",
            directoryHint: .notDirectory
        )
        guard writeCGImage(finalCG, to: destURL, utType: .png) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        return makeOutputFile(url: destURL, filename: "\(filenamePrefix).png")
    }

    // MARK: - 69. GPU-Accelerated Video Aspect-Fill Center Crop (Zero Borders: 9:16 / 1:1 / 4:5 / 16:9)

    static func cropVideoToAspectRatio(
        _ file: IntentFile,
        aspectRatio: String
    ) async throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let targetSize: CGSize = switch aspectRatio {
        case "9:16": CGSize(width: 1080, height: 1920)
        case "1:1": CGSize(width: 1080, height: 1080)
        case "4:5": CGSize(width: 1080, height: 1350)
        default: CGSize(width: 1920, height: 1080)
        }

        let safeTag = aspectRatio.replacingOccurrences(of: ":", with: "x")
        let destURL = outputDir.appending(
            path: "\(stem)_crop_\(safeTag)_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            guard !tracks.isEmpty else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }

            let videoComp = try await makeFilteredVideoComposition(for: asset, renderSize: targetSize) { request in
                let source = request.sourceImage
                let srcW = max(source.extent.width, 1)
                let srcH = max(source.extent.height, 1)
                let targetRect = CGRect(origin: .zero, size: targetSize)

                let fillScale = max(targetSize.width / srcW, targetSize.height / srcH)
                let scaledW = srcW * fillScale
                let scaledH = srcH * fillScale
                let offsetX = (targetSize.width - scaledW) / 2
                let offsetY = (targetSize.height - scaledH) / 2

                return source
                    .transformed(by: CGAffineTransform(translationX: -source.extent.minX, y: -source.extent.minY))
                    .transformed(by: CGAffineTransform(scaleX: fillScale, y: fillScale))
                    .transformed(by: CGAffineTransform(translationX: offsetX, y: offsetY))
                    .cropped(to: targetRect)
            }

            guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            exporter.videoComposition = videoComp
            exporter.shouldOptimizeForNetworkUse = true
            try await exporter.export(to: destURL, as: .mp4)
        }

        return makeOutputFile(url: destURL, filename: "\(stem)_crop_\(safeTag).mp4")
    }

    // MARK: - 70. True Peak Audio Loudness Normalization (AVAssetReader + AVAudioFile -> M4A)

    static func normalizeAudioLoudness(_ file: IntentFile) async throws -> (output: StudioOutputFile, appliedGainDB: Double) {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "audio")
        let tempCAF = outputDir.appending(
            path: "\(stem)_norm_raw_\(UUID().uuidString.prefix(6)).caf",
            directoryHint: .notDirectory
        )
        let destM4A = outputDir.appending(
            path: "\(stem)_normalized_\(UUID().uuidString.prefix(6)).m4a",
            directoryHint: .notDirectory
        )
        defer { try? OutputPathUtilities.removeFileIfExists(at: tempCAF) }

        let gainDB: Double = try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            guard let audioTrack = try await asset.loadTracks(withMediaType: .audio).first else {
                throw StudioAdvancedEngineError.noAudioTrackFound
            }

            let pcmSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]

            // Pass 1: Measure peak amplitude across the entire track
            let scanReader = try AVAssetReader(asset: asset)
            let scanOut = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: pcmSettings)
            guard scanReader.canAdd(scanOut) else { throw StudioAdvancedEngineError.exportFailed }
            scanReader.add(scanOut)
            scanReader.startReading()

            var maxPeak: Float = 0.0001
            var sampleRate: Double = 44_100
            var channelCount: AVAudioChannelCount = 2

            while let sampleBuffer = scanOut.copyNextSampleBuffer() {
                try Task.checkCancellation()
                if let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
                   let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(formatDesc)?.pointee {
                    if asbd.mSampleRate > 0 { sampleRate = asbd.mSampleRate }
                    if asbd.mChannelsPerFrame > 0 { channelCount = asbd.mChannelsPerFrame }
                }
                if let block = CMSampleBufferGetDataBuffer(sampleBuffer) {
                    let len = CMBlockBufferGetDataLength(block)
                    var data = Data(count: len)
                    data.withUnsafeMutableBytes { raw in
                        if let base = raw.baseAddress {
                            _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: len, destination: base)
                        }
                    }
                    data.withUnsafeBytes { ptr in
                        let floats = ptr.bindMemory(to: Float.self)
                        for sample in floats {
                            let mag = abs(sample)
                            if mag > maxPeak { maxPeak = mag }
                        }
                    }
                }
            }

            // Target -0.7 dBFS (0.92), clamped to safe 0.25x..4.0x gain range (-12 dB .. +12 dB)
            let gain = max(0.25, min(0.92 / max(maxPeak, 0.001), 4.0))

            // Pass 2: Write gain-normalized PCM into temporary CAF
            guard let audioFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: sampleRate,
                channels: max(1, channelCount),
                interleaved: true
            ) else {
                throw StudioAdvancedEngineError.exportFailed
            }

            let outFile = try AVAudioFile(
                forWriting: tempCAF,
                settings: audioFormat.settings,
                commonFormat: .pcmFormatFloat32,
                interleaved: true
            )

            let writeReader = try AVAssetReader(asset: asset)
            let writeOut = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: pcmSettings)
            guard writeReader.canAdd(writeOut) else { throw StudioAdvancedEngineError.exportFailed }
            writeReader.add(writeOut)
            writeReader.startReading()

            let channels = Int(max(1, channelCount))
            while let sampleBuffer = writeOut.copyNextSampleBuffer() {
                try Task.checkCancellation()
                guard let block = CMSampleBufferGetDataBuffer(sampleBuffer) else { continue }
                let len = CMBlockBufferGetDataLength(block)
                let floatCount = len / MemoryLayout<Float>.size
                let frameCount = AVAudioFrameCount(floatCount / channels)
                guard frameCount > 0,
                      let pcmBuffer = AVAudioPCMBuffer(pcmFormat: audioFormat, frameCapacity: frameCount) else {
                    continue
                }
                pcmBuffer.frameLength = frameCount
                if let dstPtr = pcmBuffer.mutableAudioBufferList.pointee.mBuffers.mData {
                    _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: len, destination: dstPtr)
                    let typed = dstPtr.bindMemory(to: Float.self, capacity: floatCount)
                    for i in 0..<floatCount {
                        let amplified = typed[i] * gain
                        typed[i] = max(-0.98, min(0.98, amplified))
                    }
                }
                try outFile.write(from: pcmBuffer)
            }

            return 20.0 * log10(Double(gain))
        }

        let normAsset = AVURLAsset(url: tempCAF)
        guard let exporter = AVAssetExportSession(asset: normAsset, presetName: AVAssetExportPresetAppleM4A) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        try await exporter.export(to: destM4A, as: .m4a)
        return (makeOutputFile(url: destM4A, filename: "\(stem)_normalized.m4a"), gainDB)
    }

    // MARK: - 71. Vision Privacy Sensitive Text Redaction (Auto PII + Custom Keywords)

    static func redactSensitiveTextInImages(
        _ files: [IntentFile],
        keywords: [String] = []
    ) async throws -> (outputs: [StudioOutputFile], redactedCount: Int) {
        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext()
        var outputs: [StudioOutputFile] = []
        var totalRedactions = 0

        let cleanedKeywords = keywords
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        // Default PII regexes when no custom keywords are provided: email, phone, card/account/RRN/SSN
        let piiPatterns = [
            #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#,
            #"\b(?:\+?\d{1,3}[-.\s]?)?(?:01[016789]|02|0[3-6][1-5]|\(?\d{3}\)?)[-.\s]?\d{3,4}[-.\s]?\d{4}\b"#,
            #"\b\d{6}[-\s]?\d{7}\b"#,
            #"\b(?:\d{4}[-\s]?){3}\d{4}\b"#,
            #"\b\d{3}-\d{2}-\d{4}\b"#
        ]
        let compiledRegexes = piiPatterns.compactMap { try? NSRegularExpression(pattern: $0) }

        for file in files {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let stem = safeStem(from: file.filename, fallback: "redacted")
            let ext = src.url.pathExtension.lowercased() == "png" ? "png" : "jpg"
            let utType: UTType = ext == "png" ? .png : .jpeg
            let destURL = outputDir.appending(
                path: "\(stem)_redacted_\(UUID().uuidString.prefix(6)).\(ext)",
                directoryHint: .notDirectory
            )

            let loadedCG: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                loadOrientedCGImage(from: src.url, context: ciContext)
            }
            guard let cgImage = loadedCG else { continue }

            var request = RecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.automaticallyDetectsLanguage = true
            let observations = (try? await request.perform(on: cgImage)) ?? []

            let imgW = CGFloat(cgImage.width)
            let imgH = CGFloat(cgImage.height)
            let imgSize = CGSize(width: imgW, height: imgH)
            var redactionRects: [CGRect] = []

            for obs in observations {
                guard let candidate = obs.topCandidates(1).first else { continue }
                let text = candidate.string

                var matchedRanges: [Range<String.Index>] = []
                if !cleanedKeywords.isEmpty {
                    for kw in cleanedKeywords {
                        var searchStart = text.startIndex
                        while let found = text.range(of: kw, options: [.caseInsensitive, .diacriticInsensitive], range: searchStart..<text.endIndex) {
                            matchedRanges.append(found)
                            searchStart = found.upperBound
                        }
                    }
                } else {
                    let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
                    for regex in compiledRegexes {
                        for match in regex.matches(in: text, range: nsRange) {
                            if let swiftRange = Range(match.range, in: text) {
                                matchedRanges.append(swiftRange)
                            }
                        }
                    }
                }

                for range in matchedRanges {
                    if let boxObs = candidate.boundingBox(for: range) {
                        let rect = boxObs.boundingBox.toImageCoordinates(imgSize, origin: .lowerLeft)
                        let padded = rect.insetBy(dx: -max(4, rect.height * 0.16), dy: -max(3, rect.height * 0.14))
                        redactionRects.append(padded)
                    }
                }
            }

            totalRedactions += redactionRects.count

            guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                  let ctx = CGContext(
                      data: nil,
                      width: cgImage.width,
                      height: cgImage.height,
                      bitsPerComponent: 8,
                      bytesPerRow: 0,
                      space: colorSpace,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else {
                continue
            }

            ctx.draw(cgImage, in: CGRect(origin: .zero, size: imgSize))
            ctx.setFillColor(CGColor(red: 0.05, green: 0.05, blue: 0.06, alpha: 1))
            for rect in redactionRects {
                let radius = min(8, min(rect.width, rect.height) * 0.25)
                ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
                ctx.fillPath()
            }

            if let finalCG = ctx.makeImage(), writeCGImage(finalCG, to: destURL, utType: utType) {
                outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_redacted.\(ext)"))
            }
        }

        if outputs.isEmpty { throw StudioAdvancedEngineError.imageProcessingFailed }
        return (outputs, totalRedactions)
    }

    // MARK: - 72. GPU Horizontal Flip / Mirror Video (Fixes Mirrored Selfie / Front-Camera Videos)

    static func flipVideoHorizontally(_ file: IntentFile) async throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let destURL = outputDir.appending(
            path: "\(stem)_flipped_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            guard !tracks.isEmpty else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }

            let videoComp = try await makeFilteredVideoComposition(for: asset) { request in
                let source = request.sourceImage
                return source
                    .oriented(.upMirrored)
                    .transformed(by: CGAffineTransform(
                        translationX: source.extent.minX - source.oriented(.upMirrored).extent.minX,
                        y: source.extent.minY - source.oriented(.upMirrored).extent.minY
                    ))
                    .cropped(to: source.extent)
            }

            guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            exporter.videoComposition = videoComp
            exporter.shouldOptimizeForNetworkUse = true
            try await exporter.export(to: destURL, as: .mp4)
        }

        return makeOutputFile(url: destURL, filename: "\(stem)_flipped.mp4")
    }

    // MARK: - 73. Smart Audio Leading & Trailing Silence Trimmer (AVAssetReader PCM)

    static func trimAudioSilence(
        _ file: IntentFile,
        threshold: Float = 0.015
    ) async throws -> (output: StudioOutputFile, trimmedStart: Double, trimmedEnd: Double) {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "audio")
        let destURL = outputDir.appending(
            path: "\(stem)_clean_\(UUID().uuidString.prefix(6)).m4a",
            directoryHint: .notDirectory
        )

        let (startSec, endSec): (Double, Double) = try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            let duration = try await asset.load(.duration)
            let totalSec = CMTimeGetSeconds(duration)
            guard totalSec.isFinite, totalSec > 0.2,
                  let audioTrack = try await asset.loadTracks(withMediaType: .audio).first else {
                throw StudioAdvancedEngineError.noAudioTrackFound
            }

            let pcmSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]

            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: pcmSettings)
            guard reader.canAdd(output) else { throw StudioAdvancedEngineError.exportFailed }
            reader.add(output)
            reader.startReading()

            var firstActiveSec: Double?
            var lastActiveSec: Double?
            let activeThreshold = Int16(max(100, min(threshold * Float(Int16.max), Float(Int16.max) * 0.5)))

            while let sampleBuffer = output.copyNextSampleBuffer() {
                try Task.checkCancellation()
                let pts = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
                let bufDur = CMTimeGetSeconds(CMSampleBufferGetDuration(sampleBuffer))
                guard pts.isFinite else { continue }

                if let block = CMSampleBufferGetDataBuffer(sampleBuffer) {
                    let len = CMBlockBufferGetDataLength(block)
                    var data = Data(count: len)
                    data.withUnsafeMutableBytes { raw in
                        if let base = raw.baseAddress {
                            _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: len, destination: base)
                        }
                    }
                    var hasSignal = false
                    data.withUnsafeBytes { ptr in
                        let samples = ptr.bindMemory(to: Int16.self)
                        let step = max(1, samples.count / 64)
                        for i in stride(from: 0, to: samples.count, by: step) {
                            let val = samples[i] == Int16.min ? Int16.max : abs(samples[i])
                            if val >= activeThreshold {
                                hasSignal = true
                                break
                            }
                        }
                    }
                    if hasSignal {
                        if firstActiveSec == nil { firstActiveSec = pts }
                        lastActiveSec = pts + (bufDur.isFinite ? max(0, bufDur) : 0.05)
                    }
                }
            }

            let margin = 0.15
            let s = max(0, (firstActiveSec ?? 0) - margin)
            let e = min(totalSec, (lastActiveSec ?? totalSec) + margin)
            let finalStart = (e - s >= 0.25) ? s : 0
            let finalEnd = (e - s >= 0.25) ? e : totalSec

            guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            exporter.timeRange = CMTimeRange(
                start: CMTime(seconds: finalStart, preferredTimescale: 600),
                end: CMTime(seconds: finalEnd, preferredTimescale: 600)
            )
            try await exporter.export(to: destURL, as: .m4a)
            return (finalStart, finalEnd)
        }

        return (makeOutputFile(url: destURL, filename: "\(stem)_trimmed.m4a"), startSec, endSec)
    }

    // MARK: - 74. Fine-Grained Image Color Grading (Brightness / Contrast / Saturation via CIColorControls)

    static func adjustImageColor(
        _ files: [IntentFile],
        brightness: Double = 0.0,
        contrast: Double = 1.0,
        saturation: Double = 1.0
    ) async throws -> [StudioOutputFile] {
        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext()
        let b = max(-0.5, min(brightness, 0.5))
        let c = max(0.4, min(contrast, 2.0))
        let s = max(0.0, min(saturation, 2.0))
        var outputs: [StudioOutputFile] = []

        for file in files {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "jpg")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let stem = safeStem(from: file.filename, fallback: "graded")
            let ext = src.url.pathExtension.lowercased() == "png" ? "png" : "jpg"
            let utType: UTType = ext == "png" ? .png : .jpeg
            let destURL = outputDir.appending(
                path: "\(stem)_graded_\(UUID().uuidString.prefix(6)).\(ext)",
                directoryHint: .notDirectory
            )

            let ok: Bool = SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let baseCI = CIImage(contentsOf: src.url, options: [.applyOrientationProperty: true]),
                      let filter = CIFilter(name: "CIColorControls") else {
                    return false
                }
                filter.setValue(baseCI, forKey: kCIInputImageKey)
                filter.setValue(b, forKey: kCIInputBrightnessKey)
                filter.setValue(c, forKey: kCIInputContrastKey)
                filter.setValue(s, forKey: kCIInputSaturationKey)
                guard let outCI = filter.outputImage,
                      let cg = ciContext.createCGImage(outCI, from: baseCI.extent) else {
                    return false
                }
                return writeCGImage(cg, to: destURL, utType: utType)
            }

            if ok {
                outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_graded.\(ext)"))
            }
        }

        if outputs.isEmpty { throw StudioAdvancedEngineError.imageProcessingFailed }
        return outputs
    }

    // MARK: - 75. Boomerang Forward-and-Reverse Loop Video (MP4 via AVAssetImageGenerator + AVAssetWriter)

    static func createBoomerangVideo(_ file: IntentFile) async throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "boomerang")
        let destURL = outputDir.appending(
            path: "\(stem)_boomerang_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        let frames: [CGImage] = try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            let duration = try await asset.load(.duration)
            let totalSec = CMTimeGetSeconds(duration)
            guard totalSec.isFinite, totalSec > 0.2 else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }

            let sampleDur = min(totalSec, 3.0)
            let fps: Double = 20.0
            let sampleCount = max(6, min(Int((sampleDur * fps).rounded()), 60))

            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.requestedTimeToleranceBefore = CMTime(seconds: 0.03, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 0.03, preferredTimescale: 600)
            generator.maximumSize = CGSize(width: 1080, height: 1080)

            var captured: [CGImage] = []
            for idx in 0..<sampleCount {
                try Task.checkCancellation()
                let t = sampleDur * (Double(idx) / Double(max(1, sampleCount - 1)))
                let time = CMTime(seconds: t, preferredTimescale: 600)
                if let img = try? await generator.image(at: time) {
                    captured.append(img.image)
                }
            }
            return captured
        }

        guard frames.count >= 3 else {
            throw StudioAdvancedEngineError.noVideoTrackFound
        }

        // Build 2 smooth forward+reverse cycles for a classic Boomerang feel
        let reverseMiddle = frames.count > 2 ? Array(frames.dropFirst().dropLast().reversed()) : []
        let singleCycle = frames + reverseMiddle
        let sequence = singleCycle + singleCycle

        let firstW = max(2, (frames[0].width / 2) * 2)
        let firstH = max(2, (frames[0].height / 2) * 2)
        let videoSize = CGSize(width: firstW, height: firstH)
        let fps: Int32 = 24

        let writer = try AVAssetWriter(outputURL: destURL, fileType: .mp4)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: firstW,
            AVVideoHeightKey: firstH
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
                kCVPixelBufferWidthKey as String: firstW,
                kCVPixelBufferHeightKey as String: firstH
            ]
        )
        guard writer.canAdd(input) else { throw StudioAdvancedEngineError.exportFailed }
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        for (idx, cgFrame) in sequence.enumerated() {
            try Task.checkCancellation()
            guard let pb = makeLetterboxedPixelBuffer(from: cgFrame, canvasSize: videoSize) else { continue }
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(6))
            }
            let pts = CMTime(value: Int64(idx), timescale: fps)
            adaptor.append(pb, withPresentationTime: pts)
        }

        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw StudioAdvancedEngineError.exportFailed
        }
        return makeOutputFile(url: destURL, filename: "\(stem)_boomerang.mp4")
    }

    // MARK: - 76. Die-Cut White-Bordered Sticker PNG Generator (Vision Cutout + CoreImage Morphology)

    static func createDieCutStickers(
        _ files: [IntentFile],
        borderWidth: Int = 18
    ) async throws -> [StudioOutputFile] {
        let outputDir = try studioOutputDirectory()
        let cutoutIntent = RemoveImageBackgroundIntent()
        cutoutIntent.inputFiles = files
        cutoutIntent.cropToSubject = true
        let cutoutResult = try await cutoutIntent.perform()
        let cutouts = cutoutResult.value ?? []
        guard !cutouts.isEmpty else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let ciContext = CIContext()
        var outputs: [StudioOutputFile] = []

        for file in cutouts {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let stem = safeStem(from: file.filename, fallback: "sticker")
                .replacingOccurrences(of: "_nobg", with: "")
            let destURL = outputDir.appending(
                path: "\(stem)_sticker_\(UUID().uuidString.prefix(6)).png",
                directoryHint: .notDirectory
            )

            let ok: Bool = SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let fgCG = loadOrientedCGImage(from: src.url, context: ciContext) else { return false }
                let imgW = CGFloat(fgCG.width)
                let imgH = CGFloat(fgCG.height)
                let outlineRadius = max(8.0, min(CGFloat(borderWidth), min(imgW, imgH) * 0.08))
                let pad = (outlineRadius * 2.2).rounded()

                // Pad the cutout with transparent margin so the dilated white outline isn't clipped
                let fgCI = CIImage(cgImage: fgCG)
                let expandedRect = fgCI.extent.insetBy(dx: -pad, dy: -pad)
                let clearBG = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0)).cropped(to: expandedRect)
                let paddedFG = fgCI.composited(over: clearBG).cropped(to: expandedRect)

                // Dilate alpha via CIMorphologyMaximum, then turn non-transparent pixels solid white
                let dilated: CIImage
                if let morph = CIFilter(name: "CIMorphologyMaximum") {
                    morph.setValue(paddedFG, forKey: kCIInputImageKey)
                    morph.setValue(outlineRadius, forKey: kCIInputRadiusKey)
                    dilated = (morph.outputImage ?? paddedFG).cropped(to: expandedRect)
                } else {
                    dilated = paddedFG
                }

                let whiteBorder: CIImage
                if let matrix = CIFilter(name: "CIColorMatrix") {
                    matrix.setValue(dilated, forKey: kCIInputImageKey)
                    matrix.setValue(CIVector(x: 0, y: 0, z: 0, w: 0), forKey: "inputRVector")
                    matrix.setValue(CIVector(x: 0, y: 0, z: 0, w: 0), forKey: "inputGVector")
                    matrix.setValue(CIVector(x: 0, y: 0, z: 0, w: 0), forKey: "inputBVector")
                    matrix.setValue(CIVector(x: 0, y: 0, z: 0, w: 1), forKey: "inputAVector")
                    matrix.setValue(CIVector(x: 1, y: 1, z: 1, w: 0), forKey: "inputBiasVector")
                    whiteBorder = (matrix.outputImage ?? dilated).cropped(to: expandedRect)
                } else {
                    whiteBorder = dilated
                }

                let composited = paddedFG.composited(over: whiteBorder).cropped(to: expandedRect)
                guard let stickerCG = ciContext.createCGImage(composited, from: expandedRect) else { return false }
                return writeCGImage(stickerCG, to: destURL, utType: .png)
            }

            if ok {
                outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_sticker.png"))
            }
        }

        if outputs.isEmpty { throw StudioAdvancedEngineError.imageProcessingFailed }
        return outputs
    }

    // MARK: - 77. Seamless Crossfade Audio Merger (2-Track Overlapping AVMutableAudioMix -> M4A)

    static func createAudioCrossfadeMix(
        _ files: [IntentFile],
        crossfadeSeconds: Double = 2.5
    ) async throws -> StudioOutputFile {
        guard files.count >= 2 else {
            throw StudioAdvancedEngineError.needsAtLeastTwoAudioClips
        }

        let outputDir = try studioOutputDirectory()
        let composition = AVMutableComposition()
        guard let trackA = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid),
              let trackB = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw StudioAdvancedEngineError.exportFailed
        }

        let paramsA = AVMutableAudioMixInputParameters(track: trackA)
        let paramsB = AVMutableAudioMixInputParameters(track: trackB)
        let requestedFade = max(0.5, min(crossfadeSeconds, 8.0))

        var cursor = CMTime.zero
        var insertedCount = 0
        var prevDurationSec: Double = 0

        for file in files {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "m4a")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            try await SecurityScopedResourceAccess.withAccess(to: src.url) {
                let asset = AVURLAsset(url: src.url)
                let duration = try await asset.load(.duration)
                let durSec = CMTimeGetSeconds(duration)
                guard durSec.isFinite, durSec > 0.2,
                      let srcTrack = try await asset.loadTracks(withMediaType: .audio).first else {
                    return
                }

                let useA = (insertedCount % 2 == 0)
                let targetTrack = useA ? trackA : trackB
                let targetParams = useA ? paramsA : paramsB
                let prevParams = useA ? paramsB : paramsA

                let overlapSec: Double
                if insertedCount == 0 {
                    overlapSec = 0
                } else {
                    overlapSec = min(requestedFade, min(prevDurationSec, durSec) * 0.4)
                }

                let insertAt = CMTimeSubtract(cursor, CMTime(seconds: overlapSec, preferredTimescale: 600))
                let safeInsertAt = CMTimeMaximum(.zero, insertAt)
                try targetTrack.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: srcTrack, at: safeInsertAt)

                if overlapSec > 0.1 {
                    let fadeDur = CMTime(seconds: overlapSec, preferredTimescale: 600)
                    let fadeRange = CMTimeRange(start: safeInsertAt, duration: fadeDur)
                    prevParams.setVolumeRamp(fromStartVolume: 1.0, toEndVolume: 0.0, timeRange: fadeRange)
                    targetParams.setVolumeRamp(fromStartVolume: 0.0, toEndVolume: 1.0, timeRange: fadeRange)
                } else {
                    targetParams.setVolume(1.0, at: safeInsertAt)
                }

                cursor = CMTimeAdd(safeInsertAt, duration)
                prevDurationSec = durSec
                insertedCount += 1
            }
        }

        guard insertedCount >= 2 else {
            throw StudioAdvancedEngineError.needsAtLeastTwoAudioClips
        }

        let audioMix = AVMutableAudioMix()
        audioMix.inputParameters = [paramsA, paramsB]

        let destURL = outputDir.appending(
            path: "CrossfadeMix_\(UUID().uuidString.prefix(6)).m4a",
            directoryHint: .notDirectory
        )
        guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetAppleM4A) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        exporter.audioMix = audioMix
        try await exporter.export(to: destURL, as: .m4a)
        return makeOutputFile(url: destURL, filename: "CrossfadeMix.m4a")
    }

    // MARK: - 78. Dark-Mode PDF Converter (Smart Luminance Inversion Preserving Photo Hues)

    static func createDarkModePDF(_ file: IntentFile) async throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "pdf")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "document")
        let destURL = outputDir.appending(
            path: "\(stem)_darkmode_\(UUID().uuidString.prefix(6)).pdf",
            directoryHint: .notDirectory
        )
        let ciContext = CIContext()

        try SecurityScopedResourceAccess.withAccess(to: src.url) {
            guard let doc = PDFDocument(url: src.url), doc.pageCount > 0 else {
                throw StudioAdvancedEngineError.invalidPDF
            }

            var defaultBox = CGRect(x: 0, y: 0, width: 612, height: 792)
            guard let pdfCtx = CGContext(destURL as CFURL, mediaBox: &defaultBox, nil) else {
                throw StudioAdvancedEngineError.exportFailed
            }

            let scale: CGFloat = 1.6
            for idx in 0..<doc.pageCount {
                try Task.checkCancellation()
                guard let page = doc.page(at: idx) else { continue }
                let bounds = page.bounds(for: .mediaBox)
                let pw = max(1, Int((bounds.width * scale).rounded()))
                let ph = max(1, Int((bounds.height * scale).rounded()))

                guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                      let bmp = CGContext(
                          data: nil,
                          width: pw,
                          height: ph,
                          bitsPerComponent: 8,
                          bytesPerRow: 0,
                          space: colorSpace,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                      ) else {
                    continue
                }
                bmp.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
                bmp.fill(CGRect(x: 0, y: 0, width: pw, height: ph))
                bmp.scaleBy(x: scale, y: scale)
                bmp.translateBy(x: -bounds.origin.x, y: -bounds.origin.y)
                page.draw(with: .mediaBox, to: bmp)

                guard let rawCG = bmp.makeImage() else { continue }
                var ci = CIImage(cgImage: rawCG)
                if let invert = CIFilter(name: "CIColorInvert") {
                    invert.setValue(ci, forKey: kCIInputImageKey)
                    if let out = invert.outputImage { ci = out }
                }
                // Rotate hue 180° so colored charts and images preserve natural hues
                if let hue = CIFilter(name: "CIHueAdjust") {
                    hue.setValue(ci, forKey: kCIInputImageKey)
                    hue.setValue(Double.pi, forKey: kCIInputAngleKey)
                    if let out = hue.outputImage { ci = out }
                }
                // Soften pure black to comfortable dark charcoal (#161618)
                if let controls = CIFilter(name: "CIColorControls") {
                    controls.setValue(ci, forKey: kCIInputImageKey)
                    controls.setValue(0.06, forKey: kCIInputBrightnessKey)
                    controls.setValue(0.92, forKey: kCIInputContrastKey)
                    if let out = controls.outputImage { ci = out }
                }

                guard let darkCG = ciContext.createCGImage(ci, from: ci.extent),
                      let jpegData = encodeJPEGData(from: darkCG, quality: 0.82),
                      let jpegSrc = CGImageSourceCreateWithData(jpegData as CFData, nil),
                      let finalCG = CGImageSourceCreateImageAtIndex(jpegSrc, 0, nil) else {
                    continue
                }

                var mediaBox = CGRect(origin: .zero, size: bounds.size)
                let boxData = Data(bytes: &mediaBox, count: MemoryLayout<CGRect>.size)
                pdfCtx.beginPDFPage([kCGPDFContextMediaBox: boxData] as CFDictionary)
                pdfCtx.draw(finalCG, in: mediaBox)
                pdfCtx.endPDFPage()
            }
            pdfCtx.closePDF()
        }

        return makeOutputFile(url: destURL, filename: "\(stem)_darkmode.pdf")
    }

    // MARK: - 79. Full-Canvas Diagonal Tiled Proof Watermark for Images

    static func watermarkImagesTiled(
        _ files: [IntentFile],
        text: String
    ) async throws -> [StudioOutputFile] {
        let label = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let watermarkText = label.isEmpty ? "SAMPLE" : label
        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext()
        var outputs: [StudioOutputFile] = []

        for file in files {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "jpg")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let stem = safeStem(from: file.filename, fallback: "proof")
            let ext = src.url.pathExtension.lowercased() == "png" ? "png" : "jpg"
            let utType: UTType = ext == "png" ? .png : .jpeg
            let destURL = outputDir.appending(
                path: "\(stem)_proof_\(UUID().uuidString.prefix(6)).\(ext)",
                directoryHint: .notDirectory
            )

            let ok: Bool = SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let cgImage = loadOrientedCGImage(from: src.url, context: ciContext),
                      let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                      let ctx = CGContext(
                          data: nil,
                          width: cgImage.width,
                          height: cgImage.height,
                          bitsPerComponent: 8,
                          bytesPerRow: 0,
                          space: colorSpace,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                      ) else {
                    return false
                }

                let w = CGFloat(cgImage.width)
                let h = CGFloat(cgImage.height)
                ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))

                let fontSize = max(20, min(w, h) * 0.045)
                let font = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, fontSize, nil)
                let attrs: [NSAttributedString.Key: Any] = [
                    NSAttributedString.Key(kCTFontAttributeName as String): font,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 1, green: 1, blue: 1, alpha: 0.30)
                ]
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: watermarkText, attributes: attrs))
                let bounds = CTLineGetBoundsWithOptions(line, [])
                let stepX = max(bounds.width + fontSize * 2.2, w * 0.28)
                let stepY = max(bounds.height + fontSize * 2.8, h * 0.22)
                let diag = hypot(w, h)

                ctx.saveGState()
                ctx.translateBy(x: w / 2, y: h / 2)
                ctx.rotate(by: .pi / 6)
                ctx.setShadow(
                    offset: CGSize(width: 0, height: -1),
                    blur: 3,
                    color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.28)
                )

                var y = -diag / 2
                var rowIdx = 0
                while y <= diag / 2 {
                    let rowOffset: CGFloat = (rowIdx % 2 == 0) ? 0 : (stepX * 0.5)
                    var x = -diag / 2 - rowOffset
                    while x <= diag / 2 {
                        ctx.textPosition = CGPoint(x: x, y: y)
                        CTLineDraw(line, ctx)
                        x += stepX
                    }
                    y += stepY
                    rowIdx += 1
                }
                ctx.restoreGState()

                guard let finalCG = ctx.makeImage() else { return false }
                return writeCGImage(finalCG, to: destURL, utType: utType)
            }

            if ok {
                outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_proof.\(ext)"))
            }
        }

        if outputs.isEmpty { throw StudioAdvancedEngineError.imageProcessingFailed }
        return outputs
    }

    // MARK: - 80. RFC 5545 Apple Calendar Event (.ics) Generator

    static func createCalendarICS(
        title: String,
        startISO: String,
        endISO: String?,
        location: String?,
        notes: String?
    ) throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let eventTitle = cleanTitle.isEmpty ? "Studio Event" : cleanTitle

        let isoWithTime = ISO8601DateFormatter()
        isoWithTime.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoStandard = ISO8601DateFormatter()
        isoStandard.formatOptions = [.withInternetDateTime]

        let fallbackFormatter = DateFormatter()
        fallbackFormatter.locale = Locale(identifier: "en_US_POSIX")
        fallbackFormatter.dateFormat = "yyyy-MM-dd'T'HH:mm"

        let dateOnlyFormatter = DateFormatter()
        dateOnlyFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateOnlyFormatter.dateFormat = "yyyy-MM-dd"

        func parseDate(_ raw: String?) -> Date? {
            guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
            return isoWithTime.date(from: raw)
                ?? isoStandard.date(from: raw)
                ?? fallbackFormatter.date(from: raw)
                ?? dateOnlyFormatter.date(from: raw)
        }

        let startDate = parseDate(startISO) ?? Date().addingTimeInterval(3600)
        let endDate = parseDate(endISO).flatMap { $0 > startDate ? $0 : nil } ?? startDate.addingTimeInterval(3600)

        let icsDateFormatter = DateFormatter()
        icsDateFormatter.locale = Locale(identifier: "en_US_POSIX")
        icsDateFormatter.timeZone = TimeZone(secondsFromGMT: 0)
        icsDateFormatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"

        func escapeICS(_ s: String) -> String {
            s.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: ";", with: "\\;")
                .replacingOccurrences(of: ",", with: "\\,")
                .replacingOccurrences(of: "\n", with: "\\n")
        }

        var lines: [String] = [
            "BEGIN:VCALENDAR",
            "VERSION:2.0",
            "PRODID:-//MyConverter Studio//Apple Intelligence//EN",
            "CALSCALE:GREGORIAN",
            "METHOD:PUBLISH",
            "BEGIN:VEVENT",
            "UID:\(UUID().uuidString)@myconverter.studio",
            "DTSTAMP:\(icsDateFormatter.string(from: Date()))",
            "DTSTART:\(icsDateFormatter.string(from: startDate))",
            "DTEND:\(icsDateFormatter.string(from: endDate))",
            "SUMMARY:\(escapeICS(eventTitle))"
        ]
        if let loc = location?.trimmingCharacters(in: .whitespacesAndNewlines), !loc.isEmpty {
            lines.append("LOCATION:\(escapeICS(loc))")
        }
        if let desc = notes?.trimmingCharacters(in: .whitespacesAndNewlines), !desc.isEmpty {
            lines.append("DESCRIPTION:\(escapeICS(desc))")
        }
        lines.append("END:VEVENT")
        lines.append("END:VCALENDAR")

        let icsContent = lines.joined(separator: "\r\n") + "\r\n"
        let safeName = eventTitle
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        let stem = String(safeName.prefix(40))
        let destURL = outputDir.appending(
            path: "\(stem)_\(UUID().uuidString.prefix(5)).ics",
            directoryHint: .notDirectory
        )
        try icsContent.write(to: destURL, atomically: true, encoding: .utf8)
        return makeOutputFile(url: destURL, filename: "\(stem).ics")
    }

    // MARK: - 81. Apple Contacts vCard (.vcf) Generator (Business Cards / Signatures / Standalone)

    static func createContactVCard(
        fullName: String,
        organization: String?,
        title: String?,
        phone: String?,
        email: String?,
        website: String?,
        notes: String?
    ) throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let cleanName = fullName.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = cleanName.isEmpty ? "New Contact" : cleanName

        func escapeVCard(_ s: String) -> String {
            s.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: ";", with: "\\;")
                .replacingOccurrences(of: ",", with: "\\,")
                .replacingOccurrences(of: "\n", with: "\\n")
        }

        let nameParts = displayName.split(separator: " ", maxSplits: 1).map(String.init)
        let structuredN = nameParts.count == 2
            ? "\(escapeVCard(nameParts[1]));\(escapeVCard(nameParts[0]));;;"
            : "\(escapeVCard(displayName));;;;"

        var lines: [String] = [
            "BEGIN:VCARD",
            "VERSION:3.0",
            "FN:\(escapeVCard(displayName))",
            "N:\(structuredN)"
        ]
        if let org = organization?.trimmingCharacters(in: .whitespacesAndNewlines), !org.isEmpty {
            lines.append("ORG:\(escapeVCard(org))")
        }
        if let role = title?.trimmingCharacters(in: .whitespacesAndNewlines), !role.isEmpty {
            lines.append("TITLE:\(escapeVCard(role))")
        }
        if let tel = phone?.trimmingCharacters(in: .whitespacesAndNewlines), !tel.isEmpty {
            lines.append("TEL;TYPE=CELL,VOICE:\(tel)")
        }
        if let mail = email?.trimmingCharacters(in: .whitespacesAndNewlines), !mail.isEmpty {
            lines.append("EMAIL;TYPE=INTERNET,WORK:\(mail)")
        }
        if let url = website?.trimmingCharacters(in: .whitespacesAndNewlines), !url.isEmpty {
            lines.append("URL:\(url)")
        }
        if let note = notes?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            lines.append("NOTE:\(escapeVCard(note))")
        }
        lines.append("END:VCARD")

        let vcfContent = lines.joined(separator: "\r\n") + "\r\n"
        let safeStemName = displayName
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        let stem = String(safeStemName.prefix(40))
        let destURL = outputDir.appending(
            path: "\(stem)_\(UUID().uuidString.prefix(5)).vcf",
            directoryHint: .notDirectory
        )
        try vcfContent.write(to: destURL, atomically: true, encoding: .utf8)
        return makeOutputFile(url: destURL, filename: "\(stem).vcf")
    }

    // MARK: - 82. 2-Up Side-by-Side Vector PDF Handout (2 Pages per Landscape Sheet)

    static func createPDFTwoUpHandout(_ file: IntentFile) async throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "pdf")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "handout")
        let destURL = outputDir.appending(
            path: "\(stem)_2up_\(UUID().uuidString.prefix(6)).pdf",
            directoryHint: .notDirectory
        )

        try SecurityScopedResourceAccess.withAccess(to: src.url) {
            guard let doc = PDFDocument(url: src.url), doc.pageCount > 0 else {
                throw StudioAdvancedEngineError.invalidPDF
            }

            // Landscape A4 sheet (842 × 595 pt)
            var sheetBox = CGRect(x: 0, y: 0, width: 842, height: 595)
            guard let pdfCtx = CGContext(destURL as CFURL, mediaBox: &sheetBox, nil) else {
                throw StudioAdvancedEngineError.exportFailed
            }

            let margin: CGFloat = 24
            let gutter: CGFloat = 18
            let slotW = (sheetBox.width - margin * 2 - gutter) / 2
            let slotH = sheetBox.height - margin * 2
            let leftSlot = CGRect(x: margin, y: margin, width: slotW, height: slotH)
            let rightSlot = CGRect(x: margin + slotW + gutter, y: margin, width: slotW, height: slotH)

            var idx = 0
            while idx < doc.pageCount {
                try Task.checkCancellation()
                var box = sheetBox
                let boxData = Data(bytes: &box, count: MemoryLayout<CGRect>.size)
                pdfCtx.beginPDFPage([kCGPDFContextMediaBox: boxData] as CFDictionary)

                pdfCtx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
                pdfCtx.fill(sheetBox)

                let pair = [
                    (doc.page(at: idx), leftSlot),
                    (idx + 1 < doc.pageCount ? doc.page(at: idx + 1) : nil, rightSlot)
                ]

                for (page, slot) in pair {
                    guard let page else { continue }
                    let bounds = page.bounds(for: .mediaBox)
                    guard bounds.width > 0, bounds.height > 0 else { continue }
                    let scale = min(slot.width / bounds.width, slot.height / bounds.height)
                    let drawW = bounds.width * scale
                    let drawH = bounds.height * scale
                    let drawX = slot.midX - drawW / 2
                    let drawY = slot.midY - drawH / 2
                    let drawnRect = CGRect(x: drawX, y: drawY, width: drawW, height: drawH)

                    pdfCtx.saveGState()
                    pdfCtx.clip(to: drawnRect)
                    pdfCtx.translateBy(x: drawX, y: drawY)
                    pdfCtx.scaleBy(x: scale, y: scale)
                    pdfCtx.translateBy(x: -bounds.origin.x, y: -bounds.origin.y)
                    page.draw(with: .mediaBox, to: pdfCtx)
                    pdfCtx.restoreGState()

                    pdfCtx.setStrokeColor(CGColor(red: 0.85, green: 0.85, blue: 0.88, alpha: 1))
                    pdfCtx.setLineWidth(0.75)
                    pdfCtx.stroke(drawnRect)
                }

                pdfCtx.endPDFPage()
                idx += 2
            }
            pdfCtx.closePDF()
        }

        return makeOutputFile(url: destURL, filename: "\(stem)_2up.pdf")
    }

    // MARK: - 83. YouTube / Reels Cover Thumbnail Designer (Image or Video Frame + Gradient Scrim + Bold Title)

    static func createTitleThumbnail(
        _ file: IntentFile,
        title: String,
        subtitle: String? = nil
    ) async throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let stem = safeStem(from: file.filename, fallback: "thumbnail")
        let ciContext = CIContext()

        let baseCG: CGImage
        if StudioWorkspaceModel.isVideoFile(file) {
            let src = try materialize(file, fallbackExtension: "mp4")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }
            let frame: CGImage? = try await SecurityScopedResourceAccess.withAccess(to: src.url) {
                let asset = AVURLAsset(url: src.url)
                let duration = try await asset.load(.duration)
                let totalSec = CMTimeGetSeconds(duration)
                let targetTime = CMTime(seconds: (totalSec.isFinite && totalSec > 0) ? totalSec * 0.35 : 0, preferredTimescale: 600)
                let gen = AVAssetImageGenerator(asset: asset)
                gen.appliesPreferredTrackTransform = true
                gen.maximumSize = CGSize(width: 1920, height: 1080)
                return try? await gen.image(at: targetTime).image
            }
            guard let frame else { throw StudioAdvancedEngineError.noVideoTrackFound }
            baseCG = frame
        } else {
            let src = try materialize(file, fallbackExtension: "jpg")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }
            let loaded: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                loadOrientedCGImage(from: src.url, context: ciContext)
            }
            guard let loaded else { throw StudioAdvancedEngineError.imageProcessingFailed }
            baseCG = loaded
        }

        let w = CGFloat(baseCG.width)
        let h = CGFloat(baseCG.height)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: baseCG.width,
                  height: baseCG.height,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        ctx.draw(baseCG, in: CGRect(x: 0, y: 0, width: w, height: h))

        // Cinematic bottom-up dark gradient scrim so headline text pops with high contrast
        let scrimColors = [
            CGColor(red: 0, green: 0, blue: 0, alpha: 0.78),
            CGColor(red: 0, green: 0, blue: 0, alpha: 0.25),
            CGColor(red: 0, green: 0, blue: 0, alpha: 0.0)
        ] as CFArray
        if let scrim = CGGradient(colorsSpace: colorSpace, colors: scrimColors, locations: [0.0, 0.42, 0.72]) {
            ctx.drawLinearGradient(
                scrim,
                start: CGPoint(x: 0, y: 0),
                end: CGPoint(x: 0, y: h * 0.72),
                options: []
            )
        }

        let headline = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayTitle = headline.isEmpty ? stem : headline
        let minDim = min(w, h)
        let titleFontSize = max(36, minDim * 0.088)
        let subFontSize = max(20, minDim * 0.042)
        let padX = max(36, w * 0.06)
        let padBottom = max(36, h * 0.065)

        var lineSpace: CGFloat = titleFontSize * 0.14
        let paraStyle = withUnsafePointer(to: &lineSpace) { ptr in
            let setting = CTParagraphStyleSetting(spec: .lineSpacingAdjustment, valueSize: MemoryLayout<CGFloat>.size, value: ptr)
            return CTParagraphStyleCreate([setting], 1)
        }

        let attrText = NSMutableAttributedString(
            string: displayTitle,
            attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("HelveticaNeue-Heavy" as CFString, titleFontSize, nil),
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 1, green: 1, blue: 1, alpha: 0.98),
                NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paraStyle
            ]
        )
        if let sub = subtitle?.trimmingCharacters(in: .whitespacesAndNewlines), !sub.isEmpty {
            attrText.append(NSAttributedString(
                string: "\n\(sub)",
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("HelveticaNeue-Medium" as CFString, subFontSize, nil),
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 1, green: 1, blue: 1, alpha: 0.84),
                    NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paraStyle
                ]
            ))
        }

        let maxW = w - padX * 2
        let framesetter = CTFramesetterCreateWithAttributedString(attrText)
        let fit = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter,
            CFRange(location: 0, length: 0),
            nil,
            CGSize(width: maxW, height: h * 0.52),
            nil
        )

        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -4),
            blur: 14,
            color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.65)
        )
        let textRect = CGRect(x: padX, y: padBottom, width: maxW, height: fit.height + 12)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), CGPath(rect: textRect, transform: nil), nil)
        CTFrameDraw(frame, ctx)
        ctx.restoreGState()

        guard let finalCG = ctx.makeImage() else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        let destURL = outputDir.appending(
            path: "\(stem)_cover_\(UUID().uuidString.prefix(6)).png",
            directoryHint: .notDirectory
        )
        guard writeCGImage(finalCG, to: destURL, utType: .png) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        return makeOutputFile(url: destURL, filename: "\(stem)_cover.png")
    }

    // MARK: - 84. Printable Wi-Fi Guest Auto-Join QR Card PNG (CoreImage + CoreGraphics)

    static func createWiFiQRCodeCard(
        ssid: String,
        password: String?,
        security: String = "WPA"
    ) throws -> StudioOutputFile {
        let cleanSSID = ssid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSSID.isEmpty else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        let cleanPwd = password?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let sec = cleanPwd.isEmpty ? "nopass" : (security.uppercased() == "WEP" ? "WEP" : "WPA")

        func escapeWiFi(_ s: String) -> String {
            s.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: ";", with: "\\;")
                .replacingOccurrences(of: ",", with: "\\,")
                .replacingOccurrences(of: ":", with: "\\:")
        }

        let payload = "WIFI:T:\(sec);S:\(escapeWiFi(cleanSSID));P:\(escapeWiFi(cleanPwd));;"
        guard let data = payload.data(using: .utf8),
              let filter = CIFilter(name: "CIQRCodeGenerator") else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let qrCI = filter.outputImage else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let cardW = 1080
        let cardH = 1360
        let qrDrawSize: CGFloat = 680
        let qrScale = qrDrawSize / max(qrCI.extent.width, 1)
        let scaledQR = qrCI.transformed(by: CGAffineTransform(scaleX: qrScale, y: qrScale))
        let ciContext = CIContext()

        guard let qrCG = ciContext.createCGImage(scaledQR, from: scaledQR.extent),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: cardW,
                  height: cardH,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        // Crisp Apple-style matte white card with subtle warm-gray perimeter
        ctx.setFillColor(CGColor(red: 0.96, green: 0.96, blue: 0.97, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: cardW, height: cardH))

        let innerRect = CGRect(x: 48, y: 48, width: CGFloat(cardW) - 96, height: CGFloat(cardH) - 96)
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.addPath(CGPath(roundedRect: innerRect, cornerWidth: 44, cornerHeight: 44, transform: nil))
        ctx.fillPath()

        let darkInk = CGColor(red: 0.10, green: 0.11, blue: 0.13, alpha: 1)
        let mutedInk = CGColor(red: 0.42, green: 0.44, blue: 0.49, alpha: 1)

        func drawCentered(_ text: String, fontName: String, size: CGFloat, color: CGColor, y: CGFloat) {
            let font = CTFontCreateWithName(fontName as CFString, size, nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(
                string: text,
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): font,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
                ]
            ))
            let bounds = CTLineGetBoundsWithOptions(line, [])
            ctx.textPosition = CGPoint(x: (CGFloat(cardW) - bounds.width) / 2, y: y)
            CTLineDraw(line, ctx)
        }

        drawCentered("Wi-Fi", fontName: "HelveticaNeue-Bold", size: 42, color: mutedInk, y: 1185)
        drawCentered(cleanSSID, fontName: "HelveticaNeue-Bold", size: 60, color: darkInk, y: 1100)

        // Centered QR code
        let qrRect = CGRect(x: (CGFloat(cardW) - qrDrawSize) / 2, y: 340, width: qrDrawSize, height: qrDrawSize)
        ctx.interpolationQuality = .none
        ctx.draw(qrCG, in: qrRect)

        drawCentered("Point Camera to Join", fontName: "HelveticaNeue-Medium", size: 32, color: mutedInk, y: 230)
        if !cleanPwd.isEmpty {
            drawCentered("Password: \(cleanPwd)", fontName: "Menlo-Regular", size: 28, color: darkInk, y: 145)
        }

        guard let finalCG = ctx.makeImage() else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        let outputDir = try studioOutputDirectory()
        let safeSSID = cleanSSID.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let destURL = outputDir.appending(
            path: "WiFi_\(String(safeSSID.prefix(28)))_\(UUID().uuidString.prefix(5)).png",
            directoryHint: .notDirectory
        )
        guard writeCGImage(finalCG, to: destURL, utType: .png) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        return makeOutputFile(url: destURL, filename: "WiFi_\(String(safeSSID.prefix(28))).png")
    }

    // MARK: - 85. Gallery / Instagram Uniform Mat Border Frame

    static func createImageBorderFrame(
        _ files: [IntentFile],
        borderPercent: Double = 6.0,
        colorHex: String = "white"
    ) async throws -> [StudioOutputFile] {
        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext()
        let borderColor = parseSolidCGColor(from: colorHex)
        let pct = max(1.0, min(borderPercent, 25.0)) / 100.0
        var outputs: [StudioOutputFile] = []

        for file in files {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "jpg")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let stem = safeStem(from: file.filename, fallback: "framed")
            let ext = src.url.pathExtension.lowercased() == "png" ? "png" : "jpg"
            let utType: UTType = ext == "png" ? .png : .jpeg
            let destURL = outputDir.appending(
                path: "\(stem)_border_\(UUID().uuidString.prefix(6)).\(ext)",
                directoryHint: .notDirectory
            )

            let ok: Bool = SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let cgImage = loadOrientedCGImage(from: src.url, context: ciContext) else { return false }
                let imgW = CGFloat(cgImage.width)
                let imgH = CGFloat(cgImage.height)
                let border = max(12, (min(imgW, imgH) * CGFloat(pct)).rounded())
                let canvasW = Int((imgW + border * 2).rounded())
                let canvasH = Int((imgH + border * 2).rounded())

                guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                      let ctx = CGContext(
                          data: nil,
                          width: canvasW,
                          height: canvasH,
                          bitsPerComponent: 8,
                          bytesPerRow: 0,
                          space: colorSpace,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                      ) else {
                    return false
                }

                ctx.setFillColor(borderColor)
                ctx.fill(CGRect(x: 0, y: 0, width: canvasW, height: canvasH))
                ctx.interpolationQuality = .high
                ctx.draw(cgImage, in: CGRect(x: border, y: border, width: imgW, height: imgH))

                guard let finalCG = ctx.makeImage() else { return false }
                return writeCGImage(finalCG, to: destURL, utType: utType)
            }

            if ok {
                outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_framed.\(ext)"))
            }
        }

        if outputs.isEmpty { throw StudioAdvancedEngineError.imageProcessingFailed }
        return outputs
    }

    // MARK: - 86. GPU Video Logo / Brand Watermark Overlay (Video + Attached PNG/Image Logo)

    static func overlayLogoOnVideo(
        videoFile: IntentFile,
        logoFile: IntentFile,
        corner: String = "bottomRight"
    ) async throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let videoSrc = try materialize(videoFile, fallbackExtension: "mp4")
        let logoSrc = try materialize(logoFile, fallbackExtension: "png")
        defer {
            if videoSrc.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: videoSrc.url) }
            if logoSrc.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: logoSrc.url) }
        }

        let stem = safeStem(from: videoFile.filename, fallback: "video")
        let destURL = outputDir.appending(
            path: "\(stem)_logo_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )
        let cornerLower = corner.lowercased()

        let logoCI: CIImage = try SecurityScopedResourceAccess.withAccess(to: logoSrc.url) {
            guard let img = CIImage(contentsOf: logoSrc.url, options: [.applyOrientationProperty: true]) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            return img
        }

        try await SecurityScopedResourceAccess.withAccess(to: videoSrc.url) {
            let asset = AVURLAsset(url: videoSrc.url)
            guard !(try await asset.loadTracks(withMediaType: .video)).isEmpty else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }

            let videoComp = try await makeFilteredVideoComposition(for: asset) { request in
                let base = request.sourceImage
                let vw = max(base.extent.width, 1)
                let vh = max(base.extent.height, 1)
                let lw = max(logoCI.extent.width, 1)
                let lh = max(logoCI.extent.height, 1)

                let targetW = vw * 0.16
                let scale = targetW / lw
                let drawW = lw * scale
                let drawH = lh * scale
                let margin = max(24, min(vw, vh) * 0.04)

                let posX = cornerLower.contains("left")
                    ? (base.extent.minX + margin)
                    : (base.extent.maxX - drawW - margin)
                // CoreImage origin is bottom-left
                let posY = cornerLower.contains("top")
                    ? (base.extent.maxY - drawH - margin)
                    : (base.extent.minY + margin)

                var placedLogo = logoCI
                    .transformed(by: CGAffineTransform(translationX: -logoCI.extent.minX, y: -logoCI.extent.minY))
                    .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                    .transformed(by: CGAffineTransform(translationX: posX, y: posY))

                if let alphaFilter = CIFilter(name: "CIColorMatrix") {
                    alphaFilter.setValue(placedLogo, forKey: kCIInputImageKey)
                    alphaFilter.setValue(CIVector(x: 0, y: 0, z: 0, w: 0.85), forKey: "inputAVector")
                    if let out = alphaFilter.outputImage { placedLogo = out }
                }

                return placedLogo.composited(over: base).cropped(to: base.extent)
            }

            guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            exporter.videoComposition = videoComp
            exporter.shouldOptimizeForNetworkUse = true
            try await exporter.export(to: destURL, as: .mp4)
        }

        return makeOutputFile(url: destURL, filename: "\(stem)_branded.mp4")
    }

    // MARK: - 87. Printable 4×6-Inch (1200×1800px 300 DPI) 6-Up ID / Passport Photo Sheet

    static func createPassportIDPhotoSheet(_ file: IntentFile) async throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "jpg")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "IDPhoto")
        let ciContext = CIContext()
        let loadedCG: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
            loadOrientedCGImage(from: src.url, context: ciContext)
        }
        guard let cgImage = loadedCG else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        // 4×6 inch at 300 DPI = 1200 × 1800 px with 2 columns × 3 rows of 35×45mm-proportioned ID photos
        let sheetW = 1200
        let sheetH = 1800
        let cols = 2
        let rows = 3
        let photoW: CGFloat = 413 // ~35mm @ 300 DPI
        let photoH: CGFloat = 531 // ~45mm @ 300 DPI
        let gapX: CGFloat = 64
        let gapY: CGFloat = 52
        let startX = (CGFloat(sheetW) - (CGFloat(cols) * photoW + CGFloat(cols - 1) * gapX)) / 2
        let startY = (CGFloat(sheetH) - (CGFloat(rows) * photoH + CGFloat(rows - 1) * gapY)) / 2

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: sheetW,
                  height: sheetH,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: sheetW, height: sheetH))

        let imgW = CGFloat(cgImage.width)
        let imgH = CGFloat(cgImage.height)
        let fillScale = max(photoW / max(imgW, 1), photoH / max(imgH, 1))
        let drawW = imgW * fillScale
        let drawH = imgH * fillScale

        for r in 0..<rows {
            for c in 0..<cols {
                let cellRect = CGRect(
                    x: startX + CGFloat(c) * (photoW + gapX),
                    y: startY + CGFloat(r) * (photoH + gapY),
                    width: photoW,
                    height: photoH
                )
                ctx.saveGState()
                ctx.clip(to: cellRect)
                ctx.interpolationQuality = .high
                let drawRect = CGRect(
                    x: cellRect.midX - drawW / 2,
                    y: cellRect.midY - drawH / 2,
                    width: drawW,
                    height: drawH
                )
                ctx.draw(cgImage, in: drawRect)
                ctx.restoreGState()

                // Subtle hairline trim guide
                ctx.setStrokeColor(CGColor(red: 0.78, green: 0.78, blue: 0.80, alpha: 1))
                ctx.setLineWidth(1.5)
                ctx.stroke(cellRect)
            }
        }

        guard let finalCG = ctx.makeImage() else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        let destURL = outputDir.appending(
            path: "\(stem)_4x6Sheet_\(UUID().uuidString.prefix(6)).jpg",
            directoryHint: .notDirectory
        )
        guard writeCGImage(finalCG, to: destURL, utType: .jpeg) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        return makeOutputFile(url: destURL, filename: "\(stem)_4x6_IDSheet.jpg")
    }

    // MARK: - 88. PDF Privacy Metadata Scrubber (Removes Author, Creator, Producer, Subject, Keywords)

    static func stripPDFMetadata(_ file: IntentFile) async throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "pdf")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "document")
        let destURL = outputDir.appending(
            path: "\(stem)_clean_\(UUID().uuidString.prefix(6)).pdf",
            directoryHint: .notDirectory
        )

        try SecurityScopedResourceAccess.withAccess(to: src.url) {
            guard let doc = PDFDocument(url: src.url), doc.pageCount > 0 else {
                throw StudioAdvancedEngineError.invalidPDF
            }
            doc.documentAttributes = [:]
            guard doc.write(to: destURL) else {
                throw StudioAdvancedEngineError.exportFailed
            }
        }

        return makeOutputFile(url: destURL, filename: "\(stem)_clean.pdf")
    }

    // MARK: - 89. 16:9 Widescreen Presentation Slide Deck PDF Generator (Cover + Content Slides)

    static func createPresentationSlidesPDF(
        deckTitle: String,
        subtitle: String?,
        slideTitles: [String],
        slideBullets: [String],
        theme: String = "midnight"
    ) throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let cleanTitle = deckTitle
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        let displayTitle = cleanTitle.isEmpty ? "Presentation" : cleanTitle
        let stem = String(displayTitle.prefix(44))
        let destURL = outputDir.appending(
            path: "\(stem)_Slides_\(UUID().uuidString.prefix(6)).pdf",
            directoryHint: .notDirectory
        )

        // 16:9 widescreen slide canvas (1280 × 720 pt)
        var slideBox = CGRect(x: 0, y: 0, width: 1280, height: 720)
        guard let pdfCtx = CGContext(destURL as CFURL, mediaBox: &slideBox, nil),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
            throw StudioAdvancedEngineError.exportFailed
        }

        let lowerTheme = theme.lowercased()
        let isLight = lowerTheme == "minimallight" || lowerTheme == "light" || lowerTheme == "white"
        let bgPair: [CGColor] = switch lowerTheme {
        case "ocean", "blue":
            [CGColor(red: 0.05, green: 0.16, blue: 0.36, alpha: 1), CGColor(red: 0.07, green: 0.34, blue: 0.52, alpha: 1)]
        case "sunset", "orange":
            [CGColor(red: 0.24, green: 0.08, blue: 0.16, alpha: 1), CGColor(red: 0.48, green: 0.16, blue: 0.14, alpha: 1)]
        case "emerald", "green":
            [CGColor(red: 0.05, green: 0.20, blue: 0.17, alpha: 1), CGColor(red: 0.09, green: 0.36, blue: 0.28, alpha: 1)]
        case "minimallight", "light", "white":
            [CGColor(red: 0.99, green: 0.99, blue: 1.0, alpha: 1), CGColor(red: 0.94, green: 0.95, blue: 0.98, alpha: 1)]
        default: // midnight
            [CGColor(red: 0.07, green: 0.08, blue: 0.14, alpha: 1), CGColor(red: 0.14, green: 0.11, blue: 0.24, alpha: 1)]
        }

        let primaryInk = isLight
            ? CGColor(red: 0.10, green: 0.11, blue: 0.15, alpha: 1)
            : CGColor(red: 0.98, green: 0.98, blue: 1.0, alpha: 1)
        let secondaryInk = isLight
            ? CGColor(red: 0.34, green: 0.36, blue: 0.42, alpha: 1)
            : CGColor(red: 0.84, green: 0.86, blue: 0.92, alpha: 0.88)
        let accentColor = isLight
            ? CGColor(red: 0.88, green: 0.34, blue: 0.16, alpha: 1)
            : CGColor(red: 0.98, green: 0.52, blue: 0.32, alpha: 1)

        func drawSlideBackground() {
            if let grad = CGGradient(colorsSpace: colorSpace, colors: bgPair as CFArray, locations: [0, 1]) {
                pdfCtx.drawLinearGradient(
                    grad,
                    start: CGPoint(x: 0, y: slideBox.height),
                    end: CGPoint(x: slideBox.width, y: 0),
                    options: []
                )
            }
        }

        func beginSlide() {
            var box = slideBox
            let boxData = Data(bytes: &box, count: MemoryLayout<CGRect>.size)
            pdfCtx.beginPDFPage([kCGPDFContextMediaBox: boxData] as CFDictionary)
            drawSlideBackground()
        }

        // Slide 1: Cover Slide
        beginSlide()
        pdfCtx.setFillColor(accentColor)
        pdfCtx.addPath(CGPath(roundedRect: CGRect(x: 96, y: 470, width: 88, height: 8), cornerWidth: 4, cornerHeight: 4, transform: nil))
        pdfCtx.fillPath()

        var coverSpace: CGFloat = 14
        let coverPara = withUnsafePointer(to: &coverSpace) { ptr in
            let s = CTParagraphStyleSetting(spec: .lineSpacingAdjustment, valueSize: MemoryLayout<CGFloat>.size, value: ptr)
            return CTParagraphStyleCreate([s], 1)
        }
        let coverText = NSMutableAttributedString(
            string: displayTitle,
            attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 56, nil),
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): primaryInk,
                NSAttributedString.Key(kCTParagraphStyleAttributeName as String): coverPara
            ]
        )
        if let sub = subtitle?.trimmingCharacters(in: .whitespacesAndNewlines), !sub.isEmpty {
            coverText.append(NSAttributedString(
                string: "\n\n\(sub)",
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("HelveticaNeue-Medium" as CFString, 26, nil),
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): secondaryInk,
                    NSAttributedString.Key(kCTParagraphStyleAttributeName as String): coverPara
                ]
            ))
        }
        let coverFS = CTFramesetterCreateWithAttributedString(coverText)
        let coverFrame = CTFramesetterCreateFrame(coverFS, CFRange(location: 0, length: 0), CGPath(rect: CGRect(x: 96, y: 120, width: 1088, height: 330), transform: nil), nil)
        CTFrameDraw(coverFrame, pdfCtx)
        pdfCtx.endPDFPage()

        // Content Slides
        let count = min(max(slideTitles.count, slideBullets.count), 12)
        let footerFont = CTFontCreateWithName("HelveticaNeue-Medium" as CFString, 15, nil)

        for i in 0..<count {
            beginSlide()
            let sTitle = i < slideTitles.count ? slideTitles[i] : "Slide \(i + 1)"
            let sBody = i < slideBullets.count ? slideBullets[i] : ""

            // Top accent pill & slide header
            pdfCtx.setFillColor(accentColor)
            pdfCtx.addPath(CGPath(roundedRect: CGRect(x: 90, y: 618, width: 52, height: 6), cornerWidth: 3, cornerHeight: 3, transform: nil))
            pdfCtx.fillPath()

            let headAttr = NSAttributedString(
                string: sTitle,
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 38, nil),
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): primaryInk
                ]
            )
            let headFS = CTFramesetterCreateWithAttributedString(headAttr)
            let headFrame = CTFramesetterCreateFrame(headFS, CFRange(location: 0, length: 0), CGPath(rect: CGRect(x: 90, y: 525, width: 1100, height: 84), transform: nil), nil)
            CTFrameDraw(headFrame, pdfCtx)

            // Body bullets inside a subtle frosted card panel
            let panelColor = isLight
                ? CGColor(red: 1, green: 1, blue: 1, alpha: 0.72)
                : CGColor(red: 1, green: 1, blue: 1, alpha: 0.07)
            let panelRect = CGRect(x: 90, y: 96, width: 1100, height: 404)
            pdfCtx.setFillColor(panelColor)
            pdfCtx.addPath(CGPath(roundedRect: panelRect, cornerWidth: 24, cornerHeight: 24, transform: nil))
            pdfCtx.fillPath()

            var bodyLineSpace: CGFloat = 12
            var bodyParaSpace: CGFloat = 14
            let bodyPara = withUnsafePointer(to: &bodyLineSpace) { lp in
                withUnsafePointer(to: &bodyParaSpace) { pp in
                    let settings = [
                        CTParagraphStyleSetting(spec: .lineSpacingAdjustment, valueSize: MemoryLayout<CGFloat>.size, value: lp),
                        CTParagraphStyleSetting(spec: .paragraphSpacing, valueSize: MemoryLayout<CGFloat>.size, value: pp)
                    ]
                    return CTParagraphStyleCreate(settings, settings.count)
                }
            }
            let bodyAttr = NSAttributedString(
                string: sBody,
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("HelveticaNeue" as CFString, 24, nil),
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): secondaryInk,
                    NSAttributedString.Key(kCTParagraphStyleAttributeName as String): bodyPara
                ]
            )
            let bodyFS = CTFramesetterCreateWithAttributedString(bodyAttr)
            let bodyFrame = CTFramesetterCreateFrame(bodyFS, CFRange(location: 0, length: 0), CGPath(rect: panelRect.insetBy(dx: 36, dy: 28), transform: nil), nil)
            CTFrameDraw(bodyFrame, pdfCtx)

            // Slide number footer
            let numLine = CTLineCreateWithAttributedString(NSAttributedString(
                string: "\(i + 2) / \(count + 1)",
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): footerFont,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): secondaryInk
                ]
            ))
            let numBounds = CTLineGetBoundsWithOptions(numLine, [])
            pdfCtx.textPosition = CGPoint(x: slideBox.width - 90 - numBounds.width, y: 40)
            CTLineDraw(numLine, pdfCtx)

            pdfCtx.endPDFPage()
        }

        pdfCtx.closePDF()
        return makeOutputFile(url: destURL, filename: "\(stem)_Slides.pdf")
    }

    // MARK: - 90. Handwritten Signature / Sketch Extractor from Paper Photo -> Transparent PNG

    static func createSignatureTransparentPNG(_ files: [IntentFile]) async throws -> [StudioOutputFile] {
        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext()
        var outputs: [StudioOutputFile] = []

        for file in files {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let stem = safeStem(from: file.filename, fallback: "signature")
            let destURL = outputDir.appending(
                path: "\(stem)_signature_\(UUID().uuidString.prefix(6)).png",
                directoryHint: .notDirectory
            )

            let ok: Bool = SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let cgImage = loadOrientedCGImage(from: src.url, context: ciContext) else { return false }
                let w = cgImage.width
                let h = cgImage.height
                guard w > 0, h > 0 else { return false }

                var pixels = [UInt8](repeating: 0, count: w * h * 4)
                guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                      let ctx = CGContext(
                          data: &pixels,
                          width: w,
                          height: h,
                          bitsPerComponent: 8,
                          bytesPerRow: w * 4,
                          space: colorSpace,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                      ) else {
                    return false
                }
                ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))

                // Adaptive luminance threshold from average background brightness
                var lumSum: Double = 0
                let sampleStride = max(1, (w * h) / 4096)
                var sampleCount = 0
                for p in stride(from: 0, to: w * h, by: sampleStride) {
                    let i = p * 4
                    let lum = 0.299 * Double(pixels[i]) + 0.587 * Double(pixels[i + 1]) + 0.114 * Double(pixels[i + 2])
                    lumSum += lum
                    sampleCount += 1
                }
                let avgLum = sampleCount > 0 ? (lumSum / Double(sampleCount)) : 220.0
                let cutoff = max(110.0, min(avgLum * 0.78, 195.0))

                var minX = w, minY = h, maxX = 0, maxY = 0
                var hasInk = false

                for y in 0..<h {
                    for x in 0..<w {
                        let i = (y * w + x) * 4
                        let lum = 0.299 * Double(pixels[i]) + 0.587 * Double(pixels[i + 1]) + 0.114 * Double(pixels[i + 2])
                        if lum < cutoff {
                            let strength = min(1.0, max(0.0, (cutoff - lum) / max(cutoff * 0.55, 1.0)))
                            let a = UInt8((strength * 255.0).rounded())
                            // Crisp dark ink premultiplied RGBA
                            pixels[i] = UInt8((16.0 * strength).rounded())
                            pixels[i + 1] = UInt8((24.0 * strength).rounded())
                            pixels[i + 2] = UInt8((40.0 * strength).rounded())
                            pixels[i + 3] = a
                            if a > 30 {
                                hasInk = true
                                if x < minX { minX = x }
                                if x > maxX { maxX = x }
                                if y < minY { minY = y }
                                if y > maxY { maxY = y }
                            }
                        } else {
                            pixels[i] = 0
                            pixels[i + 1] = 0
                            pixels[i + 2] = 0
                            pixels[i + 3] = 0
                        }
                    }
                }

                guard let processedCG = ctx.makeImage() else { return false }
                let finalCG: CGImage
                if hasInk && maxX > minX && maxY > minY {
                    let pad = max(12, min(w, h) / 40)
                    let cropX = max(0, minX - pad)
                    let cropY = max(0, minY - pad)
                    let cropW = min(w - cropX, (maxX - minX + 1) + pad * 2)
                    let cropH = min(h - cropY, (maxY - minY + 1) + pad * 2)
                    finalCG = processedCG.cropping(to: CGRect(x: cropX, y: cropY, width: cropW, height: cropH)) ?? processedCG
                } else {
                    finalCG = processedCG
                }
                return writeCGImage(finalCG, to: destURL, utType: .png)
            }

            if ok {
                outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_signature.png"))
            }
        }

        if outputs.isEmpty { throw StudioAdvancedEngineError.imageProcessingFailed }
        return outputs
    }

    // MARK: - 91. High-Resolution Donut / Pie Chart PNG with Legend & Percentages

    static func generatePieChartPNG(
        title: String,
        labels: [String],
        values: [Double]
    ) throws -> StudioOutputFile {
        let count = min(labels.count, values.count, 10)
        guard count >= 1 else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let trimmedLabels = Array(labels.prefix(count))
        let trimmedValues = values.prefix(count).map { max(0.0, $0) }
        let total = max(trimmedValues.reduce(0, +), 0.0001)

        let canvasW = 1600
        let canvasH = 1000
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: canvasW,
                  height: canvasH,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        // Clean studio backdrop
        let bgColors = [
            CGColor(red: 0.99, green: 0.99, blue: 1.0, alpha: 1),
            CGColor(red: 0.95, green: 0.96, blue: 0.98, alpha: 1)
        ] as CFArray
        if let grad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0, 1]) {
            ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: CGFloat(canvasH)), end: CGPoint(x: 0, y: 0), options: [])
        }

        let palette: [CGColor] = [
            CGColor(red: 0.95, green: 0.42, blue: 0.24, alpha: 1),
            CGColor(red: 0.22, green: 0.52, blue: 0.95, alpha: 1),
            CGColor(red: 0.16, green: 0.72, blue: 0.52, alpha: 1),
            CGColor(red: 0.62, green: 0.36, blue: 0.92, alpha: 1),
            CGColor(red: 0.96, green: 0.68, blue: 0.18, alpha: 1),
            CGColor(red: 0.92, green: 0.28, blue: 0.52, alpha: 1),
            CGColor(red: 0.14, green: 0.68, blue: 0.80, alpha: 1),
            CGColor(red: 0.46, green: 0.52, blue: 0.60, alpha: 1),
            CGColor(red: 0.82, green: 0.46, blue: 0.30, alpha: 1),
            CGColor(red: 0.34, green: 0.68, blue: 0.36, alpha: 1)
        ]

        let darkInk = CGColor(red: 0.10, green: 0.11, blue: 0.14, alpha: 1)
        let mutedInk = CGColor(red: 0.42, green: 0.44, blue: 0.50, alpha: 1)

        let displayTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Distribution Chart" : title.trimmingCharacters(in: .whitespacesAndNewlines)
        let titleLine = CTLineCreateWithAttributedString(NSAttributedString(
            string: displayTitle,
            attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 42, nil),
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): darkInk
            ]
        ))
        ctx.textPosition = CGPoint(x: 84, y: CGFloat(canvasH) - 104)
        CTLineDraw(titleLine, ctx)

        // Draw Donut Chart on left
        let center = CGPoint(x: 470, y: 465)
        let outerRadius: CGFloat = 310
        let innerRadius: CGFloat = 155
        var currentAngle = CGFloat.pi / 2

        for i in 0..<count {
            let fraction = trimmedValues[i] / total
            let sweep = CGFloat(fraction) * 2.0 * .pi
            let endAngle = currentAngle - sweep

            ctx.beginPath()
            ctx.addArc(center: center, radius: outerRadius, startAngle: currentAngle, endAngle: endAngle, clockwise: true)
            ctx.addArc(center: center, radius: innerRadius, startAngle: endAngle, endAngle: currentAngle, clockwise: false)
            ctx.closePath()
            ctx.setFillColor(palette[i % palette.count])
            ctx.fillPath()

            currentAngle = endAngle
        }

        // Total label centered inside the donut ring
        let totalStr = formatChartNumber(total)
        let totalLine = CTLineCreateWithAttributedString(NSAttributedString(
            string: totalStr,
            attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 40, nil),
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): darkInk
            ]
        ))
        let tb = CTLineGetBoundsWithOptions(totalLine, [])
        ctx.textPosition = CGPoint(x: center.x - tb.width / 2, y: center.y - tb.height / 2)
        CTLineDraw(totalLine, ctx)

        // Right-hand Legend
        let legendX: CGFloat = 900
        let startY: CGFloat = 760
        let rowStep: CGFloat = min(68, 620 / CGFloat(max(1, count)))
        let labelFont = CTFontCreateWithName("HelveticaNeue-Medium" as CFString, 24, nil)
        let pctFont = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 24, nil)

        for i in 0..<count {
            let y = startY - CGFloat(i) * rowStep
            let dotRect = CGRect(x: legendX, y: y - 4, width: 24, height: 24)
            ctx.setFillColor(palette[i % palette.count])
            ctx.addPath(CGPath(roundedRect: dotRect, cornerWidth: 8, cornerHeight: 8, transform: nil))
            ctx.fillPath()

            let pct = (trimmedValues[i] / total) * 100.0
            let nameLine = CTLineCreateWithAttributedString(NSAttributedString(
                string: String(trimmedLabels[i].prefix(20)),
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): labelFont,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): darkInk
                ]
            ))
            ctx.textPosition = CGPoint(x: legendX + 40, y: y)
            CTLineDraw(nameLine, ctx)

            let pctStr = String(format: "%.1f%% (%@)", pct, formatChartNumber(trimmedValues[i]))
            let pctLine = CTLineCreateWithAttributedString(NSAttributedString(
                string: pctStr,
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): pctFont,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): mutedInk
                ]
            ))
            let pb = CTLineGetBoundsWithOptions(pctLine, [])
            ctx.textPosition = CGPoint(x: CGFloat(canvasW) - 84 - pb.width, y: y)
            CTLineDraw(pctLine, ctx)
        }

        guard let finalCG = ctx.makeImage() else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        let outputDir = try studioOutputDirectory()
        let destURL = outputDir.appending(
            path: "PieChart_\(UUID().uuidString.prefix(6)).png",
            directoryHint: .notDirectory
        )
        guard writeCGImage(finalCG, to: destURL, utType: .png) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        return makeOutputFile(url: destURL, filename: "PieChart.png")
    }

    // MARK: - 92. Zero-Extraction ZIP Archive Contents Inspector

    static func inspectZIPContents(_ file: IntentFile) throws -> String {
        let src = try materialize(file, fallbackExtension: "zip")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let zipData: Data = try SecurityScopedResourceAccess.withAccess(to: src.url) {
            try Data(contentsOf: src.url)
        }

        let entries = StudioZIPCentralDirectoryParser.parseEntries(from: zipData, maxEntries: 200)
        guard !entries.isEmpty else {
            return "No readable file entries found in \(file.filename)."
        }

        let totalUncompressed = entries.reduce(Int64(0)) { $0 + Int64($1.uncompressedSize) }
        let totalSizeStr = ByteCountFormatter.string(fromByteCount: totalUncompressed, countStyle: .file)
        let lines = entries.prefix(50).map { entry -> String in
            let sizeStr = ByteCountFormatter.string(fromByteCount: Int64(entry.uncompressedSize), countStyle: .file)
            return "• \(entry.name) (\(sizeStr))"
        }
        return "\(file.filename): \(entries.count) file(s), \(totalSizeStr) uncompressed\n\n" + lines.joined(separator: "\n")
    }

    // MARK: - 93. Stamp Signature PNG Onto PDF Page (Vector PDFKit + CGContext)

    static func stampSignatureOnPDF(
        pdfFile: IntentFile,
        signatureFile: IntentFile,
        pageNumber: Int? = nil,
        corner: String = "bottomRight"
    ) async throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let pdfSrc = try materialize(pdfFile, fallbackExtension: "pdf")
        let sigSrc = try materialize(signatureFile, fallbackExtension: "png")
        defer {
            if pdfSrc.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: pdfSrc.url) }
            if sigSrc.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: sigSrc.url) }
        }

        let stem = safeStem(from: pdfFile.filename, fallback: "document")
        let destURL = outputDir.appending(
            path: "\(stem)_signed_\(UUID().uuidString.prefix(6)).pdf",
            directoryHint: .notDirectory
        )
        let ciContext = CIContext()

        let loadedSig: CGImage? = SecurityScopedResourceAccess.withAccess(to: sigSrc.url) {
            loadOrientedCGImage(from: sigSrc.url, context: ciContext)
        }
        guard let sigCG = loadedSig else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let cornerLower = corner.lowercased()

        try SecurityScopedResourceAccess.withAccess(to: pdfSrc.url) {
            guard let doc = PDFDocument(url: pdfSrc.url), doc.pageCount > 0 else {
                throw StudioAdvancedEngineError.invalidPDF
            }

            let targetIndex: Int
            if let pageNumber {
                targetIndex = max(0, min(pageNumber - 1, doc.pageCount - 1))
            } else {
                targetIndex = doc.pageCount - 1
            }

            var defaultBox = CGRect(x: 0, y: 0, width: 612, height: 792)
            guard let pdfCtx = CGContext(destURL as CFURL, mediaBox: &defaultBox, nil) else {
                throw StudioAdvancedEngineError.exportFailed
            }

            for idx in 0..<doc.pageCount {
                try Task.checkCancellation()
                guard let page = doc.page(at: idx) else { continue }
                let bounds = page.bounds(for: .mediaBox)
                var mediaBox = CGRect(origin: .zero, size: bounds.size)
                let boxData = Data(bytes: &mediaBox, count: MemoryLayout<CGRect>.size)

                pdfCtx.beginPDFPage([kCGPDFContextMediaBox: boxData] as CFDictionary)
                pdfCtx.saveGState()
                pdfCtx.translateBy(x: -bounds.origin.x, y: -bounds.origin.y)
                page.draw(with: .mediaBox, to: pdfCtx)
                pdfCtx.restoreGState()

                if idx == targetIndex {
                    let sigW = CGFloat(sigCG.width)
                    let sigH = CGFloat(sigCG.height)
                    let maxW = min(bounds.width * 0.28, 200)
                    let maxH = min(bounds.height * 0.14, 90)
                    let scale = min(maxW / max(sigW, 1), maxH / max(sigH, 1))
                    let drawW = sigW * scale
                    let drawH = sigH * scale
                    let marginX: CGFloat = 48
                    let marginY: CGFloat = 44

                    let drawX: CGFloat
                    if cornerLower.contains("left") {
                        drawX = marginX
                    } else if cornerLower.contains("center") {
                        drawX = (bounds.width - drawW) / 2
                    } else {
                        drawX = max(marginX, bounds.width - drawW - marginX)
                    }

                    let sigRect = CGRect(x: drawX, y: marginY, width: drawW, height: drawH)
                    pdfCtx.saveGState()
                    pdfCtx.interpolationQuality = .high
                    pdfCtx.draw(sigCG, in: sigRect)
                    pdfCtx.restoreGState()
                }

                pdfCtx.endPDFPage()
            }
            pdfCtx.closePDF()
        }

        return makeOutputFile(url: destURL, filename: "\(stem)_signed.pdf")
    }

    // MARK: - 94. High-Resolution Trend Line & Area Chart PNG (CoreGraphics + CoreText)

    static func generateLineChartPNG(
        title: String,
        labels: [String],
        values: [Double]
    ) throws -> StudioOutputFile {
        let count = min(labels.count, values.count, 20)
        guard count >= 1 else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let trimmedLabels = Array(labels.prefix(count))
        let trimmedValues = Array(values.prefix(count))
        let rawMin = trimmedValues.min() ?? 0
        let rawMax = trimmedValues.max() ?? 1
        let yMin = rawMin >= 0 ? 0.0 : rawMin * 1.1
        let yMax = max(yMin + 1.0, rawMax * 1.12)
        let ySpan = max(yMax - yMin, 0.0001)

        let canvasW = 1600
        let canvasH = 1000
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: canvasW,
                  height: canvasH,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let bgColors = [
            CGColor(red: 0.99, green: 0.99, blue: 1.0, alpha: 1),
            CGColor(red: 0.95, green: 0.96, blue: 0.98, alpha: 1)
        ] as CFArray
        if let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0, 1]) {
            ctx.drawLinearGradient(bgGrad, start: CGPoint(x: 0, y: CGFloat(canvasH)), end: CGPoint(x: 0, y: 0), options: [])
        }

        let darkInk = CGColor(red: 0.11, green: 0.12, blue: 0.15, alpha: 1)
        let mutedInk = CGColor(red: 0.42, green: 0.44, blue: 0.49, alpha: 1)
        let gridStroke = CGColor(red: 0.85, green: 0.87, blue: 0.90, alpha: 0.9)
        let accentColor = CGColor(red: 0.94, green: 0.36, blue: 0.24, alpha: 1)

        let titleFont = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 42, nil)
        let displayTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Trend Chart"
            : title.trimmingCharacters(in: .whitespacesAndNewlines)
        let titleLine = CTLineCreateWithAttributedString(NSAttributedString(
            string: displayTitle,
            attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): titleFont,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): darkInk
            ]
        ))
        ctx.textPosition = CGPoint(x: 84, y: CGFloat(canvasH) - 104)
        CTLineDraw(titleLine, ctx)

        let plotLeft: CGFloat = 140
        let plotRight: CGFloat = CGFloat(canvasW) - 96
        let plotBottom: CGFloat = 150
        let plotTop: CGFloat = CGFloat(canvasH) - 180
        let plotW = plotRight - plotLeft
        let plotH = plotTop - plotBottom

        let axisFont = CTFontCreateWithName("HelveticaNeue-Medium" as CFString, 20, nil)
        let valueFont = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 21, nil)

        // Horizontal gridlines & Y-axis labels
        ctx.setStrokeColor(gridStroke)
        ctx.setLineWidth(1.5)
        for step in 0...4 {
            let frac = CGFloat(step) / 4.0
            let y = plotBottom + plotH * frac
            ctx.move(to: CGPoint(x: plotLeft, y: y))
            ctx.addLine(to: CGPoint(x: plotRight, y: y))
            ctx.strokePath()

            let tickVal = yMin + ySpan * Double(frac)
            let tickLine = CTLineCreateWithAttributedString(NSAttributedString(
                string: formatChartNumber(tickVal),
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): axisFont,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): mutedInk
                ]
            ))
            let tickBounds = CTLineGetBoundsWithOptions(tickLine, [])
            ctx.textPosition = CGPoint(x: max(24, plotLeft - tickBounds.width - 18), y: y - tickBounds.height / 2)
            CTLineDraw(tickLine, ctx)
        }

        // Compute data points
        let points: [CGPoint] = (0..<count).map { i in
            let x: CGFloat = count == 1
                ? (plotLeft + plotRight) / 2
                : plotLeft + plotW * (CGFloat(i) / CGFloat(count - 1))
            let ratio = CGFloat((trimmedValues[i] - yMin) / ySpan)
            let y = plotBottom + max(0, min(1, ratio)) * plotH
            return CGPoint(x: x, y: y)
        }

        // Translucent gradient area under the line
        if points.count >= 2 {
            ctx.saveGState()
            let areaPath = CGMutablePath()
            areaPath.move(to: CGPoint(x: points[0].x, y: plotBottom))
            for pt in points { areaPath.addLine(to: pt) }
            areaPath.addLine(to: CGPoint(x: points[points.count - 1].x, y: plotBottom))
            areaPath.closeSubpath()
            ctx.addPath(areaPath)
            ctx.clip()

            let areaColors = [
                CGColor(red: 0.94, green: 0.36, blue: 0.24, alpha: 0.28),
                CGColor(red: 0.94, green: 0.36, blue: 0.24, alpha: 0.02)
            ] as CFArray
            if let areaGrad = CGGradient(colorsSpace: colorSpace, colors: areaColors, locations: [0, 1]) {
                ctx.drawLinearGradient(
                    areaGrad,
                    start: CGPoint(x: 0, y: plotTop),
                    end: CGPoint(x: 0, y: plotBottom),
                    options: []
                )
            }
            ctx.restoreGState()

            // Crisp trend line
            ctx.saveGState()
            ctx.setStrokeColor(accentColor)
            ctx.setLineWidth(6.0)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.move(to: points[0])
            for pt in points.dropFirst() { ctx.addLine(to: pt) }
            ctx.strokePath()
            ctx.restoreGState()
        }

        // Data point markers, value labels, and X-axis category labels
        let labelStride = count > 10 ? 2 : 1
        for i in 0..<count {
            let pt = points[i]
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.fillEllipse(in: CGRect(x: pt.x - 10, y: pt.y - 10, width: 20, height: 20))
            ctx.setFillColor(accentColor)
            ctx.fillEllipse(in: CGRect(x: pt.x - 6.5, y: pt.y - 6.5, width: 13, height: 13))

            let valLine = CTLineCreateWithAttributedString(NSAttributedString(
                string: formatChartNumber(trimmedValues[i]),
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): valueFont,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): darkInk
                ]
            ))
            let valBounds = CTLineGetBoundsWithOptions(valLine, [])
            ctx.textPosition = CGPoint(x: pt.x - valBounds.width / 2, y: min(plotTop + 16, pt.y + 18))
            CTLineDraw(valLine, ctx)

            if i % labelStride == 0 || i == count - 1 {
                let lbl = String(trimmedLabels[i].prefix(12))
                let lblLine = CTLineCreateWithAttributedString(NSAttributedString(
                    string: lbl,
                    attributes: [
                        NSAttributedString.Key(kCTFontAttributeName as String): axisFont,
                        NSAttributedString.Key(kCTForegroundColorAttributeName as String): mutedInk
                    ]
                ))
                let lblBounds = CTLineGetBoundsWithOptions(lblLine, [])
                ctx.textPosition = CGPoint(x: pt.x - lblBounds.width / 2, y: plotBottom - 44)
                CTLineDraw(lblLine, ctx)
            }
        }

        guard let finalCG = ctx.makeImage() else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        let outputDir = try studioOutputDirectory()
        let destURL = outputDir.appending(
            path: "LineChart_\(UUID().uuidString.prefix(6)).png",
            directoryHint: .notDirectory
        )
        guard writeCGImage(finalCG, to: destURL, utType: .png) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        return makeOutputFile(url: destURL, filename: "LineChart.png")
    }

    // MARK: - 95. Stamp Custom Header & Footer Text Across Every PDF Page

    static func addPDFHeaderFooter(
        _ file: IntentFile,
        headerText: String?,
        footerText: String?
    ) async throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "pdf")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "document")
        let cleanHeader = headerText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanFooter = footerText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let destURL = outputDir.appending(
            path: "\(stem)_header_footer_\(UUID().uuidString.prefix(6)).pdf",
            directoryHint: .notDirectory
        )

        try SecurityScopedResourceAccess.withAccess(to: src.url) {
            guard let doc = PDFDocument(url: src.url), doc.pageCount > 0 else {
                throw StudioAdvancedEngineError.invalidPDF
            }

            var defaultBox = CGRect(x: 0, y: 0, width: 612, height: 792)
            guard let pdfCtx = CGContext(destURL as CFURL, mediaBox: &defaultBox, nil) else {
                throw StudioAdvancedEngineError.exportFailed
            }

            let font = CTFontCreateWithName("HelveticaNeue-Medium" as CFString, 9.5, nil)
            let ink = CGColor(red: 0.36, green: 0.37, blue: 0.43, alpha: 0.88)
            let attrs: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): ink
            ]

            for idx in 0..<doc.pageCount {
                try Task.checkCancellation()
                guard let page = doc.page(at: idx) else { continue }
                let bounds = page.bounds(for: .mediaBox)
                var mediaBox = CGRect(origin: .zero, size: bounds.size)
                let boxData = Data(bytes: &mediaBox, count: MemoryLayout<CGRect>.size)

                pdfCtx.beginPDFPage([kCGPDFContextMediaBox: boxData] as CFDictionary)
                pdfCtx.saveGState()
                pdfCtx.translateBy(x: -bounds.origin.x, y: -bounds.origin.y)
                page.draw(with: .mediaBox, to: pdfCtx)
                pdfCtx.restoreGState()

                if !cleanHeader.isEmpty {
                    let line = CTLineCreateWithAttributedString(NSAttributedString(string: cleanHeader, attributes: attrs))
                    let lb = CTLineGetBoundsWithOptions(line, [])
                    pdfCtx.textPosition = CGPoint(x: (bounds.width - lb.width) / 2, y: bounds.height - 26)
                    CTLineDraw(line, pdfCtx)
                }

                if !cleanFooter.isEmpty {
                    let line = CTLineCreateWithAttributedString(NSAttributedString(string: cleanFooter, attributes: attrs))
                    let lb = CTLineGetBoundsWithOptions(line, [])
                    pdfCtx.textPosition = CGPoint(x: (bounds.width - lb.width) / 2, y: 20)
                    CTLineDraw(line, pdfCtx)
                }

                pdfCtx.endPDFPage()
            }
            pdfCtx.closePDF()
        }

        return makeOutputFile(url: destURL, filename: "\(stem)_header_footer.pdf")
    }

    // MARK: - 96. GPU-Accelerated Hardcoded SRT / VTT Subtitle Burner on Video

    static func burnSubtitlesOnVideo(
        videoFile: IntentFile,
        subtitleFile: IntentFile
    ) async throws -> StudioOutputFile {
        let rawSubtitles = try readTextFile(subtitleFile)
        let cues = parseSubtitleCues(from: rawSubtitles)
        guard !cues.isEmpty else {
            throw StudioAdvancedEngineError.exportFailed
        }

        let outputDir = try studioOutputDirectory()
        let videoSrc = try materialize(videoFile, fallbackExtension: "mp4")
        defer { if videoSrc.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: videoSrc.url) } }

        let stem = safeStem(from: videoFile.filename, fallback: "video")
        let destURL = outputDir.appending(
            path: "\(stem)_subtitled_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        final class SubtitleOverlayCache: @unchecked Sendable {
            private let lock = NSLock()
            private var cachedIndex: Int = -1
            private var cachedImage: CIImage?
            let cues: [(start: Double, end: Double, text: String)]
            let renderWidth: Int
            let renderHeight: Int

            init(cues: [(start: Double, end: Double, text: String)], width: Int, height: Int) {
                self.cues = cues
                self.renderWidth = width
                self.renderHeight = height
            }

            func overlay(at seconds: Double) -> CIImage? {
                guard let idx = cues.firstIndex(where: { seconds >= $0.start && seconds <= $0.end }) else {
                    return nil
                }
                lock.lock()
                defer { lock.unlock() }
                if cachedIndex == idx, let existing = cachedImage {
                    return existing
                }
                let rendered = StudioAdvancedEngines.renderSubtitleOverlayCI(
                    text: cues[idx].text,
                    width: renderWidth,
                    height: renderHeight
                )
                cachedIndex = idx
                cachedImage = rendered
                return rendered
            }
        }

        try await SecurityScopedResourceAccess.withAccess(to: videoSrc.url) {
            let asset = AVURLAsset(url: videoSrc.url)
            guard let vTrack = try await asset.loadTracks(withMediaType: .video).first else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }

            let naturalSize = try await vTrack.load(.naturalSize)
            let transform = try await vTrack.load(.preferredTransform)
            let transformed = naturalSize.applying(transform)
            let renderW = max(2, Int(abs(transformed.width).rounded()))
            let renderH = max(2, Int(abs(transformed.height).rounded()))
            let cache = SubtitleOverlayCache(cues: cues, width: renderW, height: renderH)

            let videoComp = try await makeFilteredVideoComposition(for: asset) { request in
                let source = request.sourceImage
                let t = CMTimeGetSeconds(request.compositionTime)
                if let overlay = cache.overlay(at: t) {
                    let scaleX = source.extent.width / max(overlay.extent.width, 1)
                    let scaleY = source.extent.height / max(overlay.extent.height, 1)
                    let fitted = overlay
                        .transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
                        .transformed(by: CGAffineTransform(translationX: source.extent.minX, y: source.extent.minY))
                    return fitted.composited(over: source).cropped(to: source.extent)
                }
                return source
            }

            guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            exporter.videoComposition = videoComp
            exporter.shouldOptimizeForNetworkUse = true
            try await exporter.export(to: destURL, as: .mp4)
        }

        return makeOutputFile(url: destURL, filename: "\(stem)_subtitled.mp4")
    }

    private static func parseSubtitleCues(from raw: String) -> [(start: Double, end: Double, text: String)] {
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let blocks = normalized.components(separatedBy: "\n\n")
        var cues: [(start: Double, end: Double, text: String)] = []

        func parseTimestamp(_ rawTS: String) -> Double? {
            let cleaned = rawTS.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: ",", with: ".")
                .components(separatedBy: " ").first ?? ""
            let parts = cleaned.split(separator: ":").compactMap { Double($0) }
            if parts.count == 3 {
                return parts[0] * 3600 + parts[1] * 60 + parts[2]
            } else if parts.count == 2 {
                return parts[0] * 60 + parts[1]
            }
            return nil
        }

        for block in blocks {
            let lines = block.split(separator: "\n", omittingEmptySubsequences: true)
                .map { String($0).trimmingCharacters(in: .whitespaces) }
            guard let arrowIdx = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let timeParts = lines[arrowIdx].components(separatedBy: "-->")
            guard timeParts.count >= 2,
                  let start = parseTimestamp(timeParts[0]),
                  let end = parseTimestamp(timeParts[1]),
                  end > start else {
                continue
            }
            let rawLines = lines[(arrowIdx + 1)...].joined(separator: "\n")
            let textLines = rawLines
                .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !textLines.isEmpty {
                cues.append((start, end, textLines))
            }
        }
        return cues
    }

    private static func renderSubtitleOverlayCI(text: String, width: Int, height: Int) -> CIImage? {
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }

        let w = CGFloat(width)
        let h = CGFloat(height)
        let fontSize = max(22, min(w, h) * 0.044)
        let font = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, fontSize, nil)
        var alignment = CTTextAlignment.center
        var lineSpacing: CGFloat = fontSize * 0.22
        let paraStyle = withUnsafePointer(to: &alignment) { alignPtr in
            withUnsafePointer(to: &lineSpacing) { spacePtr in
                let settings = [
                    CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: alignPtr),
                    CTParagraphStyleSetting(spec: .lineSpacingAdjustment, valueSize: MemoryLayout<CGFloat>.size, value: spacePtr)
                ]
                return CTParagraphStyleCreate(settings, settings.count)
            }
        }

        let attrStr = NSAttributedString(
            string: text,
            attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 1, green: 1, blue: 1, alpha: 0.96),
                NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paraStyle
            ]
        )

        let maxTextW = w * 0.84
        let framesetter = CTFramesetterCreateWithAttributedString(attrStr)
        let fit = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter,
            CFRange(location: 0, length: 0),
            nil,
            CGSize(width: maxTextW, height: h * 0.28),
            nil
        )
        let padX = fontSize * 0.65
        let padY = fontSize * 0.36
        let boxW = min(w * 0.90, fit.width + padX * 2)
        let boxH = fit.height + padY * 2
        let boxX = (w - boxW) / 2
        let boxY = max(28, h * 0.055)
        let boxRect = CGRect(x: boxX, y: boxY, width: boxW, height: boxH)

        ctx.setFillColor(CGColor(red: 0.05, green: 0.05, blue: 0.07, alpha: 0.68))
        ctx.addPath(CGPath(roundedRect: boxRect, cornerWidth: min(20, boxH * 0.28), cornerHeight: min(20, boxH * 0.28), transform: nil))
        ctx.fillPath()

        let textRect = CGRect(x: boxX + padX, y: boxY + padY * 0.85, width: boxW - padX * 2, height: fit.height + 6)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), CGPath(rect: textRect, transform: nil), nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -1.5), blur: 4, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.65))
        CTFrameDraw(frame, ctx)
        ctx.restoreGState()

        guard let cg = ctx.makeImage() else { return nil }
        return CIImage(cgImage: cg)
    }

    // MARK: - 97. Clean Vector Invoice / Quote / Estimate PDF Generator (CoreGraphics + CoreText)

    static func createInvoicePDF(
        invoiceTitle: String,
        issuer: String?,
        client: String?,
        itemNames: [String],
        itemAmounts: [Double],
        currency: String = "KRW",
        notes: String? = nil
    ) throws -> StudioOutputFile {
        let count = min(itemNames.count, itemAmounts.count)
        guard count >= 1 else {
            throw StudioAdvancedEngineError.exportFailed
        }

        let outputDir = try studioOutputDirectory()
        let displayTitle = invoiceTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "INVOICE"
            : invoiceTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let safeName = String(displayTitle.replacingOccurrences(of: "/", with: "-").prefix(40))
        let destURL = outputDir.appending(
            path: "\(safeName)_\(UUID().uuidString.prefix(6)).pdf",
            directoryHint: .notDirectory
        )

        var mediaBox = CGRect(x: 0, y: 0, width: 595, height: 842) // A4
        guard let pdfCtx = CGContext(destURL as CFURL, mediaBox: &mediaBox, nil) else {
            throw StudioAdvancedEngineError.exportFailed
        }

        let boxData = Data(bytes: &mediaBox, count: MemoryLayout<CGRect>.size)
        pdfCtx.beginPDFPage([kCGPDFContextMediaBox: boxData] as CFDictionary)

        let w = mediaBox.width
        let h = mediaBox.height
        let margin: CGFloat = 48
        let accent = CGColor(red: 0.94, green: 0.36, blue: 0.24, alpha: 1)
        let darkInk = CGColor(red: 0.10, green: 0.11, blue: 0.14, alpha: 1)
        let mutedInk = CGColor(red: 0.44, green: 0.45, blue: 0.50, alpha: 1)
        let dividerColor = CGColor(red: 0.87, green: 0.88, blue: 0.91, alpha: 1)

        // Top accent stripe
        pdfCtx.setFillColor(accent)
        pdfCtx.fill(CGRect(x: 0, y: h - 10, width: w, height: 10))

        func drawSingleLine(_ str: String, fontName: String, size: CGFloat, color: CGColor, x: CGFloat, y: CGFloat, rightAlignTo: CGFloat? = nil) {
            let font = CTFontCreateWithName(fontName as CFString, size, nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(
                string: str,
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): font,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
                ]
            ))
            let bounds = CTLineGetBoundsWithOptions(line, [])
            let drawX = rightAlignTo.map { $0 - bounds.width } ?? x
            pdfCtx.textPosition = CGPoint(x: drawX, y: y)
            CTLineDraw(line, pdfCtx)
        }

        func formatCurrency(_ amount: Double) -> String {
            let code = currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            formatter.maximumFractionDigits = (code == "KRW" || code == "JPY") ? 0 : 2
            let num = formatter.string(from: NSNumber(value: amount)) ?? String(format: "%.0f", amount)
            switch code {
            case "KRW", "₩": return "₩\(num)"
            case "USD", "$": return "$\(num)"
            case "EUR", "€": return "€\(num)"
            case "JPY", "¥": return "¥\(num)"
            default: return "\(num) \(code)"
            }
        }

        // Header title & date
        let dateFmt = DateFormatter()
        dateFmt.dateStyle = .medium
        let dateStr = dateFmt.string(from: .now)
        drawSingleLine(displayTitle, fontName: "HelveticaNeue-Bold", size: 28, color: darkInk, x: margin, y: h - 78)
        drawSingleLine(dateStr, fontName: "HelveticaNeue-Medium", size: 11, color: mutedInk, x: margin, y: h - 70, rightAlignTo: w - margin)

        // From / Bill To columns
        var cursorY = h - 134
        if let issuer, !issuer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            drawSingleLine("FROM", fontName: "HelveticaNeue-Bold", size: 9, color: mutedInk, x: margin, y: cursorY)
            drawSingleLine(issuer.trimmingCharacters(in: .whitespacesAndNewlines), fontName: "HelveticaNeue-Medium", size: 12, color: darkInk, x: margin, y: cursorY - 18)
        }
        if let client, !client.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            drawSingleLine("BILL TO", fontName: "HelveticaNeue-Bold", size: 9, color: mutedInk, x: w * 0.52, y: cursorY)
            drawSingleLine(client.trimmingCharacters(in: .whitespacesAndNewlines), fontName: "HelveticaNeue-Medium", size: 12, color: darkInk, x: w * 0.52, y: cursorY - 18)
        }

        // Table Header
        cursorY = h - 208
        let tableW = w - margin * 2
        pdfCtx.setFillColor(CGColor(red: 0.95, green: 0.96, blue: 0.98, alpha: 1))
        pdfCtx.addPath(CGPath(roundedRect: CGRect(x: margin, y: cursorY - 8, width: tableW, height: 30), cornerWidth: 6, cornerHeight: 6, transform: nil))
        pdfCtx.fillPath()
        drawSingleLine("ITEM / DESCRIPTION", fontName: "HelveticaNeue-Bold", size: 10, color: mutedInk, x: margin + 12, y: cursorY + 3)
        drawSingleLine("AMOUNT", fontName: "HelveticaNeue-Bold", size: 10, color: mutedInk, x: margin, y: cursorY + 3, rightAlignTo: w - margin - 12)

        cursorY -= 36
        var totalAmount = 0.0
        for i in 0..<min(count, 18) {
            let name = itemNames[i].trimmingCharacters(in: .whitespacesAndNewlines)
            let amt = itemAmounts[i]
            totalAmount += amt

            if i % 2 == 1 {
                pdfCtx.setFillColor(CGColor(red: 0.985, green: 0.987, blue: 0.992, alpha: 1))
                pdfCtx.fill(CGRect(x: margin, y: cursorY - 8, width: tableW, height: 28))
            }
            drawSingleLine(String(name.prefix(52)), fontName: "HelveticaNeue", size: 11.5, color: darkInk, x: margin + 12, y: cursorY + 2)
            drawSingleLine(formatCurrency(amt), fontName: "HelveticaNeue-Medium", size: 11.5, color: darkInk, x: margin, y: cursorY + 2, rightAlignTo: w - margin - 12)

            pdfCtx.setStrokeColor(dividerColor)
            pdfCtx.setLineWidth(0.75)
            pdfCtx.move(to: CGPoint(x: margin, y: cursorY - 8))
            pdfCtx.addLine(to: CGPoint(x: w - margin, y: cursorY - 8))
            pdfCtx.strokePath()
            cursorY -= 30
        }

        // Total Summary Box
        cursorY -= 16
        let totalBoxW: CGFloat = 240
        let totalBoxRect = CGRect(x: w - margin - totalBoxW, y: cursorY - 12, width: totalBoxW, height: 42)
        pdfCtx.setFillColor(CGColor(red: 0.11, green: 0.12, blue: 0.16, alpha: 1))
        pdfCtx.addPath(CGPath(roundedRect: totalBoxRect, cornerWidth: 8, cornerHeight: 8, transform: nil))
        pdfCtx.fillPath()
        drawSingleLine("TOTAL", fontName: "HelveticaNeue-Bold", size: 11, color: CGColor(red: 1, green: 1, blue: 1, alpha: 0.78), x: totalBoxRect.minX + 16, y: cursorY + 4)
        drawSingleLine(formatCurrency(totalAmount), fontName: "HelveticaNeue-Bold", size: 15, color: CGColor(red: 1, green: 1, blue: 1, alpha: 1), x: totalBoxRect.minX, y: cursorY + 2, rightAlignTo: totalBoxRect.maxX - 16)

        if let notes, !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let noteY = max(72, cursorY - 76)
            drawSingleLine("NOTES", fontName: "HelveticaNeue-Bold", size: 9.5, color: mutedInk, x: margin, y: noteY + 18)
            drawSingleLine(String(notes.trimmingCharacters(in: .whitespacesAndNewlines).prefix(92)), fontName: "HelveticaNeue", size: 10.5, color: darkInk, x: margin, y: noteY)
        }

        pdfCtx.endPDFPage()
        pdfCtx.closePDF()
        return makeOutputFile(url: destURL, filename: "\(safeName).pdf")
    }

    // MARK: - 98. Deterministic Line-by-Line Text / Code / Config Diff Comparator

    static func compareTextDocuments(_ firstFile: IntentFile, _ secondFile: IntentFile) throws -> String {
        let firstText = try readTextFile(firstFile)
        let secondText = try readTextFile(secondFile)

        let firstLines = firstText.components(separatedBy: .newlines)
        let secondLines = secondText.components(separatedBy: .newlines)
        let diff = secondLines.difference(from: firstLines)

        var removedCount = 0
        var addedCount = 0
        var changeLines: [String] = []

        for change in diff {
            switch change {
            case let .remove(offset, element, _):
                removedCount += 1
                if changeLines.count < 120 {
                    changeLines.append("- L\(offset + 1): \(element)")
                }
            case let .insert(offset, element, _):
                addedCount += 1
                if changeLines.count < 120 {
                    changeLines.append("+ L\(offset + 1): \(element)")
                }
            }
        }

        if removedCount == 0 && addedCount == 0 {
            return "\(firstFile.filename) and \(secondFile.filename) are identical (\(firstLines.count) lines)."
        }

        let header = "Diff: \(firstFile.filename) → \(secondFile.filename)\nAdded: +\(addedCount) line(s), Removed: -\(removedCount) line(s)"
        return header + "\n\n" + changeLines.joined(separator: "\n")
    }

    // MARK: - 99. Reverse Video Playback MP4 (AVAssetImageGenerator + AVAssetWriter)

    static func reverseVideo(_ file: IntentFile) async throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let destURL = outputDir.appending(
            path: "\(stem)_reversed_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        let frames: [CGImage] = try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            let duration = try await asset.load(.duration)
            let totalSec = CMTimeGetSeconds(duration)
            guard totalSec.isFinite, totalSec > 0.15 else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }

            let clippedSec = min(totalSec, 10.0)
            let fps = 24.0
            let sampleCount = max(6, min(Int((clippedSec * fps).rounded()), 240))
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.requestedTimeToleranceBefore = CMTime(seconds: 0.03, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 0.03, preferredTimescale: 600)
            generator.maximumSize = CGSize(width: 1280, height: 1280)

            var collected: [CGImage] = []
            for i in 0..<sampleCount {
                try Task.checkCancellation()
                let t = clippedSec * (Double(i) / Double(max(1, sampleCount - 1)))
                let cmTime = CMTime(seconds: t, preferredTimescale: 600)
                if let res = try? await generator.image(at: cmTime) {
                    collected.append(res.image)
                }
            }
            return collected
        }

        guard frames.count >= 2 else {
            throw StudioAdvancedEngineError.noVideoTrackFound
        }

        let evenW = max(2, (frames[0].width / 2) * 2)
        let evenH = max(2, (frames[0].height / 2) * 2)
        let videoSize = CGSize(width: evenW, height: evenH)

        let writer = try AVAssetWriter(outputURL: destURL, fileType: .mp4)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: evenW,
            AVVideoHeightKey: evenH
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
                kCVPixelBufferWidthKey as String: evenW,
                kCVPixelBufferHeightKey as String: evenH
            ]
        )
        guard writer.canAdd(input) else { throw StudioAdvancedEngineError.exportFailed }
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        let fps: Int32 = 24
        for (idx, cgImage) in frames.reversed().enumerated() {
            try Task.checkCancellation()
            guard let pb = makeLetterboxedPixelBuffer(from: cgImage, canvasSize: videoSize) else { continue }
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(5))
            }
            adaptor.append(pb, withPresentationTime: CMTime(value: Int64(idx), timescale: fps))
        }

        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw StudioAdvancedEngineError.exportFailed
        }
        return makeOutputFile(url: destURL, filename: "\(stem)_reversed.mp4")
    }

    // MARK: - 100. Photo-to-Sketch / Coloring Page Line-Art PNG (CoreImage GPU)

    static func createColoringPageLineArt(_ files: [IntentFile]) async throws -> [StudioOutputFile] {
        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext()
        var outputs: [StudioOutputFile] = []

        for file in files {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let stem = safeStem(from: file.filename, fallback: "sketch")
            let destURL = outputDir.appending(
                path: "\(stem)_sketch_\(UUID().uuidString.prefix(6)).png",
                directoryHint: .notDirectory
            )

            let ok: Bool = SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let cgImage = loadOrientedCGImage(from: src.url, context: ciContext) else { return false }
                let baseCI = CIImage(cgImage: cgImage)
                let extent = baseCI.extent

                guard let monoFilter = CIFilter(name: "CIPhotoEffectNoir"),
                      let invertFilter = CIFilter(name: "CIColorInvert"),
                      let blurFilter = CIFilter(name: "CIGaussianBlur"),
                      let dodgeFilter = CIFilter(name: "CIColorDodgeBlendMode") else {
                    return false
                }

                monoFilter.setValue(baseCI, forKey: kCIInputImageKey)
                guard let grayCI = monoFilter.outputImage else { return false }

                invertFilter.setValue(grayCI, forKey: kCIInputImageKey)
                guard let invertedCI = invertFilter.outputImage else { return false }

                let blurRadius = max(4.0, min(extent.width, extent.height) * 0.008)
                blurFilter.setValue(invertedCI.clampedToExtent(), forKey: kCIInputImageKey)
                blurFilter.setValue(blurRadius, forKey: kCIInputRadiusKey)
                guard let blurredCI = blurFilter.outputImage?.cropped(to: extent) else { return false }

                dodgeFilter.setValue(blurredCI, forKey: kCIInputImageKey)
                dodgeFilter.setValue(grayCI, forKey: kCIInputBackgroundImageKey)
                var lineArtCI = (dodgeFilter.outputImage ?? grayCI).cropped(to: extent)

                if let controls = CIFilter(name: "CIColorControls") {
                    controls.setValue(lineArtCI, forKey: kCIInputImageKey)
                    controls.setValue(1.35, forKey: kCIInputContrastKey)
                    controls.setValue(0.05, forKey: kCIInputBrightnessKey)
                    controls.setValue(0.0, forKey: kCIInputSaturationKey)
                    if let out = controls.outputImage { lineArtCI = out.cropped(to: extent) }
                }

                guard let resultCG = ciContext.createCGImage(lineArtCI, from: extent) else { return false }
                return writeCGImage(resultCG, to: destURL, utType: .png)
            }

            if ok {
                outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_sketch.png"))
            }
        }

        if outputs.isEmpty { throw StudioAdvancedEngineError.imageProcessingFailed }
        return outputs
    }

    // MARK: - 101. Printable Styled Vector Checklist / To-Do PDF (CoreGraphics + CoreText)

    static func createChecklistPDF(
        title: String,
        items: [String],
        subtitle: String? = nil
    ) throws -> StudioOutputFile {
        let cleanedItems = items
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !cleanedItems.isEmpty else {
            throw StudioAdvancedEngineError.exportFailed
        }

        let outputDir = try studioOutputDirectory()
        let displayTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Checklist"
            : title.trimmingCharacters(in: .whitespacesAndNewlines)
        let safeStem = String(displayTitle.replacingOccurrences(of: "/", with: "-").prefix(44))
        let destURL = outputDir.appending(
            path: "\(safeStem)_\(UUID().uuidString.prefix(6)).pdf",
            directoryHint: .notDirectory
        )

        var mediaBox = CGRect(x: 0, y: 0, width: 595, height: 842) // A4
        guard let pdfCtx = CGContext(destURL as CFURL, mediaBox: &mediaBox, nil) else {
            throw StudioAdvancedEngineError.exportFailed
        }

        let w = mediaBox.width
        let h = mediaBox.height
        let margin: CGFloat = 48
        let rowH: CGFloat = 34
        let accent = CGColor(red: 0.94, green: 0.36, blue: 0.24, alpha: 1)
        let darkInk = CGColor(red: 0.10, green: 0.11, blue: 0.14, alpha: 1)
        let mutedInk = CGColor(red: 0.45, green: 0.46, blue: 0.51, alpha: 1)
        let borderInk = CGColor(red: 0.72, green: 0.74, blue: 0.79, alpha: 1)

        func drawLine(_ str: String, fontName: String, size: CGFloat, color: CGColor, x: CGFloat, y: CGFloat) {
            let font = CTFontCreateWithName(fontName as CFString, size, nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(
                string: str,
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): font,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
                ]
            ))
            pdfCtx.textPosition = CGPoint(x: x, y: y)
            CTLineDraw(line, pdfCtx)
        }

        let firstPageCap = 18
        let nextPageCap = 20
        var index = 0
        var pageNum = 1

        while index < cleanedItems.count {
            var box = mediaBox
            let boxData = Data(bytes: &box, count: MemoryLayout<CGRect>.size)
            pdfCtx.beginPDFPage([kCGPDFContextMediaBox: boxData] as CFDictionary)

            pdfCtx.setFillColor(accent)
            pdfCtx.fill(CGRect(x: 0, y: h - 8, width: w, height: 8))

            var cursorY: CGFloat
            if pageNum == 1 {
                drawLine(displayTitle, fontName: "HelveticaNeue-Bold", size: 24, color: darkInk, x: margin, y: h - 68)
                if let subtitle, !subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    drawLine(subtitle.trimmingCharacters(in: .whitespacesAndNewlines), fontName: "HelveticaNeue", size: 11.5, color: mutedInk, x: margin, y: h - 90)
                    cursorY = h - 134
                } else {
                    cursorY = h - 114
                }
            } else {
                drawLine("\(displayTitle) (Page \(pageNum))", fontName: "HelveticaNeue-Bold", size: 16, color: mutedInk, x: margin, y: h - 54)
                cursorY = h - 94
            }

            let cap = (pageNum == 1) ? firstPageCap : nextPageCap
            let endIdx = min(cleanedItems.count, index + cap)
            for rowOffset in 0..<(endIdx - index) {
                let itemText = cleanedItems[index + rowOffset]
                let rowRect = CGRect(x: margin, y: cursorY - 9, width: w - margin * 2, height: rowH - 2)
                if rowOffset % 2 == 0 {
                    pdfCtx.setFillColor(CGColor(red: 0.975, green: 0.978, blue: 0.986, alpha: 1))
                    pdfCtx.addPath(CGPath(roundedRect: rowRect, cornerWidth: 6, cornerHeight: 6, transform: nil))
                    pdfCtx.fillPath()
                }

                // Crisp vector rounded checkbox
                let checkRect = CGRect(x: margin + 12, y: cursorY - 1, width: 15, height: 15)
                pdfCtx.setStrokeColor(borderInk)
                pdfCtx.setLineWidth(1.4)
                pdfCtx.addPath(CGPath(roundedRect: checkRect, cornerWidth: 3.5, cornerHeight: 3.5, transform: nil))
                pdfCtx.strokePath()

                drawLine(String(itemText.prefix(74)), fontName: "HelveticaNeue", size: 12, color: darkInk, x: margin + 38, y: cursorY + 2)
                cursorY -= rowH
            }

            drawLine("Page \(pageNum) · \(cleanedItems.count) items", fontName: "HelveticaNeue", size: 9, color: mutedInk, x: margin, y: 24)
            pdfCtx.endPDFPage()

            index = endIdx
            pageNum += 1
        }

        pdfCtx.closePDF()
        return makeOutputFile(url: destURL, filename: "\(safeStem).pdf")
    }

    // MARK: - 102. Seamless Audio Loop (2x–10x Repeat via AVMutableComposition)

    static func loopAudio(
        _ file: IntentFile,
        repeatCount: Int = 3
    ) async throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "audio")
        let count = max(2, min(repeatCount, 10))
        let destURL = outputDir.appending(
            path: "\(stem)_loop\(count)x_\(UUID().uuidString.prefix(6)).m4a",
            directoryHint: .notDirectory
        )

        try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            let duration = try await asset.load(.duration)
            let totalSec = CMTimeGetSeconds(duration)
            guard totalSec.isFinite, totalSec > 0.1,
                  let aTrack = try await asset.loadTracks(withMediaType: .audio).first else {
                throw StudioAdvancedEngineError.noAudioTrackFound
            }

            let comp = AVMutableComposition()
            guard let ca = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                throw StudioAdvancedEngineError.exportFailed
            }

            let range = CMTimeRange(start: .zero, duration: duration)
            var cursor = CMTime.zero
            for _ in 0..<count {
                try Task.checkCancellation()
                try ca.insertTimeRange(range, of: aTrack, at: cursor)
                cursor = CMTimeAdd(cursor, duration)
            }

            guard let exporter = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetAppleM4A) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            try await exporter.export(to: destURL, as: .m4a)
        }

        return makeOutputFile(url: destURL, filename: "\(stem)_loop\(count)x.m4a")
    }

    // MARK: - 103. Portrait Background Blur / Bokeh Depth Effect (Vision Subject Cutout + CoreImage)

    static func blurImageBackground(
        _ files: [IntentFile],
        blurRadius: Double = 22.0
    ) async throws -> [StudioOutputFile] {
        let outputDir = try studioOutputDirectory()
        let cutoutIntent = RemoveImageBackgroundIntent()
        cutoutIntent.inputFiles = files
        cutoutIntent.cropToSubject = false
        let cutoutResult = try await cutoutIntent.perform()
        let cutouts = cutoutResult.value ?? []
        guard !cutouts.isEmpty else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let ciContext = CIContext()
        let clampedRadius = max(6.0, min(blurRadius, 60.0))
        var outputs: [StudioOutputFile] = []

        for (origFile, cutFile) in zip(files, cutouts) {
            try Task.checkCancellation()
            let origSrc = try materialize(origFile, fallbackExtension: "jpg")
            let cutSrc = try materialize(cutFile, fallbackExtension: "png")
            defer {
                if origSrc.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: origSrc.url) }
                if cutSrc.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: cutSrc.url) }
            }

            let stem = safeStem(from: origFile.filename, fallback: "portrait")
            let destURL = outputDir.appending(
                path: "\(stem)_bokeh_\(UUID().uuidString.prefix(6)).jpg",
                directoryHint: .notDirectory
            )

            let ok: Bool = SecurityScopedResourceAccess.withAccess(to: origSrc.url) {
                SecurityScopedResourceAccess.withAccess(to: cutSrc.url) {
                    guard let origCG = loadOrientedCGImage(from: origSrc.url, context: ciContext),
                          let fgCG = loadOrientedCGImage(from: cutSrc.url, context: ciContext) else {
                        return false
                    }
                    let bgCI = CIImage(cgImage: origCG)
                    let fgCI = CIImage(cgImage: fgCG)
                    let extent = bgCI.extent

                    let blurredBG: CIImage
                    if let blur = CIFilter(name: "CIGaussianBlur") {
                        blur.setValue(bgCI.clampedToExtent(), forKey: kCIInputImageKey)
                        blur.setValue(clampedRadius, forKey: kCIInputRadiusKey)
                        blurredBG = (blur.outputImage ?? bgCI).cropped(to: extent)
                    } else {
                        blurredBG = bgCI
                    }

                    let scaleX = extent.width / max(fgCI.extent.width, 1)
                    let scaleY = extent.height / max(fgCI.extent.height, 1)
                    let alignedFG = fgCI.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
                    let composited = alignedFG.composited(over: blurredBG).cropped(to: extent)

                    guard let finalCG = ciContext.createCGImage(composited, from: extent) else { return false }
                    return writeCGImage(finalCG, to: destURL, utType: .jpeg)
                }
            }

            if ok {
                outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_bokeh.jpg"))
            }
        }

        if outputs.isEmpty { throw StudioAdvancedEngineError.imageProcessingFailed }
        return outputs
    }

    // MARK: - 104. Printable Study Flashcards PDF (2x4 Cut-Out Q&A Cards per A4 Page)

    static func createFlashcardsPDF(
        title: String,
        questions: [String],
        answers: [String]
    ) throws -> StudioOutputFile {
        let count = min(questions.count, answers.count)
        guard count >= 1 else {
            throw StudioAdvancedEngineError.exportFailed
        }

        let outputDir = try studioOutputDirectory()
        let displayTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Study Flashcards"
            : title.trimmingCharacters(in: .whitespacesAndNewlines)
        let safeStem = String(displayTitle.replacingOccurrences(of: "/", with: "-").prefix(42))
        let destURL = outputDir.appending(
            path: "\(safeStem)_\(UUID().uuidString.prefix(6)).pdf",
            directoryHint: .notDirectory
        )

        var mediaBox = CGRect(x: 0, y: 0, width: 595, height: 842) // A4
        guard let pdfCtx = CGContext(destURL as CFURL, mediaBox: &mediaBox, nil) else {
            throw StudioAdvancedEngineError.exportFailed
        }

        let w = mediaBox.width
        let h = mediaBox.height
        let marginX: CGFloat = 34
        let marginTop: CGFloat = 62
        let marginBottom: CGFloat = 38
        let gap: CGFloat = 14
        let cols = 2
        let rows = 4
        let perPage = cols * rows
        let cardW = (w - marginX * 2 - gap) / CGFloat(cols)
        let cardH = (h - marginTop - marginBottom - gap * CGFloat(rows - 1)) / CGFloat(rows)

        let titleFont = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 15, nil)
        let badgeFont = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 9, nil)
        let qFont = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 11.5, nil)
        let aFont = CTFontCreateWithName("HelveticaNeue" as CFString, 10.5, nil)
        let accent = CGColor(red: 0.94, green: 0.36, blue: 0.24, alpha: 1)
        let darkInk = CGColor(red: 0.11, green: 0.12, blue: 0.15, alpha: 1)
        let mutedInk = CGColor(red: 0.36, green: 0.38, blue: 0.44, alpha: 1)
        let dashStroke = CGColor(red: 0.76, green: 0.78, blue: 0.82, alpha: 1)

        var startIdx = 0
        var pageNum = 1
        while startIdx < count {
            var box = mediaBox
            let boxData = Data(bytes: &box, count: MemoryLayout<CGRect>.size)
            pdfCtx.beginPDFPage([kCGPDFContextMediaBox: boxData] as CFDictionary)

            let hdrLine = CTLineCreateWithAttributedString(NSAttributedString(
                string: "\(displayTitle)  ·  Page \(pageNum)",
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): titleFont,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): darkInk
                ]
            ))
            pdfCtx.textPosition = CGPoint(x: marginX, y: h - 40)
            CTLineDraw(hdrLine, pdfCtx)

            let endIdx = min(count, startIdx + perPage)
            for local in 0..<(endIdx - startIdx) {
                let globalIdx = startIdx + local
                let col = local % cols
                let rowFromTop = local / cols
                let x = marginX + CGFloat(col) * (cardW + gap)
                let y = h - marginTop - CGFloat(rowFromTop + 1) * cardH - CGFloat(rowFromTop) * gap
                let cardRect = CGRect(x: x, y: y, width: cardW, height: cardH)

                // Soft card fill + dashed cut-out guide border
                pdfCtx.saveGState()
                let cardPath = CGPath(roundedRect: cardRect, cornerWidth: 10, cornerHeight: 10, transform: nil)
                pdfCtx.setFillColor(CGColor(red: 0.99, green: 0.99, blue: 0.996, alpha: 1))
                pdfCtx.addPath(cardPath)
                pdfCtx.fillPath()
                pdfCtx.setStrokeColor(dashStroke)
                pdfCtx.setLineWidth(1.0)
                pdfCtx.setLineDash(phase: 0, lengths: [4, 3])
                pdfCtx.addPath(cardPath)
                pdfCtx.strokePath()
                pdfCtx.restoreGState()

                // Card number badge
                let badgeLine = CTLineCreateWithAttributedString(NSAttributedString(
                    string: "CARD #\(globalIdx + 1)",
                    attributes: [
                        NSAttributedString.Key(kCTFontAttributeName as String): badgeFont,
                        NSAttributedString.Key(kCTForegroundColorAttributeName as String): accent
                    ]
                ))
                pdfCtx.textPosition = CGPoint(x: x + 14, y: cardRect.maxY - 22)
                CTLineDraw(badgeLine, pdfCtx)

                // Question text in upper half
                let qText = NSAttributedString(
                    string: "Q: \(questions[globalIdx].trimmingCharacters(in: .whitespacesAndNewlines))",
                    attributes: [
                        NSAttributedString.Key(kCTFontAttributeName as String): qFont,
                        NSAttributedString.Key(kCTForegroundColorAttributeName as String): darkInk
                    ]
                )
                let qRect = CGRect(x: x + 14, y: cardRect.midY + 4, width: cardW - 28, height: cardH * 0.44 - 16)
                let qFrame = CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(qText), CFRange(location: 0, length: 0), CGPath(rect: qRect, transform: nil), nil)
                CTFrameDraw(qFrame, pdfCtx)

                // Subtle divider between Q and A
                pdfCtx.setStrokeColor(CGColor(red: 0.90, green: 0.91, blue: 0.94, alpha: 1))
                pdfCtx.setLineWidth(0.75)
                pdfCtx.move(to: CGPoint(x: x + 14, y: cardRect.midY - 2))
                pdfCtx.addLine(to: CGPoint(x: cardRect.maxX - 14, y: cardRect.midY - 2))
                pdfCtx.strokePath()

                // Answer text in lower half
                let aText = NSAttributedString(
                    string: "A: \(answers[globalIdx].trimmingCharacters(in: .whitespacesAndNewlines))",
                    attributes: [
                        NSAttributedString.Key(kCTFontAttributeName as String): aFont,
                        NSAttributedString.Key(kCTForegroundColorAttributeName as String): mutedInk
                    ]
                )
                let aRect = CGRect(x: x + 14, y: y + 10, width: cardW - 28, height: cardH * 0.44 - 14)
                let aFrame = CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(aText), CFRange(location: 0, length: 0), CGPath(rect: aRect, transform: nil), nil)
                CTFrameDraw(aFrame, pdfCtx)
            }

            pdfCtx.endPDFPage()
            startIdx = endIdx
            pageNum += 1
        }

        pdfCtx.closePDF()
        return makeOutputFile(url: destURL, filename: "\(safeStem).pdf")
    }

    // MARK: - 105. AI-Scored Video Highlight Clip Extractor (Vision Aesthetics + Lossless Trim)

    static func extractVideoHighlightClip(
        _ file: IntentFile,
        clipDurationSeconds: Double = 10.0
    ) async throws -> (output: StudioOutputFile, startSec: Double, endSec: Double) {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let destURL = outputDir.appending(
            path: "\(stem)_highlight_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        let (bestStart, bestEnd): (Double, Double) = try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            let duration = try await asset.load(.duration)
            let totalSec = CMTimeGetSeconds(duration)
            guard totalSec.isFinite, totalSec > 0.5,
                  !(try await asset.loadTracks(withMediaType: .video)).isEmpty else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }

            let targetLen = max(3.0, min(clipDurationSeconds, min(30.0, totalSec)))
            let sampleCount = min(8, max(3, Int(totalSec / 3.0)))
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 640, height: 640)

            var bestTime = totalSec * 0.35
            var bestScore: Float = -Float.greatestFiniteMagnitude

            for idx in 0..<sampleCount {
                try Task.checkCancellation()
                let frac = (Double(idx) + 0.5) / Double(sampleCount)
                let sampleSec = totalSec * frac
                if let frame = try? await generator.image(at: CMTime(seconds: sampleSec, preferredTimescale: 600)) {
                    let req = CalculateImageAestheticsScoresRequest()
                    if let obs = try? await req.perform(on: frame.image), !obs.isUtility {
                        if obs.overallScore > bestScore {
                            bestScore = obs.overallScore
                            bestTime = sampleSec
                        }
                    }
                }
            }

            let startSec = max(0, min(bestTime - targetLen / 2.0, totalSec - targetLen))
            let endSec = min(totalSec, startSec + targetLen)
            let range = CMTimeRange(
                start: CMTime(seconds: startSec, preferredTimescale: 600),
                end: CMTime(seconds: endSec, preferredTimescale: 600)
            )

            if let passthrough = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) {
                passthrough.timeRange = range
                passthrough.shouldOptimizeForNetworkUse = true
                if (try? await passthrough.export(to: destURL, as: .mp4)) != nil {
                    return (startSec, endSec)
                }
                try? OutputPathUtilities.removeFileIfExists(at: destURL)
            }

            guard let fallback = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            fallback.timeRange = range
            fallback.shouldOptimizeForNetworkUse = true
            try await fallback.export(to: destURL, as: .mp4)
            return (startSec, endSec)
        }

        return (makeOutputFile(url: destURL, filename: "\(stem)_highlight.mp4"), bestStart, bestEnd)
    }

    // MARK: - 106. Apple-Style Vector Resume / Profile One-Pager PDF (CoreGraphics + CoreText)

    static func createResumeOrProfilePDF(
        fullName: String,
        headline: String?,
        contactLine: String?,
        summary: String?,
        sectionTitles: [String],
        sectionBodies: [String]
    ) throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let displayName = fullName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Profile"
            : fullName.trimmingCharacters(in: .whitespacesAndNewlines)
        let safeStem = String(displayName.replacingOccurrences(of: "/", with: "-").prefix(40))
        let destURL = outputDir.appending(
            path: "\(safeStem)_Profile_\(UUID().uuidString.prefix(6)).pdf",
            directoryHint: .notDirectory
        )

        var mediaBox = CGRect(x: 0, y: 0, width: 595, height: 842) // A4
        guard let pdfCtx = CGContext(destURL as CFURL, mediaBox: &mediaBox, nil) else {
            throw StudioAdvancedEngineError.exportFailed
        }

        let boxData = Data(bytes: &mediaBox, count: MemoryLayout<CGRect>.size)
        pdfCtx.beginPDFPage([kCGPDFContextMediaBox: boxData] as CFDictionary)

        let w = mediaBox.width
        let h = mediaBox.height
        let margin: CGFloat = 46
        let contentW = w - margin * 2
        let accent = CGColor(red: 0.94, green: 0.36, blue: 0.24, alpha: 1)
        let darkInk = CGColor(red: 0.10, green: 0.11, blue: 0.15, alpha: 1)
        let mutedInk = CGColor(red: 0.42, green: 0.44, blue: 0.50, alpha: 1)
        let divider = CGColor(red: 0.87, green: 0.88, blue: 0.92, alpha: 1)

        // Header accent band
        pdfCtx.setFillColor(CGColor(red: 0.08, green: 0.09, blue: 0.13, alpha: 1))
        pdfCtx.fill(CGRect(x: 0, y: h - 134, width: w, height: 134))
        pdfCtx.setFillColor(accent)
        pdfCtx.fill(CGRect(x: 0, y: h - 138, width: w, height: 4))

        func drawSingle(_ str: String, fontName: String, size: CGFloat, color: CGColor, x: CGFloat, y: CGFloat) {
            let font = CTFontCreateWithName(fontName as CFString, size, nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(
                string: str,
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): font,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
                ]
            ))
            pdfCtx.textPosition = CGPoint(x: x, y: y)
            CTLineDraw(line, pdfCtx)
        }

        drawSingle(displayName, fontName: "HelveticaNeue-Bold", size: 28, color: CGColor(red: 1, green: 1, blue: 1, alpha: 0.98), x: margin, y: h - 64)
        if let headline, !headline.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            drawSingle(headline.trimmingCharacters(in: .whitespacesAndNewlines), fontName: "HelveticaNeue-Medium", size: 13, color: CGColor(red: 1, green: 1, blue: 1, alpha: 0.82), x: margin, y: h - 88)
        }
        if let contactLine, !contactLine.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            drawSingle(contactLine.trimmingCharacters(in: .whitespacesAndNewlines), fontName: "HelveticaNeue", size: 10.5, color: CGColor(red: 1, green: 1, blue: 1, alpha: 0.68), x: margin, y: h - 114)
        }

        var cursorY = h - 164
        let bodyFont = CTFontCreateWithName("HelveticaNeue" as CFString, 10.8, nil)

        func drawParagraphBlock(_ text: String, maxHeight: CGFloat) -> CGFloat {
            var lineSpace: CGFloat = 4.0
            let paraStyle = withUnsafePointer(to: &lineSpace) { ptr in
                let setting = CTParagraphStyleSetting(spec: .lineSpacingAdjustment, valueSize: MemoryLayout<CGFloat>.size, value: ptr)
                return CTParagraphStyleCreate([setting], 1)
            }
            let attr = NSAttributedString(
                string: text.trimmingCharacters(in: .whitespacesAndNewlines),
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): bodyFont,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): darkInk,
                    NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paraStyle
                ]
            )
            let framesetter = CTFramesetterCreateWithAttributedString(attr)
            let fit = CTFramesetterSuggestFrameSizeWithConstraints(
                framesetter,
                CFRange(location: 0, length: 0),
                nil,
                CGSize(width: contentW, height: maxHeight),
                nil
            )
            let drawH = min(maxHeight, fit.height + 6)
            let rect = CGRect(x: margin, y: cursorY - drawH, width: contentW, height: drawH)
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), CGPath(rect: rect, transform: nil), nil)
            CTFrameDraw(frame, pdfCtx)
            return drawH
        }

        if let summary, !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            drawSingle("PROFILE SUMMARY", fontName: "HelveticaNeue-Bold", size: 9.5, color: accent, x: margin, y: cursorY)
            cursorY -= 16
            let used = drawParagraphBlock(summary, maxHeight: 110)
            cursorY -= (used + 18)
        }

        let sectionCount = min(sectionTitles.count, sectionBodies.count)
        for i in 0..<sectionCount {
            guard cursorY > 90 else { break }
            pdfCtx.setStrokeColor(divider)
            pdfCtx.setLineWidth(0.75)
            pdfCtx.move(to: CGPoint(x: margin, y: cursorY + 12))
            pdfCtx.addLine(to: CGPoint(x: w - margin, y: cursorY + 12))
            pdfCtx.strokePath()

            let secTitle = sectionTitles[i].trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            drawSingle(secTitle, fontName: "HelveticaNeue-Bold", size: 10.5, color: mutedInk, x: margin, y: cursorY - 6)
            cursorY -= 20

            let remainingH = max(40, cursorY - 46)
            let used = drawParagraphBlock(sectionBodies[i], maxHeight: min(remainingH, 190))
            cursorY -= (used + 20)
        }

        pdfCtx.endPDFPage()
        pdfCtx.closePDF()
        return makeOutputFile(url: destURL, filename: "\(safeStem)_Profile.pdf")
    }

    // MARK: - 107. Overlay Brand PNG Logo Watermark on Photo Corner(s)

    static func overlayLogoOnImages(
        photoFiles: [IntentFile],
        logoFile: IntentFile,
        corner: String = "bottomRight"
    ) async throws -> [StudioOutputFile] {
        let outputDir = try studioOutputDirectory()
        let logoSrc = try materialize(logoFile, fallbackExtension: "png")
        defer { if logoSrc.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: logoSrc.url) } }

        let ciContext = CIContext()
        let loadedLogo: CGImage? = SecurityScopedResourceAccess.withAccess(to: logoSrc.url) {
            loadOrientedCGImage(from: logoSrc.url, context: ciContext)
        }
        guard let logoCG = loadedLogo else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let cornerLower = corner.lowercased()
        var outputs: [StudioOutputFile] = []

        for file in photoFiles {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "jpg")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let stem = safeStem(from: file.filename, fallback: "photo")
            let ext = src.url.pathExtension.lowercased() == "png" ? "png" : "jpg"
            let utType: UTType = ext == "png" ? .png : .jpeg
            let destURL = outputDir.appending(
                path: "\(stem)_branded_\(UUID().uuidString.prefix(6)).\(ext)",
                directoryHint: .notDirectory
            )

            let ok: Bool = SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let baseCG = loadOrientedCGImage(from: src.url, context: ciContext),
                      let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                      let ctx = CGContext(
                          data: nil,
                          width: baseCG.width,
                          height: baseCG.height,
                          bitsPerComponent: 8,
                          bytesPerRow: 0,
                          space: colorSpace,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                      ) else {
                    return false
                }

                let w = CGFloat(baseCG.width)
                let h = CGFloat(baseCG.height)
                ctx.draw(baseCG, in: CGRect(x: 0, y: 0, width: w, height: h))

                let lw = CGFloat(logoCG.width)
                let lh = CGFloat(logoCG.height)
                let targetW = min(w, h) * 0.20
                let scale = targetW / max(lw, 1)
                let drawW = lw * scale
                let drawH = lh * scale
                let margin = max(22, min(w, h) * 0.04)

                let x = cornerLower.contains("left") ? margin : (w - drawW - margin)
                let y = cornerLower.contains("top") ? (h - drawH - margin) : margin

                ctx.saveGState()
                ctx.setAlpha(0.86)
                ctx.interpolationQuality = .high
                ctx.draw(logoCG, in: CGRect(x: x, y: y, width: drawW, height: drawH))
                ctx.restoreGState()

                guard let finalCG = ctx.makeImage() else { return false }
                return writeCGImage(finalCG, to: destURL, utType: utType)
            }

            if ok {
                outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_branded.\(ext)"))
            }
        }

        if outputs.isEmpty { throw StudioAdvancedEngineError.imageProcessingFailed }
        return outputs
    }

    // MARK: - 108. Instagram / LinkedIn 4:5 Social Carousel Slide PNGs (1080x1350)

    static func createSocialCarouselPNGs(
        slideHeadlines: [String],
        slideBodies: [String],
        theme: String = "midnight"
    ) throws -> [StudioOutputFile] {
        let count = min(max(slideHeadlines.count, 1), 10)
        guard !slideHeadlines.isEmpty else {
            throw StudioAdvancedEngineError.exportFailed
        }

        let outputDir = try studioOutputDirectory()
        let lowerTheme = theme.lowercased()
        let isLight = lowerTheme == "minimallight" || lowerTheme == "light" || lowerTheme == "white"
        let gradientPair: [CGColor] = switch lowerTheme {
        case "ocean", "blue":
            [CGColor(red: 0.05, green: 0.22, blue: 0.54, alpha: 1), CGColor(red: 0.08, green: 0.52, blue: 0.70, alpha: 1)]
        case "sunset", "orange":
            [CGColor(red: 0.94, green: 0.36, blue: 0.24, alpha: 1), CGColor(red: 0.76, green: 0.18, blue: 0.46, alpha: 1)]
        case "emerald", "green":
            [CGColor(red: 0.05, green: 0.34, blue: 0.28, alpha: 1), CGColor(red: 0.12, green: 0.60, blue: 0.44, alpha: 1)]
        case "minimallight", "light", "white":
            [CGColor(red: 0.985, green: 0.985, blue: 0.995, alpha: 1), CGColor(red: 0.93, green: 0.945, blue: 0.98, alpha: 1)]
        default:
            [CGColor(red: 0.07, green: 0.08, blue: 0.14, alpha: 1), CGColor(red: 0.19, green: 0.12, blue: 0.30, alpha: 1)]
        }

        let primaryInk = isLight
            ? CGColor(red: 0.10, green: 0.11, blue: 0.15, alpha: 1)
            : CGColor(red: 1, green: 1, blue: 1, alpha: 0.97)
        let secondaryInk = isLight
            ? CGColor(red: 0.28, green: 0.30, blue: 0.36, alpha: 1)
            : CGColor(red: 1, green: 1, blue: 1, alpha: 0.82)
        let badgeInk = isLight
            ? CGColor(red: 0.84, green: 0.32, blue: 0.14, alpha: 1)
            : CGColor(red: 1.0, green: 0.62, blue: 0.42, alpha: 1)

        let canvasW = 1080
        let canvasH = 1350
        let w = CGFloat(canvasW)
        let h = CGFloat(canvasH)
        let margin: CGFloat = 88

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let headlineFont = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 64, nil)
        let bodyFont = CTFontCreateWithName("HelveticaNeue" as CFString, 38, nil)
        let metaFont = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 26, nil)

        var outputs: [StudioOutputFile] = []

        for idx in 0..<count {
            guard let ctx = CGContext(
                data: nil,
                width: canvasW,
                height: canvasH,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                continue
            }

            if let grad = CGGradient(colorsSpace: colorSpace, colors: gradientPair as CFArray, locations: [0, 1]) {
                ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: h), end: CGPoint(x: w, y: 0), options: [])
            }

            // Slide counter at top-left
            let counterLine = CTLineCreateWithAttributedString(NSAttributedString(
                string: "\(idx + 1) / \(count)",
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): metaFont,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): badgeInk
                ]
            ))
            ctx.textPosition = CGPoint(x: margin, y: h - 110)
            CTLineDraw(counterLine, ctx)

            // Headline block
            var hLineSpace: CGFloat = 14
            let hPara = withUnsafePointer(to: &hLineSpace) { ptr in
                let setting = CTParagraphStyleSetting(spec: .lineSpacingAdjustment, valueSize: MemoryLayout<CGFloat>.size, value: ptr)
                return CTParagraphStyleCreate([setting], 1)
            }
            let headlineAttr = NSAttributedString(
                string: slideHeadlines[idx].trimmingCharacters(in: .whitespacesAndNewlines),
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): headlineFont,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): primaryInk,
                    NSAttributedString.Key(kCTParagraphStyleAttributeName as String): hPara
                ]
            )
            let hRect = CGRect(x: margin, y: h - 560, width: w - margin * 2, height: 390)
            let hFrame = CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(headlineAttr), CFRange(location: 0, length: 0), CGPath(rect: hRect, transform: nil), nil)
            CTFrameDraw(hFrame, ctx)

            // Body block
            let bodyRaw = idx < slideBodies.count ? slideBodies[idx].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            if !bodyRaw.isEmpty {
                var bLineSpace: CGFloat = 16
                let bPara = withUnsafePointer(to: &bLineSpace) { ptr in
                    let setting = CTParagraphStyleSetting(spec: .lineSpacingAdjustment, valueSize: MemoryLayout<CGFloat>.size, value: ptr)
                    return CTParagraphStyleCreate([setting], 1)
                }
                let bodyAttr = NSAttributedString(
                    string: bodyRaw,
                    attributes: [
                        NSAttributedString.Key(kCTFontAttributeName as String): bodyFont,
                        NSAttributedString.Key(kCTForegroundColorAttributeName as String): secondaryInk,
                        NSAttributedString.Key(kCTParagraphStyleAttributeName as String): bPara
                    ]
                )
                let bRect = CGRect(x: margin, y: 150, width: w - margin * 2, height: 560)
                let bFrame = CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(bodyAttr), CFRange(location: 0, length: 0), CGPath(rect: bRect, transform: nil), nil)
                CTFrameDraw(bFrame, ctx)
            }

            // Bottom swipe indicator
            if idx + 1 < count {
                let swipeLine = CTLineCreateWithAttributedString(NSAttributedString(
                    string: "SWIPE →",
                    attributes: [
                        NSAttributedString.Key(kCTFontAttributeName as String): metaFont,
                        NSAttributedString.Key(kCTForegroundColorAttributeName as String): secondaryInk
                    ]
                ))
                let sb = CTLineGetBoundsWithOptions(swipeLine, [])
                ctx.textPosition = CGPoint(x: w - margin - sb.width, y: 74)
                CTLineDraw(swipeLine, ctx)
            }

            if let finalCG = ctx.makeImage() {
                let destURL = outputDir.appending(
                    path: "Carousel_slide\(idx + 1)_\(UUID().uuidString.prefix(5)).png",
                    directoryHint: .notDirectory
                )
                if writeCGImage(finalCG, to: destURL, utType: .png) {
                    outputs.append(makeOutputFile(url: destURL, filename: "Carousel_\(idx + 1).png"))
                }
            }
        }

        if outputs.isEmpty { throw StudioAdvancedEngineError.imageProcessingFailed }
        return outputs
    }

    // MARK: - 109. Split Audio into Equal-Length M4A Parts (2–6 Clips)

    static func splitAudioIntoEqualClips(
        _ file: IntentFile,
        segmentCount: Int = 2
    ) async throws -> [StudioOutputFile] {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "audio")
        let count = max(2, min(segmentCount, 6))

        return try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            let duration = try await asset.load(.duration)
            let totalSec = CMTimeGetSeconds(duration)
            guard totalSec.isFinite, totalSec > 0.5,
                  !(try await asset.loadTracks(withMediaType: .audio)).isEmpty else {
                throw StudioAdvancedEngineError.noAudioTrackFound
            }

            let partDur = totalSec / Double(count)
            var outputs: [StudioOutputFile] = []

            for idx in 0..<count {
                try Task.checkCancellation()
                let s = Double(idx) * partDur
                let e = (idx == count - 1) ? totalSec : Double(idx + 1) * partDur
                let destURL = outputDir.appending(
                    path: "\(stem)_part\(idx + 1)_\(UUID().uuidString.prefix(5)).m4a",
                    directoryHint: .notDirectory
                )
                guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
                    continue
                }
                exporter.timeRange = CMTimeRange(
                    start: CMTime(seconds: s, preferredTimescale: 600),
                    end: CMTime(seconds: e, preferredTimescale: 600)
                )
                try await exporter.export(to: destURL, as: .m4a)
                outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_part\(idx + 1).m4a"))
            }

            if outputs.isEmpty { throw StudioAdvancedEngineError.exportFailed }
            return outputs
        }
    }

    // MARK: - 110. Printable Visual Business Card PNG with Scannable vCard QR Code (1050x600)

    static func createVisualBusinessCardPNG(
        fullName: String,
        title: String?,
        organization: String?,
        phone: String?,
        email: String?,
        website: String?,
        theme: String = "midnight"
    ) throws -> StudioOutputFile {
        let name = fullName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            throw StudioAdvancedEngineError.exportFailed
        }

        // Build compact vCard 3.0 payload for instant Apple Contacts scan
        var vcardLines = ["BEGIN:VCARD", "VERSION:3.0", "FN:\(name)", "N:\(name);;;;"]
        if let organization, !organization.isEmpty { vcardLines.append("ORG:\(organization)") }
        if let title, !title.isEmpty { vcardLines.append("TITLE:\(title)") }
        if let phone, !phone.isEmpty { vcardLines.append("TEL;TYPE=CELL:\(phone)") }
        if let email, !email.isEmpty { vcardLines.append("EMAIL;TYPE=INTERNET:\(email)") }
        if let website, !website.isEmpty { vcardLines.append("URL:\(website)") }
        vcardLines.append("END:VCARD")
        let vcardPayload = vcardLines.joined(separator: "\r\n")

        let canvasW = 1050
        let canvasH = 600
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: canvasW,
                  height: canvasH,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let lower = theme.lowercased()
        let isLight = lower == "minimallight" || lower == "light" || lower == "white"
        let bgColors: [CGColor] = isLight
            ? [CGColor(red: 0.99, green: 0.99, blue: 1.0, alpha: 1), CGColor(red: 0.94, green: 0.95, blue: 0.97, alpha: 1)]
            : [CGColor(red: 0.08, green: 0.09, blue: 0.14, alpha: 1), CGColor(red: 0.15, green: 0.13, blue: 0.24, alpha: 1)]
        if let grad = CGGradient(colorsSpace: colorSpace, colors: bgColors as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: CGFloat(canvasH)), end: CGPoint(x: CGFloat(canvasW), y: 0), options: [])
        }

        let accent = CGColor(red: 0.95, green: 0.42, blue: 0.24, alpha: 1)
        let primaryInk = isLight ? CGColor(red: 0.10, green: 0.11, blue: 0.15, alpha: 1) : CGColor(red: 1, green: 1, blue: 1, alpha: 0.97)
        let mutedInk = isLight ? CGColor(red: 0.38, green: 0.40, blue: 0.46, alpha: 1) : CGColor(red: 1, green: 1, blue: 1, alpha: 0.74)

        // Left vertical accent stripe
        ctx.setFillColor(accent)
        ctx.fill(CGRect(x: 0, y: 0, width: 16, height: CGFloat(canvasH)))

        func drawText(_ str: String, fontName: String, size: CGFloat, color: CGColor, x: CGFloat, y: CGFloat) {
            let font = CTFontCreateWithName(fontName as CFString, size, nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(
                string: str,
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): font,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
                ]
            ))
            ctx.textPosition = CGPoint(x: x, y: y)
            CTLineDraw(line, ctx)
        }

        let leftX: CGFloat = 68
        if let organization, !organization.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            drawText(organization.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(), fontName: "HelveticaNeue-Bold", size: 20, color: accent, x: leftX, y: 492)
        }
        drawText(String(name.prefix(26)), fontName: "HelveticaNeue-Bold", size: 48, color: primaryInk, x: leftX, y: 422)
        if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            drawText(String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(38)), fontName: "HelveticaNeue-Medium", size: 25, color: mutedInk, x: leftX, y: 378)
        }

        var detailY: CGFloat = 230
        let contactDetails = [phone, email, website]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        for detail in contactDetails {
            drawText(String(detail.prefix(40)), fontName: "HelveticaNeue", size: 22, color: primaryInk, x: leftX, y: detailY)
            detailY -= 40
        }

        // Right-hand scannable vCard QR code inside crisp white rounded card
        if let qrData = vcardPayload.data(using: .utf8),
           let qrFilter = CIFilter(name: "CIQRCodeGenerator") {
            qrFilter.setValue(qrData, forKey: "inputMessage")
            qrFilter.setValue("M", forKey: "inputCorrectionLevel")
            if let qrCI = qrFilter.outputImage {
                let qrBox = CGRect(x: 696, y: 152, width: 296, height: 296)
                ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
                ctx.addPath(CGPath(roundedRect: qrBox, cornerWidth: 24, cornerHeight: 24, transform: nil))
                ctx.fillPath()

                let insetBox = qrBox.insetBy(dx: 22, dy: 22)
                let scale = insetBox.width / max(qrCI.extent.width, 1)
                let scaledCI = qrCI.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                let ciContext = CIContext()
                if let qrCG = ciContext.createCGImage(scaledCI, from: scaledCI.extent) {
                    ctx.interpolationQuality = .none
                    ctx.draw(qrCG, in: insetBox)
                }
                drawText("SCAN TO SAVE CONTACT", fontName: "HelveticaNeue-Bold", size: 15, color: mutedInk, x: 744, y: 112)
            }
        }

        guard let finalCG = ctx.makeImage() else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        let outputDir = try studioOutputDirectory()
        let stem = String(name.replacingOccurrences(of: "/", with: "-").prefix(36))
        let destURL = outputDir.appending(
            path: "\(stem)_BusinessCard_\(UUID().uuidString.prefix(6)).png",
            directoryHint: .notDirectory
        )
        guard writeCGImage(finalCG, to: destURL, utType: .png) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        return makeOutputFile(url: destURL, filename: "\(stem)_BusinessCard.png")
    }

    // MARK: - 111. Printable A4 Landscape Vector Certificate / Award PDF

    static func createCertificateAwardPDF(
        recipientName: String,
        awardTitle: String,
        descriptionText: String?,
        issuer: String?,
        dateText: String?
    ) throws -> StudioOutputFile {
        let name = recipientName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            throw StudioAdvancedEngineError.exportFailed
        }

        let outputDir = try studioOutputDirectory()
        let titleText = awardTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "CERTIFICATE OF ACHIEVEMENT"
            : awardTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let safeStem = String(name.replacingOccurrences(of: "/", with: "-").prefix(36))
        let destURL = outputDir.appending(
            path: "\(safeStem)_Certificate_\(UUID().uuidString.prefix(6)).pdf",
            directoryHint: .notDirectory
        )

        var mediaBox = CGRect(x: 0, y: 0, width: 842, height: 595) // A4 Landscape
        guard let pdfCtx = CGContext(destURL as CFURL, mediaBox: &mediaBox, nil) else {
            throw StudioAdvancedEngineError.exportFailed
        }

        let boxData = Data(bytes: &mediaBox, count: MemoryLayout<CGRect>.size)
        pdfCtx.beginPDFPage([kCGPDFContextMediaBox: boxData] as CFDictionary)

        let w = mediaBox.width
        let h = mediaBox.height
        let gold = CGColor(red: 0.78, green: 0.60, blue: 0.24, alpha: 1)
        let navy = CGColor(red: 0.10, green: 0.14, blue: 0.24, alpha: 1)
        let muted = CGColor(red: 0.42, green: 0.44, blue: 0.50, alpha: 1)

        // Warm parchment background
        pdfCtx.setFillColor(CGColor(red: 0.992, green: 0.988, blue: 0.975, alpha: 1))
        pdfCtx.fill(mediaBox)

        // Ornamental double border
        pdfCtx.setStrokeColor(navy)
        pdfCtx.setLineWidth(4.0)
        pdfCtx.stroke(mediaBox.insetBy(dx: 28, dy: 28))
        pdfCtx.setStrokeColor(gold)
        pdfCtx.setLineWidth(1.5)
        pdfCtx.stroke(mediaBox.insetBy(dx: 38, dy: 38))

        func drawCentered(_ text: String, fontName: String, size: CGFloat, color: CGColor, y: CGFloat) {
            let font = CTFontCreateWithName(fontName as CFString, size, nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(
                string: text,
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): font,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
                ]
            ))
            let bounds = CTLineGetBoundsWithOptions(line, [])
            pdfCtx.textPosition = CGPoint(x: (w - bounds.width) / 2, y: y)
            CTLineDraw(line, pdfCtx)
        }

        drawCentered(titleText.uppercased(), fontName: "HelveticaNeue-Bold", size: 28, color: navy, y: h - 134)
        drawCentered("THIS CERTIFICATE IS PROUDLY PRESENTED TO", fontName: "HelveticaNeue-Medium", size: 11, color: muted, y: h - 178)
        drawCentered(name, fontName: "Georgia-BoldItalic", size: 42, color: gold, y: h - 252)

        // Decorative divider under recipient name
        pdfCtx.setStrokeColor(gold)
        pdfCtx.setLineWidth(1.2)
        pdfCtx.move(to: CGPoint(x: w * 0.28, y: h - 270))
        pdfCtx.addLine(to: CGPoint(x: w * 0.72, y: h - 270))
        pdfCtx.strokePath()

        if let desc = descriptionText?.trimmingCharacters(in: .whitespacesAndNewlines), !desc.isEmpty {
            var alignment = CTTextAlignment.center
            var lineSpace: CGFloat = 6.0
            let paraStyle = withUnsafePointer(to: &alignment) { alignPtr in
                withUnsafePointer(to: &lineSpace) { spacePtr in
                    let settings = [
                        CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: alignPtr),
                        CTParagraphStyleSetting(spec: .lineSpacingAdjustment, valueSize: MemoryLayout<CGFloat>.size, value: spacePtr)
                    ]
                    return CTParagraphStyleCreate(settings, settings.count)
                }
            }
            let bodyFont = CTFontCreateWithName("HelveticaNeue" as CFString, 14, nil)
            let attr = NSAttributedString(
                string: desc,
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): bodyFont,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): navy,
                    NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paraStyle
                ]
            )
            let descRect = CGRect(x: 120, y: 165, width: w - 240, height: 120)
            let frame = CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(attr), CFRange(location: 0, length: 0), CGPath(rect: descRect, transform: nil), nil)
            CTFrameDraw(frame, pdfCtx)
        }

        // Date & Issuer signature lines
        let resolvedDate: String
        if let dateText, !dateText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            resolvedDate = dateText.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            let fmt = DateFormatter()
            fmt.dateStyle = .long
            resolvedDate = fmt.string(from: .now)
        }
        let resolvedIssuer = (issuer?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? issuer!.trimmingCharacters(in: .whitespacesAndNewlines)
            : "MyConverter Studio"

        func drawSigColumn(label: String, value: String, centerX: CGFloat) {
            pdfCtx.setStrokeColor(muted)
            pdfCtx.setLineWidth(0.9)
            pdfCtx.move(to: CGPoint(x: centerX - 110, y: 108))
            pdfCtx.addLine(to: CGPoint(x: centerX + 110, y: 108))
            pdfCtx.strokePath()

            let valFont = CTFontCreateWithName("HelveticaNeue-Medium" as CFString, 13, nil)
            let valLine = CTLineCreateWithAttributedString(NSAttributedString(
                string: value,
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): valFont,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): navy
                ]
            ))
            let vb = CTLineGetBoundsWithOptions(valLine, [])
            pdfCtx.textPosition = CGPoint(x: centerX - vb.width / 2, y: 118)
            CTLineDraw(valLine, pdfCtx)

            let lblFont = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 9.5, nil)
            let lblLine = CTLineCreateWithAttributedString(NSAttributedString(
                string: label,
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): lblFont,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): muted
                ]
            ))
            let lb = CTLineGetBoundsWithOptions(lblLine, [])
            pdfCtx.textPosition = CGPoint(x: centerX - lb.width / 2, y: 88)
            CTLineDraw(lblLine, pdfCtx)
        }

        drawSigColumn(label: "DATE", value: resolvedDate, centerX: w * 0.28)
        drawSigColumn(label: "ISSUED BY", value: resolvedIssuer, centerX: w * 0.72)

        pdfCtx.endPDFPage()
        pdfCtx.closePDF()
        return makeOutputFile(url: destURL, filename: "\(safeStem)_Certificate.pdf")
    }

    // MARK: - 112. Editorial Duotone Color-Graded Artwork PNG (CoreImage GPU)

    static func applyImageDuotoneEffect(
        _ files: [IntentFile],
        theme: String = "sunset"
    ) async throws -> [StudioOutputFile] {
        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext()
        let lower = theme.lowercased()

        let (shadowColor, highlightColor): (CIColor, CIColor) = switch lower {
        case "ocean", "blue":
            (CIColor(red: 0.04, green: 0.14, blue: 0.36), CIColor(red: 0.42, green: 0.90, blue: 0.96))
        case "emerald", "green":
            (CIColor(red: 0.03, green: 0.20, blue: 0.18), CIColor(red: 0.62, green: 0.96, blue: 0.72))
        case "midnight", "purple":
            (CIColor(red: 0.08, green: 0.05, blue: 0.22), CIColor(red: 0.92, green: 0.52, blue: 0.98))
        case "rose", "pink":
            (CIColor(red: 0.22, green: 0.04, blue: 0.16), CIColor(red: 1.0, green: 0.76, blue: 0.84))
        default: // sunset
            (CIColor(red: 0.18, green: 0.05, blue: 0.24), CIColor(red: 1.0, green: 0.66, blue: 0.32))
        }

        var outputs: [StudioOutputFile] = []

        for file in files {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let stem = safeStem(from: file.filename, fallback: "duotone")
            let destURL = outputDir.appending(
                path: "\(stem)_duotone_\(UUID().uuidString.prefix(6)).png",
                directoryHint: .notDirectory
            )

            let ok: Bool = SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let cgImage = loadOrientedCGImage(from: src.url, context: ciContext) else { return false }
                let baseCI = CIImage(cgImage: cgImage)
                let extent = baseCI.extent

                guard let mono = CIFilter(name: "CIPhotoEffectMono"),
                      let falseColor = CIFilter(name: "CIFalseColor") else {
                    return false
                }
                mono.setValue(baseCI, forKey: kCIInputImageKey)
                guard let grayCI = mono.outputImage else { return false }

                falseColor.setValue(grayCI, forKey: kCIInputImageKey)
                falseColor.setValue(shadowColor, forKey: "inputColor0")
                falseColor.setValue(highlightColor, forKey: "inputColor1")
                guard let duoCI = falseColor.outputImage?.cropped(to: extent),
                      let resultCG = ciContext.createCGImage(duoCI, from: extent) else {
                    return false
                }
                return writeCGImage(resultCG, to: destURL, utType: .png)
            }

            if ok {
                outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_duotone.png"))
            }
        }

        if outputs.isEmpty { throw StudioAdvancedEngineError.imageProcessingFailed }
        return outputs
    }

    // MARK: - 113. Printable Multi-QR Link-in-Bio / Event Info Card PNG (2–4 Labeled QR Codes)

    static func createMultiQRLinkCardPNG(
        title: String,
        subtitle: String?,
        labels: [String],
        urls: [String],
        theme: String = "minimalLight"
    ) throws -> StudioOutputFile {
        let count = min(labels.count, urls.count, 4)
        guard count >= 1 else {
            throw StudioAdvancedEngineError.exportFailed
        }

        let canvasW = 1600
        let canvasH = 1000
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: canvasW,
                  height: canvasH,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let lower = theme.lowercased()
        let isDark = lower == "midnight" || lower == "dark" || lower == "black"
        let bgColors: [CGColor] = isDark
            ? [CGColor(red: 0.08, green: 0.09, blue: 0.14, alpha: 1), CGColor(red: 0.14, green: 0.12, blue: 0.22, alpha: 1)]
            : [CGColor(red: 0.99, green: 0.99, blue: 1.0, alpha: 1), CGColor(red: 0.94, green: 0.955, blue: 0.98, alpha: 1)]
        if let grad = CGGradient(colorsSpace: colorSpace, colors: bgColors as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: CGFloat(canvasH)), end: CGPoint(x: CGFloat(canvasW), y: 0), options: [])
        }

        let primaryInk = isDark ? CGColor(red: 1, green: 1, blue: 1, alpha: 0.96) : CGColor(red: 0.10, green: 0.11, blue: 0.15, alpha: 1)
        let mutedInk = isDark ? CGColor(red: 1, green: 1, blue: 1, alpha: 0.72) : CGColor(red: 0.40, green: 0.42, blue: 0.48, alpha: 1)

        func drawCenteredText(_ str: String, fontName: String, size: CGFloat, color: CGColor, centerX: CGFloat, y: CGFloat) {
            let font = CTFontCreateWithName(fontName as CFString, size, nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(
                string: str,
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): font,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
                ]
            ))
            let b = CTLineGetBoundsWithOptions(line, [])
            ctx.textPosition = CGPoint(x: centerX - b.width / 2, y: y)
            CTLineDraw(line, ctx)
        }

        let displayTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Quick Links" : title.trimmingCharacters(in: .whitespacesAndNewlines)
        drawCenteredText(displayTitle, fontName: "HelveticaNeue-Bold", size: 54, color: primaryInk, centerX: CGFloat(canvasW) / 2, y: 840)
        if let subtitle, !subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            drawCenteredText(subtitle.trimmingCharacters(in: .whitespacesAndNewlines), fontName: "HelveticaNeue-Medium", size: 26, color: mutedInk, centerX: CGFloat(canvasW) / 2, y: 786)
        }

        let marginX: CGFloat = 90
        let gap: CGFloat = 36
        let usableW = CGFloat(canvasW) - marginX * 2 - gap * CGFloat(max(0, count - 1))
        let cardW = min(380, usableW / CGFloat(count))
        let totalRowW = cardW * CGFloat(count) + gap * CGFloat(max(0, count - 1))
        let startX = (CGFloat(canvasW) - totalRowW) / 2
        let cardH: CGFloat = cardW + 96
        let cardY: CGFloat = 190
        let ciContext = CIContext()

        for idx in 0..<count {
            let x = startX + CGFloat(idx) * (cardW + gap)
            let cardRect = CGRect(x: x, y: cardY, width: cardW, height: cardH)

            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 24, color: CGColor(red: 0, green: 0, blue: 0, alpha: isDark ? 0.35 : 0.08))
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.addPath(CGPath(roundedRect: cardRect, cornerWidth: 28, cornerHeight: 28, transform: nil))
            ctx.fillPath()
            ctx.restoreGState()

            let qrPad: CGFloat = 28
            let qrSide = cardW - qrPad * 2
            let qrRect = CGRect(x: x + qrPad, y: cardY + cardH - qrPad - qrSide, width: qrSide, height: qrSide)

            if let data = urls[idx].trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8),
               let filter = CIFilter(name: "CIQRCodeGenerator") {
                filter.setValue(data, forKey: "inputMessage")
                filter.setValue("M", forKey: "inputCorrectionLevel")
                if let qrCI = filter.outputImage {
                    let scale = qrSide / max(qrCI.extent.width, 1)
                    let scaled = qrCI.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                    if let qrCG = ciContext.createCGImage(scaled, from: scaled.extent) {
                        ctx.interpolationQuality = .none
                        ctx.draw(qrCG, in: qrRect)
                    }
                }
            }

            let labelText = String(labels[idx].trimmingCharacters(in: .whitespacesAndNewlines).prefix(20))
            drawCenteredText(
                labelText,
                fontName: "HelveticaNeue-Bold",
                size: 26,
                color: CGColor(red: 0.12, green: 0.13, blue: 0.16, alpha: 1),
                centerX: x + cardW / 2,
                y: cardY + 34
            )
        }

        guard let finalCG = ctx.makeImage() else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        let outputDir = try studioOutputDirectory()
        let destURL = outputDir.appending(
            path: "QRLinkCard_\(UUID().uuidString.prefix(6)).png",
            directoryHint: .notDirectory
        )
        guard writeCGImage(finalCG, to: destURL, utType: .png) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        return makeOutputFile(url: destURL, filename: "QRLinkCard.png")
    }

    // MARK: - 114. Visual Roadmap / Timeline Infographic PNG (1600x1000)

    static func createTimelineInfographicPNG(
        title: String,
        dates: [String],
        events: [String],
        theme: String = "midnight"
    ) throws -> StudioOutputFile {
        let count = min(dates.count, events.count, 6)
        guard count >= 2 else {
            throw StudioAdvancedEngineError.exportFailed
        }

        let canvasW = 1600
        let canvasH = 1000
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: canvasW,
                  height: canvasH,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let lower = theme.lowercased()
        let isLight = lower == "minimallight" || lower == "light" || lower == "white"
        let bgColors: [CGColor] = isLight
            ? [CGColor(red: 0.99, green: 0.99, blue: 1.0, alpha: 1), CGColor(red: 0.94, green: 0.955, blue: 0.985, alpha: 1)]
            : [CGColor(red: 0.06, green: 0.07, blue: 0.13, alpha: 1), CGColor(red: 0.14, green: 0.11, blue: 0.24, alpha: 1)]
        if let grad = CGGradient(colorsSpace: colorSpace, colors: bgColors as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: CGFloat(canvasH)), end: CGPoint(x: CGFloat(canvasW), y: 0), options: [])
        }

        let accent = CGColor(red: 0.95, green: 0.42, blue: 0.24, alpha: 1)
        let primaryInk = isLight ? CGColor(red: 0.10, green: 0.11, blue: 0.15, alpha: 1) : CGColor(red: 1, green: 1, blue: 1, alpha: 0.96)
        let mutedInk = isLight ? CGColor(red: 0.36, green: 0.38, blue: 0.44, alpha: 1) : CGColor(red: 1, green: 1, blue: 1, alpha: 0.78)
        let cardFill = isLight ? CGColor(red: 1, green: 1, blue: 1, alpha: 0.95) : CGColor(red: 1, green: 1, blue: 1, alpha: 0.09)
        let trackColor = isLight ? CGColor(red: 0.80, green: 0.83, blue: 0.88, alpha: 1) : CGColor(red: 1, green: 1, blue: 1, alpha: 0.24)

        let titleFont = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 48, nil)
        let displayTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Project Roadmap" : title.trimmingCharacters(in: .whitespacesAndNewlines)
        let titleLine = CTLineCreateWithAttributedString(NSAttributedString(
            string: displayTitle,
            attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): titleFont,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): primaryInk
            ]
        ))
        ctx.textPosition = CGPoint(x: 84, y: CGFloat(canvasH) - 112)
        CTLineDraw(titleLine, ctx)

        // Central horizontal timeline track
        let trackY: CGFloat = 480
        let leftX: CGFloat = 150
        let rightX: CGFloat = CGFloat(canvasW) - 150
        ctx.setStrokeColor(trackColor)
        ctx.setLineWidth(6.0)
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: leftX, y: trackY))
        ctx.addLine(to: CGPoint(x: rightX, y: trackY))
        ctx.strokePath()

        let dateFont = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 22, nil)
        let eventFont = CTFontCreateWithName("HelveticaNeue-Medium" as CFString, 21, nil)
        let stepX = (rightX - leftX) / CGFloat(max(1, count - 1))
        let cardW = min(340, max(220, stepX * 1.18))
        let cardH: CGFloat = 210

        for idx in 0..<count {
            let cx = leftX + CGFloat(idx) * stepX
            let isAbove = (idx % 2 == 0)
            let stemEndY: CGFloat = isAbove ? (trackY + 56) : (trackY - 56)

            // Vertical connector stem
            ctx.setStrokeColor(accent)
            ctx.setLineWidth(3.0)
            ctx.move(to: CGPoint(x: cx, y: trackY))
            ctx.addLine(to: CGPoint(x: cx, y: stemEndY))
            ctx.strokePath()

            // Milestone node
            ctx.setFillColor(accent)
            ctx.fillEllipse(in: CGRect(x: cx - 16, y: trackY - 16, width: 32, height: 32))
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.fillEllipse(in: CGRect(x: cx - 7, y: trackY - 7, width: 14, height: 14))

            // Milestone card
            let cardX = max(48, min(cx - cardW / 2, CGFloat(canvasW) - cardW - 48))
            let cardY = isAbove ? stemEndY : (stemEndY - cardH)
            let cardRect = CGRect(x: cardX, y: cardY, width: cardW, height: cardH)
            ctx.setFillColor(cardFill)
            ctx.addPath(CGPath(roundedRect: cardRect, cornerWidth: 20, cornerHeight: 20, transform: nil))
            ctx.fillPath()

            let dateStr = String(dates[idx].trimmingCharacters(in: .whitespacesAndNewlines).prefix(22))
            let dateLine = CTLineCreateWithAttributedString(NSAttributedString(
                string: dateStr,
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): dateFont,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): accent
                ]
            ))
            ctx.textPosition = CGPoint(x: cardX + 22, y: cardRect.maxY - 44)
            CTLineDraw(dateLine, ctx)

            let eventAttr = NSAttributedString(
                string: events[idx].trimmingCharacters(in: .whitespacesAndNewlines),
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): eventFont,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): mutedInk
                ]
            )
            let evRect = CGRect(x: cardX + 22, y: cardY + 18, width: cardW - 44, height: cardH - 76)
            let evFrame = CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(eventAttr), CFRange(location: 0, length: 0), CGPath(rect: evRect, transform: nil), nil)
            CTFrameDraw(evFrame, ctx)
        }

        guard let finalCG = ctx.makeImage() else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        let outputDir = try studioOutputDirectory()
        let destURL = outputDir.appending(
            path: "Timeline_\(UUID().uuidString.prefix(6)).png",
            directoryHint: .notDirectory
        )
        guard writeCGImage(finalCG, to: destURL, utType: .png) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        return makeOutputFile(url: destURL, filename: "Timeline.png")
    }

    // MARK: - 115. Retro 8-Bit Pixel Art Filter PNG (CoreImage GPU)

    static func applyImagePixelArtEffect(_ files: [IntentFile]) async throws -> [StudioOutputFile] {
        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext()
        var outputs: [StudioOutputFile] = []

        for file in files {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let stem = safeStem(from: file.filename, fallback: "pixelart")
            let destURL = outputDir.appending(
                path: "\(stem)_pixelart_\(UUID().uuidString.prefix(6)).png",
                directoryHint: .notDirectory
            )

            let ok: Bool = SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let cgImage = loadOrientedCGImage(from: src.url, context: ciContext) else { return false }
                let baseCI = CIImage(cgImage: cgImage)
                let extent = baseCI.extent
                let pixelScale = max(8.0, min(extent.width, extent.height) * 0.018)

                var working = baseCI
                if let pix = CIFilter(name: "CIPixellate") {
                    pix.setValue(working.clampedToExtent(), forKey: kCIInputImageKey)
                    pix.setValue(pixelScale, forKey: kCIInputScaleKey)
                    if let out = pix.outputImage?.cropped(to: extent) { working = out }
                }
                if let poster = CIFilter(name: "CIColorPosterize") {
                    poster.setValue(working, forKey: kCIInputImageKey)
                    poster.setValue(7.0, forKey: "inputLevels")
                    if let out = poster.outputImage?.cropped(to: extent) { working = out }
                }
                guard let resultCG = ciContext.createCGImage(working, from: extent) else { return false }
                return writeCGImage(resultCG, to: destURL, utType: .png)
            }

            if ok {
                outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_pixelart.png"))
            }
        }

        if outputs.isEmpty { throw StudioAdvancedEngineError.imageProcessingFailed }
        return outputs
    }

    // MARK: - 116. Prepend Styled Vector Cover Page to Existing PDF

    static func prependCoverPageToPDF(
        _ file: IntentFile,
        title: String,
        subtitle: String?,
        theme: String = "midnight"
    ) async throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "pdf")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "document")
        let displayTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? stem : title.trimmingCharacters(in: .whitespacesAndNewlines)
        let coverTempURL = outputDir.appending(path: "CoverTmp_\(UUID().uuidString.prefix(6)).pdf", directoryHint: .notDirectory)
        let destURL = outputDir.appending(path: "\(stem)_with_cover_\(UUID().uuidString.prefix(6)).pdf", directoryHint: .notDirectory)
        defer { try? OutputPathUtilities.removeFileIfExists(at: coverTempURL) }

        try SecurityScopedResourceAccess.withAccess(to: src.url) {
            guard let originalDoc = PDFDocument(url: src.url), originalDoc.pageCount > 0 else {
                throw StudioAdvancedEngineError.invalidPDF
            }

            let firstBounds = originalDoc.page(at: 0)?.bounds(for: .mediaBox) ?? CGRect(x: 0, y: 0, width: 595, height: 842)
            var coverBox = CGRect(origin: .zero, size: firstBounds.size)
            guard let pdfCtx = CGContext(coverTempURL as CFURL, mediaBox: &coverBox, nil),
                  let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
                throw StudioAdvancedEngineError.exportFailed
            }

            let boxData = Data(bytes: &coverBox, count: MemoryLayout<CGRect>.size)
            pdfCtx.beginPDFPage([kCGPDFContextMediaBox: boxData] as CFDictionary)

            let lower = theme.lowercased()
            let isLight = lower == "minimallight" || lower == "light" || lower == "white"
            let gradColors: [CGColor] = switch lower {
            case "ocean", "blue":
                [CGColor(red: 0.05, green: 0.22, blue: 0.54, alpha: 1), CGColor(red: 0.08, green: 0.52, blue: 0.70, alpha: 1)]
            case "sunset", "orange":
                [CGColor(red: 0.94, green: 0.36, blue: 0.24, alpha: 1), CGColor(red: 0.76, green: 0.18, blue: 0.46, alpha: 1)]
            case "emerald", "green":
                [CGColor(red: 0.05, green: 0.34, blue: 0.28, alpha: 1), CGColor(red: 0.12, green: 0.60, blue: 0.44, alpha: 1)]
            case "minimallight", "light", "white":
                [CGColor(red: 0.985, green: 0.985, blue: 0.995, alpha: 1), CGColor(red: 0.92, green: 0.94, blue: 0.98, alpha: 1)]
            default:
                [CGColor(red: 0.07, green: 0.08, blue: 0.14, alpha: 1), CGColor(red: 0.19, green: 0.12, blue: 0.30, alpha: 1)]
            }
            if let grad = CGGradient(colorsSpace: colorSpace, colors: gradColors as CFArray, locations: [0, 1]) {
                pdfCtx.drawLinearGradient(grad, start: CGPoint(x: 0, y: coverBox.height), end: CGPoint(x: coverBox.width, y: 0), options: [])
            }

            let primaryInk = isLight ? CGColor(red: 0.10, green: 0.11, blue: 0.15, alpha: 1) : CGColor(red: 1, green: 1, blue: 1, alpha: 0.97)
            let subInk = isLight ? CGColor(red: 0.36, green: 0.38, blue: 0.44, alpha: 1) : CGColor(red: 1, green: 1, blue: 1, alpha: 0.78)
            let margin = max(48, coverBox.width * 0.10)

            let titleFont = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, max(28, coverBox.width * 0.062), nil)
            let titleAttr = NSAttributedString(
                string: displayTitle,
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): titleFont,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): primaryInk
                ]
            )
            let titleRect = CGRect(x: margin, y: coverBox.height * 0.44, width: coverBox.width - margin * 2, height: coverBox.height * 0.32)
            let titleFrame = CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(titleAttr), CFRange(location: 0, length: 0), CGPath(rect: titleRect, transform: nil), nil)
            CTFrameDraw(titleFrame, pdfCtx)

            if let subtitle, !subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let subFont = CTFontCreateWithName("HelveticaNeue-Medium" as CFString, max(14, coverBox.width * 0.028), nil)
                let subAttr = NSAttributedString(
                    string: subtitle.trimmingCharacters(in: .whitespacesAndNewlines),
                    attributes: [
                        NSAttributedString.Key(kCTFontAttributeName as String): subFont,
                        NSAttributedString.Key(kCTForegroundColorAttributeName as String): subInk
                    ]
                )
                let subRect = CGRect(x: margin, y: coverBox.height * 0.24, width: coverBox.width - margin * 2, height: coverBox.height * 0.18)
                let subFrame = CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(subAttr), CFRange(location: 0, length: 0), CGPath(rect: subRect, transform: nil), nil)
                CTFrameDraw(subFrame, pdfCtx)
            }

            let dateFmt = DateFormatter()
            dateFmt.dateStyle = .long
            let dateFont = CTFontCreateWithName("HelveticaNeue" as CFString, 11, nil)
            let dateLine = CTLineCreateWithAttributedString(NSAttributedString(
                string: dateFmt.string(from: .now),
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): dateFont,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): subInk
                ]
            ))
            pdfCtx.textPosition = CGPoint(x: margin, y: 48)
            CTLineDraw(dateLine, pdfCtx)

            pdfCtx.endPDFPage()
            pdfCtx.closePDF()

            guard let coverDoc = PDFDocument(url: coverTempURL), let coverPage = coverDoc.page(at: 0) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            let combined = PDFDocument()
            combined.insert(coverPage, at: 0)
            for idx in 0..<originalDoc.pageCount {
                if let page = originalDoc.page(at: idx) {
                    combined.insert(page, at: idx + 1)
                }
            }
            guard combined.write(to: destURL) else {
                throw StudioAdvancedEngineError.exportFailed
            }
        }

        return makeOutputFile(url: destURL, filename: "\(stem)_with_cover.pdf")
    }

    // MARK: - 117. Visual Side-by-Side Comparison Matrix PNG (1600x1000, CoreGraphics + CoreText)

    static func createComparisonMatrixPNG(
        title: String,
        optionNames: [String],
        criteria: [String],
        rows: [String],
        theme: String = "midnight"
    ) throws -> StudioOutputFile {
        let options = Array(optionNames.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.prefix(4))
        let critList = Array(criteria.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.prefix(6))
        guard options.count >= 2, !critList.isEmpty else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let canvasW = 1600
        let canvasH = 1000
        let w = CGFloat(canvasW)
        let h = CGFloat(canvasH)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: canvasW,
                  height: canvasH,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let isLight = theme.lowercased().contains("light")
        let bgColors: [CGColor] = isLight
            ? [CGColor(red: 0.98, green: 0.98, blue: 0.995, alpha: 1), CGColor(red: 0.94, green: 0.95, blue: 0.98, alpha: 1)]
            : [CGColor(red: 0.06, green: 0.07, blue: 0.13, alpha: 1), CGColor(red: 0.11, green: 0.12, blue: 0.21, alpha: 1)]
        if let grad = CGGradient(colorsSpace: colorSpace, colors: bgColors as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: h), end: CGPoint(x: w, y: 0), options: [])
        }

        let ink = isLight ? CGColor(red: 0.10, green: 0.11, blue: 0.15, alpha: 1) : CGColor(red: 1, green: 1, blue: 1, alpha: 0.96)
        let subInk = isLight ? CGColor(red: 0.34, green: 0.36, blue: 0.42, alpha: 1) : CGColor(red: 0.80, green: 0.84, blue: 0.92, alpha: 0.90)
        let accentPalette: [CGColor] = [
            CGColor(red: 0.26, green: 0.56, blue: 0.96, alpha: 1),
            CGColor(red: 0.95, green: 0.42, blue: 0.28, alpha: 1),
            CGColor(red: 0.18, green: 0.72, blue: 0.54, alpha: 1),
            CGColor(red: 0.68, green: 0.42, blue: 0.94, alpha: 1)
        ]

        // Header title
        let titleFont = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 42, nil)
        let displayTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Comparison Matrix" : title.trimmingCharacters(in: .whitespacesAndNewlines)
        let titleLine = CTLineCreateWithAttributedString(NSAttributedString(
            string: displayTitle,
            attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): titleFont,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): ink
            ]
        ))
        ctx.textPosition = CGPoint(x: 68, y: h - 102)
        CTLineDraw(titleLine, ctx)

        let marginX: CGFloat = 68
        let tableW = w - marginX * 2
        let critColW: CGFloat = 290
        let optColW = (tableW - critColW) / CGFloat(options.count)
        let headerTopY: CGFloat = h - 148
        let headerH: CGFloat = 68
        let rowCount = critList.count
        let tableBottomY: CGFloat = 64
        let availableRowsH = (headerTopY - headerH) - tableBottomY
        let rowH = min(118, availableRowsH / CGFloat(max(1, rowCount)))

        // Column header badges
        let headerFont = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 23, nil)
        for (idx, optName) in options.enumerated() {
            let x = marginX + critColW + CGFloat(idx) * optColW + 6
            let badgeRect = CGRect(x: x, y: headerTopY - headerH, width: optColW - 12, height: headerH - 8)
            ctx.setFillColor(accentPalette[idx % accentPalette.count])
            ctx.addPath(CGPath(roundedRect: badgeRect, cornerWidth: 16, cornerHeight: 16, transform: nil))
            ctx.fillPath()

            let optStr = String(optName.prefix(20))
            let optLine = CTLineCreateWithAttributedString(NSAttributedString(
                string: optStr,
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): headerFont,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 1, green: 1, blue: 1, alpha: 0.98)
                ]
            ))
            let b = CTLineGetBoundsWithOptions(optLine, [])
            ctx.textPosition = CGPoint(x: badgeRect.midX - b.width / 2, y: badgeRect.midY - b.height / 2 - b.origin.y)
            CTLineDraw(optLine, ctx)
        }

        let critFont = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 21, nil)
        let cellFont = CTFontCreateWithName("HelveticaNeue" as CFString, 19, nil)

        for rIdx in 0..<rowCount {
            let rowTop = (headerTopY - headerH) - CGFloat(rIdx) * rowH
            let rowRect = CGRect(x: marginX, y: rowTop - rowH + 6, width: tableW, height: rowH - 12)

            let fillColor: CGColor
            if rIdx % 2 == 0 {
                fillColor = isLight ? CGColor(red: 1, green: 1, blue: 1, alpha: 0.95) : CGColor(red: 1, green: 1, blue: 1, alpha: 0.08)
            } else {
                fillColor = isLight ? CGColor(red: 0.95, green: 0.96, blue: 0.98, alpha: 0.90) : CGColor(red: 1, green: 1, blue: 1, alpha: 0.04)
            }
            ctx.setFillColor(fillColor)
            ctx.addPath(CGPath(roundedRect: rowRect, cornerWidth: 14, cornerHeight: 14, transform: nil))
            ctx.fillPath()

            // Criterion label
            let critStr = String(critList[rIdx].prefix(24))
            let critAttr = NSAttributedString(
                string: critStr,
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): critFont,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): ink
                ]
            )
            let critRect = CGRect(x: rowRect.minX + 22, y: rowRect.minY + 10, width: critColW - 34, height: rowRect.height - 20)
            let critSetter = CTFramesetterCreateWithAttributedString(critAttr)
            let critFit = CTFramesetterSuggestFrameSizeWithConstraints(critSetter, CFRange(location: 0, length: 0), nil, critRect.size, nil)
            let critDraw = CGRect(x: critRect.minX, y: critRect.midY - critFit.height / 2, width: critRect.width, height: critFit.height + 6)
            CTFrameDraw(CTFramesetterCreateFrame(critSetter, CFRange(location: 0, length: 0), CGPath(rect: critDraw, transform: nil), nil), ctx)

            // Pipe-delimited values per option
            let rawRow = rIdx < rows.count ? rows[rIdx] : ""
            let cells = rawRow.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }

            for cIdx in 0..<options.count {
                let val = cIdx < cells.count && !cells[cIdx].isEmpty ? cells[cIdx] : "—"
                let cellRect = CGRect(
                    x: marginX + critColW + CGFloat(cIdx) * optColW + 14,
                    y: rowRect.minY + 10,
                    width: optColW - 28,
                    height: rowRect.height - 20
                )
                let cellAttr = NSAttributedString(
                    string: String(val.prefix(70)),
                    attributes: [
                        NSAttributedString.Key(kCTFontAttributeName as String): cellFont,
                        NSAttributedString.Key(kCTForegroundColorAttributeName as String): subInk
                    ]
                )
                let setter = CTFramesetterCreateWithAttributedString(cellAttr)
                let fit = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(location: 0, length: 0), nil, cellRect.size, nil)
                let draw = CGRect(x: cellRect.minX, y: cellRect.midY - fit.height / 2, width: cellRect.width, height: fit.height + 6)
                CTFrameDraw(CTFramesetterCreateFrame(setter, CFRange(location: 0, length: 0), CGPath(rect: draw, transform: nil), nil), ctx)
            }
        }

        guard let finalCG = ctx.makeImage() else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        let outputDir = try studioOutputDirectory()
        let destURL = outputDir.appending(
            path: "ComparisonMatrix_\(UUID().uuidString.prefix(6)).png",
            directoryHint: .notDirectory
        )
        guard writeCGImage(finalCG, to: destURL, utType: .png) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        return makeOutputFile(url: destURL, filename: "ComparisonMatrix.png")
    }

    // MARK: - 118. Printable Vector Note Paper Template PDF (Lined / Grid / Dot Grid / Cornell)

    static func createNotesTemplatePDF(
        title: String? = nil,
        style: String = "cornell",
        pageCount: Int = 1
    ) throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let pages = max(1, min(pageCount, 10))
        let lowerStyle = style.lowercased()
        let cleanTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let fileTag = lowerStyle.isEmpty ? "notes" : lowerStyle
        let destURL = outputDir.appending(
            path: "Notes_\(fileTag)_\(UUID().uuidString.prefix(6)).pdf",
            directoryHint: .notDirectory
        )

        var mediaBox = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let pdfCtx = CGContext(destURL as CFURL, mediaBox: &mediaBox, nil) else {
            throw StudioAdvancedEngineError.exportFailed
        }

        let headerFont = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 15, nil)
        let labelFont = CTFontCreateWithName("HelveticaNeue-Medium" as CFString, 9.5, nil)
        let darkInk = CGColor(red: 0.14, green: 0.15, blue: 0.18, alpha: 1)
        let mutedInk = CGColor(red: 0.45, green: 0.47, blue: 0.52, alpha: 1)
        let ruleColor = CGColor(red: 0.80, green: 0.82, blue: 0.86, alpha: 1)
        let majorRule = CGColor(red: 0.56, green: 0.60, blue: 0.68, alpha: 1)
        let marginX: CGFloat = 42
        let topLimit: CGFloat = cleanTitle.isEmpty ? 792 : 762
        let bottomLimit: CGFloat = 46

        for pageIndex in 0..<pages {
            var box = mediaBox
            let boxData = Data(bytes: &box, count: MemoryLayout<CGRect>.size)
            pdfCtx.beginPDFPage([kCGPDFContextMediaBox: boxData] as CFDictionary)

            pdfCtx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            pdfCtx.fill(mediaBox)

            if !cleanTitle.isEmpty {
                let tLine = CTLineCreateWithAttributedString(NSAttributedString(
                    string: cleanTitle,
                    attributes: [
                        NSAttributedString.Key(kCTFontAttributeName as String): headerFont,
                        NSAttributedString.Key(kCTForegroundColorAttributeName as String): darkInk
                    ]
                ))
                pdfCtx.textPosition = CGPoint(x: marginX, y: 792)
                CTLineDraw(tLine, pdfCtx)

                let dateLine = CTLineCreateWithAttributedString(NSAttributedString(
                    string: "Date: ____ / ____ / ________",
                    attributes: [
                        NSAttributedString.Key(kCTFontAttributeName as String): labelFont,
                        NSAttributedString.Key(kCTForegroundColorAttributeName as String): mutedInk
                    ]
                ))
                let db = CTLineGetBoundsWithOptions(dateLine, [])
                pdfCtx.textPosition = CGPoint(x: mediaBox.width - marginX - db.width, y: 794)
                CTLineDraw(dateLine, pdfCtx)
            }

            if lowerStyle == "grid" {
                let step: CGFloat = 18
                pdfCtx.setStrokeColor(ruleColor)
                pdfCtx.setLineWidth(0.5)
                var x = marginX
                while x <= mediaBox.width - marginX {
                    pdfCtx.move(to: CGPoint(x: x, y: bottomLimit))
                    pdfCtx.addLine(to: CGPoint(x: x, y: topLimit))
                    x += step
                }
                var y = bottomLimit
                while y <= topLimit {
                    pdfCtx.move(to: CGPoint(x: marginX, y: y))
                    pdfCtx.addLine(to: CGPoint(x: mediaBox.width - marginX, y: y))
                    y += step
                }
                pdfCtx.strokePath()
            } else if lowerStyle == "dotgrid" || lowerStyle == "dot" {
                let step: CGFloat = 18
                pdfCtx.setFillColor(CGColor(red: 0.68, green: 0.70, blue: 0.75, alpha: 1))
                var y = bottomLimit
                while y <= topLimit {
                    var x = marginX
                    while x <= mediaBox.width - marginX {
                        pdfCtx.fillEllipse(in: CGRect(x: x - 0.9, y: y - 0.9, width: 1.8, height: 1.8))
                        x += step
                    }
                    y += step
                }
            } else if lowerStyle == "lined" {
                let step: CGFloat = 24
                pdfCtx.setStrokeColor(ruleColor)
                pdfCtx.setLineWidth(0.65)
                var y = topLimit
                while y >= bottomLimit {
                    pdfCtx.move(to: CGPoint(x: marginX, y: y))
                    pdfCtx.addLine(to: CGPoint(x: mediaBox.width - marginX, y: y))
                    y -= step
                }
                pdfCtx.strokePath()
            } else {
                // Cornell Notes: Cue column (left 30%), Main notes (right 70%), Bottom Summary box
                let summaryTopY: CGFloat = 164
                let cueSplitX: CGFloat = marginX + (mediaBox.width - marginX * 2) * 0.30

                // Horizontal lined rules inside main notes area
                pdfCtx.setStrokeColor(ruleColor)
                pdfCtx.setLineWidth(0.55)
                var y = topLimit - 24
                while y >= summaryTopY + 12 {
                    pdfCtx.move(to: CGPoint(x: cueSplitX + 10, y: y))
                    pdfCtx.addLine(to: CGPoint(x: mediaBox.width - marginX, y: y))
                    y -= 24
                }
                var sy = summaryTopY - 26
                while sy >= bottomLimit + 10 {
                    pdfCtx.move(to: CGPoint(x: marginX + 8, y: sy))
                    pdfCtx.addLine(to: CGPoint(x: mediaBox.width - marginX - 8, y: sy))
                    sy -= 22
                }
                pdfCtx.strokePath()

                // Structural Cornell dividers
                pdfCtx.setStrokeColor(majorRule)
                pdfCtx.setLineWidth(1.2)
                pdfCtx.stroke(CGRect(x: marginX, y: bottomLimit, width: mediaBox.width - marginX * 2, height: topLimit - bottomLimit))
                pdfCtx.move(to: CGPoint(x: cueSplitX, y: summaryTopY))
                pdfCtx.addLine(to: CGPoint(x: cueSplitX, y: topLimit))
                pdfCtx.move(to: CGPoint(x: marginX, y: summaryTopY))
                pdfCtx.addLine(to: CGPoint(x: mediaBox.width - marginX, y: summaryTopY))
                pdfCtx.strokePath()

                let cueLbl = CTLineCreateWithAttributedString(NSAttributedString(
                    string: "CUES / QUESTIONS",
                    attributes: [
                        NSAttributedString.Key(kCTFontAttributeName as String): labelFont,
                        NSAttributedString.Key(kCTForegroundColorAttributeName as String): mutedInk
                    ]
                ))
                pdfCtx.textPosition = CGPoint(x: marginX + 8, y: topLimit - 16)
                CTLineDraw(cueLbl, pdfCtx)

                let notesLbl = CTLineCreateWithAttributedString(NSAttributedString(
                    string: "NOTES",
                    attributes: [
                        NSAttributedString.Key(kCTFontAttributeName as String): labelFont,
                        NSAttributedString.Key(kCTForegroundColorAttributeName as String): mutedInk
                    ]
                ))
                pdfCtx.textPosition = CGPoint(x: cueSplitX + 10, y: topLimit - 16)
                CTLineDraw(notesLbl, pdfCtx)

                let sumLbl = CTLineCreateWithAttributedString(NSAttributedString(
                    string: "SUMMARY",
                    attributes: [
                        NSAttributedString.Key(kCTFontAttributeName as String): labelFont,
                        NSAttributedString.Key(kCTForegroundColorAttributeName as String): mutedInk
                    ]
                ))
                pdfCtx.textPosition = CGPoint(x: marginX + 8, y: summaryTopY - 16)
                CTLineDraw(sumLbl, pdfCtx)
            }

            if pages > 1 {
                let pLine = CTLineCreateWithAttributedString(NSAttributedString(
                    string: "\(pageIndex + 1) / \(pages)",
                    attributes: [
                        NSAttributedString.Key(kCTFontAttributeName as String): labelFont,
                        NSAttributedString.Key(kCTForegroundColorAttributeName as String): mutedInk
                    ]
                ))
                let pb = CTLineGetBoundsWithOptions(pLine, [])
                pdfCtx.textPosition = CGPoint(x: (mediaBox.width - pb.width) / 2, y: 22)
                CTLineDraw(pLine, pdfCtx)
            }

            pdfCtx.endPDFPage()
        }
        pdfCtx.closePDF()

        return makeOutputFile(url: destURL, filename: "Notes_\(fileTag).pdf")
    }

    // MARK: - 119. 35mm Vintage Analog Film Look (CIPhotoEffectTransfer + CIVignette + Film Grain)

    static func applyImageVintageFilmLook(_ files: [IntentFile]) async throws -> [StudioOutputFile] {
        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext()
        var outputs: [StudioOutputFile] = []

        for file in files {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "jpg")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let stem = safeStem(from: file.filename, fallback: "photo")
            let destURL = outputDir.appending(
                path: "\(stem)_vintage_\(UUID().uuidString.prefix(6)).jpg",
                directoryHint: .notDirectory
            )

            let loaded: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                loadOrientedCGImage(from: src.url, context: ciContext)
            }
            guard let cgImage = loaded else { continue }

            let base = CIImage(cgImage: cgImage)
            var current = base

            if let transfer = CIFilter(name: "CIPhotoEffectTransfer") {
                transfer.setValue(current, forKey: kCIInputImageKey)
                if let out = transfer.outputImage { current = out }
            }
            if let vignette = CIFilter(name: "CIVignette") {
                vignette.setValue(current, forKey: kCIInputImageKey)
                vignette.setValue(1.4, forKey: kCIInputRadiusKey)
                vignette.setValue(0.65, forKey: kCIInputIntensityKey)
                if let out = vignette.outputImage { current = out }
            }
            if let noise = CIFilter(name: "CIRandomGenerator")?.outputImage?.cropped(to: base.extent),
               let mono = CIFilter(name: "CIColorControls"),
               let alphaMatrix = CIFilter(name: "CIColorMatrix") {
                mono.setValue(noise, forKey: kCIInputImageKey)
                mono.setValue(0.0, forKey: kCIInputSaturationKey)
                let monoNoise = mono.outputImage ?? noise
                alphaMatrix.setValue(monoNoise, forKey: kCIInputImageKey)
                alphaMatrix.setValue(CIVector(x: 0, y: 0, z: 0, w: 0.055), forKey: "inputAVector")
                if let subtleGrain = alphaMatrix.outputImage {
                    current = subtleGrain.composited(over: current).cropped(to: base.extent)
                }
            }

            if let finalCG = ciContext.createCGImage(current, from: base.extent),
               writeCGImage(finalCG, to: destURL, utType: .jpeg) {
                outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_vintage.jpg"))
            }
        }

        if outputs.isEmpty { throw StudioAdvancedEngineError.imageProcessingFailed }
        return outputs
    }

    // MARK: - 120. Printable A4 Landscape Vector Weekly Planner PDF (Mon-Sun + Priorities Sidebar)

    static func createWeeklyPlannerPDF(
        weekTitle: String? = nil,
        theme: String = "minimalLight"
    ) throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let cleanTitle = weekTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let displayTitle = cleanTitle.isEmpty ? "WEEKLY PLANNER" : cleanTitle
        let destURL = outputDir.appending(
            path: "WeeklyPlanner_\(UUID().uuidString.prefix(6)).pdf",
            directoryHint: .notDirectory
        )

        var mediaBox = CGRect(x: 0, y: 0, width: 842, height: 595)
        guard let pdfCtx = CGContext(destURL as CFURL, mediaBox: &mediaBox, nil) else {
            throw StudioAdvancedEngineError.exportFailed
        }

        let boxData = Data(bytes: &mediaBox, count: MemoryLayout<CGRect>.size)
        pdfCtx.beginPDFPage([kCGPDFContextMediaBox: boxData] as CFDictionary)

        let isDark = theme.lowercased().contains("midnight") || theme.lowercased().contains("dark")
        let bgColor = isDark ? CGColor(red: 0.08, green: 0.09, blue: 0.14, alpha: 1) : CGColor(red: 1, green: 1, blue: 1, alpha: 1)
        let ink = isDark ? CGColor(red: 0.96, green: 0.97, blue: 0.99, alpha: 1) : CGColor(red: 0.12, green: 0.13, blue: 0.17, alpha: 1)
        let muted = isDark ? CGColor(red: 0.65, green: 0.68, blue: 0.76, alpha: 1) : CGColor(red: 0.45, green: 0.47, blue: 0.53, alpha: 1)
        let accent = CGColor(red: 0.24, green: 0.52, blue: 0.94, alpha: 1)
        let cardFill = isDark ? CGColor(red: 0.13, green: 0.14, blue: 0.21, alpha: 1) : CGColor(red: 0.96, green: 0.97, blue: 0.99, alpha: 1)
        let ruleColor = isDark ? CGColor(red: 1, green: 1, blue: 1, alpha: 0.14) : CGColor(red: 0.84, green: 0.86, blue: 0.90, alpha: 1)

        pdfCtx.setFillColor(bgColor)
        pdfCtx.fill(mediaBox)

        let marginX: CGFloat = 34
        let headerY: CGFloat = 542
        let titleFont = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 22, nil)
        let subFont = CTFontCreateWithName("HelveticaNeue-Medium" as CFString, 10.5, nil)
        let dayFont = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 11, nil)

        let titleLine = CTLineCreateWithAttributedString(NSAttributedString(
            string: displayTitle,
            attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): titleFont,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): ink
            ]
        ))
        pdfCtx.textPosition = CGPoint(x: marginX, y: headerY)
        CTLineDraw(titleLine, pdfCtx)

        let weekOfLine = CTLineCreateWithAttributedString(NSAttributedString(
            string: "Week of: ____ / ____ / ________",
            attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): subFont,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): muted
            ]
        ))
        let wb = CTLineGetBoundsWithOptions(weekOfLine, [])
        pdfCtx.textPosition = CGPoint(x: mediaBox.width - marginX - wb.width, y: headerY + 4)
        CTLineDraw(weekOfLine, pdfCtx)

        // Layout: 7 day columns on the left + 1 Priorities/Notes sidebar on the right
        let contentTop: CGFloat = 520
        let contentBottom: CGFloat = 34
        let contentH = contentTop - contentBottom
        let sidebarW: CGFloat = 172
        let gap: CGFloat = 8
        let daysTotalW = (mediaBox.width - marginX * 2) - sidebarW - gap * 7
        let dayW = daysTotalW / 7.0
        let days = ["MON", "TUE", "WED", "THU", "FRI", "SAT", "SUN"]

        for (idx, day) in days.enumerated() {
            let x = marginX + CGFloat(idx) * (dayW + gap)
            let colRect = CGRect(x: x, y: contentBottom, width: dayW, height: contentH)
            pdfCtx.setFillColor(cardFill)
            pdfCtx.addPath(CGPath(roundedRect: colRect, cornerWidth: 10, cornerHeight: 10, transform: nil))
            pdfCtx.fillPath()

            // Header bar for each day
            let pillRect = CGRect(x: x + 6, y: contentTop - 28, width: dayW - 12, height: 22)
            let isWeekend = idx >= 5
            pdfCtx.setFillColor(isWeekend ? CGColor(red: 0.92, green: 0.42, blue: 0.30, alpha: 0.92) : accent)
            pdfCtx.addPath(CGPath(roundedRect: pillRect, cornerWidth: 6, cornerHeight: 6, transform: nil))
            pdfCtx.fillPath()

            let dLine = CTLineCreateWithAttributedString(NSAttributedString(
                string: day,
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): dayFont,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 1, green: 1, blue: 1, alpha: 0.98)
                ]
            ))
            let db = CTLineGetBoundsWithOptions(dLine, [])
            pdfCtx.textPosition = CGPoint(x: pillRect.midX - db.width / 2, y: pillRect.midY - db.height / 2 - db.origin.y)
            CTLineDraw(dLine, pdfCtx)

            // Horizontal schedule lines inside each day column
            pdfCtx.setStrokeColor(ruleColor)
            pdfCtx.setLineWidth(0.55)
            var y = contentTop - 52
            while y >= contentBottom + 18 {
                pdfCtx.move(to: CGPoint(x: x + 8, y: y))
                pdfCtx.addLine(to: CGPoint(x: x + dayW - 8, y: y))
                y -= 24
            }
            pdfCtx.strokePath()
        }

        // Right-hand Priorities & Notes sidebar
        let sideX = mediaBox.width - marginX - sidebarW
        let sideRect = CGRect(x: sideX, y: contentBottom, width: sidebarW, height: contentH)
        pdfCtx.setFillColor(cardFill)
        pdfCtx.addPath(CGPath(roundedRect: sideRect, cornerWidth: 10, cornerHeight: 10, transform: nil))
        pdfCtx.fillPath()

        let prioLbl = CTLineCreateWithAttributedString(NSAttributedString(
            string: "TOP PRIORITIES",
            attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): dayFont,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): accent
            ]
        ))
        pdfCtx.textPosition = CGPoint(x: sideX + 12, y: contentTop - 22)
        CTLineDraw(prioLbl, pdfCtx)

        pdfCtx.setStrokeColor(ruleColor)
        pdfCtx.setLineWidth(0.75)
        for i in 0..<5 {
            let y = contentTop - 50 - CGFloat(i) * 32
            pdfCtx.stroke(CGRect(x: sideX + 12, y: y - 2, width: 11, height: 11))
            pdfCtx.move(to: CGPoint(x: sideX + 30, y: y - 2))
            pdfCtx.addLine(to: CGPoint(x: sideX + sidebarW - 12, y: y - 2))
        }
        pdfCtx.strokePath()

        let notesLbl = CTLineCreateWithAttributedString(NSAttributedString(
            string: "WEEKLY NOTES",
            attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): dayFont,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): accent
            ]
        ))
        pdfCtx.textPosition = CGPoint(x: sideX + 12, y: contentTop - 224)
        CTLineDraw(notesLbl, pdfCtx)

        pdfCtx.setStrokeColor(ruleColor)
        pdfCtx.setLineWidth(0.55)
        var ny = contentTop - 248
        while ny >= contentBottom + 18 {
            pdfCtx.move(to: CGPoint(x: sideX + 12, y: ny))
            pdfCtx.addLine(to: CGPoint(x: sideX + sidebarW - 12, y: ny))
            ny -= 22
        }
        pdfCtx.strokePath()

        pdfCtx.endPDFPage()
        pdfCtx.closePDF()

        return makeOutputFile(url: destURL, filename: "WeeklyPlanner.pdf")
    }

    // MARK: - 121. Editorial Social Quote Card PNG (1:1 / 4:5 / 9:16, CoreGraphics + CoreText)

    static func createQuoteCardPNG(
        quote: String,
        author: String? = nil,
        aspectRatio: String = "1:1",
        theme: String = "midnight"
    ) throws -> StudioOutputFile {
        let trimmedQuote = quote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuote.isEmpty else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let size: CGSize = switch aspectRatio {
        case "4:5": CGSize(width: 1080, height: 1350)
        case "9:16": CGSize(width: 1080, height: 1920)
        default: CGSize(width: 1080, height: 1080)
        }

        let canvasW = Int(size.width)
        let canvasH = Int(size.height)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: canvasW,
                  height: canvasH,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let lower = theme.lowercased()
        let isLight = lower.contains("light") || lower.contains("white")
        let gradColors: [CGColor] = switch lower {
        case "sunset":
            [CGColor(red: 0.92, green: 0.34, blue: 0.26, alpha: 1), CGColor(red: 0.68, green: 0.16, blue: 0.46, alpha: 1)]
        case "ocean":
            [CGColor(red: 0.05, green: 0.22, blue: 0.52, alpha: 1), CGColor(red: 0.08, green: 0.52, blue: 0.68, alpha: 1)]
        case "emerald":
            [CGColor(red: 0.05, green: 0.32, blue: 0.26, alpha: 1), CGColor(red: 0.12, green: 0.58, blue: 0.42, alpha: 1)]
        case "minimallight", "light", "white":
            [CGColor(red: 0.985, green: 0.98, blue: 0.965, alpha: 1), CGColor(red: 0.94, green: 0.935, blue: 0.915, alpha: 1)]
        default:
            [CGColor(red: 0.06, green: 0.07, blue: 0.13, alpha: 1), CGColor(red: 0.15, green: 0.12, blue: 0.24, alpha: 1)]
        }

        if let grad = CGGradient(colorsSpace: colorSpace, colors: gradColors as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: size.height), end: CGPoint(x: size.width, y: 0), options: [])
        }

        let ink = isLight ? CGColor(red: 0.11, green: 0.11, blue: 0.14, alpha: 1) : CGColor(red: 1, green: 1, blue: 1, alpha: 0.96)
        let muted = isLight ? CGColor(red: 0.38, green: 0.38, blue: 0.42, alpha: 1) : CGColor(red: 1, green: 1, blue: 1, alpha: 0.72)
        let accent = isLight ? CGColor(red: 0.80, green: 0.36, blue: 0.22, alpha: 0.85) : CGColor(red: 0.98, green: 0.76, blue: 0.38, alpha: 0.88)

        // Subtle inner editorial frame
        let inset: CGFloat = 54
        let frameRect = CGRect(x: inset, y: inset, width: size.width - inset * 2, height: size.height - inset * 2)
        ctx.setStrokeColor(isLight ? CGColor(red: 0, green: 0, blue: 0, alpha: 0.10) : CGColor(red: 1, green: 1, blue: 1, alpha: 0.14))
        ctx.setLineWidth(2)
        ctx.addPath(CGPath(roundedRect: frameRect, cornerWidth: 28, cornerHeight: 28, transform: nil))
        ctx.strokePath()

        // Oversized decorative opening quotation mark
        let markFont = CTFontCreateWithName("Georgia-Bold" as CFString, 170, nil)
        let markLine = CTLineCreateWithAttributedString(NSAttributedString(
            string: "“",
            attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): markFont,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): accent
            ]
        ))
        let mb = CTLineGetBoundsWithOptions(markLine, [])
        ctx.textPosition = CGPoint(x: (size.width - mb.width) / 2, y: size.height * 0.72)
        CTLineDraw(markLine, ctx)

        // Centered quote text
        var alignment = CTTextAlignment.center
        var lineSpace: CGFloat = 18
        let paraStyle = withUnsafePointer(to: &alignment) { alignPtr in
            withUnsafePointer(to: &lineSpace) { spacePtr in
                let settings = [
                    CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: alignPtr),
                    CTParagraphStyleSetting(spec: .lineSpacingAdjustment, valueSize: MemoryLayout<CGFloat>.size, value: spacePtr)
                ]
                return CTParagraphStyleCreate(settings, settings.count)
            }
        }

        let quoteSize: CGFloat = trimmedQuote.count > 120 ? 38 : (trimmedQuote.count > 65 ? 46 : 54)
        let quoteFont = CTFontCreateWithName("Georgia-Bold" as CFString, quoteSize, nil)
        let quoteAttr = NSAttributedString(
            string: trimmedQuote,
            attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): quoteFont,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): ink,
                NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paraStyle
            ]
        )

        let padX: CGFloat = 120
        let maxW = size.width - padX * 2
        let setter = CTFramesetterCreateWithAttributedString(quoteAttr)
        let fit = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(location: 0, length: 0), nil, CGSize(width: maxW, height: size.height * 0.56), nil)
        let quoteY = (size.height - fit.height) / 2 + 24
        let quoteRect = CGRect(x: padX, y: quoteY, width: maxW, height: fit.height + 16)
        CTFrameDraw(CTFramesetterCreateFrame(setter, CFRange(location: 0, length: 0), CGPath(rect: quoteRect, transform: nil), nil), ctx)

        // Accent divider bar & author attribution
        let divY = max(inset + 110, quoteY - 46)
        ctx.setFillColor(accent)
        ctx.addPath(CGPath(roundedRect: CGRect(x: size.width / 2 - 44, y: divY, width: 88, height: 5), cornerWidth: 2.5, cornerHeight: 2.5, transform: nil))
        ctx.fillPath()

        if let author, !author.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let authorFont = CTFontCreateWithName("HelveticaNeue-Medium" as CFString, 28, nil)
            let aLine = CTLineCreateWithAttributedString(NSAttributedString(
                string: "— \(author.trimmingCharacters(in: .whitespacesAndNewlines))",
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): authorFont,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): muted
                ]
            ))
            let ab = CTLineGetBoundsWithOptions(aLine, [])
            ctx.textPosition = CGPoint(x: (size.width - ab.width) / 2, y: divY - 52)
            CTLineDraw(aLine, ctx)
        }

        guard let finalCG = ctx.makeImage() else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        let outputDir = try studioOutputDirectory()
        let destURL = outputDir.appending(
            path: "QuoteCard_\(UUID().uuidString.prefix(6)).png",
            directoryHint: .notDirectory
        )
        guard writeCGImage(finalCG, to: destURL, utType: .png) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        return makeOutputFile(url: destURL, filename: "QuoteCard.png")
    }

    // MARK: - 122. Pop-Art Comic Book Illustration Filter (CoreImage GPU CIComicEffect)

    static func applyImageComicArtEffect(_ files: [IntentFile]) async throws -> [StudioOutputFile] {
        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext()
        var outputs: [StudioOutputFile] = []

        for file in files {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let stem = safeStem(from: file.filename, fallback: "comic")
            let destURL = outputDir.appending(
                path: "\(stem)_comic_\(UUID().uuidString.prefix(6)).png",
                directoryHint: .notDirectory
            )

            let loaded: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                loadOrientedCGImage(from: src.url, context: ciContext)
            }
            guard let cgImage = loaded else { continue }

            let base = CIImage(cgImage: cgImage)
            var current = base
            if let comic = CIFilter(name: "CIComicEffect") {
                comic.setValue(current, forKey: kCIInputImageKey)
                if let out = comic.outputImage {
                    current = out.cropped(to: base.extent)
                }
            }

            if let finalCG = ciContext.createCGImage(current, from: base.extent),
               writeCGImage(finalCG, to: destURL, utType: .png) {
                outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_comic.png"))
            }
        }

        if outputs.isEmpty { throw StudioAdvancedEngineError.imageProcessingFailed }
        return outputs
    }

    // MARK: - 123. Visual Radial Mind Map Diagram PNG (1600x1000, CoreGraphics + CoreText)

    static func createMindMapDiagramPNG(
        centralTopic: String,
        branches: [String],
        theme: String = "midnight"
    ) throws -> StudioOutputFile {
        let centerLabel = centralTopic.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedBranches = Array(
            branches
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .prefix(8)
        )
        guard !centerLabel.isEmpty, cleanedBranches.count >= 2 else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let canvasW = 1600
        let canvasH = 1000
        let w = CGFloat(canvasW)
        let h = CGFloat(canvasH)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: canvasW,
                  height: canvasH,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let isLight = theme.lowercased().contains("light")
        let bgColors: [CGColor] = isLight
            ? [CGColor(red: 0.985, green: 0.988, blue: 0.996, alpha: 1), CGColor(red: 0.935, green: 0.948, blue: 0.978, alpha: 1)]
            : [CGColor(red: 0.055, green: 0.065, blue: 0.125, alpha: 1), CGColor(red: 0.105, green: 0.115, blue: 0.21, alpha: 1)]
        if let grad = CGGradient(colorsSpace: colorSpace, colors: bgColors as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: h), end: CGPoint(x: w, y: 0), options: [])
        }

        let palette: [CGColor] = [
            CGColor(red: 0.96, green: 0.43, blue: 0.27, alpha: 1),
            CGColor(red: 0.24, green: 0.56, blue: 0.96, alpha: 1),
            CGColor(red: 0.18, green: 0.74, blue: 0.55, alpha: 1),
            CGColor(red: 0.74, green: 0.42, blue: 0.96, alpha: 1),
            CGColor(red: 0.95, green: 0.66, blue: 0.20, alpha: 1),
            CGColor(red: 0.92, green: 0.30, blue: 0.54, alpha: 1),
            CGColor(red: 0.20, green: 0.70, blue: 0.84, alpha: 1),
            CGColor(red: 0.50, green: 0.78, blue: 0.28, alpha: 1)
        ]

        let center = CGPoint(x: w / 2, y: h / 2)
        let rx: CGFloat = 510
        let ry: CGFloat = 330
        let nodeW: CGFloat = 340
        let nodeH: CGFloat = 104
        let count = cleanedBranches.count

        // Draw curved Bezier connectors first
        for idx in 0..<count {
            let angle = (CGFloat(idx) / CGFloat(count)) * (.pi * 2) - (.pi / 2)
            let target = CGPoint(x: center.x + cos(angle) * rx, y: center.y + sin(angle) * ry)
            let ctrl1 = CGPoint(x: center.x + cos(angle) * (rx * 0.42), y: center.y + sin(angle) * (ry * 0.18))
            let ctrl2 = CGPoint(x: center.x + cos(angle) * (rx * 0.68), y: target.y)
            let color = palette[idx % palette.count]

            ctx.saveGState()
            ctx.setStrokeColor(color)
            ctx.setLineWidth(4.5)
            ctx.setLineCap(.round)
            ctx.move(to: center)
            ctx.addCurve(to: target, control1: ctrl1, control2: ctrl2)
            ctx.strokePath()
            ctx.restoreGState()
        }

        // Draw branch nodes
        let branchTitleFont = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 21, nil)
        let branchSubFont = CTFontCreateWithName("HelveticaNeue" as CFString, 16.5, nil)
        let ink = isLight ? CGColor(red: 0.11, green: 0.12, blue: 0.16, alpha: 1) : CGColor(red: 1, green: 1, blue: 1, alpha: 0.96)
        let subInk = isLight ? CGColor(red: 0.36, green: 0.38, blue: 0.44, alpha: 1) : CGColor(red: 0.80, green: 0.84, blue: 0.92, alpha: 0.88)
        let cardFill = isLight ? CGColor(red: 1, green: 1, blue: 1, alpha: 0.96) : CGColor(red: 0.12, green: 0.14, blue: 0.22, alpha: 0.96)

        for (idx, raw) in cleanedBranches.enumerated() {
            let angle = (CGFloat(idx) / CGFloat(count)) * (.pi * 2) - (.pi / 2)
            let pt = CGPoint(x: center.x + cos(angle) * rx, y: center.y + sin(angle) * ry)
            let clampedX = max(36 + nodeW / 2, min(w - 36 - nodeW / 2, pt.x))
            let clampedY = max(36 + nodeH / 2, min(h - 36 - nodeH / 2, pt.y))
            let rect = CGRect(x: clampedX - nodeW / 2, y: clampedY - nodeH / 2, width: nodeW, height: nodeH)
            let accent = palette[idx % palette.count]

            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 18, color: CGColor(red: 0, green: 0, blue: 0, alpha: isLight ? 0.10 : 0.36))
            ctx.setFillColor(cardFill)
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 20, cornerHeight: 20, transform: nil))
            ctx.fillPath()
            ctx.restoreGState()

            ctx.setStrokeColor(accent)
            ctx.setLineWidth(3.0)
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 20, cornerHeight: 20, transform: nil))
            ctx.strokePath()

            // Parse optional "Title: sub-details" format
            let parts = raw.split(separator: ":", maxSplits: 1).map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            let heading = parts[0]
            let detail = parts.count > 1 ? parts[1] : nil

            let text = NSMutableAttributedString(
                string: String(heading.prefix(34)),
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): branchTitleFont,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): ink
                ]
            )
            if let detail, !detail.isEmpty {
                text.append(NSAttributedString(
                    string: "\n" + String(detail.prefix(58)),
                    attributes: [
                        NSAttributedString.Key(kCTFontAttributeName as String): branchSubFont,
                        NSAttributedString.Key(kCTForegroundColorAttributeName as String): subInk
                    ]
                ))
            }

            let textRect = rect.insetBy(dx: 18, dy: 12)
            let setter = CTFramesetterCreateWithAttributedString(text)
            let fit = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(location: 0, length: 0), nil, textRect.size, nil)
            let drawRect = CGRect(x: textRect.minX, y: textRect.midY - fit.height / 2, width: textRect.width, height: fit.height + 6)
            CTFrameDraw(CTFramesetterCreateFrame(setter, CFRange(location: 0, length: 0), CGPath(rect: drawRect, transform: nil), nil), ctx)
        }

        // Draw glowing central hub node on top
        let hubW: CGFloat = 330
        let hubH: CGFloat = 136
        let hubRect = CGRect(x: center.x - hubW / 2, y: center.y - hubH / 2, width: hubW, height: hubH)
        let hubPath = CGPath(roundedRect: hubRect, cornerWidth: 34, cornerHeight: 34, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 28, color: CGColor(red: 0.95, green: 0.42, blue: 0.24, alpha: 0.42))
        ctx.addPath(hubPath)
        ctx.clip()
        if let hubGrad = CGGradient(
            colorsSpace: colorSpace,
            colors: [
                CGColor(red: 0.95, green: 0.42, blue: 0.24, alpha: 1),
                CGColor(red: 0.88, green: 0.24, blue: 0.50, alpha: 1)
            ] as CFArray,
            locations: [0, 1]
        ) {
            ctx.drawLinearGradient(hubGrad, start: CGPoint(x: hubRect.minX, y: hubRect.maxY), end: CGPoint(x: hubRect.maxX, y: hubRect.minY), options: [])
        }
        ctx.restoreGState()

        var align = CTTextAlignment.center
        let centerPara = withUnsafePointer(to: &align) { ptr in
            var setting = CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: ptr)
            return CTParagraphStyleCreate(&setting, 1)
        }
        let hubFont = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 28, nil)
        let hubAttr = NSAttributedString(
            string: String(centerLabel.prefix(40)),
            attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): hubFont,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 1, green: 1, blue: 1, alpha: 0.98),
                NSAttributedString.Key(kCTParagraphStyleAttributeName as String): centerPara
            ]
        )
        let hubTextRect = hubRect.insetBy(dx: 22, dy: 16)
        let hubSetter = CTFramesetterCreateWithAttributedString(hubAttr)
        let hubFit = CTFramesetterSuggestFrameSizeWithConstraints(hubSetter, CFRange(location: 0, length: 0), nil, hubTextRect.size, nil)
        let hubDraw = CGRect(x: hubTextRect.minX, y: hubTextRect.midY - hubFit.height / 2, width: hubTextRect.width, height: hubFit.height + 6)
        CTFrameDraw(CTFramesetterCreateFrame(hubSetter, CFRange(location: 0, length: 0), CGPath(rect: hubDraw, transform: nil), nil), ctx)

        guard let finalCG = ctx.makeImage() else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        let outputDir = try studioOutputDirectory()
        let destURL = outputDir.appending(
            path: "MindMap_\(UUID().uuidString.prefix(6)).png",
            directoryHint: .notDirectory
        )
        guard writeCGImage(finalCG, to: destURL, utType: .png) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        return makeOutputFile(url: destURL, filename: "MindMap.png")
    }

    // MARK: - 124. PDF Structure, Outline / Table of Contents & Metadata Inspector (PDFKit)

    static func inspectPDFStructure(_ file: IntentFile) async throws -> String {
        let src = try materialize(file, fallbackExtension: "pdf")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        return try SecurityScopedResourceAccess.withAccess(to: src.url) {
            guard let doc = PDFDocument(url: src.url), doc.pageCount > 0 else {
                throw StudioAdvancedEngineError.invalidPDF
            }

            var lines: [String] = []
            let byteSize = (try? src.url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map {
                ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file)
            } ?? "Unknown size"

            lines.append("File: \(file.filename) (\(byteSize))")
            lines.append("Pages: \(doc.pageCount) · Encrypted: \(doc.isEncrypted ? "Yes" : "No")")

            if let firstBounds = doc.page(at: 0)?.bounds(for: .mediaBox) {
                lines.append("Page 1 Size: \(Int(firstBounds.width.rounded())) × \(Int(firstBounds.height.rounded())) pt")
            }

            if let attrs = doc.documentAttributes {
                if let title = attrs[PDFDocumentAttribute.titleAttribute] as? String, !title.isEmpty {
                    lines.append("Title: \(title)")
                }
                if let author = attrs[PDFDocumentAttribute.authorAttribute] as? String, !author.isEmpty {
                    lines.append("Author: \(author)")
                }
            }

            var tocItems: [String] = []
            func walkOutline(_ node: PDFOutline, depth: Int) {
                guard tocItems.count < 40 else { return }
                if let label = node.label?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty {
                    let indent = String(repeating: "  ", count: max(0, depth - 1))
                    let pageTag: String
                    if let destPage = node.destination?.page {
                        let pIdx = doc.index(for: destPage)
                        pageTag = pIdx != NSNotFound ? " (p.\(pIdx + 1))" : ""
                    } else {
                        pageTag = ""
                    }
                    tocItems.append("\(indent)- \(label)\(pageTag)")
                }
                for i in 0..<node.numberOfChildren {
                    if let child = node.child(at: i) {
                        walkOutline(child, depth: depth + 1)
                    }
                }
            }

            if let root = doc.outlineRoot {
                walkOutline(root, depth: 0)
            }

            if !tocItems.isEmpty {
                lines.append("\nTable of Contents:\n" + tocItems.joined(separator: "\n"))
            } else {
                lines.append("\nTable of Contents: No embedded PDF bookmarks found.")
            }

            if let firstPageText = doc.page(at: 0)?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !firstPageText.isEmpty {
                let preview = firstPageText.count > 400 ? String(firstPageText.prefix(400)) + "…" : firstPageText
                lines.append("\nPage 1 Preview:\n\(preview)")
            }

            return lines.joined(separator: "\n")
        }
    }

    // MARK: - 125. Tilt-Shift Miniature Depth-of-Field Effect (CoreImage GPU CIMaskedVariableBlur)

    static func applyImageTiltShiftMiniature(_ files: [IntentFile]) async throws -> [StudioOutputFile] {
        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext()
        var outputs: [StudioOutputFile] = []

        for file in files {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "jpg")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let stem = safeStem(from: file.filename, fallback: "photo")
            let destURL = outputDir.appending(
                path: "\(stem)_tiltshift_\(UUID().uuidString.prefix(6)).jpg",
                directoryHint: .notDirectory
            )

            let loaded: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                loadOrientedCGImage(from: src.url, context: ciContext)
            }
            guard let cgImage = loaded else { continue }

            let base = CIImage(cgImage: cgImage)
            let w = base.extent.width
            let h = base.extent.height

            // Build vertical blur mask: white (blurred) at top/bottom, black (sharp) in center band
            guard let topGrad = CIFilter(name: "CILinearGradient"),
                  let botGrad = CIFilter(name: "CILinearGradient"),
                  let addComp = CIFilter(name: "CIAdditionCompositing"),
                  let varBlur = CIFilter(name: "CIMaskedVariableBlur") else {
                continue
            }

            topGrad.setValue(CIVector(x: 0, y: h * 0.78), forKey: "inputPoint0")
            topGrad.setValue(CIColor(red: 1, green: 1, blue: 1, alpha: 1), forKey: "inputColor0")
            topGrad.setValue(CIVector(x: 0, y: h * 0.56), forKey: "inputPoint1")
            topGrad.setValue(CIColor(red: 0, green: 0, blue: 0, alpha: 1), forKey: "inputColor1")

            botGrad.setValue(CIVector(x: 0, y: h * 0.22), forKey: "inputPoint0")
            botGrad.setValue(CIColor(red: 1, green: 1, blue: 1, alpha: 1), forKey: "inputColor0")
            botGrad.setValue(CIVector(x: 0, y: h * 0.44), forKey: "inputPoint1")
            botGrad.setValue(CIColor(red: 0, green: 0, blue: 0, alpha: 1), forKey: "inputColor1")

            guard let topImg = topGrad.outputImage?.cropped(to: base.extent),
                  let botImg = botGrad.outputImage?.cropped(to: base.extent) else {
                continue
            }
            addComp.setValue(topImg, forKey: kCIInputImageKey)
            addComp.setValue(botImg, forKey: kCIInputBackgroundImageKey)
            guard let maskImg = addComp.outputImage?.cropped(to: base.extent) else { continue }

            varBlur.setValue(base.clampedToExtent(), forKey: kCIInputImageKey)
            varBlur.setValue(maskImg, forKey: "inputMask")
            varBlur.setValue(max(12.0, min(w, h) * 0.018), forKey: kCIInputRadiusKey)

            var current = (varBlur.outputImage ?? base).cropped(to: base.extent)
            if let vibrance = CIFilter(name: "CIVibrance") {
                vibrance.setValue(current, forKey: kCIInputImageKey)
                vibrance.setValue(0.42, forKey: kCIInputAmountKey)
                if let out = vibrance.outputImage { current = out.cropped(to: base.extent) }
            }

            if let finalCG = ciContext.createCGImage(current, from: base.extent),
               writeCGImage(finalCG, to: destURL, utType: .jpeg) {
                outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_tiltshift.jpg"))
            }
        }

        if outputs.isEmpty { throw StudioAdvancedEngineError.imageProcessingFailed }
        return outputs
    }

    // MARK: - Shared Helpers

    private static func makeFilteredVideoComposition(
        for asset: AVAsset,
        renderSize: CGSize? = nil,
        applier: @escaping @Sendable (AVCIImageFilteringParameters) -> CIImage
    ) async throws -> AVVideoComposition {
        let base = try await AVVideoComposition(applyingFiltersTo: asset) { params in
            AVCIImageFilteringResult(resultImage: applier(params))
        }
        guard let renderSize else { return base }
        var config = AVVideoComposition.Configuration()
        config.customVideoCompositorClass = base.customVideoCompositorClass
        config.frameDuration = base.frameDuration
        config.instructions = base.instructions
        config.renderSize = renderSize
        return AVVideoComposition(configuration: config)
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
            .appending(path: "studio_adv_\(UUID().uuidString).\(ext)", directoryHint: .notDirectory)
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

    private static func encodeJPEGData(from cgImage: CGImage, quality: Double) -> Data? {
        let mutableData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(mutableData, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, cgImage, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return mutableData as Data
    }

    private static func makeLetterboxedPixelBuffer(from cgImage: CGImage, canvasSize: CGSize) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let attrs: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true
        ]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            Int(canvasSize.width),
            Int(canvasSize.height),
            kCVPixelFormatType_32ARGB,
            attrs as CFDictionary,
            &buffer
        )
        guard status == kCVReturnSuccess, let pixelBuffer = buffer else { return nil }

        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: baseAddress,
                  width: Int(canvasSize.width),
                  height: Int(canvasSize.height),
                  bitsPerComponent: 8,
                  bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
              ) else {
            return nil
        }

        ctx.setFillColor(CGColor(red: 0.04, green: 0.04, blue: 0.05, alpha: 1))
        ctx.fill(CGRect(origin: .zero, size: canvasSize))

        let imgW = CGFloat(cgImage.width)
        let imgH = CGFloat(cgImage.height)
        let scale = min(canvasSize.width / max(imgW, 1), canvasSize.height / max(imgH, 1))
        let drawW = imgW * scale
        let drawH = imgH * scale
        let drawRect = CGRect(
            x: (canvasSize.width - drawW) / 2,
            y: (canvasSize.height - drawH) / 2,
            width: drawW,
            height: drawH
        )
        ctx.interpolationQuality = .high
        ctx.draw(cgImage, in: drawRect)
        return pixelBuffer
    }

    // MARK: - 117. Vision Aesthetics & Face Capture Quality Best-Photo Picker

    static func pickBestPhotos(
        _ files: [IntentFile],
        topCount: Int = 3
    ) async throws -> (outputs: [StudioOutputFile], reportText: String) {
        guard !files.isEmpty else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext()

        struct ScoredPhoto {
            let file: IntentFile
            let aestheticScore: Float
            let faceQuality: Float?
            let isUtility: Bool
            let compositeScore: Float
        }

        var scored: [ScoredPhoto] = []
        for file in files.prefix(40) {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "jpg")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let loadedCG: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                loadOrientedCGImage(from: src.url, context: ciContext)
            }
            guard let cgImage = loadedCG else { continue }

            let aestheticsRequest = CalculateImageAestheticsScoresRequest()
            let aesthetics = try? await aestheticsRequest.perform(on: cgImage)
            let aestheticScore = aesthetics?.overallScore ?? 0.0
            let isUtility = aesthetics?.isUtility ?? false

            let faceRequest = DetectFaceCaptureQualityRequest()
            let faces = (try? await faceRequest.perform(on: cgImage)) ?? []
            let faceScores = faces.compactMap { $0.captureQuality?.score }
            let avgFaceQuality: Float? = faceScores.isEmpty
                ? nil
                : faceScores.reduce(0, +) / Float(faceScores.count)

            // Composite score favors high aesthetic score + crisp face quality while penalizing utility/blurry shots
            var composite = aestheticScore
            if let avgFaceQuality {
                composite += (avgFaceQuality - 0.5) * 0.45
            }
            if isUtility {
                composite -= 0.75
            }

            scored.append(ScoredPhoto(
                file: file,
                aestheticScore: aestheticScore,
                faceQuality: avgFaceQuality,
                isUtility: isUtility,
                compositeScore: composite
            ))
        }

        guard !scored.isEmpty else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        scored.sort { $0.compositeScore > $1.compositeScore }
        let targetCount = max(1, min(topCount, scored.count))
        let winners = Array(scored.prefix(targetCount))

        var outputs: [StudioOutputFile] = []
        for (rankIdx, winner) in winners.enumerated() {
            try Task.checkCancellation()
            let src = try materialize(winner.file, fallbackExtension: "jpg")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let ext = src.url.pathExtension.isEmpty ? "jpg" : src.url.pathExtension
            let stem = safeStem(from: winner.file.filename, fallback: "photo")
            let destURL = outputDir.appending(
                path: "top\(rankIdx + 1)_\(stem)_\(UUID().uuidString.prefix(5)).\(ext)",
                directoryHint: .notDirectory
            )
            try SecurityScopedResourceAccess.withAccess(to: src.url) {
                try? OutputPathUtilities.removeFileIfExists(at: destURL)
                try FileManager.default.copyItem(at: src.url, to: destURL)
            }
            outputs.append(makeOutputFile(url: destURL, filename: "Top\(rankIdx + 1)_\(stem).\(ext)"))
        }

        var reportLines: [String] = [
            "Vision Aesthetics Photo Ranking (Top \(targetCount) of \(scored.count)):"
        ]
        for (idx, item) in scored.enumerated() {
            let badge = idx < targetCount ? "★" : "•"
            let aesStr = String(format: "%+.2f", item.aestheticScore)
            var extras: [String] = ["aesthetics \(aesStr)"]
            if let fq = item.faceQuality {
                extras.append(String(format: "face quality %.0f%%", fq * 100))
            }
            if item.isUtility {
                extras.append("utility/blurry")
            }
            reportLines.append("\(badge) #\(idx + 1) \(item.file.filename) — \(extras.joined(separator: ", "))")
        }

        return (outputs, reportLines.joined(separator: "\n"))
    }

    // MARK: - 118. Vision Horizon Auto-Straighten (Zero Black Corners Inscribed Crop)

    static func straightenPhotoHorizon(
        _ files: [IntentFile]
    ) async throws -> (outputs: [StudioOutputFile], correctedCount: Int, summaryLines: [String]) {
        guard !files.isEmpty else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext()
        var outputs: [StudioOutputFile] = []
        var correctedCount = 0
        var summaryLines: [String] = []

        for file in files {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "jpg")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let stem = safeStem(from: file.filename, fallback: "leveled")
            let ext = src.url.pathExtension.lowercased() == "png" ? "png" : "jpg"
            let utType: UTType = ext == "png" ? .png : .jpeg
            let destURL = outputDir.appending(
                path: "\(stem)_leveled_\(UUID().uuidString.prefix(6)).\(ext)",
                directoryHint: .notDirectory
            )

            let loadedCG: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                loadOrientedCGImage(from: src.url, context: ciContext)
            }
            guard let cgImage = loadedCG else { continue }

            let horizonRequest = DetectHorizonRequest()
            let observation = try? await horizonRequest.perform(on: cgImage)
            let angleRadians = observation?.angle.converted(to: .radians).value ?? 0.0
            let absAngle = abs(angleRadians)

            let finalCG: CGImage?
            if absAngle > 0.005 && absAngle < (.pi / 4.0) {
                correctedCount += 1
                let baseCI = CIImage(cgImage: cgImage)
                let w = baseCI.extent.width
                let h = baseCI.extent.height
                let cx = baseCI.extent.midX
                let cy = baseCI.extent.midY

                let rotateTransform = CGAffineTransform(translationX: -cx, y: -cy)
                    .concatenating(CGAffineTransform(rotationAngle: CGFloat(-angleRadians)))
                    .concatenating(CGAffineTransform(translationX: cx, y: cy))
                let rotatedCI = baseCI.transformed(by: rotateTransform)

                // Largest inscribed axis-aligned rectangle of the original aspect ratio (zero black corners)
                let cosA = cos(absAngle)
                let sinA = sin(absAngle)
                let scaleW = w / (w * cosA + h * sinA)
                let scaleH = h / (w * sinA + h * cosA)
                let inscribedScale = min(scaleW, scaleH)
                let cropW = max(2, (w * inscribedScale).rounded(.down))
                let cropH = max(2, (h * inscribedScale).rounded(.down))
                let cropRect = CGRect(
                    x: rotatedCI.extent.midX - cropW / 2.0,
                    y: rotatedCI.extent.midY - cropH / 2.0,
                    width: cropW,
                    height: cropH
                )
                finalCG = ciContext.createCGImage(rotatedCI.cropped(to: cropRect), from: cropRect)
                let degrees = absAngle * 180.0 / .pi
                summaryLines.append(String(format: "%@: straightened %.1f°", file.filename, degrees))
            } else {
                finalCG = cgImage
                summaryLines.append("\(file.filename): already level")
            }

            if let finalCG, writeCGImage(finalCG, to: destURL, utType: utType) {
                outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_leveled.\(ext)"))
            }
        }

        if outputs.isEmpty { throw StudioAdvancedEngineError.imageProcessingFailed }
        return (outputs, correctedCount, summaryLines)
    }

    // MARK: - 119. PDF Keyword Highlighter (PDFKit Search + Native Highlight Annotations)

    static func highlightPDFKeywords(
        _ file: IntentFile,
        keywords: [String]
    ) async throws -> (output: StudioOutputFile, matchCount: Int, matchedPages: [Int]) {
        let cleanedKeywords = keywords
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !cleanedKeywords.isEmpty else {
            throw StudioAdvancedEngineError.invalidPDF
        }

        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "pdf")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "document")
        let destURL = outputDir.appending(
            path: "\(stem)_highlighted_\(UUID().uuidString.prefix(6)).pdf",
            directoryHint: .notDirectory
        )

        let (totalMatches, pageSet): (Int, Set<Int>) = try SecurityScopedResourceAccess.withAccess(to: src.url) {
            guard let doc = PDFDocument(url: src.url), doc.pageCount > 0 else {
                throw StudioAdvancedEngineError.invalidPDF
            }

            var matches = 0
            var pages = Set<Int>()

            for keyword in cleanedKeywords {
                try Task.checkCancellation()
                let selections = doc.findString(keyword, withOptions: [.caseInsensitive])
                for selection in selections {
                    for page in selection.pages {
                        let bounds = selection.bounds(for: page)
                        guard !bounds.isEmpty else { continue }
                        let annotation = PDFAnnotation(bounds: bounds, forType: .highlight, withProperties: nil)
                        #if canImport(AppKit)
                        annotation.color = NSColor.systemYellow.withAlphaComponent(0.45)
                        #elseif canImport(UIKit)
                        annotation.color = UIColor.systemYellow.withAlphaComponent(0.45)
                        #endif
                        page.addAnnotation(annotation)
                        matches += 1
                        let pageIdx = doc.index(for: page)
                        if pageIdx != NSNotFound {
                            pages.insert(pageIdx + 1)
                        }
                    }
                }
            }

            guard doc.write(to: destURL) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            return (matches, pages)
        }

        return (
            makeOutputFile(url: destURL, filename: "\(stem)_highlighted.pdf"),
            totalMatches,
            pageSet.sorted()
        )
    }

    // MARK: - 120. Apple SoundAnalysis On-Device Audio & Video Sound Event Classifier

    static func classifyAudioSounds(
        _ file: IntentFile,
        confidenceThreshold: Double = 0.35
    ) async throws -> String {
        #if canImport(SoundAnalysis)
        let src = try materialize(file, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        // SNAudioFileAnalyzer requires an audio-readable file; if input is a video container,
        // extract a lightweight temporary M4A track first.
        let ext = src.url.pathExtension.lowercased()
        let videoExts: Set<String> = ["mp4", "mov", "m4v", "mkv", "webm", "avi", "ts", "m2ts", "mts"]
        var tempAudioURL: URL?
        defer {
            if let tempAudioURL { try? OutputPathUtilities.removeFileIfExists(at: tempAudioURL) }
        }

        let analysisURL: URL
        if videoExts.contains(ext) {
            let extracted = URL.temporaryDirectory.appending(
                path: "StudioSoundAnalysis_\(UUID().uuidString.prefix(8)).m4a",
                directoryHint: .notDirectory
            )
            try await SecurityScopedResourceAccess.withAccess(to: src.url) {
                let asset = AVURLAsset(url: src.url)
                let audioTracks = try await asset.loadTracks(withMediaType: .audio)
                guard !audioTracks.isEmpty else {
                    throw StudioAdvancedEngineError.noAudioTrackFound
                }
                guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
                    throw StudioAdvancedEngineError.exportFailed
                }
                try await exporter.export(to: extracted, as: .m4a)
            }
            tempAudioURL = extracted
            analysisURL = extracted
        } else {
            analysisURL = src.url
        }

        final class SoundResultsObserver: NSObject, SNResultsObserving, @unchecked Sendable {
            struct Hit {
                let label: String
                let confidence: Double
                let start: Double
                let end: Double
            }
            let threshold: Double
            let lock = NSLock()
            var hits: [Hit] = []
            var error: Error?
            init(threshold: Double) { self.threshold = threshold }

            func request(_ request: any SNRequest, didProduce result: any SNResult) {
                guard let classificationResult = result as? SNClassificationResult else { return }
                let startSec = CMTimeGetSeconds(classificationResult.timeRange.start)
                let durSec = CMTimeGetSeconds(classificationResult.timeRange.duration)
                let endSec = startSec + max(0.25, durSec)
                let topMatches = classificationResult.classifications
                    .filter { $0.confidence >= threshold }
                    .prefix(3)
                guard !topMatches.isEmpty else { return }
                lock.lock()
                for item in topMatches {
                    hits.append(Hit(
                        label: item.identifier,
                        confidence: item.confidence,
                        start: max(0, startSec),
                        end: max(startSec, endSec)
                    ))
                }
                lock.unlock()
            }

            func request(_ request: any SNRequest, didFailWithError error: any Error) {
                lock.lock()
                self.error = error
                lock.unlock()
            }
        }

        let observer = SoundResultsObserver(threshold: max(0.15, min(confidenceThreshold, 0.90)))
        let request = try SNClassifySoundRequest(classifierIdentifier: .version1)
        request.windowDuration = CMTime(seconds: 1.5, preferredTimescale: 600)
        request.overlapFactor = 0.5

        try SecurityScopedResourceAccess.withAccess(to: analysisURL) {
            let analyzer = try SNAudioFileAnalyzer(url: analysisURL)
            try analyzer.add(request, withObserver: observer)
            analyzer.analyze()
        }

        if let err = observer.error {
            throw err
        }

        // Aggregate hits by label into peak confidence + merged time spans
        struct AggregatedSound {
            let label: String
            var peakConfidence: Double
            var spans: [(Double, Double)]
            var totalDuration: Double {
                spans.reduce(0) { $0 + max(0, $1.1 - $1.0) }
            }
        }

        var byLabel: [String: AggregatedSound] = [:]
        for hit in observer.hits.sorted(by: { $0.start < $1.start }) {
            var agg = byLabel[hit.label] ?? AggregatedSound(label: hit.label, peakConfidence: 0, spans: [])
            agg.peakConfidence = max(agg.peakConfidence, hit.confidence)
            if let last = agg.spans.last, hit.start <= last.1 + 1.5 {
                agg.spans[agg.spans.count - 1] = (last.0, max(last.1, hit.end))
            } else {
                agg.spans.append((hit.start, hit.end))
            }
            byLabel[hit.label] = agg
        }

        let ranked = byLabel.values.sorted {
            if abs($0.peakConfidence - $1.peakConfidence) > 0.08 {
                return $0.peakConfidence > $1.peakConfidence
            }
            return $0.totalDuration > $1.totalDuration
        }

        guard !ranked.isEmpty else {
            return "No distinct sound events detected above \(Int((confidenceThreshold * 100).rounded()))% confidence in \(file.filename)."
        }

        func formatTS(_ seconds: Double) -> String {
            let total = max(0, Int(seconds.rounded()))
            return String(format: "%d:%02d", total / 60, total % 60)
        }

        var lines: [String] = ["On-Device SoundAnalysis Report (\(file.filename)):"]
        for item in ranked.prefix(12) {
            let prettyLabel = item.label
                .replacingOccurrences(of: "_", with: " ")
                .capitalized
            let pct = Int((item.peakConfidence * 100).rounded())
            let spanSummary = item.spans.prefix(4)
                .map { "\(formatTS($0.0))–\(formatTS($0.1))" }
                .joined(separator: ", ")
            let suffix = item.spans.count > 4 ? " (+\(item.spans.count - 4) more)" : ""
            lines.append("• \(prettyLabel) — peak \(pct)% (\(spanSummary)\(suffix))")
        }
        return lines.joined(separator: "\n")
        #else
        throw StudioAdvancedEngineError.exportFailed
        #endif
    }

    // MARK: - 121. Vision Visual Similarity & Duplicate Photo Clusterer (FeaturePrint + Aesthetics)

    static func findSimilarPhotos(
        _ files: [IntentFile],
        maxDistance: Float = 0.65
    ) async throws -> (outputs: [StudioOutputFile], reportText: String, duplicateGroupsCount: Int) {
        guard files.count >= 2 else {
            throw StudioAdvancedEngineError.needsAtLeastTwoImages
        }

        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext()
        let threshold = max(0.15, min(maxDistance, 1.5))

        struct AnalyzedPhoto {
            let index: Int
            let file: IntentFile
            let featurePrint: FeaturePrintObservation
            let aestheticScore: Float
        }

        var analyzed: [AnalyzedPhoto] = []
        for (idx, file) in files.prefix(40).enumerated() {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "jpg")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let loadedCG: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                loadOrientedCGImage(from: src.url, context: ciContext)
            }
            guard let cgImage = loadedCG else { continue }

            let fpRequest = GenerateImageFeaturePrintRequest()
            guard let fp = try? await fpRequest.perform(on: cgImage) else { continue }
            let aesRequest = CalculateImageAestheticsScoresRequest()
            let aesScore = (try? await aesRequest.perform(on: cgImage))?.overallScore ?? 0.0

            analyzed.append(AnalyzedPhoto(
                index: idx,
                file: file,
                featurePrint: fp,
                aestheticScore: aesScore
            ))
        }

        guard analyzed.count >= 2 else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        // Union-Find clustering for near-duplicate / burst photos
        var parent = Array(0..<analyzed.count)
        func find(_ x: Int) -> Int {
            var cur = x
            while parent[cur] != cur {
                parent[cur] = parent[parent[cur]]
                cur = parent[cur]
            }
            return cur
        }
        func union(_ a: Int, _ b: Int) {
            let ra = find(a)
            let rb = find(b)
            if ra != rb { parent[rb] = ra }
        }

        for i in 0..<analyzed.count {
            for j in (i + 1)..<analyzed.count {
                if let dist = try? analyzed[i].featurePrint.distance(to: analyzed[j].featurePrint),
                   dist <= Double(threshold) {
                    union(i, j)
                }
            }
        }

        var clustersByRoot: [Int: [AnalyzedPhoto]] = [:]
        for i in 0..<analyzed.count {
            clustersByRoot[find(i), default: []].append(analyzed[i])
        }

        let orderedClusters = clustersByRoot.values.sorted { ($0.first?.index ?? 0) < ($1.first?.index ?? 0) }
        var keepers: [AnalyzedPhoto] = []
        var duplicateGroupLines: [String] = []
        var dupGroups = 0

        for cluster in orderedClusters {
            let sortedByQuality = cluster.sorted { $0.aestheticScore > $1.aestheticScore }
            guard let best = sortedByQuality.first else { continue }
            keepers.append(best)
            if sortedByQuality.count >= 2 {
                dupGroups += 1
                let others = sortedByQuality.dropFirst().map(\.file.filename).joined(separator: ", ")
                duplicateGroupLines.append(
                    "Group \(dupGroups): Keep ★ \(best.file.filename) (score \(String(format: "%+.2f", best.aestheticScore))) · Similar: \(others)"
                )
            }
        }

        var outputs: [StudioOutputFile] = []
        for keeper in keepers {
            try Task.checkCancellation()
            let src = try materialize(keeper.file, fallbackExtension: "jpg")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }
            let ext = src.url.pathExtension.isEmpty ? "jpg" : src.url.pathExtension
            let stem = safeStem(from: keeper.file.filename, fallback: "photo")
            let destURL = outputDir.appending(
                path: "\(stem)_unique_\(UUID().uuidString.prefix(5)).\(ext)",
                directoryHint: .notDirectory
            )
            try SecurityScopedResourceAccess.withAccess(to: src.url) {
                try? OutputPathUtilities.removeFileIfExists(at: destURL)
                try FileManager.default.copyItem(at: src.url, to: destURL)
            }
            outputs.append(makeOutputFile(url: destURL, filename: "\(stem).\(ext)"))
        }

        var report: [String] = [
            "Vision Visual Similarity Scan (\(analyzed.count) photos -> \(keepers.count) unique keeper(s), \(dupGroups) similar group(s)):"
        ]
        if duplicateGroupLines.isEmpty {
            report.append("All \(analyzed.count) photos are visually distinct (no near-duplicates detected).")
        } else {
            report.append(contentsOf: duplicateGroupLines)
        }

        return (outputs, report.joined(separator: "\n"), dupGroups)
    }

    // MARK: - 122. Vision Video Scene-Change & Slide-Transition Detector (FeaturePrint Keyframes)

    static func detectVideoScenes(
        _ file: IntentFile,
        sensitivity: Float = 0.65,
        exportKeyframes: Bool = true
    ) async throws -> (outputs: [StudioOutputFile], reportText: String, sceneCount: Int) {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let threshold = max(0.25, min(sensitivity, 1.4))

        struct DetectedScene {
            let index: Int
            let timestampSeconds: Double
            let visualDelta: Float?
            let image: CGImage
        }

        let scenes: [DetectedScene] = try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            let duration = try await asset.load(.duration)
            let totalSec = CMTimeGetSeconds(duration)
            guard totalSec.isFinite, totalSec > 0.2 else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }

            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 1280, height: 720)
            generator.requestedTimeToleranceBefore = CMTime(seconds: 0.35, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 0.35, preferredTimescale: 600)

            // Sample up to 48 evenly distributed points across the video
            let sampleCount = max(4, min(48, Int(ceil(totalSec / max(1.0, totalSec / 40.0)))))
            var captured: [DetectedScene] = []
            var previousFP: FeaturePrintObservation?

            for idx in 0..<sampleCount {
                try Task.checkCancellation()
                let t = (Double(idx) / Double(max(1, sampleCount - 1))) * max(0, totalSec - 0.1)
                guard let frame = try? await generator.image(at: CMTime(seconds: t, preferredTimescale: 600)) else {
                    continue
                }
                let fpReq = GenerateImageFeaturePrintRequest()
                guard let fp = try? await fpReq.perform(on: frame.image) else { continue }

                if let prev = previousFP {
                    if let dist = try? prev.distance(to: fp),
                       dist >= Double(threshold) && captured.count < 24 {
                        captured.append(DetectedScene(
                            index: captured.count + 1,
                            timestampSeconds: t,
                            visualDelta: Float(dist),
                            image: frame.image
                        ))
                        previousFP = fp
                    }
                } else {
                    captured.append(DetectedScene(
                        index: 1,
                        timestampSeconds: t,
                        visualDelta: nil,
                        image: frame.image
                    ))
                    previousFP = fp
                }
            }
            return captured
        }

        guard !scenes.isEmpty else {
            throw StudioAdvancedEngineError.noVideoTrackFound
        }

        func formatTS(_ seconds: Double) -> String {
            let total = max(0, Int(seconds.rounded()))
            return String(format: "%d:%02d", total / 60, total % 60)
        }

        var outputs: [StudioOutputFile] = []
        var lines: [String] = [
            "Vision Scene / Slide Chapters (\(file.filename) · \(scenes.count) scene(s) detected):"
        ]

        for scene in scenes {
            let ts = formatTS(scene.timestampSeconds)
            if let delta = scene.visualDelta {
                lines.append(String(format: "• %@ — Scene %d (visual change Δ %.2f)", ts, scene.index, delta))
            } else {
                lines.append("• \(ts) — Scene 1 (Opening)")
            }

            if exportKeyframes {
                let destURL = outputDir.appending(
                    path: "\(stem)_scene\(scene.index)_\(UUID().uuidString.prefix(5)).png",
                    directoryHint: .notDirectory
                )
                if writeCGImage(scene.image, to: destURL, utType: .png) {
                    outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_scene\(scene.index)_\(ts.replacingOccurrences(of: ":", with: "-")).png"))
                }
            }
        }

        return (outputs, lines.joined(separator: "\n"), scenes.count)
    }

    // MARK: - 123. Vision Spatial OCR Table-to-CSV Extractor (Images & Scanned PDFs)

    static func extractTableToCSV(
        _ files: [IntentFile]
    ) async throws -> (output: StudioOutputFile, markdownPreview: String, rowCount: Int) {
        guard !files.isEmpty else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let ciContext = CIContext()
        var targetImages: [CGImage] = []

        for file in files.prefix(6) {
            try Task.checkCancellation()
            let ext = URL(filePath: file.filename).pathExtension.lowercased()
            if ext == "pdf" {
                let rendered = try await renderPDFToImages(file, format: .jpeg, scale: 1.8, startPage: 1, endPage: 3)
                defer {
                    for tmp in rendered { try? OutputPathUtilities.removeFileIfExists(at: tmp.url) }
                }
                for pageFile in rendered {
                    if let cg = loadOrientedCGImage(from: pageFile.url, context: ciContext) {
                        targetImages.append(cg)
                    }
                }
            } else {
                let src = try materialize(file, fallbackExtension: "png")
                defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }
                let loaded: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                    loadOrientedCGImage(from: src.url, context: ciContext)
                }
                if let loaded { targetImages.append(loaded) }
            }
        }

        guard !targetImages.isEmpty else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        struct OCRCell {
            let text: String
            let minX: CGFloat
            let midY: CGFloat
            let height: CGFloat
        }

        var allRows: [[String]] = []
        for cgImage in targetImages {
            try Task.checkCancellation()
            // 1. Primary path: Apple Vision iOS 26 / macOS 26 structured DocumentObservation table parser
            if let nativeRows = await StudioModernAppleEngines.extractNativeVisionTableRows(from: cgImage),
               !nativeRows.isEmpty {
                allRows.append(contentsOf: nativeRows)
                continue
            }
            // 2. Fallback: Spatial OCR row clustering for borderless or sparse tables
            var req = RecognizeTextRequest()
            req.recognitionLevel = .accurate
            req.automaticallyDetectsLanguage = true
            let observations = (try? await req.perform(on: cgImage)) ?? []
            var cells: [OCRCell] = []
            for obs in observations {
                guard let candidate = obs.topCandidates(1).first else { continue }
                let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                let box = obs.boundingBox.cgRect
                cells.append(OCRCell(text: text, minX: box.minX, midY: box.midY, height: max(box.height, 0.01)))
            }

            // Sort top-to-bottom (Vision lower-left origin => descending midY)
            cells.sort { $0.midY > $1.midY }
            var rowBuckets: [[OCRCell]] = []
            for cell in cells {
                if let lastIdx = rowBuckets.indices.last {
                    let avgY = rowBuckets[lastIdx].map(\.midY).reduce(0, +) / CGFloat(rowBuckets[lastIdx].count)
                    let avgH = rowBuckets[lastIdx].map(\.height).reduce(0, +) / CGFloat(rowBuckets[lastIdx].count)
                    if abs(cell.midY - avgY) <= max(0.014, avgH * 0.65) {
                        rowBuckets[lastIdx].append(cell)
                        continue
                    }
                }
                rowBuckets.append([cell])
            }

            for bucket in rowBuckets {
                let ordered = bucket.sorted { $0.minX < $1.minX }.map(\.text)
                if !ordered.isEmpty {
                    allRows.append(ordered)
                }
            }
        }

        guard !allRows.isEmpty else {
            throw StudioAdvancedEngineError.exportFailed
        }

        let maxCols = allRows.map(\.count).max() ?? 1
        let normalizedRows = allRows.map { row -> [String] in
            if row.count >= maxCols { return row }
            return row + Array(repeating: "", count: maxCols - row.count)
        }

        let csvText = normalizedRows
            .map { row in row.map(escapeCSVCell).joined(separator: ",") }
            .joined(separator: "\n")

        let stem = safeStem(from: files[0].filename, fallback: "ExtractedTable")
        let csvFile = try saveTextDocument(title: "\(stem)_table", content: csvText, fileExtension: "csv")

        var mdLines: [String] = []
        if let header = normalizedRows.first {
            mdLines.append("| " + header.map { $0.replacingOccurrences(of: "|", with: "/") }.joined(separator: " | ") + " |")
            mdLines.append("| " + Array(repeating: "---", count: maxCols).joined(separator: " | ") + " |")
            for row in normalizedRows.dropFirst().prefix(25) {
                mdLines.append("| " + row.map { $0.replacingOccurrences(of: "|", with: "/") }.joined(separator: " | ") + " |")
            }
            if normalizedRows.count > 26 {
                mdLines.append("\n… (\(normalizedRows.count - 26) more rows saved in \(csvFile.filename))")
            }
        }

        return (csvFile, mdLines.joined(separator: "\n"), normalizedRows.count)
    }
}

// MARK: - Codex-Grade Custom FFmpeg Pipeline Engine & Rich File Context Prober

nonisolated struct StudioCustomFFmpegRequest: Sendable {
    let outputExtension: String
    let videoFilter: String?
    let audioFilter: String?
    let filterComplex: String?
    let mapStreams: [String]?
    let videoCodec: String?
    let videoProfile: String?
    let audioCodec: String?
    let subtitleCodec: String?
    let subtitleLanguage: String?
    let videoBitrateKbps: Int?
    let audioBitrateKbps: Int?
    let quality: Int?
    let sampleRateHz: Int?
    let audioChannels: Int?
    let frameRate: Double?
    let startSeconds: Double?
    let durationSeconds: Double?
    let audioDelaySeconds: Double?
    let subtitleDelaySeconds: Double?
    let pixelFormat: String?
    let toneMapHDRToSDR: Bool
    let preserveHDR10Bit: Bool
    let stripMetadata: Bool
    let metadataTitle: String?
    let metadataTags: String?
    let attachCoverArt: Bool
    let disableAudio: Bool
    let disableVideo: Bool
    let disableSubtitles: Bool
    let targetSizeMB: Double?
    let preserveAlpha: Bool

    init(
        outputExtension: String,
        videoFilter: String? = nil,
        audioFilter: String? = nil,
        filterComplex: String? = nil,
        mapStreams: [String]? = nil,
        videoCodec: String? = nil,
        videoProfile: String? = nil,
        audioCodec: String? = nil,
        subtitleCodec: String? = nil,
        subtitleLanguage: String? = nil,
        videoBitrateKbps: Int? = nil,
        audioBitrateKbps: Int? = nil,
        quality: Int? = nil,
        sampleRateHz: Int? = nil,
        audioChannels: Int? = nil,
        frameRate: Double? = nil,
        startSeconds: Double? = nil,
        durationSeconds: Double? = nil,
        audioDelaySeconds: Double? = nil,
        subtitleDelaySeconds: Double? = nil,
        pixelFormat: String? = nil,
        toneMapHDRToSDR: Bool = false,
        preserveHDR10Bit: Bool = false,
        stripMetadata: Bool = false,
        metadataTitle: String? = nil,
        metadataTags: String? = nil,
        attachCoverArt: Bool = false,
        disableAudio: Bool = false,
        disableVideo: Bool = false,
        disableSubtitles: Bool = false,
        targetSizeMB: Double? = nil,
        preserveAlpha: Bool = false
    ) {
        self.outputExtension = outputExtension
        self.videoFilter = videoFilter
        self.audioFilter = audioFilter
        self.filterComplex = filterComplex
        self.mapStreams = mapStreams
        self.videoCodec = videoCodec
        self.videoProfile = videoProfile
        self.audioCodec = audioCodec
        self.subtitleCodec = subtitleCodec
        self.subtitleLanguage = subtitleLanguage
        self.videoBitrateKbps = videoBitrateKbps
        self.audioBitrateKbps = audioBitrateKbps
        self.quality = quality
        self.sampleRateHz = sampleRateHz
        self.audioChannels = audioChannels
        self.frameRate = frameRate
        self.startSeconds = startSeconds
        self.durationSeconds = durationSeconds
        self.audioDelaySeconds = audioDelaySeconds
        self.subtitleDelaySeconds = subtitleDelaySeconds
        self.pixelFormat = pixelFormat
        self.toneMapHDRToSDR = toneMapHDRToSDR
        self.preserveHDR10Bit = preserveHDR10Bit
        self.stripMetadata = stripMetadata
        self.metadataTitle = metadataTitle
        self.metadataTags = metadataTags
        self.attachCoverArt = attachCoverArt
        self.disableAudio = disableAudio
        self.disableVideo = disableVideo
        self.disableSubtitles = disableSubtitles
        self.targetSizeMB = targetSizeMB
        self.preserveAlpha = preserveAlpha
    }
}

nonisolated extension StudioAdvancedEngines {
    private static let allowedCustomExtensions: Set<String> = [
        "mp4", "mov", "mkv", "webm", "gif", "m4v", "ts",
        "avi", "flv", "wmv", "mxf", "3gp", "apng",
        "mp3", "m4a", "m4r", "wav", "flac", "opus", "ogg", "aac", "aiff", "aif", "caf", "ac3",
        "png", "jpg", "jpeg", "webp", "heic", "heif", "avif", "tiff", "tif", "bmp",
        "srt", "vtt", "ass"
    ]

    private static let blockedFilterTokens: [String] = [
        "movie=", "amovie=", "sendcmd", "asendcmd", "zmq", "azmq",
        "http://", "https://", "file:", "pipe:", "concat:", "`", "$("
    ]

    private static let allowedMetadataKeys: Set<String> = [
        "title", "artist", "album", "album_artist", "date", "year",
        "genre", "track", "disc", "comment", "composer", "copyright",
        "language", "description"
    ]

    private static func isSubtitleFile(_ file: IntentFile) -> Bool {
        let ext = URL(filePath: file.filename).pathExtension.lowercased()
        return ["srt", "vtt", "ass", "ssa"].contains(ext)
    }

    /// Inspects exact FFmpeg stream indices (`0:v:0`, `0:a:0`, `0:s:0`), language tags, codecs,
    /// container metadata, and chapters for every attached media file so `-map` can be chosen accurately.
    static func inspectMediaStreams(_ files: [IntentFile]) async throws -> String {
        guard !files.isEmpty else {
            throw StudioAdvancedEngineError.exportFailed
        }
        guard let ffmpegContext = VideoConversionEngine.makeFFmpegExecutionContext() else {
            throw ConversionError.ffmpegUnavailable
        }

        var sections: [String] = []

        for (fileIndex, file) in files.prefix(12).enumerated() {
            try Task.checkCancellation()
            let fallbackExt = URL(filePath: file.filename).pathExtension.isEmpty ? "mp4" : URL(filePath: file.filename).pathExtension
            let src = try materialize(file, fallbackExtension: fallbackExt)
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let rawOutput: String = try await VideoConversionEngine.withStagedFFmpegInput(for: src.url) { stagedInputURL in
                let result = try await ffmpegContext.runtime.runCommand(
                    arguments: ["-hide_banner", "-i", stagedInputURL.path(percentEncoded: false)],
                    outputLineHandler: nil
                )
                return result.output
            }

            let lines = rawOutput.split(whereSeparator: \.isNewline).map(String.init)
            var durationLine: String?
            var containerLine: String?
            var metadataLines: [String] = []
            var streamLines: [String] = []
            var chapterLines: [String] = []

            var inGlobalMetadata = false
            var inChapters = false
            var vCount = 0
            var aCount = 0
            var sCount = 0

            for line in lines {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("Input #0,") {
                    containerLine = trimmed
                        .replacingOccurrences(of: "Input #0, ", with: "")
                        .components(separatedBy: ", from ").first
                    inGlobalMetadata = false
                    inChapters = false
                    continue
                }
                if trimmed == "Metadata:" && streamLines.isEmpty && !inChapters {
                    inGlobalMetadata = true
                    continue
                }
                if trimmed.hasPrefix("Duration:") {
                    durationLine = trimmed
                    inGlobalMetadata = false
                    inChapters = false
                    continue
                }
                if trimmed == "Chapters:" {
                    inChapters = true
                    inGlobalMetadata = false
                    continue
                }
                if trimmed.hasPrefix("Stream #0:") {
                    inGlobalMetadata = false
                    inChapters = false
                    let mapSelector: String
                    if trimmed.contains(": Video:") {
                        mapSelector = "0:v:\(vCount)"
                        vCount += 1
                    } else if trimmed.contains(": Audio:") {
                        mapSelector = "0:a:\(aCount)"
                        aCount += 1
                    } else if trimmed.contains(": Subtitle:") {
                        mapSelector = "0:s:\(sCount)"
                        sCount += 1
                    } else {
                        mapSelector = "0:\(streamLines.count)"
                    }
                    streamLines.append("- `\(mapSelector)` — \(trimmed)")
                    continue
                }
                if inGlobalMetadata {
                    if let colon = trimmed.firstIndex(of: ":") {
                        let key = trimmed[..<colon].trimmingCharacters(in: .whitespaces)
                        let val = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                        if !key.isEmpty, !val.isEmpty, metadataLines.count < 10 {
                            metadataLines.append("\(key): \(val)")
                        }
                    }
                    continue
                }
                if inChapters && chapterLines.count < 25 {
                    if trimmed.hasPrefix("Chapter #") {
                        chapterLines.append(trimmed)
                    } else if trimmed.lowercased().hasPrefix("title"), !chapterLines.isEmpty {
                        let titleVal = trimmed.components(separatedBy: ":").dropFirst().joined(separator: ":").trimmingCharacters(in: .whitespaces)
                        if !titleVal.isEmpty {
                            chapterLines[chapterLines.count - 1] += " — \(titleVal)"
                        }
                    }
                }
            }

            var block: [String] = ["### [\(fileIndex + 1)] \(file.filename)"]
            if let containerLine, !containerLine.isEmpty {
                block.append("Container: \(containerLine)")
            }
            if let durationLine {
                block.append(durationLine)
            }
            if !streamLines.isEmpty {
                block.append("Streams (\(streamLines.count)):")
                block.append(contentsOf: streamLines)
            } else {
                block.append("Streams: none detected by FFmpeg.")
            }
            if !metadataLines.isEmpty {
                block.append("Metadata: " + metadataLines.joined(separator: " | "))
            }
            if !chapterLines.isEmpty {
                block.append("Chapters (\(chapterLines.count)):")
                block.append(contentsOf: chapterLines.map { "- \($0)" })
            }
            sections.append(block.joined(separator: "\n"))
        }

        return sections.joined(separator: "\n\n")
    }

    /// Runs a safe, sandboxed, LGPL-compliant universal FFmpeg pipeline supporting both
    /// single-file batch processing and multi-input `-filter_complex` / `-map` compositing,
    /// soft subtitle muxing, audio/subtitle `-itsoffset` sync, cover art attachment,
    /// HDR-to-SDR tone-mapping, quality-based encoding, ProRes/H.264 profiles, rich metadata, and subtitle extraction.
    static func runCustomFFmpegPipeline(
        _ files: [IntentFile],
        request: StudioCustomFFmpegRequest,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [StudioOutputFile] {
        guard !files.isEmpty else {
            throw StudioAdvancedEngineError.exportFailed
        }
        guard let ffmpegContext = VideoConversionEngine.makeFFmpegExecutionContext() else {
            throw ConversionError.ffmpegUnavailable
        }

        let cleanExt = request.outputExtension
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard allowedCustomExtensions.contains(cleanExt) else {
            throw ConversionError.ffmpegFailed(
                -1,
                "Unsupported output extension '.\(cleanExt)'. Use a supported video, audio, image, or subtitle extension."
            )
        }
        let targetExt: String = switch cleanExt {
        case "tif": "tiff"
        case "aif": "aiff"
        default: cleanExt
        }

        if let vf = request.videoFilter, isUnsafeFilterGraph(vf) {
            throw ConversionError.ffmpegFailed(-1, "Unsupported or unsafe video filter expression.")
        }
        if let af = request.audioFilter, isUnsafeFilterGraph(af) {
            throw ConversionError.ffmpegFailed(-1, "Unsupported or unsafe audio filter expression.")
        }
        if let fc = request.filterComplex, isUnsafeFilterGraph(fc) {
            throw ConversionError.ffmpegFailed(-1, "Unsupported or unsafe filter_complex expression.")
        }

        let audioOnlyExtensions: Set<String> = ["mp3", "m4a", "m4r", "wav", "flac", "opus", "ogg", "aac", "aiff", "caf", "ac3"]
        let imageOnlyExtensions: Set<String> = ["png", "jpg", "jpeg", "webp", "heic", "heif", "avif", "tiff", "bmp"]
        let subtitleOnlyExtensions: Set<String> = ["srt", "vtt", "ass"]
        let isSubtitleExport = subtitleOnlyExtensions.contains(targetExt)
        let isAudioOnlyTarget = audioOnlyExtensions.contains(targetExt)

        // Include video, audio, image, AND subtitle files (.srt/.vtt/.ass) so soft subtitle muxing works cleanly
        let mediaOnlyFiles = files.filter {
            StudioWorkspaceModel.isVideoFile($0)
                || StudioWorkspaceModel.isAudioFile($0)
                || StudioWorkspaceModel.isImageFile($0)
                || isSubtitleFile($0)
        }
        var targetFiles = mediaOnlyFiles.isEmpty ? files : mediaOnlyFiles

        let hasVideoInput = targetFiles.contains { StudioWorkspaceModel.isVideoFile($0) }
        let hasAudioInput = targetFiles.contains { StudioWorkspaceModel.isAudioFile($0) }
        let hasSubtitleInput = targetFiles.contains { isSubtitleFile($0) }
        let hasImageInput = targetFiles.contains { StudioWorkspaceModel.isImageFile($0) }

        let isAnimatedWebPTarget = (targetExt == "webp" && hasVideoInput)
        let isStaticImageTarget = imageOnlyExtensions.contains(targetExt) && !isAnimatedWebPTarget

        let wantsSubtitleMux = hasVideoInput && hasSubtitleInput && !isSubtitleExport && !isAudioOnlyTarget && !isStaticImageTarget && !isAnimatedWebPTarget
        let wantsCoverArtAttach = request.attachCoverArt && hasImageInput && (hasAudioInput || hasVideoInput) && !isSubtitleExport && !isStaticImageTarget && !isAnimatedWebPTarget

        let effectiveDisableVideo = (request.disableVideo || isAudioOnlyTarget || isSubtitleExport) && !wantsCoverArtAttach
        let effectiveDisableAudio = request.disableAudio || isStaticImageTarget || isAnimatedWebPTarget || targetExt == "gif" || targetExt == "apng" || isSubtitleExport

        let trimmedFC = request.filterComplex?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let sanitizedMaps = (request.mapStreams ?? []).compactMap(sanitizeMapSpec)
        let referencesMultipleInputs = sanitizedMaps.contains { map in
            guard let first = map.first, first.isNumber, let idx = Int(String(first)) else { return false }
            return idx >= 1
        }
        let useMultiInputMode = !trimmedFC.isEmpty
            || (referencesMultipleInputs && targetFiles.count >= 2)
            || wantsSubtitleMux
            || wantsCoverArtAttach

        if wantsCoverArtAttach {
            // Ensure primary media file is input 0 and cover image is input 1
            let primaryMedia = targetFiles.first { StudioWorkspaceModel.isAudioFile($0) || StudioWorkspaceModel.isVideoFile($0) }
            let coverImage = targetFiles.first { StudioWorkspaceModel.isImageFile($0) }
            if let primaryMedia, let coverImage {
                targetFiles = [primaryMedia, coverImage]
            }
        } else if wantsSubtitleMux && sanitizedMaps.isEmpty && trimmedFC.isEmpty {
            // Ensure video is input 0 and subtitle file(s) follow
            let videos = targetFiles.filter { StudioWorkspaceModel.isVideoFile($0) }
            let subs = targetFiles.filter { isSubtitleFile($0) }
            if let primaryVideo = videos.first, !subs.isEmpty {
                targetFiles = [primaryVideo] + subs
            }
        } else if !useMultiInputMode {
            if effectiveDisableVideo && !isSubtitleExport {
                let avFiles = targetFiles.filter { StudioWorkspaceModel.isVideoFile($0) || StudioWorkspaceModel.isAudioFile($0) }
                if !avFiles.isEmpty { targetFiles = avFiles }
            } else if isStaticImageTarget {
                let visualFiles = targetFiles.filter { StudioWorkspaceModel.isVideoFile($0) || StudioWorkspaceModel.isImageFile($0) }
                if !visualFiles.isEmpty { targetFiles = visualFiles }
            }
        }

        let outputDir = try studioOutputDirectory()
        let parsedMetadata = parseMetadataTags(request.metadataTags)
        let cleanSubtitleLang = sanitizeLanguageCode(request.subtitleLanguage)
        let imageSourceExtensions: Set<String> = ["png", "jpg", "jpeg", "webp", "heic", "heif", "avif", "tiff", "tif", "bmp", "gif", "apng"]
        let mp4FamilyCopyCompatibleSources: Set<String> = ["mp4", "mov", "m4v", "ts", "mkv"]
        let mkvCopyCompatibleSources: Set<String> = ["mp4", "mov", "m4v", "ts", "mkv", "webm", "avi", "flv"]

        func appendCommonOutputArgs(
            to args: inout [String],
            useFilterComplex: Bool,
            sourceExt: String,
            sourceVideoCodec: String? = nil,
            sourceAudioCodec: String? = nil,
            itemIsAnimatedWebP: Bool,
            itemIsStaticImage: Bool,
            autoSubtitleMuxCount: Int = 0,
            autoCoverArtAudioOnly: Bool = false,
            autoCoverArtVideo: Bool = false,
            singleInputAudioOffsetApplied: Bool = false,
            resolvedTargetDuration: Double? = nil
        ) {
            let itemDisableAudio = effectiveDisableAudio || itemIsStaticImage || itemIsAnimatedWebP
            let cleanSourceExt = sourceExt.lowercased()
            let sourceIsImage = imageSourceExtensions.contains(cleanSourceExt)

            if let dur = request.durationSeconds, dur > 0.05 {
                let effectiveDur = targetExt == "m4r" ? min(dur, 30.0) : dur
                args += ["-t", String(format: "%.3f", effectiveDur)]
            } else if targetExt == "m4r" && (resolvedTargetDuration == nil || (resolvedTargetDuration ?? 0) > 30.0) {
                args += ["-t", "30.000"]
            }

            if useFilterComplex && !trimmedFC.isEmpty {
                args += ["-filter_complex", trimmedFC]
            }

            if !sanitizedMaps.isEmpty {
                for mapSpec in sanitizedMaps {
                    args += ["-map", mapSpec]
                }
            } else if useFilterComplex && !trimmedFC.isEmpty {
                let inferred = inferUnconsumedFilterComplexOutputPads(trimmedFC)
                if !inferred.pads.isEmpty {
                    for pad in inferred.pads {
                        args += ["-map", pad]
                    }
                    if !itemDisableAudio && !inferred.graphOutputsAudio {
                        args += ["-map", "0:a?"]
                    }
                }
            } else if singleInputAudioOffsetApplied {
                args += ["-map", "0:v?", "-map", "1:a"]
            } else if autoCoverArtAudioOnly {
                args += ["-map", "0:a", "-map", "1:0"]
            } else if autoCoverArtVideo {
                args += ["-map", "0", "-map", "1:0"]
            } else if autoSubtitleMuxCount > 0 {
                args += ["-map", "0:v?", "-map", "0:a?"]
                for subIdx in 1...autoSubtitleMuxCount {
                    args += ["-map", "\(subIdx):0"]
                }
            }

            let trimmedVF = request.videoFilter?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let trimmedAF = request.audioFilter?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let hdrChain = "zscale=t=linear:npl=100,format=gbrpf32le,zscale=p=bt709,tonemap=hable:desat=0,zscale=t=bt709:m=bt709:r=tv,format=yuv420p"
            let combinedVF: String = {
                guard !useFilterComplex else { return "" }
                if request.toneMapHDRToSDR && !trimmedVF.isEmpty {
                    return "\(hdrChain),\(trimmedVF)"
                }
                if request.toneMapHDRToSDR {
                    return hdrChain
                }
                return trimmedVF
            }()

            let wantsPreserveHDR10 = request.preserveHDR10Bit && !request.toneMapHDRToSDR
            let wantsPreserveAlpha = request.preserveAlpha && !request.toneMapHDRToSDR
            let targetSizeTotalKbps: Double? = {
                guard let mb = request.targetSizeMB, mb >= 0.5, mb <= 10_000,
                      let dur = resolvedTargetDuration, dur > 0.2 else {
                    return nil
                }
                return (mb * 8_192.0 * 0.92) / dur
            }()
            let autoScaledVideoAudioBitrateKbps: Int? = {
                guard !isAudioOnlyTarget,
                      !itemDisableAudio,
                      request.audioBitrateKbps == nil,
                      let totalKbps = targetSizeTotalKbps else {
                    return nil
                }
                return min(128, max(48, Int((totalKbps * 0.22).rounded())))
            }()
            let computedTargetVideoBitrateKbps: Int? = {
                guard request.videoBitrateKbps == nil,
                      let totalKbps = targetSizeTotalKbps else {
                    return nil
                }
                let audioKbps = itemDisableAudio
                    ? 0.0
                    : Double(request.audioBitrateKbps ?? autoScaledVideoAudioBitrateKbps ?? 128)
                let videoKbps = Int((totalKbps - audioKbps).rounded())
                return max(128, min(80_000, videoKbps))
            }()
            let effectiveVideoBitrateKbps = request.videoBitrateKbps ?? computedTargetVideoBitrateKbps

            let needsVideoReencode = useFilterComplex
                || !combinedVF.isEmpty
                || request.frameRate != nil
                || effectiveVideoBitrateKbps != nil
                || request.quality != nil
                || request.pixelFormat != nil
                || request.videoProfile != nil
                || request.toneMapHDRToSDR
                || wantsPreserveHDR10
                || wantsPreserveAlpha
                || sourceIsImage
                || targetExt == "gif"
                || itemIsAnimatedWebP
            let needsAudioReencode = useFilterComplex
                || !trimmedAF.isEmpty
                || request.audioBitrateKbps != nil
                || request.sampleRateHz != nil
                || request.audioChannels != nil

            let canSafelyCopyVideoStream: Bool = {
                guard !needsVideoReencode, !sourceIsImage else { return false }
                let codecLower = sourceVideoCodec?.lowercased()
                switch targetExt {
                case "mkv":
                    return mkvCopyCompatibleSources.contains(cleanSourceExt)
                case "mov":
                    guard mp4FamilyCopyCompatibleSources.contains(cleanSourceExt) else { return false }
                    if let codecLower, !codecLower.isEmpty {
                        return codecLower.contains("h264") || codecLower.contains("avc")
                            || codecLower.contains("hevc") || codecLower.contains("h265") || codecLower.contains("hvc")
                            || codecLower.contains("prores") || codecLower.contains("mpeg4")
                    }
                    return true
                case "mp4", "m4v", "ts":
                    guard mp4FamilyCopyCompatibleSources.contains(cleanSourceExt) else { return false }
                    if let codecLower, !codecLower.isEmpty {
                        return codecLower.contains("h264") || codecLower.contains("avc")
                            || codecLower.contains("hevc") || codecLower.contains("h265") || codecLower.contains("hvc")
                            || codecLower.contains("mpeg4")
                    }
                    return true
                case "webm":
                    guard ["webm", "mkv"].contains(cleanSourceExt) else { return false }
                    if let codecLower, !codecLower.isEmpty {
                        return codecLower.contains("vp8") || codecLower.contains("vp9") || codecLower.contains("av1")
                    }
                    return cleanSourceExt == "webm"
                default:
                    return false
                }
            }()

            if autoCoverArtAudioOnly {
                args += ["-c:v", "mjpeg", "-disposition:v:0", "attached_pic"]
                if targetExt == "mp3" {
                    args += ["-id3v2_version", "3"]
                }
            } else if effectiveDisableVideo {
                args.append("-vn")
            } else {
                var gifFilterHandledFPS = false
                if !useFilterComplex && targetExt == "gif" && !combinedVF.contains("palettegen") {
                    let defaultGifFPS: String = {
                        if let targetMB = request.targetSizeMB {
                            if targetMB <= 5.0 { return "10" }
                            if targetMB <= 12.0 { return "12" }
                        }
                        return "15"
                    }()
                    let defaultGifWidth: Int = {
                        if let targetMB = request.targetSizeMB {
                            if targetMB <= 5.0 { return 480 }
                            if targetMB <= 12.0 { return 600 }
                        }
                        return 720
                    }()
                    let gifFPS = request.frameRate.map { String(format: "%.3g", min(max($0, 1), 60)) } ?? defaultGifFPS
                    let baseGifVF: String
                    if combinedVF.isEmpty {
                        baseGifVF = "fps=\(gifFPS),scale=\(defaultGifWidth):-2:flags=lanczos"
                        gifFilterHandledFPS = true
                    } else if !combinedVF.contains("fps=") {
                        baseGifVF = "fps=\(gifFPS),\(combinedVF)"
                        gifFilterHandledFPS = true
                    } else {
                        baseGifVF = combinedVF
                        gifFilterHandledFPS = true
                    }
                    let paletteOpts = wantsPreserveAlpha
                        ? "palettegen=stats_mode=diff:reserve_transparent=on"
                        : "palettegen=stats_mode=diff"
                    args += ["-vf", "\(baseGifVF),split[s0][s1];[s0]\(paletteOpts)[p];[s1][p]paletteuse=dither=bayer:bayer_scale=5"]
                } else if !combinedVF.isEmpty {
                    var normalizedVF = combinedVF
                    let requiresEvenVideoDims = !itemIsStaticImage && targetExt != "gif" && targetExt != "apng" && !combinedVF.contains("palettegen")
                    if requiresEvenVideoDims && normalizedVF.contains("scale=") {
                        normalizedVF = normalizedVF
                            .replacingOccurrences(of: ":-1", with: ":-2")
                            .replacingOccurrences(of: "scale=-1:", with: "scale=-2:")
                    }
                    if requiresEvenVideoDims
                        && !normalizedVF.contains("trunc(iw/2)*2")
                        && (normalizedVF.contains("crop=") || normalizedVF.contains("pad=") || normalizedVF.contains("transpose=") || normalizedVF.contains("rotate=")) {
                        normalizedVF += ",scale=trunc(iw/2)*2:trunc(ih/2)*2"
                    }
                    args += ["-vf", normalizedVF]
                } else if !useFilterComplex && sourceIsImage && !itemIsStaticImage && targetExt != "gif" && targetExt != "apng" {
                    args += ["-vf", "scale=trunc(iw/2)*2:trunc(ih/2)*2"]
                }
                if !gifFilterHandledFPS, let fps = request.frameRate, fps >= 1, fps <= 120 {
                    args += ["-r", String(format: "%.3g", fps)]
                }
                let rawResolvedVC = itemIsAnimatedWebP
                    ? "libwebp_anim"
                    : sanitizeVideoCodec(request.videoCodec, targetExt: targetExt)
                let defaultHardwareVC: String? = {
                    guard rawResolvedVC == nil || (rawResolvedVC == "copy" && needsVideoReencode) else { return nil }
                    if itemIsStaticImage {
                        if targetExt == "webp" { return "libwebp" }
                        if targetExt == "avif" { return "libsvtav1" }
                        return nil
                    }
                    if let profileToken = sanitizeToken(request.videoProfile) {
                        if ["proxy", "lt", "standard", "422", "hq", "422hq", "4444", "4444xq"].contains(profileToken) {
                            return "prores_videotoolbox"
                        }
                        if profileToken == "main10" {
                            return "hevc_videotoolbox"
                        }
                    }
                    if wantsPreserveAlpha {
                        switch targetExt {
                        case "gif": return "gif"
                        case "apng": return "apng"
                        case "mov": return "prores_videotoolbox"
                        case "webm", "mkv": return "libvpx-vp9"
                        default: return "hevc_videotoolbox"
                        }
                    }
                    if wantsPreserveHDR10 { return "hevc_videotoolbox" }
                    let wantsLosslessMux = (autoCoverArtVideo || autoSubtitleMuxCount > 0) && canSafelyCopyVideoStream
                    guard !wantsLosslessMux else { return nil }
                    // Pure container change between compatible formats: preserve video stream losslessly.
                    if canSafelyCopyVideoStream {
                        return "copy"
                    }
                    switch targetExt {
                    case "mp4", "mov", "m4v", "mkv", "ts", "3gp":
                        return "h264_videotoolbox"
                    case "avi":
                        return "mpeg4"
                    case "webm":
                        return "libvpx-vp9"
                    default:
                        return nil
                    }
                }()
                let resolvedVC: String? = (rawResolvedVC == "copy" && needsVideoReencode)
                    ? defaultHardwareVC
                    : (rawResolvedVC ?? defaultHardwareVC)
                if autoCoverArtVideo {
                    if let resolvedVC, !(resolvedVC == "copy" && needsVideoReencode) {
                        args += ["-c:v:0", resolvedVC]
                    } else if canSafelyCopyVideoStream {
                        args += ["-c:v:0", "copy"]
                    }
                    args += ["-c:v:1", "mjpeg", "-disposition:v:1", "attached_pic"]
                } else if let resolvedVC {
                    if !(resolvedVC == "copy" && needsVideoReencode) {
                        args += ["-c:v", resolvedVC]
                    }
                } else if autoSubtitleMuxCount > 0 && canSafelyCopyVideoStream {
                    args += ["-c:v", "copy"]
                }

                if let profileArg = sanitizeVideoProfile(request.videoProfile, videoCodec: resolvedVC) {
                    args += ["-profile:v", profileArg]
                } else if wantsPreserveAlpha && resolvedVC == "prores_videotoolbox" {
                    args += ["-profile:v", "4"]
                } else if wantsPreserveHDR10 && resolvedVC == "hevc_videotoolbox" {
                    args += ["-profile:v", "main10"]
                }

                let isHEVCOutput = resolvedVC == "hevc_videotoolbox"
                    || resolvedVC == "libx265"
                    || (resolvedVC == "copy" && (sourceVideoCodec?.lowercased().contains("hevc") == true
                        || sourceVideoCodec?.lowercased().contains("h265") == true
                        || sourceVideoCodec?.lowercased().contains("hvc") == true))
                if isHEVCOutput && ["mp4", "mov", "m4v"].contains(targetExt) {
                    args += ["-tag:v", "hvc1"]
                }

                if wantsPreserveAlpha && resolvedVC == "hevc_videotoolbox" {
                    args += ["-alpha_quality", "0.75"]
                }

                // Skip -q:v when an explicit or targetSizeMB-derived video bitrate is active so VideoToolbox honors -b:v.
                // When neither bitrate nor quality is specified for VideoToolbox H.264/HEVC, supply a crisp default -q:v
                // because FFmpeg's VideoToolbox defaults to a very low (~200 kbps) bitrate otherwise.
                if effectiveVideoBitrateKbps == nil {
                    let vc = resolvedVC ?? ""
                    if let q = request.quality, q >= 1, q <= 100 {
                        if vc == "libvpx-vp9" || vc == "libsvtav1" {
                            let crf = max(4, min(51, Int((Double(100 - q) * 0.51).rounded())))
                            args += ["-crf", "\(crf)"]
                            if vc == "libvpx-vp9" {
                                args += ["-b:v", "0"]
                            }
                        } else if vc == "libwebp" || vc == "libwebp_anim" || targetExt == "webp" {
                            args += ["-quality", "\(q)"]
                        } else if vc == "mjpeg" || targetExt == "jpg" || targetExt == "jpeg" {
                            // FFmpeg mjpeg qscale is inverted (2 = highest quality, 31 = lowest).
                            let mjpegQ = max(2, min(31, Int((31.0 - (Double(q) / 100.0) * 29.0).rounded())))
                            args += ["-q:v", "\(mjpegQ)"]
                        } else if !["copy", "gif", "apng", "png", "prores_videotoolbox"].contains(vc) {
                            args += ["-q:v", "\(q)"]
                        }
                    } else if vc == "h264_videotoolbox" || vc == "hevc_videotoolbox" {
                        args += ["-q:v", wantsPreserveHDR10 ? "72" : "68"]
                    } else if vc == "libvpx-vp9" {
                        args += ["-crf", "30", "-b:v", "0"]
                    } else if vc == "libsvtav1" {
                        args += ["-crf", "32"]
                    }
                }
                let supportsVideoBitrate = !["copy", "gif", "apng", "png", "prores_videotoolbox"].contains(resolvedVC ?? "")
                    && targetExt != "gif" && targetExt != "apng" && !itemIsStaticImage
                if supportsVideoBitrate, let vBitrate = effectiveVideoBitrateKbps, vBitrate >= 64, vBitrate <= 100_000 {
                    args += ["-b:v", "\(vBitrate)k"]
                }
                if let pixFmt = sanitizeToken(request.pixelFormat), !pixFmt.isEmpty {
                    args += ["-pix_fmt", pixFmt]
                } else if wantsPreserveAlpha {
                    switch resolvedVC {
                    case "gif":
                        break
                    case "apng", "png":
                        args += ["-pix_fmt", "rgba"]
                    case "prores_videotoolbox":
                        args += ["-pix_fmt", "yuva444p10le"]
                    case "hevc_videotoolbox":
                        args += ["-pix_fmt", "bgra"]
                    default:
                        args += ["-pix_fmt", "yuva420p"]
                    }
                } else if request.toneMapHDRToSDR {
                    args += ["-pix_fmt", "yuv420p"]
                } else if wantsPreserveHDR10 {
                    args += ["-pix_fmt", "p010le", "-color_primaries", "bt2020", "-color_trc", "smpte2084", "-colorspace", "bt2020nc"]
                } else if sanitizeToken(request.videoProfile) == "main10" && resolvedVC == "hevc_videotoolbox" {
                    args += ["-pix_fmt", "p010le"]
                } else if (itemIsStaticImage && targetExt == "avif") || (sourceIsImage && ["h264_videotoolbox", "hevc_videotoolbox"].contains(resolvedVC ?? "")) {
                    args += ["-pix_fmt", "yuv420p"]
                }
            }

            if itemDisableAudio {
                args.append("-an")
            } else {
                if !useFilterComplex && !trimmedAF.isEmpty {
                    args += ["-af", trimmedAF]
                }
                let computedTargetAudioBitrateKbps: Int? = {
                    guard isAudioOnlyTarget,
                          request.audioBitrateKbps == nil,
                          let mb = request.targetSizeMB, mb >= 0.2, mb <= 4_096,
                          let dur = resolvedTargetDuration, dur > 0.2 else {
                        return nil
                    }
                    let audioKbps = Int(((mb * 8_192.0 * 0.94) / dur).rounded())
                    return max(32, min(320, audioKbps))
                }()
                let qualityDerivedAudioBitrateKbps: Int? = {
                    guard isAudioOnlyTarget,
                          request.audioBitrateKbps == nil,
                          computedTargetAudioBitrateKbps == nil,
                          let q = request.quality, q >= 1, q <= 100 else {
                        return nil
                    }
                    let isOpusOrOgg = targetExt == "opus" || targetExt == "ogg"
                    let minKbps = isOpusOrOgg ? 48.0 : 64.0
                    let maxKbps = isOpusOrOgg ? 256.0 : 320.0
                    return Int((minKbps + (Double(q - 1) / 99.0) * (maxKbps - minKbps)).rounded())
                }()
                let effectiveAudioBitrateKbps = request.audioBitrateKbps ?? computedTargetAudioBitrateKbps ?? qualityDerivedAudioBitrateKbps ?? autoScaledVideoAudioBitrateKbps
                let effectiveNeedsAudioReencode = needsAudioReencode || effectiveAudioBitrateKbps != nil
                let canSafelyCopyAudioStream: Bool = {
                    guard !effectiveNeedsAudioReencode else { return false }
                    let acLower = sourceAudioCodec?.lowercased()
                    switch targetExt {
                    case "mkv":
                        return true
                    case "mov":
                        if let acLower, !acLower.isEmpty {
                            return acLower.contains("aac") || acLower.contains("mp3") || acLower.contains("alac") || acLower.contains("ac3") || acLower.contains("eac3") || acLower.contains("pcm")
                        }
                        return ["mov", "mp4", "m4v"].contains(cleanSourceExt)
                    case "mp4", "m4v":
                        if let acLower, !acLower.isEmpty {
                            return acLower.contains("aac") || acLower.contains("mp3") || acLower.contains("alac") || acLower.contains("ac3") || acLower.contains("eac3")
                        }
                        return ["mp4", "m4v"].contains(cleanSourceExt)
                    case "ts":
                        if let acLower, !acLower.isEmpty {
                            return acLower.contains("aac") || acLower.contains("mp3") || acLower.contains("ac3") || acLower.contains("eac3")
                        }
                        return cleanSourceExt == "ts"
                    case "webm":
                        if let acLower, !acLower.isEmpty {
                            return acLower.contains("opus") || acLower.contains("vorbis")
                        }
                        return ["webm", "opus", "ogg"].contains(cleanSourceExt)
                    case "m4a", "m4r":
                        if let acLower, !acLower.isEmpty {
                            return acLower.contains("aac") || (targetExt == "m4a" && acLower.contains("alac"))
                        }
                        return ["m4a", "m4r", "aac"].contains(cleanSourceExt)
                    case "mp3":
                        return acLower?.contains("mp3") ?? (cleanSourceExt == "mp3")
                    case "flac":
                        return acLower?.contains("flac") ?? (cleanSourceExt == "flac")
                    case "opus":
                        return acLower?.contains("opus") ?? (cleanSourceExt == "opus")
                    default:
                        return cleanSourceExt == targetExt
                    }
                }()
                let sanitizedAC = sanitizeAudioCodec(request.audioCodec, targetExt: targetExt)
                let defaultAC: String? = {
                    guard sanitizedAC == nil || (sanitizedAC == "copy" && effectiveNeedsAudioReencode) else { return nil }
                    if (autoSubtitleMuxCount > 0 || autoCoverArtAudioOnly || autoCoverArtVideo || singleInputAudioOffsetApplied || canSafelyCopyVideoStream) && canSafelyCopyAudioStream {
                        return "copy"
                    }
                    switch targetExt {
                    case "webm":
                        return canSafelyCopyAudioStream ? "copy" : "libopus"
                    case "m4a", "m4r":
                        return canSafelyCopyAudioStream ? "copy" : "aac_at"
                    case "mp4", "mov", "m4v", "ts":
                        return canSafelyCopyAudioStream ? "copy" : "aac_at"
                    default:
                        return nil
                    }
                }()
                let finalAudioCodec: String? = (sanitizedAC == "copy" && effectiveNeedsAudioReencode)
                    ? defaultAC
                    : (sanitizedAC ?? defaultAC)
                if let resolvedAC = finalAudioCodec {
                    if !(resolvedAC == "copy" && effectiveNeedsAudioReencode) {
                        args += ["-c:a", resolvedAC]
                    }
                }
                let isLosslessAudioCodec: Bool = {
                    guard let ac = finalAudioCodec else {
                        return ["wav", "flac", "aiff"].contains(targetExt)
                    }
                    return ac == "copy" || ac == "flac" || ac == "alac" || ac == "alac_at" || ac.hasPrefix("pcm_")
                }()
                if !isLosslessAudioCodec, let aBitrate = effectiveAudioBitrateKbps, aBitrate >= 32, aBitrate <= 1024 {
                    args += ["-b:a", "\(aBitrate)k"]
                }
                if let sr = request.sampleRateHz, [8000, 11025, 16000, 22050, 24000, 32000, 44100, 48000, 96000].contains(sr) {
                    args += ["-ar", "\(sr)"]
                }
                if let ch = request.audioChannels, ch >= 1, ch <= 8 {
                    args += ["-ac", "\(ch)"]
                }
            }

            if request.disableSubtitles && !isSubtitleExport && autoSubtitleMuxCount == 0 {
                args.append("-sn")
            } else if autoSubtitleMuxCount > 0 || request.subtitleCodec != nil {
                if let resolvedSC = sanitizeSubtitleCodec(request.subtitleCodec, targetExt: targetExt) {
                    args += ["-c:s", resolvedSC]
                }
                if let cleanSubtitleLang {
                    args += ["-metadata:s:s:0", "language=\(cleanSubtitleLang)"]
                }
            }

            if request.stripMetadata {
                args += ["-map_metadata", "-1"]
            }

            if let metaTitle = request.metadataTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
               !metaTitle.isEmpty {
                let cleanTitle = metaTitle.replacingOccurrences(of: "\n", with: " ")
                args += ["-metadata", "title=\(String(cleanTitle.prefix(120)))"]
            }

            for (key, value) in parsedMetadata {
                args += ["-metadata", "\(key)=\(value)"]
            }

            if (["mp4", "mov", "m4v"].contains(targetExt) && !effectiveDisableVideo && !autoCoverArtAudioOnly) || targetExt == "m4a" || targetExt == "m4r" {
                args += ["-movflags", "+faststart"]
            }

            if targetExt == "m4r" {
                args += ["-f", "ipod"]
            }

            if targetExt == "gif" || itemIsAnimatedWebP {
                args += ["-loop", "0"]
            }

            if targetExt == "apng" {
                args += ["-plays", "0"]
            }

            if itemIsStaticImage {
                args += ["-frames:v", "1"]
                if targetExt == "avif" {
                    args += ["-still-picture", "1"]
                }
            }
        }

        if request.preserveAlpha && isStaticImageTarget && ["jpg", "jpeg", "bmp"].contains(targetExt) {
            throw ConversionError.ffmpegFailed(
                -1,
                "Image format '.\(targetExt)' does not support alpha transparency. Use outputExtension 'png', 'webp', 'heic', or 'tiff' to preserve transparency."
            )
        }
        if request.preserveAlpha && !request.toneMapHDRToSDR && !isAudioOnlyTarget && !isStaticImageTarget && !isSubtitleExport && ["mp4", "m4v", "ts", "avi", "flv", "wmv", "3gp"].contains(targetExt) {
            throw ConversionError.ffmpegFailed(
                -1,
                "Container '.\(targetExt)' does not support video alpha transparency. Use outputExtension 'mov' (ProRes 4444 or HEVC with alpha), 'webm' (VP9 yuva420p), or 'webp' (animated WebP)."
            )
        }

        // Multi-input / `-filter_complex` / soft-subtitle mux / cover-art execution path (up to 6 inputs -> 1 output)
        if useMultiInputMode {
            let cappedFiles = Array(targetFiles.prefix(6))
            var materialized: [(url: URL, ownsTemp: Bool)] = []
            defer {
                for item in materialized where item.ownsTemp {
                    try? OutputPathUtilities.removeFileIfExists(at: item.url)
                }
            }
            for file in cappedFiles {
                try Task.checkCancellation()
                let fallbackExt = URL(filePath: file.filename).pathExtension.isEmpty ? "mp4" : URL(filePath: file.filename).pathExtension
                materialized.append(try materialize(file, fallbackExtension: fallbackExt))
            }

            let stem = safeStem(from: cappedFiles.first?.filename ?? "studio_mix", fallback: "studio_mix")
            let primarySourceExt = URL(filePath: cappedFiles.first?.filename ?? "").pathExtension.lowercased()
            let destURL = outputDir.appending(
                path: "\(stem)_ffmpeg_\(UUID().uuidString.prefix(6)).\(targetExt)",
                directoryHint: .notDirectory
            )

            let subtitleCount = wantsSubtitleMux ? cappedFiles.dropFirst().filter { isSubtitleFile($0) }.count : 0

            let primarySourceMeta = await { () async -> (videoCodec: String?, audioCodec: String?) in
                guard let firstURL = materialized.first?.url else { return (nil, nil) }
                let meta = await FileRowMetadataLoader.loadSourceMetadata(for: firstURL)
                return (meta.videoCodec, meta.audioCodec)
            }()

            let multiInputDuration: Double?
            if let dur = request.durationSeconds, dur > 0.1 {
                multiInputDuration = dur
            } else if let firstURL = materialized.first?.url {
                multiInputDuration = await probeMediaDurationSeconds(for: firstURL)
            } else {
                multiInputDuration = nil
            }

            try await withStagedFFmpegInputs(materialized.map(\.url)) { stagedURLs in
                var args: [String] = ["-y", "-hide_banner", "-loglevel", "error", "-nostats", "-progress", "pipe:1"]
                if let start = request.startSeconds, start > 0 {
                    args += ["-ss", String(format: "%.3f", start)]
                }
                for (index, stagedURL) in stagedURLs.enumerated() {
                    if index >= 1 {
                        if wantsSubtitleMux {
                            if let start = request.startSeconds, start > 0 {
                                args += ["-ss", String(format: "%.3f", start)]
                            }
                            if let subDelay = request.subtitleDelaySeconds, abs(subDelay) >= 0.01 {
                                args += ["-itsoffset", String(format: "%.3f", subDelay)]
                            }
                        } else if index == 1, let audDelay = request.audioDelaySeconds, abs(audDelay) >= 0.01 {
                            args += ["-itsoffset", String(format: "%.3f", audDelay)]
                        }
                    }
                    args += ["-i", stagedURL.path(percentEncoded: false)]
                }
                appendCommonOutputArgs(
                    to: &args,
                    useFilterComplex: !trimmedFC.isEmpty,
                    sourceExt: primarySourceExt,
                    sourceVideoCodec: primarySourceMeta.videoCodec,
                    sourceAudioCodec: primarySourceMeta.audioCodec,
                    itemIsAnimatedWebP: isAnimatedWebPTarget,
                    itemIsStaticImage: isStaticImageTarget,
                    autoSubtitleMuxCount: subtitleCount,
                    autoCoverArtAudioOnly: wantsCoverArtAttach && isAudioOnlyTarget,
                    autoCoverArtVideo: wantsCoverArtAttach && !isAudioOnlyTarget,
                    resolvedTargetDuration: multiInputDuration
                )
                args.append(destURL.path(percentEncoded: false))

                var result = try await ffmpegContext.runtime.runCommand(
                    arguments: args,
                    outputLineHandler: { line in
                        guard let onSubProgress else { return }
                        if line.trimmingCharacters(in: .whitespacesAndNewlines) == "progress=end" {
                            onSubProgress(1.0)
                        } else if let dur = multiInputDuration, dur > 0.1,
                                  let sec = parseFFmpegProgressSeconds(from: line) {
                            onSubProgress(min(0.99, max(0.01, sec / dur)))
                        }
                    }
                )
                if result.terminationStatus != 0,
                   let fallbackArgs = buildSoftwareVideoToolboxFallbackArgs(from: args) {
                    try? OutputPathUtilities.removeFileIfExists(at: destURL)
                    result = try await ffmpegContext.runtime.runCommand(
                        arguments: fallbackArgs,
                        outputLineHandler: { line in
                            guard let onSubProgress else { return }
                            if line.trimmingCharacters(in: .whitespacesAndNewlines) == "progress=end" {
                                onSubProgress(1.0)
                            } else if let dur = multiInputDuration, dur > 0.1,
                                      let sec = parseFFmpegProgressSeconds(from: line) {
                                onSubProgress(min(0.99, max(0.01, sec / dur)))
                            }
                        }
                    )
                }
                guard result.terminationStatus == 0 else {
                    let detail = result.output
                        .split(whereSeparator: \.isNewline)
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty && !$0.contains("=") }
                        .suffix(3)
                        .joined(separator: " | ")
                    throw ConversionError.ffmpegFailed(
                        result.terminationStatus,
                        detail.isEmpty ? "FFmpeg exited with code \(result.terminationStatus)." : detail
                    )
                }
            }

            guard FileManager.default.fileExists(atPath: destURL.path(percentEncoded: false)),
                  let size = (try? destURL.resourceValues(forKeys: [.fileSizeKey]).fileSize),
                  size > 0 else {
                try? OutputPathUtilities.removeFileIfExists(at: destURL)
                throw ConversionError.ffmpegFailed(-1, "FFmpeg produced an empty output file.")
            }

            onSubProgress?(1.0)
            return [makeOutputFile(url: destURL, filename: "\(stem)_studio.\(targetExt)")]
        }

        // Native Apple ImageIO fast-path for static image outputs (HEIC/HEIF/AVIF always, plus
        // JPEG/PNG/TIFF/BMP when converting image inputs directly without FFmpeg -vf filters,
        // giving accurate Camera RAW & 10-bit Display P3 HEIC decoding + EXIF orientation baking).
        let trimmedVFForImageIO = request.videoFilter?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let allInputsAreImages = !targetFiles.isEmpty && targetFiles.allSatisfy { StudioWorkspaceModel.isImageFile($0) }
        let imageIODestinationType: CFString? = {
            if targetExt == "heic" || targetExt == "heif" {
                return UTType.heic.identifier as CFString
            }
            if targetExt == "avif",
               let supported = CGImageDestinationCopyTypeIdentifiers() as? [String],
               supported.contains("public.avif") {
                return "public.avif" as CFString
            }
            if allInputsAreImages && trimmedVFForImageIO.isEmpty && !request.toneMapHDRToSDR && request.videoCodec == nil && request.pixelFormat == nil && parsedMetadata.isEmpty && (request.metadataTitle?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
                switch targetExt {
                case "jpg", "jpeg": return UTType.jpeg.identifier as CFString
                case "png": return UTType.png.identifier as CFString
                case "tiff": return UTType.tiff.identifier as CFString
                case "bmp": return UTType.bmp.identifier as CFString
                default: return nil
                }
            }
            return nil
        }()
        if !useMultiInputMode, let destTypeID = imageIODestinationType {
            let trimmedVF = trimmedVFForImageIO
            let compressionQuality = CGFloat(max(0.1, min(1.0, Double(request.quality ?? 85) / 100.0)))
            var heicOutputs: [StudioOutputFile] = []
            let totalCount = Double(max(1, targetFiles.count))
            var sharedCIContext: CIContext? = request.stripMetadata ? CIContext(options: [.cacheIntermediates: false]) : nil
            let orientationCIContext: CIContext? = sharedCIContext

            for (fileIdx, file) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let fileExtLower = URL(filePath: file.filename).pathExtension.lowercased()
                let fallbackExt = fileExtLower.isEmpty ? "png" : fileExtLower
                let src = try materialize(file, fallbackExtension: fallbackExt)
                defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

                let stem = safeStem(from: file.filename, fallback: "studio_out")
                let destURL = outputDir.appending(
                    path: "\(stem)_custom_\(UUID().uuidString.prefix(6)).\(targetExt)",
                    directoryHint: .notDirectory
                )

                let cgImage: CGImage
                let sourceProperties: [CFString: Any]?
                if StudioWorkspaceModel.isImageFile(file)
                    && trimmedVF.isEmpty
                    && !request.toneMapHDRToSDR
                    && (request.startSeconds == nil || (request.startSeconds ?? 0) <= 0.01) {
                    let decodedPair: (CGImage, [CFString: Any]?) = try SecurityScopedResourceAccess.withAccess(to: src.url) {
                        guard let imgSource = CGImageSourceCreateWithURL(src.url as CFURL, nil),
                              let decoded = CGImageSourceCreateImageAtIndex(imgSource, 0, nil) else {
                            throw ConversionError.ffmpegFailed(-1, "Failed to decode image '\(file.filename)' for \(targetExt.uppercased()) export.")
                        }
                        let rawProps = CGImageSourceCopyPropertiesAtIndex(imgSource, 0, nil) as? [CFString: Any]
                        if request.stripMetadata {
                            // Bake EXIF orientation into pixels before stripping metadata so portrait photos stay upright.
                            let exifOrientation = (rawProps?[kCGImagePropertyOrientation] as? NSNumber)?.int32Value ?? 1
                            if exifOrientation != 1 {
                                let orientedCI = CIImage(cgImage: decoded).oriented(forExifOrientation: exifOrientation)
                                let ctx = orientationCIContext ?? CIContext(options: [.cacheIntermediates: false])
                                return (ctx.createCGImage(orientedCI, from: orientedCI.extent) ?? decoded, nil)
                            }
                            return (decoded, nil)
                        }
                        return (decoded, rawProps)
                    }
                    cgImage = decodedPair.0
                    sourceProperties = decodedPair.1
                } else {
                    let tempPNG = outputDir.appending(
                        path: "\(stem)_imageio_stage_\(UUID().uuidString.prefix(6)).png",
                        directoryHint: .notDirectory
                    )
                    defer { try? OutputPathUtilities.removeFileIfExists(at: tempPNG) }
                    try await VideoConversionEngine.withStagedFFmpegInput(for: src.url) { stagedInputURL in
                        var stageArgs = ["-y", "-hide_banner", "-loglevel", "error"]
                        if let start = request.startSeconds, start > 0 {
                            stageArgs += ["-ss", String(format: "%.3f", start)]
                        }
                        stageArgs += ["-i", stagedInputURL.path(percentEncoded: false)]
                        let stageHDRChain = "zscale=t=linear:npl=100,format=gbrpf32le,zscale=p=bt709,tonemap=hable:desat=0,zscale=t=bt709:m=bt709:r=tv,format=yuv420p"
                        let stageVF: String = {
                            if request.toneMapHDRToSDR && !trimmedVF.isEmpty {
                                return "\(stageHDRChain),\(trimmedVF)"
                            }
                            return request.toneMapHDRToSDR ? stageHDRChain : trimmedVF
                        }()
                        if !stageVF.isEmpty {
                            stageArgs += ["-vf", stageVF]
                        }
                        stageArgs += ["-frames:v", "1", tempPNG.path(percentEncoded: false)]
                        let stageResult = try await ffmpegContext.runtime.runCommand(
                            arguments: stageArgs,
                            outputLineHandler: nil
                        )
                        guard stageResult.terminationStatus == 0 else {
                            throw ConversionError.ffmpegFailed(
                                stageResult.terminationStatus,
                                "Failed to render frame for \(targetExt.uppercased()) export."
                            )
                        }
                    }
                    guard let imgSource = CGImageSourceCreateWithURL(tempPNG as CFURL, nil),
                          let decoded = CGImageSourceCreateImageAtIndex(imgSource, 0, nil) else {
                        throw ConversionError.ffmpegFailed(-1, "Failed to decode rendered frame for \(targetExt.uppercased()) export.")
                    }
                    cgImage = decoded
                    sourceProperties = nil
                }

                func finalizeImageIO(image: CGImage, options: [CFString: Any]) -> Bool {
                    guard let destination = CGImageDestinationCreateWithURL(
                        destURL as CFURL,
                        destTypeID,
                        1,
                        nil
                    ) else {
                        return false
                    }
                    CGImageDestinationAddImage(destination, image, options as CFDictionary)
                    return CGImageDestinationFinalize(destination)
                }
                var destOptions: [CFString: Any] = [
                    kCGImageDestinationLossyCompressionQuality: compressionQuality
                ]
                if let sourceProperties, !request.stripMetadata {
                    let excludedKeys: Set<CFString> = [
                        kCGImageDestinationLossyCompressionQuality,
                        kCGImagePropertyGIFDictionary,
                        kCGImagePropertyPNGDictionary,
                        kCGImagePropertyWebPDictionary,
                        kCGImagePropertyJFIFDictionary,
                        kCGImagePropertyPixelWidth,
                        kCGImagePropertyPixelHeight
                    ]
                    for (k, v) in sourceProperties where !excludedKeys.contains(k) {
                        destOptions[k] = v
                    }
                }
                var usedImage = cgImage
                var usedOptions = destOptions
                var finalized = finalizeImageIO(image: usedImage, options: usedOptions)
                if !finalized && sourceProperties != nil {
                    // Retry cleanly with orientation baked and minimal options if exotic RAW/TIFF metadata failed.
                    try? OutputPathUtilities.removeFileIfExists(at: destURL)
                    let exifOrientation = (sourceProperties?[kCGImagePropertyOrientation] as? NSNumber)?.int32Value ?? 1
                    let fallbackImage: CGImage
                    if exifOrientation != 1 {
                        let orientedCI = CIImage(cgImage: cgImage).oriented(forExifOrientation: exifOrientation)
                        let ciCtx = sharedCIContext ?? { let c = CIContext(options: [.cacheIntermediates: false]); sharedCIContext = c; return c }()
                        fallbackImage = ciCtx.createCGImage(orientedCI, from: orientedCI.extent) ?? cgImage
                    } else {
                        fallbackImage = cgImage
                    }
                    usedImage = fallbackImage
                    usedOptions = [kCGImageDestinationLossyCompressionQuality: compressionQuality]
                    finalized = finalizeImageIO(image: usedImage, options: usedOptions)
                }
                guard finalized else {
                    try? OutputPathUtilities.removeFileIfExists(at: destURL)
                    throw ConversionError.ffmpegFailed(-1, "ImageIO failed to finalize \(targetExt.uppercased()) output.")
                }

                // Honor targetSizeMB natively on lossy ImageIO exports (HEIC/AVIF/JPEG) with fast quality step-downs.
                let isLossyImageIOTarget = ["heic", "heif", "avif", "jpg", "jpeg"].contains(targetExt)
                if isLossyImageIOTarget, let targetMB = request.targetSizeMB, targetMB >= 0.05, targetMB <= 500 {
                    let targetBytes = Int64((targetMB * 1_048_576.0).rounded())
                    var currentSize = (try? destURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
                    if currentSize > targetBytes {
                        let stepQualities: [CGFloat] = [0.72, 0.52, 0.34, 0.20, 0.12].filter { $0 < compressionQuality }
                        for qStep in stepQualities {
                            var steppedOptions = usedOptions
                            steppedOptions[kCGImageDestinationLossyCompressionQuality] = qStep
                            let tmpStepURL = outputDir.appending(
                                path: "\(stem)_qstep_\(UUID().uuidString.prefix(5)).\(targetExt)",
                                directoryHint: .notDirectory
                            )
                            if let stepDest = CGImageDestinationCreateWithURL(tmpStepURL as CFURL, destTypeID, 1, nil) {
                                CGImageDestinationAddImage(stepDest, usedImage, steppedOptions as CFDictionary)
                                if CGImageDestinationFinalize(stepDest) {
                                    let stepSize = (try? tmpStepURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? Int64.max
                                    if stepSize < currentSize {
                                        try? OutputPathUtilities.removeFileIfExists(at: destURL)
                                        try? FileManager.default.moveItem(at: tmpStepURL, to: destURL)
                                        currentSize = stepSize
                                        if stepSize <= targetBytes { break }
                                    } else {
                                        try? OutputPathUtilities.removeFileIfExists(at: tmpStepURL)
                                    }
                                } else {
                                    try? OutputPathUtilities.removeFileIfExists(at: tmpStepURL)
                                }
                            }
                        }
                    }
                }

                heicOutputs.append(makeOutputFile(url: destURL, filename: "\(stem)_studio.\(targetExt)"))
                onSubProgress?(min(1.0, Double(fileIdx + 1) / totalCount))
            }

            if heicOutputs.isEmpty {
                throw StudioAdvancedEngineError.exportFailed
            }
            return heicOutputs
        }

        // Standard per-file batch execution path
        var outputs: [StudioOutputFile] = []
        let totalCount = Double(max(1, targetFiles.count))

        for (fileIdx, file) in targetFiles.enumerated() {
            try Task.checkCancellation()
            let fileExtLower = URL(filePath: file.filename).pathExtension.lowercased()
            let fallbackExt = fileExtLower.isEmpty ? "mp4" : fileExtLower
            let src = try materialize(file, fallbackExtension: fallbackExt)
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let fileIsAnimatedWebP = (targetExt == "webp" && StudioWorkspaceModel.isVideoFile(file))
            let fileIsStaticImage = imageOnlyExtensions.contains(targetExt) && !fileIsAnimatedWebP

            let stem = safeStem(from: file.filename, fallback: "studio_out")
            let destURL = outputDir.appending(
                path: "\(stem)_custom_\(UUID().uuidString.prefix(6)).\(targetExt)",
                directoryHint: .notDirectory
            )

            let applySingleInputAudioOffset = (request.audioDelaySeconds.map { abs($0) >= 0.01 } ?? false)
                && !effectiveDisableVideo
                && !effectiveDisableAudio
                && !fileIsStaticImage
                && !fileIsAnimatedWebP
                && sanitizedMaps.isEmpty

            let sourceMeta = await FileRowMetadataLoader.loadSourceMetadata(for: src.url)
            let expectedDur: Double?
            if let dur = request.durationSeconds, dur > 0.1 {
                expectedDur = dur
            } else if let rawDur = sourceMeta.durationSeconds, rawDur.isFinite, rawDur > 0.1 {
                let startOffset = max(0, request.startSeconds ?? 0)
                let rem = rawDur - startOffset
                expectedDur = rem > 0.1 ? rem : rawDur
            } else if let rawDur = await probeMediaDurationSeconds(for: src.url) {
                let startOffset = max(0, request.startSeconds ?? 0)
                let rem = rawDur - startOffset
                expectedDur = rem > 0.1 ? rem : rawDur
            } else {
                expectedDur = nil
            }
            let baseFraction = Double(fileIdx) / totalCount
            let sliceFraction = 1.0 / totalCount

            try await VideoConversionEngine.withStagedFFmpegInput(for: src.url) { stagedInputURL in
                var args: [String] = ["-y", "-hide_banner", "-loglevel", "error", "-nostats", "-progress", "pipe:1"]

                if let start = request.startSeconds, start > 0 {
                    args += ["-ss", String(format: "%.3f", start)]
                }

                args += ["-i", stagedInputURL.path(percentEncoded: false)]

                if applySingleInputAudioOffset, let delay = request.audioDelaySeconds {
                    args += ["-itsoffset", String(format: "%.3f", delay)]
                    if let start = request.startSeconds, start > 0 {
                        args += ["-ss", String(format: "%.3f", start)]
                    }
                    args += ["-i", stagedInputURL.path(percentEncoded: false)]
                }

                appendCommonOutputArgs(
                    to: &args,
                    useFilterComplex: false,
                    sourceExt: fileExtLower,
                    sourceVideoCodec: sourceMeta.videoCodec,
                    sourceAudioCodec: sourceMeta.audioCodec,
                    itemIsAnimatedWebP: fileIsAnimatedWebP,
                    itemIsStaticImage: fileIsStaticImage,
                    singleInputAudioOffsetApplied: applySingleInputAudioOffset,
                    resolvedTargetDuration: expectedDur
                )
                args.append(destURL.path(percentEncoded: false))

                var result = try await ffmpegContext.runtime.runCommand(
                    arguments: args,
                    outputLineHandler: { line in
                        guard let onSubProgress else { return }
                        if line.trimmingCharacters(in: .whitespacesAndNewlines) == "progress=end" {
                            onSubProgress(min(1.0, baseFraction + sliceFraction))
                        } else if let dur = expectedDur, dur > 0.1,
                                  let sec = parseFFmpegProgressSeconds(from: line) {
                            let local = min(0.99, max(0.01, sec / dur))
                            onSubProgress(min(0.99, baseFraction + local * sliceFraction))
                        }
                    }
                )
                if result.terminationStatus != 0,
                   let fallbackArgs = buildSoftwareVideoToolboxFallbackArgs(from: args) {
                    try? OutputPathUtilities.removeFileIfExists(at: destURL)
                    result = try await ffmpegContext.runtime.runCommand(
                        arguments: fallbackArgs,
                        outputLineHandler: { line in
                            guard let onSubProgress else { return }
                            if line.trimmingCharacters(in: .whitespacesAndNewlines) == "progress=end" {
                                onSubProgress(min(1.0, baseFraction + sliceFraction))
                            } else if let dur = expectedDur, dur > 0.1,
                                      let sec = parseFFmpegProgressSeconds(from: line) {
                                let local = min(0.99, max(0.01, sec / dur))
                                onSubProgress(min(0.99, baseFraction + local * sliceFraction))
                            }
                        }
                    )
                }
                guard result.terminationStatus == 0 else {
                    let detail = result.output
                        .split(whereSeparator: \.isNewline)
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty && !$0.contains("=") }
                        .suffix(3)
                        .joined(separator: " | ")
                    throw ConversionError.ffmpegFailed(
                        result.terminationStatus,
                        detail.isEmpty ? "FFmpeg exited with code \(result.terminationStatus)." : detail
                    )
                }
            }

            guard FileManager.default.fileExists(atPath: destURL.path(percentEncoded: false)),
                  let size = (try? destURL.resourceValues(forKeys: [.fileSizeKey]).fileSize),
                  size > 0 else {
                try? OutputPathUtilities.removeFileIfExists(at: destURL)
                throw ConversionError.ffmpegFailed(-1, "FFmpeg produced an empty output file.")
            }

            outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_studio.\(targetExt)"))
            onSubProgress?(min(1.0, Double(fileIdx + 1) / totalCount))
        }

        if outputs.isEmpty {
            throw StudioAdvancedEngineError.exportFailed
        }
        return outputs
    }

    /// Rewrites a failing VideoToolbox or AudioToolbox hardware-encoder command into an equivalent
    /// CPU software fallback (`libx264` / `libx265` / `prores_ks` / `aac` / `alac`) with compatible
    /// pixel formats and profiles so hardware session limits or exotic formats never abort a transcode.
    private static func buildSoftwareVideoToolboxFallbackArgs(from args: [String]) -> [String]? {
        var matchedVideoCodec: String?
        var matchedAnyHardwareCodec = false
        var out: [String] = []
        var i = 0
        while i < args.count {
            let token = args[i]
            if (token == "-c:v" || token == "-c:v:0"), i + 1 < args.count {
                let codec = args[i + 1]
                switch codec {
                case "h264_videotoolbox":
                    matchedVideoCodec = codec
                    matchedAnyHardwareCodec = true
                    out += [token, "libx264", "-preset", "veryfast"]
                    i += 2
                    continue
                case "hevc_videotoolbox":
                    matchedVideoCodec = codec
                    matchedAnyHardwareCodec = true
                    out += [token, "libx265", "-preset", "fast"]
                    i += 2
                    continue
                case "prores_videotoolbox":
                    matchedVideoCodec = codec
                    matchedAnyHardwareCodec = true
                    out += [token, "prores_ks"]
                    i += 2
                    continue
                default:
                    break
                }
            }
            if (token == "-c:a" || token == "-c:a:0"), i + 1 < args.count {
                let acodec = args[i + 1]
                if acodec == "aac_at" {
                    matchedAnyHardwareCodec = true
                    out += [token, "aac"]
                    i += 2
                    continue
                } else if acodec == "alac_at" {
                    matchedAnyHardwareCodec = true
                    out += [token, "alac"]
                    i += 2
                    continue
                }
            }
            if token == "-alpha_quality", i + 1 < args.count {
                i += 2
                continue
            }
            if token == "-profile:v", i + 1 < args.count,
               matchedVideoCodec == "h264_videotoolbox",
               args[i + 1].lowercased() == "main10" {
                i += 2
                continue
            }
            if token == "-pix_fmt", i + 1 < args.count, let vc = matchedVideoCodec {
                let pix = args[i + 1].lowercased()
                if (vc == "h264_videotoolbox" || vc == "hevc_videotoolbox") && pix == "bgra" {
                    out += ["-pix_fmt", "yuv420p"]
                    i += 2
                    continue
                }
                if vc == "h264_videotoolbox" && pix == "p010le" {
                    out += ["-pix_fmt", "yuv420p"]
                    i += 2
                    continue
                }
                if vc == "hevc_videotoolbox" && pix == "p010le" {
                    out += ["-pix_fmt", "yuv420p10le"]
                    i += 2
                    continue
                }
                if vc == "prores_videotoolbox" && pix == "bgra" {
                    out += ["-pix_fmt", "yuva444p10le"]
                    i += 2
                    continue
                }
            }
            if token == "-q:v", i + 1 < args.count,
               let q = Int(args[i + 1]),
               matchedVideoCodec == "h264_videotoolbox" || matchedVideoCodec == "hevc_videotoolbox" {
                let crf = max(14, min(36, Int((36.0 - (Double(min(max(q, 1), 100)) / 100.0) * 20.0).rounded())))
                out += ["-crf", "\(crf)"]
                i += 2
                continue
            }
            out.append(token)
            i += 1
        }
        return matchedAnyHardwareCodec ? out : nil
    }

    private static func probeMediaDurationSeconds(for url: URL) async -> Double? {
        let asset = AVURLAsset(url: url)
        if let duration = try? await asset.load(.duration) {
            let sec = CMTimeGetSeconds(duration)
            if sec.isFinite && sec > 0.1 {
                return sec
            }
        }
        // Fallback for non-AVFoundation containers (MKV, WebM, AVI, FLV, WMV, OGG, Opus)
        let meta = await FileRowMetadataLoader.loadSourceMetadata(for: url)
        if let sec = meta.durationSeconds, sec.isFinite && sec > 0.1 {
            return sec
        }
        return nil
    }

    private static func parseFFmpegProgressSeconds(from line: String) -> Double? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("out_time_us="),
           let us = Double(trimmed.dropFirst("out_time_us=".count)),
           us >= 0 {
            return us / 1_000_000.0
        }
        if trimmed.hasPrefix("out_time_ms="),
           let us = Double(trimmed.dropFirst("out_time_ms=".count)),
           us >= 0 {
            return us / 1_000_000.0
        }
        return nil
    }

    /// 2-Pass FFmpeg black-bar letterbox/pillarbox detector (`cropdetect`) + automatic clean crop.
    static func autoCropBlackBars(
        _ files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [StudioOutputFile] {
        let videoFiles = files.filter { StudioWorkspaceModel.isVideoFile($0) }
        let targetFiles = videoFiles.isEmpty ? files : videoFiles
        guard !targetFiles.isEmpty else { throw StudioAdvancedEngineError.exportFailed }
        guard let ffmpegContext = VideoConversionEngine.makeFFmpegExecutionContext() else {
            throw ConversionError.ffmpegUnavailable
        }

        let outputDir = try studioOutputDirectory()
        var outputs: [StudioOutputFile] = []
        let total = Double(max(1, targetFiles.count))

        for (idx, file) in targetFiles.enumerated() {
            try Task.checkCancellation()
            let ext = URL(filePath: file.filename).pathExtension.lowercased()
            let fallbackExt = ext.isEmpty ? "mp4" : ext
            let src = try materialize(file, fallbackExtension: fallbackExt)
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let stem = safeStem(from: file.filename, fallback: "cropped")
            let outExt = ["mp4", "mov", "mkv", "webm"].contains(fallbackExt) ? fallbackExt : "mp4"
            let destURL = outputDir.appending(
                path: "\(stem)_autocrop_\(UUID().uuidString.prefix(6)).\(outExt)",
                directoryHint: .notDirectory
            )
            let expectedDur = await probeMediaDurationSeconds(for: src.url)
            let sourceDisplaySize: (width: Int, height: Int)? = await {
                let asset = AVURLAsset(url: src.url)
                guard let track = try? await asset.loadTracks(withMediaType: .video).first,
                      let natural = try? await track.load(.naturalSize),
                      let transform = try? await track.load(.preferredTransform) else {
                    return nil
                }
                let transformed = natural.applying(transform)
                let w = Int(abs(transformed.width).rounded())
                let h = Int(abs(transformed.height).rounded())
                return (w > 0 && h > 0) ? (w, h) : nil
            }()
            let baseFrac = Double(idx) / total
            let sliceFrac = 1.0 / total

            try await VideoConversionEngine.withStagedFFmpegInput(for: src.url) { stagedInputURL in
                // Pass 1: Sample up to 12 seconds with cropdetect (seek slightly past black fade-in intros on longer clips)
                var detectArgs = ["-hide_banner"]
                if let dur = expectedDur, dur > 8.0 {
                    detectArgs += ["-ss", String(format: "%.2f", min(dur * 0.12, 4.0))]
                }
                detectArgs += [
                    "-t", "12",
                    "-i", stagedInputURL.path(percentEncoded: false),
                    "-vf", "cropdetect=24:16:0",
                    "-f", "null", "-"
                ]
                let detectResult = try await ffmpegContext.runtime.runCommand(
                    arguments: detectArgs,
                    outputLineHandler: nil
                )
                onSubProgress?(min(0.99, baseFrac + sliceFrac * 0.25))

                var cropCounts: [String: Int] = [:]
                for line in detectResult.output.split(whereSeparator: \.isNewline) {
                    if let range = line.range(of: "crop=") {
                        let expr = String(line[range.lowerBound...])
                            .split(whereSeparator: \.isWhitespace)
                            .first
                            .map(String.init) ?? ""
                        if expr.hasPrefix("crop=") {
                            let parts = expr.dropFirst(5).split(separator: ":")
                            if parts.count == 4,
                               let rawW = Int(parts[0]), let rawH = Int(parts[1]),
                               let x = Int(parts[2]), let y = Int(parts[3]),
                               rawW >= 64, rawH >= 64, x >= 0, y >= 0 {
                                // Enforce even dimensions for H.264/HEVC VideoToolbox compatibility
                                let evenW = rawW & ~1
                                let evenH = rawH & ~1
                                guard evenW >= 64, evenH >= 64 else { continue }
                                if let srcSize = sourceDisplaySize {
                                    let trimsBorder = x >= 4 || y >= 4
                                        || (srcSize.width - evenW) >= 8
                                        || (srcSize.height - evenH) >= 8
                                    guard trimsBorder else { continue }
                                }
                                let normalizedExpr = "crop=\(evenW):\(evenH):\(x):\(y)"
                                cropCounts[normalizedExpr, default: 0] += 1
                            }
                        }
                    }
                }
                guard let bestCrop = cropCounts.max(by: { $0.value < $1.value })?.key else {
                    throw ConversionError.ffmpegFailed(-1, "No black letterbox/pillarbox borders detected to crop.")
                }

                // Pass 2: Apply detected crop expression with VideoToolbox encoding + automatic software fallback
                let vc = outExt == "webm" ? "libvpx-vp9" : "h264_videotoolbox"
                let ac = (outExt == fallbackExt || ["mp4", "mov", "m4v"].contains(fallbackExt)) ? "copy" : (outExt == "webm" ? "libopus" : "aac")
                var encodeArgs = [
                    "-y", "-hide_banner", "-loglevel", "error", "-nostats", "-progress", "pipe:1",
                    "-i", stagedInputURL.path(percentEncoded: false),
                    "-vf", bestCrop,
                    "-c:v", vc
                ]
                if vc == "h264_videotoolbox" {
                    encodeArgs += ["-q:v", "68"]
                } else if vc == "libvpx-vp9" {
                    encodeArgs += ["-crf", "28", "-b:v", "0"]
                }
                encodeArgs += ["-c:a", ac]
                if ["mp4", "mov"].contains(outExt) {
                    encodeArgs += ["-movflags", "+faststart"]
                }
                encodeArgs.append(destURL.path(percentEncoded: false))

                var encResult = try await ffmpegContext.runtime.runCommand(
                    arguments: encodeArgs,
                    outputLineHandler: { line in
                        guard let onSubProgress else { return }
                        if line.trimmingCharacters(in: .whitespacesAndNewlines) == "progress=end" {
                            onSubProgress(min(1.0, baseFrac + sliceFrac))
                        } else if let dur = expectedDur, dur > 0.1,
                                  let sec = parseFFmpegProgressSeconds(from: line) {
                            let local = 0.25 + 0.74 * min(1.0, max(0.0, sec / dur))
                            onSubProgress(min(0.99, baseFrac + local * sliceFrac))
                        }
                    }
                )
                if encResult.terminationStatus != 0,
                   let fallbackArgs = buildSoftwareVideoToolboxFallbackArgs(from: encodeArgs) {
                    try? OutputPathUtilities.removeFileIfExists(at: destURL)
                    encResult = try await ffmpegContext.runtime.runCommand(
                        arguments: fallbackArgs,
                        outputLineHandler: { line in
                            guard let onSubProgress else { return }
                            if line.trimmingCharacters(in: .whitespacesAndNewlines) == "progress=end" {
                                onSubProgress(min(1.0, baseFrac + sliceFrac))
                            } else if let dur = expectedDur, dur > 0.1,
                                      let sec = parseFFmpegProgressSeconds(from: line) {
                                let local = 0.25 + 0.74 * min(1.0, max(0.0, sec / dur))
                                onSubProgress(min(0.99, baseFrac + local * sliceFrac))
                            }
                        }
                    )
                }
                guard encResult.terminationStatus == 0 else {
                    throw ConversionError.ffmpegFailed(encResult.terminationStatus, "Auto-crop encoding failed.")
                }
            }

            outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_autocrop.\(outExt)"))
            onSubProgress?(min(1.0, Double(idx + 1) / total))
        }
        return outputs
    }

    /// Losslessly splits video or audio into keyframe-aligned segments every `segmentSeconds` without re-encoding (`-f segment -c copy`).
    static func losslessSegmentSplit(
        _ files: [IntentFile],
        segmentSeconds: Int,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [StudioOutputFile] {
        guard !files.isEmpty else { throw StudioAdvancedEngineError.exportFailed }
        guard let ffmpegContext = VideoConversionEngine.makeFFmpegExecutionContext() else {
            throw ConversionError.ffmpegUnavailable
        }

        let clampedSec = max(2, min(segmentSeconds, 3600))
        let outputDir = try studioOutputDirectory()
        var outputs: [StudioOutputFile] = []

        for (idx, file) in files.prefix(6).enumerated() {
            try Task.checkCancellation()
            let ext = URL(filePath: file.filename).pathExtension.lowercased()
            let outExt = ext.isEmpty ? "mp4" : ext
            let src = try materialize(file, fallbackExtension: outExt)
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let stem = safeStem(from: file.filename, fallback: "segment")
            let batchDir = outputDir.appending(path: "seg_\(UUID().uuidString.prefix(6))", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: batchDir, withIntermediateDirectories: true)
            let patternURL = batchDir.appending(path: "\(stem)_part%03d.\(outExt)", directoryHint: .notDirectory)

            try await VideoConversionEngine.withStagedFFmpegInput(for: src.url) { stagedInputURL in
                let args = [
                    "-y", "-hide_banner", "-loglevel", "error",
                    "-i", stagedInputURL.path(percentEncoded: false),
                    "-c", "copy",
                    "-map", "0:v?",
                    "-map", "0:a?",
                    "-map", "0:s?",
                    "-f", "segment",
                    "-segment_time", "\(clampedSec)",
                    "-reset_timestamps", "1",
                    patternURL.path(percentEncoded: false)
                ]
                let result = try await ffmpegContext.runtime.runCommand(
                    arguments: args,
                    outputLineHandler: nil
                )
                guard result.terminationStatus == 0 else {
                    throw ConversionError.ffmpegFailed(result.terminationStatus, "Lossless segment split failed.")
                }
            }

            let created = (try? FileManager.default.contentsOfDirectory(
                at: batchDir,
                includingPropertiesForKeys: [.fileSizeKey],
                options: [.skipsHiddenFiles]
            ))?.sorted { $0.lastPathComponent < $1.lastPathComponent } ?? []

            for url in created {
                outputs.append(makeOutputFile(url: url, filename: url.lastPathComponent))
            }
            onSubProgress?(min(1.0, Double(idx + 1) / Double(max(1, min(files.count, 6)))))
        }

        guard !outputs.isEmpty else {
            throw ConversionError.ffmpegFailed(-1, "Segment split produced no output clips.")
        }
        return outputs
    }

    /// Computes objective FFmpeg SSIM and PSNR quality scores between 2 attached videos (original vs converted).
    static func compareVideoQualitySSIMPSNR(_ files: [IntentFile]) async throws -> String {
        let videos = files.filter { StudioWorkspaceModel.isVideoFile($0) }
        guard videos.count >= 2 else {
            throw ConversionError.ffmpegFailed(-1, "Attach 2 video files (original and converted) to measure SSIM/PSNR quality.")
        }
        guard let ffmpegContext = VideoConversionEngine.makeFFmpegExecutionContext() else {
            throw ConversionError.ffmpegUnavailable
        }

        let first = videos[0]
        let second = videos[1]
        let ext1 = URL(filePath: first.filename).pathExtension.isEmpty ? "mp4" : URL(filePath: first.filename).pathExtension
        let ext2 = URL(filePath: second.filename).pathExtension.isEmpty ? "mp4" : URL(filePath: second.filename).pathExtension
        let src1 = try materialize(first, fallbackExtension: ext1)
        let src2 = try materialize(second, fallbackExtension: ext2)
        defer {
            if src1.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src1.url) }
            if src2.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src2.url) }
        }

        let rawOutput: String = try await withStagedFFmpegInputs([src1.url, src2.url]) { stagedURLs in
            // Cap analysis to first 45s for fast on-device responsiveness; scale2ref aligns resolution if compressed was downscaled
            let args = [
                "-hide_banner", "-t", "45",
                "-i", stagedURLs[0].path(percentEncoded: false),
                "-t", "45",
                "-i", stagedURLs[1].path(percentEncoded: false),
                "-filter_complex", "[1:v][0:v]scale2ref[dist][ref];[dist]split=2[d1][d2];[ref]split=2[r1][r2];[d1][r1]ssim;[d2][r2]psnr",
                "-f", "null", "-"
            ]
            let result = try await ffmpegContext.runtime.runCommand(
                arguments: args,
                outputLineHandler: nil
            )
            return result.output
        }

        let lines = rawOutput.split(whereSeparator: \.isNewline).map(String.init)
        let ssimLine = lines.last(where: { $0.contains("SSIM") && $0.contains("All:") })
        let psnrLine = lines.last(where: { $0.contains("PSNR") && $0.contains("average:") })

        let size1 = (try? src1.url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let size2 = (try? src2.url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let size1Str = ByteCountFormatter.string(fromByteCount: Int64(size1), countStyle: .file)
        let size2Str = ByteCountFormatter.string(fromByteCount: Int64(size2), countStyle: .file)

        var report: [String] = [
            "### Video Quality Comparison (SSIM / PSNR)",
            "- Reference: \(first.filename) (\(size1Str))",
            "- Compared: \(second.filename) (\(size2Str))"
        ]
        if let ssimLine {
            report.append("- **SSIM**: \(ssimLine.trimmingCharacters(in: .whitespaces))")
        }
        if let psnrLine {
            report.append("- **PSNR**: \(psnrLine.trimmingCharacters(in: .whitespaces))")
        }
        if ssimLine == nil && psnrLine == nil {
            report.append("- Could not parse SSIM/PSNR lines from FFmpeg output.")
        } else {
            report.append("Guide: SSIM ≥ 0.95 / PSNR ≥ 38 dB indicates visually transparent quality; SSIM 0.90–0.95 / PSNR 32–38 dB is good compression.")
        }
        return report.joined(separator: "\n")
    }

    private static func withStagedFFmpegInputs<T>(
        _ urls: [URL],
        accumulated: [URL] = [],
        operation: ([URL]) async throws -> T
    ) async throws -> T {
        guard let first = urls.first else {
            return try await operation(accumulated)
        }
        let rest = Array(urls.dropFirst())
        return try await VideoConversionEngine.withStagedFFmpegInput(for: first) { staged in
            try await withStagedFFmpegInputs(rest, accumulated: accumulated + [staged], operation: operation)
        }
    }

    private static func sanitizeMapSpec(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 32 else { return nil }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_:[]?-"))
        guard trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        return trimmed
    }

    /// Detects all unconsumed named output pads (e.g. `[outv]`, `[outa]`) in a `-filter_complex`
    /// graph when no explicit `-map` was provided, preventing FFmpeg "unconnected output" errors
    /// and avoiding duplicate audio mapping when the graph already produces an audio pad.
    private static func inferUnconsumedFilterComplexOutputPads(_ graph: String) -> (pads: [String], graphOutputsAudio: Bool) {
        let chains = graph
            .split(separator: ";")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !chains.isEmpty else { return ([], false) }

        func isValidNamedPad(_ pad: String) -> Bool {
            guard pad.hasPrefix("["), pad.hasSuffix("]"), pad.count >= 3, pad.count <= 24 else { return false }
            let inner = pad.dropFirst().dropLast()
            guard !inner.contains(":") else { return false }
            return inner.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
        }

        var consumedPads = Set<String>()
        var trailingPads: [(pad: String, chainLower: String)] = []

        for chain in chains {
            // Collect leading input pads `[foo][bar]...`
            var cursor = chain.startIndex
            while cursor < chain.endIndex && chain[cursor] == "[" {
                guard let closeIdx = chain[cursor...].firstIndex(of: "]") else { break }
                let pad = String(chain[cursor...closeIdx])
                if isValidNamedPad(pad) {
                    consumedPads.insert(pad)
                }
                cursor = chain.index(after: closeIdx)
            }
            // Collect trailing output pads `...[outv][outa]`
            var endCursor = chain.endIndex
            var chainTrailing: [String] = []
            while endCursor > chain.startIndex {
                let prev = chain.index(before: endCursor)
                guard chain[prev] == "]" else { break }
                guard let openIdx = chain[..<endCursor].lastIndex(of: "[") else { break }
                let pad = String(chain[openIdx..<endCursor])
                guard isValidNamedPad(pad) else { break }
                chainTrailing.insert(pad, at: 0)
                endCursor = openIdx
            }
            let lowerChain = chain.lowercased()
            for pad in chainTrailing {
                trailingPads.append((pad, lowerChain))
            }
        }

        var unconsumed: [String] = []
        var seen = Set<String>()
        var outputsAudio = false
        let audioChainMarkers = ["amix", "acrossfade", "afade", "atrim", "loudnorm", "aformat", "apad", "volume=", "a=1", ":a]"]

        for entry in trailingPads {
            guard !consumedPads.contains(entry.pad), seen.insert(entry.pad).inserted else { continue }
            unconsumed.append(entry.pad)
            let padLower = entry.pad.lowercased()
            if padLower.contains("aud") || padLower.hasSuffix("a]") || padLower.hasPrefix("[a")
                || audioChainMarkers.contains(where: { entry.chainLower.contains($0) }) {
                outputsAudio = true
            }
        }
        return (unconsumed, outputsAudio)
    }

    private static func parseMetadataTags(_ raw: String?) -> [(String, String)] {
        guard let raw else { return [] }
        let pairs = raw.split(whereSeparator: { $0 == ";" || $0 == "\n" })
        var results: [(String, String)] = []
        for pair in pairs {
            guard let eq = pair.firstIndex(of: "=") else { continue }
            let key = pair[..<eq].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let value = pair[pair.index(after: eq)...]
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "\n", with: " ")
            guard allowedMetadataKeys.contains(key), !value.isEmpty else { continue }
            results.append((key, String(value.prefix(160))))
            if results.count >= 12 { break }
        }
        return results
    }

    private static func sanitizeLanguageCode(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let map: [String: String] = [
            "ko": "kor", "kr": "kor", "korean": "kor",
            "en": "eng", "us": "eng", "english": "eng",
            "ja": "jpn", "jp": "jpn", "japanese": "jpn",
            "zh": "zho", "cn": "zho", "chinese": "zho",
            "es": "spa", "spanish": "spa",
            "fr": "fra", "french": "fra",
            "de": "deu", "german": "deu"
        ]
        if let mapped = map[clean] { return mapped }
        guard clean.count == 3, clean.allSatisfy(\.isLetter) else { return nil }
        return clean
    }

    private static func isUnsafeFilterGraph(_ graph: String) -> Bool {
        let lower = graph.lowercased()
        return blockedFilterTokens.contains { lower.contains($0) }
    }

    private static func sanitizeToken(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return nil }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-"))
        guard trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        return trimmed
    }

    private static func sanitizeVideoProfile(_ raw: String?, videoCodec: String?) -> String? {
        guard let token = sanitizeToken(raw), let codec = videoCodec else { return nil }
        if codec == "prores_videotoolbox" || codec == "prores_ks" {
            switch token {
            case "proxy", "0": return "0"
            case "lt", "1": return "1"
            case "standard", "422", "2": return "2"
            case "hq", "422hq", "3": return "3"
            case "4444", "4": return "4"
            case "4444xq", "5": return "5"
            default: return nil
            }
        }
        if codec == "hevc_videotoolbox" || codec == "libx265" {
            switch token {
            case "main", "high", "baseline": return "main"
            case "main10": return "main10"
            default: return nil
            }
        }
        if codec == "h264_videotoolbox" || codec == "libx264" {
            switch token {
            case "baseline", "main", "high": return token
            case "main10": return "high"
            default: return nil
            }
        }
        return nil
    }

    private static func sanitizeSubtitleCodec(_ raw: String?, targetExt: String) -> String? {
        let token = sanitizeToken(raw)
        switch targetExt {
        case "mp4", "mov", "m4v", "3gp":
            return "mov_text"
        case "webm":
            return "webvtt"
        case "mkv":
            if let token, ["copy", "srt", "subrip", "ass", "webvtt"].contains(token) {
                return token
            }
            return "srt"
        default:
            return token
        }
    }

    /// Enforces LGPL-safe, container-compatible, and hardware-accelerated Apple VideoToolbox encoders.
    private static func sanitizeVideoCodec(_ raw: String?, targetExt: String) -> String? {
        guard let token = sanitizeToken(raw) else {
            switch targetExt {
            case "apng": return "apng"
            case "wmv": return "wmv2"
            case "flv": return "flv"
            case "mxf": return "mpeg2video"
            default: return nil
            }
        }
        let mapped: String
        switch token {
        case "copy":
            mapped = "copy"
        case "libx264", "x264", "h264", "avc":
            mapped = "h264_videotoolbox"
        case "libx265", "x265", "hevc", "h265":
            mapped = "hevc_videotoolbox"
        case "prores", "prores_ks", "prores_videotoolbox":
            mapped = "prores_videotoolbox"
        case "vp9", "libvpx-vp9":
            mapped = "libvpx-vp9"
        case "vp8", "libvpx":
            mapped = "libvpx"
        case "av1", "libaom-av1", "libsvtav1":
            mapped = "libsvtav1"
        default:
            if ["h264_videotoolbox", "hevc_videotoolbox", "mpeg4", "mpeg2video", "wmv2", "flv", "mjpeg", "png", "apng", "libwebp", "gif"].contains(token) {
                mapped = token
            } else {
                mapped = targetExt == "webm" ? "libvpx-vp9" : "h264_videotoolbox"
            }
        }

        // Enforce container-codec compatibility so FFmpeg never aborts on mismatched container/codec pairs
        switch targetExt {
        case "mp4", "m4v", "ts", "3gp":
            return mapped == "prores_videotoolbox" ? "hevc_videotoolbox" : mapped
        case "webm":
            return ["libvpx-vp9", "libvpx", "libsvtav1", "copy"].contains(mapped) ? mapped : "libvpx-vp9"
        case "gif":
            return "gif"
        case "apng":
            return "apng"
        case "wmv":
            return ["wmv2", "copy"].contains(mapped) ? mapped : "wmv2"
        case "flv":
            return ["flv", "h264_videotoolbox", "copy"].contains(mapped) ? mapped : "flv"
        case "mxf":
            return ["mpeg2video", "h264_videotoolbox", "prores_videotoolbox", "copy"].contains(mapped) ? mapped : "mpeg2video"
        case "png":
            return "png"
        case "jpg", "jpeg":
            return "mjpeg"
        case "webp":
            return "libwebp"
        case "heic", "heif", "avif", "tiff", "bmp":
            return nil
        default:
            return mapped
        }
    }

    private static func sanitizeAudioCodec(_ raw: String?, targetExt: String) -> String? {
        guard let token = sanitizeToken(raw) else {
            switch targetExt {
            case "ac3": return "ac3"
            case "caf": return "alac"
            default: return nil
            }
        }
        let mapped: String
        switch token {
        case "copy", "aac", "aac_at", "libmp3lame", "mp3", "flac", "libopus", "opus",
             "libvorbis", "alac", "alac_at", "ac3", "eac3", "pcm_s16le", "pcm_s16be", "pcm_s24le", "pcm_f32le":
            if token == "mp3" { mapped = "libmp3lame" }
            else if token == "opus" { mapped = "libopus" }
            else { mapped = token }
        default:
            mapped = targetExt == "webm" ? "libopus" : "aac"
        }

        switch targetExt {
        case "webm":
            return ["libopus", "libvorbis", "copy"].contains(mapped) ? mapped : "libopus"
        case "wav":
            return ["pcm_s16le", "pcm_s24le", "pcm_f32le", "copy"].contains(mapped) ? mapped : "pcm_s16le"
        case "aiff":
            return ["pcm_s16be", "pcm_s16le", "pcm_s24le", "copy"].contains(mapped) ? mapped : "pcm_s16be"
        case "caf":
            return ["alac", "alac_at", "aac", "aac_at", "pcm_s16le", "pcm_s24le", "copy"].contains(mapped) ? mapped : "alac"
        case "ac3":
            return ["ac3", "eac3", "copy"].contains(mapped) ? mapped : "ac3"
        case "flac":
            return ["flac", "copy"].contains(mapped) ? mapped : "flac"
        case "mp3":
            return ["libmp3lame", "copy"].contains(mapped) ? mapped : "libmp3lame"
        case "opus":
            return ["libopus", "copy"].contains(mapped) ? mapped : "libopus"
        case "ogg":
            return ["libvorbis", "libopus", "copy"].contains(mapped) ? mapped : "libvorbis"
        case "m4a":
            return ["aac", "aac_at", "alac", "alac_at", "copy"].contains(mapped) ? mapped : "aac"
        case "m4r", "3gp":
            return ["aac", "aac_at", "copy"].contains(mapped) ? mapped : "aac"
        case "ts":
            return ["aac", "aac_at", "libmp3lame", "ac3", "eac3", "copy"].contains(mapped) ? mapped : "aac"
        default:
            return mapped
        }
    }

    // MARK: - 70. Deterministic CSV / TSV / JSON Statistical Profiler & Group-By Aggregator

    static func analyzeStructuredData(
        _ file: IntentFile,
        groupByColumn: String? = nil,
        valueColumn: String? = nil
    ) throws -> String {
        let raw = try readTextFile(file)
        let ext = URL(filePath: file.filename).pathExtension.lowercased()

        var headers: [String] = []
        var rows: [[String: String]] = []

        if ext == "json" || raw.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("[") || raw.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{") {
            if let data = raw.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) {
                var objectArray: [[String: Any]]?
                if let direct = obj as? [[String: Any]] {
                    objectArray = direct
                } else if let dict = obj as? [String: Any] {
                    // Find first array-of-objects property (e.g. {"items": [...], "data": [...]})
                    for val in dict.values {
                        if let nested = val as? [[String: Any]], !nested.isEmpty {
                            objectArray = nested
                            break
                        }
                    }
                }
                if let array = objectArray, !array.isEmpty {
                    var seenKeys = Set<String>()
                    for item in array.prefix(500) {
                        for key in item.keys.sorted() where seenKeys.insert(key).inserted {
                            headers.append(key)
                        }
                    }
                    for item in array {
                        var row: [String: String] = [:]
                        for key in headers {
                            if let val = item[key], !(val is NSNull) {
                                row[key] = "\(val)"
                            } else {
                                row[key] = ""
                            }
                        }
                        rows.append(row)
                    }
                }
            }
        }

        if rows.isEmpty {
            let normalized = raw
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
            let rawLines = normalized
                .components(separatedBy: "\n")
                .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            guard rawLines.count >= 2 else {
                throw StudioAdvancedEngineError.exportFailed
            }
            let delimiter: Character = (ext == "tsv" || (!rawLines[0].contains(",") && rawLines[0].contains("\t"))) ? "\t" : ","
            headers = parseDelimitedRow(rawLines[0], delimiter: delimiter)
            for line in rawLines.dropFirst() {
                let cells = parseDelimitedRow(line, delimiter: delimiter)
                var row: [String: String] = [:]
                for (i, header) in headers.enumerated() {
                    row[header] = i < cells.count ? cells[i] : ""
                }
                rows.append(row)
            }
        }

        guard !headers.isEmpty, !rows.isEmpty else {
            throw StudioAdvancedEngineError.exportFailed
        }

        func parseNumeric(_ rawVal: String) -> Double? {
            let cleaned = rawVal
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: ",", with: "")
                .replacingOccurrences(of: "$", with: "")
                .replacingOccurrences(of: "₩", with: "")
                .replacingOccurrences(of: "€", with: "")
                .replacingOccurrences(of: "£", with: "")
                .replacingOccurrences(of: "¥", with: "")
                .replacingOccurrences(of: "%", with: "")
            guard !cleaned.isEmpty else { return nil }
            return Double(cleaned)
        }

        func fmtNum(_ v: Double) -> String {
            if abs(v.rounded() - v) < 0.0001 && abs(v) < 1e12 {
                return String(format: "%.0f", v)
            }
            return String(format: "%.2f", v)
        }

        // Duplicate row count
        var seenRowFingerprints = Set<String>()
        var duplicateRows = 0
        for row in rows {
            let fp = headers.map { row[$0] ?? "" }.joined(separator: "\u{1F}")
            if !seenRowFingerprints.insert(fp).inserted {
                duplicateRows += 1
            }
        }

        var reportLines: [String] = [
            "Dataset: \(file.filename)",
            "Rows: \(rows.count) | Columns: \(headers.count) (\(headers.joined(separator: ", "))) | Duplicate rows: \(duplicateRows)"
        ]

        var numericColumns: [String] = []
        reportLines.append("\nColumn Summary:")
        for col in headers.prefix(16) {
            let vals = rows.map { ($0[col] ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
            let nonEmpty = vals.filter { !$0.isEmpty }
            let missing = rows.count - nonEmpty.count
            let nums = nonEmpty.compactMap(parseNumeric)

            if !nonEmpty.isEmpty && Double(nums.count) / Double(nonEmpty.count) >= 0.75 {
                numericColumns.append(col)
                let sorted = nums.sorted()
                let sum = nums.reduce(0, +)
                let mean = sum / Double(nums.count)
                let median: Double = sorted.count % 2 == 1
                    ? sorted[sorted.count / 2]
                    : (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2.0
                let missingTag = missing > 0 ? ", missing=\(missing)" : ""
                reportLines.append(
                    "- \(col) [numeric]: count=\(nums.count), sum=\(fmtNum(sum)), mean=\(fmtNum(mean)), median=\(fmtNum(median)), min=\(fmtNum(sorted.first ?? 0)), max=\(fmtNum(sorted.last ?? 0))\(missingTag)"
                )
            } else {
                var freq: [String: Int] = [:]
                for v in nonEmpty { freq[v, default: 0] += 1 }
                let top = freq
                    .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
                    .prefix(5)
                    .map { "\($0.key) (\($0.value))" }
                    .joined(separator: ", ")
                let missingTag = missing > 0 ? ", missing=\(missing)" : ""
                reportLines.append(
                    "- \(col) [text]: unique=\(freq.count)\(missingTag)\(top.isEmpty ? "" : ", top: \(top)")"
                )
            }
        }

        // Optional deterministic group-by aggregation (ideal input for createDataChart)
        if let rawGroup = groupByColumn?.trimmingCharacters(in: .whitespacesAndNewlines), !rawGroup.isEmpty {
            let matchedGroup = headers.first { $0.caseInsensitiveCompare(rawGroup) == .orderedSame }
                ?? headers.first { $0.lowercased().contains(rawGroup.lowercased()) }
            if let groupCol = matchedGroup {
                let matchedValCol: String? = {
                    if let rawVal = valueColumn?.trimmingCharacters(in: .whitespacesAndNewlines), !rawVal.isEmpty {
                        return headers.first { $0.caseInsensitiveCompare(rawVal) == .orderedSame }
                            ?? headers.first { $0.lowercased().contains(rawVal.lowercased()) }
                    }
                    return numericColumns.first { $0 != groupCol }
                }()

                var counts: [String: Int] = [:]
                var sums: [String: Double] = [:]
                for row in rows {
                    let keyRaw = (row[groupCol] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    let key = keyRaw.isEmpty ? "(empty)" : keyRaw
                    counts[key, default: 0] += 1
                    if let valCol = matchedValCol, let num = parseNumeric(row[valCol] ?? "") {
                        sums[key, default: 0] += num
                    }
                }

                if let valCol = matchedValCol, !sums.isEmpty {
                    let sortedGroups = sums.sorted { $0.value > $1.value }.prefix(15)
                    reportLines.append("\nGrouped by \(groupCol) (sum & avg of \(valCol)):")
                    for (k, total) in sortedGroups {
                        let cnt = counts[k] ?? 1
                        reportLines.append("- \(k): sum=\(fmtNum(total)), avg=\(fmtNum(total / Double(cnt))), count=\(cnt)")
                    }
                } else {
                    let sortedGroups = counts.sorted { $0.value > $1.value }.prefix(15)
                    reportLines.append("\nGrouped by \(groupCol) (row count):")
                    for (k, cnt) in sortedGroups {
                        reportLines.append("- \(k): count=\(cnt)")
                    }
                }
            }
        }

        return reportLines.joined(separator: "\n")
    }

    private static func parseDelimitedRow(_ line: String, delimiter: Character) -> [String] {
        var result: [String] = []
        var current = ""
        var inQuotes = false
        let chars = Array(line)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if ch == "\"" {
                if inQuotes && i + 1 < chars.count && chars[i + 1] == "\"" {
                    current.append("\"")
                    i += 1
                } else {
                    inQuotes.toggle()
                }
            } else if ch == delimiter && !inQuotes {
                result.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(ch)
            }
            i += 1
        }
        result.append(current.trimmingCharacters(in: .whitespaces))
        return result
    }

    // MARK: - 71. Deterministic Full-File Text Find & Replace

    static func replaceTextInDocument(
        _ file: IntentFile,
        find: String,
        replaceWith: String,
        caseSensitive: Bool = true
    ) throws -> (output: StudioOutputFile, replacementCount: Int) {
        guard !find.isEmpty else {
            throw StudioAdvancedEngineError.exportFailed
        }
        let original = try readTextFile(file)
        let options: String.CompareOptions = caseSensitive ? [] : [.caseInsensitive]

        var count = 0
        var searchStart = original.startIndex
        while let range = original.range(of: find, options: options, range: searchStart..<original.endIndex) {
            count += 1
            searchStart = range.upperBound
        }

        let updated = original.replacingOccurrences(of: find, with: replaceWith, options: options)
        let outputDir = try studioOutputDirectory()
        let ext = URL(filePath: file.filename).pathExtension.lowercased()
        let safeExt = ext.isEmpty ? "txt" : ext
        let stem = safeStem(from: file.filename, fallback: "edited")
        let destURL = outputDir.appending(
            path: "\(stem)_edited_\(UUID().uuidString.prefix(6)).\(safeExt)",
            directoryHint: .notDirectory
        )
        try updated.write(to: destURL, atomically: true, encoding: .utf8)
        return (makeOutputFile(url: destURL, filename: "\(stem)_edited.\(safeExt)"), count)
    }

    // MARK: - 72. Deterministic SRT / VTT Subtitle Timing Shifter (+/- Seconds)

    static func shiftSubtitleTimestamps(
        _ file: IntentFile,
        offsetSeconds: Double
    ) throws -> (output: StudioOutputFile, shiftedCueCount: Int) {
        let original = try readTextFile(file)
        let ext = URL(filePath: file.filename).pathExtension.lowercased()
        let isVTT = ext == "vtt" || original.trimmingCharacters(in: .whitespacesAndNewlines).uppercased().hasPrefix("WEBVTT")
        let sepChar: String = isVTT ? "." : ","

        let pattern = #"(\d{1,2}):(\d{2}):(\d{2})[,.](\d{3})"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            throw StudioAdvancedEngineError.exportFailed
        }

        func formatTimestamp(_ totalSeconds: Double) -> String {
            let clamped = max(0, totalSeconds)
            let totalMillis = Int((clamped * 1000.0).rounded())
            let ms = totalMillis % 1000
            let totalSec = totalMillis / 1000
            let sec = totalSec % 60
            let min = (totalSec / 60) % 60
            let hr = totalSec / 3600
            return String(format: "%02d:%02d:%02d%@%03d", hr, min, sec, sepChar, ms)
        }

        let lines = original
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")

        var shiftedCues = 0
        var outLines: [String] = []
        for line in lines {
            guard line.contains("-->") else {
                outLines.append(line)
                continue
            }
            let nsLine = line as NSString
            let matches = regex.matches(in: line, range: NSRange(location: 0, length: nsLine.length))
            guard !matches.isEmpty else {
                outLines.append(line)
                continue
            }
            var mutable = line
            for match in matches.reversed() {
                guard match.numberOfRanges == 5,
                      let fullRange = Range(match.range, in: mutable),
                      let h = Int(nsLine.substring(with: match.range(at: 1))),
                      let m = Int(nsLine.substring(with: match.range(at: 2))),
                      let s = Int(nsLine.substring(with: match.range(at: 3))),
                      let ms = Int(nsLine.substring(with: match.range(at: 4))) else {
                    continue
                }
                let seconds = Double(h * 3600 + m * 60 + s) + Double(ms) / 1000.0 + offsetSeconds
                mutable.replaceSubrange(fullRange, with: formatTimestamp(seconds))
            }
            shiftedCues += 1
            outLines.append(mutable)
        }

        let updated = outLines.joined(separator: "\n")
        let outputDir = try studioOutputDirectory()
        let outExt = isVTT ? "vtt" : "srt"
        let stem = safeStem(from: file.filename, fallback: "subtitles")
        let destURL = outputDir.appending(
            path: "\(stem)_synced_\(UUID().uuidString.prefix(6)).\(outExt)",
            directoryHint: .notDirectory
        )
        try updated.write(to: destURL, atomically: true, encoding: .utf8)
        return (makeOutputFile(url: destURL, filename: "\(stem)_synced.\(outExt)"), shiftedCues)
    }

    // MARK: - Searchable OCR PDF (Apple Vision RecognizeTextRequest + Invisible CoreGraphics Text Layer)

    /// Converts a scanned or image-based PDF into a fully text-searchable & selectable PDF
    /// by running on-device Apple Vision OCR on each page and embedding an invisible aligned
    /// CoreText layer directly over the original page content.
    static func createSearchablePDF(_ file: IntentFile) async throws -> (output: StudioOutputFile, ocrPageCount: Int, totalBlocks: Int) {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "pdf")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "document")
        let destURL = outputDir.appending(
            path: "\(stem)_searchable_\(UUID().uuidString.prefix(6)).pdf",
            directoryHint: .notDirectory
        )

        struct OCRPageLine: Sendable {
            let text: String
            let normalizedBox: CGRect
        }

        let pageCount: Int = SecurityScopedResourceAccess.withAccess(to: src.url) {
            PDFDocument(url: src.url)?.pageCount ?? 0
        }
        guard pageCount > 0 else {
            throw StudioAdvancedEngineError.invalidPDF
        }

        let maxPages = min(pageCount, 30)
        var ocrResultsByPage: [Int: [OCRPageLine]] = [:]
        var ocrPages = 0
        var totalBlocks = 0

        for pageIndex in 0..<maxPages {
            try Task.checkCancellation()
            let (existingTextCount, renderedCG): (Int, CGImage?) = SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let doc = PDFDocument(url: src.url), let page = doc.page(at: pageIndex) else {
                    return (0, nil)
                }
                let existing = (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if existing.count >= 40 {
                    return (existing.count, nil)
                }
                let bounds = page.bounds(for: .mediaBox)
                let renderScale: CGFloat = 2.0
                let pw = max(1, Int((bounds.width * renderScale).rounded()))
                let ph = max(1, Int((bounds.height * renderScale).rounded()))
                guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                      let bmp = CGContext(
                          data: nil,
                          width: pw,
                          height: ph,
                          bitsPerComponent: 8,
                          bytesPerRow: 0,
                          space: colorSpace,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                      ) else {
                    return (0, nil)
                }
                bmp.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
                bmp.fill(CGRect(x: 0, y: 0, width: pw, height: ph))
                bmp.scaleBy(x: renderScale, y: renderScale)
                bmp.translateBy(x: -bounds.origin.x, y: -bounds.origin.y)
                page.draw(with: .mediaBox, to: bmp)
                return (existing.count, bmp.makeImage())
            }

            guard existingTextCount < 40, let cgImage = renderedCG else { continue }
            var request = RecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.automaticallyDetectsLanguage = true
            let observations = (try? await request.perform(on: cgImage)) ?? []
            var lines: [OCRPageLine] = []
            for obs in observations {
                guard let candidate = obs.topCandidates(1).first else { continue }
                let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                let box = obs.boundingBox.cgRect
                lines.append(OCRPageLine(text: text, normalizedBox: box))
            }
            if !lines.isEmpty {
                ocrResultsByPage[pageIndex] = lines
                ocrPages += 1
                totalBlocks += lines.count
            }
        }

        try SecurityScopedResourceAccess.withAccess(to: src.url) {
            guard let doc = PDFDocument(url: src.url), doc.pageCount > 0 else {
                throw StudioAdvancedEngineError.invalidPDF
            }
            var defaultBox = CGRect(x: 0, y: 0, width: 612, height: 792)
            guard let pdfCtx = CGContext(destURL as CFURL, mediaBox: &defaultBox, nil) else {
                throw StudioAdvancedEngineError.exportFailed
            }

            for idx in 0..<doc.pageCount {
                try Task.checkCancellation()
                guard let page = doc.page(at: idx) else { continue }
                let bounds = page.bounds(for: .mediaBox)
                var mediaBox = CGRect(origin: .zero, size: bounds.size)
                let boxData = Data(bytes: &mediaBox, count: MemoryLayout<CGRect>.size)

                pdfCtx.beginPDFPage([kCGPDFContextMediaBox: boxData] as CFDictionary)
                pdfCtx.saveGState()
                pdfCtx.translateBy(x: -bounds.origin.x, y: -bounds.origin.y)
                page.draw(with: .mediaBox, to: pdfCtx)
                pdfCtx.restoreGState()

                if let ocrLines = ocrResultsByPage[idx], !ocrLines.isEmpty {
                    pdfCtx.saveGState()
                    pdfCtx.setTextDrawingMode(.invisible)
                    for item in ocrLines {
                        let rectX = item.normalizedBox.minX * bounds.width
                        let rectY = item.normalizedBox.minY * bounds.height
                        let rectW = max(12, item.normalizedBox.width * bounds.width)
                        let rectH = max(8, item.normalizedBox.height * bounds.height)
                        let fontSize = max(6, min(rectH * 0.85, 72))
                        let font = CTFontCreateWithName("Helvetica" as CFString, fontSize, nil)
                        let attrs: [NSAttributedString.Key: Any] = [
                            NSAttributedString.Key(kCTFontAttributeName as String): font
                        ]
                        let line = CTLineCreateWithAttributedString(NSAttributedString(string: item.text, attributes: attrs))
                        let lineWidth = max(1, CTLineGetTypographicBounds(line, nil, nil, nil))
                        let scaleX = min(max(rectW / lineWidth, 0.35), 2.5)
                        pdfCtx.saveGState()
                        pdfCtx.translateBy(x: rectX, y: rectY)
                        pdfCtx.scaleBy(x: scaleX, y: 1.0)
                        pdfCtx.textPosition = .zero
                        CTLineDraw(line, pdfCtx)
                        pdfCtx.restoreGState()
                    }
                    pdfCtx.restoreGState()
                }

                pdfCtx.endPDFPage()
            }
            pdfCtx.closePDF()
        }

        return (makeOutputFile(url: destURL, filename: "\(stem)_searchable.pdf"), ocrPages, totalBlocks)
    }

    // MARK: - Metal CoreImage Smart Upscale & Denoise (2× / 4× Super-Resolution)

    /// Upscales and restores images using Apple's GPU-accelerated CoreImage pipeline:
    /// optional `CINoiseReduction` + `CILanczosScaleTransform` + `CIUnsharpMask`.
    static func upscaleAndEnhanceImages(
        _ files: [IntentFile],
        scaleFactor: Double = 2.0,
        denoise: Bool = true
    ) async throws -> [StudioOutputFile] {
        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext()
        let clampedScale = max(1.25, min(scaleFactor, 4.0))
        var outputs: [StudioOutputFile] = []

        for file in files {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let stem = safeStem(from: file.filename, fallback: "upscaled")
            let ext = src.url.pathExtension.lowercased() == "jpg" || src.url.pathExtension.lowercased() == "jpeg" ? "jpg" : "png"
            let utType: UTType = ext == "png" ? .png : .jpeg
            let scaleTag = clampedScale.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(clampedScale))x" : String(format: "%.1fx", clampedScale)
            let destURL = outputDir.appending(
                path: "\(stem)_\(scaleTag)_\(UUID().uuidString.prefix(6)).\(ext)",
                directoryHint: .notDirectory
            )

            let ok: Bool = SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let baseImage = CIImage(contentsOf: src.url, options: [.applyOrientationProperty: true]) else {
                    return false
                }
                let srcW = max(baseImage.extent.width, 1)
                let srcH = max(baseImage.extent.height, 1)
                // Guard against exceeding safe 8K GPU texture dimension
                let maxDim: CGFloat = 7680
                let effectiveScale = min(CGFloat(clampedScale), maxDim / max(srcW, srcH))
                var working = baseImage

                if denoise, let nr = CIFilter(name: "CINoiseReduction") {
                    nr.setValue(working, forKey: kCIInputImageKey)
                    nr.setValue(0.02, forKey: "inputNoiseLevel")
                    nr.setValue(0.45, forKey: "inputSharpness")
                    if let out = nr.outputImage { working = out }
                }

                if effectiveScale > 1.01, let lanczos = CIFilter(name: "CILanczosScaleTransform") {
                    lanczos.setValue(working, forKey: kCIInputImageKey)
                    lanczos.setValue(effectiveScale, forKey: kCIInputScaleKey)
                    lanczos.setValue(1.0, forKey: kCIInputAspectRatioKey)
                    if let out = lanczos.outputImage { working = out }
                }

                if let sharpen = CIFilter(name: "CIUnsharpMask") {
                    sharpen.setValue(working, forKey: kCIInputImageKey)
                    sharpen.setValue(1.8, forKey: kCIInputRadiusKey)
                    sharpen.setValue(0.55, forKey: kCIInputIntensityKey)
                    if let out = sharpen.outputImage { working = out }
                }

                let targetExtent = CGRect(
                    x: working.extent.origin.x.rounded(),
                    y: working.extent.origin.y.rounded(),
                    width: max(1, working.extent.width.rounded()),
                    height: max(1, working.extent.height.rounded())
                )
                guard let cgImage = ciContext.createCGImage(working, from: targetExtent) else {
                    return false
                }
                return writeCGImage(cgImage, to: destURL, utType: utType)
            }

            if ok {
                outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_\(scaleTag).\(ext)"))
            }
        }

        if outputs.isEmpty { throw StudioAdvancedEngineError.imageProcessingFailed }
        return outputs
    }

    // MARK: - Automatic Video Jump-Cut Silence Remover (AVAssetReader PCM Energy + AVMutableComposition)

    /// Analyzes the audio track of a video using `AVAssetReader` to locate silent pauses
    /// (dead air) and splices active speech/sound segments together via `AVMutableComposition`.
    static func removeVideoSilence(
        _ file: IntentFile,
        minSilenceDuration: Double = 0.65
    ) async throws -> (output: StudioOutputFile, removedSeconds: Double, keptSegments: Int) {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "mp4")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "video")
        let destURL = outputDir.appending(
            path: "\(stem)_jumpcut_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        let (removedSec, segmentCount): (Double, Int) = try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            let duration = try await asset.load(.duration)
            let totalSec = CMTimeGetSeconds(duration)
            guard totalSec.isFinite, totalSec > 0.5,
                  let vTrack = try await asset.loadTracks(withMediaType: .video).first else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }
            guard let aTrack = try await asset.loadTracks(withMediaType: .audio).first else {
                throw StudioAdvancedEngineError.noAudioTrackFound
            }

            // Compute 50ms RMS energy bins across the audio track
            let binDuration = 0.05
            let reader = try AVAssetReader(asset: asset)
            let outputSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsNonInterleaved: false,
                AVSampleRateKey: 16_000,
                AVNumberOfChannelsKey: 1
            ]
            let trackOutput = AVAssetReaderTrackOutput(track: aTrack, outputSettings: outputSettings)
            guard reader.canAdd(trackOutput) else { throw StudioAdvancedEngineError.exportFailed }
            reader.add(trackOutput)
            reader.startReading()

            let samplesPerBin = Int(16_000.0 * binDuration)
            var binRMS: [Double] = []
            var sumSq: Double = 0
            var countInBin = 0

            while let sampleBuffer = trackOutput.copyNextSampleBuffer() {
                try Task.checkCancellation()
                guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { continue }
                let length = CMBlockBufferGetDataLength(blockBuffer)
                var data = Data(count: length)
                data.withUnsafeMutableBytes { rawPtr in
                    if let base = rawPtr.baseAddress {
                        _ = CMBlockBufferCopyDataBytes(blockBuffer, atOffset: 0, dataLength: length, destination: base)
                    }
                }
                data.withUnsafeBytes { ptr in
                    let int16Ptr = ptr.bindMemory(to: Int16.self)
                    for i in 0..<int16Ptr.count {
                        let norm = Double(int16Ptr[i]) / Double(Int16.max)
                        sumSq += norm * norm
                        countInBin += 1
                        if countInBin >= samplesPerBin {
                            binRMS.append(sqrt(sumSq / Double(countInBin)))
                            sumSq = 0
                            countInBin = 0
                        }
                    }
                }
            }
            if countInBin > 0 {
                binRMS.append(sqrt(sumSq / Double(countInBin)))
            }

            guard !binRMS.isEmpty else {
                throw StudioAdvancedEngineError.noAudioTrackFound
            }

            // Adaptive threshold relative to 90th percentile speech energy
            let sortedRMS = binRMS.sorted()
            let p90 = sortedRMS[min(sortedRMS.count - 1, Int(Double(sortedRMS.count) * 0.90))]
            let threshold = max(0.012, min(0.065, p90 * 0.14))

            let isActive = binRMS.map { $0 >= threshold }
            let minGapBins = max(4, Int((minSilenceDuration / binDuration).rounded()))
            let padBins = 2 // 0.10s natural breathing margin around speech

            // Merge short silent gaps (< minSilenceDuration) into active speech
            var mergedActive = isActive
            var idx = 0
            while idx < mergedActive.count {
                if !mergedActive[idx] {
                    var end = idx
                    while end < mergedActive.count && !mergedActive[end] { end += 1 }
                    if end - idx < minGapBins {
                        for k in idx..<end { mergedActive[k] = true }
                    }
                    idx = end
                } else {
                    idx += 1
                }
            }

            // Expand active segments by padBins and build time ranges
            var padded = mergedActive
            for i in 0..<mergedActive.count where mergedActive[i] {
                let lo = max(0, i - padBins)
                let hi = min(mergedActive.count - 1, i + padBins)
                for k in lo...hi { padded[k] = true }
            }

            var ranges: [(start: Double, end: Double)] = []
            var cursorIdx = 0
            while cursorIdx < padded.count {
                if padded[cursorIdx] {
                    var endIdx = cursorIdx
                    while endIdx < padded.count && padded[endIdx] { endIdx += 1 }
                    let s = max(0, Double(cursorIdx) * binDuration)
                    let e = min(totalSec, Double(endIdx) * binDuration)
                    if e - s >= 0.15 {
                        ranges.append((s, e))
                    }
                    cursorIdx = endIdx
                } else {
                    cursorIdx += 1
                }
            }

            if ranges.isEmpty {
                ranges = [(0, totalSec)]
            }

            let comp = AVMutableComposition()
            guard let compVideo = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
                  let compAudio = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            compVideo.preferredTransform = try await vTrack.load(.preferredTransform)

            var insertAt = CMTime.zero
            var keptTotal = 0.0
            for seg in ranges {
                try Task.checkCancellation()
                let range = CMTimeRange(
                    start: CMTime(seconds: seg.start, preferredTimescale: 600),
                    end: CMTime(seconds: seg.end, preferredTimescale: 600)
                )
                try compVideo.insertTimeRange(range, of: vTrack, at: insertAt)
                try compAudio.insertTimeRange(range, of: aTrack, at: insertAt)
                insertAt = CMTimeAdd(insertAt, range.duration)
                keptTotal += (seg.end - seg.start)
            }

            guard let exporter = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            exporter.shouldOptimizeForNetworkUse = true
            try await exporter.export(to: destURL, as: .mp4)
            return (max(0, totalSec - keptTotal), ranges.count)
        }

        return (makeOutputFile(url: destURL, filename: "\(stem)_jumpcut.mp4"), removedSec, segmentCount)
    }

    // MARK: - Photo EXIF, Camera & GPS Metadata Inspector (ImageIO)

    static func inspectPhotoEXIFMetadata(_ files: [IntentFile]) async throws -> String {
        var sections: [String] = []
        for file in files.prefix(8) {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "jpg")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let report: String = SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let source = CGImageSourceCreateWithURL(src.url as CFURL, nil),
                      let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
                    return "\(file.filename): No readable image metadata."
                }
                var lines: [String] = ["### \(file.filename)"]
                let w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
                let h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
                if w > 0 && h > 0 {
                    let mp = Double(w * h) / 1_000_000.0
                    lines.append(String(format: "- Resolution: %d × %d (%.1f MP)", w, h, mp))
                }
                if let profile = props[kCGImagePropertyProfileName] as? String, !profile.isEmpty {
                    lines.append("- Color Profile: \(profile)")
                }
                if let depth = (props[kCGImagePropertyDepth] as? NSNumber)?.intValue {
                    let hasAlpha = (props[kCGImagePropertyHasAlpha] as? Bool) == true ? " · Alpha" : ""
                    lines.append("- Bit Depth: \(depth)-bit\(hasAlpha)")
                }
                if let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
                    let make = (tiff[kCGImagePropertyTIFFMake] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let model = (tiff[kCGImagePropertyTIFFModel] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let camera = [make, model].filter { !$0.isEmpty }.joined(separator: " ")
                    if !camera.isEmpty {
                        lines.append("- Camera: \(camera)")
                    }
                }
                if let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] {
                    if let lens = exif[kCGImagePropertyExifLensModel] as? String, !lens.isEmpty {
                        lines.append("- Lens: \(lens)")
                    }
                    var exposureParts: [String] = []
                    if let focal = (exif[kCGImagePropertyExifFocalLength] as? NSNumber)?.doubleValue {
                        exposureParts.append(String(format: "%.0fmm", focal))
                    }
                    if let fNum = (exif[kCGImagePropertyExifFNumber] as? NSNumber)?.doubleValue {
                        exposureParts.append(String(format: "f/%.1f", fNum))
                    }
                    if let expTime = (exif[kCGImagePropertyExifExposureTime] as? NSNumber)?.doubleValue, expTime > 0 {
                        if expTime < 1.0 {
                            exposureParts.append("1/\(max(1, Int((1.0 / expTime).rounded())))s")
                        } else {
                            exposureParts.append(String(format: "%.1fs", expTime))
                        }
                    }
                    if let isoArr = exif[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber], let iso = isoArr.first?.intValue {
                        exposureParts.append("ISO \(iso)")
                    }
                    if !exposureParts.isEmpty {
                        lines.append("- Exposure: \(exposureParts.joined(separator: " · "))")
                    }
                    if let dateTaken = exif[kCGImagePropertyExifDateTimeOriginal] as? String, !dateTaken.isEmpty {
                        lines.append("- Captured: \(dateTaken)")
                    }
                }
                if let gps = props[kCGImagePropertyGPSDictionary] as? [CFString: Any],
                   var lat = (gps[kCGImagePropertyGPSLatitude] as? NSNumber)?.doubleValue,
                   var lon = (gps[kCGImagePropertyGPSLongitude] as? NSNumber)?.doubleValue {
                    let latRef = (gps[kCGImagePropertyGPSLatitudeRef] as? String)?.uppercased() ?? "N"
                    let lonRef = (gps[kCGImagePropertyGPSLongitudeRef] as? String)?.uppercased() ?? "E"
                    if latRef == "S" { lat = -abs(lat) }
                    if lonRef == "W" { lon = -abs(lon) }
                    lines.append(String(format: "- GPS Coordinates: %.5f, %.5f", lat, lon))
                } else {
                    lines.append("- GPS Coordinates: None")
                }
                return lines.joined(separator: "\n")
            }
            sections.append(report)
        }
        return sections.joined(separator: "\n\n")
    }

    // MARK: - 1-Click Privacy Shield (Vision Face Anonymize + Sensitive Text Redact + EXIF/GPS Scrub)

    static func createPrivacySafeImages(
        _ files: [IntentFile],
        mosaicFaces: Bool = true
    ) async throws -> (outputs: [StudioOutputFile], facesDetected: Int, redactedTextRegions: Int) {
        let facePass = try await blurFacesInImages(files, mosaic: mosaicFaces)
        let intermediateFiles: [IntentFile] = facePass.outputs.map { out in
            let ext = out.url.pathExtension
            let type = UTType(filenameExtension: ext) ?? .image
            return IntentFile(fileURL: out.url, filename: out.filename, type: type)
        }
        defer {
            for temp in facePass.outputs {
                try? OutputPathUtilities.removeFileIfExists(at: temp.url)
            }
        }
        let textPass = try await redactSensitiveTextInImages(intermediateFiles, keywords: [])
        let renamedOutputs: [StudioOutputFile] = textPass.outputs.map { out in
            let stem = safeStem(from: out.filename, fallback: "photo")
                .replacingOccurrences(of: "_redacted", with: "")
            let ext = out.fileExtension.lowercased().isEmpty ? "jpg" : out.fileExtension.lowercased()
            return StudioOutputFile(
                url: out.url,
                filename: "\(stem)_safe.\(ext)",
                sizeBytes: out.sizeBytes,
                fileExtension: out.fileExtension
            )
        }
        return (renamedOutputs, facePass.totalFacesDetected, textPass.redactedCount)
    }

    // MARK: - Pro Auto-Enhance & Horizon Auto-Level (Vision + CoreImage Metal GPU)

    static func proAutoEnhanceImages(
        _ files: [IntentFile]
    ) async throws -> (outputs: [StudioOutputFile], leveledCount: Int) {
        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext()
        var outputs: [StudioOutputFile] = []
        var leveledCount = 0

        for file in files {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "jpg")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let stem = safeStem(from: file.filename, fallback: "photo")
            let ext = src.url.pathExtension.lowercased() == "png" ? "png" : "jpg"
            let utType: UTType = ext == "png" ? .png : .jpeg
            let destURL = outputDir.appending(
                path: "\(stem)_enhanced_\(UUID().uuidString.prefix(6)).\(ext)",
                directoryHint: .notDirectory
            )

            let loadedCG: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                loadOrientedCGImage(from: src.url, context: ciContext)
            }
            guard let cgImage = loadedCG else { continue }

            var workingCI = CIImage(cgImage: cgImage)
            let origExtent = workingCI.extent

            // 1. Vision horizon auto-leveling with inscribed crop (zero black corners)
            if let horizon = try? await DetectHorizonRequest().perform(on: cgImage) {
                let radians = horizon.angle.converted(to: .radians).value
                let absDeg = abs(radians) * 180.0 / .pi
                if absDeg >= 0.4 && absDeg <= 18.0 {
                    let cx = origExtent.midX
                    let cy = origExtent.midY
                    let rot = CGAffineTransform(translationX: cx, y: cy)
                        .rotated(by: CGFloat(-radians))
                        .translatedBy(x: -cx, y: -cy)
                    let rotated = workingCI.transformed(by: rot)
                    let absR = abs(radians)
                    let w = Double(origExtent.width)
                    let h = Double(origExtent.height)
                    let cosA = cos(absR)
                    let sinA = sin(absR)
                    let cropW = max(1.0, (w * cosA - h * sinA) / max(0.01, cosA * cosA - sinA * sinA))
                    let cropH = max(1.0, (h * cosA - w * sinA) / max(0.01, cosA * cosA - sinA * sinA))
                    let safeW = min(w, cropW)
                    let safeH = min(h, cropH)
                    if safeW > w * 0.65 && safeH > h * 0.65 {
                        let cropRect = CGRect(
                            x: cx - CGFloat(safeW) / 2,
                            y: cy - CGFloat(safeH) / 2,
                            width: CGFloat(safeW),
                            height: CGFloat(safeH)
                        )
                        workingCI = rotated.cropped(to: cropRect)
                        leveledCount += 1
                    }
                }
            }

            // 2. Apple CoreImage auto-adjustment pipeline (exposure, white balance, vibrance, tone)
            for filter in workingCI.autoAdjustmentFilters() {
                filter.setValue(workingCI, forKey: kCIInputImageKey)
                if let out = filter.outputImage {
                    workingCI = out
                }
            }

            // 3. Subtle clarity sharpening
            if let sharpen = CIFilter(name: "CIUnsharpMask") {
                sharpen.setValue(workingCI, forKey: kCIInputImageKey)
                sharpen.setValue(1.4, forKey: kCIInputRadiusKey)
                sharpen.setValue(0.35, forKey: kCIInputIntensityKey)
                if let out = sharpen.outputImage {
                    workingCI = out.cropped(to: workingCI.extent)
                }
            }

            if let finalCG = ciContext.createCGImage(workingCI, from: workingCI.extent),
               writeCGImage(finalCG, to: destURL, utType: utType) {
                outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_pro.\(ext)"))
            }
        }

        if outputs.isEmpty { throw StudioAdvancedEngineError.imageProcessingFailed }
        return (outputs, leveledCount)
    }

    // MARK: - Smart Content & Date Auto-Rename (Vision + ImageIO EXIF + PDFKit + AVFoundation)

    static func smartAutoRenameFiles(
        _ files: [IntentFile]
    ) async throws -> [StudioOutputFile] {
        let outputDir = try studioOutputDirectory()
        var outputs: [StudioOutputFile] = []
        let padWidth = max(2, String(files.count).count)

        let fallbackFormatter = DateFormatter()
        fallbackFormatter.locale = Locale(identifier: "en_US_POSIX")
        fallbackFormatter.dateFormat = "yyyy-MM-dd"

        func cleanSlug(_ raw: String) -> String {
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
            let lowered = raw
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
                .replacingOccurrences(of: " ", with: "-")
            let filtered = lowered.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
            let collapsed = String(filtered)
                .replacingOccurrences(of: "--", with: "-")
                .trimmingCharacters(in: CharacterSet(charactersIn: "-_"))
            return String(collapsed.prefix(28))
        }

        for (index, file) in files.enumerated() {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "dat")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let ext = URL(filePath: file.filename).pathExtension.lowercased()
            let seq = String(format: "%0\(padWidth)d", index + 1)

            var datePrefix: String?
            var descriptor: String?

            if ContentViewModelSupport.isImageInputURL(src.url) {
                let (exifDate, cgThumb): (String?, CGImage?) = SecurityScopedResourceAccess.withAccess(to: src.url) {
                    guard let source = CGImageSourceCreateWithURL(src.url as CFURL, nil) else { return (nil, nil) }
                    var parsedDate: String?
                    if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                       let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any],
                       let rawDate = exif[kCGImagePropertyExifDateTimeOriginal] as? String {
                        let datePart = rawDate.split(separator: " ").first.map(String.init) ?? ""
                        let dashed = datePart.replacingOccurrences(of: ":", with: "-")
                        if dashed.count == 10 { parsedDate = dashed }
                    }
                    let opts: [CFString: Any] = [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceThumbnailMaxPixelSize: 512,
                        kCGImageSourceCreateThumbnailWithTransform: true
                    ]
                    return (parsedDate, CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary))
                }
                datePrefix = exifDate
                if let cgThumb,
                   let labels = try? await ClassifyImageRequest().perform(on: cgThumb),
                   let top = labels.first(where: { $0.confidence >= 0.25 }) {
                    descriptor = cleanSlug(top.identifier.replacingOccurrences(of: "_", with: "-"))
                }
                if descriptor?.isEmpty != false { descriptor = "photo" }
            } else if ext == "pdf" {
                let pdfTitle: String? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                    guard let doc = PDFDocument(url: src.url) else { return nil }
                    if let title = doc.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String,
                       !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        return cleanSlug(title)
                    }
                    if let firstLine = doc.page(at: 0)?.string?
                        .components(separatedBy: .newlines)
                        .map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) })
                        .first(where: { $0.count >= 4 }) {
                        let slug = cleanSlug(firstLine)
                        if !slug.isEmpty { return slug }
                    }
                    return "document-\(doc.pageCount)p"
                }
                descriptor = (pdfTitle?.isEmpty == false) ? pdfTitle : "document"
            } else if ContentViewModelSupport.isVideoInputURL(src.url) {
                let resTag: String = await SecurityScopedResourceAccess.withAccess(to: src.url) {
                    let asset = AVURLAsset(url: src.url)
                    if let track = try? await asset.loadTracks(withMediaType: .video).first,
                       let nat = try? await track.load(.naturalSize) {
                        let maxDim = Int(max(abs(nat.width), abs(nat.height)).rounded())
                        if maxDim >= 3840 { return "video-4k" }
                        if maxDim >= 1920 { return "video-1080p" }
                    }
                    return "video"
                }
                descriptor = resTag
            } else {
                descriptor = cleanSlug(safeStem(from: file.filename, fallback: "file"))
            }

            if datePrefix == nil {
                let modDate: Date = SecurityScopedResourceAccess.withAccess(to: src.url) {
                    (try? src.url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey]))
                        .flatMap { $0.creationDate ?? $0.contentModificationDate } ?? Date()
                }
                datePrefix = fallbackFormatter.string(from: modDate)
            }

            let finalStem = [datePrefix, descriptor, seq]
                .compactMap { $0 }
                .filter { !$0.isEmpty }
                .joined(separator: "_")
            let displayFilename = ext.isEmpty ? finalStem : "\(finalStem).\(ext)"
            let uniqueDiskName = ext.isEmpty
                ? "\(finalStem)_\(UUID().uuidString.prefix(5))"
                : "\(finalStem)_\(UUID().uuidString.prefix(5)).\(ext)"
            let destURL = outputDir.appending(path: uniqueDiskName, directoryHint: .notDirectory)

            try SecurityScopedResourceAccess.withAccess(to: src.url) {
                try? FileManager.default.removeItem(at: destURL)
                try FileManager.default.copyItem(at: src.url, to: destURL)
            }
            outputs.append(makeOutputFile(url: destURL, filename: displayFilename))
        }

        if outputs.isEmpty { throw StudioAdvancedEngineError.exportFailed }
        return outputs
    }

    // MARK: Animated Image Frame Extractor (ImageIO: GIF / WebP / APNG / HEICS)

    /// Extracts evenly spaced or all key frames from an animated image (GIF, animated WebP, APNG)
    /// into crisp standalone PNG files using native `ImageIO`.
    static func extractAnimatedImageFrames(
        _ file: IntentFile,
        maxFrames: Int = 12
    ) async throws -> (outputs: [StudioOutputFile], totalFrames: Int) {
        let src = try materialize(file, fallbackExtension: "gif")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let limit = max(2, min(maxFrames, 24))
        let outputDir = try studioOutputDirectory()
        let stem = safeStem(from: file.filename, fallback: "Animated")

        return try SecurityScopedResourceAccess.withAccess(to: src.url) {
            guard let source = CGImageSourceCreateWithURL(src.url as CFURL, nil) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            let totalCount = CGImageSourceGetCount(source)
            guard totalCount >= 1 else { throw StudioAdvancedEngineError.imageProcessingFailed }

            let indices: [Int]
            if totalCount <= limit {
                indices = Array(0..<totalCount)
            } else {
                indices = (0..<limit).map { i in
                    Int((Double(i) * Double(totalCount - 1) / Double(max(1, limit - 1))).rounded())
                }
            }

            var outputs: [StudioOutputFile] = []
            for (seq, frameIdx) in indices.enumerated() {
                guard let cgImage = CGImageSourceCreateImageAtIndex(source, frameIdx, nil) else { continue }
                let label = String(format: "%02d", seq + 1)
                let displayName = "\(stem)_frame_\(label).png"
                let destURL = outputDir.appending(
                    path: "\(stem)_frame_\(label)_\(UUID().uuidString.prefix(5)).png",
                    directoryHint: .notDirectory
                )
                guard let dest = CGImageDestinationCreateWithURL(destURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
                    continue
                }
                CGImageDestinationAddImage(dest, cgImage, nil)
                if CGImageDestinationFinalize(dest) {
                    outputs.append(makeOutputFile(url: destURL, filename: displayName))
                }
            }
            if outputs.isEmpty { throw StudioAdvancedEngineError.exportFailed }
            return (outputs, totalCount)
        }
    }

    // MARK: On-Device Document Privacy Redactor (NSDataDetector + Regex)

    /// Redacts emails, phone numbers, card/account numbers, and ID/SSN patterns across attached
    /// text, Markdown, CSV, JSON, or subtitle documents so they can be shared safely.
    static func redactSensitiveTextInDocuments(
        _ files: [IntentFile]
    ) async throws -> (outputs: [StudioOutputFile], totalRedactions: Int) {
        guard !files.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile(String(localized: "at least one document"))
        }
        let outputDir = try studioOutputDirectory()
        var outputs: [StudioOutputFile] = []
        var totalRedactions = 0

        let patterns: [(regex: NSRegularExpression, replacement: String)] = [
            (try NSRegularExpression(pattern: #"[A-Z0-9a-z._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#), "[REDACTED_EMAIL]"),
            (try NSRegularExpression(pattern: #"\b\d{6}\s*-\s*[1-4]\d{6}\b"#), "[REDACTED_ID]"),
            (try NSRegularExpression(pattern: #"\b\d{3}-\d{2}-\d{4}\b"#), "[REDACTED_SSN]"),
            (try NSRegularExpression(pattern: #"\b(?:\d{4}[\s\-]?){3}\d{4}\b"#), "[REDACTED_CARD]"),
            (try NSRegularExpression(pattern: #"(?:\+82[\s\-]?|0)(?:10|11|16|17|18|19|2|[3-6][1-5])[\s\-]?\d{3,4}[\s\-]?\d{4}\b"#), "[REDACTED_PHONE]")
        ]
        let phoneDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.phoneNumber.rawValue)

        for file in files {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "txt")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let rawText: String = try SecurityScopedResourceAccess.withAccess(to: src.url) {
                let data = try Data(contentsOf: src.url)
                return decodeTextData(data)
            }
            guard !rawText.isEmpty else { continue }

            var working = rawText
            var fileCount = 0

            for (regex, token) in patterns {
                let range = NSRange(location: 0, length: (working as NSString).length)
                let matches = regex.numberOfMatches(in: working, range: range)
                if matches > 0 {
                    working = regex.stringByReplacingMatches(in: working, range: range, withTemplate: token)
                    fileCount += matches
                }
            }

            if let phoneDetector {
                let ns = working as NSString
                let matches = phoneDetector.matches(in: working, range: NSRange(location: 0, length: ns.length))
                for match in matches.reversed() {
                    if let r = Range(match.range, in: working) {
                        let snippet = String(working[r])
                        if !snippet.contains("REDACTED") {
                            working.replaceSubrange(r, with: "[REDACTED_PHONE]")
                            fileCount += 1
                        }
                    }
                }
            }

            totalRedactions += fileCount
            let ext = src.url.pathExtension.isEmpty ? "txt" : src.url.pathExtension.lowercased()
            let stem = safeStem(from: file.filename, fallback: "Document")
            let displayName = "\(stem)_redacted.\(ext)"
            let destURL = outputDir.appending(
                path: "\(stem)_redacted_\(UUID().uuidString.prefix(5)).\(ext)",
                directoryHint: .notDirectory
            )
            try Data(working.utf8).write(to: destURL, options: .atomic)
            outputs.append(makeOutputFile(url: destURL, filename: displayName))
        }

        if outputs.isEmpty { throw StudioAdvancedEngineError.exportFailed }
        return (outputs, totalRedactions)
    }

    // MARK: On-Device Document Text Metrics & Entity Analyzer (NaturalLanguage + PDFKit)

    /// Computes word/character/sentence/paragraph counts, estimated reading time, dominant language,
    /// named entities (people, places, organizations), and top keywords using Apple's `NaturalLanguage`.
    static func analyzeDocumentTextMetrics(_ files: [IntentFile]) async throws -> String {
        guard !files.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile(String(localized: "at least one document"))
        }

        var sections: [String] = []
        let stopWords: Set<String> = [
            "the", "and", "for", "that", "this", "with", "from", "have", "were", "been",
            "are", "was", "not", "but", "you", "your", "they", "their", "about", "into",
            "more", "also", "can", "will", "just", "than", "then", "when", "what", "which",
            "there", "here", "some", "other", "such", "only", "very", "most", "over", "each"
        ]

        for file in files.prefix(6) {
            try Task.checkCancellation()
            let ext = URL(filePath: file.filename).pathExtension.lowercased()
            let rawText: String
            if ext == "pdf" {
                rawText = try await extractPDFText(file, startPage: nil, endPage: nil)
            } else {
                let src = try materialize(file, fallbackExtension: "txt")
                defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }
                rawText = try SecurityScopedResourceAccess.withAccess(to: src.url) {
                    let data = try Data(contentsOf: src.url)
                    return decodeTextData(data)
                }
            }

            let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                sections.append("### \(file.filename)\n- No readable text detected.")
                continue
            }

            let charCount = trimmed.count
            let paragraphs = trimmed
                .components(separatedBy: "\n\n")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .count

            let wordTokenizer = NLTokenizer(unit: .word)
            wordTokenizer.string = trimmed
            var wordCount = 0
            wordTokenizer.enumerateTokens(in: trimmed.startIndex..<trimmed.endIndex) { _, _ in
                wordCount += 1
                return true
            }

            let sentenceTokenizer = NLTokenizer(unit: .sentence)
            sentenceTokenizer.string = trimmed
            var sentenceCount = 0
            sentenceTokenizer.enumerateTokens(in: trimmed.startIndex..<trimmed.endIndex) { _, _ in
                sentenceCount += 1
                return true
            }

            let recognizer = NLLanguageRecognizer()
            recognizer.processString(String(trimmed.prefix(4000)))
            let dominantLang = recognizer.dominantLanguage
            let langDisplay = dominantLang.flatMap {
                Locale.current.localizedString(forLanguageCode: $0.rawValue) ?? $0.rawValue.uppercased()
            } ?? "Unknown"

            let readingMinutes = max(1, Int((Double(max(wordCount, 1)) / 210.0).rounded()))

            // Named entities + top keywords (sample up to 24,000 chars for instant responsiveness)
            let analysisSlice = String(trimmed.prefix(24_000))
            let tagger = NLTagger(tagSchemes: [.nameType, .lexicalClass])
            tagger.string = analysisSlice

            var people = Set<String>()
            var places = Set<String>()
            var orgs = Set<String>()
            var keywordFreq: [String: Int] = [:]

            tagger.enumerateTags(
                in: analysisSlice.startIndex..<analysisSlice.endIndex,
                unit: .word,
                scheme: .nameType,
                options: [.omitPunctuation, .omitWhitespace, .joinNames]
            ) { tag, range in
                let token = String(analysisSlice[range]).trimmingCharacters(in: .whitespacesAndNewlines)
                guard token.count >= 2 else { return true }
                switch tag {
                case .personalName: people.insert(token)
                case .placeName: places.insert(token)
                case .organizationName: orgs.insert(token)
                default: break
                }
                return true
            }

            tagger.enumerateTags(
                in: analysisSlice.startIndex..<analysisSlice.endIndex,
                unit: .word,
                scheme: .lexicalClass,
                options: [.omitPunctuation, .omitWhitespace]
            ) { tag, range in
                if tag == .noun || tag == .verb || tag == .otherWord {
                    let word = String(analysisSlice[range]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if word.count >= 2 && !stopWords.contains(word) && !word.allSatisfy(\.isNumber) {
                        keywordFreq[word, default: 0] += 1
                    }
                }
                return true
            }

            let topKeywords = keywordFreq
                .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
                .prefix(8)
                .map { "\($0.key) (\($0.value))" }

            var lines: [String] = [
                "### \(file.filename)",
                "- **Language**: \(langDisplay)",
                "- **Length**: \(wordCount.formatted()) words · \(charCount.formatted()) characters · \(sentenceCount.formatted()) sentences · \(max(1, paragraphs)) paragraphs",
                "- **Estimated Reading Time**: ~\(readingMinutes) min"
            ]
            if !topKeywords.isEmpty {
                lines.append("- **Top Keywords**: \(topKeywords.joined(separator: ", "))")
            }
            if !people.isEmpty {
                lines.append("- **People**: \(people.sorted().prefix(6).joined(separator: ", "))")
            }
            if !orgs.isEmpty {
                lines.append("- **Organizations**: \(orgs.sorted().prefix(6).joined(separator: ", "))")
            }
            if !places.isEmpty {
                lines.append("- **Places**: \(places.sorted().prefix(6).joined(separator: ", "))")
            }
            sections.append(lines.joined(separator: "\n"))
        }

        return sections.joined(separator: "\n\n")
    }

    // MARK: Retro Film Camera EXIF Date Stamp (ImageIO + CoreGraphics + CoreText)

    /// Stamps each photo with its EXIF capture date (or file creation date fallback) in classic
    /// warm-amber 35mm film camera LED typography in the bottom-right corner.
    static func stampPhotoDateOverlay(
        _ files: [IntentFile],
        customDateText: String? = nil
    ) async throws -> [StudioOutputFile] {
        guard !files.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile(String(localized: "at least one image"))
        }
        let outputDir = try studioOutputDirectory()
        var outputs: [StudioOutputFile] = []

        let exifParser: DateFormatter = {
            let df = DateFormatter()
            df.dateFormat = "yyyy:MM:dd HH:mm:ss"
            df.locale = Locale(identifier: "en_US_POSIX")
            return df
        }()
        let stampFormatter: DateFormatter = {
            let df = DateFormatter()
            df.dateFormat = "''yy  MM  dd"
            df.locale = Locale(identifier: "en_US_POSIX")
            return df
        }()

        for file in files {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "jpg")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let rendered: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let source = CGImageSourceCreateWithURL(src.url as CFURL, nil) else { return nil }
                let opts: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 4096
                ]
                guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary)
                    ?? CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }

                var dateString = customDateText?.trimmingCharacters(in: .whitespacesAndNewlines)
                if dateString == nil || dateString?.isEmpty == true {
                    if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                       let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any],
                       let rawDate = exif[kCGImagePropertyExifDateTimeOriginal] as? String,
                       let parsed = exifParser.date(from: rawDate) {
                        dateString = stampFormatter.string(from: parsed)
                    } else {
                        let fallbackDate = (try? src.url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey]))
                            .flatMap { $0.creationDate ?? $0.contentModificationDate } ?? Date()
                        dateString = stampFormatter.string(from: fallbackDate)
                    }
                }

                let w = cgImage.width
                let h = cgImage.height
                guard let ctx = CGContext(
                    data: nil,
                    width: w,
                    height: h,
                    bitsPerComponent: 8,
                    bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ) else { return nil }

                ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))

                let stamp = dateString ?? stampFormatter.string(from: Date())
                let fontSize = max(18.0, min(CGFloat(min(w, h)) * 0.042, 88.0))
                let font = CTFontCreateWithName("Menlo-Bold" as CFString, fontSize, nil)
                let glowColor = CGColor(red: 1.0, green: 0.36, blue: 0.06, alpha: 0.78)
                let coreColor = CGColor(red: 1.0, green: 0.56, blue: 0.16, alpha: 0.96)

                let attrs: [NSAttributedString.Key: Any] = [
                    NSAttributedString.Key(kCTFontAttributeName as String): font,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): coreColor
                ]
                let attrString = NSAttributedString(string: stamp, attributes: attrs)
                let line = CTLineCreateWithAttributedString(attrString)
                let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)

                let marginX = max(24.0, CGFloat(w) * 0.045)
                let marginY = max(22.0, CGFloat(h) * 0.045)
                let x = max(marginX, CGFloat(w) - bounds.width - marginX)
                let y = marginY

                ctx.saveGState()
                ctx.setShadow(offset: .zero, blur: fontSize * 0.28, color: glowColor)
                ctx.textPosition = CGPoint(x: x, y: y)
                CTLineDraw(line, ctx)
                ctx.restoreGState()

                return ctx.makeImage()
            }

            guard let finalImage = rendered else { continue }
            let stem = safeStem(from: file.filename, fallback: "Photo")
            let displayName = "\(stem)_dated.jpg"
            let destURL = outputDir.appending(
                path: "\(stem)_dated_\(UUID().uuidString.prefix(5)).jpg",
                directoryHint: .notDirectory
            )
            if writeCGImage(finalImage, to: destURL, utType: .jpeg) {
                outputs.append(makeOutputFile(url: destURL, filename: displayName))
            }
        }

        if outputs.isEmpty { throw StudioAdvancedEngineError.imageProcessingFailed }
        return outputs
    }

    // MARK: On-Device Sentiment & Tone Analyzer (NaturalLanguage + PDFKit)

    /// Scores overall and paragraph-level sentiment using Apple's on-device `NLTagger(.sentimentScore)`
    /// across text, Markdown, CSV, subtitle, or PDF documents.
    static func analyzeDocumentSentiment(_ files: [IntentFile]) async throws -> String {
        guard !files.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile(String(localized: "at least one document"))
        }

        var sections: [String] = []
        for file in files.prefix(6) {
            try Task.checkCancellation()
            let ext = URL(filePath: file.filename).pathExtension.lowercased()
            let rawText: String
            if ext == "pdf" {
                rawText = try await extractPDFText(file, startPage: nil, endPage: nil)
            } else {
                let src = try materialize(file, fallbackExtension: "txt")
                defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }
                rawText = try SecurityScopedResourceAccess.withAccess(to: src.url) {
                    let data = try Data(contentsOf: src.url)
                    return decodeTextData(data)
                }
            }

            let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                sections.append("### \(file.filename)\n- No readable text found for sentiment analysis.")
                continue
            }

            let slice = String(trimmed.prefix(20_000))
            let paragraphs = slice
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { $0.count >= 12 }

            let tagger = NLTagger(tagSchemes: [.sentimentScore])
            var scores: [(text: String, score: Double)] = []
            for p in paragraphs.prefix(40) {
                tagger.string = p
                if let tag = tagger.tag(at: p.startIndex, unit: .paragraph, scheme: .sentimentScore).0,
                   let val = Double(tag.rawValue) {
                    scores.append((p, val))
                }
            }

            if scores.isEmpty {
                tagger.string = slice
                if let tag = tagger.tag(at: slice.startIndex, unit: .document, scheme: .sentimentScore).0,
                   let val = Double(tag.rawValue) {
                    scores.append((String(slice.prefix(120)), val))
                }
            }

            let avg = scores.isEmpty ? 0.0 : (scores.map(\.score).reduce(0, +) / Double(scores.count))
            let toneLabel: String = {
                if avg >= 0.35 { return "Positive" }
                if avg >= 0.10 { return "Slightly Positive" }
                if avg <= -0.35 { return "Negative" }
                if avg <= -0.10 { return "Slightly Negative" }
                return "Neutral / Objective"
            }()

            let posCount = scores.filter { $0.score >= 0.15 }.count
            let negCount = scores.filter { $0.score <= -0.15 }.count
            let neuCount = max(0, scores.count - posCount - negCount)

            var lines: [String] = [
                "### \(file.filename)",
                "- **Overall Tone**: \(toneLabel) (score: \(String(format: "%+.2f", avg)))",
                "- **Segment Breakdown**: \(posCount) positive · \(neuCount) neutral · \(negCount) negative"
            ]
            if let strongestPos = scores.max(by: { $0.score < $1.score }), strongestPos.score >= 0.25 {
                let preview = strongestPos.text.count > 90 ? String(strongestPos.text.prefix(90)) + "…" : strongestPos.text
                lines.append("- **Most Positive**: \"\(preview)\" (\(String(format: "%+.2f", strongestPos.score)))")
            }
            if let strongestNeg = scores.min(by: { $0.score < $1.score }), strongestNeg.score <= -0.25 {
                let preview = strongestNeg.text.count > 90 ? String(strongestNeg.text.prefix(90)) + "…" : strongestNeg.text
                lines.append("- **Most Negative**: \"\(preview)\" (\(String(format: "%+.2f", strongestNeg.score)))")
            }
            sections.append(lines.joined(separator: "\n"))
        }

        return sections.joined(separator: "\n\n")
    }

    // MARK: - 140. On-Device Voice Clarity & Broadcast Enhancer (High-Pass + Presence + Soft Limiter -> M4A)

    static func enhanceVoiceClarity(_ file: IntentFile) async throws -> (output: StudioOutputFile, appliedGainDB: Double) {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "voice")
        let tempCAF = outputDir.appending(
            path: "\(stem)_voice_raw_\(UUID().uuidString.prefix(6)).caf",
            directoryHint: .notDirectory
        )
        let destM4A = outputDir.appending(
            path: "\(stem)_voice_clear_\(UUID().uuidString.prefix(6)).m4a",
            directoryHint: .notDirectory
        )
        defer { try? OutputPathUtilities.removeFileIfExists(at: tempCAF) }

        let appliedGainDB: Double = try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            guard let audioTrack = try await asset.loadTracks(withMediaType: .audio).first else {
                throw StudioAdvancedEngineError.noAudioTrackFound
            }

            let pcmSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]

            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: pcmSettings)
            guard reader.canAdd(output) else { throw StudioAdvancedEngineError.exportFailed }
            reader.add(output)
            reader.startReading()

            var sampleRate: Double = 44_100
            var channelCount: Int = 1
            var allSamples: [Float] = []

            while let sampleBuffer = output.copyNextSampleBuffer() {
                try Task.checkCancellation()
                if let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
                   let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(formatDesc)?.pointee {
                    if asbd.mSampleRate > 0 { sampleRate = asbd.mSampleRate }
                    if asbd.mChannelsPerFrame > 0 { channelCount = max(1, Int(asbd.mChannelsPerFrame)) }
                }
                if let block = CMSampleBufferGetDataBuffer(sampleBuffer) {
                    let len = CMBlockBufferGetDataLength(block)
                    if len > 0 {
                        var data = Data(count: len)
                        data.withUnsafeMutableBytes { raw in
                            if let base = raw.baseAddress {
                                _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: len, destination: base)
                            }
                        }
                        data.withUnsafeBytes { ptr in
                            let floats = ptr.bindMemory(to: Float.self)
                            allSamples.append(contentsOf: floats)
                        }
                    }
                }
            }

            guard !allSamples.isEmpty else { throw StudioAdvancedEngineError.exportFailed }

            let frames = allSamples.count / channelCount
            let dt = 1.0 / max(sampleRate, 8_000)
            let rcHP = 1.0 / (2.0 * Double.pi * 85.0)
            let alphaHP = Float(rcHP / (rcHP + dt))
            let rcLP = 1.0 / (2.0 * Double.pi * 2_800.0)
            let alphaLP = Float(dt / (rcLP + dt))

            var prevIn = [Float](repeating: 0, count: channelCount)
            var prevHP = [Float](repeating: 0, count: channelCount)
            var prevLP = [Float](repeating: 0, count: channelCount)
            var processed = [Float](repeating: 0, count: allSamples.count)
            var maxPeak: Float = 0.0001
            var rmsSum: Double = 0

            for f in 0..<frames {
                let baseIdx = f * channelCount
                for ch in 0..<channelCount {
                    let x = allSamples[baseIdx + ch]
                    let hp = alphaHP * (prevHP[ch] + x - prevIn[ch])
                    prevIn[ch] = x
                    prevHP[ch] = hp

                    let lp = prevLP[ch] + alphaLP * (hp - prevLP[ch])
                    prevLP[ch] = lp
                    let highBand = hp - lp
                    let enhanced = hp + highBand * 0.32
                    processed[baseIdx + ch] = enhanced
                    let a = abs(enhanced)
                    if a > maxPeak { maxPeak = a }
                    rmsSum += Double(enhanced * enhanced)
                }
            }

            let rms = Float(sqrt(rmsSum / Double(max(processed.count, 1))))
            let targetRMS: Float = 0.14
            let desiredGain = rms > 0.0005 ? min(max(targetRMS / rms, 0.7), 6.0) : 1.0
            let safePeakGain = min(desiredGain, 0.89 / max(maxPeak, 0.0001))
            let effectiveGain = max(safePeakGain, 0.5)

            for i in 0..<processed.count {
                let v = processed[i] * effectiveGain
                processed[i] = abs(v) > 0.82 ? (0.89 * tanhf(v / 0.89)) : v
            }

            guard let audioFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: sampleRate,
                channels: AVAudioChannelCount(channelCount),
                interleaved: false
            ) else {
                throw StudioAdvancedEngineError.exportFailed
            }

            let outFile = try AVAudioFile(
                forWriting: tempCAF,
                settings: audioFormat.settings,
                commonFormat: .pcmFormatFloat32,
                interleaved: false
            )
            let chunkFrames = 8_192
            var offsetFrame = 0
            while offsetFrame < frames {
                try Task.checkCancellation()
                let count = min(chunkFrames, frames - offsetFrame)
                guard let buffer = AVAudioPCMBuffer(pcmFormat: audioFormat, frameCapacity: AVAudioFrameCount(count)),
                      let channelData = buffer.floatChannelData else {
                    throw StudioAdvancedEngineError.exportFailed
                }
                buffer.frameLength = AVAudioFrameCount(count)
                for ch in 0..<channelCount {
                    let dst = channelData[ch]
                    for i in 0..<count {
                        dst[i] = processed[(offsetFrame + i) * channelCount + ch]
                    }
                }
                try outFile.write(from: buffer)
                offsetFrame += count
            }

            return 20.0 * log10(Double(max(effectiveGain, 0.0001)))
        }

        let cafAsset = AVURLAsset(url: tempCAF)
        guard let exporter = AVAssetExportSession(asset: cafAsset, presetName: AVAssetExportPresetAppleM4A) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        try await exporter.export(to: destM4A, as: .m4a)
        return (makeOutputFile(url: destM4A, filename: "\(stem)_voice_clear.m4a"), appliedGainDB)
    }

    // MARK: - 141. Smart Auto-Trim Uniform / Transparent Image Margins (CoreGraphics RGBA Bounds)

    static func trimWhitespaceMargins(_ files: [IntentFile]) async throws -> (outputs: [StudioOutputFile], trimmedCount: Int) {
        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext(options: [.useSoftwareRenderer: false])
        var outputs: [StudioOutputFile] = []
        var trimmedCount = 0

        for file in files {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let loadedCG: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                loadOrientedCGImage(from: src.url, context: ciContext)
            }
            guard let cgImage = loadedCG else { continue }
            let width = cgImage.width
            let height = cgImage.height
            guard width >= 16, height >= 16 else { continue }

            let bytesPerRow = width * 4
            var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
            guard let ctx = CGContext(
                data: &pixels,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { continue }
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

            let bgR = Int(pixels[0])
            let bgG = Int(pixels[1])
            let bgB = Int(pixels[2])
            let bgA = Int(pixels[3])
            let isTransparentBG = bgA < 16
            let tolerance = 24

            @inline(__always)
            func isBackgroundPixel(x: Int, y: Int) -> Bool {
                let idx = y * bytesPerRow + x * 4
                let a = Int(pixels[idx + 3])
                if isTransparentBG {
                    return a < 16
                }
                if a < 16 { return true }
                return abs(Int(pixels[idx]) - bgR) <= tolerance
                    && abs(Int(pixels[idx + 1]) - bgG) <= tolerance
                    && abs(Int(pixels[idx + 2]) - bgB) <= tolerance
            }

            var minX = width
            var maxX = -1
            var minY = height
            var maxY = -1

            for y in 0..<height {
                for x in 0..<width {
                    if !isBackgroundPixel(x: x, y: y) {
                        if x < minX { minX = x }
                        if x > maxX { maxX = x }
                        if y < minY { minY = y }
                        if y > maxY { maxY = y }
                    }
                }
            }

            let targetCG: CGImage
            if maxX > minX, maxY > minY {
                let pad = max(4, min(width, height) / 120)
                let cropMinX = max(0, minX - pad)
                let cropMinY = max(0, minY - pad)
                let cropMaxX = min(width - 1, maxX + pad)
                let cropMaxY = min(height - 1, maxY + pad)
                let cropRect = CGRect(
                    x: cropMinX,
                    y: cropMinY,
                    width: max(8, cropMaxX - cropMinX + 1),
                    height: max(8, cropMaxY - cropMinY + 1)
                )
                if cropRect.width < CGFloat(width) * 0.985 || cropRect.height < CGFloat(height) * 0.985,
                   let cropped = cgImage.cropping(to: cropRect) {
                    targetCG = cropped
                    trimmedCount += 1
                } else {
                    targetCG = cgImage
                }
            } else {
                targetCG = cgImage
            }

            let stem = safeStem(from: file.filename, fallback: "image")
            let dest = outputDir.appending(
                path: "\(stem)_trimmed_\(UUID().uuidString.prefix(5)).png",
                directoryHint: .notDirectory
            )
            if writeCGImage(targetCG, to: dest, utType: .png) {
                outputs.append(makeOutputFile(url: dest, filename: "\(stem)_trimmed.png"))
            }
        }

        guard !outputs.isEmpty else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        return (outputs, trimmedCount)
    }

    // MARK: - 142. On-Device Vision Photo Quality, Aesthetics & Composition Inspector

    static func analyzePhotoQualityWithVision(_ files: [IntentFile]) async throws -> String {
        let ciContext = CIContext(options: [.useSoftwareRenderer: false])
        var sections: [String] = []

        for file in files.prefix(8) {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "jpg")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let loaded: (cgImage: CGImage, hasGPS: Bool, cameraModel: String?)? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let cg = loadOrientedCGImage(from: src.url, context: ciContext) else { return nil }
                var hasGPS = false
                var camera: String? = nil
                if let imgSrc = CGImageSourceCreateWithURL(src.url as CFURL, nil),
                   let props = CGImageSourceCopyPropertiesAtIndex(imgSrc, 0, nil) as? [CFString: Any] {
                    hasGPS = props[kCGImagePropertyGPSDictionary] != nil
                    if let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
                        camera = tiff[kCGImagePropertyTIFFModel] as? String
                    }
                }
                return (cg, hasGPS, camera)
            }
            guard let info = loaded else { continue }
            let cgImage = info.cgImage

            async let aestheticsObs = try? CalculateImageAestheticsScoresRequest().perform(on: cgImage)
            async let faceObs = try? DetectFaceCaptureQualityRequest().perform(on: cgImage)
            async let horizonObs = try? DetectHorizonRequest().perform(on: cgImage)

            let (aesthetics, faces, horizon) = await (aestheticsObs, faceObs, horizonObs)

            let rawAesthetic = aesthetics?.overallScore ?? 0.0
            let score100 = max(1, min(100, Int(((Double(rawAesthetic) + 1.0) * 50.0).rounded())))
            let isUtility = aesthetics?.isUtility ?? false
            let faceCount = faces?.count ?? 0
            let avgFaceQuality: Double? = {
                let vals = (faces ?? []).compactMap { $0.captureQuality?.score }.map(Double.init)
                guard !vals.isEmpty else { return nil }
                return vals.reduce(0, +) / Double(vals.count)
            }()
            let tiltDegrees = horizon.map { abs($0.angle.converted(to: .degrees).value) } ?? 0

            let megapixels = Double(cgImage.width * cgImage.height) / 1_000_000.0
            let grade: String = {
                if score100 >= 78 { return "Standout" }
                if score100 >= 60 { return "Strong" }
                if score100 >= 42 { return "Balanced" }
                return "Needs Polish"
            }()

            var recommendations: [String] = []
            if tiltDegrees >= 1.2 && tiltDegrees <= 18.0 {
                recommendations.append("Auto-level \(String(format: "%.1f°", tiltDegrees)) horizon tilt")
            }
            if max(cgImage.width, cgImage.height) <= 1080 {
                recommendations.append("Upscale 2× & denoise for sharper detail")
            }
            if score100 < 62 {
                recommendations.append("Run Pro Auto-Enhance for color & exposure")
            }
            if info.hasGPS {
                recommendations.append("Scrub GPS location before sharing")
            }

            var lines: [String] = [
                "### \(file.filename)",
                "- **Vision Quality Score**: \(score100) / 100 (\(grade)\(isUtility ? " · Utility/Document shot" : ""))",
                "- **Resolution**: \(cgImage.width) × \(cgImage.height) (\(String(format: "%.1f MP", megapixels)))\(info.cameraModel.map { " · \($0)" } ?? "")"
            ]
            if faceCount > 0 {
                let fqText = avgFaceQuality.map { String(format: " (capture quality %.0f%%)", $0 * 100.0) } ?? ""
                lines.append("- **Faces Detected**: \(faceCount)\(fqText)")
            }
            if tiltDegrees >= 0.8 {
                lines.append("- **Horizon Tilt**: \(String(format: "%.1f°", tiltDegrees))")
            }
            if info.hasGPS {
                lines.append("- **Privacy Note**: Contains embedded GPS coordinates")
            }
            if !recommendations.isEmpty {
                lines.append("- **Recommended Next Step**: " + recommendations.joined(separator: " · "))
            }
            sections.append(lines.joined(separator: "\n"))
        }

        guard !sections.isEmpty else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        return sections.joined(separator: "\n\n")
    }

    // MARK: - 143. Vision Multi-Subject Instance Separator (Individual Transparent Cutout PNGs)

    static func separateForegroundSubjects(_ files: [IntentFile]) async throws -> (outputs: [StudioOutputFile], subjectCount: Int) {
        let ciContext = CIContext(options: [.useSoftwareRenderer: false])
        let outputDir = try studioOutputDirectory()
        var outputs: [StudioOutputFile] = []
        var totalSubjects = 0

        for file in files.prefix(8) {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let loadedCG: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                loadOrientedCGImage(from: src.url, context: ciContext)
            }
            guard let cgImage = loadedCG else { continue }

            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            let request = VNGenerateForegroundInstanceMaskRequest()
            try handler.perform([request])
            guard let observation = request.results?.first else { continue }

            let instances = observation.allInstances
            guard !instances.isEmpty else { continue }

            let stem = safeStem(from: file.filename, fallback: "subject")
            var subjectIdx = 0
            for instanceID in instances {
                try Task.checkCancellation()
                guard let pixelBuffer = try? observation.generateMaskedImage(
                    ofInstances: IndexSet(integer: instanceID),
                    from: handler,
                    croppedToInstancesExtent: true
                ) else {
                    continue
                }
                let maskedCI = CIImage(cvPixelBuffer: pixelBuffer)
                guard let maskedCG = ciContext.createCGImage(maskedCI, from: maskedCI.extent) else {
                    continue
                }
                subjectIdx += 1
                totalSubjects += 1
                let suffix = instances.count > 1 ? "_subject_\(subjectIdx)" : "_subject"
                let dest = outputDir.appending(
                    path: "\(stem)\(suffix)_\(UUID().uuidString.prefix(5)).png",
                    directoryHint: .notDirectory
                )
                if writeCGImage(maskedCG, to: dest, utType: .png) {
                    outputs.append(makeOutputFile(url: dest, filename: "\(stem)\(suffix).png"))
                }
                if subjectIdx >= 12 { break }
            }
        }

        guard !outputs.isEmpty else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        return (outputs, totalSubjects)
    }

    // MARK: - 144. Accelerate (vDSP) Audio Loudness, Peak & 3-Band Frequency Spectrum Diagnostics

    static func analyzeAudioLoudnessAndSpectrum(_ files: [IntentFile]) async throws -> String {
        var sections: [String] = []

        for file in files.prefix(6) {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "m4a")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let analysis: (duration: Double, sampleRate: Double, channels: Int, rmsDB: Double, peakDB: Double, clippedSamples: Int, lowPct: Int, midPct: Int, highPct: Int)? = try await {
                let didAccess = src.url.startAccessingSecurityScopedResource()
                defer { if didAccess { src.url.stopAccessingSecurityScopedResource() } }
                let asset = AVURLAsset(url: src.url)
                guard let audioTrack = try await asset.loadTracks(withMediaType: .audio).first else {
                    return nil
                }
                let durationTime = try await asset.load(.duration)
                let durationSec = max(0, durationTime.seconds.isFinite ? durationTime.seconds : 0)

                let reader = try AVAssetReader(asset: asset)
                let outputSettings: [String: Any] = [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVLinearPCMBitDepthKey: 32,
                    AVLinearPCMIsFloatKey: true,
                    AVLinearPCMIsBigEndianKey: false,
                    AVLinearPCMIsNonInterleaved: false,
                    AVSampleRateKey: 44_100,
                    AVNumberOfChannelsKey: 1
                ]
                let trackOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: outputSettings)
                trackOutput.alwaysCopiesSampleData = false
                guard reader.canAdd(trackOutput) else { return nil }
                reader.add(trackOutput)
                guard reader.startReading() else { return nil }

                let targetSampleRate: Double = 44_100
                let maxSamplesToRead = 44_100 * 180
                var sumSquares: Double = 0
                var totalSamples: Int = 0
                var maxPeak: Float = 0
                var clippedSamples: Int = 0
                var fftSampleWindow: [Float] = []
                fftSampleWindow.reserveCapacity(16_384)

                while reader.status == .reading && totalSamples < maxSamplesToRead {
                    guard let sampleBuffer = trackOutput.copyNextSampleBuffer() else { break }
                    guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { continue }
                    var length = 0
                    var dataPointer: UnsafeMutablePointer<Int8>?
                    guard CMBlockBufferGetDataPointer(blockBuffer, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &dataPointer) == noErr,
                          let ptr = dataPointer, length >= MemoryLayout<Float>.size else {
                        continue
                    }
                    let floatCount = length / MemoryLayout<Float>.size
                    ptr.withMemoryRebound(to: Float.self, capacity: floatCount) { floatPtr in
                        var chunkRMS: Float = 0
                        var chunkPeak: Float = 0
                        vDSP_rmsqv(floatPtr, 1, &chunkRMS, vDSP_Length(floatCount))
                        vDSP_maxmgv(floatPtr, 1, &chunkPeak, vDSP_Length(floatCount))
                        sumSquares += Double(chunkRMS) * Double(chunkRMS) * Double(floatCount)
                        totalSamples += floatCount
                        if chunkPeak > maxPeak { maxPeak = chunkPeak }
                        if chunkPeak >= 0.999 {
                            for idx in 0..<floatCount where abs(floatPtr[idx]) >= 0.999 {
                                clippedSamples += 1
                            }
                        }
                        if fftSampleWindow.count < 16_384 && chunkRMS > 0.005 {
                            let take = min(floatCount, 16_384 - fftSampleWindow.count)
                            fftSampleWindow.append(contentsOf: UnsafeBufferPointer(start: floatPtr, count: take))
                        }
                    }
                }
                reader.cancelReading()
                guard totalSamples > 0 else { return nil }

                let overallRMS = sqrt(sumSquares / Double(totalSamples))
                let rmsDB = overallRMS > 1e-6 ? 20.0 * log10(overallRMS) : -96.0
                let peakDB = maxPeak > 1e-6 ? 20.0 * log10(Double(maxPeak)) : -96.0

                var lowEnergy: Double = 0
                var midEnergy: Double = 0
                var highEnergy: Double = 0
                let fftSize = 4096
                let log2n = vDSP_Length(12)
                if fftSampleWindow.count >= fftSize, let fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) {
                    defer { vDSP_destroy_fftsetup(fftSetup) }
                    var window = [Float](repeating: 0, count: fftSize)
                    vDSP_hann_window(&window, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))

                    let frameCount = min(4, fftSampleWindow.count / fftSize)
                    let halfN = fftSize / 2
                    let binHz = targetSampleRate / Double(fftSize)
                    var real = [Float](repeating: 0, count: halfN)
                    var imag = [Float](repeating: 0, count: halfN)
                    var magnitudes = [Float](repeating: 0, count: halfN)
                    var windowed = [Float](repeating: 0, count: fftSize)

                    for frame in 0..<frameCount {
                        let offset = frame * fftSize
                        fftSampleWindow.withUnsafeBufferPointer { srcBuf in
                            vDSP_vmul(srcBuf.baseAddress! + offset, 1, window, 1, &windowed, 1, vDSP_Length(fftSize))
                        }
                        real.withUnsafeMutableBufferPointer { rBuf in
                            imag.withUnsafeMutableBufferPointer { iBuf in
                                var split = DSPSplitComplex(realp: rBuf.baseAddress!, imagp: iBuf.baseAddress!)
                                windowed.withUnsafeBytes { rawBytes in
                                    let complexPtr = rawBytes.bindMemory(to: DSPComplex.self)
                                    vDSP_ctoz(complexPtr.baseAddress!, 2, &split, 1, vDSP_Length(halfN))
                                }
                                vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                                vDSP_zvmags(&split, 1, &magnitudes, 1, vDSP_Length(halfN))
                            }
                        }
                        for bin in 1..<halfN {
                            let freq = Double(bin) * binHz
                            let energy = Double(magnitudes[bin])
                            if freq < 250 {
                                lowEnergy += energy
                            } else if freq < 4_000 {
                                midEnergy += energy
                            } else if freq <= 20_000 {
                                highEnergy += energy
                            }
                        }
                    }
                }
                let totalSpec = max(lowEnergy + midEnergy + highEnergy, 1e-9)
                let lowPct = Int(((lowEnergy / totalSpec) * 100.0).rounded())
                let midPct = Int(((midEnergy / totalSpec) * 100.0).rounded())
                let highPct = max(0, 100 - lowPct - midPct)

                let channelCount = (try? await audioTrack.load(.formatDescriptions).first.flatMap { desc -> Int? in
                    guard let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee else { return nil }
                    return Int(asbd.mChannelsPerFrame)
                }) ?? 1
                let nativeSR = (try? await audioTrack.load(.formatDescriptions).first.flatMap { desc -> Double? in
                    guard let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee else { return nil }
                    return asbd.mSampleRate
                }) ?? targetSampleRate

                return (durationSec, nativeSR, channelCount, rmsDB, peakDB, clippedSamples, lowPct, midPct, highPct)
            }()

            guard let stats = analysis else { continue }
            let estimatedLUFS = stats.rmsDB - 0.6
            let crestFactor = max(0, stats.peakDB - stats.rmsDB)
            let youtubeDelta = -14.0 - estimatedLUFS
            let podcastDelta = -16.0 - estimatedLUFS

            let loudnessVerdict: String
            if estimatedLUFS < -22.0 {
                loudnessVerdict = String(localized: "Quiet — normalizing loudness is recommended")
            } else if estimatedLUFS > -10.5 {
                loudnessVerdict = String(localized: "Very loud / heavily compressed")
            } else {
                loudnessVerdict = String(localized: "Well-balanced for streaming & podcasts")
            }

            var recommendations: [String] = []
            if estimatedLUFS < -20.0 { recommendations.append(String(localized: "Normalize audio loudness")) }
            if stats.lowPct >= 48 { recommendations.append(String(localized: "Enhance voice clarity to reduce low-end rumble")) }
            if stats.clippedSamples > 12 { recommendations.append(String(localized: "Lower peak volume slightly to prevent clipping")) }

            let srLabel = String(format: "%.1f kHz", stats.sampleRate / 1000.0)
            let chLabel = stats.channels == 1 ? "Mono" : (stats.channels == 2 ? "Stereo" : "\(stats.channels)ch")
            var lines: [String] = [
                "### \(file.filename)",
                "- **Estimated Loudness**: \(String(format: "%.1f LUFS", estimatedLUFS)) (\(loudnessVerdict))",
                "- **True Peak & Dynamic Range**: \(String(format: "%.1f dBFS", stats.peakDB)) peak · \(String(format: "%.1f dB", crestFactor)) crest factor",
                "- **Format**: \(srLabel) · \(chLabel) · \(String(format: "%.1fs", stats.duration))",
                "- **3-Band Spectrum Balance (vDSP FFT)**: Bass (20–250 Hz) **\(stats.lowPct)%** · Mid/Vocal (250–4k Hz) **\(stats.midPct)%** · Treble (4k–20k Hz) **\(stats.highPct)%**",
                "- **Platform Targets**: YouTube (-14 LUFS: \(String(format: "%+.1f dB", youtubeDelta))) · Podcast / Apple Music (-16 LUFS: \(String(format: "%+.1f dB", podcastDelta)))"
            ]
            if stats.clippedSamples > 0 {
                lines.append("- **Clipping Warning**: \(stats.clippedSamples) sample(s) hit 0.0 dBFS")
            }
            if !recommendations.isEmpty {
                lines.append("- **Recommended Next Step**: " + recommendations.joined(separator: " · "))
            }
            sections.append(lines.joined(separator: "\n"))
        }

        guard !sections.isEmpty else {
            throw StudioAdvancedEngineError.noAudioTrackFound
        }
        return sections.joined(separator: "\n\n")
    }
}

// MARK: - Lightweight Attachment Signal Prober (Powers Diverse Pre-Typing Prompt Suggestions)

nonisolated struct StudioAttachmentSignals: Sendable, Equatable {
    var totalBytes: Int64 = 0
    var hasLargeVideo: Bool = false
    var hasLandscapeVideo: Bool = false
    var hasPortraitVideo: Bool = false
    var videoHasAudioTrack: Bool = true
    var isHighRes4KVideo: Bool = false
    var isHighFrameRateVideo: Bool = false
    var isHDRVideo: Bool = false
    var maxVideoDurationSeconds: Double = 0
    var minVideoDurationSeconds: Double = 0
    var hasImageWithGPSOrEXIF: Bool = false
    var hasActualGPS: Bool = false
    var isTiltedHorizon: Bool = false
    var horizonTiltDegrees: Double = 0
    var hasTransparentPNG: Bool = false
    var hasScreenshotLikeImage: Bool = false
    var hasLowResImage: Bool = false
    var isUltraHighResImage: Bool = false
    var hasFacesInImage: Bool = false
    var hasMultipleSubjectsInImage: Bool = false
    var hasBarcodeInImage: Bool = false
    var hasDocumentInImage: Bool = false
    var hasTableInImage: Bool = false
    var hasListInImage: Bool = false
    var hasTextInImage: Bool = false
    var detectedImageSceneLabel: String? = nil
    var isSquareImage: Bool = false
    var isPanoramaImage: Bool = false
    var hasAnimatedImage: Bool = false
    var animatedFrameCount: Int = 0
    var hasBurstPhotoBatch: Bool = false
    var maxPDFPages: Int = 0
    var hasLockedPDF: Bool = false
    var hasScannedPDF: Bool = false
    var hasSensitivePIIInDocument: Bool = false
    var maxAudioDurationSeconds: Double = 0
    var isQuietAudio: Bool = false
    var hasLongLeadingSilence: Bool = false
    var isMonoVoiceAudio: Bool = false
    var isLosslessAudio: Bool = false
    var detectedDocumentLanguage: String? = nil
    var semanticTopicTags: [String] = []
    var csvRowCount: Int = 0
    var csvColumnCount: Int = 0
    var subtitleCueCount: Int = 0
    var zipEntryCount: Int = 0
    var detectedFilenameIntent: String? = nil
    var hasMixedImageOrientations: Bool = false
    var hasMixedImageFormats: Bool = false
    var hasVersionedDocumentPair: Bool = false
    var isLowLightOrFlatPhoto: Bool = false
    var isLongPodcastOrLectureAudio: Bool = false
    var hasTabularDataset: Bool = false
    var isLongFormDocument: Bool = false
    var hasReceiptOrExpenseBatch: Bool = false
    var hasTravelGeoPhotoBatch: Bool = false
    var hasDesignOrBrandImage: Bool = false
    var hasMultiSpeakerOrInterviewAudio: Bool = false
    var hasForeignLanguageDocument: Bool = false
    var videoHasTalkingFace: Bool = false
    var videoHasOnScreenText: Bool = false
    var detectedVideoSceneLabel: String? = nil
    var videoHasGPSLocation: Bool = false
    var isLikelyMusicOrInstrumental: Bool = false
    var hasDatesOrScheduleInDocument: Bool = false
    var hasContactDetailsInDocument: Bool = false
    var isSourceCodeDocument: Bool = false
    var has3DModelFile: Bool = false
    var hasGeoRouteFile: Bool = false
    var hasSVGFile: Bool = false
    var hasColorLUTFile: Bool = false
    var hasEPUBFile: Bool = false
    var hasHighContrastFlatGraphic: Bool = false
    var isGrayscaleOrMonochromePhoto: Bool = false
    var hasCameraEXIFTelemetry: Bool = false
    var estimatedAudioBPM: Int = 0
    var isStaticScreenOrSlideVideo: Bool = false
    var hasMeetingTranscriptSignals: Bool = false
    var hasMIDIFile: Bool = false
    var detectedMIDINoteCount: Int = 0
    var detectedMIDIBPM: Int = 0
    var hasFontFile: Bool = false
    var detectedFontFamilyName: String? = nil
    var detectedFontGlyphCount: Int = 0
    var estimatedMusicalKey: String? = nil
    var isMelodicMusic: Bool = false
    var hasCenterPannedVocals: Bool = false
    var audioSpectralWarmth: Double = 0.5
    var detectedCameraLensSummary: String? = nil
    var isMultiDocumentResearchCorpus: Bool = false
    var hasBeforeAfterPhotoPair: Bool = false
    var hasLightDarkWallpaperPair: Bool = false
    var hasDynamicHEICWallpaper: Bool = false
    var hasFullBodyPoseInImage: Bool = false
    var detectedBodyPoseJointCount: Int = 0
    var hasFullBodyPoseInVideo: Bool = false
    var isBlurryOrSoftPhoto: Bool = false
    var isHighAestheticPhoto: Bool = false
    var detectedBarcodePayloadHint: String? = nil
    var isHapticFriendlyAudio: Bool = false
    var audioTransientImpactScore: Double = 0
    var hasAHAPFile: Bool = false
    var detectedAHAPEventCount: Int = 0
    var hasSQLiteFile: Bool = false
    var detectedSQLiteTableCount: Int = 0
    var detectedSQLitePrimaryTable: String? = nil
    var detectedSQLiteTotalRows: Int = 0
    var hasLRCFile: Bool = false
    var detectedLRCLineCount: Int = 0
    var hasColorPaletteFile: Bool = false
    var detectedPaletteSwatchCount: Int = 0
    var hasCameraRAWFile: Bool = false
    var detectedRAWCameraModel: String? = nil
    var detectedRAWBitDepth: Int = 0
    var hasHDRGainMapPhoto: Bool = false
    var hasWalletPassFile: Bool = false
    var detectedWalletPassStyle: String? = nil
    var detectedWalletPassOrg: String? = nil
    var isWalletPassSigned: Bool = false
    var hasTicketOrBoardingPassSignal: Bool = false
    var hasMusicXMLFile: Bool = false
    var detectedMusicXMLMeasures: Int = 0
    var detectedMusicXMLTitle: String? = nil
    var hasAnkiDeckFile: Bool = false
    var detectedAnkiCardCount: Int = 0
    var detectedAnkiDeckName: String? = nil
    var hasDiffPatchFile: Bool = false
    var detectedDiffAdditions: Int = 0
    var detectedDiffDeletions: Int = 0
    var hasPlistFile: Bool = false
    var detectedPlistIsBinary: Bool = false
    var hasStringCatalogFile: Bool = false
    var detectedCatalogLanguageCount: Int = 0
    var detectedCatalogMissingCount: Int = 0
    var detectedCatalogKeyCount: Int = 0
    var isLongExposureCandidateVideo: Bool = false
    var hasMotionBurstImages: Bool = false
    var hasExcelXLSXFile: Bool = false
    var detectedXLSXSheetCount: Int = 0
    var detectedXLSXRowCount: Int = 0
    var detectedXLSXTitle: String? = nil
    var hasWordDOCXFile: Bool = false
    var detectedDOCXWordCount: Int = 0
    var detectedDOCXTitle: String? = nil
    var hasEncryptedVaultFile: Bool = false
    var detectedVaultOriginalName: String? = nil
    var detectedVaultFileCount: Int = 0
    var hasInvisibleImageSeal: Bool = false
    var detectedImageSealAuthor: String? = nil
    var hasCertificateFile: Bool = false
    var detectedCertCommonName: String? = nil
    var detectedCertDaysRemaining: Int? = nil
    var detectedCertStatus: String? = nil
    var hasJupyterNotebookFile: Bool = false
    var detectedNotebookTitle: String? = nil
    var detectedNotebookKernel: String? = nil
    var detectedNotebookCellCount: Int = 0
    var detectedNotebookPlotCount: Int = 0
    var hasEmailEMLFile: Bool = false
    var detectedEmailSubject: String? = nil
    var detectedEmailAttachmentCount: Int = 0
    var hasComicCBZFile: Bool = false
    var detectedComicTitle: String? = nil
    var detectedComicPageCount: Int = 0
    var detectedComicIsManga: Bool = false
    var hasMermaidFile: Bool = false
    var detectedMermaidNodeCount: Int = 0
    var hasStructuredConfigFile: Bool = false
    var detectedConfigExtension: String? = nil
    var hasPresentationPPTXFile: Bool = false
    var detectedPPTXTitle: String? = nil
    var detectedPPTXSlideCount: Int = 0
    var hasChordProFile: Bool = false
    var detectedChordProTitle: String? = nil
    var detectedChordProKey: String? = nil
    var hasOPMLFile: Bool = false
    var detectedOPMLTitle: String? = nil
    var detectedOPMLNodeCount: Int = 0
    var hasBibliographyFile: Bool = false
    var detectedBibEntryCount: Int = 0
    var detectedBibFormat: String? = nil
    var hasHARTraceFile: Bool = false
    var detectedHARRequestCount: Int = 0
    var detectedHARErrorCount: Int = 0
    var detectedHARSensitiveCount: Int = 0
    var hasICCProfileFile: Bool = false
    var detectedICCProfileName: String? = nil
    var hasLaTeXFile: Bool = false
    var detectedLaTeXTitle: String? = nil
    var detectedLaTeXEquationCount: Int = 0
    var hasRSSFeedFile: Bool = false
    var detectedRSSFeedTitle: String? = nil
    var detectedRSSItemCount: Int = 0
    var detectedRSSIsPodcast: Bool = false
    var detectedAnimalSubject: String? = nil
    var attachedExtensions: [String] = []
    var richContextSummary: String = ""
}

nonisolated enum StudioAttachmentSignalProber {
    static func probe(urls: [URL]) async -> StudioAttachmentSignals {
        guard !urls.isEmpty else { return StudioAttachmentSignals() }
        var signals = StudioAttachmentSignals()
        let sample = Array(urls.prefix(6))

        let intentFiles = sample.map { url in
            let ext = url.pathExtension
            let type = UTType(filenameExtension: ext) ?? .item
            return IntentFile(fileURL: url, filename: url.lastPathComponent, type: type)
        }

        async let richSummary = StudioFileContextProber.buildRichContext(for: intentFiles)
        var visionProbedImageCount = 0
        var visualProbedVideoCount = 0
        var spectralProbedAudioCount = 0
        var probedAnyVideo = false
        var anyVideoHasAudio = false
        let codeExtensions: Set<String> = ["swift", "py", "ts", "tsx", "js", "jsx", "go", "rs", "java", "kt", "c", "cpp", "h", "hpp", "cs", "rb", "sh", "sql", "css", "yaml", "yml", "toml"]
        let model3DExtensions: Set<String> = ["usdz", "usd", "usda", "usdc", "obj", "scn", "dae", "stl"]
        let geoRouteExtensions: Set<String> = ["gpx", "geojson", "kml"]
        var documentSampleForTagging: String? = nil
        var exifCaptureDates: [Date] = []
        var gpsImageCount = 0
        var seenImageExts = Set<String>()
        var seenLandscapeImage = false
        var seenPortraitImage = false
        var imageAspectRatios: [Double] = []
        var imageLuminances: [Double] = []
        var documentBaseStems: [String] = []
        var seenAllExts = Set<String>()
        let exifDateFormatter: DateFormatter = {
            let df = DateFormatter()
            df.dateFormat = "yyyy:MM:dd HH:mm:ss"
            df.locale = Locale(identifier: "en_US_POSIX")
            return df
        }()

        for url in sample {
            if Task.isCancelled { break }
            let ext = url.pathExtension.lowercased()
            if !ext.isEmpty { seenAllExts.insert(ext) }
            if codeExtensions.contains(ext) { signals.isSourceCodeDocument = true }
            if model3DExtensions.contains(ext) { signals.has3DModelFile = true }
            if geoRouteExtensions.contains(ext) { signals.hasGeoRouteFile = true }
            if ext == "svg" { signals.hasSVGFile = true }
            if ext == "cube" { signals.hasColorLUTFile = true }
            if ext == "epub" { signals.hasEPUBFile = true }
            if ext == "mid" || ext == "midi" {
                signals.hasMIDIFile = true
                if let midiProfile = StudioQuantumAppleEngines.probeMIDIFileProfile(url: url) {
                    signals.detectedMIDINoteCount = max(signals.detectedMIDINoteCount, midiProfile.noteCount)
                    signals.detectedMIDIBPM = midiProfile.bpm
                    if signals.estimatedMusicalKey == nil { signals.estimatedMusicalKey = midiProfile.keySignature }
                }
            }
            if ext == "ttf" || ext == "otf" || ext == "ttc" {
                signals.hasFontFile = true
                if signals.detectedFontFamilyName == nil,
                   let fontProfile = StudioQuantumAppleEngines.probeFontFileProfile(url: url) {
                    signals.detectedFontFamilyName = fontProfile.familyName
                    signals.detectedFontGlyphCount = fontProfile.glyphCount
                }
            }
            if ext == "ahap" {
                signals.hasAHAPFile = true
                if let ahap = StudioParsedAHAPPattern.parse(url: url) {
                    signals.detectedAHAPEventCount = max(signals.detectedAHAPEventCount, ahap.events.count)
                }
            }
            if ext == "sqlite" || ext == "sqlite3" || ext == "db" {
                signals.hasSQLiteFile = true
                if signals.detectedSQLiteTableCount == 0,
                   let dbInfo = StudioParsedSQLiteDatabase.inspect(url: url, maxSampleRows: 0, maxTables: 16) {
                    signals.detectedSQLiteTableCount = dbInfo.tables.count
                    signals.detectedSQLiteTotalRows = dbInfo.totalRowCount
                    signals.detectedSQLitePrimaryTable = dbInfo.tables.max(by: { $0.rowCount < $1.rowCount })?.name ?? dbInfo.tables.first?.name
                }
            }
            if ext == "lrc" {
                signals.hasLRCFile = true
                if let lrc = StudioParsedLRCFile.parse(url: url) {
                    signals.detectedLRCLineCount = max(signals.detectedLRCLineCount, lrc.lines.count)
                }
            }
            if ext == "ase" || ext == "gpl" {
                signals.hasColorPaletteFile = true
                if let pal = StudioParsedColorPalette.parse(url: url) {
                    signals.detectedPaletteSwatchCount = max(signals.detectedPaletteSwatchCount, pal.swatches.count)
                }
            }
            if (ext == "heic" || ext == "heics" || ext == "heif") && !signals.hasDynamicHEICWallpaper {
                if StudioPrismAppleEngines.inspectDynamicHEIC(url: url, maxPixelSize: 64) != nil {
                    signals.hasDynamicHEICWallpaper = true
                }
            }
            if StudioImageOpticalInfo.isCameraRAWExtension(ext) {
                signals.hasCameraRAWFile = true
                let rawInfo = StudioImageOpticalInfo.probeOpticalSignals(url: url)
                if signals.detectedRAWCameraModel == nil, let model = rawInfo.cameraModel {
                    signals.detectedRAWCameraModel = model
                }
                signals.detectedRAWBitDepth = max(signals.detectedRAWBitDepth, rawInfo.bitDepth)
            } else if ["heic", "heif", "jpg", "jpeg", "avif"].contains(ext) && !signals.hasHDRGainMapPhoto {
                let optInfo = StudioImageOpticalInfo.probeOpticalSignals(url: url)
                if optInfo.hasHDRGainMap {
                    signals.hasHDRGainMapPhoto = true
                }
            }
            if ext == "pkpass" {
                signals.hasWalletPassFile = true
                if let pass = StudioParsedWalletPass.parse(url: url) {
                    signals.detectedWalletPassStyle = pass.style.rawValue
                    if signals.detectedWalletPassOrg == nil { signals.detectedWalletPassOrg = pass.organizationName }
                    if pass.isSigned { signals.isWalletPassSigned = true }
                }
            }
            if ext == "musicxml" || ext == "mxl" {
                signals.hasMusicXMLFile = true
                if let score = StudioParsedMusicXMLScore.parse(url: url) {
                    signals.detectedMusicXMLMeasures = max(signals.detectedMusicXMLMeasures, score.measureCount)
                    if signals.detectedMusicXMLTitle == nil { signals.detectedMusicXMLTitle = score.title }
                }
            }
            if ext == "apkg" {
                signals.hasAnkiDeckFile = true
                if let deck = StudioParsedAnkiDeck.parse(url: url, maxCards: 200) {
                    signals.detectedAnkiCardCount = max(signals.detectedAnkiCardCount, deck.cards.count)
                    if signals.detectedAnkiDeckName == nil { signals.detectedAnkiDeckName = deck.deckName }
                }
            }
            if ext == "diff" || ext == "patch" {
                signals.hasDiffPatchFile = true
                if let parsedDiff = StudioParsedUnifiedDiff.parse(url: url) {
                    signals.detectedDiffAdditions += parsedDiff.totalAdditions
                    signals.detectedDiffDeletions += parsedDiff.totalDeletions
                }
            }
            if ext == "plist" {
                signals.hasPlistFile = true
                if let parsedPlist = StudioParsedPlistOrCatalog.parse(url: url),
                   case .plist(let isBin, _, _, _) = parsedPlist.kind {
                    if isBin { signals.detectedPlistIsBinary = true }
                }
            }
            if ext == "xcstrings" {
                signals.hasStringCatalogFile = true
                if let parsedCat = StudioParsedPlistOrCatalog.parse(url: url),
                   case .stringCatalog(_, let totalKeys, let missingTotal, _, let stats, _) = parsedCat.kind {
                    signals.detectedCatalogLanguageCount = max(signals.detectedCatalogLanguageCount, stats.count)
                    signals.detectedCatalogMissingCount += missingTotal
                    signals.detectedCatalogKeyCount = max(signals.detectedCatalogKeyCount, totalKeys)
                }
            }
            if ext == "xlsx" {
                signals.hasExcelXLSXFile = true
                SecurityScopedResourceAccess.withAccess(to: url) {
                    if let wb = StudioParsedXLSXWorkbook.inspect(url: url, maxRowsPerSheet: 60) {
                        signals.detectedXLSXSheetCount = max(signals.detectedXLSXSheetCount, wb.sheets.count)
                        signals.detectedXLSXRowCount += wb.totalRows
                        if signals.detectedXLSXTitle == nil { signals.detectedXLSXTitle = wb.title }
                    }
                }
            }
            if ext == "docx" {
                signals.hasWordDOCXFile = true
                SecurityScopedResourceAccess.withAccess(to: url) {
                    if let doc = StudioParsedDOCXDocument.inspect(url: url) {
                        signals.detectedDOCXWordCount += doc.wordCount
                        if signals.detectedDOCXTitle == nil { signals.detectedDOCXTitle = doc.title }
                        if documentSampleForTagging == nil && doc.plainText.count >= 40 {
                            documentSampleForTagging = String(doc.plainText.prefix(900))
                        }
                    }
                }
            }
            if ext == "myvault" {
                signals.hasEncryptedVaultFile = true
                SecurityScopedResourceAccess.withAccess(to: url) {
                    if let manifest = StudioParsedVaultManifest.inspect(url: url) {
                        if signals.detectedVaultOriginalName == nil { signals.detectedVaultOriginalName = manifest.originalFilename }
                        signals.detectedVaultFileCount = max(signals.detectedVaultFileCount, manifest.fileCount)
                    }
                }
            }
            if ["pem", "cer", "crt", "der"].contains(ext) {
                SecurityScopedResourceAccess.withAccess(to: url) {
                    if let cert = StudioParsedX509Certificate.inspect(url: url) {
                        signals.hasCertificateFile = true
                        if signals.detectedCertCommonName == nil { signals.detectedCertCommonName = cert.commonName }
                        if signals.detectedCertDaysRemaining == nil { signals.detectedCertDaysRemaining = cert.daysRemaining }
                        if signals.detectedCertStatus == nil { signals.detectedCertStatus = cert.status.rawValue }
                    }
                }
            }
            if ext == "ipynb" {
                signals.hasJupyterNotebookFile = true
                SecurityScopedResourceAccess.withAccess(to: url) {
                    if let nb = StudioParsedNotebook.inspect(url: url, includeImages: false) {
                        if signals.detectedNotebookTitle == nil { signals.detectedNotebookTitle = nb.title }
                        if signals.detectedNotebookKernel == nil { signals.detectedNotebookKernel = nb.kernelName }
                        signals.detectedNotebookCellCount = max(signals.detectedNotebookCellCount, nb.cells.count)
                        signals.detectedNotebookPlotCount += nb.plotCount
                    }
                }
            }
            if ext == "eml" {
                signals.hasEmailEMLFile = true
                SecurityScopedResourceAccess.withAccess(to: url) {
                    if let mail = StudioParsedEmail.inspect(url: url, includeAttachmentData: false) {
                        if signals.detectedEmailSubject == nil { signals.detectedEmailSubject = mail.subject }
                        signals.detectedEmailAttachmentCount += mail.attachments.count
                        if documentSampleForTagging == nil && mail.plainBody.count >= 40 {
                            documentSampleForTagging = String(mail.plainBody.prefix(900))
                        }
                    }
                }
            }
            if ext == "cbz" {
                signals.hasComicCBZFile = true
                SecurityScopedResourceAccess.withAccess(to: url) {
                    if let comic = StudioParsedComicBook.inspect(url: url) {
                        if signals.detectedComicTitle == nil { signals.detectedComicTitle = comic.title }
                        signals.detectedComicPageCount = max(signals.detectedComicPageCount, comic.pageCount)
                        if comic.isMangaRTL { signals.detectedComicIsManga = true }
                    }
                }
            }
            if ext == "mmd" || ext == "mermaid" {
                signals.hasMermaidFile = true
                SecurityScopedResourceAccess.withAccess(to: url) {
                    if let diag = StudioParsedMermaidDiagram.parse(url: url) {
                        signals.detectedMermaidNodeCount = max(signals.detectedMermaidNodeCount, diag.nodes.count)
                    }
                }
            }
            if ext == "yaml" || ext == "yml" || ext == "toml" {
                signals.hasStructuredConfigFile = true
                if signals.detectedConfigExtension == nil { signals.detectedConfigExtension = ext }
            }
            if ext == "pptx" {
                signals.hasPresentationPPTXFile = true
                SecurityScopedResourceAccess.withAccess(to: url) {
                    if let deck = StudioParsedPPTXDeck.inspect(url: url, includeImages: false, maxSlides: 40) {
                        if signals.detectedPPTXTitle == nil { signals.detectedPPTXTitle = deck.title }
                        signals.detectedPPTXSlideCount = max(signals.detectedPPTXSlideCount, deck.slides.count)
                    }
                }
            }
            if ["cho", "chordpro", "chopro", "crd"].contains(ext) {
                signals.hasChordProFile = true
                SecurityScopedResourceAccess.withAccess(to: url) {
                    if let sheet = StudioParsedChordProSheet.inspect(url: url) {
                        if signals.detectedChordProTitle == nil { signals.detectedChordProTitle = sheet.title }
                        if signals.detectedChordProKey == nil { signals.detectedChordProKey = sheet.key }
                    }
                }
            }
            if ext == "opml" {
                signals.hasOPMLFile = true
                SecurityScopedResourceAccess.withAccess(to: url) {
                    if let map = StudioParsedOPMLMap.inspect(url: url) {
                        if signals.detectedOPMLTitle == nil { signals.detectedOPMLTitle = map.title }
                        signals.detectedOPMLNodeCount = max(signals.detectedOPMLNodeCount, map.totalNodeCount)
                    }
                }
            }
            if ["bib", "bibtex", "ris"].contains(ext) {
                signals.hasBibliographyFile = true
                SecurityScopedResourceAccess.withAccess(to: url) {
                    if let bib = StudioParsedBibliography.inspect(url: url) {
                        signals.detectedBibEntryCount += bib.entries.count
                        if signals.detectedBibFormat == nil { signals.detectedBibFormat = bib.format }
                    }
                }
            }
            if ext == "har" {
                signals.hasHARTraceFile = true
                SecurityScopedResourceAccess.withAccess(to: url) {
                    if let trace = StudioParsedHARTrace.inspect(url: url, maxEntries: 200) {
                        signals.detectedHARRequestCount = max(signals.detectedHARRequestCount, trace.entries.count)
                        signals.detectedHARErrorCount = max(signals.detectedHARErrorCount, trace.errorCount)
                        signals.detectedHARSensitiveCount = max(signals.detectedHARSensitiveCount, trace.sensitiveFindingCount)
                    }
                }
            }
            if ext == "icc" || ext == "icm" {
                signals.hasICCProfileFile = true
                SecurityScopedResourceAccess.withAccess(to: url) {
                    if let icc = StudioParsedICCProfile.inspect(url: url) {
                        if signals.detectedICCProfileName == nil { signals.detectedICCProfileName = icc.name }
                    }
                }
            }
            if ext == "tex" {
                signals.hasLaTeXFile = true
                SecurityScopedResourceAccess.withAccess(to: url) {
                    if let tex = StudioParsedLaTeXDoc.inspect(url: url) {
                        if signals.detectedLaTeXTitle == nil { signals.detectedLaTeXTitle = tex.title }
                        signals.detectedLaTeXEquationCount = max(signals.detectedLaTeXEquationCount, tex.equations.count)
                    }
                }
            }
            if ext == "rss" || ext == "atom" {
                signals.hasRSSFeedFile = true
                SecurityScopedResourceAccess.withAccess(to: url) {
                    if let feed = StudioParsedRSSFeed.inspect(url: url) {
                        if signals.detectedRSSFeedTitle == nil { signals.detectedRSSFeedTitle = feed.title }
                        signals.detectedRSSItemCount = max(signals.detectedRSSItemCount, feed.items.count)
                        if feed.isPodcast { signals.detectedRSSIsPodcast = true }
                    }
                }
            }
            if ext == "png" && !signals.hasInvisibleImageSeal {
                SecurityScopedResourceAccess.withAccess(to: url) {
                    let fSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                    if fSize > 0 && fSize <= 18_000_000, let seal = StudioParsedInvisibleSeal.inspect(url: url) {
                        signals.hasInvisibleImageSeal = true
                        signals.detectedImageSealAuthor = seal.author
                    }
                }
            }
            if !signals.hasTicketOrBoardingPassSignal {
                let lowerName = url.lastPathComponent.lowercased()
                let ticketMarkers = [
                    "ticket", "boarding", "flight", "pass", "voucher", "coupon", "reservation", "itinerary", "concert",
                    "티켓", "탑승권", "항공권", "보딩", "예매", "쿠폰", "입장권",
                    "チケット", "搭乗券", "クーポン", "登机牌", "门票", "优惠券", "bordkarte", "billet", "entrada"
                ]
                if ticketMarkers.contains(where: { lowerName.contains($0) }) || ext == "ics" {
                    signals.hasTicketOrBoardingPassSignal = true
                }
            }
            if ext == "pdf" || StudioWorkspaceModel.isTextDocumentURL(url) {
                documentBaseStems.append(url.deletingPathExtension().lastPathComponent.lowercased())
            }
            if signals.detectedFilenameIntent == nil {
                let lowerName = url.lastPathComponent.lowercased()
                if lowerName.contains("receipt") || lowerName.contains("영수증") || lowerName.contains("invoice") || lowerName.contains("명세서") {
                    signals.detectedFilenameIntent = "receipt"
                } else if lowerName.contains("card") || lowerName.contains("명함") {
                    signals.detectedFilenameIntent = "businessCard"
                } else if lowerName.contains("poster") || lowerName.contains("포스터") || lowerName.contains("ticket") || lowerName.contains("티켓") || lowerName.contains("invite") || lowerName.contains("초대") {
                    signals.detectedFilenameIntent = "eventPoster"
                } else if lowerName.contains("contract") || lowerName.contains("계약서") || lowerName.contains("agreement") {
                    signals.detectedFilenameIntent = "contract"
                } else if lowerName.contains("meeting") || lowerName.contains("회의") || lowerName.contains("lecture") || lowerName.contains("강의") || lowerName.contains("녹음") {
                    signals.detectedFilenameIntent = "meeting"
                }
            }
            let bytes: Int64 = SecurityScopedResourceAccess.withAccess(to: url) {
                (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            }
            signals.totalBytes += bytes

            if ext == "pdf" {
                SecurityScopedResourceAccess.withAccess(to: url) {
                    guard let doc = PDFDocument(url: url) else { return }
                    signals.maxPDFPages = max(signals.maxPDFPages, doc.pageCount)
                    if doc.isLocked {
                        signals.hasLockedPDF = true
                    } else if doc.pageCount > 0 {
                        let firstText = (doc.page(at: 0)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        if firstText.count < 16 {
                            signals.hasScannedPDF = true
                        } else {
                            if documentSampleForTagging == nil && firstText.count >= 40 {
                                documentSampleForTagging = String(firstText.prefix(900))
                            }
                            if signals.detectedDocumentLanguage == nil {
                                signals.detectedDocumentLanguage = detectDominantLanguageCode(from: firstText)
                            }
                            if !signals.hasSensitivePIIInDocument && containsSensitivePII(in: firstText) {
                                signals.hasSensitivePIIInDocument = true
                            }
                            if !signals.hasDatesOrScheduleInDocument && containsDateOrSchedule(in: firstText) {
                                signals.hasDatesOrScheduleInDocument = true
                            }
                            if !signals.hasContactDetailsInDocument && containsContactDetails(in: firstText) {
                                signals.hasContactDetailsInDocument = true
                            }
                            if !signals.hasMeetingTranscriptSignals && containsMeetingTranscriptPattern(in: firstText) {
                                signals.hasMeetingTranscriptSignals = true
                            }
                        }
                    }
                }
            } else if ContentViewModelSupport.isImageInputURL(url) {
                let thumbnailForVision: CGImage? = SecurityScopedResourceAccess.withAccess(to: url) {
                    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                          let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
                        return nil
                    }
                    let frameCount = CGImageSourceGetCount(source)
                    if frameCount > 1 && !(signals.hasDynamicHEICWallpaper && frameCount == 2) {
                        signals.hasAnimatedImage = true
                        signals.animatedFrameCount = max(signals.animatedFrameCount, frameCount)
                    }
                    if !ext.isEmpty { seenImageExts.insert(ext) }
                    let w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
                    let h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
                    if w > 0 && h > 0 {
                        if max(w, h) <= 1080 {
                            signals.hasLowResImage = true
                        }
                        if Int64(w) * Int64(h) >= 12_000_000 {
                            signals.isUltraHighResImage = true
                        }
                        let ratio = Double(w) / Double(h)
                        if ratio >= 0.92 && ratio <= 1.08 {
                            signals.isSquareImage = true
                        } else if ratio >= 2.1 {
                            signals.isPanoramaImage = true
                        }
                        if ratio >= 1.15 { seenLandscapeImage = true }
                        else if ratio <= 0.87 { seenPortraitImage = true }
                        imageAspectRatios.append(ratio)
                    }
                    if signals.detectedCameraLensSummary == nil {
                        signals.detectedCameraLensSummary = StudioQuantumAppleEngines.probeCameraLensSummary(props: props)
                    }
                    let nameLower = url.lastPathComponent.lowercased()
                    if nameLower.contains("screenshot") || nameLower.contains("스크린샷") || nameLower.contains("화면") || nameLower.contains("capture") {
                        signals.hasScreenshotLikeImage = true
                    }
                    if nameLower.contains("logo") || nameLower.contains("brand") || nameLower.contains("palette") || nameLower.contains("style") || nameLower.contains("ui") || nameLower.contains("design") || nameLower.contains("로고") || nameLower.contains("브랜드") || nameLower.contains("디자인") {
                        signals.hasDesignOrBrandImage = true
                    }
                    if props[kCGImagePropertyGPSDictionary] != nil {
                        signals.hasActualGPS = true
                        signals.hasImageWithGPSOrEXIF = true
                        gpsImageCount += 1
                    }
                    if props[kCGImagePropertyExifDictionary] != nil {
                        signals.hasImageWithGPSOrEXIF = true
                        if let exifDict = props[kCGImagePropertyExifDictionary] as? [CFString: Any],
                           let dateStr = exifDict[kCGImagePropertyExifDateTimeOriginal] as? String,
                           let parsedDate = exifDateFormatter.date(from: dateStr) {
                            exifCaptureDates.append(parsedDate)
                        }
                    }
                    if ext == "png", (props[kCGImagePropertyHasAlpha] as? Bool) == true {
                        signals.hasTransparentPNG = true
                        signals.hasDesignOrBrandImage = true
                    }
                    // Fast downsampled CGImage (<= 512px) for lightweight Vision pre-typing signals
                    guard visionProbedImageCount < 2 else { return nil }
                    let thumbOpts: [CFString: Any] = [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceThumbnailMaxPixelSize: 512,
                        kCGImageSourceCreateThumbnailWithTransform: true
                    ]
                    let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary)
                    if let thumb {
                        let visualProfile = StudioUltraAppleEngines.probeImageVisualProfile(cgImage: thumb, props: props)
                        if visualProfile.hasHighContrastFlatGraphic { signals.hasHighContrastFlatGraphic = true }
                        if visualProfile.isGrayscaleOrMonochromePhoto { signals.isGrayscaleOrMonochromePhoto = true }
                        if visualProfile.hasCameraEXIFTelemetry { signals.hasCameraEXIFTelemetry = true }
                    }
                    return thumb
                }
                if let cgImage = thumbnailForVision {
                    visionProbedImageCount += 1
                    let needFaces = !signals.hasFacesInImage
                    let needBarcodes = !signals.hasBarcodeInImage
                    let needDocument = !signals.hasDocumentInImage && !signals.hasScreenshotLikeImage
                    let needText = !signals.hasTextInImage
                    let needScene = signals.detectedImageSceneLabel == nil
                    let needHorizon = !signals.isTiltedHorizon && !signals.hasScreenshotLikeImage

                    // Run all on-device Vision pre-typing probes concurrently for minimal latency
                    async let facesProbe: Bool = {
                        guard needFaces else { return false }
                        let faces = (try? await DetectFaceRectanglesRequest().perform(on: cgImage)) ?? []
                        return !faces.isEmpty
                    }()
                    async let barcodesProbe: Bool = {
                        guard needBarcodes else { return false }
                        let codes = (try? await DetectBarcodesRequest().perform(on: cgImage)) ?? []
                        return !codes.isEmpty
                    }()
                    async let documentProbe: Bool = {
                        guard needDocument else { return false }
                        return (try? await DetectDocumentSegmentationRequest().perform(on: cgImage)) != nil
                    }()
                    async let textProbe: Bool = {
                        guard needText else { return false }
                        var textReq = RecognizeTextRequest()
                        textReq.recognitionLevel = .fast
                        guard let obs = try? await textReq.perform(on: cgImage), obs.count >= 2 else { return false }
                        let charCount = obs.compactMap { $0.topCandidates(1).first?.string.count }.reduce(0, +)
                        return charCount >= 18
                    }()
                    async let sceneProbe: String? = {
                        guard needScene else { return nil }
                        guard let labels = try? await ClassifyImageRequest().perform(on: cgImage),
                              let top = labels.first(where: { $0.confidence >= 0.35 }) else { return nil }
                        return top.identifier.replacingOccurrences(of: "_", with: " ")
                    }()
                    async let horizonProbe: Double = {
                        guard needHorizon else { return 0 }
                        guard let obs = try? await DetectHorizonRequest().perform(on: cgImage) else { return 0 }
                        let deg = abs(obs.angle.converted(to: .degrees).value)
                        return (deg >= 2.2 && deg <= 25.0) ? deg : 0
                    }()
                    async let prismProbe = StudioPrismAppleEngines.probeImageAestheticsAndPose(cgImage: cgImage)
                    let needAnimal = signals.detectedAnimalSubject == nil
                    async let animalProbe: String? = {
                        guard needAnimal else { return nil }
                        return StudioNebulaAppleEngines.probeAnimalSubject(cgImage: cgImage)
                    }()

                    let (hasFaces, hasBarcodes, hasDoc, hasText, sceneLabel, tiltDeg, prism, animalLabel) = await (
                        facesProbe, barcodesProbe, documentProbe, textProbe, sceneProbe, horizonProbe, prismProbe, animalProbe
                    )
                    if let animalLabel, signals.detectedAnimalSubject == nil {
                        signals.detectedAnimalSubject = animalLabel
                    }
                    imageLuminances.append(prism.averageLuminance)
                    if prism.hasFullBodyPose {
                        signals.hasFullBodyPoseInImage = true
                        signals.detectedBodyPoseJointCount = max(signals.detectedBodyPoseJointCount, prism.detectedJointCount)
                    }
                    if prism.isBlurryOrSoft && !signals.hasScreenshotLikeImage {
                        signals.isBlurryOrSoftPhoto = true
                    }
                    if let aesScore = prism.aestheticsScore, aesScore >= 0.42 && !signals.hasScreenshotLikeImage && !hasDoc {
                        signals.isHighAestheticPhoto = true
                    }
                    if signals.detectedBarcodePayloadHint == nil, let hint = prism.barcodePayloadHint {
                        signals.detectedBarcodePayloadHint = hint
                    }
                    if hasFaces { signals.hasFacesInImage = true }
                    if hasBarcodes { signals.hasBarcodeInImage = true }
                    if hasDoc { signals.hasDocumentInImage = true }
                    if hasText { signals.hasTextInImage = true }
                    if let sceneLabel { signals.detectedImageSceneLabel = sceneLabel }
                    if tiltDeg >= 2.2 {
                        signals.isTiltedHorizon = true
                        signals.horizonTiltDegrees = max(signals.horizonTiltDegrees, tiltDeg)
                    }
                    if !signals.isLowLightOrFlatPhoto && !signals.hasScreenshotLikeImage && !hasDoc {
                        if Self.isLowLightThumbnail(cgImage) {
                            signals.isLowLightOrFlatPhoto = true
                        }
                    }

                    // Follow-up targeted iOS 26 / macOS 26 Vision probes (only run when relevant to stay ultra-fast)
                    if (hasDoc || hasText || signals.hasScreenshotLikeImage) && !signals.hasTableInImage {
                        let layout = await StudioModernAppleEngines.probeDocumentLayoutSignals(from: cgImage)
                        if layout.hasTable { signals.hasTableInImage = true }
                        if layout.hasList { signals.hasListInImage = true }
                    }
                    if !signals.hasScreenshotLikeImage && !hasDoc && !signals.hasMultipleSubjectsInImage {
                        let multiSubject: Bool = {
                            let req = VNGenerateForegroundInstanceMaskRequest()
                            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                            try? handler.perform([req])
                            return (req.results?.first?.allInstances.count ?? 0) >= 2
                        }()
                        if multiSubject { signals.hasMultipleSubjectsInImage = true }
                    }
                }
            } else if ContentViewModelSupport.isVideoInputURL(url) {
                probedAnyVideo = true
                if bytes >= 12 * 1024 * 1024 {
                    signals.hasLargeVideo = true
                }
                let videoMeta: (Double, CGFloat, CGFloat, Bool, Float, Bool)? = await SecurityScopedResourceAccess.withAccess(to: url) {
                    let asset = AVURLAsset(url: url)
                    guard let dur = try? await asset.load(.duration) else { return nil }
                    let sec = CMTimeGetSeconds(dur)
                    var w: CGFloat = 0
                    var h: CGFloat = 0
                    var fps: Float = 0
                    var isHDR = false
                    if let track = try? await asset.loadTracks(withMediaType: .video).first {
                        if let nat = try? await track.load(.naturalSize),
                           let pref = try? await track.load(.preferredTransform) {
                            let oriented = nat.applying(pref)
                            w = abs(oriented.width)
                            h = abs(oriented.height)
                        }
                        fps = (try? await track.load(.nominalFrameRate)) ?? 0
                        if let chars = try? await track.load(.mediaCharacteristics) {
                            isHDR = chars.contains(.containsHDRVideo)
                        }
                    }
                    let hasAud = ((try? await asset.loadTracks(withMediaType: .audio)) ?? []).isEmpty == false
                    return (sec.isFinite ? sec : 0, w, h, hasAud, fps, isHDR)
                }
                if let (sec, w, h, hasAud, fps, isHDR) = videoMeta {
                    if hasAud { anyVideoHasAudio = true }
                    if max(w, h) >= 3840 { signals.isHighRes4KVideo = true }
                    if fps >= 55 { signals.isHighFrameRateVideo = true }
                    if isHDR { signals.isHDRVideo = true }
                    signals.maxVideoDurationSeconds = max(signals.maxVideoDurationSeconds, sec)
                    signals.minVideoDurationSeconds = signals.minVideoDurationSeconds == 0 ? sec : min(signals.minVideoDurationSeconds, sec)
                    if w > h * 1.1 {
                        signals.hasLandscapeVideo = true
                    } else if h > w * 1.1 {
                        signals.hasPortraitVideo = true
                    }
                }
                if visualProbedVideoCount < 1 && !Task.isCancelled {
                    visualProbedVideoCount += 1
                    async let vVisualProbe = StudioNextGenAppleEngines.probeVideoVisualAndGPSSignals(url: url)
                    async let staticScreenProbe = StudioUltraAppleEngines.probeIsStaticScreenOrSlideVideo(url: url)
                    async let vPoseProbe = StudioPrismAppleEngines.probeVideoBodyPose(url: url)
                    let (vVisual, isStaticScreen, vPose) = await (vVisualProbe, staticScreenProbe, vPoseProbe)
                    if vPose.hasFullBodyPose {
                        signals.hasFullBodyPoseInVideo = true
                        signals.detectedBodyPoseJointCount = max(signals.detectedBodyPoseJointCount, vPose.jointCount)
                    }
                    if vVisual.hasTalkingFace { signals.videoHasTalkingFace = true }
                    if vVisual.hasOnScreenText { signals.videoHasOnScreenText = true }
                    if let vScene = vVisual.sceneLabel, signals.detectedVideoSceneLabel == nil {
                        signals.detectedVideoSceneLabel = vScene
                    }
                    if vVisual.hasGPSLocation {
                        signals.videoHasGPSLocation = true
                        signals.hasActualGPS = true
                    }
                    if isStaticScreen { signals.isStaticScreenOrSlideVideo = true }
                }
            } else if StudioWorkspaceModel.isPureAudioURL(url) {
                let audioDur: Double = await SecurityScopedResourceAccess.withAccess(to: url) {
                    let asset = AVURLAsset(url: url)
                    guard let dur = try? await asset.load(.duration) else { return 0 }
                    let sec = CMTimeGetSeconds(dur)
                    return sec.isFinite ? sec : 0
                }
                signals.maxAudioDurationSeconds = max(signals.maxAudioDurationSeconds, audioDur)
                if audioDur >= 120 { signals.isLongPodcastOrLectureAudio = true }
                let acoustics = await StudioModernAppleEngines.probeAudioAcoustics(url: url)
                if acoustics.isQuiet { signals.isQuietAudio = true }
                if acoustics.hasLongLeadingSilence { signals.hasLongLeadingSilence = true }
                if acoustics.isMono { signals.isMonoVoiceAudio = true }
                if acoustics.isLossless { signals.isLosslessAudio = true }
                if spectralProbedAudioCount < 1 && !Task.isCancelled {
                    spectralProbedAudioCount += 1
                    async let spectralProbe = StudioNextGenAppleEngines.probeAudioSpectralProfile(url: url)
                    async let beatProbe = StudioUltraAppleEngines.probeAudioBeatProfile(url: url)
                    async let musicProbe = StudioQuantumAppleEngines.probeAudioMusicologyAndStemProfile(url: url)
                    async let hapticProbe = StudioPrismAppleEngines.probeAudioTransientHapticProfile(url: url)
                    let (spectral, beat, music, haptic) = await (spectralProbe, beatProbe, musicProbe, hapticProbe)
                    if haptic.isHapticFriendly {
                        signals.isHapticFriendlyAudio = true
                        signals.audioTransientImpactScore = max(signals.audioTransientImpactScore, haptic.transientImpactScore)
                    }
                    if spectral.isLikelyMusicOrInstrumental { signals.isLikelyMusicOrInstrumental = true }
                    if spectral.hasMultiSpeakerDynamics { signals.hasMultiSpeakerOrInterviewAudio = true }
                    if beat.estimatedBPM > 0 { signals.estimatedAudioBPM = beat.estimatedBPM }
                    if let key = music.estimatedMusicalKey { signals.estimatedMusicalKey = key }
                    if music.isMelodicMusic { signals.isMelodicMusic = true }
                    if music.hasCenterPannedVocals { signals.hasCenterPannedVocals = true }
                    signals.audioSpectralWarmth = music.spectralWarmth
                }
            } else if ext == "zip" {
                SecurityScopedResourceAccess.withAccess(to: url) {
                    if let data = try? Data(contentsOf: url, options: .mappedIfSafe) {
                        let entries = StudioZIPCentralDirectoryParser.parseEntries(from: data, maxEntries: 120)
                        signals.zipEntryCount = max(signals.zipEntryCount, entries.count)
                    }
                }
            } else if StudioWorkspaceModel.isTextDocumentURL(url) {
                SecurityScopedResourceAccess.withAccess(to: url) {
                    if let data = try? Data(contentsOf: url, options: .mappedIfSafe) {
                        let sampleData = data.prefix(16_384)
                        let text = StudioAdvancedEngines.decodeTextData(Data(sampleData))
                        if text.count >= 5_500 && ext != "csv" && ext != "tsv" && ext != "json" {
                            signals.isLongFormDocument = true
                        }
                        if documentSampleForTagging == nil && text.count >= 40 && ext != "csv" && ext != "tsv" && ext != "json" {
                            documentSampleForTagging = String(text.prefix(900))
                        }
                        if signals.detectedDocumentLanguage == nil {
                            signals.detectedDocumentLanguage = detectDominantLanguageCode(from: text)
                        }
                        if !signals.hasSensitivePIIInDocument && containsSensitivePII(in: text) {
                            signals.hasSensitivePIIInDocument = true
                        }
                        if !signals.hasDatesOrScheduleInDocument && ext != "csv" && ext != "tsv" && ext != "srt" && ext != "vtt" && containsDateOrSchedule(in: text) {
                            signals.hasDatesOrScheduleInDocument = true
                        }
                        if !signals.hasContactDetailsInDocument && containsContactDetails(in: text) {
                            signals.hasContactDetailsInDocument = true
                        }
                        if !signals.hasMeetingTranscriptSignals && containsMeetingTranscriptPattern(in: text) {
                            signals.hasMeetingTranscriptSignals = true
                        }
                        if ext == "csv" || ext == "tsv" {
                            let sep: Character = ext == "tsv" ? "\t" : ","
                            let nonEmptyLines = text.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                            if let header = nonEmptyLines.first {
                                signals.csvColumnCount = max(signals.csvColumnCount, header.split(separator: sep, omittingEmptySubsequences: false).count)
                                signals.csvRowCount = max(signals.csvRowCount, max(0, nonEmptyLines.count - 1))
                                if nonEmptyLines.count >= 3 { signals.hasTabularDataset = true }
                            }
                        } else if ext == "json" {
                            if text.contains("[") && text.contains("{") && text.count >= 80 {
                                signals.hasTabularDataset = true
                            }
                        } else if ext == "srt" || ext == "vtt" {
                            let cueCount = text.components(separatedBy: .newlines).filter { $0.contains("-->") }.count
                            signals.subtitleCueCount = max(signals.subtitleCueCount, cueCount)
                        }
                    }
                }
            }
        }
        if probedAnyVideo {
            signals.videoHasAudioTrack = anyVideoHasAudio
        }
        signals.attachedExtensions = Array(seenAllExts).sorted()
        if seenImageExts.count >= 2 {
            signals.hasMixedImageFormats = true
        }
        if seenLandscapeImage && seenPortraitImage {
            signals.hasMixedImageOrientations = true
        }
        if imageAspectRatios.count == 2 && abs(imageAspectRatios[0] - imageAspectRatios[1]) <= 0.14 {
            signals.hasBeforeAfterPhotoPair = true
        }
        if imageLuminances.count == 2 {
            let bright = max(imageLuminances[0], imageLuminances[1])
            let dark = min(imageLuminances[0], imageLuminances[1])
            if bright - dark >= 0.16 && bright >= 0.45 && dark <= 0.46 {
                signals.hasLightDarkWallpaperPair = true
            }
        }
        if documentBaseStems.count >= 2 {
            signals.isMultiDocumentResearchCorpus = true
            let versionMarkers = ["v1", "v2", "v3", "draft", "final", "old", "new", "rev", "수정", "최종", "초안", "변경", "改訂", "最終", "草稿"]
            let normalizedStems = documentBaseStems.map { stem -> String in
                stem.replacingOccurrences(of: #"[ _-]*(v\d+|draft|final|old|new|rev\d*|수정|최종|초안|변경|\d+)$"#, with: "", options: .regularExpression)
            }
            let hasSharedRoot = Set(normalizedStems.filter { $0.count >= 3 }).count < normalizedStems.count
            let hasVersionCue = documentBaseStems.contains { stem in versionMarkers.contains { stem.contains($0) } }
            if hasSharedRoot || hasVersionCue {
                signals.hasVersionedDocumentPair = true
            }
        }
        if exifCaptureDates.count >= 3 {
            let sorted = exifCaptureDates.sorted()
            var closePairs = 0
            for i in 1..<sorted.count where sorted[i].timeIntervalSince(sorted[i - 1]) <= 15.0 {
                closePairs += 1
            }
            if closePairs >= 2 {
                signals.hasBurstPhotoBatch = true
            }
        }
        if imageAspectRatios.count >= 3 {
            let ref = imageAspectRatios[0]
            if imageAspectRatios.allSatisfy({ abs($0 - ref) <= 0.08 }) {
                signals.hasMotionBurstImages = true
            }
        }
        if probedAnyVideo && !signals.isStaticScreenOrSlideVideo && signals.maxVideoDurationSeconds >= 1.2 && signals.maxVideoDurationSeconds <= 45.0 {
            signals.isLongExposureCandidateVideo = true
        }
        if signals.hasBarcodeInImage && (signals.hasTextInImage || signals.hasDocumentInImage || signals.detectedFilenameIntent == "eventPoster") {
            signals.hasTicketOrBoardingPassSignal = true
        }

        if let sampleText = documentSampleForTagging, !Task.isCancelled {
            let inferredTags = await StudioModernAppleEngines.inferLightweightTopicTags(from: sampleText)
            if !inferredTags.isEmpty {
                signals.semanticTopicTags = inferredTags
            }
        }

        var summary = await richSummary
        var detectedHints: [String] = []
        if signals.hasAnimatedImage { detectedHints.append("animated image (\(signals.animatedFrameCount) frames)") }
        if signals.hasBurstPhotoBatch { detectedHints.append("burst/near-duplicate photo set") }
        if signals.hasFacesInImage { detectedHints.append("faces detected in image") }
        if signals.hasMultipleSubjectsInImage { detectedHints.append("multiple distinct foreground subjects detected") }
        if signals.hasBarcodeInImage { detectedHints.append("QR/barcode detected in image") }
        if signals.hasTableInImage { detectedHints.append("structured table detected in image") }
        if signals.hasListInImage { detectedHints.append("structured list detected in image") }
        if signals.hasDocumentInImage { detectedHints.append("document/receipt detected in image") }
        if signals.hasTextInImage { detectedHints.append("readable text detected in image") }
        if signals.isQuietAudio { detectedHints.append("quiet audio needing normalization/voice boost") }
        if signals.hasLongLeadingSilence { detectedHints.append("long leading silence in audio") }
        if signals.isMonoVoiceAudio { detectedHints.append("mono voice recording") }
        if signals.isLosslessAudio { detectedHints.append("lossless uncompressed audio") }
        if !signals.semanticTopicTags.isEmpty { detectedHints.append("document topics: \(signals.semanticTopicTags.joined(separator: ", "))") }
        if signals.isTiltedHorizon { detectedHints.append(String(format: "tilted horizon (~%.1f°)", signals.horizonTiltDegrees)) }
        if let scene = signals.detectedImageSceneLabel { detectedHints.append("scene: \(scene)") }
        if signals.hasTransparentPNG { detectedHints.append("transparent PNG") }
        if signals.hasActualGPS {
            detectedHints.append("actual GPS location coordinates present in EXIF")
        } else if signals.hasImageWithGPSOrEXIF {
            detectedHints.append("camera EXIF metadata present")
        }
        if signals.isHighRes4KVideo { detectedHints.append("4K high-resolution video") }
        if signals.isHighFrameRateVideo { detectedHints.append("high frame rate (60fps+) video ideal for slow-motion") }
        if signals.isHDRVideo { detectedHints.append("HDR video") }
        if signals.isUltraHighResImage { detectedHints.append("ultra-high-resolution (12MP+) photo") }
        if probedAnyVideo && !signals.videoHasAudioTrack { detectedHints.append("silent video with no audio track") }
        if signals.hasScannedPDF { detectedHints.append("scanned PDF needing OCR") }
        if signals.hasLockedPDF { detectedHints.append("password-locked PDF") }
        if signals.hasSensitivePIIInDocument { detectedHints.append("sensitive personal info (email/phone) detected in document") }
        if let intentHint = signals.detectedFilenameIntent { detectedHints.append("likely file purpose: \(intentHint)") }
        if signals.csvRowCount > 0 && signals.csvColumnCount > 0 { detectedHints.append("CSV table (\(signals.csvColumnCount) columns, \(signals.csvRowCount)+ rows)") }
        if signals.subtitleCueCount > 0 { detectedHints.append("subtitles (\(signals.subtitleCueCount)+ cues)") }
        if signals.zipEntryCount > 0 { detectedHints.append("ZIP archive (\(signals.zipEntryCount) items)") }
        if signals.hasMixedImageFormats { detectedHints.append("mixed image formats (\(seenImageExts.sorted().joined(separator: "/")))") }
        if signals.hasMixedImageOrientations { detectedHints.append("mixed portrait & landscape photo orientations") }
        if signals.maxPDFPages >= 6 { signals.isLongFormDocument = true }
        let topicSetForSignals = Set(signals.semanticTopicTags)
        if signals.detectedFilenameIntent == "receipt" || topicSetForSignals.contains("receipt") || topicSetForSignals.contains("invoice") || topicSetForSignals.contains("finance") {
            signals.hasReceiptOrExpenseBatch = true
        }
        if gpsImageCount >= 2 {
            signals.hasTravelGeoPhotoBatch = true
        } else if exifCaptureDates.count >= 2, let firstDate = exifCaptureDates.min(), let lastDate = exifCaptureDates.max(), lastDate.timeIntervalSince(firstDate) >= 1800 {
            signals.hasTravelGeoPhotoBatch = true
        }
        if signals.maxAudioDurationSeconds >= 60 || signals.maxVideoDurationSeconds >= 90 || signals.detectedFilenameIntent == "meeting" {
            signals.hasMultiSpeakerOrInterviewAudio = true
        }
        if let docLang = signals.detectedDocumentLanguage?.lowercased(), !docLang.isEmpty {
            let appCode = (Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en").lowercased()
            let appPrefix = String(appCode.prefix(2))
            let docPrefix = String(docLang.prefix(2))
            if !appPrefix.isEmpty && !docPrefix.isEmpty && appPrefix != docPrefix {
                signals.hasForeignLanguageDocument = true
            }
        }
        if signals.hasVersionedDocumentPair { detectedHints.append("versioned/revised document pair ideal for AI diff comparison") }
        if signals.isLowLightOrFlatPhoto { detectedHints.append("low-light or underexposed photo needing exposure & clarity boost") }
        if signals.isLongPodcastOrLectureAudio { detectedHints.append("long spoken recording (2m+) ideal for chapters, study sheet, show notes, or audiogram quote video") }
        if signals.hasMultiSpeakerOrInterviewAudio { detectedHints.append("spoken recording/interview ideal for interactive podcast show notes webpage") }
        if signals.hasTravelGeoPhotoBatch { detectedHints.append("multi-photo travel/EXIF batch ideal for interactive geo-journal map webpage") }
        if signals.hasDesignOrBrandImage { detectedHints.append("brand/design asset ideal for interactive color system & WCAG style guide webpage") }
        if signals.hasForeignLanguageDocument { detectedHints.append("foreign-language document differing from app language, prioritize adaptive translation") }
        if signals.hasTabularDataset { detectedHints.append("structured tabular dataset ideal for interactive HTML data dashboard or charts") }
        if signals.isLongFormDocument { detectedHints.append("long-form document ideal for executive briefing webpage or slide deck") }
        if signals.hasReceiptOrExpenseBatch { detectedHints.append("receipt/invoice financial document ideal for expense ledger CSV extraction") }
        if signals.videoHasTalkingFace { detectedHints.append("talking-head face detected in video (ideal for 9:16 reframe, jump-cut, and burned captions)") }
        if signals.videoHasOnScreenText { detectedHints.append("on-screen slides/UI text detected in video (ideal for storyboard, chapters, and summary)") }
        if let vScene = signals.detectedVideoSceneLabel { detectedHints.append("video visual scene: \(vScene)") }
        if signals.videoHasGPSLocation { detectedHints.append("GPS location embedded in video metadata (ideal for GPX route export)") }
        if signals.isLikelyMusicOrInstrumental { detectedHints.append("music/instrumental audio track (avoid speech transcription; prioritize ringtone, mastering, waveform, SoundAnalysis)") }
        if signals.hasDatesOrScheduleInDocument { detectedHints.append("real calendar dates/times detected in document (ideal for Apple Calendar .ics extraction)") }
        if signals.hasContactDetailsInDocument { detectedHints.append("contact email & phone details detected (ideal for Apple Contacts .vcf vCard or PII redaction)") }
        if signals.isSourceCodeDocument { detectedHints.append("source code module attached (ideal for interactive Code Architecture Blueprint .html)") }
        if signals.has3DModelFile { detectedHints.append("3D model file attached") }
        if signals.hasGeoRouteFile { detectedHints.append("GPS/GeoJSON route file attached") }
        if signals.hasSVGFile { detectedHints.append("scalable vector SVG file attached") }
        if signals.hasColorLUTFile { detectedHints.append("3D .cube color LUT file attached (ideal for applying cinematic color grade to photos)") }
        if signals.hasEPUBFile { detectedHints.append("EPUB eBook file attached") }
        if signals.hasHighContrastFlatGraphic { detectedHints.append("high-contrast flat graphic/logo/sketch ideal for true scalable SVG vectorization (.svg)") }
        if signals.isGrayscaleOrMonochromePhoto { detectedHints.append("monochrome/grayscale artwork or archival scan") }
        if signals.hasCameraEXIFTelemetry { detectedHints.append("camera exposure/lens EXIF telemetry present (ideal for 3D cinema LUT .cube extraction or editorial film frame)") }
        if signals.estimatedAudioBPM > 0 { detectedHints.append("detected rhythmic tempo ~\(signals.estimatedAudioBPM) BPM (ideal for Accelerate FFT beat-synced kinetic visualizer .mp4)") }
        if signals.isStaticScreenOrSlideVideo { detectedHints.append("static presentation/screen-recording motion profile (ideal for chapters, storyboard, and 2x speed-up)") }
        if signals.hasMeetingTranscriptSignals { detectedHints.append("structured meeting/action-item transcript detected (ideal for interactive Kanban action board .html or two-host podcast)") }
        if signals.hasMIDIFile { detectedHints.append("Standard MIDI score attached (\(signals.detectedMIDINoteCount) notes, ~\(signals.detectedMIDIBPM) BPM; ideal for studio audio synthesis .m4a)") }
        if signals.hasFontFile {
            let fontLabel = signals.detectedFontFamilyName ?? "font"
            detectedHints.append("typeface file '\(fontLabel)' (\(signals.detectedFontGlyphCount) glyphs; ideal for CoreText interactive Type Specimen .html)")
        }
        if let key = signals.estimatedMusicalKey { detectedHints.append("detected musical key \(key) (ideal for Audio-to-MIDI .mid transcription)") }
        if signals.hasCenterPannedVocals { detectedHints.append("stereo mix with center-panned vocals detected (ideal for Accelerate STFT Vocal & Karaoke stem separation)") }
        if signals.isMelodicMusic { detectedHints.append("harmonic melodic audio ideal for MIDI score transcription (.mid) or 3D spatial 8D audio") }
        if let lens = signals.detectedCameraLensSummary { detectedHints.append("camera lens telemetry: \(lens)") }
        if signals.isMultiDocumentResearchCorpus { detectedHints.append("multi-document corpus (\(documentBaseStems.count) docs; ideal for cited cross-document Research Matrix & conflict synthesis)") }
        if signals.hasBeforeAfterPhotoPair { detectedHints.append("matching 2-photo pair ideal for Vision-aligned Before/After wipe reveal video (.mp4) or color grade transfer") }
        if signals.hasLightDarkWallpaperPair { detectedHints.append("bright+dark 2-photo pair ideal for macOS Light/Dark Dynamic Appearance Wallpaper (.heic)") }
        if signals.hasDynamicHEICWallpaper { detectedHints.append("multi-frame dynamic Light/Dark HEIC wallpaper attached") }
        if signals.hasFullBodyPoseInImage || signals.hasFullBodyPoseInVideo {
            detectedHints.append("human body pose detected (\(signals.detectedBodyPoseJointCount) joints; ideal for Vision AI biomechanical skeleton & angle HUD overlay)")
        }
        if signals.isBlurryOrSoftPhoto { detectedHints.append("soft/slightly blurry image focus (prioritize sharpen/upscale enhancement)") }
        if signals.isHighAestheticPhoto { detectedHints.append("high-aesthetic composition photo (ideal for Dynamic Wallpaper .heic, 3D LUT .cube, Adobe Swatch .ase, or depth parallax)") }
        if let bcHint = signals.detectedBarcodePayloadHint { detectedHints.append("decoded QR/barcode preview: \(bcHint)") }
        if signals.isHapticFriendlyAudio { detectedHints.append("punchy percussive/sub-bass audio ideal for Apple CoreHaptics tactile pattern (.ahap)") }
        if signals.hasAHAPFile { detectedHints.append("Apple CoreHaptics .ahap pattern attached (\(signals.detectedAHAPEventCount) events)") }
        if signals.hasSQLiteFile {
            let tblHint = signals.detectedSQLitePrimaryTable.map { "'\($0)'" } ?? "tables"
            detectedHints.append("SQLite database attached (\(signals.detectedSQLiteTableCount) tables including \(tblHint), \(signals.detectedSQLiteTotalRows) rows; ideal for interactive HTML explorer, CSV, or JSON export)")
        }
        if signals.hasLRCFile { detectedHints.append("synced LRC lyrics attached (\(signals.detectedLRCLineCount) timed lines; ideal for Apple Music-style Liquid Glass lyric video .mp4)") }
        if signals.hasColorPaletteFile { detectedHints.append("color swatch palette attached (\(signals.detectedPaletteSwatchCount) swatches)") }
        if signals.hasCameraRAWFile {
            let cam = signals.detectedRAWCameraModel ?? "Camera RAW"
            detectedHints.append("\(cam) \(signals.detectedRAWBitDepth)-bit RAW sensor photo attached (ideal for CIRAWFilter Display P3 development, highlight recovery, or filmic warm grade)")
        }
        if signals.hasHDRGainMapPhoto { detectedHints.append("photo contains embedded Apple HDR Gain Map") }
        if signals.hasWalletPassFile {
            let org = signals.detectedWalletPassOrg ?? "Wallet pass"
            let sigState = signals.isWalletPassSigned ? "signed" : "draft"
            detectedHints.append("Apple Wallet .pkpass attached ('\(org)', \(sigState))")
        } else if signals.hasTicketOrBoardingPassSignal {
            detectedHints.append("ticket/boarding-pass/event cues detected (ideal for interactive Apple Wallet .pkpass bundle)")
        }
        if signals.hasMusicXMLFile {
            detectedHints.append("MusicXML sheet music attached (\(signals.detectedMusicXMLMeasures) measures; ideal for engraving inspection or key transposition)")
        }
        if signals.hasAnkiDeckFile {
            let name = signals.detectedAnkiDeckName ?? "Anki deck"
            detectedHints.append("Anki flashcard deck .apkg attached ('\(name)', \(signals.detectedAnkiCardCount) cards)")
        }
        if signals.hasDiffPatchFile {
            detectedHints.append("unified diff patch attached (+\(signals.detectedDiffAdditions) / -\(signals.detectedDiffDeletions) lines)")
        }
        if signals.hasPlistFile {
            detectedHints.append("Apple \(signals.detectedPlistIsBinary ? "Binary" : "XML") Property List (.plist) attached (ideal for JSON/XML conversion & tree inspection)")
        }
        if signals.hasStringCatalogFile {
            detectedHints.append("Xcode String Catalog .xcstrings attached (\(signals.detectedCatalogKeyCount) keys across \(signals.detectedCatalogLanguageCount) languages, \(signals.detectedCatalogMissingCount) missing translations)")
        }
        if signals.isLongExposureCandidateVideo || signals.hasMotionBurstImages {
            detectedHints.append("dynamic clip/burst ideal for Vision-stabilized Silky ND Long-Exposure, Neon Light Trails, or Stroboscopic Action Chrono-Sequence photo (.png)")
        }
        if signals.hasExcelXLSXFile {
            let t = signals.detectedXLSXTitle ?? "workbook"
            detectedHints.append("Excel .xlsx workbook attached ('\(t)', \(signals.detectedXLSXSheetCount) sheets, \(signals.detectedXLSXRowCount) rows)")
        }
        if signals.hasWordDOCXFile {
            let t = signals.detectedDOCXTitle ?? "document"
            detectedHints.append("Word .docx document attached ('\(t)', \(signals.detectedDOCXWordCount) words)")
        }
        if signals.hasEncryptedVaultFile {
            let orig = signals.detectedVaultOriginalName ?? "file"
            detectedHints.append("AES-256-GCM encrypted Studio vault .myvault attached (contains '\(orig)')")
        }
        if signals.hasInvisibleImageSeal {
            let auth = signals.detectedImageSealAuthor ?? "Studio"
            detectedHints.append("invisible SHA-256 provenance watermark seal detected (author: \(auth))")
        }
        if signals.hasCertificateFile {
            let cn = signals.detectedCertCommonName ?? "certificate"
            let st = signals.detectedCertStatus ?? "valid"
            detectedHints.append("X.509 SSL/TLS certificate attached ('\(cn)', status: \(st))")
        }
        if signals.hasJupyterNotebookFile {
            let t = signals.detectedNotebookTitle ?? "notebook"
            let k = signals.detectedNotebookKernel ?? "Python 3"
            detectedHints.append("Jupyter notebook .ipynb attached ('\(t)', \(k), \(signals.detectedNotebookCellCount) cells, \(signals.detectedNotebookPlotCount) plots)")
        }
        if signals.hasEmailEMLFile {
            let subj = signals.detectedEmailSubject ?? "email"
            detectedHints.append("RFC 5322 email .eml attached ('\(subj)', \(signals.detectedEmailAttachmentCount) attachment(s))")
        }
        if signals.hasComicCBZFile {
            let t = signals.detectedComicTitle ?? "comic"
            detectedHints.append("\(signals.detectedComicIsManga ? "RTL Manga" : "Comic") archive .cbz attached ('\(t)', \(signals.detectedComicPageCount) pages)")
        }
        if signals.hasMermaidFile {
            detectedHints.append("Mermaid diagram .mmd attached (\(signals.detectedMermaidNodeCount) nodes)")
        }
        if signals.hasStructuredConfigFile, let cfgExt = signals.detectedConfigExtension {
            detectedHints.append("\(cfgExt.uppercased()) configuration attached (ideal for JSON/YAML/TOML transcoding)")
        }
        if signals.hasPresentationPPTXFile {
            let t = signals.detectedPPTXTitle ?? "deck"
            detectedHints.append("PowerPoint .pptx attached ('\(t)', \(signals.detectedPPTXSlideCount) slides)")
        }
        if signals.hasChordProFile {
            let t = signals.detectedChordProTitle ?? "song"
            let k = signals.detectedChordProKey ?? "C"
            detectedHints.append("ChordPro lead sheet .cho attached ('\(t)', key of \(k))")
        }
        if signals.hasOPMLFile {
            let t = signals.detectedOPMLTitle ?? "outline"
            detectedHints.append("OPML 2.0 mind map attached ('\(t)', \(signals.detectedOPMLNodeCount) nodes)")
        }
        if signals.hasBibliographyFile {
            let fmt = signals.detectedBibFormat ?? "BibTeX"
            detectedHints.append("\(fmt) bibliography attached (\(signals.detectedBibEntryCount) references)")
        }
        if signals.hasHARTraceFile {
            detectedHints.append("HTTP Archive .har trace attached (\(signals.detectedHARRequestCount) requests, \(signals.detectedHARErrorCount) errors, \(signals.detectedHARSensitiveCount) sensitive auth headers)")
        }
        if signals.hasICCProfileFile {
            let name = signals.detectedICCProfileName ?? "profile"
            detectedHints.append("ICC color profile attached ('\(name)')")
        }
        if signals.hasLaTeXFile {
            let t = signals.detectedLaTeXTitle ?? "paper"
            detectedHints.append("LaTeX .tex document attached ('\(t)', \(signals.detectedLaTeXEquationCount) equations)")
        }
        if signals.hasRSSFeedFile {
            let t = signals.detectedRSSFeedTitle ?? "feed"
            detectedHints.append("\(signals.detectedRSSIsPodcast ? "Podcast RSS" : "RSS/Atom") feed attached ('\(t)', \(signals.detectedRSSItemCount) items)")
        }
        if let animal = signals.detectedAnimalSubject {
            detectedHints.append("Vision recognized pet/animal subject (\(animal); ideal for cutout sticker, studio portrait, or bokeh)")
        }
        if !signals.attachedExtensions.isEmpty { detectedHints.append("current formats: \(signals.attachedExtensions.joined(separator: ", "))") }
        if let lang = signals.detectedDocumentLanguage { detectedHints.append("document language: \(lang)") }
        if !detectedHints.isEmpty {
            summary += "\nSignals: " + detectedHints.joined(separator: ", ")
        }
        signals.richContextSummary = summary
        return signals
    }

    /// Ultra-fast 24x24 luminance probe to detect dark/underexposed photos without extra disk reads.
    private static func isLowLightThumbnail(_ cgImage: CGImage) -> Bool {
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
        ) else { return false }
        ctx.interpolationQuality = .low
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
        var lumSum: Double = 0
        var validCount = 0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            guard pixels[i + 3] >= 180 else { continue }
            let lum = (0.2126 * Double(pixels[i]) + 0.7152 * Double(pixels[i + 1]) + 0.0722 * Double(pixels[i + 2])) / 255.0
            lumSum += lum
            validCount += 1
        }
        guard validCount >= 64 else { return false }
        return (lumSum / Double(validCount)) < 0.28
    }

    private static func containsSensitivePII(in text: String) -> Bool {
        let sample = String(text.prefix(4_000))
        guard sample.count >= 8 else { return false }
        let types: NSTextCheckingResult.CheckingType = [.phoneNumber, .link]
        guard let detector = try? NSDataDetector(types: types.rawValue) else { return false }
        let range = NSRange(sample.startIndex..<sample.endIndex, in: sample)
        for match in detector.matches(in: sample, options: [], range: range) {
            if match.resultType == .phoneNumber { return true }
            if match.resultType == .link, match.url?.scheme?.lowercased() == "mailto" { return true }
        }
        return false
    }

    private static func containsDateOrSchedule(in text: String) -> Bool {
        let sample = String(text.prefix(3_000))
        guard sample.count >= 12 else { return false }
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return false }
        let range = NSRange(sample.startIndex..<sample.endIndex, in: sample)
        return detector.firstMatch(in: sample, options: [], range: range) != nil
    }

    private static func containsContactDetails(in text: String) -> Bool {
        let sample = String(text.prefix(3_000))
        guard sample.count >= 12 else { return false }
        let types: NSTextCheckingResult.CheckingType = [.phoneNumber, .link]
        guard let detector = try? NSDataDetector(types: types.rawValue) else { return false }
        let range = NSRange(sample.startIndex..<sample.endIndex, in: sample)
        var hasPhone = false
        var hasEmail = false
        for match in detector.matches(in: sample, options: [], range: range) {
            if match.resultType == .phoneNumber { hasPhone = true }
            if match.resultType == .link, match.url?.scheme?.lowercased() == "mailto" { hasEmail = true }
            if hasPhone && hasEmail { return true }
        }
        return false
    }

    private static func containsMeetingTranscriptPattern(in text: String) -> Bool {
        let sample = String(text.prefix(3_500)).lowercased()
        guard sample.count >= 40 else { return false }
        let markers = [
            "action item", "next step", "todo", "to-do", "follow up", "follow-up", "sprint", "blocker", "milestone", "owner:", "decision:",
            "할 일", "액션 아이템", "회의록", "결정 사항", "담당자", "일정", "이슈", "블로커",
            "アクション", "議事録", "決定事項", "待办", "行动项", "會議記錄", "待辦"
        ]
        var hits = 0
        for m in markers where sample.contains(m) {
            hits += 1
            if hits >= 2 { return true }
        }
        // Detect speaker turn patterns like "[00:12]" or "- [ ]" checklists
        if sample.contains("- [ ]") || sample.contains("- [x]") { return true }
        if let rx = try? NSRegularExpression(pattern: #"(\[\d{1,2}:\d{2}\]|^[a-z가-힣]{1,12}\s*:)"#, options: [.anchorsMatchLines]),
           rx.matches(in: sample, range: NSRange(location: 0, length: (sample as NSString).length)).count >= 3 {
            return true
        }
        return false
    }

    private static func detectDominantLanguageCode(from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 20 else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(trimmed.prefix(800)))
        guard let lang = recognizer.dominantLanguage, lang != .undetermined else { return nil }
        return lang.rawValue
    }

    /// Runs a fast 100% on-device privacy & metadata exposure audit across photos, PDFs, and text documents
    /// using Vision, ImageIO, PDFKit, and NSDataDetector.
    static func auditPrivacyExposure(for urls: [URL]) async -> (report: String, riskCount: Int) {
        let signals = await probe(urls: urls)
        var findings: [String] = []
        if signals.hasActualGPS {
            findings.append(String(localized: "• GPS Location Coordinates: Embedded in photo EXIF metadata (recommend scrubbing GPS & EXIF)."))
        } else if signals.hasImageWithGPSOrEXIF {
            findings.append(String(localized: "• Camera EXIF Metadata: Device model, lens, and capture timestamp present."))
        }
        if signals.hasFacesInImage {
            findings.append(String(localized: "• Human Faces Detected: Vision identified visible face(s) (recommend Privacy Shield mosaic)."))
        }
        if signals.hasSensitivePIIInDocument {
            findings.append(String(localized: "• Personal Contact Info: Emails or phone numbers detected in document text (recommend Redact Personal Info)."))
        }
        if signals.hasTextInImage {
            findings.append(String(localized: "• Readable Text in Image: Visible text may include names, addresses, or license plates."))
        }
        if signals.hasLockedPDF {
            findings.append(String(localized: "• Encrypted PDF: Password protection is active."))
        }
        if findings.isEmpty {
            return (String(localized: "No obvious GPS coordinates, visible faces, or personal contact details were detected in the attached file(s)."), 0)
        }
        let header = String(localized: "On-Device Privacy Audit (\(findings.count) finding(s)):")
        return (header + "\n" + findings.joined(separator: "\n"), findings.count)
    }
}

// MARK: - Fast Parallel Workspace File Context Prober (Codex-Style Pre-Execution Inspection)

nonisolated enum StudioFileContextProber {
    /// Produces a compact, token-budgeted 1-line-per-file metadata summary for up to 6 files
    /// so on-device Apple Intelligence knows exact durations, resolutions, codecs, PDF page counts,
    /// and CSV/JSON/text headers before selecting or chaining tools.
    static func buildRichContext(for files: [IntentFile]) async -> String {
        guard !files.isEmpty else { return "none" }
        let sample = Array(files.prefix(6))

        let lines = await withTaskGroup(of: (Int, String).self) { group in
            for (index, file) in sample.enumerated() {
                group.addTask {
                    let spec = await describeSingleFile(file)
                    return (index, spec)
                }
            }
            var collected: [(Int, String)] = []
            for await item in group {
                collected.append(item)
            }
            return collected.sorted { $0.0 < $1.0 }.map(\.1)
        }

        if files.count > 6 {
            return lines.joined(separator: "\n") + "\n…and \(files.count - 6) more file(s)."
        }
        return lines.joined(separator: "\n")
    }

    private static func describeSingleFile(_ file: IntentFile) async -> String {
        var parts: [String] = [file.filename]

        guard let url = file.fileURL else {
            if let type = file.type?.preferredFilenameExtension {
                parts.append(type.uppercased())
            }
            return "- " + parts.joined(separator: " | ")
        }

        let sizeBytes: Int64? = SecurityScopedResourceAccess.withAccess(to: url) {
            (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
        }
        if let sizeBytes, sizeBytes > 0 {
            parts.append(ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file))
        }

        let ext = url.pathExtension.lowercased()

        // PDF metadata (page count, lock status, outline/TOC, scanned page hint)
        if ext == "pdf" {
            let pdfInfo: String? = SecurityScopedResourceAccess.withAccess(to: url) {
                guard let doc = PDFDocument(url: url) else { return nil }
                var tags: [String] = ["\(doc.pageCount) pages"]
                if doc.isLocked {
                    tags.append("locked")
                } else {
                    if let root = doc.outlineRoot, root.numberOfChildren > 0 {
                        tags.append("hasTOC")
                    }
                    let firstPageText = (doc.page(at: 0)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if doc.pageCount > 0 && firstPageText.count < 12 {
                        tags.append("scanned/OCR")
                    }
                }
                return tags.joined(separator: ", ")
            }
            if let pdfInfo { parts.append(pdfInfo) }
            return "- " + parts.joined(separator: " | ")
        }

        // Text / CSV / JSON / SRT / Markdown schema preview (UTF-8 / UTF-16 / CP949 / EUC-KR aware)
        if StudioWorkspaceModel.isTextDocumentURL(url) {
            let textInfo: String? = SecurityScopedResourceAccess.withAccess(to: url) {
                guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
                if ext == "json", data.count <= 2_000_000,
                   let obj = try? JSONSerialization.jsonObject(with: data) {
                    if let dict = obj as? [String: Any] {
                        let keys = dict.keys.sorted().prefix(6).joined(separator: ", ")
                        return "JSON object (\(dict.count) keys: \(keys))"
                    }
                    if let arr = obj as? [Any] {
                        if let firstObj = arr.first as? [String: Any] {
                            let keys = firstObj.keys.sorted().prefix(6).joined(separator: ", ")
                            return "JSON array (\(arr.count) items, keys: \(keys))"
                        }
                        return "JSON array (\(arr.count) items)"
                    }
                }
                let sampleData = data.count > 65_536 ? data.prefix(65_536) : data
                let content = StudioAdvancedEngines.decodeTextData(sampleData)
                let allLines = content.split(whereSeparator: \.isNewline)
                let firstLine = allLines.first.map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
                let preview = firstLine.count > 90 ? String(firstLine.prefix(90)) + "…" : firstLine
                let lineLabel = data.count > 65_536 ? "\(allLines.count)+ lines" : "\(allLines.count) lines"
                if ext == "csv", !preview.isEmpty {
                    return "CSV (\(lineLabel), cols: \(preview))"
                }
                return lineLabel + (preview.isEmpty ? "" : ", head: \"\(preview)\"")
            }
            if let textInfo { parts.append(textInfo) }
            return "- " + parts.joined(separator: " | ")
        }

        // ZIP archive preview (zero-copy Central Directory scan, no decompression)
        if ext == "zip" {
            let zipSummary: String? = SecurityScopedResourceAccess.withAccess(to: url) {
                guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
                let names = scanZIPFilenames(from: data, limit: 8)
                guard !names.isEmpty else { return "ZIP archive" }
                let preview = names.prefix(5).joined(separator: ", ")
                let suffix = names.count > 5 ? ", …" : ""
                return "ZIP archive (\(names.count)+ entries: \(preview)\(suffix))"
            }
            if let zipSummary { parts.append(zipSummary) }
            return "- " + parts.joined(separator: " | ")
        }

        // Media metadata (video / audio / image) via existing cached loader
        if ContentViewModelSupport.isVideoInputURL(url)
            || ContentViewModelSupport.isAudioInputURL(url)
            || ContentViewModelSupport.isImageInputURL(url) {
            let meta = await FileRowMetadataLoader.loadSourceMetadata(for: url)
            if let dims = meta.dimensionsText { parts.append(dims) }
            if let dur = meta.durationSeconds, dur > 0 {
                parts.append(String(format: "%.1fs", dur))
            }
            if let fps = meta.nominalFrameRate, fps > 0 {
                parts.append("\(Int(fps.rounded()))fps")
            }
            if let vc = meta.videoCodec { parts.append(vc.uppercased()) }
            if meta.videoIsHDR == true { parts.append("HDR") }
            if meta.imageHasAlpha == true || meta.videoHasAlpha == true { parts.append("Alpha") }
            if let ac = meta.audioCodec { parts.append("audio:\(ac.uppercased())") }
            if ContentViewModelSupport.isImageInputURL(url) {
                let hasGPS: Bool = SecurityScopedResourceAccess.withAccess(to: url) {
                    guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
                          let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
                        return false
                    }
                    return props[kCGImagePropertyGPSDictionary] != nil
                }
                if hasGPS { parts.append("hasGPS") }
            }
        }

        return "- " + parts.joined(separator: " | ")
    }

    private static func scanZIPFilenames(from data: Data, limit: Int) -> [String] {
        StudioZIPCentralDirectoryParser
            .parseEntries(from: data, maxEntries: limit)
            .map { URL(filePath: $0.name).lastPathComponent }
    }
}

// MARK: - Unified Cross-Platform ZIP Central Directory Parser (Zero-Copy, macOS Finder + iOS Files + Streaming ZIPs)

nonisolated enum StudioZIPCentralDirectoryParser {
    struct Entry: Sendable {
        let name: String
        let method: Int
        let compressedSize: Int
        let uncompressedSize: Int
        let dataOffset: Int
    }

    static func parseEntries(from data: Data, maxEntries: Int = 200) -> [Entry] {
        let totalLen = data.count
        guard totalLen >= 22 else { return [] }

        return data.withUnsafeBytes { rawBuffer -> [Entry] in
            let bytes = rawBuffer.bindMemory(to: UInt8.self)
            guard bytes.count == totalLen else { return [] }

            func readUInt16(_ idx: Int) -> Int {
                Int(bytes[idx]) | (Int(bytes[idx + 1]) << 8)
            }
            func readUInt32(_ idx: Int) -> Int {
                Int(bytes[idx])
                    | (Int(bytes[idx + 1]) << 8)
                    | (Int(bytes[idx + 2]) << 16)
                    | (Int(bytes[idx + 3]) << 24)
            }
            func readUTF8String(_ start: Int, _ length: Int) -> String {
                guard length > 0, start >= 0, start + length <= totalLen else { return "" }
                return String(decoding: bytes[start..<(start + length)], as: UTF8.self)
            }

            // 1. Locate End of Central Directory (EOCD: 0x06054b50) scanning backward from end (max 64KB comment)
            let minSearch = max(0, totalLen - 65_557)
            var eocdOffset: Int?
            var cursor = totalLen - 22
            while cursor >= minSearch {
                if bytes[cursor] == 0x50, bytes[cursor + 1] == 0x4B,
                   bytes[cursor + 2] == 0x05, bytes[cursor + 3] == 0x06 {
                    eocdOffset = cursor
                    break
                }
                cursor -= 1
            }

            if let eocd = eocdOffset {
                let cdSize = readUInt32(eocd + 12)
                let cdOffset = readUInt32(eocd + 16)
                if cdOffset >= 0, cdSize > 0, cdOffset + cdSize <= totalLen {
                    var entries: [Entry] = []
                    var pos = cdOffset
                    let cdEnd = cdOffset + cdSize

                    while pos + 46 <= cdEnd && entries.count < maxEntries {
                        guard bytes[pos] == 0x50, bytes[pos + 1] == 0x4B,
                              bytes[pos + 2] == 0x01, bytes[pos + 3] == 0x02 else {
                            break
                        }
                        let method = readUInt16(pos + 10)
                        let compressedSize = readUInt32(pos + 20)
                        let uncompressedSize = readUInt32(pos + 24)
                        let nameLen = readUInt16(pos + 28)
                        let extraLen = readUInt16(pos + 30)
                        let commentLen = readUInt16(pos + 32)
                        let localHeaderOffset = readUInt32(pos + 42)

                        let nameStart = pos + 46
                        let nextPos = nameStart + nameLen + extraLen + commentLen
                        guard nextPos <= cdEnd else { break }

                        let entryName = readUTF8String(nameStart, nameLen)
                        let leaf = URL(filePath: entryName).lastPathComponent
                        let isSkippable = entryName.hasSuffix("/")
                            || entryName.contains("__MACOSX/")
                            || leaf.isEmpty
                            || leaf.hasPrefix(".")

                        if !isSkippable,
                           localHeaderOffset >= 0,
                           localHeaderOffset + 30 <= totalLen,
                           bytes[localHeaderOffset] == 0x50, bytes[localHeaderOffset + 1] == 0x4B,
                           bytes[localHeaderOffset + 2] == 0x03, bytes[localHeaderOffset + 3] == 0x04 {
                            let localNameLen = readUInt16(localHeaderOffset + 26)
                            let localExtraLen = readUInt16(localHeaderOffset + 28)
                            let dataOffset = localHeaderOffset + 30 + localNameLen + localExtraLen
                            if dataOffset <= totalLen && compressedSize >= 0 && dataOffset + compressedSize <= totalLen {
                                entries.append(
                                    Entry(
                                        name: entryName,
                                        method: method,
                                        compressedSize: compressedSize,
                                        uncompressedSize: uncompressedSize,
                                        dataOffset: dataOffset
                                    )
                                )
                            }
                        }

                        pos = nextPos
                    }

                    if !entries.isEmpty {
                        return entries
                    }
                }
            }

            // 2. Fallback: local file header scan for simple non-descriptor archives
            var fallbackEntries: [Entry] = []
            var offset = 0
            while offset + 30 <= totalLen && fallbackEntries.count < maxEntries {
                guard bytes[offset] == 0x50, bytes[offset + 1] == 0x4B,
                      bytes[offset + 2] == 0x03, bytes[offset + 3] == 0x04 else {
                    break
                }
                let flags = readUInt16(offset + 6)
                let method = readUInt16(offset + 8)
                let compressedSize = readUInt32(offset + 18)
                let uncompressedSize = readUInt32(offset + 22)
                let nameLen = readUInt16(offset + 26)
                let extraLen = readUInt16(offset + 28)
                let nameStart = offset + 30
                let dataStart = nameStart + nameLen + extraLen
                guard (flags & 0x08) == 0, compressedSize >= 0, dataStart + compressedSize <= totalLen else {
                    break
                }
                let entryName = readUTF8String(nameStart, nameLen)
                let leaf = URL(filePath: entryName).lastPathComponent
                if !entryName.hasSuffix("/"), !entryName.contains("__MACOSX/"), !leaf.isEmpty, !leaf.hasPrefix(".") {
                    fallbackEntries.append(
                        Entry(
                            name: entryName,
                            method: method,
                            compressedSize: compressedSize,
                            uncompressedSize: uncompressedSize,
                            dataOffset: dataStart
                        )
                    )
                }
                offset = dataStart + compressedSize
            }
            return fallbackEntries
        }
    }
}

