import CoreGraphics
import Foundation
import ImageIO
import XCTest
@testable import MyConverterCore

final class ImageConversionCoreSupportTests: XCTestCase {
    func testPNGCompressionLevelProducesSmallerOutputAtSmallestSetting() throws {
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let context = try XCTUnwrap(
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
        let image = try XCTUnwrap(context.makeImage())

        let fastestData = try encodePNG(image: image, level: 1)
        let smallestData = try encodePNG(image: image, level: 9)

        XCTAssertLessThan(smallestData.count, fastestData.count)
        XCTAssertEqual(ImageConversionCoreSupport.ffmpegPNGPredictor(forLevel: 1), "none")
        XCTAssertEqual(ImageConversionCoreSupport.ffmpegPNGPredictor(forLevel: 6), "sub")
        XCTAssertEqual(ImageConversionCoreSupport.ffmpegPNGPredictor(forLevel: 9), "mixed")
    }

    func testPortraitResizeGeometryRespectsOrientationAndNeverUpscales() {
        // Vertical iPhone photo: raw 4032x3024 with EXIF Orientation 6 -> displayed 3024x4032.
        let portrait = ImageConversionCoreSupport.resolveResizeGeometry(
            rawWidth: 4032,
            rawHeight: 3024,
            orientation: 6,
            maxDimensions: (width: 1920, height: 1080)
        )
        XCTAssertTrue(portrait.needsResize)
        XCTAssertEqual(portrait.orientedSourceWidth, 3024)
        XCTAssertEqual(portrait.orientedSourceHeight, 4032)
        XCTAssertEqual(portrait.orientedTargetWidth, 1080)
        XCTAssertEqual(portrait.orientedTargetHeight, 1440)
        XCTAssertEqual(portrait.rawTargetWidth, 1440)
        XCTAssertEqual(portrait.rawTargetHeight, 1080)

        let smallSource = ImageConversionCoreSupport.resolveResizeGeometry(
            rawWidth: 640,
            rawHeight: 480,
            orientation: 1,
            maxDimensions: (width: 1920, height: 1080)
        )
        XCTAssertFalse(smallSource.needsResize)
        XCTAssertEqual(smallSource.orientedTargetWidth, 640)
        XCTAssertEqual(smallSource.orientedTargetHeight, 480)
    }

    func testVImageLanczosPreservesSixteenBitDepthAndDisplayP3ColorSpace() throws {
        let displayP3 = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let context = try XCTUnwrap(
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
        let sourceImage = try XCTUnwrap(context.makeImage())

        let scaledSixteenBit = try XCTUnwrap(
            ImageConversionCoreSupport.scaleCGImageWithLanczos(
                sourceImage,
                width: 200,
                height: 150,
                keepAlpha: true,
                capToEightBit: false
            )
        )
        XCTAssertEqual(scaledSixteenBit.width, 200)
        XCTAssertEqual(scaledSixteenBit.height, 150)
        XCTAssertEqual(scaledSixteenBit.bitsPerComponent, 16)
        XCTAssertEqual(scaledSixteenBit.colorSpace?.name, CGColorSpace.displayP3)

        let cappedEightBit = try XCTUnwrap(
            ImageConversionCoreSupport.scaleCGImageWithLanczos(
                sourceImage,
                width: 200,
                height: 150,
                keepAlpha: false,
                capToEightBit: true
            )
        )
        XCTAssertEqual(cappedEightBit.bitsPerComponent, 8)
    }

    func testCopySupportedGainMapsPreservesHDRGainMapAcrossHEICToJPEG() throws {
        let srgb = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(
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
        let baseImage = try XCTUnwrap(context.makeImage())

        var gainBytes = [UInt8](repeating: 180, count: 64 * 64)
        let gainData = try XCTUnwrap(CFDataCreate(nil, &gainBytes, gainBytes.count))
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
        let heicDest = try XCTUnwrap(
            CGImageDestinationCreateWithData(heicData, "public.heic" as CFString, 1, nil)
        )
        CGImageDestinationAddImage(heicDest, baseImage, nil)
        CGImageDestinationAddAuxiliaryDataInfo(
            heicDest,
            kCGImageAuxiliaryDataTypeHDRGainMap,
            auxDictionary as CFDictionary
        )
        XCTAssertTrue(CGImageDestinationFinalize(heicDest))

        let source = try XCTUnwrap(CGImageSourceCreateWithData(heicData, nil))
        let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let jpegData = NSMutableData()
        let jpegDest = try XCTUnwrap(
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
        XCTAssertTrue(CGImageDestinationFinalize(jpegDest))

        let convertedSource = try XCTUnwrap(CGImageSourceCreateWithData(jpegData, nil))
        XCTAssertNotNil(
            CGImageSourceCopyAuxiliaryDataInfoAtIndex(
                convertedSource,
                0,
                kCGImageAuxiliaryDataTypeHDRGainMap
            )
        )
    }

    func testFFmpegHEICOrAVIFPixelFormatPreservesAlphaAndTenBitWhenSupported() {
        XCTAssertEqual(
            ImageConversionCoreSupport.preferredFFmpegHEICOrAVIFPixelFormat(
                selectedCodec: "libaom-av1",
                qualityPercent: 90,
                sourceHasAlpha: true
            ),
            "yuva420p"
        )
        XCTAssertEqual(
            ImageConversionCoreSupport.preferredFFmpegHEICOrAVIFPixelFormat(
                selectedCodec: "libsvtav1",
                qualityPercent: 90,
                sourceHasAlpha: false
            ),
            "yuv420p10le"
        )
        XCTAssertEqual(
            ImageConversionCoreSupport.preferredFFmpegHEICOrAVIFPixelFormat(
                selectedCodec: "hevc_videotoolbox",
                qualityPercent: 90,
                sourceHasAlpha: false
            ),
            "yuv420p"
        )
    }

    private func encodePNG(image: CGImage, level: Int) throws -> Data {
        let mutableData = NSMutableData()
        let destination = try XCTUnwrap(
            CGImageDestinationCreateWithData(mutableData, "public.png" as CFString, 1, nil)
        )
        var properties: [CFString: Any] = [:]
        ImageConversionCoreSupport.applyPNGCompressionLevel(level, to: &properties)
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return mutableData as Data
    }
}
