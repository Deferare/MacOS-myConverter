import Accelerate
import CoreGraphics
import Foundation
import ImageIO
import Synchronization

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
        // and chroma shift along high-contrast edges, converting directly back to the working color
        // space in vImage without materializing an intermediate CGImage.
        if allowSixteenBitLinearIntermediate,
           (image.width != width || image.height != height),
           let linearSpace = linearWorkingColorSpace(for: colorSpace),
           let outputImage = performVImageLinearLanczosScale(
               image,
               width: width,
               height: height,
               linearSpace: linearSpace,
               outputColorSpace: colorSpace,
               outputBitsPerComponent: outputBitsPerComponent,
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

    nonisolated private static func performVImageLinearLanczosScale(
        _ image: CGImage,
        width: Int,
        height: Int,
        linearSpace: CGColorSpace,
        outputColorSpace: CGColorSpace,
        outputBitsPerComponent: Int,
        keepAlpha: Bool
    ) -> CGImage? {
        let alphaInfo: CGImageAlphaInfo = keepAlpha ? .premultipliedLast : .noneSkipLast
        let linearBitmapInfo = CGBitmapInfo(rawValue: alphaInfo.rawValue | CGImageByteOrderInfo.order16Host.rawValue)
        var linearFormat = vImage_CGImageFormat(
            bitsPerComponent: 16,
            bitsPerPixel: 64,
            colorSpace: Unmanaged.passUnretained(linearSpace),
            bitmapInfo: linearBitmapInfo,
            version: 0,
            decode: nil,
            renderingIntent: .defaultIntent
        )

        var sourceBuffer = vImage_Buffer()
        guard vImageBuffer_InitWithCGImage(
            &sourceBuffer,
            &linearFormat,
            nil,
            image,
            vImage_Flags(kvImageNoFlags)
        ) == kvImageNoError else {
            return nil
        }

        var scaledLinearBuffer = vImage_Buffer()
        let initScaledError = vImageBuffer_Init(
            &scaledLinearBuffer,
            vImagePixelCount(height),
            vImagePixelCount(width),
            64,
            vImage_Flags(kvImageNoFlags)
        )
        guard initScaledError == kvImageNoError else {
            free(sourceBuffer.data)
            return nil
        }

        let scaleError = vImageScale_ARGB16U(
            &sourceBuffer,
            &scaledLinearBuffer,
            nil,
            vImage_Flags(kvImageHighQualityResampling)
        )
        // Release the full-resolution source buffer before allocating the final output buffer.
        free(sourceBuffer.data)
        guard scaleError == kvImageNoError else {
            free(scaledLinearBuffer.data)
            return nil
        }

        let outputByteOrder: UInt32 = outputBitsPerComponent == 16
            ? CGImageByteOrderInfo.order16Host.rawValue
            : CGImageByteOrderInfo.order32Big.rawValue
        let outputBitmapInfo = CGBitmapInfo(rawValue: alphaInfo.rawValue | outputByteOrder)
        let outputBitsPerPixel = outputBitsPerComponent * 4
        var outputFormat = vImage_CGImageFormat(
            bitsPerComponent: UInt32(outputBitsPerComponent),
            bitsPerPixel: UInt32(outputBitsPerPixel),
            colorSpace: Unmanaged.passUnretained(outputColorSpace),
            bitmapInfo: outputBitmapInfo,
            version: 0,
            decode: nil,
            renderingIntent: .defaultIntent
        )

        guard let converter = cachedLinearToOutputVImageConverter(
            linearFormat: &linearFormat,
            outputFormat: &outputFormat,
            outputColorSpace: outputColorSpace,
            outputBitsPerComponent: outputBitsPerComponent,
            keepAlpha: keepAlpha
        ) else {
            free(scaledLinearBuffer.data)
            return nil
        }

        var outputBuffer = vImage_Buffer()
        let initOutputError = vImageBuffer_Init(
            &outputBuffer,
            vImagePixelCount(height),
            vImagePixelCount(width),
            UInt32(outputBitsPerPixel),
            vImage_Flags(kvImageNoFlags)
        )
        guard initOutputError == kvImageNoError else {
            free(scaledLinearBuffer.data)
            return nil
        }

        let convertError = vImageConvert_AnyToAny(
            converter,
            &scaledLinearBuffer,
            &outputBuffer,
            nil,
            vImage_Flags(kvImageNoFlags)
        )
        free(scaledLinearBuffer.data)
        guard convertError == kvImageNoError else {
            free(outputBuffer.data)
            return nil
        }

        return makeZeroCopyCGImage(from: &outputBuffer, format: &outputFormat)
    }

    nonisolated private struct CachedVImageConverter: @unchecked Sendable {
        let converter: vImageConverter
    }

    nonisolated private static let linearToOutputConverterCache = Mutex<[String: CachedVImageConverter]>([:])

    nonisolated private static func cachedLinearToOutputVImageConverter(
        linearFormat: inout vImage_CGImageFormat,
        outputFormat: inout vImage_CGImageFormat,
        outputColorSpace: CGColorSpace,
        outputBitsPerComponent: Int,
        keepAlpha: Bool
    ) -> vImageConverter? {
        guard let spaceName = outputColorSpace.name as String? else {
            var converterError = kvImageNoError
            guard let converter = vImageConverter_CreateWithCGImageFormat(
                &linearFormat,
                &outputFormat,
                nil,
                vImage_Flags(kvImageNoFlags),
                &converterError
            )?.takeRetainedValue(),
            converterError == kvImageNoError else {
                return nil
            }
            return converter
        }

        let cacheKey = "\(spaceName)|\(outputBitsPerComponent)|\(keepAlpha ? 1 : 0)"
        if let cached = linearToOutputConverterCache.withLock({ $0[cacheKey] }) {
            return cached.converter
        }

        var converterError = kvImageNoError
        guard let converter = vImageConverter_CreateWithCGImageFormat(
            &linearFormat,
            &outputFormat,
            nil,
            vImage_Flags(kvImageNoFlags),
            &converterError
        )?.takeRetainedValue(),
        converterError == kvImageNoError else {
            return nil
        }

        linearToOutputConverterCache.withLock { cache in
            if cache.count >= 32 {
                cache.removeAll(keepingCapacity: true)
            }
            cache[cacheKey] = CachedVImageConverter(converter: converter)
        }
        return converter
    }

    nonisolated private static func makeZeroCopyCGImage(
        from buffer: inout vImage_Buffer,
        format: inout vImage_CGImageFormat
    ) -> CGImage? {
        var createError = kvImageNoError
        let result = vImageCreateCGImageFromBuffer(
            &buffer,
            &format,
            nil,
            nil,
            vImage_Flags(kvImageNoAllocate),
            &createError
        )
        guard createError == kvImageNoError, let retained = result?.takeRetainedValue() else {
            free(buffer.data)
            return nil
        }
        return retained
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

        if image.width == width && image.height == height {
            return makeZeroCopyCGImage(from: &sourceBuffer, format: &format)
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
            free(sourceBuffer.data)
            return nil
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
        free(sourceBuffer.data)
        guard scaleError == kvImageNoError else {
            free(destinationBuffer.data)
            return nil
        }

        return makeZeroCopyCGImage(from: &destinationBuffer, format: &format)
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

        if image.width == width && image.height == height {
            return makeZeroCopyCGImage(from: &sourceBuffer, format: &format)
        }

        var destinationBuffer = vImage_Buffer()
        guard vImageBuffer_Init(
            &destinationBuffer,
            vImagePixelCount(height),
            vImagePixelCount(width),
            128,
            vImage_Flags(kvImageNoFlags)
        ) == kvImageNoError else {
            free(sourceBuffer.data)
            return nil
        }

        let scaleError = vImageScale_ARGBFFFF(
            &sourceBuffer,
            &destinationBuffer,
            nil,
            vImage_Flags(kvImageHighQualityResampling)
        )
        free(sourceBuffer.data)
        guard scaleError == kvImageNoError else {
            free(destinationBuffer.data)
            return nil
        }

        return makeZeroCopyCGImage(from: &destinationBuffer, format: &format)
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

    nonisolated static func canUseSinglePassAnimatedGIF(
        frameCount: Int,
        rawWidth: Int,
        rawHeight: Int,
        orientation: UInt32 = 1,
        targetResolution: (width: Int, height: Int)?,
        physicalMemoryBytes: UInt64 = ProcessInfo.processInfo.physicalMemory,
        activeWorkerCount: Int = FFmpegExecutionBudget.activeBatchWorkerCount,
        isMacOS: Bool = {
            #if os(macOS)
            true
            #else
            false
            #endif
        }()
    ) -> Bool {
        guard frameCount > 1, frameCount <= 600, rawWidth > 0, rawHeight > 0 else {
            return false
        }
        let geometry = resolveResizeGeometry(
            rawWidth: rawWidth,
            rawHeight: rawHeight,
            orientation: orientation,
            maxDimensions: targetResolution
        )
        let bytesPerFrame = Double(geometry.orientedTargetWidth) * Double(geometry.orientedTargetHeight) * 4.0
        let estimatedBufferBytes = Double(frameCount + 2) * bytesPerFrame
        let workerDivisor = UInt64(max(12, max(1, activeWorkerCount) * 6))
        let capBytes: UInt64 = isMacOS
            ? min(1024 * 1024 * 1024, physicalMemoryBytes / workerDivisor)
            : min(96 * 1024 * 1024, physicalMemoryBytes / 48)
        guard capBytes > 0 else { return false }
        return estimatedBufferBytes <= Double(capBytes)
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
