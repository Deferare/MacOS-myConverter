import CoreGraphics
import Foundation
import ImageIO

extension ImageConversionEngine {
    nonisolated private static let opaqueImageFormatIDs: Set<String> = [
        "public.jpeg",
        "com.microsoft.bmp"
    ]

    nonisolated private static let eightBitOnlyImageFormatIDs: Set<String> = [
        "public.jpeg",
        "com.microsoft.bmp",
        "com.compuserve.gif"
    ]

    nonisolated private static let cmykCapableImageFormatIDs: Set<String> = [
        "public.jpeg",
        "public.tiff",
        "com.adobe.photoshop-image"
    ]

    nonisolated private static let indexedCapableImageFormatIDs: Set<String> = [
        "public.png",
        "com.compuserve.gif",
        "public.tiff"
    ]

    nonisolated private static let exifOrientationAwareImageFormatIDs: Set<String> = [
        "public.jpeg",
        "public.heic",
        "public.heif",
        "public.tiff",
        "org.webmproject.webp",
        "public.avif",
        "public.jpeg-xl"
    ]

    #if os(iOS)
    nonisolated private static let directFullDecodeMaxPixelDimension = 4096
    #else
    nonisolated private static let directFullDecodeMaxPixelDimension = 8192
    #endif

    nonisolated static func convertSyncUsingImageIO(
        inputURL: URL,
        outputURL: URL,
        outputSettings: ImageOutputSettings,
        isCancelled: () -> Bool = { Task.isCancelled }
    ) throws -> URL {
        try autoreleasepool {
            func checkCancelled() throws {
                if isCancelled() {
                    throw CancellationError()
                }
            }

            let token = PerformanceSignpost.begin("ImageEncode", message: inputURL.lastPathComponent)
            defer {
                PerformanceSignpost.end("ImageEncode", token: token, message: inputURL.lastPathComponent)
            }

            guard let outputUTTypeIdentifier = outputSettings.containerFormat.imageIOUTTypeIdentifier,
                  imageIODestinationTypeIdentifiers().contains(outputUTTypeIdentifier.lowercased()) else {
                throw ImageConversionError.unsupportedOutputFormat(outputSettings.containerFormat)
            }

            try OutputPathUtilities.removeFileIfExists(at: outputURL)
            try checkCancelled()

            let sourceOptions: CFDictionary = [
                kCGImageSourceShouldCache: false
            ] as CFDictionary
            guard let source = CGImageSourceCreateWithURL(inputURL as CFURL, sourceOptions) else {
                throw ImageConversionError.unreadableImage
            }

            guard CGImageSourceGetCount(source) > 0 else {
                throw ImageConversionError.noFramesFound
            }

            let metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            let orientation = extractEXIFOrientation(from: metadata)
            let formatID = outputSettings.containerFormat.normalizedID
            let destinationIsOpaque = opaqueImageFormatIDs.contains(formatID)
            let destinationIsEightBitOnly = eightBitOnlyImageFormatIDs.contains(formatID)
            let forceBakeOrientation = !exifOrientationAwareImageFormatIDs.contains(formatID) && orientation != 1

            let decoded = try decodeSourceImage(
                from: source,
                metadata: metadata,
                orientation: orientation,
                resolution: outputSettings.resolution
            )
            let sourceHasAlpha = imageHasAlpha(decoded.image)

            try checkCancelled()

            let effectiveOrientation: UInt32 = decoded.orientationAlreadyApplied ? 1 : orientation
            let sourceColorModel = decoded.image.colorSpace?.model
            let needsRGBConversion = (!cmykCapableImageFormatIDs.contains(formatID) && sourceColorModel == .cmyk)
                || (!indexedCapableImageFormatIDs.contains(formatID) && sourceColorModel == .indexed)
                || sourceColorModel == .lab
                || sourceColorModel == .deviceN
            let transformed = try transformImageIfNeeded(
                decoded.image,
                orientation: effectiveOrientation,
                resolution: outputSettings.resolution,
                flattenAlphaToWhite: destinationIsOpaque && sourceHasAlpha,
                forceBakeOrientation: !decoded.orientationAlreadyApplied && forceBakeOrientation,
                capToEightBit: destinationIsEightBitOnly,
                forceRGBColorSpace: needsRGBConversion
            )
            let outputImage = transformed.image
            let normalizedOrientation = decoded.orientationAlreadyApplied || transformed.didNormalizeOrientation
            let didChangeOrientation = orientation != 1 && normalizedOrientation
            let didReRender = decoded.didPreDownsample || transformed.didRender

            try checkCancelled()

            guard let destination = CGImageDestinationCreateWithURL(
                outputURL as CFURL,
                outputUTTypeIdentifier as CFString,
                1,
                nil
            ) else {
                throw ImageConversionError.unsupportedOutputFormat(outputSettings.containerFormat)
            }

            var destinationProperties = sanitizedDestinationProperties(
                from: metadata,
                targetFormatID: formatID,
                outputWidth: outputImage.width,
                outputHeight: outputImage.height,
                didNormalizeOrientation: normalizedOrientation,
                didReRender: didReRender
            )
            if let quality = outputSettings.compressionQuality,
               quality.isFinite,
               outputSettings.containerFormat.supportsCompressionQuality {
                destinationProperties[kCGImageDestinationLossyCompressionQuality] = max(0, min(quality, 1))
            }
            if formatID == "public.png" {
                ImageConversionCoreSupport.applyPNGCompressionLevel(
                    outputSettings.pngCompressionLevel,
                    to: &destinationProperties
                )
            }

            CGImageDestinationAddImage(destination, outputImage, destinationProperties as CFDictionary)
            let didResize = decoded.didPreDownsample
                || max(outputImage.width, outputImage.height) != max(decoded.image.width, decoded.image.height)
                || min(outputImage.width, outputImage.height) != min(decoded.image.width, decoded.image.height)
            ImageConversionCoreSupport.copySupportedGainMaps(
                from: source,
                index: 0,
                to: destination,
                targetFormatID: formatID,
                didChangeOrientation: didChangeOrientation,
                didResize: didResize
            )
            guard CGImageDestinationFinalize(destination) else {
                try? OutputPathUtilities.removeFileIfExists(at: outputURL)
                throw ImageConversionError.encodingFailed
            }
            let outputPath = outputURL.path(percentEncoded: false)
            guard FileManager.default.fileExists(atPath: outputPath),
                  let attributes = try? FileManager.default.attributesOfItem(atPath: outputPath),
                  let fileSize = (attributes[.size] as? NSNumber)?.int64Value,
                  fileSize > 0 else {
                try? OutputPathUtilities.removeFileIfExists(at: outputURL)
                throw ImageConversionError.encodingFailed
            }

            return outputURL
        }
    }

    nonisolated private static func decodeSourceImage(
        from source: CGImageSource,
        metadata: [CFString: Any]?,
        orientation: UInt32,
        resolution: (width: Int, height: Int)?
    ) throws -> (image: CGImage, orientationAlreadyApplied: Bool, didPreDownsample: Bool) {
        // For standard photos (up to 8192 px / ~67 MP, including 48 MP ProRAW), decode full-fidelity pixels
        // directly so vImage performs a single-pass 8/16-bit Lanczos 5x5 resize without thumbnail blur.
        // Only pre-step gigapixel images (> 8192 px) to >= 2x target size to bound peak memory.
        if let resolution,
           let rawWidth = (metadata?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
           let rawHeight = (metadata?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
           rawWidth > 0, rawHeight > 0,
           max(rawWidth, rawHeight) > directFullDecodeMaxPixelDimension {
            let geometry = ImageConversionCoreSupport.resolveResizeGeometry(
                rawWidth: rawWidth,
                rawHeight: rawHeight,
                orientation: orientation,
                maxDimensions: resolution
            )
            let targetLongEdge = max(geometry.orientedTargetWidth, geometry.orientedTargetHeight)
            let sourceLongEdge = max(geometry.orientedSourceWidth, geometry.orientedSourceHeight)
            if geometry.needsResize && targetLongEdge * 2 < sourceLongEdge {
                let oversampledMaxPixelSize = max(targetLongEdge * 2, 4096)
                let thumbnailOptions: CFDictionary = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: oversampledMaxPixelSize,
                    kCGImageSourceShouldCacheImmediately: false,
                    kCGImageSourceShouldCache: false
                ] as CFDictionary
                if let preDownsampled = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions) {
                    return (preDownsampled, true, true)
                }
            }
        }

        let decodeOptions: CFDictionary = [
            kCGImageSourceShouldCache: false
        ] as CFDictionary
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, decodeOptions) else {
            throw ImageConversionError.unreadableImage
        }
        return (image, false, false)
    }

    nonisolated private static func imageHasAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .first, .last, .premultipliedFirst, .premultipliedLast, .alphaOnly:
            return true
        case .none, .noneSkipFirst, .noneSkipLast:
            return false
        @unknown default:
            return false
        }
    }

    nonisolated private static func extractEXIFOrientation(from metadata: [CFString: Any]?) -> UInt32 {
        if let raw = (metadata?[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value, (1...8).contains(raw) {
            return raw
        }
        if let tiff = metadata?[kCGImagePropertyTIFFDictionary] as? [CFString: Any],
           let raw = (tiff[kCGImagePropertyTIFFOrientation] as? NSNumber)?.uint32Value,
           (1...8).contains(raw) {
            return raw
        }
        return 1
    }

    nonisolated private static func orientedSize(
        width: Int,
        height: Int,
        orientation: UInt32
    ) -> (width: Int, height: Int) {
        ImageConversionCoreSupport.orientedSize(
            width: width,
            height: height,
            orientation: orientation
        )
    }

    nonisolated private static func transformImageIfNeeded(
        _ image: CGImage,
        orientation: UInt32,
        resolution: (width: Int, height: Int)?,
        flattenAlphaToWhite: Bool,
        forceBakeOrientation: Bool,
        capToEightBit: Bool,
        forceRGBColorSpace: Bool = false
    ) throws -> (image: CGImage, didNormalizeOrientation: Bool, didRender: Bool) {
        let rawWidth = image.width
        let rawHeight = image.height
        guard rawWidth > 0, rawHeight > 0 else {
            throw ImageConversionError.invalidSourceDimensions
        }

        let geometry = ImageConversionCoreSupport.resolveResizeGeometry(
            rawWidth: rawWidth,
            rawHeight: rawHeight,
            orientation: orientation,
            maxDimensions: resolution
        )
        #if os(iOS)
        // Guard against Jetsam OOM on iOS when rendering 50MP+ / 10K+ images in 16-bit RGBA64.
        let exceedsIOS16BitMemoryBudget = (Int64(rawWidth) * Int64(rawHeight) > 50_000_000)
            || max(rawWidth, rawHeight) > 10_000
        let effectiveCapToEightBit = capToEightBit || exceedsIOS16BitMemoryBudget
        let allowSixteenBitLinearIntermediate = !exceedsIOS16BitMemoryBudget
        #else
        let effectiveCapToEightBit = capToEightBit
        let allowSixteenBitLinearIntermediate = true
        #endif
        let needsBitDepthCap = effectiveCapToEightBit && image.bitsPerComponent > 8
        let shouldRender = geometry.needsResize || flattenAlphaToWhite || forceBakeOrientation || needsBitDepthCap || forceRGBColorSpace
        guard shouldRender else {
            return (image, false, false)
        }

        let keepAlpha = imageHasAlpha(image) && !flattenAlphaToWhite

        // When the destination format supports EXIF orientation natively and we don't need to composite over white,
        // scale directly in raw sensor orientation with vImage Lanczos 5x5 so EXIF orientation and HDR Gain Maps stay aligned.
        if !forceBakeOrientation && !flattenAlphaToWhite,
           let scaledRaw = ImageConversionCoreSupport.scaleCGImageWithLanczos(
               image,
               width: geometry.rawTargetWidth,
               height: geometry.rawTargetHeight,
               keepAlpha: keepAlpha,
               capToEightBit: effectiveCapToEightBit,
               allowSixteenBitLinearIntermediate: allowSixteenBitLinearIntermediate
           ) {
            return (scaledRaw, false, true)
        }

        // When resizing and baking EXIF orientation without alpha flattening (e.g. portrait iPhone photo -> PNG),
        // run multithreaded 16-bit linear-light vImage Lanczos 5x5 in raw sensor orientation first, then apply
        // a 1:1 pixel orientation bake on the smaller target image for higher sharpness, lower RAM, and faster CPU execution.
        if forceBakeOrientation && !flattenAlphaToWhite && geometry.needsResize,
           let scaledRaw = ImageConversionCoreSupport.scaleCGImageWithLanczos(
               image,
               width: geometry.rawTargetWidth,
               height: geometry.rawTargetHeight,
               keepAlpha: keepAlpha,
               capToEightBit: effectiveCapToEightBit,
               allowSixteenBitLinearIntermediate: allowSixteenBitLinearIntermediate
           ) {
            let baked = try renderOrientedImage(
                scaledRaw,
                orientation: orientation,
                outputWidth: geometry.orientedTargetWidth,
                outputHeight: geometry.orientedTargetHeight,
                keepAlpha: keepAlpha,
                fillWhiteBackground: false,
                capToEightBit: effectiveCapToEightBit
            )
            return (baked, true, true)
        }

        // When resizing alongside orientation baking or white-matte flattening, cap the intermediate
        // render to 2x target dimensions so large images avoid allocating a full-resolution bitmap
        // while still preserving Lanczos 5x5 downscaling sharpness.
        let intermediateWidth: Int
        let intermediateHeight: Int
        if geometry.needsResize {
            let maxIntermediateW = min(geometry.orientedTargetWidth, 32_768) * 2
            let maxIntermediateH = min(geometry.orientedTargetHeight, 32_768) * 2
            if geometry.orientedSourceWidth > maxIntermediateW || geometry.orientedSourceHeight > maxIntermediateH {
                let scale = min(
                    Double(maxIntermediateW) / Double(geometry.orientedSourceWidth),
                    Double(maxIntermediateH) / Double(geometry.orientedSourceHeight)
                )
                intermediateWidth = max(geometry.orientedTargetWidth, Int((Double(geometry.orientedSourceWidth) * scale).rounded()))
                intermediateHeight = max(geometry.orientedTargetHeight, Int((Double(geometry.orientedSourceHeight) * scale).rounded()))
            } else {
                intermediateWidth = geometry.orientedSourceWidth
                intermediateHeight = geometry.orientedSourceHeight
            }
        } else {
            intermediateWidth = geometry.orientedSourceWidth
            intermediateHeight = geometry.orientedSourceHeight
        }

        let orientedIntermediate = try renderOrientedImage(
            image,
            orientation: orientation,
            outputWidth: intermediateWidth,
            outputHeight: intermediateHeight,
            keepAlpha: keepAlpha,
            fillWhiteBackground: flattenAlphaToWhite,
            capToEightBit: effectiveCapToEightBit
        )

        if geometry.needsResize {
            if intermediateWidth == geometry.orientedTargetWidth && intermediateHeight == geometry.orientedTargetHeight {
                return (orientedIntermediate, true, true)
            }
            if let lanczosScaled = ImageConversionCoreSupport.scaleCGImageWithLanczos(
                orientedIntermediate,
                width: geometry.orientedTargetWidth,
                height: geometry.orientedTargetHeight,
                keepAlpha: keepAlpha,
                capToEightBit: effectiveCapToEightBit,
                allowSixteenBitLinearIntermediate: allowSixteenBitLinearIntermediate
            ) {
                return (lanczosScaled, true, true)
            }

            let fallbackRendered = try renderOrientedImage(
                orientedIntermediate,
                orientation: 1,
                outputWidth: geometry.orientedTargetWidth,
                outputHeight: geometry.orientedTargetHeight,
                keepAlpha: keepAlpha,
                fillWhiteBackground: false,
                capToEightBit: effectiveCapToEightBit
            )
            return (fallbackRendered, true, true)
        }

        return (orientedIntermediate, true, true)
    }

    nonisolated private static func renderOrientedImage(
        _ image: CGImage,
        orientation: UInt32,
        outputWidth: Int,
        outputHeight: Int,
        keepAlpha: Bool,
        fillWhiteBackground: Bool,
        capToEightBit: Bool
    ) throws -> CGImage {
        let preferredColorSpace: CGColorSpace
        if let sourceSpace = image.colorSpace,
           sourceSpace.model == .rgb,
           sourceSpace.supportsOutput {
            preferredColorSpace = sourceSpace
        } else if let sRGB = CGColorSpace(name: CGColorSpace.sRGB) {
            preferredColorSpace = sRGB
        } else {
            throw ImageConversionError.encodingFailed
        }

        let alphaInfo: CGImageAlphaInfo = keepAlpha ? .premultipliedLast : .noneSkipLast
        let preferredBitsPerComponent = (!capToEightBit && image.bitsPerComponent > 8) ? 16 : 8
        let prefersFloatComponents = !capToEightBit
            && image.bitmapInfo.contains(.floatComponents)
            && CGColorSpaceUsesExtendedRange(preferredColorSpace)
        let context = (prefersFloatComponents
            ? makeBitmapContext(
                width: outputWidth,
                height: outputHeight,
                bitsPerComponent: 16,
                colorSpace: preferredColorSpace,
                alphaInfo: alphaInfo,
                useFloatComponents: true
            )
            : nil) ?? makeBitmapContext(
            width: outputWidth,
            height: outputHeight,
            bitsPerComponent: preferredBitsPerComponent,
            colorSpace: preferredColorSpace,
            alphaInfo: alphaInfo
        ) ?? makeBitmapContext(
            width: outputWidth,
            height: outputHeight,
            bitsPerComponent: 8,
            colorSpace: preferredColorSpace,
            alphaInfo: alphaInfo
        ) ?? CGColorSpace(name: CGColorSpace.sRGB).flatMap { sRGB in
            makeBitmapContext(
                width: outputWidth,
                height: outputHeight,
                bitsPerComponent: 8,
                colorSpace: sRGB,
                alphaInfo: alphaInfo
            )
        }

        guard let context else {
            throw ImageConversionError.encodingFailed
        }

        let outputRect = CGRect(x: 0, y: 0, width: CGFloat(outputWidth), height: CGFloat(outputHeight))
        if fillWhiteBackground {
            context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            context.fill(outputRect)
        }

        context.interpolationQuality = .high
        let drawSize = applyEXIFOrientationTransform(
            orientation,
            to: context,
            outputWidth: CGFloat(outputWidth),
            outputHeight: CGFloat(outputHeight)
        )
        context.draw(image, in: CGRect(origin: .zero, size: drawSize))

        guard let result = context.makeImage() else {
            throw ImageConversionError.encodingFailed
        }

        return result
    }

    nonisolated private static func makeBitmapContext(
        width: Int,
        height: Int,
        bitsPerComponent: Int,
        colorSpace: CGColorSpace,
        alphaInfo: CGImageAlphaInfo,
        useFloatComponents: Bool = false
    ) -> CGContext? {
        var bitmapInfo = alphaInfo.rawValue
        if bitsPerComponent == 16 {
            bitmapInfo |= CGImageByteOrderInfo.order16Host.rawValue
            if useFloatComponents {
                bitmapInfo |= CGBitmapInfo.floatComponents.rawValue
            }
        }
        return CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: bitsPerComponent,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        )
    }

    nonisolated private static func applyEXIFOrientationTransform(
        _ orientation: UInt32,
        to context: CGContext,
        outputWidth: CGFloat,
        outputHeight: CGFloat
    ) -> CGSize {
        switch orientation {
        case 2: // Flip horizontal
            context.translateBy(x: outputWidth, y: 0)
            context.scaleBy(x: -1, y: 1)
            return CGSize(width: outputWidth, height: outputHeight)
        case 3: // Rotate 180
            context.translateBy(x: outputWidth, y: outputHeight)
            context.rotate(by: .pi)
            return CGSize(width: outputWidth, height: outputHeight)
        case 4: // Flip vertical
            context.translateBy(x: 0, y: outputHeight)
            context.scaleBy(x: 1, y: -1)
            return CGSize(width: outputWidth, height: outputHeight)
        case 5: // Transpose (mirror horizontal + rotate 90 CCW in CG coordinates)
            context.translateBy(x: outputWidth, y: outputHeight)
            context.scaleBy(x: -1, y: 1)
            context.rotate(by: -.pi / 2)
            return CGSize(width: outputHeight, height: outputWidth)
        case 6: // Rotate 90 CW (in CG y-up coordinates: -90 deg around origin, shifted up by outputHeight)
            context.translateBy(x: 0, y: outputHeight)
            context.rotate(by: -.pi / 2)
            return CGSize(width: outputHeight, height: outputWidth)
        case 7: // Transverse: reflect across anti-diagonal ((x, y) -> (y, x))
            context.scaleBy(x: 1, y: -1)
            context.rotate(by: -.pi / 2)
            return CGSize(width: outputHeight, height: outputWidth)
        case 8: // Rotate 90 CCW
            context.translateBy(x: outputWidth, y: 0)
            context.rotate(by: .pi / 2)
            return CGSize(width: outputHeight, height: outputWidth)
        default:
            return CGSize(width: outputWidth, height: outputHeight)
        }
    }

    nonisolated private static func sanitizedDestinationProperties(
        from sourceMetadata: [CFString: Any]?,
        targetFormatID: String,
        outputWidth: Int,
        outputHeight: Int,
        didNormalizeOrientation: Bool,
        didReRender: Bool
    ) -> [CFString: Any] {
        var properties = sourceMetadata ?? [:]

        // Strip format-specific dictionaries that do not apply to the destination container.
        if targetFormatID != "public.png" {
            properties.removeValue(forKey: kCGImagePropertyPNGDictionary)
        }
        if targetFormatID != "com.compuserve.gif" {
            properties.removeValue(forKey: kCGImagePropertyGIFDictionary)
        }
        if targetFormatID != "public.jpeg" {
            properties.removeValue(forKey: kCGImagePropertyJFIFDictionary)
        }
        if targetFormatID != "org.webmproject.webp" {
            properties.removeValue(forKey: kCGImagePropertyWebPDictionary)
        }

        if didReRender {
            properties.removeValue(forKey: kCGImagePropertyHasAlpha)
            properties.removeValue(forKey: kCGImagePropertyColorModel)
            properties.removeValue(forKey: kCGImagePropertyDepth)
            properties.removeValue(forKey: kCGImagePropertyProfileName)
        }

        properties[kCGImagePropertyPixelWidth] = outputWidth
        properties[kCGImagePropertyPixelHeight] = outputHeight

        if var exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            exif[kCGImagePropertyExifPixelXDimension] = outputWidth
            exif[kCGImagePropertyExifPixelYDimension] = outputHeight
            properties[kCGImagePropertyExifDictionary] = exif
        }

        if didNormalizeOrientation {
            properties[kCGImagePropertyOrientation] = 1
            if var tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
                tiff[kCGImagePropertyTIFFOrientation] = 1
                properties[kCGImagePropertyTIFFDictionary] = tiff
            }
        }

        return properties
    }
}
