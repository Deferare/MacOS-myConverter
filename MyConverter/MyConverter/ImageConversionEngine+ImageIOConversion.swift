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

    nonisolated private static let exifOrientationAwareImageFormatIDs: Set<String> = [
        "public.jpeg",
        "public.heic",
        "public.heif",
        "public.tiff",
        "org.webmproject.webp",
        "public.avif",
        "public.jpeg-xl"
    ]

    nonisolated static func convertSyncUsingImageIO(
        inputURL: URL,
        outputURL: URL,
        outputSettings: ImageOutputSettings
    ) throws -> URL {
        try autoreleasepool {
            let token = PerformanceSignpost.begin("ImageEncode", message: inputURL.lastPathComponent)
            defer {
                PerformanceSignpost.end("ImageEncode", token: token, message: inputURL.lastPathComponent)
            }

            guard let outputUTTypeIdentifier = outputSettings.containerFormat.imageIOUTTypeIdentifier,
                  imageIODestinationTypeIdentifiers().contains(outputUTTypeIdentifier.lowercased()) else {
                throw ImageConversionError.unsupportedOutputFormat(outputSettings.containerFormat)
            }

            try OutputPathUtilities.removeFileIfExists(at: outputURL)
            try Task.checkCancellation()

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

            try Task.checkCancellation()

            let effectiveOrientation: UInt32 = decoded.orientationAlreadyApplied ? 1 : orientation
            let (outputImage, didTransform) = try transformImageIfNeeded(
                decoded.image,
                orientation: effectiveOrientation,
                resolution: decoded.alreadyDownscaled ? nil : outputSettings.resolution,
                flattenAlphaToWhite: destinationIsOpaque && sourceHasAlpha,
                forceBakeOrientation: !decoded.orientationAlreadyApplied && forceBakeOrientation,
                capToEightBit: destinationIsEightBitOnly
            )
            let normalizedOrientation = decoded.orientationAlreadyApplied || didTransform
            let didReRender = decoded.alreadyDownscaled || didTransform

            try Task.checkCancellation()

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
               outputSettings.containerFormat.supportsCompressionQuality {
                destinationProperties[kCGImageDestinationLossyCompressionQuality] = max(0, min(quality, 1))
            }

            CGImageDestinationAddImage(destination, outputImage, destinationProperties as CFDictionary)
            guard CGImageDestinationFinalize(destination) else {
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
    ) throws -> (image: CGImage, orientationAlreadyApplied: Bool, alreadyDownscaled: Bool) {
        if let resolution,
           let rawWidth = (metadata?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
           let rawHeight = (metadata?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
           rawWidth > 0,
           rawHeight > 0 {
            let oriented = orientedSize(width: rawWidth, height: rawHeight, orientation: orientation)
            let maxW = CGFloat(max(1, resolution.width))
            let maxH = CGFloat(max(1, resolution.height))
            let scale = min(1.0, min(maxW / CGFloat(oriented.width), maxH / CGFloat(oriented.height)))
            let targetWidth = max(Int((CGFloat(oriented.width) * scale).rounded()), 1)
            let targetHeight = max(Int((CGFloat(oriented.height) * scale).rounded()), 1)
            if targetWidth < oriented.width || targetHeight < oriented.height {
                let maxPixelSize = max(targetWidth, targetHeight)
                let thumbnailOptions: CFDictionary = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                    kCGImageSourceShouldCacheImmediately: false,
                    kCGImageSourceShouldCache: false
                ] as CFDictionary
                if let downsampled = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions) {
                    let fitsBounds = downsampled.width <= resolution.width && downsampled.height <= resolution.height
                    return (downsampled, true, fitsBounds)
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
        if let raw = metadata?[kCGImagePropertyOrientation] as? UInt32, (1...8).contains(raw) {
            return raw
        }
        if let raw = metadata?[kCGImagePropertyOrientation] as? Int, (1...8).contains(raw) {
            return UInt32(raw)
        }
        if let tiff = metadata?[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            if let raw = tiff[kCGImagePropertyTIFFOrientation] as? UInt32, (1...8).contains(raw) {
                return raw
            }
            if let raw = tiff[kCGImagePropertyTIFFOrientation] as? Int, (1...8).contains(raw) {
                return UInt32(raw)
            }
        }
        return 1
    }

    nonisolated private static func orientedSize(
        width: Int,
        height: Int,
        orientation: UInt32
    ) -> (width: Int, height: Int) {
        switch orientation {
        case 5, 6, 7, 8:
            return (height, width)
        default:
            return (width, height)
        }
    }

    nonisolated private static func transformImageIfNeeded(
        _ image: CGImage,
        orientation: UInt32,
        resolution: (width: Int, height: Int)?,
        flattenAlphaToWhite: Bool,
        forceBakeOrientation: Bool,
        capToEightBit: Bool
    ) throws -> (image: CGImage, didNormalizeOrientation: Bool) {
        let rawWidth = image.width
        let rawHeight = image.height
        guard rawWidth > 0, rawHeight > 0 else {
            throw ImageConversionError.invalidSourceDimensions
        }

        let oriented = orientedSize(width: rawWidth, height: rawHeight, orientation: orientation)
        let targetWidth: Int
        let targetHeight: Int
        let needsResize: Bool

        if let resolution {
            let maxW = CGFloat(max(1, resolution.width))
            let maxH = CGFloat(max(1, resolution.height))
            let scale = min(1.0, min(maxW / CGFloat(oriented.width), maxH / CGFloat(oriented.height)))
            targetWidth = max(Int((CGFloat(oriented.width) * scale).rounded()), 1)
            targetHeight = max(Int((CGFloat(oriented.height) * scale).rounded()), 1)
            needsResize = targetWidth != oriented.width || targetHeight != oriented.height
        } else {
            targetWidth = oriented.width
            targetHeight = oriented.height
            needsResize = false
        }

        let shouldRender = needsResize || flattenAlphaToWhite || forceBakeOrientation
        guard shouldRender else {
            return (image, false)
        }

        let keepAlpha = imageHasAlpha(image) && !flattenAlphaToWhite
        let rendered = try renderOrientedImage(
            image,
            orientation: orientation,
            outputWidth: targetWidth,
            outputHeight: targetHeight,
            keepAlpha: keepAlpha,
            fillWhiteBackground: flattenAlphaToWhite,
            capToEightBit: capToEightBit
        )
        return (rendered, true)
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
        let context = makeBitmapContext(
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
        alphaInfo: CGImageAlphaInfo
    ) -> CGContext? {
        var bitmapInfo = alphaInfo.rawValue
        if bitsPerComponent == 16 {
            bitmapInfo |= CGImageByteOrderInfo.order16Host.rawValue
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
