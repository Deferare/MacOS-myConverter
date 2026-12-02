import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import MyConverterCore

@Suite("ImageConversionCoreSupport")
struct ImageConversionCoreSupportTests {
    @Test
    func pngCompressionLevelProducesSmallerOutputAtSmallestSetting() throws {
        let colorSpace = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let context = try #require(
            CGContext(
                data: nil,
                width: 320,
                height: 320,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        for row in 0..<320 {
            context.setFillColor(
                red: CGFloat(row) / 320.0,
                green: CGFloat((row * 5) % 320) / 320.0,
                blue: 0.45,
                alpha: 1.0
            )
            context.fill(CGRect(x: 0, y: row, width: 320, height: 1))
        }
        let image = try #require(context.makeImage())

        let fastestData = try encodePNG(image: image, level: 1)
        let smallestData = try encodePNG(image: image, level: 9)

        #expect(smallestData.count < fastestData.count)
        #expect(ImageConversionCoreSupport.ffmpegPNGPredictor(forLevel: 1) == "none")
        #expect(ImageConversionCoreSupport.ffmpegPNGPredictor(forLevel: 6) == "sub")
        #expect(ImageConversionCoreSupport.ffmpegPNGPredictor(forLevel: 9) == "mixed")
    }

    @Test
    func portraitResizeGeometryRespectsOrientationAndNeverUpscales() {
        // Vertical iPhone photo: raw 4032x3024 with EXIF Orientation 6 -> displayed 3024x4032.
        let portrait = ImageConversionCoreSupport.resolveResizeGeometry(
            rawWidth: 4032,
            rawHeight: 3024,
            orientation: 6,
            maxDimensions: (width: 1920, height: 1080)
        )
        #expect(portrait.needsResize)
        #expect(portrait.orientedSourceWidth == 3024)
        #expect(portrait.orientedSourceHeight == 4032)
        #expect(portrait.orientedTargetWidth == 1080)
        #expect(portrait.orientedTargetHeight == 1440)
        #expect(portrait.rawTargetWidth == 1440)
        #expect(portrait.rawTargetHeight == 1080)

        let smallSource = ImageConversionCoreSupport.resolveResizeGeometry(
            rawWidth: 640,
            rawHeight: 480,
            orientation: 1,
            maxDimensions: (width: 1920, height: 1080)
        )
        #expect(!smallSource.needsResize)
        #expect(smallSource.orientedTargetWidth == 640)
        #expect(smallSource.orientedTargetHeight == 480)
    }

    @Test
    func vImageLanczosPreservesSixteenBitDepthAndDisplayP3ColorSpace() throws {
        let displayP3 = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let context = try #require(
            CGContext(
                data: nil,
                width: 400,
                height: 300,
                bitsPerComponent: 16,
                bytesPerRow: 0,
                space: displayP3,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGImageByteOrderInfo.order16Host.rawValue
            )
        )
        context.setFillColor(red: 0.9, green: 0.25, blue: 0.15, alpha: 0.8)
        context.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
        let sourceImage = try #require(context.makeImage())

        let scaledSixteenBit = try #require(
            ImageConversionCoreSupport.scaleCGImageWithLanczos(
                sourceImage,
                width: 200,
                height: 150,
                keepAlpha: true,
                capToEightBit: false
            )
        )
        #expect(scaledSixteenBit.width == 200)
        #expect(scaledSixteenBit.height == 150)
        #expect(scaledSixteenBit.bitsPerComponent == 16)
        #expect(scaledSixteenBit.colorSpace?.name == CGColorSpace.displayP3)

        let cappedEightBit = try #require(
            ImageConversionCoreSupport.scaleCGImageWithLanczos(
                sourceImage,
                width: 200,
                height: 150,
                keepAlpha: false,
                capToEightBit: true
            )
        )
        #expect(cappedEightBit.bitsPerComponent == 8)
    }

    @Test
    func linearLightResizingAvoidsGammaDarkeningOnHighContrastCheckerboard() throws {
        let srgb = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let size = 64
        var pixels = [UInt8](repeating: 255, count: size * size * 4)
        for y in 0..<size {
            for x in 0..<size {
                let isWhite = ((x + y) % 2) == 0
                let v: UInt8 = isWhite ? 255 : 0
                let idx = (y * size + x) * 4
                pixels[idx] = v
                pixels[idx + 1] = v
                pixels[idx + 2] = v
                pixels[idx + 3] = 255
            }
        }
        let provider = try #require(CGDataProvider(data: Data(pixels) as CFData))
        let checkerboard = try #require(
            CGImage(
                width: size,
                height: size,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: size * 4,
                space: srgb,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
            )
        )

        let downscaled = try #require(
            ImageConversionCoreSupport.scaleCGImageWithLanczos(
                checkerboard,
                width: 16,
                height: 16,
                keepAlpha: false,
                capToEightBit: true
            )
        )
        let data = try #require(downscaled.dataProvider?.data) as Data
        // Center pixel of 50% white / 50% black checkerboard in linear light is ~0.5 linear -> ~188 sRGB (vs ~128 gamma-darkened).
        let centerIdx = (8 * downscaled.bytesPerRow) + (8 * 4)
        let r = data[centerIdx]
        #expect(r > 170, "Expected linear-light midpoint (~188) without gamma darkening, got \(r)")

        // When memory guards explicitly disable 16-bit linear intermediates (e.g. iOS 50MP+ OOM guard),
        // scaling stays in 8-bit working space and succeeds cleanly.
        let memoryGuarded = try #require(
            ImageConversionCoreSupport.scaleCGImageWithLanczos(
                checkerboard,
                width: 16,
                height: 16,
                keepAlpha: false,
                capToEightBit: true,
                allowSixteenBitLinearIntermediate: false
            )
        )
        #expect(memoryGuarded.bitsPerComponent == 8)
        let guardedData = try #require(memoryGuarded.dataProvider?.data) as Data
        let guardedR = guardedData[(8 * memoryGuarded.bytesPerRow) + (8 * 4)]
        #expect(guardedR < 160, "Expected 8-bit gamma-space midpoint (~128) when linear intermediate is disabled, got \(guardedR)")
    }

    @Test
    func copySupportedGainMapsPreservesHDRGainMapAcrossHEICToJPEG() throws {
        let srgb = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(
            CGContext(
                data: nil,
                width: 128,
                height: 128,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: srgb,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            )
        )
        context.setFillColor(red: 0.8, green: 0.5, blue: 0.2, alpha: 1.0)
        context.fill(CGRect(x: 0, y: 0, width: 128, height: 128))
        let baseImage = try #require(context.makeImage())

        var gainBytes = [UInt8](repeating: 180, count: 64 * 64)
        let gainData = try #require(CFDataCreate(nil, &gainBytes, gainBytes.count))
        let gainDescription: [CFString: Any] = [
            kCGImagePropertyWidth: 64,
            kCGImagePropertyHeight: 64,
            kCGImagePropertyPixelFormat: 1_278_226_488,
            kCGImagePropertyBytesPerRow: 64
        ]
        let metadata = CGImageMetadataCreateMutable()
        CGImageMetadataRegisterNamespaceForPrefix(
            metadata,
            "http://ns.apple.com/HDRGainMap/1.0/" as CFString,
            "HDRGainMap" as CFString,
            nil
        )
        CGImageMetadataSetValueWithPath(
            metadata,
            nil,
            "HDRGainMap:HDRGainMapVersion" as CFString,
            65_536 as CFNumber
        )
        let auxDictionary: [CFString: Any] = [
            kCGImageAuxiliaryDataInfoData: gainData,
            kCGImageAuxiliaryDataInfoDataDescription: gainDescription,
            kCGImageAuxiliaryDataInfoMetadata: metadata
        ]

        let heicData = NSMutableData()
        let heicDest = try #require(
            CGImageDestinationCreateWithData(heicData, "public.heic" as CFString, 1, nil)
        )
        CGImageDestinationAddImage(heicDest, baseImage, nil)
        CGImageDestinationAddAuxiliaryDataInfo(
            heicDest,
            kCGImageAuxiliaryDataTypeHDRGainMap,
            auxDictionary as CFDictionary
        )
        #expect(CGImageDestinationFinalize(heicDest))

        let source = try #require(CGImageSourceCreateWithData(heicData, nil))
        let decoded = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let jpegData = NSMutableData()
        let jpegDest = try #require(
            CGImageDestinationCreateWithData(jpegData, "public.jpeg" as CFString, 1, nil)
        )
        CGImageDestinationAddImage(
            jpegDest,
            decoded,
            [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary
        )
        ImageConversionCoreSupport.copySupportedGainMaps(
            from: source,
            index: 0,
            to: jpegDest,
            targetFormatID: "public.jpeg",
            didChangeOrientation: false
        )
        #expect(CGImageDestinationFinalize(jpegDest))

        let convertedSource = try #require(CGImageSourceCreateWithData(jpegData, nil))
        #expect(
            CGImageSourceCopyAuxiliaryDataInfoAtIndex(
                convertedSource,
                0,
                kCGImageAuxiliaryDataTypeHDRGainMap
            ) != nil
        )
    }

    @Test
    func ffmpegHEICOrAVIFPixelFormatAvoidsUnsupportedAlphaAndPreservesTenBitWhenSupported() {
        #expect(
            ImageConversionCoreSupport.preferredFFmpegHEICOrAVIFPixelFormat(
                selectedCodec: "libaom-av1",
                qualityPercent: 90,
                sourceHasAlpha: true
            ) == "yuv420p"
        )
        #expect(
            ImageConversionCoreSupport.preferredFFmpegHEICOrAVIFPixelFormat(
                selectedCodec: "libsvtav1",
                qualityPercent: 90,
                sourceHasAlpha: false
            ) == "yuv420p10le"
        )
        #expect(
            ImageConversionCoreSupport.preferredFFmpegHEICOrAVIFPixelFormat(
                selectedCodec: "hevc_videotoolbox",
                qualityPercent: 90,
                sourceHasAlpha: false
            ) == "yuv420p"
        )
    }

    @Test
    func vImageLanczosFloatPreservesExtendedRangeHDRValuesWithoutClipping() throws {
        let extendedLinear = try #require(CGColorSpace(name: CGColorSpace.extendedLinearSRGB))
        let width = 32
        let height = 32
        var floats = [Float](repeating: 0, count: width * height * 4)
        for index in stride(from: 0, to: floats.count, by: 4) {
            floats[index] = 2.5
            floats[index + 1] = 1.5
            floats[index + 2] = 0.5
            floats[index + 3] = 1.0
        }
        let data = floats.withUnsafeBytes { Data($0) }
        let provider = try #require(CGDataProvider(data: data as CFData))
        let bitmapInfo = CGBitmapInfo(
            rawValue: CGImageAlphaInfo.premultipliedLast.rawValue
                | CGBitmapInfo.floatComponents.rawValue
                | CGImageByteOrderInfo.order32Host.rawValue
        )
        let hdrImage = try #require(
            CGImage(
                width: width,
                height: height,
                bitsPerComponent: 32,
                bitsPerPixel: 128,
                bytesPerRow: width * 16,
                space: extendedLinear,
                bitmapInfo: bitmapInfo,
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
            )
        )

        let scaled = try #require(
            ImageConversionCoreSupport.scaleCGImageWithLanczos(
                hdrImage,
                width: 16,
                height: 16,
                keepAlpha: true,
                capToEightBit: false
            )
        )
        #expect(scaled.width == 16)
        #expect(scaled.height == 16)
        #expect(scaled.bitsPerComponent == 32)
        #expect(scaled.bitmapInfo.contains(.floatComponents))

        let scaledData = try #require(scaled.dataProvider?.data) as Data
        let centerOffset = (8 * scaled.bytesPerRow) + (8 * 16)
        let centerR = scaledData.withUnsafeBytes { rawBuffer -> Float in
            rawBuffer.load(fromByteOffset: centerOffset, as: Float.self)
        }
        #expect(centerR > 2.0, "Expected extended-range HDR red channel (~2.5) without 1.0 clipping, got \(centerR)")
    }

    @Test
    func ffmpegPortraitAwareScaleFilterClampsExtremeAspectDimensionsAboveZero() {
        let regularFilter = ImageConversionCoreSupport.ffmpegPortraitAwareScaleFilter(
            resolution: (1920, 1080),
            needsEvenDimensions: false
        )
        #expect(regularFilter.contains("max(1,"))

        let evenFilter = ImageConversionCoreSupport.ffmpegPortraitAwareScaleFilter(
            resolution: (1920, 1080),
            needsEvenDimensions: true
        )
        #expect(evenFilter.contains("max(2,"))
    }

    @Test
    func vImageLinearLanczosResizePreservesDisplayP3ColorAndCenterPixels() throws {
        let displayP3 = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let width = 64
        let height = 64
        let context = try #require(
            CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: displayP3,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGImageByteOrderInfo.order32Big.rawValue
            )
        )
        context.setFillColor(CGColor(colorSpace: displayP3, components: [0.8, 0.25, 0.5, 0.5])!)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let source = try #require(context.makeImage())

        let scaled = try #require(
            ImageConversionCoreSupport.scaleCGImageWithLanczos(
                source,
                width: 32,
                height: 32,
                keepAlpha: true,
                capToEightBit: true
            )
        )
        #expect(scaled.width == 32)
        #expect(scaled.height == 32)
        #expect(scaled.bitsPerComponent == 8)
        #expect(scaled.colorSpace?.name == CGColorSpace.displayP3)

        let data = try #require(scaled.dataProvider?.data) as Data
        let centerOffset = (16 * scaled.bytesPerRow) + (16 * 4)
        let r = data[centerOffset]
        let g = data[centerOffset + 1]
        let b = data[centerOffset + 2]
        let a = data[centerOffset + 3]
        #expect(abs(Int(a) - 128) <= 2)
        #expect(r > g && b > g)
    }

    @Test
    func singlePassAnimatedGIFRespectsMemoryBudgetAndWorkerCount() {
        // 45-frame 640x360 animation (~43MB RGBA) fits easily on macOS and iOS.
        #expect(
            ImageConversionCoreSupport.canUseSinglePassAnimatedGIF(
                frameCount: 45,
                rawWidth: 640,
                rawHeight: 360,
                targetResolution: nil,
                physicalMemoryBytes: 16 * 1024 * 1024 * 1024,
                activeWorkerCount: 1,
                isMacOS: true
            )
        )
        #expect(
            ImageConversionCoreSupport.canUseSinglePassAnimatedGIF(
                frameCount: 45,
                rawWidth: 640,
                rawHeight: 360,
                targetResolution: nil,
                physicalMemoryBytes: 8 * 1024 * 1024 * 1024,
                activeWorkerCount: 1,
                isMacOS: false
            )
        )

        // 200-frame 1080p animation (~1.6GB) exceeds budget and falls back to 2-pass.
        #expect(
            !ImageConversionCoreSupport.canUseSinglePassAnimatedGIF(
                frameCount: 200,
                rawWidth: 1920,
                rawHeight: 1080,
                targetResolution: nil,
                physicalMemoryBytes: 16 * 1024 * 1024 * 1024,
                activeWorkerCount: 1,
                isMacOS: true
            )
        )

        // Downscaling a 1080p animation to 480p brings it cleanly back inside budget.
        #expect(
            ImageConversionCoreSupport.canUseSinglePassAnimatedGIF(
                frameCount: 60,
                rawWidth: 1920,
                rawHeight: 1080,
                targetResolution: (width: 480, height: 480),
                physicalMemoryBytes: 16 * 1024 * 1024 * 1024,
                activeWorkerCount: 4,
                isMacOS: true
            )
        )
    }

    private func encodePNG(image: CGImage, level: Int) throws -> Data {
        let mutableData = NSMutableData()
        let destination = try #require(
            CGImageDestinationCreateWithData(mutableData, "public.png" as CFString, 1, nil)
        )
        var properties: [CFString: Any] = [:]
        ImageConversionCoreSupport.applyPNGCompressionLevel(level, to: &properties)
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        return mutableData as Data
    }
}
