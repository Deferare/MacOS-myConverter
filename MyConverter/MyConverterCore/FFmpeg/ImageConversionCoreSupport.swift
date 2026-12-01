import Accelerate
import CoreGraphics
import Foundation
import ImageIO

enum ImageConversionCoreSupport {
    nonisolated static let gainMapCapableFormatIDs: Set<String> = [
        "public.heic",
        "public.heif",
        "public.jpeg",
        "public.avif",
        "public.tiff",
        "public.jpeg-xl"
    ]

    nonisolated static let pngFilterNone = Int(IMAGEIO_PNG_FILTER_NONE)
    nonisolated static let pngFilterSubAndUp = Int(IMAGEIO_PNG_FILTER_SUB | IMAGEIO_PNG_FILTER_UP)
    nonisolated static let pngFilterAll = Int(
        IMAGEIO_PNG_FILTER_NONE |
        IMAGEIO_PNG_FILTER_SUB |
        IMAGEIO_PNG_FILTER_UP |
        IMAGEIO_PNG_FILTER_AVG |
        IMAGEIO_PNG_FILTER_PAETH
    )

    nonisolated static func pngCompressionFilterMask(forLevel level: Int) -> Int {
        let clamped = max(0, min(level, 9))
        if clamped <= 2 {
            return pngFilterNone
        }
        if clamped <= 7 {
            return pngFilterSubAndUp
        }
        return pngFilterAll
    }

    nonisolated static func ffmpegPNGPredictor(forLevel level: Int) -> String {
        let clamped = max(0, min(level, 9))
        if clamped <= 2 {
            return "none"
        }
        if clamped <= 7 {
            return "sub"
        }
        return "mixed"
    }

    nonisolated static func applyPNGCompressionLevel(
        _ level: Int?,
        to destinationProperties: inout [CFString: Any]
    ) {
        guard let level else { return }
        var pngDictionary = (destinationProperties[kCGImagePropertyPNGDictionary] as? [CFString: Any]) ?? [:]
        pngDictionary[kCGImagePropertyPNGCompressionFilter] = pngCompressionFilterMask(forLevel: level)
        destinationProperties[kCGImagePropertyPNGDictionary] = pngDictionary
    }

    nonisolated static func orientedSize(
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

    struct ResolvedImageResizeGeometry: Equatable, Sendable {
        let orientedSourceWidth: Int
        let orientedSourceHeight: Int
        let orientedTargetWidth: Int
        let orientedTargetHeight: Int
        let rawTargetWidth: Int
        let rawTargetHeight: Int
        let needsResize: Bool
    }

    nonisolated static func resolveResizeGeometry(
        rawWidth: Int,
        rawHeight: Int,
        orientation: UInt32,
        maxDimensions: (width: Int, height: Int)?
    ) -> ResolvedImageResizeGeometry {
        let oriented = orientedSize(width: rawWidth, height: rawHeight, orientation: orientation)
        guard let maxDimensions, maxDimensions.width > 0, maxDimensions.height > 0 else {
            return ResolvedImageResizeGeometry(
                orientedSourceWidth: oriented.width,
                orientedSourceHeight: oriented.height,
                orientedTargetWidth: oriented.width,
                orientedTargetHeight: oriented.height,
                rawTargetWidth: rawWidth,
                rawTargetHeight: rawHeight,
                needsResize: false
            )
        }

        let longEdge = CGFloat(max(maxDimensions.width, maxDimensions.height))
        let shortEdge = CGFloat(min(maxDimensions.width, maxDimensions.height))
        let isLandscapeOrSquare = oriented.width >= oriented.height
        let boundWidth = isLandscapeOrSquare ? longEdge : shortEdge
        let boundHeight = isLandscapeOrSquare ? shortEdge : longEdge

        let scale = min(
            1.0,
            min(boundWidth / CGFloat(max(1, oriented.width)), boundHeight / CGFloat(max(1, oriented.height)))
        )
        let targetOrientedWidth = max(Int((CGFloat(oriented.width) * scale).rounded()), 1)
        let targetOrientedHeight = max(Int((CGFloat(oriented.height) * scale).rounded()), 1)
        let swapsAxes = (5...8).contains(orientation)
        let rawTargetWidth = swapsAxes ? targetOrientedHeight : targetOrientedWidth
        let rawTargetHeight = swapsAxes ? targetOrientedWidth : targetOrientedHeight
        let needsResize = targetOrientedWidth != oriented.width || targetOrientedHeight != oriented.height

        return ResolvedImageResizeGeometry(
            orientedSourceWidth: oriented.width,
            orientedSourceHeight: oriented.height,
            orientedTargetWidth: targetOrientedWidth,
            orientedTargetHeight: targetOrientedHeight,
            rawTargetWidth: rawTargetWidth,
            rawTargetHeight: rawTargetHeight,
            needsResize: needsResize
        )
    }

    nonisolated static func ffmpegPortraitAwareScaleFilter(
        resolution: (width: Int, height: Int),
        needsEvenDimensions: Bool
    ) -> String {
        let longEdge = max(resolution.width, resolution.height)
        let shortEdge = min(resolution.width, resolution.height)
        let maxW = "if(gte(iw,ih),\(longEdge),\(shortEdge))"
        let maxH = "if(gte(iw,ih),\(shortEdge),\(longEdge))"
        let scaleFactor = "min(1,min(\(maxW)/iw,\(maxH)/ih))"
        if needsEvenDimensions {
            let widthExpr = "max(2,trunc(iw*\(scaleFactor)/2)*2)"
            let heightExpr = "max(2,trunc(ih*\(scaleFactor)/2)*2)"
            return "scale=w='\(widthExpr)':h='\(heightExpr)':flags=lanczos"
        }
        let widthExpr = "max(1,floor(iw*\(scaleFactor)))"
        let heightExpr = "max(1,floor(ih*\(scaleFactor)))"
        return "scale=w='\(widthExpr)':h='\(heightExpr)':flags=lanczos"
    }

    nonisolated static func preferredWorkingColorSpace(for image: CGImage) -> CGColorSpace? {
        if let sourceSpace = image.colorSpace,
           sourceSpace.model == .rgb,
           sourceSpace.supportsOutput {
            return sourceSpace
        }
        return CGColorSpace(name: CGColorSpace.sRGB)
    }

    nonisolated private static func linearWorkingColorSpace(for colorSpace: CGColorSpace) -> CGColorSpace? {
        guard let name = colorSpace.name else { return nil }
        switch name {
        case CGColorSpace.displayP3:
            return CGColorSpace(name: CGColorSpace.linearDisplayP3)
        case CGColorSpace.sRGB:
            return CGColorSpace(name: CGColorSpace.linearSRGB)
        case CGColorSpace.itur_2020:
            return CGColorSpace(name: CGColorSpace.linearITUR_2020)
        default:
            return nil
        }
    }

    nonisolated static func scaleCGImageWithLanczos(
        _ image: CGImage,
        width: Int,
        height: Int,
        keepAlpha: Bool,
        capToEightBit: Bool,
        allowSixteenBitLinearIntermediate: Bool = true
    ) -> CGImage? {
        guard width > 0, height > 0 else { return nil }
        guard let colorSpace = preferredWorkingColorSpace(for: image) else { return nil }

        let useSixteenBit = !capToEightBit && image.bitsPerComponent > 8
        let outputBitsPerComponent = useSixteenBit ? 16 : 8

        // Preserve extended-range floating-point HDR values (> 1.0 / < 0.0) without clipping to ARGB16U.
        if !capToEightBit,
           image.bitmapInfo.contains(.floatComponents),
           CGColorSpaceUsesExtendedRange(colorSpace),
           let floatScaled = performVImageLanczosFloatScale(
               image,
               width: width,
               height: height,
               colorSpace: colorSpace,
               keepAlpha: keepAlpha
           ) {
            return floatScaled
        }

        // Perform Lanczos 5x5 resampling in 16-bit linear light when resizing to avoid gamma darkening
        // and chroma shift along high-contrast edges, then convert back to the working color space
        // (and output bit depth). Skip the 16-bit linear intermediate only when memory-budget guards
        // (e.g. iOS 50MP+ OOM guard) disallow 16-bit intermediate buffers.
        if allowSixteenBitLinearIntermediate,
           (image.width != width || image.height != height),
           let linearSpace = linearWorkingColorSpace(for: colorSpace),
           let linearScaled = performVImageLanczosScale(
               image,
               width: width,
               height: height,
               bitsPerComponent: 16,
               colorSpace: linearSpace,
               keepAlpha: keepAlpha
           ),
           let outputImage = convertCGImageColorSpace(
               linearScaled,
               bitsPerComponent: outputBitsPerComponent,
               colorSpace: colorSpace,
               keepAlpha: keepAlpha
           ) {
            return outputImage
        }

        if useSixteenBit,
           let scaled16 = performVImageLanczosScale(
               image,
               width: width,
               height: height,
               bitsPerComponent: 16,
               colorSpace: colorSpace,
               keepAlpha: keepAlpha
           ) {
            return scaled16
        }

        return performVImageLanczosScale(
            image,
            width: width,
            height: height,
            bitsPerComponent: 8,
            colorSpace: colorSpace,
            keepAlpha: keepAlpha
        )
    }

    nonisolated private static func convertCGImageColorSpace(
        _ image: CGImage,
        bitsPerComponent: Int,
        colorSpace: CGColorSpace,
        keepAlpha: Bool
    ) -> CGImage? {
        let alphaInfo: CGImageAlphaInfo = keepAlpha ? .premultipliedLast : .noneSkipLast
        let byteOrder: UInt32 = bitsPerComponent == 16
            ? CGImageByteOrderInfo.order16Host.rawValue
            : CGImageByteOrderInfo.order32Big.rawValue
        let bitmapInfo = CGBitmapInfo(rawValue: alphaInfo.rawValue | byteOrder)
        let bitsPerPixel = bitsPerComponent * 4

        var format = vImage_CGImageFormat(
            bitsPerComponent: UInt32(bitsPerComponent),
            bitsPerPixel: UInt32(bitsPerPixel),
            colorSpace: Unmanaged.passUnretained(colorSpace),
            bitmapInfo: bitmapInfo,
            version: 0,
            decode: nil,
            renderingIntent: .defaultIntent
        )

        var buffer = vImage_Buffer()
        let initError = vImageBuffer_InitWithCGImage(
            &buffer,
            &format,
            nil,
            image,
            vImage_Flags(kvImageNoFlags)
        )
        guard initError == kvImageNoError else {
            return nil
        }
        defer {
            free(buffer.data)
        }

        var createError = kvImageNoError
        let converted = vImageCreateCGImageFromBuffer(
            &buffer,
            &format,
            nil,
            nil,
            vImage_Flags(kvImageNoFlags),
            &createError
        )
        guard createError == kvImageNoError else { return nil }
        return converted?.takeRetainedValue()
    }

    nonisolated private static func performVImageLanczosScale(
        _ image: CGImage,
        width: Int,
        height: Int,
        bitsPerComponent: Int,
        colorSpace: CGColorSpace,
        keepAlpha: Bool
    ) -> CGImage? {
        let alphaInfo: CGImageAlphaInfo = keepAlpha ? .premultipliedLast : .noneSkipLast
        let byteOrder: UInt32 = bitsPerComponent == 16
            ? CGImageByteOrderInfo.order16Host.rawValue
            : CGImageByteOrderInfo.order32Big.rawValue
        let bitmapInfo = CGBitmapInfo(rawValue: alphaInfo.rawValue | byteOrder)
        let bitsPerPixel = bitsPerComponent * 4

        var format = vImage_CGImageFormat(
            bitsPerComponent: UInt32(bitsPerComponent),
            bitsPerPixel: UInt32(bitsPerPixel),
            colorSpace: Unmanaged.passUnretained(colorSpace),
            bitmapInfo: bitmapInfo,
            version: 0,
            decode: nil,
            renderingIntent: .defaultIntent
        )

        var sourceBuffer = vImage_Buffer()
        let initSourceError = vImageBuffer_InitWithCGImage(
            &sourceBuffer,
            &format,
            nil,
            image,
            vImage_Flags(kvImageNoFlags)
        )
        guard initSourceError == kvImageNoError else {
            return nil
        }
        defer {
            free(sourceBuffer.data)
        }

        if image.width == width && image.height == height {
            var createError = kvImageNoError
            let converted = vImageCreateCGImageFromBuffer(
                &sourceBuffer,
                &format,
                nil,
                nil,
                vImage_Flags(kvImageNoFlags),
                &createError
            )
            guard createError == kvImageNoError else { return nil }
            return converted?.takeRetainedValue()
        }

        var destinationBuffer = vImage_Buffer()
        let initDestError = vImageBuffer_Init(
            &destinationBuffer,
            vImagePixelCount(height),
            vImagePixelCount(width),
            UInt32(bitsPerPixel),
            vImage_Flags(kvImageNoFlags)
        )
        guard initDestError == kvImageNoError else {
            return nil
        }
        defer {
            free(destinationBuffer.data)
        }

        let scaleError: vImage_Error
        if bitsPerComponent == 16 {
            scaleError = vImageScale_ARGB16U(
                &sourceBuffer,
                &destinationBuffer,
                nil,
                vImage_Flags(kvImageHighQualityResampling)
            )
        } else {
            scaleError = vImageScale_ARGB8888(
                &sourceBuffer,
                &destinationBuffer,
                nil,
                vImage_Flags(kvImageHighQualityResampling)
            )
        }
        guard scaleError == kvImageNoError else {
            return nil
        }

        var createError = kvImageNoError
        let result = vImageCreateCGImageFromBuffer(
            &destinationBuffer,
            &format,
            nil,
            nil,
            vImage_Flags(kvImageNoFlags),
            &createError
        )
        guard createError == kvImageNoError else {
            return nil
        }
        return result?.takeRetainedValue()
    }

    nonisolated private static func performVImageLanczosFloatScale(
        _ image: CGImage,
        width: Int,
        height: Int,
        colorSpace: CGColorSpace,
        keepAlpha: Bool
    ) -> CGImage? {
        let alphaInfo: CGImageAlphaInfo = keepAlpha ? .premultipliedLast : .noneSkipLast
        let bitmapInfo = CGBitmapInfo(
            rawValue: alphaInfo.rawValue
                | CGBitmapInfo.floatComponents.rawValue
                | CGImageByteOrderInfo.order32Host.rawValue
        )
        var format = vImage_CGImageFormat(
            bitsPerComponent: 32,
            bitsPerPixel: 128,
            colorSpace: Unmanaged.passUnretained(colorSpace),
            bitmapInfo: bitmapInfo,
            version: 0,
            decode: nil,
            renderingIntent: .defaultIntent
        )

        var sourceBuffer = vImage_Buffer()
        guard vImageBuffer_InitWithCGImage(
            &sourceBuffer,
            &format,
            nil,
            image,
            vImage_Flags(kvImageNoFlags)
        ) == kvImageNoError else {
            return nil
        }
        defer {
            free(sourceBuffer.data)
        }

        if image.width == width && image.height == height {
            var createError = kvImageNoError
            let converted = vImageCreateCGImageFromBuffer(
                &sourceBuffer,
                &format,
                nil,
                nil,
                vImage_Flags(kvImageNoFlags),
                &createError
            )
            guard createError == kvImageNoError else { return nil }
            return converted?.takeRetainedValue()
        }

        var destinationBuffer = vImage_Buffer()
        guard vImageBuffer_Init(
            &destinationBuffer,
            vImagePixelCount(height),
            vImagePixelCount(width),
            128,
            vImage_Flags(kvImageNoFlags)
        ) == kvImageNoError else {
            return nil
        }
        defer {
            free(destinationBuffer.data)
        }

        guard vImageScale_ARGBFFFF(
            &sourceBuffer,
            &destinationBuffer,
            nil,
            vImage_Flags(kvImageHighQualityResampling)
        ) == kvImageNoError else {
            return nil
        }

        var createError = kvImageNoError
        let result = vImageCreateCGImageFromBuffer(
            &destinationBuffer,
            &format,
            nil,
            nil,
            vImage_Flags(kvImageNoFlags),
            &createError
        )
        guard createError == kvImageNoError else { return nil }
        return result?.takeRetainedValue()
    }

    nonisolated static func copySupportedGainMaps(
        from source: CGImageSource,
        index: Int = 0,
        to destination: CGImageDestination,
        targetFormatID: String,
        didChangeOrientation: Bool,
        didResize: Bool = false
    ) {
        guard !didChangeOrientation && !didResize else { return }
        guard gainMapCapableFormatIDs.contains(targetFormatID.lowercased()) else { return }

        let gainMapAuxiliaryTypes: [CFString] = [
            kCGImageAuxiliaryDataTypeHDRGainMap,
            kCGImageAuxiliaryDataTypeISOGainMap
        ]

        for auxType in gainMapAuxiliaryTypes {
            if let auxInfo = CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, index, auxType) {
                CGImageDestinationAddAuxiliaryDataInfo(destination, auxType, auxInfo)
            }
        }
    }

    nonisolated static func preferredFFmpegHEICOrAVIFPixelFormat(
        selectedCodec: String?,
        qualityPercent: Int,
        sourceHasAlpha: Bool
    ) -> String {
        let codec = selectedCodec?.lowercased() ?? ""
        let tenBitCapableCodecs: Set<String> = [
            "libaom-av1",
            "libsvtav1",
            "librav1e",
            "libx265"
        ]
        // Single-stream AV1/HEVC encoders (including libaom-av1) do not accept yuva420p directly.
        if !sourceHasAlpha && qualityPercent >= 90 && tenBitCapableCodecs.contains(codec) {
            return "yuv420p10le"
        }
        return "yuv420p"
    }
}
