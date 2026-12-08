import AppIntents
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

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
