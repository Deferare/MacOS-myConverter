import Accelerate
import AppIntents
import CoreGraphics
import CoreImage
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

            let cgFrame: CGImage? = try SecurityScopedResourceAccess.withAccess(to: src.url) {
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
