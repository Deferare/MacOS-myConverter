import Accelerate
import AppIntents
import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

// MARK: - OS 26/27 Apple ImageIO HDR Gain Map & Computational Photography Auxiliary Map Engine

nonisolated enum StudioImageIOAppleEngines {
    struct AuxiliaryExtractionResult: Sendable {
        let outputs: [StudioOutputFile]
        let reportText: String
        let mapCount: Int
    }

    struct HDRGainMapConversionResult: Sendable {
        let output: StudioOutputFile
        let hadGainMap: Bool
        let detailLabel: String
    }

    // MARK: - 1. Extract Embedded ImageIO Auxiliary Maps (Depth, Disparity, Portrait Matte, Semantic Mattes, HDR/ISO Gain Map)

    static func extractPhotoAuxiliaryMaps(
        _ files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> AuxiliaryExtractionResult {
        guard !files.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile(String(localized: "an image file"))
        }
        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext(options: [.useSoftwareRenderer: false])

        var auxCatalog: [(key: CFString, slug: String, label: String)] = [
            (kCGImageAuxiliaryDataTypeDepth, "depth_map", "Depth Map"),
            (kCGImageAuxiliaryDataTypeDisparity, "disparity_map", "Disparity Map"),
            (kCGImageAuxiliaryDataTypePortraitEffectsMatte, "portrait_matte", "Portrait Effects Matte"),
            (kCGImageAuxiliaryDataTypeHDRGainMap, "hdr_gain_map", "Apple HDR Gain Map"),
            (kCGImageAuxiliaryDataTypeSemanticSegmentationHairMatte, "hair_matte", "Semantic Hair Matte"),
            (kCGImageAuxiliaryDataTypeSemanticSegmentationSkinMatte, "skin_matte", "Semantic Skin Matte"),
            (kCGImageAuxiliaryDataTypeSemanticSegmentationSkyMatte, "sky_matte", "Semantic Sky Matte"),
            (kCGImageAuxiliaryDataTypeSemanticSegmentationTeethMatte, "teeth_matte", "Semantic Teeth Matte"),
            (kCGImageAuxiliaryDataTypeSemanticSegmentationGlassesMatte, "glasses_matte", "Semantic Glasses Matte")
        ]
        if #available(macOS 15.0, iOS 18.0, *) {
            auxCatalog.insert((kCGImageAuxiliaryDataTypeISOGainMap, "iso_gain_map", "ISO 21496-1 HDR Gain Map"), at: 3)
        }

        var outputs: [StudioOutputFile] = []
        var reportLines: [String] = []

        for (fileIndex, file) in files.enumerated() {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "heic")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let stem = safeStem(from: file.filename, fallback: "photo")
            var foundForFile: [String] = []

            try SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let imageSource = CGImageSourceCreateWithURL(src.url as CFURL, nil) else {
                    throw StudioAdvancedEngineError.imageProcessingFailed
                }

                for entry in auxCatalog {
                    try Task.checkCancellation()
                    guard let auxInfo = CGImageSourceCopyAuxiliaryDataInfoAtIndex(imageSource, 0, entry.key) as? [CFString: Any],
                          let pixelData = auxInfo[kCGImageAuxiliaryDataInfoData] as? Data,
                          let desc = auxInfo[kCGImageAuxiliaryDataInfoDataDescription] as? [CFString: Any],
                          let width = desc[kCGImagePropertyWidth] as? Int,
                          let height = desc[kCGImagePropertyHeight] as? Int,
                          let bytesPerRow = desc[kCGImagePropertyBytesPerRow] as? Int,
                          let pixelFormatNum = desc[kCGImagePropertyPixelFormat] as? NSNumber,
                          width > 0, height > 0 else {
                        continue
                    }

                    let pixelFormat = OSType(pixelFormatNum.uint32Value)
                    let ciAux = makeAuxiliaryCIImage(
                        pixelData: pixelData,
                        width: width,
                        height: height,
                        bytesPerRow: bytesPerRow,
                        pixelFormat: pixelFormat
                    )
                    guard let renderedCI = ciAux,
                          let cgOut = ciContext.createCGImage(renderedCI, from: renderedCI.extent) else {
                        continue
                    }

                    let destURL = outputDir.appending(
                        path: "\(stem)_\(entry.slug)_\(UUID().uuidString.prefix(6)).png",
                        directoryHint: .notDirectory
                    )
                    try writeCGImage(cgOut, to: destURL, utType: UTType.png.identifier as CFString)
                    outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_\(entry.slug).png"))
                    foundForFile.append("- **\(entry.label)**: \(width)×\(height) px")
                }
            }

            if foundForFile.isEmpty {
                reportLines.append("### \(file.filename)\n- No embedded ImageIO auxiliary maps (Depth, Portrait Matte, Semantic Mattes, or HDR Gain Map) were found in this image.")
            } else {
                reportLines.append("### \(file.filename)\n" + foundForFile.joined(separator: "\n"))
            }
            onSubProgress?(Double(fileIndex + 1) / Double(max(1, files.count)))
        }

        return AuxiliaryExtractionResult(
            outputs: outputs,
            reportText: reportLines.joined(separator: "\n\n"),
            mapCount: outputs.count
        )
    }

    // MARK: - 2. OS 26/27 ImageIO HDR Gain Map / SDR-HDR Still Converter

    static func convertHDRGainMapPhoto(
        _ file: IntentFile,
        mode: String = "sdr",
        outputFormat: String = "heic",
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> HDRGainMapConversionResult {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "heic")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "photo")
        let normalizedMode = mode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let wantHDR = normalizedMode == "hdr" || normalizedMode == "preservehdr" || normalizedMode == "gainmap"
        let cleanExt: String = {
            switch outputFormat.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "jpg", "jpeg": return "jpg"
            case "png": return "png"
            case "avif": return "avif"
            default: return "heic"
            }
        }()
        let destUTType: CFString = {
            switch cleanExt {
            case "jpg": return UTType.jpeg.identifier as CFString
            case "png": return UTType.png.identifier as CFString
            case "avif": return "public.avif" as CFString
            default: return UTType.heic.identifier as CFString
            }
        }()

        let modeTag = wantHDR ? "hdr" : "sdr"
        let destURL = outputDir.appending(
            path: "\(stem)_\(modeTag)_\(UUID().uuidString.prefix(6)).\(cleanExt)",
            directoryHint: .notDirectory
        )

        var sourceHadGainMap = false
        var pixelDims = ""

        try SecurityScopedResourceAccess.withAccess(to: src.url) {
            guard let imageSource = CGImageSourceCreateWithURL(src.url as CFURL, nil) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }

            let hasAppleGain = CGImageSourceCopyAuxiliaryDataInfoAtIndex(imageSource, 0, kCGImageAuxiliaryDataTypeHDRGainMap) != nil
            var hasISOGain = false
            if #available(macOS 15.0, iOS 18.0, *) {
                hasISOGain = CGImageSourceCopyAuxiliaryDataInfoAtIndex(imageSource, 0, kCGImageAuxiliaryDataTypeISOGainMap) != nil
            }
            sourceHadGainMap = hasAppleGain || hasISOGain
            onSubProgress?(0.35)

            var decodeOptions: [CFString: Any] = [
                kCGImageSourceShouldCache: true
            ]
            if #available(macOS 15.0, iOS 18.0, *) {
                decodeOptions[kCGImageSourceDecodeRequest] = wantHDR
                    ? kCGImageSourceDecodeToHDR
                    : kCGImageSourceDecodeToSDR
            }

            guard let cgImage = CGImageSourceCreateImageAtIndex(imageSource, 0, decodeOptions as CFDictionary) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            pixelDims = "\(cgImage.width)×\(cgImage.height)"

            let sourceProps = (CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any]) ?? [:]
            var destProps: [CFString: Any] = [
                kCGImageDestinationLossyCompressionQuality: 0.92
            ]
            if let orientation = sourceProps[kCGImagePropertyOrientation] {
                destProps[kCGImagePropertyOrientation] = orientation
            }
            if #available(macOS 15.0, iOS 18.0, *) {
                destProps[kCGImageDestinationPreserveGainMap] = wantHDR
            }

            guard let destination = CGImageDestinationCreateWithURL(destURL as CFURL, destUTType, 1, nil) else {
                throw StudioAdvancedEngineError.exportFailed
            }

            if wantHDR && sourceHadGainMap {
                CGImageDestinationAddImageFromSource(destination, imageSource, 0, destProps as CFDictionary)
            } else {
                // For SDR tone-mapping, render through Display P3 / sRGB CoreImage if HDR headroom is present
                let ciContext = CIContext(options: [.useSoftwareRenderer: false])
                let ciImg = CIImage(cgImage: cgImage)
                let colorSpace = CGColorSpace(name: wantHDR ? CGColorSpace.displayP3 : CGColorSpace.sRGB)
                    ?? CGColorSpaceCreateDeviceRGB()
                if let finalCG = ciContext.createCGImage(ciImg, from: ciImg.extent, format: .RGBA8, colorSpace: colorSpace) {
                    CGImageDestinationAddImage(destination, finalCG, destProps as CFDictionary)
                } else {
                    CGImageDestinationAddImage(destination, cgImage, destProps as CFDictionary)
                }
            }

            guard CGImageDestinationFinalize(destination) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            onSubProgress?(1.0)
        }

        let detail = wantHDR
            ? "ImageIO HDR Gain Map \(cleanExt.uppercased()) (\(pixelDims))"
            : "ImageIO Tone-Mapped SDR \(cleanExt.uppercased()) (\(pixelDims))"
        return HDRGainMapConversionResult(
            output: makeOutputFile(url: destURL, filename: "\(stem)_\(modeTag).\(cleanExt)"),
            hadGainMap: sourceHadGainMap,
            detailLabel: detail
        )
    }

    // MARK: - 3. Apple ImageIO 100% Lossless Photo EXIF / IPTC / GPS Metadata Editor

    struct LosslessMetadataEditResult: Sendable {
        let outputs: [StudioOutputFile]
        let updatedFieldsSummary: String
    }

    static func editPhotoMetadataLossless(
        _ files: [IntentFile],
        metadataSpec: String,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> LosslessMetadataEditResult {
        guard !files.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile(String(localized: "an image file"))
        }
        let outputDir = try studioOutputDirectory()

        // Parse semicolon-separated key=value pairs (e.g. "copyright=© 2026 Studio; artist=Kim; caption=Seoul; keywords=travel,night; gps=37.5665,126.9780")
        var parsed: [String: String] = [:]
        let rawSpec = metadataSpec.trimmingCharacters(in: .whitespacesAndNewlines)
        if rawSpec.contains("=") {
            for segment in rawSpec.split(separator: ";") {
                let kv = segment.split(separator: "=", maxSplits: 1)
                if kv.count == 2 {
                    let k = kv[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    let v = kv[1].trimmingCharacters(in: .whitespacesAndNewlines)
                    if !k.isEmpty && !v.isEmpty {
                        parsed[k] = v
                    }
                }
            }
        } else if !rawSpec.isEmpty {
            parsed["copyright"] = rawSpec
        }

        let copyright = parsed["copyright"] ?? parsed["©"]
        let artist = parsed["artist"] ?? parsed["author"] ?? parsed["creator"]
        let caption = parsed["caption"] ?? parsed["description"] ?? parsed["comment"]
        let keywordsRaw = parsed["keywords"] ?? parsed["tags"]
        let gpsRaw = parsed["gps"] ?? parsed["location"]

        var tiffDict: [CFString: Any] = [:]
        var iptcDict: [CFString: Any] = [:]
        var exifDict: [CFString: Any] = [:]
        var gpsDict: [CFString: Any] = [:]
        var appliedLabels: [String] = []

        if let copyright, !copyright.isEmpty {
            tiffDict[kCGImagePropertyTIFFCopyright] = copyright
            iptcDict[kCGImagePropertyIPTCCopyrightNotice] = copyright
            appliedLabels.append("Copyright")
        }
        if let artist, !artist.isEmpty {
            tiffDict[kCGImagePropertyTIFFArtist] = artist
            iptcDict[kCGImagePropertyIPTCByline] = artist
            appliedLabels.append("Artist")
        }
        if let caption, !caption.isEmpty {
            tiffDict[kCGImagePropertyTIFFImageDescription] = caption
            iptcDict[kCGImagePropertyIPTCCaptionAbstract] = caption
            exifDict[kCGImagePropertyExifUserComment] = caption
            appliedLabels.append("Caption")
        }
        if let keywordsRaw, !keywordsRaw.isEmpty {
            let keywordList = keywordsRaw
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if !keywordList.isEmpty {
                iptcDict[kCGImagePropertyIPTCKeywords] = keywordList
                appliedLabels.append("Keywords (\(keywordList.count))")
            }
        }
        if let gpsRaw, !gpsRaw.isEmpty {
            let coords = gpsRaw.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            if coords.count >= 2 {
                let lat = coords[0]
                let lon = coords[1]
                gpsDict[kCGImagePropertyGPSLatitude] = abs(lat)
                gpsDict[kCGImagePropertyGPSLatitudeRef] = lat >= 0 ? "N" : "S"
                gpsDict[kCGImagePropertyGPSLongitude] = abs(lon)
                gpsDict[kCGImagePropertyGPSLongitudeRef] = lon >= 0 ? "E" : "W"
                appliedLabels.append("GPS")
            }
        }

        if appliedLabels.isEmpty {
            tiffDict[kCGImagePropertyTIFFSoftware] = "MyConverter Studio"
            appliedLabels.append("Software")
        }

        var copyOptions: [CFString: Any] = [
            kCGImageDestinationMergeMetadata: true
        ]
        if !tiffDict.isEmpty { copyOptions[kCGImagePropertyTIFFDictionary] = tiffDict }
        if !iptcDict.isEmpty { copyOptions[kCGImagePropertyIPTCDictionary] = iptcDict }
        if !exifDict.isEmpty { copyOptions[kCGImagePropertyExifDictionary] = exifDict }
        if !gpsDict.isEmpty { copyOptions[kCGImagePropertyGPSDictionary] = gpsDict }

        var outputs: [StudioOutputFile] = []
        for (index, file) in files.enumerated() {
            try Task.checkCancellation()
            let ext = URL(filePath: file.filename).pathExtension.lowercased()
            let fallbackExt = ext.isEmpty ? "jpg" : ext
            let src = try materialize(file, fallbackExtension: fallbackExt)
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let stem = safeStem(from: file.filename, fallback: "photo")
            let destURL = outputDir.appending(
                path: "\(stem)_meta_\(UUID().uuidString.prefix(6)).\(fallbackExt)",
                directoryHint: .notDirectory
            )

            try SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let imageSource = CGImageSourceCreateWithURL(src.url as CFURL, nil),
                      let sourceType = CGImageSourceGetType(imageSource),
                      let destination = CGImageDestinationCreateWithURL(destURL as CFURL, sourceType, 1, nil) else {
                    throw StudioAdvancedEngineError.imageProcessingFailed
                }

                var cfError: Unmanaged<CFError>?
                let ok = CGImageDestinationCopyImageSource(
                    destination,
                    imageSource,
                    copyOptions as CFDictionary,
                    &cfError
                )
                if !ok {
                    // Fallback to standard ImageIO add-from-source when container doesn't support in-place lossless copy
                    guard let fallbackDest = CGImageDestinationCreateWithURL(destURL as CFURL, sourceType, 1, nil) else {
                        throw StudioAdvancedEngineError.exportFailed
                    }
                    CGImageDestinationAddImageFromSource(fallbackDest, imageSource, 0, copyOptions as CFDictionary)
                    guard CGImageDestinationFinalize(fallbackDest) else {
                        throw StudioAdvancedEngineError.exportFailed
                    }
                }
            }
            outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_meta.\(fallbackExt)"))
            onSubProgress?(Double(index + 1) / Double(max(1, files.count)))
        }

        return LosslessMetadataEditResult(
            outputs: outputs,
            updatedFieldsSummary: appliedLabels.joined(separator: ", ")
        )
    }

    // MARK: - 4. Apple ImageIO Native Animated WebP & APNG Creator (24-bit Color + Alpha)

    static func createAnimatedWebPOrAPNG(
        _ files: [IntentFile],
        format: String = "webp",
        frameDelaySeconds: Double = 0.25,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> StudioOutputFile {
        guard files.count >= 2 else {
            throw StudioAdvancedEngineError.needsAtLeastTwoImages
        }
        let outputDir = try studioOutputDirectory()
        let delay = max(0.04, min(frameDelaySeconds, 5.0))
        let isAPNG = format.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "apng"
            || format.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "png"

        let ciContext = CIContext(options: [.useSoftwareRenderer: false])
        var loadedFrames: [CGImage] = []
        var canvasW = 0
        var canvasH = 0

        for (index, file) in files.enumerated() {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let cgFrame: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let imageSource = CGImageSourceCreateWithURL(src.url as CFURL, nil) else { return nil }
                let opts: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1280
                ]
                return CGImageSourceCreateThumbnailAtIndex(imageSource, 0, opts as CFDictionary)
                    ?? CGImageSourceCreateImageAtIndex(imageSource, 0, nil)
            }
            if let cgFrame {
                if canvasW == 0 {
                    canvasW = cgFrame.width
                    canvasH = cgFrame.height
                    loadedFrames.append(cgFrame)
                } else if cgFrame.width == canvasW && cgFrame.height == canvasH {
                    loadedFrames.append(cgFrame)
                } else {
                    let ci = CIImage(cgImage: cgFrame)
                    let sx = CGFloat(canvasW) / max(1, ci.extent.width)
                    let sy = CGFloat(canvasH) / max(1, ci.extent.height)
                    let scale = min(sx, sy)
                    let scaled = ci.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                    let dx = (CGFloat(canvasW) - scaled.extent.width) * 0.5 - scaled.extent.origin.x
                    let dy = (CGFloat(canvasH) - scaled.extent.height) * 0.5 - scaled.extent.origin.y
                    let centered = scaled.transformed(by: CGAffineTransform(translationX: dx, y: dy))
                    let canvasRect = CGRect(x: 0, y: 0, width: canvasW, height: canvasH)
                    if let normalized = ciContext.createCGImage(centered, from: canvasRect) {
                        loadedFrames.append(normalized)
                    }
                }
            }
            onSubProgress?(0.5 * Double(index + 1) / Double(max(1, files.count)))
        }

        guard loadedFrames.count >= 2 else {
            throw StudioAdvancedEngineError.needsAtLeastTwoImages
        }

        let baseStem = safeStem(from: files[0].filename, fallback: "animation")
        let apngURL = outputDir.appending(
            path: "\(baseStem)_animated_\(UUID().uuidString.prefix(6)).png",
            directoryHint: .notDirectory
        )

        if !isAPNG {
            let webpURL = outputDir.appending(
                path: "\(baseStem)_animated_\(UUID().uuidString.prefix(6)).webp",
                directoryHint: .notDirectory
            )
            if let webpDest = CGImageDestinationCreateWithURL(
                webpURL as CFURL,
                UTType.webP.identifier as CFString,
                loadedFrames.count,
                nil
            ) {
                let fileProps: [CFString: Any] = [
                    kCGImagePropertyWebPDictionary: [
                        kCGImagePropertyWebPLoopCount: 0
                    ]
                ]
                CGImageDestinationSetProperties(webpDest, fileProps as CFDictionary)
                let frameProps: [CFString: Any] = [
                    kCGImagePropertyWebPDictionary: [
                        kCGImagePropertyWebPDelayTime: delay,
                        kCGImagePropertyWebPUnclampedDelayTime: delay
                    ],
                    kCGImageDestinationLossyCompressionQuality: 0.88
                ]
                for (i, frame) in loadedFrames.enumerated() {
                    CGImageDestinationAddImage(webpDest, frame, frameProps as CFDictionary)
                    onSubProgress?(0.5 + 0.5 * Double(i + 1) / Double(loadedFrames.count))
                }
                if CGImageDestinationFinalize(webpDest) {
                    return makeOutputFile(url: webpURL, filename: "\(baseStem)_animated.webp")
                }
            }
        }

        // Native Apple ImageIO APNG (24-bit full color + alpha)
        guard let pngDest = CGImageDestinationCreateWithURL(
            apngURL as CFURL,
            UTType.png.identifier as CFString,
            loadedFrames.count,
            nil
        ) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        let pngFileProps: [CFString: Any] = [
            kCGImagePropertyPNGDictionary: [
                kCGImagePropertyAPNGLoopCount: 0
            ]
        ]
        CGImageDestinationSetProperties(pngDest, pngFileProps as CFDictionary)
        let pngFrameProps: [CFString: Any] = [
            kCGImagePropertyPNGDictionary: [
                kCGImagePropertyAPNGDelayTime: delay,
                kCGImagePropertyAPNGUnclampedDelayTime: delay
            ]
        ]
        for (i, frame) in loadedFrames.enumerated() {
            CGImageDestinationAddImage(pngDest, frame, pngFrameProps as CFDictionary)
            onSubProgress?(0.5 + 0.4 * Double(i + 1) / Double(loadedFrames.count))
        }
        guard CGImageDestinationFinalize(pngDest) else {
            throw StudioAdvancedEngineError.exportFailed
        }

        if isAPNG {
            onSubProgress?(1.0)
            return makeOutputFile(url: apngURL, filename: "\(baseStem)_animated.png")
        }

        // Fallback: transcode lossless APNG to Animated WebP via FFmpeg libwebp
        let apngIntent = IntentFile(fileURL: apngURL, filename: "\(baseStem)_animated.png", type: .png)
        let req = StudioCustomFFmpegRequest(
            outputExtension: "webp",
            quality: 85,
            preserveAlpha: true
        )
        let converted = try await StudioAdvancedEngines.runCustomFFmpegPipeline([apngIntent], request: req, onSubProgress: onSubProgress)
        if let first = converted.first {
            try? OutputPathUtilities.removeFileIfExists(at: apngURL)
            return first
        }
        onSubProgress?(1.0)
        return makeOutputFile(url: apngURL, filename: "\(baseStem)_animated.png")
    }

    // MARK: - 5. Vision-Aligned Mertens Exposure Fusion HDR (Bracketed Photos → Display P3 HDR/Balanced Photo)

    struct ExposureFusionResult: Sendable {
        let output: StudioOutputFile
        let alignedCount: Int
        let dimensions: String
    }

    static func mergeExposureHDR(
        _ files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> ExposureFusionResult {
        guard files.count >= 2 else {
            throw StudioAdvancedEngineError.needsAtLeastTwoImages
        }
        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext(options: [.useSoftwareRenderer: false])
        let cappedFiles = Array(files.prefix(7))

        var loadedCGs: [CGImage] = []
        for (idx, file) in cappedFiles.enumerated() {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "jpg")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }
            let cg: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let imageSource = CGImageSourceCreateWithURL(src.url as CFURL, nil) else { return nil }
                let opts: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 2048
                ]
                return CGImageSourceCreateThumbnailAtIndex(imageSource, 0, opts as CFDictionary)
                    ?? CGImageSourceCreateImageAtIndex(imageSource, 0, nil)
            }
            if let cg { loadedCGs.append(cg) }
            onSubProgress?(0.25 * Double(idx + 1) / Double(max(1, cappedFiles.count)))
        }
        guard loadedCGs.count >= 2 else {
            throw StudioAdvancedEngineError.needsAtLeastTwoImages
        }

        let refCG = loadedCGs[0]
        let w = refCG.width
        let h = refCG.height
        let canvasRect = CGRect(x: 0, y: 0, width: w, height: h)
        let colorSpace = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        let pixelCount = w * h

        var accumR = [Float](repeating: 0, count: pixelCount)
        var accumG = [Float](repeating: 0, count: pixelCount)
        var accumB = [Float](repeating: 0, count: pixelCount)
        var accumW = [Float](repeating: 1e-6, count: pixelCount)
        var alignedCount = 1

        for (index, cg) in loadedCGs.enumerated() {
            try Task.checkCancellation()
            var workingCI = CIImage(cgImage: cg)
            if cg.width != w || cg.height != h {
                let sx = CGFloat(w) / max(1, CGFloat(cg.width))
                let sy = CGFloat(h) / max(1, CGFloat(cg.height))
                workingCI = workingCI.transformed(by: CGAffineTransform(scaleX: sx, y: sy)).cropped(to: canvasRect)
            }
            if index > 0 {
                let req = VNTranslationalImageRegistrationRequest(targetedCGImage: cg)
                let handler = VNImageRequestHandler(cgImage: refCG, options: [:])
                if (try? handler.perform([req])) != nil,
                   let obs = req.results?.first as? VNImageTranslationAlignmentObservation {
                    let tx = obs.alignmentTransform.tx
                    let ty = obs.alignmentTransform.ty
                    if abs(tx) < CGFloat(w) * 0.15 && abs(ty) < CGFloat(h) * 0.15 {
                        workingCI = workingCI.clampedToExtent()
                            .transformed(by: CGAffineTransform(translationX: tx, y: ty))
                            .cropped(to: canvasRect)
                        alignedCount += 1
                    }
                }
            }

            var rgba = [UInt8](repeating: 0, count: pixelCount * 4)
            rgba.withUnsafeMutableBytes { ptr in
                guard let base = ptr.baseAddress else { return }
                ciContext.render(
                    workingCI,
                    toBitmap: base,
                    rowBytes: w * 4,
                    bounds: canvasRect,
                    format: .RGBA8,
                    colorSpace: colorSpace
                )
            }

            // Mertens-style per-pixel exposure fusion weights (well-exposedness Gaussian centered at 0.5 + local saturation)
            let inv255: Float = 1.0 / 255.0
            let invTwoSigmaSq: Float = 1.0 / (2.0 * 0.22 * 0.22)
            for p in 0..<pixelCount {
                let baseIdx = p * 4
                let r = Float(rgba[baseIdx]) * inv255
                let g = Float(rgba[baseIdx + 1]) * inv255
                let b = Float(rgba[baseIdx + 2]) * inv255
                let dr = r - 0.5
                let dg = g - 0.5
                let db = b - 0.5
                let wellExposed = exp(-(dr * dr + dg * dg + db * db) * invTwoSigmaSq)
                let mean = (r + g + b) * (1.0 / 3.0)
                let sat = sqrt(((r - mean) * (r - mean) + (g - mean) * (g - mean) + (b - mean) * (b - mean)) * (1.0 / 3.0))
                let weight = max(0.001, wellExposed * (0.25 + sat))
                accumR[p] += r * weight
                accumG[p] += g * weight
                accumB[p] += b * weight
                accumW[p] += weight
            }
            onSubProgress?(0.25 + 0.65 * Double(index + 1) / Double(loadedCGs.count))
        }

        // Normalize accumulated channels with Accelerate vDSP
        vDSP_vdiv(accumW, 1, accumR, 1, &accumR, 1, vDSP_Length(pixelCount))
        vDSP_vdiv(accumW, 1, accumG, 1, &accumG, 1, vDSP_Length(pixelCount))
        vDSP_vdiv(accumW, 1, accumB, 1, &accumB, 1, vDSP_Length(pixelCount))

        var outRGBA = [UInt8](repeating: 255, count: pixelCount * 4)
        for p in 0..<pixelCount {
            let baseIdx = p * 4
            outRGBA[baseIdx] = UInt8(max(0, min(255, Int((accumR[p] * 255.0).rounded()))))
            outRGBA[baseIdx + 1] = UInt8(max(0, min(255, Int((accumG[p] * 255.0).rounded()))))
            outRGBA[baseIdx + 2] = UInt8(max(0, min(255, Int((accumB[p] * 255.0).rounded()))))
            outRGBA[baseIdx + 3] = 255
        }

        let provider = CGDataProvider(data: Data(outRGBA) as CFData)
        guard let provider,
              let fusedCG = CGImage(
                  width: w,
                  height: h,
                  bitsPerComponent: 8,
                  bitsPerPixel: 32,
                  bytesPerRow: w * 4,
                  space: colorSpace,
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: true,
                  intent: .defaultIntent
              ) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        // Subtle local clarity polish on Metal GPU
        var finalCG = fusedCG
        let fusedCI = CIImage(cgImage: fusedCG)
        if let sharp = CIFilter(name: "CIUnsharpMask") {
            sharp.setValue(fusedCI, forKey: kCIInputImageKey)
            sharp.setValue(1.4, forKey: kCIInputRadiusKey)
            sharp.setValue(0.32, forKey: kCIInputIntensityKey)
            if let outCI = sharp.outputImage,
               let polished = ciContext.createCGImage(outCI, from: canvasRect, format: .RGBA8, colorSpace: colorSpace) {
                finalCG = polished
            }
        }

        let baseStem = safeStem(from: files[0].filename, fallback: "hdr")
        let destURL = outputDir.appending(
            path: "\(baseStem)_hdr_fusion_\(UUID().uuidString.prefix(6)).png",
            directoryHint: .notDirectory
        )
        try writeCGImage(finalCG, to: destURL, utType: UTType.png.identifier as CFString)
        onSubProgress?(1.0)
        return ExposureFusionResult(
            output: makeOutputFile(url: destURL, filename: "\(baseStem)_hdr_fusion.png"),
            alignedCount: alignedCount,
            dimensions: "\(w)×\(h)"
        )
    }

    // MARK: - 6. Native Apple ImageIO Multi-Page Lossless LZW TIFF Builder

    static func createMultiPageTIFF(
        _ files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> StudioOutputFile {
        guard files.count >= 2 else {
            throw StudioAdvancedEngineError.needsAtLeastTwoImages
        }
        let outputDir = try studioOutputDirectory()
        let baseStem = safeStem(from: files[0].filename, fallback: "multipage")
        let destURL = outputDir.appending(
            path: "\(baseStem)_multipage_\(UUID().uuidString.prefix(6)).tiff",
            directoryHint: .notDirectory
        )

        var images: [CGImage] = []
        for (idx, file) in files.enumerated() {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }
            let cg: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let imageSource = CGImageSourceCreateWithURL(src.url as CFURL, nil) else { return nil }
                let opts: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 4096
                ]
                return CGImageSourceCreateThumbnailAtIndex(imageSource, 0, opts as CFDictionary)
                    ?? CGImageSourceCreateImageAtIndex(imageSource, 0, nil)
            }
            if let cg { images.append(cg) }
            onSubProgress?(0.5 * Double(idx + 1) / Double(max(1, files.count)))
        }
        guard images.count >= 2 else {
            throw StudioAdvancedEngineError.needsAtLeastTwoImages
        }

        guard let dest = CGImageDestinationCreateWithURL(
            destURL as CFURL,
            UTType.tiff.identifier as CFString,
            images.count,
            nil
        ) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        // Compression = 5 (Lossless LZW)
        let pageProps: [CFString: Any] = [
            kCGImagePropertyTIFFDictionary: [
                kCGImagePropertyTIFFCompression: 5
            ]
        ]
        for (i, img) in images.enumerated() {
            CGImageDestinationAddImage(dest, img, pageProps as CFDictionary)
            onSubProgress?(0.5 + 0.5 * Double(i + 1) / Double(images.count))
        }
        guard CGImageDestinationFinalize(dest) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        return makeOutputFile(url: destURL, filename: "\(baseStem)_multipage.tiff")
    }

    // MARK: - 7. Multi-Resolution Windows / Web Favicon (.ico) Binary Builder (16–256px PNG-in-ICO)

    static func createFaviconICO(
        _ file: IntentFile,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "png")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let baseCG: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
            guard let imageSource = CGImageSourceCreateWithURL(src.url as CFURL, nil) else { return nil }
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1024
            ]
            return CGImageSourceCreateThumbnailAtIndex(imageSource, 0, opts as CFDictionary)
                ?? CGImageSourceCreateImageAtIndex(imageSource, 0, nil)
        }
        guard let sourceImage = baseCG else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let sizes = [16, 32, 48, 64, 128, 256]
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        var pngFrames: [(size: Int, data: Data)] = []

        for (idx, px) in sizes.enumerated() {
            try Task.checkCancellation()
            guard let ctx = CGContext(
                data: nil,
                width: px,
                height: px,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { continue }
            let target = CGFloat(px)
            let iw = CGFloat(sourceImage.width)
            let ih = CGFloat(sourceImage.height)
            let scale = min(target / max(iw, 1), target / max(ih, 1))
            let dw = iw * scale
            let dh = ih * scale
            ctx.interpolationQuality = .high
            ctx.draw(sourceImage, in: CGRect(x: (target - dw) * 0.5, y: (target - dh) * 0.5, width: dw, height: dh))
            guard let resized = ctx.makeImage() else { continue }
            let mutableData = NSMutableData()
            guard let dest = CGImageDestinationCreateWithData(mutableData, UTType.png.identifier as CFString, 1, nil) else {
                continue
            }
            CGImageDestinationAddImage(dest, resized, nil)
            if CGImageDestinationFinalize(dest) {
                pngFrames.append((px, mutableData as Data))
            }
            onSubProgress?(0.85 * Double(idx + 1) / Double(sizes.count))
        }
        guard !pngFrames.isEmpty else {
            throw StudioAdvancedEngineError.exportFailed
        }

        // Encode standard little-endian ICO header + ICONDIRENTRY table + PNG payloads
        var ico = Data()
        func appendLE16(_ v: UInt16) {
            var le = v.littleEndian
            ico.append(Data(bytes: &le, count: 2))
        }
        func appendLE32(_ v: UInt32) {
            var le = v.littleEndian
            ico.append(Data(bytes: &le, count: 4))
        }
        appendLE16(0) // Reserved
        appendLE16(1) // Type = ICO
        appendLE16(UInt16(pngFrames.count))

        var offset = UInt32(6 + pngFrames.count * 16)
        for frame in pngFrames {
            let dimByte: UInt8 = frame.size >= 256 ? 0 : UInt8(frame.size)
            ico.append(dimByte) // width
            ico.append(dimByte) // height
            ico.append(0)       // palette color count
            ico.append(0)       // reserved
            appendLE16(1)       // color planes
            appendLE16(32)      // bits per pixel
            appendLE32(UInt32(frame.data.count))
            appendLE32(offset)
            offset += UInt32(frame.data.count)
        }
        for frame in pngFrames {
            ico.append(frame.data)
        }

        let stem = safeStem(from: file.filename, fallback: "favicon")
        let destURL = outputDir.appending(
            path: "\(stem)_\(UUID().uuidString.prefix(6)).ico",
            directoryHint: .notDirectory
        )
        try ico.write(to: destURL, options: .atomic)
        onSubProgress?(1.0)
        return makeOutputFile(url: destURL, filename: "favicon.ico")
    }

    // MARK: - 8. Apple Vision Aligned & Feathered Panorama Stitcher (2–8 Overlapping Photos → Display P3 PNG)

    struct PanoramaStitchResult: Sendable {
        let output: StudioOutputFile
        let stitchedCount: Int
        let dimensions: String
    }

    static func stitchPanorama(
        _ files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> PanoramaStitchResult {
        guard files.count >= 2 else {
            throw StudioAdvancedEngineError.needsAtLeastTwoImages
        }
        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext(options: [.useSoftwareRenderer: false])
        let capped = Array(files.prefix(8))

        var loaded: [CGImage] = []
        for (idx, file) in capped.enumerated() {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "jpg")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }
            let cg: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let imageSource = CGImageSourceCreateWithURL(src.url as CFURL, nil) else { return nil }
                let opts: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1600
                ]
                return CGImageSourceCreateThumbnailAtIndex(imageSource, 0, opts as CFDictionary)
                    ?? CGImageSourceCreateImageAtIndex(imageSource, 0, nil)
            }
            if let cg { loaded.append(cg) }
            onSubProgress?(0.25 * Double(idx + 1) / Double(max(1, capped.count)))
        }
        guard loaded.count >= 2 else {
            throw StudioAdvancedEngineError.needsAtLeastTwoImages
        }

        // Normalize heights to first image height so Vision translational alignment is exact
        let targetH = loaded[0].height
        var normalizedCGs: [CGImage] = [loaded[0]]
        let colorSpace = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        for cg in loaded.dropFirst() {
            if cg.height == targetH {
                normalizedCGs.append(cg)
            } else {
                let scale = CGFloat(targetH) / max(1, CGFloat(cg.height))
                let newW = max(2, Int((CGFloat(cg.width) * scale).rounded()))
                let scaled = CIImage(cgImage: cg).transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                if let outCG = ciContext.createCGImage(scaled, from: CGRect(x: 0, y: 0, width: newW, height: targetH), format: .RGBA8, colorSpace: colorSpace) {
                    normalizedCGs.append(outCG)
                }
            }
        }

        // Estimate cumulative (x, y) placement for each frame via Vision VNTranslationalImageRegistrationRequest
        var origins: [CGPoint] = [.zero]
        for i in 1..<normalizedCGs.count {
            try Task.checkCancellation()
            let prevCG = normalizedCGs[i - 1]
            let curCG = normalizedCGs[i]
            var stepX = CGFloat(prevCG.width) * 0.72
            var stepY: CGFloat = 0

            let req = VNTranslationalImageRegistrationRequest(targetedCGImage: curCG)
            let handler = VNImageRequestHandler(cgImage: prevCG, options: [:])
            if (try? handler.perform([req])) != nil,
               let obs = req.results?.first as? VNImageTranslationAlignmentObservation {
                let tx = obs.alignmentTransform.tx
                let ty = obs.alignmentTransform.ty
                // Accept plausible horizontal overlap (10%–95% of frame width) and modest vertical drift
                if abs(tx) > CGFloat(prevCG.width) * 0.05 && abs(tx) < CGFloat(prevCG.width) * 0.95 {
                    stepX = tx
                }
                if abs(ty) < CGFloat(targetH) * 0.25 {
                    stepY = ty
                }
            }
            let prevOrigin = origins[i - 1]
            origins.append(CGPoint(x: prevOrigin.x + stepX, y: prevOrigin.y + stepY))
            onSubProgress?(0.25 + 0.45 * Double(i) / Double(max(1, normalizedCGs.count - 1)))
        }

        // Compute tight bounding box across all aligned frames
        var minX = CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude
        var maxY = -CGFloat.greatestFiniteMagnitude
        for (i, cg) in normalizedCGs.enumerated() {
            let o = origins[i]
            minX = min(minX, o.x)
            minY = min(minY, o.y)
            maxX = max(maxX, o.x + CGFloat(cg.width))
            maxY = max(maxY, o.y + CGFloat(cg.height))
        }

        let rawW = max(2, Int((maxX - minX).rounded()))
        let rawH = max(2, Int((maxY - minY).rounded()))
        // Cap canvas dimension to 8192px to prevent GPU OOM
        let scaleDown: CGFloat = min(1.0, 8192.0 / CGFloat(max(rawW, rawH)))
        let canvasW = max(2, Int((CGFloat(rawW) * scaleDown).rounded()))
        let canvasH = max(2, Int((CGFloat(rawH) * scaleDown).rounded()))
        let canvasRect = CGRect(x: 0, y: 0, width: canvasW, height: canvasH)

        var composite = CIImage.empty()
        for (i, cg) in normalizedCGs.enumerated() {
            try Task.checkCancellation()
            var img = CIImage(cgImage: cg)
            let dx = (origins[i].x - minX) * scaleDown
            let dy = (origins[i].y - minY) * scaleDown
            if scaleDown < 0.999 {
                img = img.transformed(by: CGAffineTransform(scaleX: scaleDown, y: scaleDown))
            }
            img = img.transformed(by: CGAffineTransform(translationX: dx, y: dy))

            if i == 0 {
                composite = img
            } else {
                // Linear alpha feathering across the leading seam edge for smooth exposure transition
                let imgExtent = img.extent
                let featherWidth = min(imgExtent.width * 0.22, 160.0 * scaleDown)
                if featherWidth > 4,
                   let grad = CIFilter(name: "CILinearGradient"),
                   let blend = CIFilter(name: "CIBlendWithMask") {
                    grad.setValue(CIVector(x: imgExtent.minX, y: 0), forKey: "inputPoint0")
                    grad.setValue(CIColor(red: 0, green: 0, blue: 0, alpha: 1), forKey: "inputColor0")
                    grad.setValue(CIVector(x: imgExtent.minX + featherWidth, y: 0), forKey: "inputPoint1")
                    grad.setValue(CIColor(red: 1, green: 1, blue: 1, alpha: 1), forKey: "inputColor1")
                    if let mask = grad.outputImage?.cropped(to: imgExtent) {
                        blend.setValue(img, forKey: kCIInputImageKey)
                        blend.setValue(composite, forKey: kCIInputBackgroundImageKey)
                        blend.setValue(mask, forKey: kCIInputMaskImageKey)
                        composite = (blend.outputImage ?? img.composited(over: composite))
                    } else {
                        composite = img.composited(over: composite)
                    }
                } else {
                    composite = img.composited(over: composite)
                }
            }
            onSubProgress?(0.7 + 0.25 * Double(i + 1) / Double(normalizedCGs.count))
        }

        guard let finalCG = ciContext.createCGImage(composite, from: canvasRect, format: .RGBA8, colorSpace: colorSpace) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let baseStem = safeStem(from: files[0].filename, fallback: "panorama")
        let destURL = outputDir.appending(
            path: "\(baseStem)_panorama_\(UUID().uuidString.prefix(6)).png",
            directoryHint: .notDirectory
        )
        try writeCGImage(finalCG, to: destURL, utType: UTType.png.identifier as CFString)
        onSubProgress?(1.0)
        return PanoramaStitchResult(
            output: makeOutputFile(url: destURL, filename: "\(baseStem)_panorama.png"),
            stitchedCount: normalizedCGs.count,
            dimensions: "\(canvasW)×\(canvasH)"
        )
    }

    // MARK: - 9. Apple Vision + Local Laplacian Focus Stacking (Macro / Product All-in-Focus Fusion)

    struct FocusStackResult: Sendable {
        let output: StudioOutputFile
        let stackedCount: Int
        let dimensions: String
    }

    static func mergeFocusStack(
        _ files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> FocusStackResult {
        guard files.count >= 2 else {
            throw StudioAdvancedEngineError.needsAtLeastTwoImages
        }
        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext(options: [.useSoftwareRenderer: false])
        let capped = Array(files.prefix(7))

        var loadedCGs: [CGImage] = []
        for (idx, file) in capped.enumerated() {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "jpg")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }
            let cg: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let imageSource = CGImageSourceCreateWithURL(src.url as CFURL, nil) else { return nil }
                let opts: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 2048
                ]
                return CGImageSourceCreateThumbnailAtIndex(imageSource, 0, opts as CFDictionary)
                    ?? CGImageSourceCreateImageAtIndex(imageSource, 0, nil)
            }
            if let cg { loadedCGs.append(cg) }
            onSubProgress?(0.2 * Double(idx + 1) / Double(max(1, capped.count)))
        }
        guard loadedCGs.count >= 2 else {
            throw StudioAdvancedEngineError.needsAtLeastTwoImages
        }

        let refCG = loadedCGs[0]
        let w = refCG.width
        let h = refCG.height
        let canvasRect = CGRect(x: 0, y: 0, width: w, height: h)
        let colorSpace = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        let pixelCount = w * h

        var bestSharpness = [Float](repeating: -1.0, count: pixelCount)
        var outRGBA = [UInt8](repeating: 255, count: pixelCount * 4)

        for (index, cg) in loadedCGs.enumerated() {
            try Task.checkCancellation()
            var workingCI = CIImage(cgImage: cg)
            if cg.width != w || cg.height != h {
                let sx = CGFloat(w) / max(1, CGFloat(cg.width))
                let sy = CGFloat(h) / max(1, CGFloat(cg.height))
                workingCI = workingCI.transformed(by: CGAffineTransform(scaleX: sx, y: sy)).cropped(to: canvasRect)
            }
            if index > 0 {
                let req = VNTranslationalImageRegistrationRequest(targetedCGImage: cg)
                let handler = VNImageRequestHandler(cgImage: refCG, options: [:])
                if (try? handler.perform([req])) != nil,
                   let obs = req.results?.first as? VNImageTranslationAlignmentObservation {
                    let tx = obs.alignmentTransform.tx
                    let ty = obs.alignmentTransform.ty
                    if abs(tx) < CGFloat(w) * 0.12 && abs(ty) < CGFloat(h) * 0.12 {
                        workingCI = workingCI.clampedToExtent()
                            .transformed(by: CGAffineTransform(translationX: tx, y: ty))
                            .cropped(to: canvasRect)
                    }
                }
            }

            var rgba = [UInt8](repeating: 0, count: pixelCount * 4)
            rgba.withUnsafeMutableBytes { ptr in
                guard let base = ptr.baseAddress else { return }
                ciContext.render(
                    workingCI,
                    toBitmap: base,
                    rowBytes: w * 4,
                    bounds: canvasRect,
                    format: .RGBA8,
                    colorSpace: colorSpace
                )
            }

            // Compute luminance array
            var luma = [Float](repeating: 0, count: pixelCount)
            for p in 0..<pixelCount {
                let b = p * 4
                luma[p] = 0.2126 * Float(rgba[b]) + 0.7152 * Float(rgba[b + 1]) + 0.0722 * Float(rgba[b + 2])
            }

            // 4-neighbor Laplacian sharpness energy per pixel (winner-takes-all focus selection)
            for y in 0..<h {
                let yUp = max(0, y - 1) * w
                let yMid = y * w
                let yDown = min(h - 1, y + 1) * w
                for x in 0..<w {
                    let p = yMid + x
                    let xLeft = max(0, x - 1)
                    let xRight = min(w - 1, x + 1)
                    let center = luma[p]
                    let lap = abs(4.0 * center - luma[yUp + x] - luma[yDown + x] - luma[yMid + xLeft] - luma[yMid + xRight])
                    if lap > bestSharpness[p] {
                        bestSharpness[p] = lap
                        let b = p * 4
                        outRGBA[b] = rgba[b]
                        outRGBA[b + 1] = rgba[b + 1]
                        outRGBA[b + 2] = rgba[b + 2]
                        outRGBA[b + 3] = 255
                    }
                }
            }
            onSubProgress?(0.2 + 0.72 * Double(index + 1) / Double(loadedCGs.count))
        }

        let provider = CGDataProvider(data: Data(outRGBA) as CFData)
        guard let provider,
              let stackedCG = CGImage(
                  width: w,
                  height: h,
                  bitsPerComponent: 8,
                  bitsPerPixel: 32,
                  bytesPerRow: w * 4,
                  space: colorSpace,
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: true,
                  intent: .defaultIntent
              ) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let baseStem = safeStem(from: files[0].filename, fallback: "focus_stack")
        let destURL = outputDir.appending(
            path: "\(baseStem)_focus_stack_\(UUID().uuidString.prefix(6)).png",
            directoryHint: .notDirectory
        )
        try writeCGImage(stackedCG, to: destURL, utType: UTType.png.identifier as CFString)
        onSubProgress?(1.0)
        return FocusStackResult(
            output: makeOutputFile(url: destURL, filename: "\(baseStem)_focus_stack.png"),
            stackedCount: loadedCGs.count,
            dimensions: "\(w)×\(h)"
        )
    }

    // MARK: - 10. Transparent RGBA Sprite Sheet PNG + JSON Frame Atlas Builder (CoreGraphics + ImageIO)

    struct SpriteSheetResult: Sendable {
        let outputs: [StudioOutputFile]
        let frameCount: Int
        let columns: Int
        let rows: Int
        let cellSize: String
    }

    static func createSpriteSheetPNG(
        _ files: [IntentFile],
        columns: Int = 0,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> SpriteSheetResult {
        guard files.count >= 2 else {
            throw StudioAdvancedEngineError.needsAtLeastTwoImages
        }
        let outputDir = try studioOutputDirectory()
        let capped = Array(files.prefix(64))

        var sprites: [(name: String, image: CGImage)] = []
        var maxCellW = 64
        var maxCellH = 64
        for (idx, file) in capped.enumerated() {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }
            let cg: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let imageSource = CGImageSourceCreateWithURL(src.url as CFURL, nil) else { return nil }
                let opts: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 512
                ]
                return CGImageSourceCreateThumbnailAtIndex(imageSource, 0, opts as CFDictionary)
                    ?? CGImageSourceCreateImageAtIndex(imageSource, 0, nil)
            }
            if let cg {
                sprites.append((file.filename, cg))
                maxCellW = max(maxCellW, cg.width)
                maxCellH = max(maxCellH, cg.height)
            }
            onSubProgress?(0.45 * Double(idx + 1) / Double(max(1, capped.count)))
        }
        guard sprites.count >= 2 else {
            throw StudioAdvancedEngineError.needsAtLeastTwoImages
        }

        let cols = columns > 0
            ? max(1, min(columns, sprites.count))
            : max(2, Int(ceil(sqrt(Double(sprites.count)))))
        let rows = Int(ceil(Double(sprites.count) / Double(cols)))

        let sheetW = cols * maxCellW
        let sheetH = rows * maxCellH
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

        guard let ctx = CGContext(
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
        ctx.clear(CGRect(x: 0, y: 0, width: sheetW, height: sheetH))
        ctx.interpolationQuality = .high

        var atlasFrames: [[String: Any]] = []
        for (idx, item) in sprites.enumerated() {
            let col = idx % cols
            let row = idx / cols
            let topY = row * maxCellH
            let cgY = sheetH - (row + 1) * maxCellH
            let iw = CGFloat(item.image.width)
            let ih = CGFloat(item.image.height)
            let scale = min(CGFloat(maxCellW) / max(iw, 1), CGFloat(maxCellH) / max(ih, 1))
            let dw = iw * scale
            let dh = ih * scale
            let drawRect = CGRect(
                x: CGFloat(col * maxCellW) + (CGFloat(maxCellW) - dw) * 0.5,
                y: CGFloat(cgY) + (CGFloat(maxCellH) - dh) * 0.5,
                width: dw,
                height: dh
            )
            ctx.draw(item.image, in: drawRect)
            atlasFrames.append([
                "filename": item.name,
                "index": idx,
                "x": col * maxCellW,
                "y": topY,
                "w": maxCellW,
                "h": maxCellH
            ])
            onSubProgress?(0.45 + 0.45 * Double(idx + 1) / Double(sprites.count))
        }

        guard let sheetCG = ctx.makeImage() else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let baseStem = safeStem(from: files[0].filename, fallback: "sprites")
        let pngURL = outputDir.appending(
            path: "\(baseStem)_spritesheet_\(UUID().uuidString.prefix(6)).png",
            directoryHint: .notDirectory
        )
        try writeCGImage(sheetCG, to: pngURL, utType: UTType.png.identifier as CFString)

        let atlasDict: [String: Any] = [
            "meta": [
                "image": "\(baseStem)_spritesheet.png",
                "width": sheetW,
                "height": sheetH,
                "columns": cols,
                "rows": rows,
                "cellWidth": maxCellW,
                "cellHeight": maxCellH,
                "frameCount": sprites.count
            ],
            "frames": atlasFrames
        ]
        let jsonURL = outputDir.appending(
            path: "\(baseStem)_spritesheet_\(UUID().uuidString.prefix(6)).json",
            directoryHint: .notDirectory
        )
        let jsonData = try JSONSerialization.data(withJSONObject: atlasDict, options: [.prettyPrinted, .sortedKeys])
        try jsonData.write(to: jsonURL, options: .atomic)
        onSubProgress?(1.0)

        return SpriteSheetResult(
            outputs: [
                makeOutputFile(url: pngURL, filename: "\(baseStem)_spritesheet.png"),
                makeOutputFile(url: jsonURL, filename: "\(baseStem)_spritesheet.json")
            ],
            frameCount: sprites.count,
            columns: cols,
            rows: rows,
            cellSize: "\(maxCellW)×\(maxCellH)"
        )
    }

    // MARK: - 11. Accelerate vDSP Reinhard Photo Color Style Transfer (Reference Look → Target Photo)

    struct ColorMatchResult: Sendable {
        let outputs: [StudioOutputFile]
        let referenceName: String
        let strengthPercent: Int
    }

    static func matchPhotoColorStyle(
        _ files: [IntentFile],
        strength: Double = 0.85,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> ColorMatchResult {
        guard files.count >= 2 else {
            throw StudioAdvancedEngineError.needsAtLeastTwoImages
        }
        let outputDir = try studioOutputDirectory()
        let clampedStrength = Float(max(0.1, min(strength, 1.0)))
        let ciContext = CIContext(options: [.useSoftwareRenderer: false])
        let colorSpace = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()

        let referenceFile = files.last!
        let targetFiles = Array(files.dropLast())

        func loadRGBA(_ file: IntentFile, maxSide: Int) throws -> (rgba: [UInt8], width: Int, height: Int) {
            let src = try materialize(file, fallbackExtension: "jpg")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }
            let cg: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let imageSource = CGImageSourceCreateWithURL(src.url as CFURL, nil) else { return nil }
                let opts: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: maxSide
                ]
                return CGImageSourceCreateThumbnailAtIndex(imageSource, 0, opts as CFDictionary)
                    ?? CGImageSourceCreateImageAtIndex(imageSource, 0, nil)
            }
            guard let cg else { throw StudioAdvancedEngineError.imageProcessingFailed }
            let w = cg.width
            let h = cg.height
            var rgba = [UInt8](repeating: 0, count: w * h * 4)
            rgba.withUnsafeMutableBytes { ptr in
                guard let base = ptr.baseAddress else { return }
                ciContext.render(
                    CIImage(cgImage: cg),
                    toBitmap: base,
                    rowBytes: w * 4,
                    bounds: CGRect(x: 0, y: 0, width: w, height: h),
                    format: .RGBA8,
                    colorSpace: colorSpace
                )
            }
            return (rgba, w, h)
        }

        // Compute Reinhard opponent-space (L, A, B) channel mean & standard deviation using Accelerate vDSP
        func opponentStats(rgba: [UInt8], pixelCount: Int) -> (mean: (Float, Float, Float), std: (Float, Float, Float)) {
            var chL = [Float](repeating: 0, count: pixelCount)
            var chA = [Float](repeating: 0, count: pixelCount)
            var chB = [Float](repeating: 0, count: pixelCount)
            let inv255: Float = 1.0 / 255.0
            for p in 0..<pixelCount {
                let i = p * 4
                let r = Float(rgba[i]) * inv255
                let g = Float(rgba[i + 1]) * inv255
                let b = Float(rgba[i + 2]) * inv255
                chL[p] = (r + g + b) * (1.0 / 3.0)
                chA[p] = r - g
                chB[p] = (r + g) * 0.5 - b
            }
            func meanStd(_ arr: [Float]) -> (Float, Float) {
                var mean: Float = 0
                var std: Float = 0
                vDSP_normalize(arr, 1, nil, 1, &mean, &std, vDSP_Length(arr.count))
                return (mean, max(std, 0.015))
            }
            let sL = meanStd(chL)
            let sA = meanStd(chA)
            let sB = meanStd(chB)
            return ((sL.0, sA.0, sB.0), (sL.1, sA.1, sB.1))
        }

        let refData = try loadRGBA(referenceFile, maxSide: 1024)
        let refStats = opponentStats(rgba: refData.rgba, pixelCount: refData.width * refData.height)
        onSubProgress?(0.2)

        var outputs: [StudioOutputFile] = []
        for (idx, target) in targetFiles.enumerated() {
            try Task.checkCancellation()
            let tData = try loadRGBA(target, maxSide: 2560)
            let w = tData.width
            let h = tData.height
            let count = w * h
            let tStats = opponentStats(rgba: tData.rgba, pixelCount: count)

            let scaleL = min(2.2, max(0.45, refStats.std.0 / tStats.std.0))
            let scaleA = min(2.2, max(0.45, refStats.std.1 / tStats.std.1))
            let scaleB = min(2.2, max(0.45, refStats.std.2 / tStats.std.2))

            var outRGBA = tData.rgba
            let inv255: Float = 1.0 / 255.0
            for p in 0..<count {
                let i = p * 4
                let r = Float(tData.rgba[i]) * inv255
                let g = Float(tData.rgba[i + 1]) * inv255
                let b = Float(tData.rgba[i + 2]) * inv255

                let l = (r + g + b) * (1.0 / 3.0)
                let a = r - g
                let bv = (r + g) * 0.5 - b

                let nl = (l - tStats.mean.0) * scaleL + refStats.mean.0
                let na = (a - tStats.mean.1) * scaleA + refStats.mean.1
                let nb = (bv - tStats.mean.2) * scaleB + refStats.mean.2

                // Inverse opponent transform
                let nr = nl + 0.5 * na + (1.0 / 3.0) * nb
                let ng = nl - 0.5 * na + (1.0 / 3.0) * nb
                let nbRGB = nl - (2.0 / 3.0) * nb

                let fr = r + (nr - r) * clampedStrength
                let fg = g + (ng - g) * clampedStrength
                let fb = b + (nbRGB - b) * clampedStrength

                outRGBA[i] = UInt8(max(0, min(255, Int((fr * 255.0).rounded()))))
                outRGBA[i + 1] = UInt8(max(0, min(255, Int((fg * 255.0).rounded()))))
                outRGBA[i + 2] = UInt8(max(0, min(255, Int((fb * 255.0).rounded()))))
            }

            let provider = CGDataProvider(data: Data(outRGBA) as CFData)
            guard let provider,
                  let matchedCG = CGImage(
                      width: w,
                      height: h,
                      bitsPerComponent: 8,
                      bitsPerPixel: 32,
                      bytesPerRow: w * 4,
                      space: colorSpace,
                      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                      provider: provider,
                      decode: nil,
                      shouldInterpolate: true,
                      intent: .defaultIntent
                  ) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }

            let stem = safeStem(from: target.filename, fallback: "photo")
            let destURL = outputDir.appending(
                path: "\(stem)_color_matched_\(UUID().uuidString.prefix(6)).png",
                directoryHint: .notDirectory
            )
            try writeCGImage(matchedCG, to: destURL, utType: UTType.png.identifier as CFString)
            outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_color_matched.png"))
            onSubProgress?(0.2 + 0.8 * Double(idx + 1) / Double(max(1, targetFiles.count)))
        }

        return ColorMatchResult(
            outputs: outputs,
            referenceName: referenceFile.filename,
            strengthPercent: Int((clampedStrength * 100).rounded())
        )
    }

    // MARK: - 12. CoreImage Metal Seamless Tileable Texture Generator (Half-Tile Wrap + Radial Diamond Blend)

    static func makeSeamlessTexture(
        _ files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [StudioOutputFile] {
        guard !files.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile(String(localized: "an image file"))
        }
        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext(options: [.useSoftwareRenderer: false])
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

        var outputs: [StudioOutputFile] = []
        for (idx, file) in files.enumerated() {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let cg: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let imageSource = CGImageSourceCreateWithURL(src.url as CFURL, nil) else { return nil }
                let opts: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 2048
                ]
                return CGImageSourceCreateThumbnailAtIndex(imageSource, 0, opts as CFDictionary)
                    ?? CGImageSourceCreateImageAtIndex(imageSource, 0, nil)
            }
            guard let cg else { continue }

            let w = cg.width
            let h = cg.height
            let rect = CGRect(x: 0, y: 0, width: w, height: h)
            let orig = CIImage(cgImage: cg)

            // Half-tile wrapped version places the original seams right through the center
            let halfX = CGFloat(w) * 0.5
            let halfY = CGFloat(h) * 0.5
            let tiled = orig.applyingFilter("CIAffineTile")
            let wrapped = tiled
                .transformed(by: CGAffineTransform(translationX: halfX, y: halfY))
                .cropped(to: rect)

            // Radial gradient mask: white in center (keeps original seamless center), black at edges (reveals wrapped seamless edges)
            let radius0 = min(halfX, halfY) * 0.42
            let radius1 = min(halfX, halfY) * 0.96
            var resultCI = wrapped
            if let radial = CIFilter(name: "CIRadialGradient"),
               let blend = CIFilter(name: "CIBlendWithMask") {
                radial.setValue(CIVector(x: halfX, y: halfY), forKey: "inputCenter")
                radial.setValue(radius0, forKey: "inputRadius0")
                radial.setValue(radius1, forKey: "inputRadius1")
                radial.setValue(CIColor(red: 1, green: 1, blue: 1, alpha: 1), forKey: "inputColor0")
                radial.setValue(CIColor(red: 0, green: 0, blue: 0, alpha: 1), forKey: "inputColor1")
                if let mask = radial.outputImage?.cropped(to: rect) {
                    blend.setValue(orig, forKey: kCIInputImageKey)
                    blend.setValue(wrapped, forKey: kCIInputBackgroundImageKey)
                    blend.setValue(mask, forKey: kCIInputMaskImageKey)
                    resultCI = (blend.outputImage ?? wrapped).cropped(to: rect)
                }
            }

            guard let outCG = ciContext.createCGImage(resultCI, from: rect, format: .RGBA8, colorSpace: colorSpace) else {
                continue
            }
            let stem = safeStem(from: file.filename, fallback: "texture")
            let destURL = outputDir.appending(
                path: "\(stem)_seamless_\(UUID().uuidString.prefix(6)).png",
                directoryHint: .notDirectory
            )
            try writeCGImage(outCG, to: destURL, utType: UTType.png.identifier as CFString)
            outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_seamless.png"))
            onSubProgress?(Double(idx + 1) / Double(max(1, files.count)))
        }

        guard !outputs.isEmpty else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        return outputs
    }

    // MARK: - 13. Apple Vision Multi-Face Portrait / Headshot Extractor (Group Photo → Individual Square Avatars)

    struct FacePortraitExtractionResult: Sendable {
        let outputs: [StudioOutputFile]
        let faceCount: Int
        let outputSizePx: Int
    }

    static func extractFacePortraits(
        _ files: [IntentFile],
        outputSizePx: Int = 512,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> FacePortraitExtractionResult {
        guard !files.isEmpty else {
            throw StudioAdvancedEngineError.missingRequiredFile(String(localized: "an image file"))
        }
        let outputDir = try studioOutputDirectory()
        let targetPx = max(128, min(outputSizePx, 2048))
        let colorSpace = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()

        var outputs: [StudioOutputFile] = []
        for (fileIdx, file) in files.enumerated() {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "jpg")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let cg: CGImage? = SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let imageSource = CGImageSourceCreateWithURL(src.url as CFURL, nil) else { return nil }
                let opts: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 4096
                ]
                return CGImageSourceCreateThumbnailAtIndex(imageSource, 0, opts as CFDictionary)
                    ?? CGImageSourceCreateImageAtIndex(imageSource, 0, nil)
            }
            guard let cg else { continue }

            let req = VNDetectFaceRectanglesRequest()
            let handler = VNImageRequestHandler(cgImage: cg, options: [:])
            try? handler.perform([req])
            guard let faces = req.results, !faces.isEmpty else { continue }

            // Sort faces left-to-right for predictable numbering
            let sortedFaces = faces.sorted { $0.boundingBox.minX < $1.boundingBox.minX }
            let imgW = CGFloat(cg.width)
            let imgH = CGFloat(cg.height)
            let stem = safeStem(from: file.filename, fallback: "portrait")

            for (faceIdx, face) in sortedFaces.enumerated() {
                try Task.checkCancellation()
                let bb = face.boundingBox
                // Convert Vision bottom-left normalized box to CGImage top-left pixel coordinates
                let faceW = bb.width * imgW
                let faceH = bb.height * imgH
                let centerX = bb.midX * imgW
                let centerYTopLeft = (1.0 - bb.midY) * imgH

                // Expand into a portrait-friendly square with slight upward headroom for hair
                let side = min(min(imgW, imgH), max(faceW, faceH) * 2.15)
                let originX = max(0, min(imgW - side, centerX - side * 0.5))
                let originY = max(0, min(imgH - side, centerYTopLeft - side * 0.56))
                let cropRect = CGRect(x: originX, y: originY, width: side, height: side).integral
                guard let cropped = cg.cropping(to: cropRect) else { continue }

                guard let ctx = CGContext(
                    data: nil,
                    width: targetPx,
                    height: targetPx,
                    bitsPerComponent: 8,
                    bytesPerRow: 0,
                    space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ) else { continue }
                ctx.interpolationQuality = .high
                ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: targetPx, height: targetPx))
                guard let avatarCG = ctx.makeImage() else { continue }

                let num = String(format: "%02d", faceIdx + 1)
                let destURL = outputDir.appending(
                    path: "\(stem)_face_\(num)_\(UUID().uuidString.prefix(5)).png",
                    directoryHint: .notDirectory
                )
                try writeCGImage(avatarCG, to: destURL, utType: UTType.png.identifier as CFString)
                outputs.append(makeOutputFile(url: destURL, filename: "\(stem)_face_\(num).png"))
            }
            onSubProgress?(Double(fileIdx + 1) / Double(max(1, files.count)))
        }

        return FacePortraitExtractionResult(
            outputs: outputs,
            faceCount: outputs.count,
            outputSizePx: targetPx
        )
    }

    // MARK: - Helpers

    private static func makeAuxiliaryCIImage(
        pixelData: Data,
        width: Int,
        height: Int,
        bytesPerRow: Int,
        pixelFormat: OSType
    ) -> CIImage? {
        var pixelBuffer: CVPixelBuffer?
        let attrs: [CFString: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey: [:]
        ]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            pixelFormat,
            attrs as CFDictionary,
            &pixelBuffer
        )
        guard status == kCVReturnSuccess, let pb = pixelBuffer else { return nil }

        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let baseAddr = CVPixelBufferGetBaseAddress(pb) else { return nil }

        let dstBytesPerRow = CVPixelBufferGetBytesPerRow(pb)
        let copyWidth = min(bytesPerRow, dstBytesPerRow)
        pixelData.withUnsafeBytes { rawBuf in
            guard let srcBase = rawBuf.baseAddress else { return }
            let maxRows = min(height, rawBuf.count / max(1, bytesPerRow))
            for row in 0..<maxRows {
                memcpy(baseAddr.advanced(by: row * dstBytesPerRow), srcBase.advanced(by: row * bytesPerRow), copyWidth)
            }
        }
        return CIImage(cvPixelBuffer: pb)
    }

    private static func writeCGImage(_ image: CGImage, to url: URL, utType: CFString) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, utType, 1, nil) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else {
            throw StudioAdvancedEngineError.exportFailed
        }
    }

    // MARK: - 14. CoreImage Color-Vision Deficiency Accessibility Simulator (Viénot / Brettel Matrix)

    struct ColorBlindnessResult: Sendable {
        let outputs: [StudioOutputFile]
        let modeLabel: String
    }

    static func simulateColorBlindness(
        _ files: [IntentFile],
        mode: String = "deuteranopia",
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> ColorBlindnessResult {
        guard !files.isEmpty else { throw StudioAdvancedEngineError.missingRequiredFile("image") }
        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext(options: [.useSoftwareRenderer: false])
        let norm = mode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        // Accurate Viénot et al. (1999) RGB simulation matrices
        func applyCVD(_ image: CIImage, type: String) -> CIImage {
            let (rVec, gVec, bVec): (CIVector, CIVector, CIVector) = switch type {
            case "protanopia", "protan":
                (
                    CIVector(x: 0.56667, y: 0.43333, z: 0.0, w: 0),
                    CIVector(x: 0.55833, y: 0.44167, z: 0.0, w: 0),
                    CIVector(x: 0.0, y: 0.24167, z: 0.75833, w: 0)
                )
            case "tritanopia", "tritan":
                (
                    CIVector(x: 0.95, y: 0.05, z: 0.0, w: 0),
                    CIVector(x: 0.0, y: 0.43333, z: 0.56667, w: 0),
                    CIVector(x: 0.0, y: 0.475, z: 0.525, w: 0)
                )
            case "achromatopsia", "mono", "grayscale":
                (
                    CIVector(x: 0.299, y: 0.587, z: 0.114, w: 0),
                    CIVector(x: 0.299, y: 0.587, z: 0.114, w: 0),
                    CIVector(x: 0.299, y: 0.587, z: 0.114, w: 0)
                )
            default: // deuteranopia
                (
                    CIVector(x: 0.625, y: 0.375, z: 0.0, w: 0),
                    CIVector(x: 0.70, y: 0.30, z: 0.0, w: 0),
                    CIVector(x: 0.0, y: 0.30, z: 0.70, w: 0)
                )
            }
            return image.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": rVec,
                "inputGVector": gVec,
                "inputBVector": bVec,
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)
            ])
        }

        let isQuad = norm.contains("quad") || norm.contains("all") || norm.contains("compare") || norm.contains("grid")
        let modeLabel: String = if isQuad {
            "2×2 Accessibility Comparison Sheet"
        } else {
            switch norm {
            case "protanopia", "protan": "Protanopia (Red-Blind)"
            case "tritanopia", "tritan": "Tritanopia (Blue-Blind)"
            case "achromatopsia", "mono", "grayscale": "Achromatopsia (Monochromacy)"
            default: "Deuteranopia (Green-Blind)"
            }
        }
        let slug = isQuad ? "cvd_quad" : (norm.filter { $0.isLetter || $0.isNumber }.isEmpty ? "deuteranopia" : norm.filter { $0.isLetter || $0.isNumber })

        var outputs: [StudioOutputFile] = []
        for (index, file) in files.enumerated() {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let cgImage: CGImage = try SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let cg = loadOrientedCGImage(from: src.url, ciContext: ciContext) else {
                    throw StudioAdvancedEngineError.imageProcessingFailed
                }
                return cg
            }
            let baseCI = CIImage(cgImage: cgImage)
            let stem = safeStem(from: file.filename, fallback: "photo")
            let outURL = outputDir.appending(
                path: "\(stem)_\(slug)_\(UUID().uuidString.prefix(6)).png",
                directoryHint: .notDirectory
            )

            if isQuad {
                let maxTileW: CGFloat = 1200
                let scale = min(1.0, maxTileW / CGFloat(max(1, cgImage.width)))
                let tileW = max(120, Int((CGFloat(cgImage.width) * scale).rounded()))
                let tileH = max(120, Int((CGFloat(cgImage.height) * scale).rounded()))
                let pad = 16
                let totalW = tileW * 2 + pad * 3
                let totalH = tileH * 2 + pad * 3

                guard let ctx = CGContext(
                    data: nil,
                    width: totalW,
                    height: totalH,
                    bitsPerComponent: 8,
                    bytesPerRow: totalW * 4,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ) else { throw StudioAdvancedEngineError.exportFailed }

                ctx.setFillColor(CGColor(red: 0.08, green: 0.09, blue: 0.11, alpha: 1.0))
                ctx.fill(CGRect(x: 0, y: 0, width: totalW, height: totalH))

                let tiles: [(String, CIImage, Int, Int)] = [
                    ("Original", baseCI, pad, pad + tileH + pad),
                    ("Protanopia", applyCVD(baseCI, type: "protanopia"), pad * 2 + tileW, pad + tileH + pad),
                    ("Deuteranopia", applyCVD(baseCI, type: "deuteranopia"), pad, pad),
                    ("Tritanopia", applyCVD(baseCI, type: "tritanopia"), pad * 2 + tileW, pad)
                ]
                for (_, ci, x, y) in tiles {
                    if let tileCG = ciContext.createCGImage(ci, from: baseCI.extent) {
                        ctx.draw(tileCG, in: CGRect(x: x, y: y, width: tileW, height: tileH))
                    }
                }
                guard let sheetCG = ctx.makeImage() else { throw StudioAdvancedEngineError.exportFailed }
                try writeCGImage(sheetCG, to: outURL, utType: UTType.png.identifier as CFString)
            } else {
                let simCI = applyCVD(baseCI, type: norm)
                guard let outCG = ciContext.createCGImage(simCI, from: baseCI.extent) else {
                    throw StudioAdvancedEngineError.exportFailed
                }
                try writeCGImage(outCG, to: outURL, utType: UTType.png.identifier as CFString)
            }

            outputs.append(makeOutputFile(url: outURL, filename: "\(stem)_\(slug).png"))
            onSubProgress?(Double(index + 1) / Double(max(1, files.count)))
        }
        return ColorBlindnessResult(outputs: outputs, modeLabel: modeLabel)
    }

    // MARK: - 15. Accelerate vDSP Pixel-Level Image Diff Heatmap & PSNR/MAE QA Comparator

    struct ImageDiffHeatmapResult: Sendable {
        let output: StudioOutputFile
        let psnrDB: Double
        let changedPercent: Double
        let reportText: String
    }

    static func generateImageDiffHeatmap(
        _ files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> ImageDiffHeatmapResult {
        guard files.count >= 2 else { throw StudioAdvancedEngineError.needsAtLeastTwoImages }
        let outputDir = try studioOutputDirectory()
        let srcA = try materialize(files[0], fallbackExtension: "png")
        let srcB = try materialize(files[1], fallbackExtension: "png")
        defer {
            if srcA.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: srcA.url) }
            if srcB.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: srcB.url) }
        }

        let orientCtx = makeCIContext()
        let cgA: CGImage = try SecurityScopedResourceAccess.withAccess(to: srcA.url) {
            guard let cg = loadOrientedCGImage(from: srcA.url, ciContext: orientCtx) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            return cg
        }
        let cgB: CGImage = try SecurityScopedResourceAccess.withAccess(to: srcB.url) {
            guard let cg = loadOrientedCGImage(from: srcB.url, ciContext: orientCtx) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            return cg
        }
        onSubProgress?(0.2)

        let maxDim = 2048
        let rawW = max(cgA.width, cgB.width)
        let rawH = max(cgA.height, cgB.height)
        let scale = min(1.0, Double(maxDim) / Double(max(1, max(rawW, rawH))))
        let w = max(16, Int((Double(rawW) * scale).rounded()))
        let h = max(16, Int((Double(rawH) * scale).rounded()))
        let pixelCount = w * h

        func renderRGBA(_ cg: CGImage) throws -> [UInt8] {
            var buf = [UInt8](repeating: 0, count: pixelCount * 4)
            guard let ctx = CGContext(
                data: &buf,
                width: w,
                height: h,
                bitsPerComponent: 8,
                bytesPerRow: w * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { throw StudioAdvancedEngineError.exportFailed }
            ctx.interpolationQuality = .high
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return buf
        }

        let pxA = try renderRGBA(cgA)
        let pxB = try renderRGBA(cgB)
        onSubProgress?(0.45)

        // Convert to Float and compute exact per-channel abs diffs via Accelerate vDSP
        var fA = [Float](repeating: 0, count: pixelCount * 4)
        var fB = [Float](repeating: 0, count: pixelCount * 4)
        vDSP_vfltu8(pxA, 1, &fA, 1, vDSP_Length(pixelCount * 4))
        vDSP_vfltu8(pxB, 1, &fB, 1, vDSP_Length(pixelCount * 4))

        var diff = [Float](repeating: 0, count: pixelCount * 4)
        vDSP_vsub(fB, 1, fA, 1, &diff, 1, vDSP_Length(pixelCount * 4))
        vDSP_vabs(diff, 1, &diff, 1, vDSP_Length(pixelCount * 4))

        var sumSqRGB: Double = 0
        var sumAbsRGB: Double = 0
        var changedPixels = 0
        var maxDelta: Float = 0
        var heatBuf = [UInt8](repeating: 255, count: pixelCount * 4)

        for i in 0..<pixelCount {
            let base = i * 4
            let dr = diff[base]
            let dg = diff[base + 1]
            let db = diff[base + 2]
            let meanD = (dr + dg + db) / 3.0
            sumAbsRGB += Double(meanD)
            sumSqRGB += Double(dr * dr + dg * dg + db * db) / 3.0
            if meanD > maxDelta { maxDelta = meanD }
            if meanD >= 4.0 { changedPixels += 1 }

            // High-contrast inferno-style heatmap (dark slate -> purple -> orange -> bright yellow)
            let normD = min(1.0, Double(meanD) / 64.0)
            let bgLuma = (Double(pxA[base]) * 0.299 + Double(pxA[base + 1]) * 0.587 + Double(pxA[base + 2]) * 0.114) * 0.22
            if normD < 0.04 {
                let v = UInt8(max(0, min(255, bgLuma)))
                heatBuf[base] = v
                heatBuf[base + 1] = v
                heatBuf[base + 2] = UInt8(min(255, Double(v) + 12))
            } else if normD < 0.5 {
                let t = (normD - 0.04) / 0.46
                heatBuf[base] = UInt8(min(255, 80 + t * 175))
                heatBuf[base + 1] = UInt8(min(255, 20 + t * 70))
                heatBuf[base + 2] = UInt8(min(255, 160 - t * 120))
            } else {
                let t = (normD - 0.5) / 0.5
                heatBuf[base] = 255
                heatBuf[base + 1] = UInt8(min(255, 90 + t * 165))
                heatBuf[base + 2] = UInt8(min(255, 40 + t * 180))
            }
            heatBuf[base + 3] = 255
        }
        onSubProgress?(0.8)

        let mse = sumSqRGB / Double(max(1, pixelCount))
        let mae = sumAbsRGB / Double(max(1, pixelCount))
        let psnr: Double = mse <= 1e-9 ? 99.9 : (10.0 * log10((255.0 * 255.0) / mse))
        let changedPct = (Double(changedPixels) / Double(max(1, pixelCount))) * 100.0

        let outURL = outputDir.appending(
            path: "image_diff_heatmap_\(UUID().uuidString.prefix(6)).png",
            directoryHint: .notDirectory
        )
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let provider = CGDataProvider(data: Data(heatBuf) as CFData),
              let heatCG = CGImage(
                  width: w,
                  height: h,
                  bitsPerComponent: 8,
                  bitsPerPixel: 32,
                  bytesPerRow: w * 4,
                  space: colorSpace,
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: false,
                  intent: .defaultIntent
              ) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        try writeCGImage(heatCG, to: outURL, utType: UTType.png.identifier as CFString)
        onSubProgress?(1.0)

        let report = """
        ### Pixel-Level Visual Diff Report (Accelerate vDSP)
        - **Image A:** `\(files[0].filename)` (\(cgA.width)×\(cgA.height))
        - **Image B:** `\(files[1].filename)` (\(cgB.width)×\(cgB.height))
        - **Comparison Grid:** \(w)×\(h)
        - **PSNR:** \(mse <= 1e-9 ? "∞ dB (Pixel-Identical)" : String(format: "%.2f dB", psnr))
        - **Mean Absolute Error (MAE):** \(String(format: "%.2f / 255", mae))
        - **Changed Pixels (Δ ≥ 4):** \(String(format: "%.2f%%", changedPct)) (\(changedPixels) / \(pixelCount))
        - **Max Pixel Delta:** \(String(format: "%.1f / 255", maxDelta))
        """
        return ImageDiffHeatmapResult(
            output: makeOutputFile(url: outURL, filename: "image_diff_heatmap.png"),
            psnrDB: psnr,
            changedPercent: changedPct,
            reportText: report
        )
    }

    // MARK: - 16. CoreImage Metal Atmospheric Dehaze & Local Micro-Contrast Clarity

    static func dehazeAndLocalClarity(
        _ files: [IntentFile],
        strength: Double = 0.65,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [StudioOutputFile] {
        guard !files.isEmpty else { throw StudioAdvancedEngineError.missingRequiredFile("image") }
        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext(options: [.useSoftwareRenderer: false])
        let amt = max(0.15, min(strength, 1.0))

        var outputs: [StudioOutputFile] = []
        for (index, file) in files.enumerated() {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let cgImage: CGImage = try SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let cg = loadOrientedCGImage(from: src.url, ciContext: ciContext) else {
                    throw StudioAdvancedEngineError.imageProcessingFailed
                }
                return cg
            }
            var img = CIImage(cgImage: cgImage)
            let extent = img.extent

            // 1. Atmospheric black-point dehaze tone curve (pulls lifted milky blacks down while keeping highlights crisp)
            let blackLift = 0.045 * amt
            img = img.applyingFilter("CIToneCurve", parameters: [
                "inputPoint0": CIVector(x: 0.0, y: 0.0),
                "inputPoint1": CIVector(x: 0.25, y: max(0.12, 0.25 - blackLift * 1.4)),
                "inputPoint2": CIVector(x: 0.50, y: 0.50 + 0.02 * amt),
                "inputPoint3": CIVector(x: 0.75, y: min(0.84, 0.75 + 0.03 * amt)),
                "inputPoint4": CIVector(x: 1.0, y: 1.0)
            ])

            // 2. Shadow & Highlight dynamic range recovery
            img = img.applyingFilter("CIHighlightShadowAdjust", parameters: [
                "inputHighlightAmount": max(0.65, 1.0 - 0.22 * amt),
                "inputShadowAmount": 0.28 * amt,
                "inputRadius": 2.0
            ])

            // 3. Large-radius local micro-contrast (clarity) + subtle vibrance restore
            img = img.applyingFilter("CIUnsharpMask", parameters: [
                kCIInputRadiusKey: 28.0,
                kCIInputIntensityKey: 0.42 * amt
            ])
            img = img.applyingFilter("CIVibrance", parameters: [
                "inputAmount": 0.28 * amt
            ])

            guard let outCG = ciContext.createCGImage(img.cropped(to: extent), from: extent) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            let stem = safeStem(from: file.filename, fallback: "photo")
            let outURL = outputDir.appending(
                path: "\(stem)_dehazed_\(UUID().uuidString.prefix(6)).png",
                directoryHint: .notDirectory
            )
            try writeCGImage(outCG, to: outURL, utType: UTType.png.identifier as CFString)
            outputs.append(makeOutputFile(url: outURL, filename: "\(stem)_dehazed.png"))
            onSubProgress?(Double(index + 1) / Double(max(1, files.count)))
        }
        return outputs
    }

    // MARK: - 17. Accelerate vDSP Gray-World Illuminant Estimation & CoreImage Auto White Balance

    static func autoWhiteBalancePhoto(
        _ files: [IntentFile],
        strength: Double = 0.85,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [StudioOutputFile] {
        let outputDir = try studioOutputDirectory()
        let ciContext = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()])
        let clampedStrength = Float(max(0.1, min(strength, 1.0)))
        var outputs: [StudioOutputFile] = []

        for (idx, file) in files.enumerated() {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            guard let ciInput = CIImage(contentsOf: src.url, options: [.applyOrientationProperty: true]) else {
                continue
            }

            // Downsample to small RGBA8 buffer for ultra-fast vDSP Gray-World illuminant estimation
            let sampleW = 160
            let sampleH = 160
            let scaleX = CGFloat(sampleW) / max(1.0, ciInput.extent.width)
            let scaleY = CGFloat(sampleH) / max(1.0, ciInput.extent.height)
            let thumb = ciInput.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
            var rgba = [UInt8](repeating: 0, count: sampleW * sampleH * 4)
            ciContext.render(
                thumb,
                toBitmap: &rgba,
                rowBytes: sampleW * 4,
                bounds: CGRect(x: 0, y: 0, width: sampleW, height: sampleH),
                format: .RGBA8,
                colorSpace: CGColorSpaceCreateDeviceRGB()
            )

            let pixelCount = sampleW * sampleH
            var rFloats = [Float](repeating: 0, count: pixelCount)
            var gFloats = [Float](repeating: 0, count: pixelCount)
            var bFloats = [Float](repeating: 0, count: pixelCount)
            for p in 0..<pixelCount {
                rFloats[p] = Float(rgba[p * 4]) / 255.0
                gFloats[p] = Float(rgba[p * 4 + 1]) / 255.0
                bFloats[p] = Float(rgba[p * 4 + 2]) / 255.0
            }
            var meanR: Float = 0.5
            var meanG: Float = 0.5
            var meanB: Float = 0.5
            vDSP_meanv(rFloats, 1, &meanR, vDSP_Length(pixelCount))
            vDSP_meanv(gFloats, 1, &meanG, vDSP_Length(pixelCount))
            vDSP_meanv(bFloats, 1, &meanB, vDSP_Length(pixelCount))

            let avgGray = max(0.05, (meanR + meanG + meanB) / 3.0)
            let rawGainR = max(0.65, min(1.55, avgGray / max(0.05, meanR)))
            let rawGainG = max(0.65, min(1.55, avgGray / max(0.05, meanG)))
            let rawGainB = max(0.65, min(1.55, avgGray / max(0.05, meanB)))

            let gainR = CGFloat(1.0 + (rawGainR - 1.0) * clampedStrength)
            let gainG = CGFloat(1.0 + (rawGainG - 1.0) * clampedStrength)
            let gainB = CGFloat(1.0 + (rawGainB - 1.0) * clampedStrength)

            var balanced = ciInput
            if let matrix = CIFilter(name: "CIColorMatrix") {
                matrix.setValue(ciInput, forKey: kCIInputImageKey)
                matrix.setValue(CIVector(x: gainR, y: 0, z: 0, w: 0), forKey: "inputRVector")
                matrix.setValue(CIVector(x: 0, y: gainG, z: 0, w: 0), forKey: "inputGVector")
                matrix.setValue(CIVector(x: 0, y: 0, z: gainB, w: 0), forKey: "inputBVector")
                matrix.setValue(CIVector(x: 0, y: 0, z: 0, w: 1), forKey: "inputAVector")
                if let out = matrix.outputImage {
                    balanced = out.cropped(to: ciInput.extent)
                }
            }

            guard let cgOut = ciContext.createCGImage(balanced, from: balanced.extent) else { continue }
            let stem = safeStem(from: file.filename, fallback: "photo")
            let outURL = outputDir.appending(
                path: "\(stem)_wb_balanced_\(UUID().uuidString.prefix(6)).png",
                directoryHint: .notDirectory
            )
            try writeCGImage(cgOut, to: outURL, utType: UTType.png.identifier as CFString)
            outputs.append(makeOutputFile(url: outURL, filename: "\(stem)_wb_balanced.png"))
            onSubProgress?(Double(idx + 1) / Double(max(1, files.count)))
        }
        guard !outputs.isEmpty else { throw StudioAdvancedEngineError.imageProcessingFailed }
        return outputs
    }

    // MARK: - 18. Apple Vision Attention-Based Saliency Heatmap & Composition Overlay

    struct SaliencyHeatmapOutput: Sendable {
        let output: StudioOutputFile
        let focalRegionCount: Int
        let primaryCenterX: Double
        let primaryCenterY: Double
        let reportText: String
    }

    static func analyzeSaliencyHeatmap(
        _ file: IntentFile,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> SaliencyHeatmapOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "png")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "photo")
        let ciContext = CIContext(options: [.workingColorSpace: CGColorSpaceCreateDeviceRGB()])
        guard let baseCI = CIImage(contentsOf: src.url, options: [.applyOrientationProperty: true]),
              let baseCG = ciContext.createCGImage(baseCI, from: baseCI.extent) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        onSubProgress?(0.20)

        let request = VNGenerateAttentionBasedSaliencyImageRequest()
        let handler = VNImageRequestHandler(cgImage: baseCG, options: [:])
        try handler.perform([request])
        guard let observation = request.results?.first as? VNSaliencyImageObservation else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        onSubProgress?(0.55)

        let extent = baseCI.extent
        let rawMap = CIImage(cvPixelBuffer: observation.pixelBuffer)
        let scaledMap = rawMap.transformed(
            by: CGAffineTransform(
                scaleX: extent.width / max(1.0, rawMap.extent.width),
                y: extent.height / max(1.0, rawMap.extent.height)
            )
        )

        var heatmap = scaledMap
        if let falseColor = CIFilter(name: "CIFalseColor") {
            falseColor.setValue(scaledMap, forKey: kCIInputImageKey)
            falseColor.setValue(CIColor(red: 0.05, green: 0.12, blue: 0.45, alpha: 0.10), forKey: "inputColor0")
            falseColor.setValue(CIColor(red: 1.0, green: 0.22, blue: 0.10, alpha: 0.72), forKey: "inputColor1")
            if let colored = falseColor.outputImage {
                heatmap = colored
            }
        }
        let blended = heatmap.composited(over: baseCI).cropped(to: extent)
        guard let blendedCG = ciContext.createCGImage(blended, from: extent) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        // Draw Rule-of-Thirds grid + primary focal region boxes via CoreGraphics
        let w = blendedCG.width
        let h = blendedCG.height
        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        ctx.draw(blendedCG, in: CGRect(x: 0, y: 0, width: w, height: h))

        // Rule-of-thirds guides
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.35))
        ctx.setLineWidth(max(1.5, CGFloat(min(w, h)) * 0.002))
        for frac in [CGFloat(1.0 / 3.0), CGFloat(2.0 / 3.0)] {
            ctx.move(to: CGPoint(x: CGFloat(w) * frac, y: 0))
            ctx.addLine(to: CGPoint(x: CGFloat(w) * frac, y: CGFloat(h)))
            ctx.move(to: CGPoint(x: 0, y: CGFloat(h) * frac))
            ctx.addLine(to: CGPoint(x: CGFloat(w), y: CGFloat(h) * frac))
        }
        ctx.strokePath()

        let salientObjects = observation.salientObjects ?? []
        ctx.setStrokeColor(CGColor(red: 1.0, green: 0.88, blue: 0.15, alpha: 0.95))
        ctx.setLineWidth(max(3.0, CGFloat(min(w, h)) * 0.004))
        for obj in salientObjects {
            let box = obj.boundingBox
            let rect = CGRect(
                x: box.minX * CGFloat(w),
                y: box.minY * CGFloat(h),
                width: box.width * CGFloat(w),
                height: box.height * CGFloat(h)
            )
            ctx.stroke(rect)
        }

        guard let finalCG = ctx.makeImage() else { throw StudioAdvancedEngineError.imageProcessingFailed }
        let outURL = outputDir.appending(
            path: "\(stem)_saliency_heatmap_\(UUID().uuidString.prefix(6)).png",
            directoryHint: .notDirectory
        )
        try writeCGImage(finalCG, to: outURL, utType: UTType.png.identifier as CFString)
        onSubProgress?(1.0)

        let primaryBox = salientObjects.first?.boundingBox ?? CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        let cx = Double(primaryBox.midX) * 100.0
        let cy = Double(1.0 - primaryBox.midY) * 100.0
        let report = """
        ### Vision Attention Saliency & Composition Analysis — \(file.filename)
        - **Detected Focal Regions**: \(salientObjects.count)
        - **Primary Visual Center**: X \(String(format: "%.1f%%", cx)), Y \(String(format: "%.1f%%", cy)) (from top-left)
        - **Overlay**: Attention heatmap + Rule-of-Thirds guides + yellow focal bounding boxes
        """
        return SaliencyHeatmapOutput(
            output: makeOutputFile(url: outURL, filename: "\(stem)_saliency_heatmap.png"),
            focalRegionCount: salientObjects.count,
            primaryCenterX: cx,
            primaryCenterY: cy,
            reportText: report
        )
    }

    // MARK: - 19. Native Apple ImageIO Animated HEICS Sequence Builder (HEVC Still Sequence)

    static func createAnimatedHEICS(
        _ files: [IntentFile],
        fps: Double = 8.0,
        loopCount: Int = 0,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> StudioOutputFile {
        guard !files.isEmpty else { throw StudioAdvancedEngineError.imageProcessingFailed }
        let outputDir = try studioOutputDirectory()
        let clampedFPS = max(1.0, min(fps, 30.0))
        let delayTime = 1.0 / clampedFPS
        let clampedLoop = max(0, loopCount)
        let ciContext = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()])

        var cgFrames: [CGImage] = []
        var targetSize: CGSize?

        for (idx, file) in files.enumerated() {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }
            guard var img = CIImage(contentsOf: src.url, options: [.applyOrientationProperty: true]) else { continue }
            if let target = targetSize {
                let sx = target.width / max(1.0, img.extent.width)
                let sy = target.height / max(1.0, img.extent.height)
                img = img.transformed(by: CGAffineTransform(scaleX: sx, y: sy))
                img = img.cropped(to: CGRect(origin: .zero, size: target))
            } else {
                let w = min(2048.0, img.extent.width)
                let scale = w / max(1.0, img.extent.width)
                let h = max(1.0, (img.extent.height * scale).rounded())
                let size = CGSize(width: w.rounded(), height: h)
                targetSize = size
                if scale < 0.999 {
                    img = img.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                }
                img = img.cropped(to: CGRect(origin: .zero, size: size))
            }
            if let cg = ciContext.createCGImage(img, from: img.extent) {
                cgFrames.append(cg)
            }
            onSubProgress?(0.60 * Double(idx + 1) / Double(max(1, files.count)))
        }

        guard !cgFrames.isEmpty else { throw StudioAdvancedEngineError.imageProcessingFailed }
        let stem = safeStem(from: files[0].filename, fallback: "animation")
        let outURL = outputDir.appending(
            path: "\(stem)_animated_\(UUID().uuidString.prefix(6)).heics",
            directoryHint: .notDirectory
        )
        let heicsType = "public.heics" as CFString
        guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, heicsType, cgFrames.count, nil) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }

        let containerProps: [CFString: Any] = [
            kCGImagePropertyHEICSDictionary: [
                kCGImagePropertyHEICSLoopCount: clampedLoop
            ]
        ]
        CGImageDestinationSetProperties(dest, containerProps as CFDictionary)

        let frameProps: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.85,
            kCGImagePropertyHEICSDictionary: [
                kCGImagePropertyHEICSDelayTime: delayTime,
                kCGImagePropertyHEICSUnclampedDelayTime: delayTime
            ]
        ]
        for (idx, frame) in cgFrames.enumerated() {
            CGImageDestinationAddImage(dest, frame, frameProps as CFDictionary)
            onSubProgress?(0.60 + 0.35 * Double(idx + 1) / Double(cgFrames.count))
        }
        guard CGImageDestinationFinalize(dest) else { throw StudioAdvancedEngineError.imageProcessingFailed }
        onSubProgress?(1.0)
        return makeOutputFile(url: outURL, filename: "\(stem)_animated.heics")
    }

    private static func studioOutputDirectory() throws -> URL {
        let dir = URL.temporaryDirectory.appending(path: "StudioOutputs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: nil)
        return dir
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
        let tempURL = URL.temporaryDirectory.appending(
            path: "studio_imageio_in_\(UUID().uuidString.prefix(8)).\(ext)",
            directoryHint: .notDirectory
        )
        try file.data.write(to: tempURL, options: .atomic)
        return (tempURL, true)
    }

    private static func safeStem(from filename: String, fallback: String) -> String {
        let stem = URL(filePath: filename).deletingPathExtension().lastPathComponent
        return stem.isEmpty ? fallback : stem
    }

    // MARK: - 18. Shadows & Highlights Dynamic Range Recovery (CoreImage Metal)

    static func recoverPhotoShadowsHighlights(
        _ files: [IntentFile],
        shadowBoost: Double = 0.45,
        highlightRecovery: Double = 0.45,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [StudioOutputFile] {
        guard !files.isEmpty else { throw StudioAdvancedEngineError.imageProcessingFailed }
        let outputDir = try studioOutputDirectory()
        let ciContext = makeCIContext()
        let sBoost = Float(max(0.0, min(shadowBoost, 1.0)))
        let hRec = Float(max(0.0, min(highlightRecovery, 1.0)))
        var outputs: [StudioOutputFile] = []

        for (index, file) in files.enumerated() {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let cgImage: CGImage = try SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let cg = loadOrientedCGImage(from: src.url, ciContext: ciContext) else {
                    throw StudioAdvancedEngineError.imageProcessingFailed
                }
                return cg
            }
            var img = CIImage(cgImage: cgImage)
            let extent = img.extent

            let hs = CIFilter.highlightShadowAdjust()
            hs.inputImage = img
            hs.shadowAmount = sBoost * 0.85
            hs.highlightAmount = max(0.15, 1.0 - hRec * 0.72)
            hs.radius = 8.0
            if let out = hs.outputImage?.cropped(to: extent) {
                img = out
            }

            // Subtle S-curve midtone contrast preservation so lifted shadows stay punchy
            let curve = CIFilter.toneCurve()
            curve.inputImage = img
            curve.point0 = CGPoint(x: 0.0, y: 0.0)
            curve.point1 = CGPoint(x: 0.25, y: 0.25 + Double(sBoost) * 0.03)
            curve.point2 = CGPoint(x: 0.50, y: 0.50)
            curve.point3 = CGPoint(x: 0.75, y: 0.75 - Double(hRec) * 0.025)
            curve.point4 = CGPoint(x: 1.0, y: 1.0)
            if let out = curve.outputImage?.cropped(to: extent) {
                img = out
            }

            let stem = safeStem(from: file.filename, fallback: "photo")
            let outURL = outputDir.appending(path: "\(stem)_recovered_\(UUID().uuidString.prefix(5)).png", directoryHint: .notDirectory)
            guard let outCG = ciContext.createCGImage(img, from: extent), let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            CGImageDestinationAddImage(dest, outCG, nil)
            guard CGImageDestinationFinalize(dest) else { throw StudioAdvancedEngineError.imageProcessingFailed }
            outputs.append(makeOutputFile(url: outURL, filename: outURL.lastPathComponent))
            onSubProgress?(Double(index + 1) / Double(files.count))
        }
        return outputs
    }

    // MARK: - 19. Selective Color Hue Replacement (3D Metal CIColorCubeWithColorSpace)

    static func replacePhotoColorHue(
        _ files: [IntentFile],
        targetHueDegrees: Double,
        hueShiftDegrees: Double,
        saturationScale: Double = 1.05,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [StudioOutputFile] {
        guard !files.isEmpty else { throw StudioAdvancedEngineError.imageProcessingFailed }
        let outputDir = try studioOutputDirectory()
        let ciContext = makeCIContext()

        let dim = 32
        let normTarget = ((targetHueDegrees.truncatingRemainder(dividingBy: 360.0)) + 360.0).truncatingRemainder(dividingBy: 360.0) / 360.0
        let shiftNorm = hueShiftDegrees / 360.0
        let satScale = max(0.2, min(saturationScale, 2.0))
        let hueWindow = 32.0 / 360.0

        var cube = [Float](repeating: 0, count: dim * dim * dim * 4)
        var offset = 0
        for b in 0..<dim {
            let bf = Double(b) / Double(dim - 1)
            for g in 0..<dim {
                let gf = Double(g) / Double(dim - 1)
                for r in 0..<dim {
                    let rf = Double(r) / Double(dim - 1)
                    let maxC = max(rf, max(gf, bf))
                    let minC = min(rf, min(gf, bf))
                    let delta = maxC - minC
                    var outR = rf, outG = gf, outB = bf
                    if delta > 0.001, maxC > 0.04 {
                        var h: Double
                        if maxC == rf {
                            h = ((gf - bf) / delta).truncatingRemainder(dividingBy: 6.0)
                        } else if maxC == gf {
                            h = (bf - rf) / delta + 2.0
                        } else {
                            h = (rf - gf) / delta + 4.0
                        }
                        h /= 6.0
                        if h < 0 { h += 1.0 }
                        let s = delta / maxC
                        if s > 0.14 {
                            var dist = abs(h - normTarget)
                            if dist > 0.5 { dist = 1.0 - dist }
                            if dist < hueWindow {
                                let t = 1.0 - (dist / hueWindow)
                                let weight = t * t * (3.0 - 2.0 * t) * min(1.0, (s - 0.14) / 0.2)
                                var newH = (h + shiftNorm * weight).truncatingRemainder(dividingBy: 1.0)
                                if newH < 0 { newH += 1.0 }
                                let newS = max(0.0, min(1.0, s * (1.0 + (satScale - 1.0) * weight)))
                                let c = maxC * newS
                                let x = c * (1.0 - abs((newH * 6.0).truncatingRemainder(dividingBy: 2.0) - 1.0))
                                let m = maxC - c
                                let sector = Int(floor(newH * 6.0)) % 6
                                switch sector {
                                case 0: outR = c + m; outG = x + m; outB = m
                                case 1: outR = x + m; outG = c + m; outB = m
                                case 2: outR = m; outG = c + m; outB = x + m
                                case 3: outR = m; outG = x + m; outB = c + m
                                case 4: outR = x + m; outG = m; outB = c + m
                                default: outR = c + m; outG = m; outB = x + m
                                }
                            }
                        }
                    }
                    cube[offset] = Float(outR)
                    cube[offset + 1] = Float(outG)
                    cube[offset + 2] = Float(outB)
                    cube[offset + 3] = 1.0
                    offset += 4
                }
            }
        }
        let cubeData = cube.withUnsafeBufferPointer { Data(buffer: $0) }
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        var outputs: [StudioOutputFile] = []

        for (index, file) in files.enumerated() {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let cgImage: CGImage = try SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let cg = loadOrientedCGImage(from: src.url, ciContext: ciContext) else {
                    throw StudioAdvancedEngineError.imageProcessingFailed
                }
                return cg
            }
            let inputCI = CIImage(cgImage: cgImage)
            let cubeFilter = CIFilter.colorCubeWithColorSpace()
            cubeFilter.inputImage = inputCI
            cubeFilter.cubeDimension = Float(dim)
            cubeFilter.cubeData = cubeData
            cubeFilter.colorSpace = sRGB
            guard let outCI = cubeFilter.outputImage?.cropped(to: inputCI.extent),
                  let outCG = ciContext.createCGImage(outCI, from: inputCI.extent) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            let stem = safeStem(from: file.filename, fallback: "photo")
            let outURL = outputDir.appending(path: "\(stem)_hue_shifted_\(UUID().uuidString.prefix(5)).png", directoryHint: .notDirectory)
            guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            CGImageDestinationAddImage(dest, outCG, nil)
            guard CGImageDestinationFinalize(dest) else { throw StudioAdvancedEngineError.imageProcessingFailed }
            outputs.append(makeOutputFile(url: outURL, filename: outURL.lastPathComponent))
            onSubProgress?(Double(index + 1) / Double(files.count))
        }
        return outputs
    }

    // MARK: - 20. Accelerate vImage RGB/Luminance Histogram & Clipping QC

    struct ImageHistogramQCOutput: Sendable {
        let output: StudioOutputFile
        let reportText: String
        let shadowClipPercent: Double
        let highlightClipPercent: Double
    }

    static func analyzeImageHistogramQC(
        _ file: IntentFile,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> ImageHistogramQCOutput {
        let outputDir = try studioOutputDirectory()
        let ciContext = makeCIContext()
        let src = try materialize(file, fallbackExtension: "png")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }
        onSubProgress?(0.15)

        let cgImage: CGImage = try SecurityScopedResourceAccess.withAccess(to: src.url) {
            guard let cg = loadOrientedCGImage(from: src.url, ciContext: ciContext) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            return cg
        }
        let w = cgImage.width
        let h = cgImage.height
        let bytesPerRow = w * 4
        var pixels = [UInt8](repeating: 0, count: h * bytesPerRow)
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let ok = pixels.withUnsafeMutableBytes { buf -> Bool in
            guard let base = buf.baseAddress,
                  let ctx = CGContext(data: base, width: w, height: h, bitsPerComponent: 8, bytesPerRow: bytesPerRow, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else {
                return false
            }
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { throw StudioAdvancedEngineError.imageProcessingFailed }

        var histA = [vImagePixelCount](repeating: 0, count: 256)
        var histR = [vImagePixelCount](repeating: 0, count: 256)
        var histG = [vImagePixelCount](repeating: 0, count: 256)
        var histB = [vImagePixelCount](repeating: 0, count: 256)
        let err = pixels.withUnsafeMutableBytes { buf -> vImage_Error in
            var vBuf = vImage_Buffer(data: buf.baseAddress, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: bytesPerRow)
            return histA.withUnsafeMutableBufferPointer { pA in
                histR.withUnsafeMutableBufferPointer { pR in
                    histG.withUnsafeMutableBufferPointer { pG in
                        histB.withUnsafeMutableBufferPointer { pB in
                            var ptrs: [UnsafeMutablePointer<vImagePixelCount>?] = [pA.baseAddress, pR.baseAddress, pG.baseAddress, pB.baseAddress]
                            return ptrs.withUnsafeMutableBufferPointer { pArr in
                                vImageHistogramCalculation_ARGB8888(&vBuf, pArr.baseAddress!, vImage_Flags(kvImageNoFlags))
                            }
                        }
                    }
                }
            }
        }
        guard err == kvImageNoError else { throw StudioAdvancedEngineError.imageProcessingFailed }
        onSubProgress?(0.55)

        let totalPixels = max(1.0, Double(w * h))
        var histLuma = [Double](repeating: 0, count: 256)
        var sumLuma = 0.0
        for i in 0..<256 {
            let l = 0.2126 * Double(histR[i]) + 0.7152 * Double(histG[i]) + 0.0722 * Double(histB[i])
            histLuma[i] = l
            sumLuma += Double(i) * l
        }
        let meanLuma = sumLuma / totalPixels
        let shadowBins = (0...2).reduce(0.0) { $0 + histLuma[$1] }
        let highlightBins = (253...255).reduce(0.0) { $0 + histLuma[$1] }
        let shadowClipPct = (shadowBins / totalPixels) * 100.0
        let highlightClipPct = (highlightBins / totalPixels) * 100.0
        let peakBin = max(1.0, max(Double(histR.max() ?? 1), max(Double(histG.max() ?? 1), max(Double(histB.max() ?? 1), histLuma.max() ?? 1.0))))

        // Render 1200x720 RGB + Luminance Histogram PNG
        let chartW = 1200, chartH = 720
        guard let ctx = CGContext(data: nil, width: chartW, height: chartH, bitsPerComponent: 8, bytesPerRow: chartW * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        ctx.setFillColor(CGColor(red: 0.07, green: 0.08, blue: 0.11, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: chartW, height: chartH))

        let padL: CGFloat = 64, padR: CGFloat = 40, padB: CGFloat = 72, padT: CGFloat = 80
        let plotW = CGFloat(chartW) - padL - padR
        let plotH = CGFloat(chartH) - padB - padT

        // Gridlines
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.12))
        ctx.setLineWidth(1)
        for q in 0...4 {
            let gx = padL + plotW * CGFloat(q) / 4.0
            ctx.move(to: CGPoint(x: gx, y: padB))
            ctx.addLine(to: CGPoint(x: gx, y: padB + plotH))
            let gy = padB + plotH * CGFloat(q) / 4.0
            ctx.move(to: CGPoint(x: padL, y: gy))
            ctx.addLine(to: CGPoint(x: padL + plotW, y: gy))
        }
        ctx.strokePath()

        func drawChannel(_ values: [Double], fill: CGColor, stroke: CGColor) {
            ctx.beginPath()
            ctx.move(to: CGPoint(x: padL, y: padB))
            for i in 0..<256 {
                let x = padL + (CGFloat(i) / 255.0) * plotW
                let y = padB + CGFloat(min(1.0, values[i] / peakBin)) * plotH
                ctx.addLine(to: CGPoint(x: x, y: y))
            }
            ctx.addLine(to: CGPoint(x: padL + plotW, y: padB))
            ctx.closePath()
            ctx.setFillColor(fill)
            ctx.fillPath()

            ctx.beginPath()
            for i in 0..<256 {
                let x = padL + (CGFloat(i) / 255.0) * plotW
                let y = padB + CGFloat(min(1.0, values[i] / peakBin)) * plotH
                if i == 0 { ctx.move(to: CGPoint(x: x, y: y)) } else { ctx.addLine(to: CGPoint(x: x, y: y)) }
            }
            ctx.setStrokeColor(stroke)
            ctx.setLineWidth(2.0)
            ctx.strokePath()
        }

        drawChannel(histLuma, fill: CGColor(red: 0.9, green: 0.92, blue: 0.96, alpha: 0.16), stroke: CGColor(red: 0.95, green: 0.96, blue: 1.0, alpha: 0.85))
        drawChannel(histR.map(Double.init), fill: CGColor(red: 1.0, green: 0.28, blue: 0.28, alpha: 0.20), stroke: CGColor(red: 1.0, green: 0.32, blue: 0.32, alpha: 0.9))
        drawChannel(histG.map(Double.init), fill: CGColor(red: 0.25, green: 0.92, blue: 0.45, alpha: 0.18), stroke: CGColor(red: 0.28, green: 0.95, blue: 0.48, alpha: 0.9))
        drawChannel(histB.map(Double.init), fill: CGColor(red: 0.28, green: 0.58, blue: 1.0, alpha: 0.20), stroke: CGColor(red: 0.35, green: 0.65, blue: 1.0, alpha: 0.9))

        guard let outCG = ctx.makeImage() else { throw StudioAdvancedEngineError.imageProcessingFailed }
        let stem = safeStem(from: file.filename, fallback: "image")
        let outURL = outputDir.appending(path: "\(stem)_histogram_qc_\(UUID().uuidString.prefix(5)).png", directoryHint: .notDirectory)
        guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        CGImageDestinationAddImage(dest, outCG, nil)
        guard CGImageDestinationFinalize(dest) else { throw StudioAdvancedEngineError.imageProcessingFailed }
        onSubProgress?(1.0)

        let verdict: String
        if shadowClipPct > 5.0 && highlightClipPct > 5.0 {
            verdict = "High contrast — both shadow and highlight clipping detected (>5%)."
        } else if highlightClipPct > 3.0 {
            verdict = "Highlight clipping warning — consider recoverShadowsHighlights."
        } else if shadowClipPct > 5.0 {
            verdict = "Crushed shadows detected — consider lifting shadows."
        } else {
            verdict = "Well-balanced dynamic range with minimal clipping."
        }
        let report = """
        ### Image Histogram & Clipping QC (Accelerate vImage)
        - **File**: `\(file.filename)` (\(w)×\(h) px)
        - **Mean Luminance**: \(String(format: "%.1f / 255", meanLuma))
        - **Shadow Clipping (0–2)**: \(String(format: "%.2f%%", shadowClipPct))
        - **Highlight Clipping (253–255)**: \(String(format: "%.2f%%", highlightClipPct))
        - **QC Assessment**: \(verdict)
        """
        return ImageHistogramQCOutput(
            output: makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
            reportText: report,
            shadowClipPercent: shadowClipPct,
            highlightClipPercent: highlightClipPct
        )
    }

    // MARK: - 21. Metal CoreImage Photo Lens Chromatic Aberration & Vignette Correction

    static func correctPhotoLensAberration(
        _ files: [IntentFile],
        chromaticShiftPx: Double = 1.8,
        vignetteCorrection: Double = 0.45,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [StudioOutputFile] {
        guard !files.isEmpty else { throw StudioAdvancedEngineError.imageProcessingFailed }
        let outputDir = try studioOutputDirectory()
        let ciContext = makeCIContext()
        let shiftPx = max(0.0, min(chromaticShiftPx, 8.0))
        let vigLift = max(0.0, min(vignetteCorrection, 1.0))
        var outputs: [StudioOutputFile] = []

        for (index, file) in files.enumerated() {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let cgImage: CGImage = try SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let cg = loadOrientedCGImage(from: src.url, ciContext: ciContext) else {
                    throw StudioAdvancedEngineError.imageProcessingFailed
                }
                return cg
            }
            var img = CIImage(cgImage: cgImage)
            let extent = img.extent
            let cx = extent.midX
            let cy = extent.midY
            let maxDim = max(100.0, Double(max(extent.width, extent.height)))

            // 1. Lateral Chromatic Aberration (R/B radial realignment around optical center)
            if shiftPx > 0.05 {
                let scaleDelta = shiftPx / (maxDim * 0.5)
                func centeredScale(_ input: CIImage, factor: CGFloat) -> CIImage {
                    let t = CGAffineTransform(translationX: cx, y: cy)
                        .scaledBy(x: factor, y: factor)
                        .translatedBy(x: -cx, y: -cy)
                    return input.clampedToExtent().transformed(by: t).cropped(to: extent)
                }

                let rOnly = CIFilter.colorMatrix()
                rOnly.inputImage = centeredScale(img, factor: CGFloat(1.0 - scaleDelta))
                rOnly.rVector = CIVector(x: 1, y: 0, z: 0, w: 0)
                rOnly.gVector = CIVector(x: 0, y: 0, z: 0, w: 0)
                rOnly.bVector = CIVector(x: 0, y: 0, z: 0, w: 0)
                rOnly.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)

                let gOnly = CIFilter.colorMatrix()
                gOnly.inputImage = img
                gOnly.rVector = CIVector(x: 0, y: 0, z: 0, w: 0)
                gOnly.gVector = CIVector(x: 0, y: 1, z: 0, w: 0)
                gOnly.bVector = CIVector(x: 0, y: 0, z: 0, w: 0)
                gOnly.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)

                let bOnly = CIFilter.colorMatrix()
                bOnly.inputImage = centeredScale(img, factor: CGFloat(1.0 + scaleDelta))
                bOnly.rVector = CIVector(x: 0, y: 0, z: 0, w: 0)
                bOnly.gVector = CIVector(x: 0, y: 0, z: 0, w: 0)
                bOnly.bVector = CIVector(x: 0, y: 0, z: 1, w: 0)
                bOnly.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)

                if let rImg = rOnly.outputImage, let gImg = gOnly.outputImage, let bImg = bOnly.outputImage {
                    let rg = CIFilter.additionCompositing()
                    rg.inputImage = rImg
                    rg.backgroundImage = gImg
                    if let rgOut = rg.outputImage {
                        let rgb = CIFilter.additionCompositing()
                        rgb.inputImage = bImg
                        rgb.backgroundImage = rgOut
                        if let merged = rgb.outputImage?.cropped(to: extent) {
                            img = merged
                        }
                    }
                }
            }

            // 2. Inverse Radial Vignette Illumination Lift
            if vigLift > 0.02 {
                let lifted = CIFilter.exposureAdjust()
                lifted.inputImage = img
                lifted.ev = Float(vigLift * 0.85)

                let rad = CIFilter.radialGradient()
                rad.center = CGPoint(x: cx, y: cy)
                rad.radius0 = Float(min(extent.width, extent.height) * 0.34)
                rad.radius1 = Float(hypot(extent.width, extent.height) * 0.52)
                rad.color0 = CIColor(red: 0, green: 0, blue: 0, alpha: 1)
                rad.color1 = CIColor(red: 1, green: 1, blue: 1, alpha: 1)

                if let liftedOut = lifted.outputImage?.cropped(to: extent),
                   let maskOut = rad.outputImage?.cropped(to: extent) {
                    let blend = CIFilter.blendWithMask()
                    blend.inputImage = liftedOut
                    blend.backgroundImage = img
                    blend.maskImage = maskOut
                    if let out = blend.outputImage?.cropped(to: extent) {
                        img = out
                    }
                }
            }

            let stem = safeStem(from: file.filename, fallback: "photo")
            let outURL = outputDir.appending(path: "\(stem)_lens_fixed_\(UUID().uuidString.prefix(5)).png", directoryHint: .notDirectory)
            guard let outCG = ciContext.createCGImage(img, from: extent),
                  let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            CGImageDestinationAddImage(dest, outCG, nil)
            guard CGImageDestinationFinalize(dest) else { throw StudioAdvancedEngineError.imageProcessingFailed }
            outputs.append(makeOutputFile(url: outURL, filename: outURL.lastPathComponent))
            onSubProgress?(Double(index + 1) / Double(files.count))
        }
        return outputs
    }

    // MARK: - 22. Metal CoreImage Luminance-Targeted Sharpen & Clarity

    static func sharpenPhotoClarity(
        _ files: [IntentFile],
        amount: Double = 0.55,
        radius: Double = 1.6,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [StudioOutputFile] {
        guard !files.isEmpty else { throw StudioAdvancedEngineError.imageProcessingFailed }
        let outputDir = try studioOutputDirectory()
        let ciContext = makeCIContext()
        let amt = Float(max(0.1, min(amount, 2.0)))
        let rad = Float(max(0.4, min(radius, 8.0)))
        var outputs: [StudioOutputFile] = []

        for (index, file) in files.enumerated() {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let cgImage: CGImage = try SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let cg = loadOrientedCGImage(from: src.url, ciContext: ciContext) else {
                    throw StudioAdvancedEngineError.imageProcessingFailed
                }
                return cg
            }
            var img = CIImage(cgImage: cgImage)
            let extent = img.extent

            // 1. Luminance-only detail sharpening (avoids amplifying chroma color noise)
            let sharp = CIFilter.sharpenLuminance()
            sharp.inputImage = img
            sharp.sharpness = amt * 0.72
            sharp.radius = rad
            if let out = sharp.outputImage?.cropped(to: extent) { img = out }

            // 2. Subtle local clarity micro-contrast
            let clarity = CIFilter.unsharpMask()
            clarity.inputImage = img
            clarity.radius = max(8.0, rad * 8.0)
            clarity.intensity = min(0.65, amt * 0.25)
            if let out = clarity.outputImage?.cropped(to: extent) { img = out }

            let stem = safeStem(from: file.filename, fallback: "photo")
            let outURL = outputDir.appending(path: "\(stem)_sharpened_\(UUID().uuidString.prefix(5)).png", directoryHint: .notDirectory)
            guard let outCG = ciContext.createCGImage(img, from: extent),
                  let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            CGImageDestinationAddImage(dest, outCG, nil)
            guard CGImageDestinationFinalize(dest) else { throw StudioAdvancedEngineError.imageProcessingFailed }
            outputs.append(makeOutputFile(url: outURL, filename: outURL.lastPathComponent))
            onSubProgress?(Double(index + 1) / Double(files.count))
        }
        return outputs
    }

    // MARK: - 23. Metal CoreImage Highlight/Shadow Dual-Color Split Toning

    static func applyPhotoSplitToning(
        _ files: [IntentFile],
        highlightHex: String = "#FFD28A",
        shadowHex: String = "#1D4E89",
        balance: Double = 0.0,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [StudioOutputFile] {
        guard !files.isEmpty else { throw StudioAdvancedEngineError.imageProcessingFailed }
        let outputDir = try studioOutputDirectory()
        let ciContext = makeCIContext()
        let bal = max(-1.0, min(balance, 1.0))

        func parseHex(_ hex: String, fallback: (CGFloat, CGFloat, CGFloat)) -> CIColor {
            let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
            guard cleaned.count == 6, let val = UInt32(cleaned, radix: 16) else {
                return CIColor(red: fallback.0, green: fallback.1, blue: fallback.2, alpha: 0.42)
            }
            let r = CGFloat((val >> 16) & 0xFF) / 255.0
            let g = CGFloat((val >> 8) & 0xFF) / 255.0
            let b = CGFloat(val & 0xFF) / 255.0
            return CIColor(red: r, green: g, blue: b, alpha: 0.42)
        }

        let hiColor = parseHex(highlightHex, fallback: (1.0, 0.82, 0.54))
        let shColor = parseHex(shadowHex, fallback: (0.11, 0.31, 0.54))
        var outputs: [StudioOutputFile] = []

        for (index, file) in files.enumerated() {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let cgImage: CGImage = try SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let cg = loadOrientedCGImage(from: src.url, ciContext: ciContext) else {
                    throw StudioAdvancedEngineError.imageProcessingFailed
                }
                return cg
            }
            let img = CIImage(cgImage: cgImage)
            let extent = img.extent

            // Build luminance mask shifted by balance pivot
            let gray = CIFilter.colorControls()
            gray.inputImage = img
            gray.saturation = 0.0
            var lumaMask = gray.outputImage?.cropped(to: extent) ?? img
            let pivot = 0.5 - bal * 0.25
            let curve = CIFilter.toneCurve()
            curve.inputImage = lumaMask
            curve.point0 = CGPoint(x: 0.0, y: 0.0)
            curve.point1 = CGPoint(x: max(0.08, pivot * 0.5), y: 0.15)
            curve.point2 = CGPoint(x: pivot, y: 0.50)
            curve.point3 = CGPoint(x: min(0.92, pivot + (1.0 - pivot) * 0.5), y: 0.85)
            curve.point4 = CGPoint(x: 1.0, y: 1.0)
            if let cOut = curve.outputImage?.cropped(to: extent) { lumaMask = cOut }

            let hiOverlay = CIImage(color: hiColor).cropped(to: extent)
            let shOverlay = CIImage(color: shColor).cropped(to: extent)

            let tintMap = CIFilter.blendWithMask()
            tintMap.inputImage = hiOverlay
            tintMap.backgroundImage = shOverlay
            tintMap.maskImage = lumaMask

            var graded = img
            if let mapImg = tintMap.outputImage?.cropped(to: extent) {
                let soft = CIFilter.softLightBlendMode()
                soft.inputImage = mapImg
                soft.backgroundImage = img
                if let out = soft.outputImage?.cropped(to: extent) {
                    graded = out
                }
            }

            let stem = safeStem(from: file.filename, fallback: "photo")
            let outURL = outputDir.appending(path: "\(stem)_split_tone_\(UUID().uuidString.prefix(5)).png", directoryHint: .notDirectory)
            guard let outCG = ciContext.createCGImage(graded, from: extent),
                  let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            CGImageDestinationAddImage(dest, outCG, nil)
            guard CGImageDestinationFinalize(dest) else { throw StudioAdvancedEngineError.imageProcessingFailed }
            outputs.append(makeOutputFile(url: outURL, filename: outURL.lastPathComponent))
            onSubProgress?(Double(index + 1) / Double(files.count))
        }
        return outputs
    }

    // MARK: - 24. Accelerate vDSP Photo Sharpness Focus Heatmap & Wide-Gamut QC

    struct PhotoSharpnessGamutQCOutput: Sendable {
        let output: StudioOutputFile
        let reportText: String
        let sharpnessScore: Double
        let wideGamutPercent: Double
    }

    static func analyzePhotoSharpnessAndGamutQC(
        _ file: IntentFile,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> PhotoSharpnessGamutQCOutput {
        let outputDir = try studioOutputDirectory()
        let ciContext = makeCIContext()
        let src = try materialize(file, fallbackExtension: "png")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let cgImage: CGImage = try SecurityScopedResourceAccess.withAccess(to: src.url) {
            guard let cg = loadOrientedCGImage(from: src.url, ciContext: ciContext) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            return cg
        }
        onSubProgress?(0.20)

        let origW = cgImage.width
        let origH = cgImage.height
        let bpc = cgImage.bitsPerComponent
        let spaceName = (cgImage.colorSpace?.name as String?) ?? "RGB"
        let isWideGamutSpace = spaceName.localizedCaseInsensitiveContains("P3")
            || spaceName.localizedCaseInsensitiveContains("2020")
            || spaceName.localizedCaseInsensitiveContains("AdobeRGB")
            || spaceName.localizedCaseInsensitiveContains("Extended")

        // Downsample to analysis canvas (max 512px) for fast Laplacian variance & wide-gamut scan
        let scale = min(1.0, 512.0 / Double(max(1, max(origW, origH))))
        let w = max(32, Int(Double(origW) * scale))
        let h = max(32, Int(Double(origH) * scale))

        let p3Space = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        guard let scanCtx = CGContext(
            data: &rgba,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: p3Space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw StudioAdvancedEngineError.imageProcessingFailed }
        scanCtx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))

        // Build luminance array + estimate out-of-sRGB Display P3 wide-gamut pixel coverage
        var luma = [Float](repeating: 0, count: w * h)
        var wideGamutPixels = 0
        for p in 0..<(w * h) {
            let r = Float(rgba[p * 4]) / 255.0
            let g = Float(rgba[p * 4 + 1]) / 255.0
            let b = Float(rgba[p * 4 + 2]) / 255.0
            luma[p] = 0.2126 * r + 0.7152 * g + 0.0722 * b
            if isWideGamutSpace {
                // Convert Display P3 linear approximation to sRGB matrix to detect pixels outside [0, 1] sRGB cube
                let sr = 1.2249 * r - 0.2247 * g
                let sg = -0.0420 * r + 1.0419 * g
                let sb = -0.0197 * r - 0.0786 * g + 1.0979 * b
                if sr < -0.01 || sr > 1.01 || sg < -0.01 || sg > 1.01 || sb < -0.01 || sb > 1.01 {
                    wideGamutPixels += 1
                }
            }
        }
        let wideGamutPct = (Double(wideGamutPixels) / Double(max(1, w * h))) * 100.0

        // Compute 3x3 Laplacian response magnitude per pixel & 8x6 spatial focus grid
        let gridCols = 8, gridRows = 6
        var cellEnergy = [Double](repeating: 0, count: gridCols * gridRows)
        var cellCount = [Int](repeating: 0, count: gridCols * gridRows)
        var lapVals = [Float](repeating: 0, count: w * h)

        for y in 1..<(h - 1) {
            let rowOff = y * w
            let gr = min(gridRows - 1, (y * gridRows) / h)
            for x in 1..<(w - 1) {
                let lap = -4.0 * luma[rowOff + x]
                    + luma[rowOff + x - 1] + luma[rowOff + x + 1]
                    + luma[rowOff - w + x] + luma[rowOff + w + x]
                let sq = lap * lap
                lapVals[rowOff + x] = abs(lap)
                let gc = min(gridCols - 1, (x * gridCols) / w)
                cellEnergy[gr * gridCols + gc] += Double(sq)
                cellCount[gr * gridCols + gc] += 1
            }
        }
        var meanLap: Float = 0
        var rmsLap: Float = 0
        vDSP_meanv(lapVals, 1, &meanLap, vDSP_Length(w * h))
        vDSP_rmsqv(lapVals, 1, &rmsLap, vDSP_Length(w * h))
        // Normalize Laplacian RMS to an intuitive 0–100 sharpness score
        let sharpnessScore = max(0.0, min(100.0, Double(rmsLap) * 520.0))
        onSubProgress?(0.65)

        // Render 1200x720 Focus Sharpness Heatmap Overlay PNG
        let outW = 1200
        let outH = max(480, min(900, Int((Double(outW) * Double(origH) / Double(max(1, origW))).rounded())))
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: outW, height: outH, bitsPerComponent: 8, bytesPerRow: outW * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: outW, height: outH))

        let cellAvg = (0..<(gridCols * gridRows)).map { idx -> Double in
            cellCount[idx] > 0 ? (cellEnergy[idx] / Double(cellCount[idx])) : 0.0
        }
        let maxCell = max(1e-6, cellAvg.max() ?? 1e-6)
        let tileW = CGFloat(outW) / CGFloat(gridCols)
        let tileH = CGFloat(outH) / CGFloat(gridRows)

        for r in 0..<gridRows {
            for c in 0..<gridCols {
                let norm = min(1.0, sqrt(cellAvg[r * gridCols + c] / maxCell))
                // Flip Y for CoreGraphics bottom-left coordinates
                let cgRow = (gridRows - 1) - r
                let rect = CGRect(x: CGFloat(c) * tileW, y: CGFloat(cgRow) * tileH, width: tileW, height: tileH)
                let fill: CGColor
                if norm >= 0.65 {
                    fill = CGColor(red: 0.16, green: 0.92, blue: 0.45, alpha: CGFloat(0.18 + 0.28 * norm))
                } else if norm >= 0.35 {
                    fill = CGColor(red: 0.98, green: 0.78, blue: 0.18, alpha: CGFloat(0.14 + 0.20 * norm))
                } else {
                    fill = CGColor(red: 0.95, green: 0.28, blue: 0.32, alpha: 0.16)
                }
                ctx.setFillColor(fill)
                ctx.fill(rect)
                ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.18))
                ctx.setLineWidth(1.0)
                ctx.stroke(rect)
            }
        }

        guard let outCG = ctx.makeImage() else { throw StudioAdvancedEngineError.imageProcessingFailed }
        let stem = safeStem(from: file.filename, fallback: "photo")
        let outURL = outputDir.appending(path: "\(stem)_sharpness_qc_\(UUID().uuidString.prefix(5)).png", directoryHint: .notDirectory)
        guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        CGImageDestinationAddImage(dest, outCG, nil)
        guard CGImageDestinationFinalize(dest) else { throw StudioAdvancedEngineError.imageProcessingFailed }
        onSubProgress?(1.0)

        let focusVerdict: String
        if sharpnessScore >= 65.0 {
            focusVerdict = "Tack-sharp critical focus"
        } else if sharpnessScore >= 35.0 {
            focusVerdict = "Acceptable sharpness (moderate detail or shallow depth of field)"
        } else {
            focusVerdict = "Soft focus or motion blur detected — consider sharpenClarity"
        }
        let report = """
        ### Photo Focus Sharpness & Wide-Gamut QC (Accelerate vDSP)
        - **File**: `\(file.filename)` (\(origW)×\(origH) px · \(bpc)-bit/channel)
        - **Color Space**: `\(spaceName)`
        - **Focus Sharpness Score**: **\(String(format: "%.1f / 100", sharpnessScore))** (\(focusVerdict))
        - **Display P3 Wide-Gamut Coverage (out-of-sRGB)**: **\(String(format: "%.2f%%", wideGamutPct))**
        - **Heatmap Overlay**: Green = peak crisp focus zones · Amber = mid detail · Red = soft / bokeh regions
        """
        return PhotoSharpnessGamutQCOutput(
            output: makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
            reportText: report,
            sharpnessScore: sharpnessScore,
            wideGamutPercent: wideGamutPct
        )
    }

    // MARK: - 29. Metal CoreImage Orton Dreamy Highlight Glow Effect

    static func applyPhotoOrtonGlow(
        _ files: [IntentFile],
        radius: Double = 18.0,
        strength: Double = 0.55,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [StudioOutputFile] {
        guard !files.isEmpty else { throw StudioAdvancedEngineError.imageProcessingFailed }
        let outputDir = try studioOutputDirectory()
        let ciContext = makeCIContext()
        let blurRadius = Float(max(4.0, min(radius, 60.0)))
        let mixAmt = CGFloat(max(0.15, min(strength, 1.0)))
        var outputs: [StudioOutputFile] = []

        for (index, file) in files.enumerated() {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let cgImage: CGImage = try SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let cg = loadOrientedCGImage(from: src.url, ciContext: ciContext) else {
                    throw StudioAdvancedEngineError.imageProcessingFailed
                }
                return cg
            }
            let base = CIImage(cgImage: cgImage)
            let extent = base.extent

            // Classic Orton: bright, slightly saturated dreamy bloom layer
            let exp = CIFilter.exposureAdjust()
            exp.inputImage = base
            exp.ev = 0.55
            var bloom = exp.outputImage?.cropped(to: extent) ?? base

            let sat = CIFilter.colorControls()
            sat.inputImage = bloom
            sat.saturation = 1.28
            sat.contrast = 1.12
            if let out = sat.outputImage?.cropped(to: extent) { bloom = out }

            let blur = CIFilter.gaussianBlur()
            blur.inputImage = bloom.clampedToExtent()
            blur.radius = blurRadius
            if let out = blur.outputImage?.cropped(to: extent) { bloom = out }

            let screen = CIFilter.screenBlendMode()
            screen.inputImage = bloom
            screen.backgroundImage = base
            let screened = screen.outputImage?.cropped(to: extent) ?? base

            // Blend Orton layer with original using strength alpha
            let alphaMatrix = CIFilter.colorMatrix()
            alphaMatrix.inputImage = screened
            alphaMatrix.aVector = CIVector(x: 0, y: 0, z: 0, w: mixAmt)
            let faded = alphaMatrix.outputImage?.cropped(to: extent) ?? screened

            let comp = CIFilter.sourceOverCompositing()
            comp.inputImage = faded
            comp.backgroundImage = base
            let finalImg = comp.outputImage?.cropped(to: extent) ?? base

            guard let outCG = ciContext.createCGImage(finalImg, from: extent) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            let stem = safeStem(from: file.filename, fallback: "photo")
            let outURL = outputDir.appending(path: "\(stem)_orton_\(UUID().uuidString.prefix(5)).png", directoryHint: .notDirectory)
            guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            CGImageDestinationAddImage(dest, outCG, nil)
            guard CGImageDestinationFinalize(dest) else { throw StudioAdvancedEngineError.imageProcessingFailed }
            outputs.append(makeOutputFile(url: outURL, filename: "\(stem)_orton.png"))
            onSubProgress?(Double(index + 1) / Double(files.count))
        }
        return outputs
    }

    // MARK: - 30. Metal CoreImage Architectural Perspective Keystone Correction

    static func correctPhotoPerspective(
        _ files: [IntentFile],
        verticalTilt: Double = 0.15,
        horizontalTilt: Double = 0.0,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [StudioOutputFile] {
        guard !files.isEmpty else { throw StudioAdvancedEngineError.imageProcessingFailed }
        let outputDir = try studioOutputDirectory()
        let ciContext = makeCIContext()
        let vTilt = max(-0.45, min(verticalTilt, 0.45))
        let hTilt = max(-0.45, min(horizontalTilt, 0.45))
        var outputs: [StudioOutputFile] = []

        for (index, file) in files.enumerated() {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let cgImage: CGImage = try SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let cg = loadOrientedCGImage(from: src.url, ciContext: ciContext) else {
                    throw StudioAdvancedEngineError.imageProcessingFailed
                }
                return cg
            }
            let img = CIImage(cgImage: cgImage)
            let w = img.extent.width
            let h = img.extent.height

            // Map inward source corners to correct converging verticals / horizontals cleanly
            let topInset = vTilt > 0 ? w * CGFloat(vTilt) * 0.35 : 0
            let botInset = vTilt < 0 ? w * CGFloat(-vTilt) * 0.35 : 0
            let rightInset = hTilt > 0 ? h * CGFloat(hTilt) * 0.35 : 0
            let leftInset = hTilt < 0 ? h * CGFloat(-hTilt) * 0.35 : 0

            let corr = CIFilter.perspectiveCorrection()
            corr.inputImage = img
            corr.topLeft = CGPoint(x: topInset, y: h - leftInset)
            corr.topRight = CGPoint(x: w - topInset, y: h - rightInset)
            corr.bottomLeft = CGPoint(x: botInset, y: leftInset)
            corr.bottomRight = CGPoint(x: w - botInset, y: rightInset)

            let corrected = corr.outputImage ?? img
            guard let outCG = ciContext.createCGImage(corrected, from: corrected.extent) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            let stem = safeStem(from: file.filename, fallback: "photo")
            let outURL = outputDir.appending(path: "\(stem)_perspective_\(UUID().uuidString.prefix(5)).png", directoryHint: .notDirectory)
            guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            CGImageDestinationAddImage(dest, outCG, nil)
            guard CGImageDestinationFinalize(dest) else { throw StudioAdvancedEngineError.imageProcessingFailed }
            outputs.append(makeOutputFile(url: outURL, filename: "\(stem)_perspective.png"))
            onSubProgress?(Double(index + 1) / Double(files.count))
        }
        return outputs
    }

    // MARK: - 31. Metal CoreImage RGB Channel Mixer & B&W / Infrared Film Filters

    static func applyPhotoChannelMixer(
        _ files: [IntentFile],
        preset: String = "bwRedFilter",
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [StudioOutputFile] {
        guard !files.isEmpty else { throw StudioAdvancedEngineError.imageProcessingFailed }
        let outputDir = try studioOutputDirectory()
        let ciContext = makeCIContext()
        let normPreset = preset.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var outputs: [StudioOutputFile] = []

        for (index, file) in files.enumerated() {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let cgImage: CGImage = try SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let cg = loadOrientedCGImage(from: src.url, ciContext: ciContext) else {
                    throw StudioAdvancedEngineError.imageProcessingFailed
                }
                return cg
            }
            let img = CIImage(cgImage: cgImage)
            let extent = img.extent

            let matrix = CIFilter.colorMatrix()
            matrix.inputImage = img
            switch normPreset {
            case "bworangefilter", "orange":
                let v = CIVector(x: 0.72, y: 0.38, z: -0.10, w: 0)
                matrix.rVector = v; matrix.gVector = v; matrix.bVector = v
            case "bwgreenfilter", "green":
                let v = CIVector(x: 0.20, y: 0.75, z: 0.05, w: 0)
                matrix.rVector = v; matrix.gVector = v; matrix.bVector = v
            case "infrared720nm", "infrared", "ir":
                // Classic Wood-effect 720nm IR: bright foliage (G), dark sky (B)
                let v = CIVector(x: -0.35, y: 1.55, z: -0.20, w: 0)
                matrix.rVector = v; matrix.gVector = v; matrix.bVector = v
            case "swapredblue", "swaprb":
                matrix.rVector = CIVector(x: 0, y: 0, z: 1, w: 0)
                matrix.gVector = CIVector(x: 0, y: 1, z: 0, w: 0)
                matrix.bVector = CIVector(x: 1, y: 0, z: 0, w: 0)
            case "tealgold", "tealorange":
                matrix.rVector = CIVector(x: 1.15, y: 0.12, z: -0.20, w: 0)
                matrix.gVector = CIVector(x: 0.02, y: 0.96, z: 0.06, w: 0)
                matrix.bVector = CIVector(x: -0.18, y: 0.25, z: 0.95, w: 0)
            default:
                // Classic B&W Red 25A filter (dramatic dark skies, high cloud contrast)
                let v = CIVector(x: 0.95, y: 0.20, z: -0.15, w: 0)
                matrix.rVector = v; matrix.gVector = v; matrix.bVector = v
            }

            let outImg = matrix.outputImage?.cropped(to: extent) ?? img
            guard let outCG = ciContext.createCGImage(outImg, from: extent) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            let stem = safeStem(from: file.filename, fallback: "photo")
            let outURL = outputDir.appending(path: "\(stem)_chmix_\(UUID().uuidString.prefix(5)).png", directoryHint: .notDirectory)
            guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            CGImageDestinationAddImage(dest, outCG, nil)
            guard CGImageDestinationFinalize(dest) else { throw StudioAdvancedEngineError.imageProcessingFailed }
            outputs.append(makeOutputFile(url: outURL, filename: "\(stem)_chmix.png"))
            onSubProgress?(Double(index + 1) / Double(files.count))
        }
        return outputs
    }

    // MARK: - 32. Accelerate vDSP Photo ISO Noise & 11-Zone Exposure QC

    struct PhotoNoiseExposureQCOutput: Sendable {
        let output: StudioOutputFile
        let reportText: String
        let noiseSigma: Double
        let exposureEVOffset: Double
    }

    static func analyzePhotoNoiseAndExposureQC(
        _ file: IntentFile,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> PhotoNoiseExposureQCOutput {
        let outputDir = try studioOutputDirectory()
        let ciContext = makeCIContext()
        let src = try materialize(file, fallbackExtension: "png")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "photo")
        let cgImage: CGImage = try SecurityScopedResourceAccess.withAccess(to: src.url) {
            guard let cg = loadOrientedCGImage(from: src.url, ciContext: ciContext) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            return cg
        }
        let origW = cgImage.width
        let origH = cgImage.height
        onSubProgress?(0.25)

        // Downsample to max 640px for fast vDSP luminance & Laplacian noise estimation
        let scale = min(1.0, 640.0 / Double(max(origW, origH)))
        let w = max(32, Int(Double(origW) * scale))
        let h = max(32, Int(Double(origH) * scale))
        let cs = CGColorSpaceCreateDeviceRGB()
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        guard let sampleCtx = CGContext(
            data: &rgba,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        sampleCtx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))

        let count = w * h
        var luma = [Float](repeating: 0, count: count)
        var zones = [Int](repeating: 0, count: 11) // Ansel Adams Zones 0..X
        var hiClip = 0
        var shClip = 0

        for i in 0..<count {
            let o = i * 4
            let y = 0.2126 * Float(rgba[o]) + 0.7152 * Float(rgba[o + 1]) + 0.0722 * Float(rgba[o + 2])
            luma[i] = y
            let z = min(10, max(0, Int((y / 255.0) * 11.0)))
            zones[z] += 1
            if y >= 250 { hiClip += 1 }
            if y <= 5 { shClip += 1 }
        }

        var meanLuma: Float = 0
        vDSP_meanv(luma, 1, &meanLuma, vDSP_Length(count))
        let exposureEVOffset = log2(max(0.05, Double(meanLuma) / 118.0))

        // Immerkaer fast 3x3 noise estimator (Laplacian MAD)
        var lapAbs: [Float] = []
        lapAbs.reserveCapacity((w - 2) * (h - 2))
        for y in 1..<(h - 1) {
            let row = y * w
            for x in 1..<(w - 1) {
                let c = luma[row + x]
                let n = luma[row - w + x]
                let s = luma[row + w + x]
                let l = luma[row + x - 1]
                let r = luma[row + x + 1]
                let nw = luma[row - w + x - 1]
                let ne = luma[row - w + x + 1]
                let sw = luma[row + w + x - 1]
                let se = luma[row + w + x + 1]
                let resp = abs(4.0 * c - 2.0 * (n + s + l + r) + (nw + ne + sw + se))
                lapAbs.append(resp)
            }
        }
        var meanLap: Float = 0
        vDSP_meanv(lapAbs, 1, &meanLap, vDSP_Length(max(1, lapAbs.count)))
        let noiseSigma = Double(meanLap) * sqrt(Double.pi / 2.0) / 6.0
        let hiClipPct = Double(hiClip) * 100.0 / Double(count)
        let shClipPct = Double(shClip) * 100.0 / Double(count)
        onSubProgress?(0.65)

        // Render dark-mode 11-Zone Exposure Distribution chart PNG
        let chartW = 1100, chartH = 500
        guard let ctx = CGContext(
            data: nil,
            width: chartW,
            height: chartH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        ctx.setFillColor(CGColor(red: 0.07, green: 0.08, blue: 0.11, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: chartW, height: chartH))

        let padL: CGFloat = 64, padR: CGFloat = 44, padB: CGFloat = 68, padT: CGFloat = 48
        let plotW = CGFloat(chartW) - padL - padR
        let plotH = CGFloat(chartH) - padB - padT
        ctx.setFillColor(CGColor(red: 0.11, green: 0.13, blue: 0.18, alpha: 1.0))
        ctx.fill(CGRect(x: padL, y: padB, width: plotW, height: plotH))

        let maxZ = max(1, zones.max() ?? 1)
        let colW = plotW / 11.0
        for z in 0..<11 {
            let frac = CGFloat(zones[z]) / CGFloat(maxZ)
            let x = padL + CGFloat(z) * colW + 8
            let barW = colW - 16
            let barH = max(4.0, frac * (plotH - 20))
            // Color-code shadows (blue), midtones (green), highlights (amber/red)
            if z <= 1 {
                ctx.setFillColor(CGColor(red: 0.30, green: 0.56, blue: 0.98, alpha: 0.92))
            } else if z >= 9 {
                ctx.setFillColor(CGColor(red: 0.98, green: 0.42, blue: 0.34, alpha: 0.92))
            } else {
                let gray = 0.25 + 0.65 * (CGFloat(z) / 10.0)
                ctx.setFillColor(CGColor(red: gray * 0.65, green: 0.78, blue: gray * 0.75 + 0.2, alpha: 0.92))
            }
            ctx.fill(CGRect(x: x, y: padB + 8, width: barW, height: barH))
        }

        guard let outCG = ctx.makeImage() else { throw StudioAdvancedEngineError.imageProcessingFailed }
        let outURL = outputDir.appending(path: "\(stem)_noise_exposure_qc_\(UUID().uuidString.prefix(5)).png", directoryHint: .notDirectory)
        guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        CGImageDestinationAddImage(dest, outCG, nil)
        guard CGImageDestinationFinalize(dest) else { throw StudioAdvancedEngineError.imageProcessingFailed }
        onSubProgress?(1.0)

        let noiseRating: String = noiseSigma < 2.2
            ? "Ultra-clean low ISO"
            : (noiseSigma < 5.5 ? "Moderate grain / mid ISO" : "High ISO sensor noise — recommend denoise / upscale")
        let expRating: String = abs(exposureEVOffset) <= 0.35
            ? "Well-balanced exposure"
            : (exposureEVOffset > 0.35 ? "Overexposed — consider lowering EV or recovering highlights" : "Underexposed — consider boosting EV or recovering shadows")

        let report = """
        ### Photo ISO Noise & 11-Zone Exposure QC (Accelerate vDSP)
        - **File**: `\(file.filename)` (\(origW)×\(origH) px)
        - **Estimated Sensor Noise (σ)**: **\(String(format: "%.2f", noiseSigma))** (\(noiseRating))
        - **Exposure Balance**: **\(String(format: "%+.2f EV", exposureEVOffset))** (\(expRating))
        - **Clipping**: Highlights (Zone X) **\(String(format: "%.2f%%", hiClipPct))** · Shadows (Zone 0) **\(String(format: "%.2f%%", shClipPct))**
        """
        return PhotoNoiseExposureQCOutput(
            output: makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
            reportText: report,
            noiseSigma: noiseSigma,
            exposureEVOffset: exposureEVOffset
        )
    }

    // MARK: - 33. Metal CoreImage 35mm Cinema Film Halation & Highlight Bloom

    static func applyPhotoFilmHalation(
        _ files: [IntentFile],
        style: String = "cinestill",
        intensity: Double = 0.6,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [StudioOutputFile] {
        guard !files.isEmpty else { throw StudioAdvancedEngineError.imageProcessingFailed }
        let outputDir = try studioOutputDirectory()
        let ciContext = makeCIContext()
        let norm = style.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let amt = CGFloat(max(0.15, min(intensity, 1.0)))
        var outputs: [StudioOutputFile] = []

        // Tint profile for 35mm film base red-orange scattering
        let tintRGB: (CGFloat, CGFloat, CGFloat) = switch norm {
        case "warm", "amber", "golden": (1.0, 0.54, 0.18)
        case "subtle", "soft": (0.95, 0.42, 0.28)
        default: (1.0, 0.24, 0.14) // cinestill 800T signature crimson-orange halo
        }
        let haloRadius: Float = norm == "subtle" ? 16.0 : (norm == "warm" ? 22.0 : 28.0)

        for (index, file) in files.enumerated() {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let cgImage: CGImage = try SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let cg = loadOrientedCGImage(from: src.url, ciContext: ciContext) else {
                    throw StudioAdvancedEngineError.imageProcessingFailed
                }
                return cg
            }
            let base = CIImage(cgImage: cgImage)
            let extent = base.extent

            // 1. Isolate bright highlights via steep tone curve threshold
            let curve = CIFilter.toneCurve()
            curve.inputImage = base
            curve.point0 = CGPoint(x: 0.0, y: 0.0)
            curve.point1 = CGPoint(x: 0.55, y: 0.0)
            curve.point2 = CGPoint(x: 0.74, y: 0.08)
            curve.point3 = CGPoint(x: 0.88, y: 0.58)
            curve.point4 = CGPoint(x: 1.0, y: 1.0)
            let highlights = curve.outputImage?.cropped(to: extent) ?? base

            // 2. Tint highlight layer with film halation scatter color & wide Gaussian bloom
            let tint = CIFilter.colorMatrix()
            tint.inputImage = highlights
            tint.rVector = CIVector(x: tintRGB.0 * amt, y: 0, z: 0, w: 0)
            tint.gVector = CIVector(x: 0, y: tintRGB.1 * amt, z: 0, w: 0)
            tint.bVector = CIVector(x: 0, y: 0, z: tintRGB.2 * amt, w: 0)
            tint.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
            let tinted = tint.outputImage?.cropped(to: extent) ?? highlights

            let blur = CIFilter.gaussianBlur()
            blur.inputImage = tinted.clampedToExtent()
            blur.radius = haloRadius * Float(0.65 + 0.55 * amt)
            let halo = blur.outputImage?.cropped(to: extent) ?? tinted

            // 3. Screen-blend halation over original photo
            let screen = CIFilter.screenBlendMode()
            screen.inputImage = halo
            screen.backgroundImage = base
            let finalImg = screen.outputImage?.cropped(to: extent) ?? base

            guard let outCG = ciContext.createCGImage(finalImg, from: extent) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            let stem = safeStem(from: file.filename, fallback: "photo")
            let outURL = outputDir.appending(path: "\(stem)_halation_\(UUID().uuidString.prefix(5)).png", directoryHint: .notDirectory)
            try writeCGImage(outCG, to: outURL, utType: UTType.png.identifier as CFString)
            outputs.append(makeOutputFile(url: outURL, filename: "\(stem)_halation.png"))
            onSubProgress?(Double(index + 1) / Double(files.count))
        }
        return outputs
    }

    // MARK: - 34. Metal CoreImage 5-Point Filmic Tone Curve Grading

    static func applyPhotoToneCurve(
        _ files: [IntentFile],
        preset: String = "sCurve",
        contrast: Double = 0.65,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [StudioOutputFile] {
        guard !files.isEmpty else { throw StudioAdvancedEngineError.imageProcessingFailed }
        let outputDir = try studioOutputDirectory()
        let ciContext = makeCIContext()
        let norm = preset.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let amt = max(0.15, min(contrast, 1.0))
        var outputs: [StudioOutputFile] = []

        let points: (CGPoint, CGPoint, CGPoint, CGPoint, CGPoint) = switch norm {
        case "mattefade", "matte", "faded":
            (
                CGPoint(x: 0.0, y: 0.08 * amt),
                CGPoint(x: 0.25, y: 0.26 + 0.02 * amt),
                CGPoint(x: 0.50, y: 0.52),
                CGPoint(x: 0.75, y: 0.76 - 0.02 * amt),
                CGPoint(x: 1.0, y: 1.0 - 0.05 * amt)
            )
        case "highkey", "bright":
            (
                CGPoint(x: 0.0, y: 0.04 * amt),
                CGPoint(x: 0.25, y: 0.25 + 0.11 * amt),
                CGPoint(x: 0.50, y: 0.50 + 0.12 * amt),
                CGPoint(x: 0.75, y: 0.75 + 0.08 * amt),
                CGPoint(x: 1.0, y: 1.0)
            )
        case "lowkey", "moody", "dark":
            (
                CGPoint(x: 0.0, y: 0.0),
                CGPoint(x: 0.25, y: max(0.08, 0.25 - 0.11 * amt)),
                CGPoint(x: 0.50, y: max(0.32, 0.50 - 0.10 * amt)),
                CGPoint(x: 0.75, y: 0.75 - 0.04 * amt),
                CGPoint(x: 1.0, y: 0.96)
            )
        case "punchy", "contrast":
            (
                CGPoint(x: 0.0, y: 0.0),
                CGPoint(x: 0.25, y: max(0.10, 0.25 - 0.11 * amt)),
                CGPoint(x: 0.50, y: 0.50),
                CGPoint(x: 0.75, y: min(0.92, 0.75 + 0.11 * amt)),
                CGPoint(x: 1.0, y: 1.0)
            )
        case "filmlog", "log", "flat":
            (
                CGPoint(x: 0.0, y: 0.07 * amt),
                CGPoint(x: 0.25, y: 0.25 + 0.06 * amt),
                CGPoint(x: 0.50, y: 0.50),
                CGPoint(x: 0.75, y: 0.75 - 0.06 * amt),
                CGPoint(x: 1.0, y: 1.0 - 0.07 * amt)
            )
        default: // sCurve
            (
                CGPoint(x: 0.0, y: 0.0),
                CGPoint(x: 0.25, y: max(0.14, 0.25 - 0.07 * amt)),
                CGPoint(x: 0.50, y: 0.50),
                CGPoint(x: 0.75, y: min(0.88, 0.75 + 0.07 * amt)),
                CGPoint(x: 1.0, y: 1.0)
            )
        }

        for (index, file) in files.enumerated() {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let cgImage: CGImage = try SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let cg = loadOrientedCGImage(from: src.url, ciContext: ciContext) else {
                    throw StudioAdvancedEngineError.imageProcessingFailed
                }
                return cg
            }
            let base = CIImage(cgImage: cgImage)
            let extent = base.extent

            let curve = CIFilter.toneCurve()
            curve.inputImage = base
            curve.point0 = points.0
            curve.point1 = points.1
            curve.point2 = points.2
            curve.point3 = points.3
            curve.point4 = points.4

            let graded = curve.outputImage?.cropped(to: extent) ?? base
            guard let outCG = ciContext.createCGImage(graded, from: extent) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            let stem = safeStem(from: file.filename, fallback: "photo")
            let slug = norm.filter { $0.isLetter || $0.isNumber }
            let outURL = outputDir.appending(path: "\(stem)_curve_\(slug.isEmpty ? "scurve" : slug)_\(UUID().uuidString.prefix(5)).png", directoryHint: .notDirectory)
            try writeCGImage(outCG, to: outURL, utType: UTType.png.identifier as CFString)
            outputs.append(makeOutputFile(url: outURL, filename: "\(stem)_curve_\(slug.isEmpty ? "scurve" : slug).png"))
            onSubProgress?(Double(index + 1) / Double(files.count))
        }
        return outputs
    }

    // MARK: - 35. Metal CoreImage Organic Film Grain & Optical Lens Vignette

    static func applyPhotoFilmGrainAndVignette(
        _ files: [IntentFile],
        style: String = "35mm",
        intensity: Double = 0.6,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [StudioOutputFile] {
        guard !files.isEmpty else { throw StudioAdvancedEngineError.imageProcessingFailed }
        let outputDir = try studioOutputDirectory()
        let ciContext = makeCIContext()
        let norm = style.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let amt = Float(max(0.15, min(intensity, 1.0)))
        var outputs: [StudioOutputFile] = []

        for (index, file) in files.enumerated() {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let cgImage: CGImage = try SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let cg = loadOrientedCGImage(from: src.url, ciContext: ciContext) else {
                    throw StudioAdvancedEngineError.imageProcessingFailed
                }
                return cg
            }
            var img = CIImage(cgImage: cgImage)
            let extent = img.extent

            // 1. Optional film stock color tint
            if norm == "noir" || norm == "bw" || norm == "monochrome" {
                let mono = CIFilter.photoEffectNoir()
                mono.inputImage = img
                if let out = mono.outputImage?.cropped(to: extent) { img = out }
            } else if norm == "warm" || norm == "kodak" || norm == "gold" {
                let temp = CIFilter.temperatureAndTint()
                temp.inputImage = img
                temp.neutral = CIVector(x: 6500, y: 0)
                temp.targetNeutral = CIVector(x: 5600, y: 8)
                if let out = temp.outputImage?.cropped(to: extent) { img = out }
            }

            // 2. Organic monochrome film grain via CIRandomGenerator
            let grainScale: CGFloat = (norm == "16mm" || norm == "super16") ? 1.8 : 1.0
            let grainAlpha = CGFloat(amt * ((norm == "16mm" || norm == "super16") ? 0.22 : 0.14))
            if let noise = CIFilter(name: "CIRandomGenerator")?.outputImage {
                let scaledNoise = noise
                    .transformed(by: CGAffineTransform(scaleX: grainScale, y: grainScale))
                    .cropped(to: extent)
                let monoNoise = CIFilter.colorMatrix()
                monoNoise.inputImage = scaledNoise
                monoNoise.rVector = CIVector(x: 0.33, y: 0.33, z: 0.33, w: 0)
                monoNoise.gVector = CIVector(x: 0.33, y: 0.33, z: 0.33, w: 0)
                monoNoise.bVector = CIVector(x: 0.33, y: 0.33, z: 0.33, w: 0)
                monoNoise.aVector = CIVector(x: 0, y: 0, z: 0, w: grainAlpha)
                if let grainLayer = monoNoise.outputImage?.cropped(to: extent) {
                    let overlay = CIFilter.softLightBlendMode()
                    overlay.inputImage = grainLayer
                    overlay.backgroundImage = img
                    if let out = overlay.outputImage?.cropped(to: extent) { img = out }
                }
            }

            // 3. Optical lens vignette falloff
            let vig = CIFilter.vignetteEffect()
            vig.inputImage = img
            vig.center = CGPoint(x: extent.midX, y: extent.midY)
            vig.radius = Float(hypot(extent.width, extent.height) * 0.48)
            vig.intensity = amt * 0.78
            vig.falloff = 0.55
            if let out = vig.outputImage?.cropped(to: extent) { img = out }

            guard let outCG = ciContext.createCGImage(img, from: extent) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            let stem = safeStem(from: file.filename, fallback: "photo")
            let slug = norm.filter { $0.isLetter || $0.isNumber }
            let outURL = outputDir.appending(path: "\(stem)_grain_\(slug.isEmpty ? "35mm" : slug)_\(UUID().uuidString.prefix(5)).png", directoryHint: .notDirectory)
            try writeCGImage(outCG, to: outURL, utType: UTType.png.identifier as CFString)
            outputs.append(makeOutputFile(url: outURL, filename: "\(stem)_grain_\(slug.isEmpty ? "35mm" : slug).png"))
            onSubProgress?(Double(index + 1) / Double(files.count))
        }
        return outputs
    }

    // MARK: - 36. Apple Vision Photo Composition, Rule-of-Thirds & Horizon Tilt QC

    struct PhotoCompositionQCOutput: Sendable {
        let output: StudioOutputFile
        let reportText: String
        let compositionScore: Int
        let horizonAngleDegrees: Double
    }

    static func analyzePhotoCompositionQC(
        _ file: IntentFile,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> PhotoCompositionQCOutput {
        let outputDir = try studioOutputDirectory()
        let ciContext = makeCIContext()
        let src = try materialize(file, fallbackExtension: "png")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "photo")
        let cgImage: CGImage = try SecurityScopedResourceAccess.withAccess(to: src.url) {
            guard let cg = loadOrientedCGImage(from: src.url, ciContext: ciContext) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            return cg
        }
        onSubProgress?(0.20)

        let saliencyReq = VNGenerateAttentionBasedSaliencyImageRequest()
        let horizonReq = VNDetectHorizonRequest()
        let faceReq = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try? handler.perform([saliencyReq, horizonReq, faceReq])
        onSubProgress?(0.60)

        let salientBoxes = (saliencyReq.results?.first as? VNSaliencyImageObservation)?.salientObjects?.map(\.boundingBox) ?? []
        let faceBoxes = faceReq.results?.map(\.boundingBox) ?? []
        let horizonDeg: Double = {
            guard let obs = horizonReq.results?.first else { return 0.0 }
            return Double(obs.angle) * 180.0 / Double.pi
        }()

        // Pick primary subject center (largest face if present, else largest salient object, else center)
        let primaryBox: CGRect = faceBoxes.max(by: { $0.width * $0.height < $1.width * $1.height })
            ?? salientBoxes.max(by: { $0.width * $0.height < $1.width * $1.height })
            ?? CGRect(x: 0.35, y: 0.35, width: 0.3, height: 0.3)

        let subjectX = Double(primaryBox.midX)
        let subjectY = Double(primaryBox.midY)

        // Compute distance to closest Rule-of-Thirds power point
        let powerPoints: [(Double, Double)] = [
            (1.0 / 3.0, 1.0 / 3.0),
            (2.0 / 3.0, 1.0 / 3.0),
            (1.0 / 3.0, 2.0 / 3.0),
            (2.0 / 3.0, 2.0 / 3.0)
        ]
        let minThirdsDist = powerPoints.map { hypot(subjectX - $0.0, subjectY - $0.1) }.min() ?? 0.3
        let thirdsScore = max(0.0, min(100.0, 100.0 - minThirdsDist * 210.0))
        let horizonPenalty = min(30.0, abs(horizonDeg) * 4.5)
        let subjectArea = Double(primaryBox.width * primaryBox.height)
        let framingBonus: Double = (subjectArea >= 0.04 && subjectArea <= 0.65) ? 10.0 : 0.0
        let compositionScore = Int(max(0.0, min(100.0, (thirdsScore * 0.85 + framingBonus + 15.0 - horizonPenalty).rounded())))

        // Render annotated Composition QC Overlay PNG (max 1280px wide)
        let origW = cgImage.width
        let origH = cgImage.height
        let scale = min(1.0, 1280.0 / Double(max(1, max(origW, origH))))
        let outW = max(320, Int((Double(origW) * scale).rounded()))
        let outH = max(240, Int((Double(origH) * scale).rounded()))
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: outW,
            height: outH,
            bitsPerComponent: 8,
            bytesPerRow: outW * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: outW, height: outH))

        // Rule-of-Thirds grid + power points
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.55))
        ctx.setLineWidth(max(1.5, CGFloat(min(outW, outH)) * 0.0022))
        for frac in [CGFloat(1.0 / 3.0), CGFloat(2.0 / 3.0)] {
            ctx.move(to: CGPoint(x: CGFloat(outW) * frac, y: 0))
            ctx.addLine(to: CGPoint(x: CGFloat(outW) * frac, y: CGFloat(outH)))
            ctx.move(to: CGPoint(x: 0, y: CGFloat(outH) * frac))
            ctx.addLine(to: CGPoint(x: CGFloat(outW), y: CGFloat(outH) * frac))
        }
        ctx.strokePath()

        let dotR = max(5.0, CGFloat(min(outW, outH)) * 0.009)
        ctx.setFillColor(CGColor(red: 0.25, green: 0.88, blue: 0.58, alpha: 0.85))
        for (px, py) in powerPoints {
            ctx.fillEllipse(in: CGRect(x: CGFloat(px) * CGFloat(outW) - dotR, y: CGFloat(py) * CGFloat(outH) - dotR, width: dotR * 2, height: dotR * 2))
        }

        // Draw salient / face bounding boxes (Vision bottom-left matches CoreGraphics bottom-left!)
        ctx.setStrokeColor(CGColor(red: 1.0, green: 0.82, blue: 0.16, alpha: 0.95))
        ctx.setLineWidth(max(2.5, CGFloat(min(outW, outH)) * 0.0038))
        for b in salientBoxes {
            ctx.stroke(CGRect(x: b.minX * CGFloat(outW), y: b.minY * CGFloat(outH), width: b.width * CGFloat(outW), height: b.height * CGFloat(outH)))
        }
        ctx.setStrokeColor(CGColor(red: 0.28, green: 0.72, blue: 1.0, alpha: 0.95))
        for f in faceBoxes {
            ctx.stroke(CGRect(x: f.minX * CGFloat(outW), y: f.minY * CGFloat(outH), width: f.width * CGFloat(outW), height: f.height * CGFloat(outH)))
        }

        guard let outCG = ctx.makeImage() else { throw StudioAdvancedEngineError.imageProcessingFailed }
        let outURL = outputDir.appending(path: "\(stem)_composition_qc_\(UUID().uuidString.prefix(5)).png", directoryHint: .notDirectory)
        try writeCGImage(outCG, to: outURL, utType: UTType.png.identifier as CFString)
        onSubProgress?(1.0)

        let horizonNote: String = abs(horizonDeg) <= 1.0
            ? "Level horizon (\(String(format: "%+.2f°", horizonDeg)))"
            : "Tilted by \(String(format: "%+.2f°", horizonDeg)) — recommend straightenHorizon"
        let verdict: String = compositionScore >= 78
            ? "Strong editorial framing & balance"
            : (compositionScore >= 55 ? "Good composition — minor crop or horizon tweak could tighten framing" : "Off-balance framing — consider smartCrop or straightenHorizon")

        let report = """
        ### Photo Composition, Rule-of-Thirds & Horizon QC (Apple Vision)
        - **File**: `\(file.filename)` (\(origW)×\(origH) px)
        - **Composition Balance Score**: **\(compositionScore) / 100** (\(verdict))
        - **Horizon Tilt**: \(horizonNote)
        - **Primary Subject Center**: X `\(String(format: "%.1f%%", subjectX * 100))` · Y `\(String(format: "%.1f%%", (1.0 - subjectY) * 100))` (from top-left)
        - **Detected Regions**: \(salientBoxes.count) salient object(s) · \(faceBoxes.count) face(s)
        """
        return PhotoCompositionQCOutput(
            output: makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
            reportText: report,
            compositionScore: compositionScore,
            horizonAngleDegrees: horizonDeg
        )
    }

    // MARK: - 37. Metal CoreImage Darkroom Cross-Process, Bleach Bypass & Cyanotype Emulsion

    static func applyPhotoCrossProcess(
        _ files: [IntentFile],
        style: String = "e6ToC41",
        intensity: Double = 0.78,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [StudioOutputFile] {
        guard !files.isEmpty else { throw StudioAdvancedEngineError.imageProcessingFailed }
        let outputDir = try studioOutputDirectory()
        let ciContext = makeCIContext()
        let norm = style.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let amt = CGFloat(max(0.15, min(intensity, 1.0)))
        var outputs: [StudioOutputFile] = []

        for (index, file) in files.enumerated() {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let cgImage: CGImage = try SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let cg = loadOrientedCGImage(from: src.url, ciContext: ciContext) else {
                    throw StudioAdvancedEngineError.imageProcessingFailed
                }
                return cg
            }
            let base = CIImage(cgImage: cgImage)
            let extent = base.extent
            var processed = base

            switch norm {
            case "bleachbypass", "bleach", "silver":
                // Silver-retention bleach bypass: high-contrast desaturated overlay
                let mono = CIFilter.colorControls()
                mono.inputImage = base
                mono.saturation = 0.0
                mono.contrast = 1.38
                if let mOut = mono.outputImage?.cropped(to: extent) {
                    let over = CIFilter.overlayBlendMode()
                    over.inputImage = mOut
                    over.backgroundImage = base
                    if let blended = over.outputImage?.cropped(to: extent) {
                        let sat = CIFilter.colorControls()
                        sat.inputImage = blended
                        sat.saturation = 0.45
                        processed = sat.outputImage?.cropped(to: extent) ?? blended
                    }
                }
            case "cyanotype", "prussian", "blueprint":
                // Classic Prussian-blue iron salt cyanotype print
                let fc = CIFilter.falseColor()
                fc.inputImage = base
                fc.color0 = CIColor(red: 0.04, green: 0.14, blue: 0.34, alpha: 1.0)
                fc.color1 = CIColor(red: 0.94, green: 0.97, blue: 0.99, alpha: 1.0)
                processed = fc.outputImage?.cropped(to: extent) ?? base
            case "c41toe6", "coolcross":
                // C-41 developed in E-6: cool magenta-blue highlights, warm amber shadows
                let mat = CIFilter.colorMatrix()
                mat.inputImage = base
                mat.rVector = CIVector(x: 0.96, y: 0.08, z: 0.06, w: 0)
                mat.gVector = CIVector(x: 0.02, y: 0.90, z: 0.10, w: 0)
                mat.bVector = CIVector(x: 0.10, y: 0.04, z: 1.12, w: 0)
                mat.biasVector = CIVector(x: 0.03, y: -0.02, z: 0.04, w: 0)
                processed = mat.outputImage?.cropped(to: extent) ?? base
            default: // e6ToC41 classic slide-in-negative-chemistry look (yellow-green highlights, cyan-blue shadows)
                let mat = CIFilter.colorMatrix()
                mat.inputImage = base
                mat.rVector = CIVector(x: 1.14, y: 0.06, z: -0.10, w: 0)
                mat.gVector = CIVector(x: 0.04, y: 1.08, z: -0.04, w: 0)
                mat.bVector = CIVector(x: -0.08, y: 0.14, z: 0.88, w: 0)
                mat.biasVector = CIVector(x: -0.03, y: 0.02, z: 0.06, w: 0)
                let tinted = mat.outputImage?.cropped(to: extent) ?? base
                let curve = CIFilter.toneCurve()
                curve.inputImage = tinted
                curve.point0 = CGPoint(x: 0.0, y: 0.02)
                curve.point1 = CGPoint(x: 0.25, y: 0.18)
                curve.point2 = CGPoint(x: 0.50, y: 0.52)
                curve.point3 = CGPoint(x: 0.75, y: 0.84)
                curve.point4 = CGPoint(x: 1.0, y: 1.0)
                processed = curve.outputImage?.cropped(to: extent) ?? tinted
            }

            // Blend with original by intensity
            let alphaMat = CIFilter.colorMatrix()
            alphaMat.inputImage = processed
            alphaMat.aVector = CIVector(x: 0, y: 0, z: 0, w: amt)
            let comp = CIFilter.sourceOverCompositing()
            comp.inputImage = alphaMat.outputImage?.cropped(to: extent) ?? processed
            comp.backgroundImage = base
            let finalImg = comp.outputImage?.cropped(to: extent) ?? processed

            guard let outCG = ciContext.createCGImage(finalImg, from: extent) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            let stem = safeStem(from: file.filename, fallback: "photo")
            let slug = norm.filter { $0.isLetter || $0.isNumber }
            let outURL = outputDir.appending(path: "\(stem)_xproc_\(slug.isEmpty ? "e6c41" : slug)_\(UUID().uuidString.prefix(5)).png", directoryHint: .notDirectory)
            try writeCGImage(outCG, to: outURL, utType: UTType.png.identifier as CFString)
            outputs.append(makeOutputFile(url: outURL, filename: "\(stem)_xproc_\(slug.isEmpty ? "e6c41" : slug).png"))
            onSubProgress?(Double(index + 1) / Double(files.count))
        }
        return outputs
    }

    // MARK: - 38. Metal CoreImage Creative Optical RGB Chromatic Aberration

    static func applyPhotoChromaticAberration(
        _ files: [IntentFile],
        shiftPx: Double = 6.0,
        intensity: Double = 0.85,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [StudioOutputFile] {
        guard !files.isEmpty else { throw StudioAdvancedEngineError.imageProcessingFailed }
        let outputDir = try studioOutputDirectory()
        let ciContext = makeCIContext()
        let px = CGFloat(max(1.0, min(shiftPx, 24.0)))
        let amt = CGFloat(max(0.15, min(intensity, 1.0)))
        var outputs: [StudioOutputFile] = []

        for (index, file) in files.enumerated() {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let cgImage: CGImage = try SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let cg = loadOrientedCGImage(from: src.url, ciContext: ciContext) else {
                    throw StudioAdvancedEngineError.imageProcessingFailed
                }
                return cg
            }
            let base = CIImage(cgImage: cgImage)
            let extent = base.extent

            let rImg = base.clampedToExtent().transformed(by: CGAffineTransform(translationX: px, y: 0)).cropped(to: extent)
            let bImg = base.clampedToExtent().transformed(by: CGAffineTransform(translationX: -px, y: 0)).cropped(to: extent)

            let rMat = CIFilter.colorMatrix()
            rMat.inputImage = rImg
            rMat.rVector = CIVector(x: 1, y: 0, z: 0, w: 0)
            rMat.gVector = CIVector(x: 0, y: 0, z: 0, w: 0)
            rMat.bVector = CIVector(x: 0, y: 0, z: 0, w: 0)
            rMat.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)

            let gMat = CIFilter.colorMatrix()
            gMat.inputImage = base
            gMat.rVector = CIVector(x: 0, y: 0, z: 0, w: 0)
            gMat.gVector = CIVector(x: 0, y: 1, z: 0, w: 0)
            gMat.bVector = CIVector(x: 0, y: 0, z: 0, w: 0)
            gMat.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)

            let bMat = CIFilter.colorMatrix()
            bMat.inputImage = bImg
            bMat.rVector = CIVector(x: 0, y: 0, z: 0, w: 0)
            bMat.gVector = CIVector(x: 0, y: 0, z: 0, w: 0)
            bMat.bVector = CIVector(x: 0, y: 0, z: 1, w: 0)
            bMat.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)

            var finalImg = base
            if let rOut = rMat.outputImage, let gOut = gMat.outputImage, let bOut = bMat.outputImage {
                let rg = CIFilter.additionCompositing()
                rg.inputImage = rOut
                rg.backgroundImage = gOut
                if let rgImg = rg.outputImage {
                    let rgb = CIFilter.additionCompositing()
                    rgb.inputImage = bOut
                    rgb.backgroundImage = rgImg
                    if let fringing = rgb.outputImage?.cropped(to: extent) {
                        let aMat = CIFilter.colorMatrix()
                        aMat.inputImage = fringing
                        aMat.aVector = CIVector(x: 0, y: 0, z: 0, w: amt)
                        let comp = CIFilter.sourceOverCompositing()
                        comp.inputImage = aMat.outputImage?.cropped(to: extent) ?? fringing
                        comp.backgroundImage = base
                        finalImg = comp.outputImage?.cropped(to: extent) ?? fringing
                    }
                }
            }

            guard let outCG = ciContext.createCGImage(finalImg, from: extent) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            let stem = safeStem(from: file.filename, fallback: "photo")
            let outURL = outputDir.appending(path: "\(stem)_chromatic_\(UUID().uuidString.prefix(5)).png", directoryHint: .notDirectory)
            try writeCGImage(outCG, to: outURL, utType: UTType.png.identifier as CFString)
            outputs.append(makeOutputFile(url: outURL, filename: "\(stem)_chromatic.png"))
            onSubProgress?(Double(index + 1) / Double(files.count))
        }
        return outputs
    }

    // MARK: - 39. Metal CoreImage Radial Studio Dodge & Burn Lighting Sculptor

    static func applyPhotoRadialDodgeBurn(
        _ files: [IntentFile],
        centerEV: Double = 0.45,
        edgeEV: Double = -0.65,
        radius: Double = 0.58,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [StudioOutputFile] {
        guard !files.isEmpty else { throw StudioAdvancedEngineError.imageProcessingFailed }
        let outputDir = try studioOutputDirectory()
        let ciContext = makeCIContext()
        let cEV = Float(max(-2.0, min(centerEV, 2.5)))
        let eEV = Float(max(-3.0, min(edgeEV, 2.0)))
        let radFrac = CGFloat(max(0.2, min(radius, 1.2)))
        var outputs: [StudioOutputFile] = []

        for (index, file) in files.enumerated() {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

            let cgImage: CGImage = try SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let cg = loadOrientedCGImage(from: src.url, ciContext: ciContext) else {
                    throw StudioAdvancedEngineError.imageProcessingFailed
                }
                return cg
            }
            let base = CIImage(cgImage: cgImage)
            let extent = base.extent

            let dodge = CIFilter.exposureAdjust()
            dodge.inputImage = base
            dodge.ev = cEV
            let dodged = dodge.outputImage?.cropped(to: extent) ?? base

            let burn = CIFilter.exposureAdjust()
            burn.inputImage = base
            burn.ev = eEV
            let burned = burn.outputImage?.cropped(to: extent) ?? base

            let grad = CIFilter.radialGradient()
            grad.center = CGPoint(x: extent.midX, y: extent.midY)
            grad.radius0 = Float(min(extent.width, extent.height) * radFrac * 0.32)
            grad.radius1 = Float(hypot(extent.width, extent.height) * radFrac * 0.65)
            grad.color0 = CIColor(red: 1, green: 1, blue: 1, alpha: 1)
            grad.color1 = CIColor(red: 0, green: 0, blue: 0, alpha: 1)

            var finalImg = base
            if let mask = grad.outputImage?.cropped(to: extent) {
                let blend = CIFilter.blendWithMask()
                blend.inputImage = dodged
                blend.backgroundImage = burned
                blend.maskImage = mask
                finalImg = blend.outputImage?.cropped(to: extent) ?? base
            }

            guard let outCG = ciContext.createCGImage(finalImg, from: extent) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            let stem = safeStem(from: file.filename, fallback: "photo")
            let outURL = outputDir.appending(path: "\(stem)_dodge_burn_\(UUID().uuidString.prefix(5)).png", directoryHint: .notDirectory)
            try writeCGImage(outCG, to: outURL, utType: UTType.png.identifier as CFString)
            outputs.append(makeOutputFile(url: outURL, filename: "\(stem)_dodge_burn.png"))
            onSubProgress?(Double(index + 1) / Double(files.count))
        }
        return outputs
    }

    // MARK: - 40. Accelerate vDSP Photo Color Wheel Harmony & Palette Balance QC

    struct PhotoColorHarmonyQCOutput: Sendable {
        let output: StudioOutputFile
        let reportText: String
        let harmonyScheme: String
        let warmPercent: Double
    }

    static func analyzePhotoColorHarmonyQC(
        _ file: IntentFile,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> PhotoColorHarmonyQCOutput {
        let outputDir = try studioOutputDirectory()
        let ciContext = makeCIContext()
        let src = try materialize(file, fallbackExtension: "png")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "photo")
        let cgImage: CGImage = try SecurityScopedResourceAccess.withAccess(to: src.url) {
            guard let cg = loadOrientedCGImage(from: src.url, ciContext: ciContext) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            return cg
        }
        onSubProgress?(0.25)

        // Downsample to 256x256 for fast 12-sector HSV hue-wheel distribution
        let w = 256, h = 256
        let cs = CGColorSpaceCreateDeviceRGB()
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        guard let sampleCtx = CGContext(data: &rgba, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        sampleCtx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))

        var hueBins = [Double](repeating: 0, count: 12) // 30° per sector
        var sectorR = [Double](repeating: 0, count: 12)
        var sectorG = [Double](repeating: 0, count: 12)
        var sectorB = [Double](repeating: 0, count: 12)
        var satSum = 0.0
        var chromaticPixels = 0.0
        var warmPixels = 0.0

        let count = w * h
        for i in 0..<count {
            let o = i * 4
            let r = Double(rgba[o]) / 255.0
            let g = Double(rgba[o + 1]) / 255.0
            let b = Double(rgba[o + 2]) / 255.0
            let maxC = max(r, max(g, b))
            let minC = min(r, min(g, b))
            let delta = maxC - minC
            let sat = maxC > 0.001 ? (delta / maxC) : 0.0
            satSum += sat
            if sat >= 0.15 && maxC >= 0.12 {
                var hueDeg: Double
                if maxC == r {
                    hueDeg = 60.0 * (((g - b) / max(1e-6, delta)).truncatingRemainder(dividingBy: 6.0))
                } else if maxC == g {
                    hueDeg = 60.0 * (((b - r) / max(1e-6, delta)) + 2.0)
                } else {
                    hueDeg = 60.0 * (((r - g) / max(1e-6, delta)) + 4.0)
                }
                if hueDeg < 0 { hueDeg += 360.0 }
                let sector = min(11, Int(hueDeg / 30.0))
                hueBins[sector] += 1.0
                sectorR[sector] += r
                sectorG[sector] += g
                sectorB[sector] += b
                chromaticPixels += 1.0
                if hueDeg < 75.0 || hueDeg >= 295.0 {
                    warmPixels += 1.0
                }
            }
        }

        let avgSatPct = (satSum / Double(count)) * 100.0
        let warmPct = chromaticPixels > 1.0 ? (warmPixels / chromaticPixels) * 100.0 : 50.0
        let sortedSectors = (0..<12).sorted { hueBins[$0] > hueBins[$1] }
        let topSectors = sortedSectors.prefix(3).filter { hueBins[$0] > chromaticPixels * 0.08 }

        // Classify color harmony scheme from top chromatic hue sectors
        let harmonyScheme: String
        if chromaticPixels < Double(count) * 0.06 || topSectors.count <= 1 {
            harmonyScheme = "Monochromatic / Neutral"
        } else if topSectors.count == 2 {
            let diff = min(abs(topSectors[0] - topSectors[1]), 12 - abs(topSectors[0] - topSectors[1]))
            if diff <= 2 { harmonyScheme = "Analogous" }
            else if diff >= 5 { harmonyScheme = "Complementary" }
            else { harmonyScheme = "Split-Accent" }
        } else {
            let d01 = min(abs(topSectors[0] - topSectors[1]), 12 - abs(topSectors[0] - topSectors[1]))
            let d02 = min(abs(topSectors[0] - topSectors[2]), 12 - abs(topSectors[0] - topSectors[2]))
            if d01 <= 2 && d02 <= 2 { harmonyScheme = "Analogous" }
            else if d01 >= 4 && d02 >= 4 { harmonyScheme = "Triadic / Split-Complementary" }
            else { harmonyScheme = "Polychromatic" }
        }
        onSubProgress?(0.65)

        // Render dark-mode 12-Sector Color Wheel & Dominant Swatch QC PNG
        let chartW = 1200, chartH = 560
        guard let ctx = CGContext(data: nil, width: chartW, height: chartH, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw StudioAdvancedEngineError.imageProcessingFailed
        }
        ctx.setFillColor(CGColor(red: 0.07, green: 0.08, blue: 0.11, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: chartW, height: chartH))

        let padL: CGFloat = 64, padR: CGFloat = 44, padB: CGFloat = 72, padT: CGFloat = 56
        let plotW = CGFloat(chartW) - padL - padR
        let plotH = CGFloat(chartH) - padB - padT
        ctx.setFillColor(CGColor(red: 0.11, green: 0.13, blue: 0.18, alpha: 1.0))
        ctx.fill(CGRect(x: padL, y: padB, width: plotW, height: plotH))

        let maxBin = max(1.0, hueBins.max() ?? 1.0)
        let colW = plotW / 12.0
        for s in 0..<12 {
            let frac = CGFloat(hueBins[s] / maxBin)
            let barH = max(8.0, frac * (plotH - 28))
            let x = padL + CGFloat(s) * colW + 10
            let wBar = colW - 20
            let cnt = max(1.0, hueBins[s])
            let r = hueBins[s] > 0 ? CGFloat(sectorR[s] / cnt) : 0.35
            let g = hueBins[s] > 0 ? CGFloat(sectorG[s] / cnt) : 0.38
            let b = hueBins[s] > 0 ? CGFloat(sectorB[s] / cnt) : 0.45
            ctx.setFillColor(CGColor(red: r, green: g, blue: b, alpha: 0.94))
            ctx.fill(CGRect(x: x, y: padB + 8, width: wBar, height: barH))
        }

        guard let outCG = ctx.makeImage() else { throw StudioAdvancedEngineError.imageProcessingFailed }
        let outURL = outputDir.appending(path: "\(stem)_color_harmony_qc_\(UUID().uuidString.prefix(5)).png", directoryHint: .notDirectory)
        try writeCGImage(outCG, to: outURL, utType: UTType.png.identifier as CFString)
        onSubProgress?(1.0)

        let swatchHexes: [String] = topSectors.map { s in
            let c = max(1.0, hueBins[s])
            let ri = Int(min(255, max(0, (sectorR[s] / c * 255.0).rounded())))
            let gi = Int(min(255, max(0, (sectorG[s] / c * 255.0).rounded())))
            let bi = Int(min(255, max(0, (sectorB[s] / c * 255.0).rounded())))
            return String(format: "`#%02X%02X%02X` (%.0f%%)", ri, gi, bi, (hueBins[s] / max(1.0, chromaticPixels)) * 100.0)
        }
        let report = """
        ### Photo Color Wheel Harmony & Palette Balance QC (Accelerate)
        - **File**: `\(file.filename)` (\(cgImage.width)×\(cgImage.height) px)
        - **Detected Harmony Scheme**: **\(harmonyScheme)**
        - **Warm vs. Cool Balance**: **\(String(format: "%.1f%%", warmPct)) Warm** · **\(String(format: "%.1f%%", 100.0 - warmPct)) Cool**
        - **Average Saturation**: **\(String(format: "%.1f%%", avgSatPct))**
        - **Dominant Hue Swatches**: \(swatchHexes.isEmpty ? "Neutral / Achromatic" : swatchHexes.joined(separator: " · "))
        """
        return PhotoColorHarmonyQCOutput(
            output: makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
            reportText: report,
            harmonyScheme: harmonyScheme,
            warmPercent: warmPct
        )
    }

    // MARK: - 25. Metal GPU Photo Anamorphic Cinema Lens Flare

    static func applyPhotoAnamorphicFlare(
        _ file: IntentFile,
        intensity: Double = 0.72,
        tintHex: String = "#3BA4FF",
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "png")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let amt = max(0.15, min(intensity, 1.5))
        let ciContext = makeCIContext()
        var outURL: URL?

        try SecurityScopedResourceAccess.withAccess(to: src.url) {
            guard let cgImage = loadOrientedCGImage(from: src.url, ciContext: ciContext) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            onSubProgress?(0.25)

            // Parse tint hex cleanly
            let cleanHex = tintHex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
            let tintColor: CIColor = {
                if cleanHex.count == 6, let val = UInt32(cleanHex, radix: 16) {
                    return CIColor(
                        red: CGFloat((val >> 16) & 0xFF) / 255.0,
                        green: CGFloat((val >> 8) & 0xFF) / 255.0,
                        blue: CGFloat(val & 0xFF) / 255.0,
                        alpha: 1.0
                    )
                }
                return CIColor(red: 0.23, green: 0.64, blue: 1.0, alpha: 1.0)
            }()

            let img = CIImage(cgImage: cgImage)
            let extent = img.extent
            let streakRadius = min(max(extent.width * 0.10 * CGFloat(amt), 20.0), 180.0)

            // Isolate bright specular highlights
            let thresh = CIFilter.colorMatrix()
            thresh.inputImage = img
            thresh.rVector = CIVector(x: 2.8, y: 0, z: 0, w: 0)
            thresh.gVector = CIVector(x: 0, y: 2.8, z: 0, w: 0)
            thresh.bVector = CIVector(x: 0, y: 0, z: 2.8, w: 0)
            thresh.biasVector = CIVector(x: -2.05, y: -2.05, z: -2.05, w: 0)
            let highlights = (thresh.outputImage ?? img).clampedToExtent()

            let s1 = CIFilter.motionBlur()
            s1.inputImage = highlights
            s1.radius = Float(streakRadius)
            s1.angle = 0.0
            let pass1 = (s1.outputImage ?? highlights).cropped(to: extent)

            let s2 = CIFilter.motionBlur()
            s2.inputImage = pass1.clampedToExtent()
            s2.radius = Float(streakRadius * 0.65)
            s2.angle = 0.0
            let pass2 = (s2.outputImage ?? pass1).cropped(to: extent)

            let tint = CIFilter.colorMatrix()
            tint.inputImage = pass2
            let gain = CGFloat(0.68 * amt)
            tint.rVector = CIVector(x: tintColor.red * gain, y: 0, z: 0, w: 0)
            tint.gVector = CIVector(x: 0, y: tintColor.green * gain, z: 0, w: 0)
            tint.bVector = CIVector(x: 0, y: 0, z: tintColor.blue * gain, w: 0)
            tint.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)

            let add = CIFilter.additionCompositing()
            add.inputImage = (tint.outputImage ?? pass2).cropped(to: extent)
            add.backgroundImage = img
            let finalImg = (add.outputImage ?? img).cropped(to: extent)
            onSubProgress?(0.75)

            guard let rendered = ciContext.createCGImage(finalImg, from: extent) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            let dest = outputDir.appending(path: "\(safeStem(from: file.filename, fallback: "photo"))_anamorphic_flare_\(UUID().uuidString.prefix(6)).png", directoryHint: .notDirectory)
            try writeCGImage(rendered, to: dest, utType: UTType.png.identifier as CFString)
            outURL = dest
            onSubProgress?(1.0)
        }

        guard let url = outURL else { throw StudioAdvancedEngineError.exportFailed }
        return makeOutputFile(url: url, filename: url.lastPathComponent)
    }

    // MARK: - 26. Metal GPU Kodak Aerochrome / False-Color Infrared Emulsion

    static func applyPhotoInfraredFalseColor(
        _ file: IntentFile,
        style: String = "aerochrome",
        intensity: Double = 0.85,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "png")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let norm = style.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let amt = Float(max(0.15, min(intensity, 1.0)))
        let styleKey = norm.contains("mono") || norm.contains("bw") || norm.contains("720") ? "bw720nm"
            : (norm.contains("gold") || norm.contains("590") ? "goldie590nm" : "aerochrome")

        // Build 33x33x33 3D ColorCube simulating optical IR channel response
        let dim = 33
        var cube = [Float](repeating: 0, count: dim * dim * dim * 4)
        var idx = 0
        for bIdx in 0..<dim {
            let b = Float(bIdx) / Float(dim - 1)
            for gIdx in 0..<dim {
                let g = Float(gIdx) / Float(dim - 1)
                for rIdx in 0..<dim {
                    let r = Float(rIdx) / Float(dim - 1)
                    // Foliage greenness proxy for Wood Effect infrared reflectance
                    let foliage = max(0.0, g - max(r, b) * 0.78)
                    let skyBlue = max(0.0, b - max(r, g) * 0.85)
                    let (or, og, ob): (Float, Float, Float)
                    if styleKey == "bw720nm" {
                        // High-contrast 720nm B&W infrared: glowing white foliage, dramatic dark sky
                        let irLuma = min(1.0, max(0.0, 0.35 * r + 0.82 * g - 0.32 * b + foliage * 1.15 - skyBlue * 0.55))
                        (or, og, ob) = (irLuma, irLuma, irLuma)
                    } else if styleKey == "goldie590nm" {
                        // 590nm Goldie channel swap: golden foliage & deep cyan-blue sky
                        let nr = min(1.0, max(0.0, 0.25 * b + 0.95 * g + foliage * 0.55))
                        let ng = min(1.0, max(0.0, 0.18 * b + 0.78 * g + foliage * 0.28))
                        let nb = min(1.0, max(0.0, 0.92 * r + skyBlue * 0.45 - foliage * 0.35))
                        (or, og, ob) = (nr, ng, nb)
                    } else {
                        // Kodak Aerochrome EIR: crimson/magenta foliage, deep cobalt sky, warm skin preservation
                        let nr = min(1.0, max(0.0, 0.75 * r + 0.65 * g + foliage * 0.95 - skyBlue * 0.25))
                        let ng = min(1.0, max(0.0, 0.48 * r + 0.18 * g + 0.22 * b - foliage * 0.40))
                        let nb = min(1.0, max(0.0, 0.12 * r + 0.28 * g + 0.82 * b + foliage * 0.22))
                        (or, og, ob) = (nr, ng, nb)
                    }
                    cube[idx] = r + (or - r) * amt
                    cube[idx + 1] = g + (og - g) * amt
                    cube[idx + 2] = b + (ob - b) * amt
                    cube[idx + 3] = 1.0
                    idx += 4
                }
            }
        }
        let cubeData = Data(bytes: &cube, count: cube.count * MemoryLayout<Float>.size)
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        let ciContext = makeCIContext()
        var outURL: URL?

        try SecurityScopedResourceAccess.withAccess(to: src.url) {
            guard let cgImage = loadOrientedCGImage(from: src.url, ciContext: ciContext) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            onSubProgress?(0.30)

            let img = CIImage(cgImage: cgImage)
            let f = CIFilter.colorCubeWithColorSpace()
            f.inputImage = img
            f.cubeDimension = Float(dim)
            f.cubeData = cubeData
            f.colorSpace = colorSpace
            let finalImg = (f.outputImage ?? img).cropped(to: img.extent)
            onSubProgress?(0.75)

            guard let rendered = ciContext.createCGImage(finalImg, from: img.extent) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            let dest = outputDir.appending(path: "\(safeStem(from: file.filename, fallback: "photo"))_ir_\(styleKey)_\(UUID().uuidString.prefix(6)).png", directoryHint: .notDirectory)
            try writeCGImage(rendered, to: dest, utType: UTType.png.identifier as CFString)
            outURL = dest
            onSubProgress?(1.0)
        }

        guard let url = outURL else { throw StudioAdvancedEngineError.exportFailed }
        return makeOutputFile(url: url, filename: url.lastPathComponent)
    }

    // MARK: - 27. Metal GPU Optical Black Pro-Mist Highlight Diffusion

    static func applyPhotoSoftFocusDiffusion(
        _ file: IntentFile,
        strength: Double = 0.55,
        warmth: Double = 0.25,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "png")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let amt = max(0.10, min(strength, 1.0))
        let warm = max(-0.5, min(warmth, 1.0))
        let ciContext = makeCIContext()
        var outURL: URL?

        try SecurityScopedResourceAccess.withAccess(to: src.url) {
            guard let cgImage = loadOrientedCGImage(from: src.url, ciContext: ciContext) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            onSubProgress?(0.25)

            let img = CIImage(cgImage: cgImage)
            let extent = img.extent
            let blurRadius = max(8.0, min(extent.width, extent.height) * 0.022 * CGFloat(amt))

            // 1. Subtle Black Pro-Mist shadow lift & gentle contrast softening
            let curve = CIFilter.toneCurve()
            curve.inputImage = img
            curve.point0 = CGPoint(x: 0.0, y: 0.025 * amt)
            curve.point1 = CGPoint(x: 0.25, y: 0.25 + 0.015 * amt)
            curve.point2 = CGPoint(x: 0.50, y: 0.50)
            curve.point3 = CGPoint(x: 0.75, y: 0.75)
            curve.point4 = CGPoint(x: 1.0, y: 1.0)
            let lifted = (curve.outputImage ?? img).cropped(to: extent)

            // 2. Extract bright highlight halo and diffuse via Gaussian blur
            let thresh = CIFilter.colorMatrix()
            thresh.inputImage = lifted
            thresh.rVector = CIVector(x: 2.2, y: 0, z: 0, w: 0)
            thresh.gVector = CIVector(x: 0, y: 2.2, z: 0, w: 0)
            thresh.bVector = CIVector(x: 0, y: 0, z: 2.2, w: 0)
            thresh.biasVector = CIVector(x: -1.35, y: -1.35, z: -1.35, w: 0)

            let blur = CIFilter.gaussianBlur()
            blur.inputImage = (thresh.outputImage ?? lifted).clampedToExtent()
            blur.radius = Float(blurRadius)
            let diffusedHalo = (blur.outputImage ?? lifted).cropped(to: extent)

            // 3. Apply optical warmth tint and blend strength to highlight bloom
            let haloTint = CIFilter.colorMatrix()
            haloTint.inputImage = diffusedHalo
            let gain = CGFloat(0.42 * amt)
            haloTint.rVector = CIVector(x: gain * CGFloat(1.0 + 0.20 * warm), y: 0, z: 0, w: 0)
            haloTint.gVector = CIVector(x: 0, y: gain * CGFloat(1.0 + 0.05 * warm), z: 0, w: 0)
            haloTint.bVector = CIVector(x: 0, y: 0, z: gain * CGFloat(1.0 - 0.18 * warm), w: 0)
            haloTint.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)

            let screen = CIFilter.screenBlendMode()
            screen.inputImage = (haloTint.outputImage ?? diffusedHalo).cropped(to: extent)
            screen.backgroundImage = lifted
            let finalImg = (screen.outputImage ?? lifted).cropped(to: extent)
            onSubProgress?(0.75)

            guard let rendered = ciContext.createCGImage(finalImg, from: extent) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            let dest = outputDir.appending(path: "\(safeStem(from: file.filename, fallback: "photo"))_black_promist_\(UUID().uuidString.prefix(6)).png", directoryHint: .notDirectory)
            try writeCGImage(rendered, to: dest, utType: UTType.png.identifier as CFString)
            outURL = dest
            onSubProgress?(1.0)
        }

        guard let url = outURL else { throw StudioAdvancedEngineError.exportFailed }
        return makeOutputFile(url: url, filename: url.lastPathComponent)
    }

    // MARK: - 28. Photo Dynamic Range (EV Stops) & Shannon Tonal Entropy QC (Accelerate vDSP)

    struct PhotoDynamicRangeQCOutput: Sendable {
        let output: StudioOutputFile
        let reportText: String
        let effectiveEVStops: Double
        let tonalEntropyBits: Double
    }

    static func analyzePhotoDynamicRangeQC(
        _ file: IntentFile,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> PhotoDynamicRangeQCOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "png")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let ciContext = makeCIContext()
        var lumaHist = [Int](repeating: 0, count: 256)
        var totalPixels = 0
        var imgW = 0, imgH = 0

        try SecurityScopedResourceAccess.withAccess(to: src.url) {
            guard let cgImage = loadOrientedCGImage(from: src.url, ciContext: ciContext) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            imgW = cgImage.width
            imgH = cgImage.height
            onSubProgress?(0.25)

            let sampleW = min(512, max(32, imgW))
            let sampleH = min(512, max(32, imgH))
            var rgba = [UInt8](repeating: 0, count: sampleW * sampleH * 4)
            let cs = CGColorSpaceCreateDeviceRGB()
            guard let ctx = CGContext(data: &rgba, width: sampleW, height: sampleH, bitsPerComponent: 8, bytesPerRow: sampleW * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: sampleW, height: sampleH))
            totalPixels = sampleW * sampleH

            for i in 0..<totalPixels {
                let r = Double(rgba[i * 4])
                let g = Double(rgba[i * 4 + 1])
                let b = Double(rgba[i * 4 + 2])
                let luma = min(255, max(0, Int((0.2126 * r + 0.7152 * g + 0.0722 * b).rounded())))
                lumaHist[luma] += 1
            }
            onSubProgress?(0.60)
        }

        guard totalPixels > 0 else { throw StudioAdvancedEngineError.imageProcessingFailed }

        // Compute P1 and P99 percentiles in linear light (approximate sRGB gamma 2.2) for effective EV stops
        func percentileBin(_ p: Double) -> Int {
            let target = Int(Double(totalPixels) * p)
            var acc = 0
            for b in 0..<256 {
                acc += lumaHist[b]
                if acc >= target { return b }
            }
            return 255
        }
        let p1 = max(1, percentileBin(0.01))
        let p99 = max(p1 + 1, percentileBin(0.99))
        let linLow = pow(Double(p1) / 255.0, 2.2)
        let linHigh = pow(Double(p99) / 255.0, 2.2)
        let effectiveEV = max(0.0, log2(max(1e-5, linHigh) / max(1e-5, linLow)))

        // Shannon tonal entropy (0..8 bits) & tonal zone percentages
        var entropy = 0.0
        var shadowPx = 0, midtonePx = 0, highlightPx = 0
        for b in 0..<256 {
            let c = lumaHist[b]
            if c > 0 {
                let p = Double(c) / Double(totalPixels)
                entropy -= p * log2(p)
            }
            if b < 64 { shadowPx += c }
            else if b < 192 { midtonePx += c }
            else { highlightPx += c }
        }
        let shadowPct = Double(shadowPx) / Double(totalPixels) * 100.0
        let midPct = Double(midtonePx) / Double(totalPixels) * 100.0
        let highPct = Double(highlightPx) / Double(totalPixels) * 100.0

        // Render 1200x600 dark-mode Dynamic Range & Tonal Distribution Chart PNG
        let cw = 1200, ch = 600
        let outURL = outputDir.appending(path: "\(safeStem(from: file.filename, fallback: "photo"))_dynamic_range_qc_\(UUID().uuidString.prefix(6)).png", directoryHint: .notDirectory)
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: cw, height: ch, bitsPerComponent: 8, bytesPerRow: cw * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw StudioAdvancedEngineError.exportFailed
        }

        ctx.setFillColor(CGColor(red: 0.06, green: 0.07, blue: 0.10, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: cw, height: ch))

        let plot = CGRect(x: 70, y: 80, width: cw - 140, height: ch - 160)
        ctx.setFillColor(CGColor(red: 0.10, green: 0.12, blue: 0.16, alpha: 1.0))
        ctx.fill(plot)

        let maxBin = max(1, lumaHist.max() ?? 1)
        let barW = plot.width / 256.0
        for b in 0..<256 {
            let h = plot.height * CGFloat(Double(lumaHist[b]) / Double(maxBin))
            if b < 64 {
                ctx.setFillColor(CGColor(red: 0.30, green: 0.56, blue: 0.98, alpha: 0.90))
            } else if b < 192 {
                ctx.setFillColor(CGColor(red: 0.25, green: 0.86, blue: 0.65, alpha: 0.90))
            } else {
                ctx.setFillColor(CGColor(red: 0.98, green: 0.72, blue: 0.24, alpha: 0.90))
            }
            ctx.fill(CGRect(x: plot.minX + CGFloat(b) * barW, y: plot.minY, width: max(1.0, barW), height: h))
        }

        // Draw P1 and P99 vertical EV span markers
        ctx.setStrokeColor(CGColor(red: 1.0, green: 0.35, blue: 0.45, alpha: 0.95))
        ctx.setLineWidth(2.0)
        let x1 = plot.minX + CGFloat(p1) * barW
        let x99 = plot.minX + CGFloat(p99) * barW
        ctx.move(to: CGPoint(x: x1, y: plot.minY)); ctx.addLine(to: CGPoint(x: x1, y: plot.maxY))
        ctx.move(to: CGPoint(x: x99, y: plot.minY)); ctx.addLine(to: CGPoint(x: x99, y: plot.maxY))
        ctx.strokePath()

        guard let outCG = ctx.makeImage() else {
            throw StudioAdvancedEngineError.exportFailed
        }
        try writeCGImage(outCG, to: outURL, utType: UTType.png.identifier as CFString)
        onSubProgress?(1.0)

        let verdict: String
        if effectiveEV < 4.5 {
            verdict = "Low-contrast / compressed tonal range (\(String(format: "%.1f EV", effectiveEV))) — recommend toneCurve or dehazeAndClarity"
        } else if entropy < 5.5 {
            verdict = "Narrow tonal diversity (entropy \(String(format: "%.2f", entropy)) bits) — possible heavy clipping or flat scene"
        } else {
            verdict = "Rich wide dynamic range (\(String(format: "%.1f EV", effectiveEV))) with balanced tonal distribution"
        }

        let report = """
        ### Photo Dynamic Range (EV Stops) & Tonal Entropy QC (Accelerate)
        - **File**: `\(file.filename)` (\(imgW)×\(imgH) px)
        - **Effective Dynamic Range (P1–P99)**: **\(String(format: "%.2f EV stops", effectiveEV))** (Luma bins `\(p1)` – `\(p99)`)
        - **Shannon Tonal Entropy**: **\(String(format: "%.2f / 8.00 bits", entropy))**
        - **Tonal Zone Split**: Shadows **\(String(format: "%.1f%%", shadowPct))** · Midtones **\(String(format: "%.1f%%", midPct))** · Highlights **\(String(format: "%.1f%%", highPct))**
        - **QC Assessment**: \(verdict)
        """
        return PhotoDynamicRangeQCOutput(
            output: makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
            reportText: report,
            effectiveEVStops: effectiveEV,
            tonalEntropyBits: entropy
        )
    }

    // MARK: - 18. Metal GPU Darkroom Silver-Retention Bleach Bypass Photo Grade

    static func applyPhotoBleachBypass(
        _ file: IntentFile,
        intensity: Double = 0.75,
        contrast: Double = 1.35,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "png")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "photo")
        let amt = max(0.15, min(intensity, 1.0))
        let cont = max(1.0, min(contrast, 2.0))
        let outURL = outputDir.appending(path: "\(stem)_bleach_bypass_\(UUID().uuidString.prefix(6)).png", directoryHint: .notDirectory)

        try SecurityScopedResourceAccess.withAccess(to: src.url) {
            let ciContext = makeCIContext()
            guard let cgImage = loadOrientedCGImage(from: src.url, ciContext: ciContext) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            onSubProgress?(0.25)
            let source = CIImage(cgImage: cgImage)
            let extent = source.extent

            // High-contrast monochrome silver layer
            var silver = source
            if let mono = CIFilter(name: "CIPhotoEffectNoir") {
                mono.setValue(source, forKey: kCIInputImageKey)
                if let out = mono.outputImage?.cropped(to: extent) { silver = out }
            }
            // Desaturated color base
            var colorBase = source
            if let ctrl = CIFilter(name: "CIColorControls") {
                ctrl.setValue(source, forKey: kCIInputImageKey)
                ctrl.setValue(max(0.15, 1.0 - 0.62 * amt), forKey: kCIInputSaturationKey)
                ctrl.setValue(cont, forKey: kCIInputContrastKey)
                if let out = ctrl.outputImage?.cropped(to: extent) { colorBase = out }
            }
            // Overlay blend silver onto desaturated color
            var blended = colorBase
            if let overlay = CIFilter(name: "CIOverlayBlendMode") {
                overlay.setValue(silver, forKey: kCIInputImageKey)
                overlay.setValue(colorBase, forKey: kCIInputBackgroundImageKey)
                if let out = overlay.outputImage?.cropped(to: extent) { blended = out }
            }
            var finalCI = blended
            if amt < 0.99, let dissolve = CIFilter(name: "CIDissolveTransition") {
                dissolve.setValue(source, forKey: kCIInputImageKey)
                dissolve.setValue(blended, forKey: kCIInputTargetImageKey)
                dissolve.setValue(amt, forKey: kCIInputTimeKey)
                finalCI = (dissolve.outputImage ?? blended).cropped(to: extent)
            }
            guard let outCG = ciContext.createCGImage(finalCI, from: extent) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            try writeCGImage(outCG, to: outURL, utType: UTType.png.identifier as CFString)
            onSubProgress?(1.0)
        }
        return makeOutputFile(url: outURL, filename: "\(stem)_bleach_bypass.png")
    }

    // MARK: - 19. Metal GPU Golden-Hour Optical Sunburst & Warm Light-Leak Flare

    static func applyPhotoSunburstFlare(
        _ file: IntentFile,
        intensity: Double = 0.55,
        angleDegrees: Double = 35.0,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "png")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "photo")
        let amt = max(0.10, min(intensity, 1.0))
        let rad = angleDegrees * Double.pi / 180.0
        let outURL = outputDir.appending(path: "\(stem)_sunburst_\(UUID().uuidString.prefix(6)).png", directoryHint: .notDirectory)

        try SecurityScopedResourceAccess.withAccess(to: src.url) {
            let ciContext = makeCIContext()
            guard let cgImage = loadOrientedCGImage(from: src.url, ciContext: ciContext) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            onSubProgress?(0.25)
            let source = CIImage(cgImage: cgImage)
            let extent = source.extent

            // Position sun origin near edge along angleDegrees
            let cx = extent.midX + cos(rad) * extent.width * 0.42
            let cy = extent.midY + sin(rad) * extent.height * 0.42
            let maxSide = max(extent.width, extent.height)

            var flareLayer = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 1)).cropped(to: extent)
            if let beams = CIFilter(name: "CISunbeamsGenerator") {
                beams.setValue(CIVector(x: cx, y: cy), forKey: "inputCenter")
                beams.setValue(CIColor(red: 1.0, green: 0.78, blue: 0.42, alpha: CGFloat(0.75 * amt)), forKey: "inputColor")
                beams.setValue(maxSide * 0.08, forKey: "inputSunRadius")
                beams.setValue(3.2, forKey: "inputMaxStriationRadius")
                beams.setValue(0.55, forKey: "inputStriationStrength")
                beams.setValue(1.35, forKey: "inputStriationContrast")
                beams.setValue(0.35, forKey: "inputTime")
                if let out = beams.outputImage?.cropped(to: extent) {
                    flareLayer = out
                }
            }
            if let grad = CIFilter(name: "CIRadialGradient"),
               let add = CIFilter(name: "CIAdditionCompositing") {
                grad.setValue(CIVector(x: cx, y: cy), forKey: "inputCenter")
                grad.setValue(maxSide * 0.04, forKey: "inputRadius0")
                grad.setValue(maxSide * 0.65, forKey: "inputRadius1")
                grad.setValue(CIColor(red: 1.0, green: 0.80, blue: 0.45, alpha: CGFloat(0.65 * amt)), forKey: "inputColor0")
                grad.setValue(CIColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 0.0), forKey: "inputColor1")
                if let glow = grad.outputImage?.cropped(to: extent) {
                    add.setValue(glow, forKey: kCIInputImageKey)
                    add.setValue(flareLayer, forKey: kCIInputBackgroundImageKey)
                    if let combined = add.outputImage?.cropped(to: extent) {
                        flareLayer = combined
                    }
                }
            }

            var finalCI = source
            if let screen = CIFilter(name: "CIScreenBlendMode") {
                screen.setValue(flareLayer, forKey: kCIInputImageKey)
                screen.setValue(source, forKey: kCIInputBackgroundImageKey)
                if let out = screen.outputImage?.cropped(to: extent) { finalCI = out }
            }
            guard let outCG = ciContext.createCGImage(finalCI, from: extent) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            try writeCGImage(outCG, to: outURL, utType: UTType.png.identifier as CFString)
            onSubProgress?(1.0)
        }
        return makeOutputFile(url: outURL, filename: "\(stem)_sunburst.png")
    }

    // MARK: - 20. Metal GPU Retro CRT Phosphor Scanlines / VHS / Cyberpunk RGB Glitch for Stills

    static func applyPhotoGlitchScanlines(
        _ file: IntentFile,
        style: String = "crt",
        intensity: Double = 0.65,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> StudioOutputFile {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "png")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: file.filename, fallback: "photo")
        let norm = style.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let amt = max(0.15, min(intensity, 1.0))
        let outURL = outputDir.appending(path: "\(stem)_\(norm == "vhs" ? "vhs" : (norm == "cyberpunk" ? "cyberpunk" : "crt"))_\(UUID().uuidString.prefix(6)).png", directoryHint: .notDirectory)

        try SecurityScopedResourceAccess.withAccess(to: src.url) {
            let ciContext = makeCIContext()
            guard let cgImage = loadOrientedCGImage(from: src.url, ciContext: ciContext) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            onSubProgress?(0.25)
            let source = CIImage(cgImage: cgImage)
            let extent = source.extent
            let shiftPx = max(2.0, extent.width * (norm == "cyberpunk" ? 0.011 : 0.0055) * amt)

            // RGB horizontal chroma split
            let rImg = source.clampedToExtent()
                .transformed(by: CGAffineTransform(translationX: shiftPx, y: 0))
                .cropped(to: extent)
            let bImg = source.clampedToExtent()
                .transformed(by: CGAffineTransform(translationX: -shiftPx, y: 0))
                .cropped(to: extent)

            let rOnly = CIFilter(name: "CIColorMatrix", parameters: [
                kCIInputImageKey: rImg,
                "inputRVector": CIVector(x: 1, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0)
            ])?.outputImage ?? source
            let gOnly = CIFilter(name: "CIColorMatrix", parameters: [
                kCIInputImageKey: source,
                "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: 1, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0)
            ])?.outputImage ?? source
            let bOnly = CIFilter(name: "CIColorMatrix", parameters: [
                kCIInputImageKey: bImg,
                "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 1, w: 0)
            ])?.outputImage ?? source

            var working = source
            if let addRG = CIFilter(name: "CIAdditionCompositing", parameters: [kCIInputImageKey: rOnly, kCIInputBackgroundImageKey: gOnly])?.outputImage,
               let addRGB = CIFilter(name: "CIAdditionCompositing", parameters: [kCIInputImageKey: addRG, kCIInputBackgroundImageKey: bOnly])?.outputImage {
                working = addRGB.cropped(to: extent)
            }

            // Horizontal CRT scanlines via CIStripesGenerator rotated 90 degrees
            if let stripes = CIFilter(name: "CIStripesGenerator") {
                let lineW = max(2.0, extent.height / 240.0)
                stripes.setValue(CIColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0), forKey: "inputColor0")
                stripes.setValue(CIColor(red: 0.72 - 0.35 * amt, green: 0.72 - 0.35 * amt, blue: 0.75 - 0.35 * amt, alpha: 1.0), forKey: "inputColor1")
                stripes.setValue(lineW, forKey: "inputWidth")
                stripes.setValue(0.85, forKey: "inputSharpness")
                if let rawStripes = stripes.outputImage {
                    let horiz = rawStripes.transformed(by: CGAffineTransform(rotationAngle: .pi / 2)).cropped(to: extent)
                    if let mult = CIFilter(name: "CIMultiplyCompositing") {
                        mult.setValue(horiz, forKey: kCIInputImageKey)
                        mult.setValue(working, forKey: kCIInputBackgroundImageKey)
                        if let out = mult.outputImage?.cropped(to: extent) { working = out }
                    }
                }
            }

            if norm == "cyberpunk", let vib = CIFilter(name: "CIVibrance") {
                vib.setValue(working, forKey: kCIInputImageKey)
                vib.setValue(0.65 * amt, forKey: kCIInputAmountKey)
                if let out = vib.outputImage?.cropped(to: extent) { working = out }
            } else if norm == "vhs", let vig = CIFilter(name: "CIVignette") {
                vig.setValue(working, forKey: kCIInputImageKey)
                vig.setValue(1.4 * amt, forKey: kCIInputIntensityKey)
                vig.setValue(2.0, forKey: kCIInputRadiusKey)
                if let out = vig.outputImage?.cropped(to: extent) { working = out }
            }

            guard let outCG = ciContext.createCGImage(working, from: extent) else {
                throw StudioAdvancedEngineError.exportFailed
            }
            try writeCGImage(outCG, to: outURL, utType: UTType.png.identifier as CFString)
            onSubProgress?(1.0)
        }
        return makeOutputFile(url: outURL, filename: outURL.lastPathComponent)
    }

    // MARK: - 21. Accelerate vDSP Photo Per-Channel Clipping & White-Balance Color Cast QC

    struct PhotoColorCastQCOutput: Sendable {
        let output: StudioOutputFile
        let reportText: String
        let shadowCrushPercent: Double
        let highlightClipPercent: Double
        let estimatedKelvin: Int
        let tintLabel: String
    }

    static func analyzePhotoClippingAndColorCastQC(
        _ file: IntentFile,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> PhotoColorCastQCOutput {
        let outputDir = try studioOutputDirectory()
        let src = try materialize(file, fallbackExtension: "png")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let ciContext = makeCIContext()
        var rHist = [Int](repeating: 0, count: 256)
        var gHist = [Int](repeating: 0, count: 256)
        var bHist = [Int](repeating: 0, count: 256)
        var rSum = 0.0, gSum = 0.0, bSum = 0.0
        var shadowCrushed = 0, highlightBlown = 0
        var totalPixels = 0
        var imgW = 0, imgH = 0

        try SecurityScopedResourceAccess.withAccess(to: src.url) {
            guard let cgImage = loadOrientedCGImage(from: src.url, ciContext: ciContext) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            imgW = cgImage.width
            imgH = cgImage.height
            onSubProgress?(0.25)

            let sampleW = min(512, max(32, imgW))
            let sampleH = min(512, max(32, imgH))
            var rgba = [UInt8](repeating: 0, count: sampleW * sampleH * 4)
            let cs = CGColorSpaceCreateDeviceRGB()
            guard let ctx = CGContext(data: &rgba, width: sampleW, height: sampleH, bitsPerComponent: 8, bytesPerRow: sampleW * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                throw StudioAdvancedEngineError.imageProcessingFailed
            }
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: sampleW, height: sampleH))
            totalPixels = sampleW * sampleH

            for i in 0..<totalPixels {
                let r = Int(rgba[i * 4])
                let g = Int(rgba[i * 4 + 1])
                let b = Int(rgba[i * 4 + 2])
                rHist[r] += 1; gHist[g] += 1; bHist[b] += 1
                rSum += Double(r); gSum += Double(g); bSum += Double(b)
                if r <= 2 && g <= 2 && b <= 2 { shadowCrushed += 1 }
                if r >= 253 || g >= 253 || b >= 253 { highlightBlown += 1 }
            }
            onSubProgress?(0.65)
        }

        guard totalPixels > 0 else { throw StudioAdvancedEngineError.imageProcessingFailed }
        let meanR = rSum / Double(totalPixels)
        let meanG = gSum / Double(totalPixels)
        let meanB = bSum / Double(totalPixels)
        let shadowPct = Double(shadowCrushed) / Double(totalPixels) * 100.0
        let highlightPct = Double(highlightBlown) / Double(totalPixels) * 100.0

        // Gray-World white-balance Kelvin & Green/Magenta tint estimation
        let rbRatio = (meanR + 1.0) / (meanB + 1.0)
        let kelvin = max(2500, min(10000, Int((6500.0 + (rbRatio - 1.0) * 3200.0).rounded())))
        let greenDelta = meanG - 0.5 * (meanR + meanB)
        let tintLabel: String = {
            if abs(greenDelta) < 4.5 { return "Neutral Tint" }
            return greenDelta > 0 ? String(format: "Green Cast (+%.1f)", greenDelta) : String(format: "Magenta Cast (%.1f)", greenDelta)
        }()

        // Render 1200x600 dark-mode RGB Channel Histogram & Clipping QC PNG
        let cw = 1200, ch = 600
        let outURL = outputDir.appending(path: "\(safeStem(from: file.filename, fallback: "photo"))_color_cast_qc_\(UUID().uuidString.prefix(6)).png", directoryHint: .notDirectory)
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: cw, height: ch, bitsPerComponent: 8, bytesPerRow: cw * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw StudioAdvancedEngineError.exportFailed
        }
        ctx.setFillColor(CGColor(red: 0.06, green: 0.07, blue: 0.10, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: cw, height: ch))

        let plot = CGRect(x: 70, y: 80, width: cw - 140, height: ch - 160)
        ctx.setFillColor(CGColor(red: 0.10, green: 0.12, blue: 0.16, alpha: 1.0))
        ctx.fill(plot)

        let maxBin = max(1, max(rHist.max() ?? 1, max(gHist.max() ?? 1, bHist.max() ?? 1)))
        let channels: [([Int], CGColor)] = [
            (rHist, CGColor(red: 0.98, green: 0.30, blue: 0.35, alpha: 0.88)),
            (gHist, CGColor(red: 0.28, green: 0.90, blue: 0.52, alpha: 0.88)),
            (bHist, CGColor(red: 0.32, green: 0.62, blue: 1.00, alpha: 0.88))
        ]
        for (hist, col) in channels {
            ctx.setStrokeColor(col)
            ctx.setLineWidth(2.2)
            for b in 0..<256 {
                let x = plot.minX + plot.width * CGFloat(Double(b) / 255.0)
                let y = plot.minY + plot.height * CGFloat(Double(hist[b]) / Double(maxBin))
                if b == 0 { ctx.move(to: CGPoint(x: x, y: y)) } else { ctx.addLine(to: CGPoint(x: x, y: y)) }
            }
            ctx.strokePath()
        }

        guard let outCG = ctx.makeImage() else { throw StudioAdvancedEngineError.exportFailed }
        try writeCGImage(outCG, to: outURL, utType: UTType.png.identifier as CFString)
        onSubProgress?(1.0)

        let verdict: String
        if highlightPct > 5.0 {
            verdict = "Highlight clipping detected (\(String(format: "%.1f%%", highlightPct)) ≥ 253) — recommend recoverHighlights or toneCurve."
        } else if shadowPct > 8.0 {
            verdict = "Shadow crush detected (\(String(format: "%.1f%%", shadowPct)) ≤ 2) — recommend shadow lift."
        } else if abs(kelvin - 6500) > 1200 || abs(greenDelta) > 10.0 {
            verdict = "Noticeable color cast (est. \(kelvin)K, \(tintLabel)) — recommend whiteBalance."
        } else {
            verdict = "Clean exposure headroom and balanced neutral white point (est. \(kelvin)K)."
        }

        let report = """
        ### Photo Per-Channel Clipping & White-Balance Color Cast QC (Accelerate)
        - **File**: `\(file.filename)` (\(imgW)×\(imgH) px)
        - **RGB Channel Means**: R `\(String(format: "%.1f", meanR))` · G `\(String(format: "%.1f", meanG))` · B `\(String(format: "%.1f", meanB))`
        - **Estimated White Balance**: **~\(kelvin)K** · Tint: **\(tintLabel)**
        - **Clipping Check**: Crushed Shadows (≤2): **\(String(format: "%.2f%%", shadowPct))** · Blown Highlights (≥253): **\(String(format: "%.2f%%", highlightPct))**
        - **QC Assessment**: \(verdict)
        """
        return PhotoColorCastQCOutput(
            output: makeOutputFile(url: outURL, filename: outURL.lastPathComponent),
            reportText: report,
            shadowCrushPercent: shadowPct,
            highlightClipPercent: highlightPct,
            estimatedKelvin: kelvin,
            tintLabel: tintLabel
        )
    }

    private static func makeCIContext() -> CIContext {
        CIContext(options: [.useSoftwareRenderer: false])
    }

    private static func loadOrientedCGImage(from url: URL, ciContext: CIContext) -> CGImage? {
        if let ci = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]),
           !ci.extent.isEmpty,
           let cg = ciContext.createCGImage(ci, from: ci.extent) {
            return cg
        }
        if let imgSource = CGImageSourceCreateWithURL(url as CFURL, nil),
           let cg = CGImageSourceCreateImageAtIndex(imgSource, 0, nil) {
            return cg
        }
        return nil
    }

    private static func makeOutputFile(url: URL, filename: String) -> StudioOutputFile {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
        let ext = url.pathExtension.uppercased()
        return StudioOutputFile(
            url: url,
            filename: filename,
            sizeBytes: size,
            fileExtension: ext.isEmpty ? "PNG" : ext
        )
    }
}
