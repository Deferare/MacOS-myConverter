import Foundation

nonisolated extension OutputSizeEstimator {
    static func estimateImage(
        sources: [SourceItem],
        parameters: ImageParameters
    ) -> EstimateResult? {
        guard !sources.isEmpty else { return nil }

        var totalEstimated: Int64 = 0
        var totalSource: Int64 = 0
        var count = 0

        for source in sources {
            guard let bytes = estimateSingleImage(source: source, parameters: parameters), bytes > 0 else {
                continue
            }
            totalEstimated = saturatingAdd(totalEstimated, bytes)
            if let sourceBytes = source.sizeBytes, sourceBytes > 0 {
                totalSource = saturatingAdd(totalSource, sourceBytes)
            }
            count += 1
        }

        guard count > 0, totalEstimated > 0 else { return nil }
        return EstimateResult(
            estimatedBytes: totalEstimated,
            totalSourceBytes: totalSource,
            estimatedItemCount: count
        )
    }

    static func estimateSingleImage(
        source: SourceItem,
        parameters: ImageParameters
    ) -> Int64? {
        guard let srcW = source.pixelWidth, let srcH = source.pixelHeight, srcW > 0, srcH > 0 else {
            return fallbackImageEstimateFromSourceSize(source: source, parameters: parameters)
        }

        let ext = parameters.outputFileExtension.lowercased()
        let needsEvenDims = ["heic", "heif", "avif"].contains(ext)

        let outDims: (width: Int, height: Int)
        if let maxW = parameters.targetMaxWidth, let maxH = parameters.targetMaxHeight, maxW > 0, maxH > 0 {
            if needsEvenDims {
                outDims = FFmpegVideoEncodingSupport.computeEvenPortraitAwareDimensions(
                    sourceWidth: srcW,
                    sourceHeight: srcH,
                    maxDimensions: (maxW, maxH)
                )
            } else {
                let geom = ImageConversionCoreSupport.resolveResizeGeometry(
                    rawWidth: srcW,
                    rawHeight: srcH,
                    orientation: 1,
                    maxDimensions: (maxW, maxH)
                )
                outDims = (geom.orientedTargetWidth, geom.orientedTargetHeight)
            }
        } else if needsEvenDims {
            outDims = (max(2, (srcW / 2) * 2), max(2, (srcH / 2) * 2))
        } else {
            outDims = (srcW, srcH)
        }

        let srcPixels = max(1.0, Double(srcW) * Double(srcH))
        let outPixels = max(1.0, Double(max(1, outDims.width)) * Double(max(1, outDims.height)))
        let pixelRatio = outPixels / srcPixels

        let sourceHasAlpha = source.imageHasAlpha == true
        let sourceIsHighBitDepth = (source.imageBitsPerComponent ?? 8) > 8
        let sourceFrameCount = max(1, source.imageFrameCount ?? 1)

        let shouldPreserveAnimation = parameters.preserveAnimation
            && imageFormatSupportsAnimation(ext)
            && sourceFrameCount > 1

        // Same-format lossless re-encode (PNG->PNG, TIFF->TIFF): anchor tightly to scaled source size
        // so Balanced PNG stays near the source while Fastest/Smallest scale cleanly with compression level.
        if let sourceBytes = source.sizeBytes, sourceBytes > 0,
           isEquivalentImageFormat(source.fileExtension, ext),
           !imageFormatSupportsCompressionQuality(ext),
           !["bmp", "tga"].contains(ext),
           sourceFrameCount == 1 {
            let scaledSource = Double(sourceBytes) * pow(pixelRatio, 0.95)
            if ext == "png" {
                let levelScale = pngCompressionMultiplier(forLevel: parameters.pngCompressionLevel)
                return safeEstimatedBytes(scaledSource * levelScale)
            }
            if ext == "tif" || ext == "tiff" {
                return safeEstimatedBytes(scaledSource)
            }
        }

        let targetBaseBPP = imageFormatBaseBPP(
            extension: ext,
            qualityPercent: parameters.qualityPercent,
            pngCompressionLevel: parameters.pngCompressionLevel,
            hasAlpha: sourceHasAlpha,
            isHighBitDepth: sourceIsHighBitDepth
        )

        let targetFrameMultiplier: Double = shouldPreserveAnimation
            ? animationFrameMultiplier(forExtension: ext, frameCount: sourceFrameCount)
            : 1.0

        // Uncompressed formats (BMP/TGA) depend strictly on pixel count & channel depth, not image entropy
        let entropySensitivity = imageEntropySensitivity(forExtension: ext)
        let complexityFactor: Double
        if entropySensitivity > 0, let sourceBytes = source.sizeBytes, sourceBytes > 0 {
            let sourceExt = source.fileExtension
            let sourceExpectedBPP = imageFormatBaselineSourceBPP(
                extension: sourceExt,
                hasAlpha: sourceHasAlpha,
                isHighBitDepth: sourceIsHighBitDepth
            )
            let sourceFrameMultiplier = sourceFrameCount > 1
                ? animationFrameMultiplier(forExtension: sourceExt, frameCount: sourceFrameCount)
                : 1.0
            let actualSourceBPP = Double(sourceBytes) / max(1.0, srcPixels * sourceFrameMultiplier)
            let rawComplexity = actualSourceBPP / max(0.05, sourceExpectedBPP)
            complexityFactor = min(max(rawComplexity, 0.25), 2.80)
        } else {
            complexityFactor = 1.0
        }

        let headerBytes = imageFormatHeaderBytes(forExtension: ext)
        var estimated = outPixels * targetBaseBPP * pow(complexityFactor, entropySensitivity) * targetFrameMultiplier + headerBytes

        // Cap same-format lossy re-encodes at lower quality so they don't overshoot scaled source size
        if let sourceBytes = source.sizeBytes, sourceBytes > 0,
           imageFormatSupportsCompressionQuality(ext),
           parameters.qualityPercent < 95,
           isEquivalentImageFormat(source.fileExtension, ext),
           !shouldPreserveAnimation {
            let sourceScaled = Double(sourceBytes) * pixelRatio
            estimated = min(estimated, sourceScaled * 1.08)
        }

        return safeEstimatedBytes(estimated)
    }

    private static func imageFormatSupportsCompressionQuality(_ ext: String) -> Bool {
        switch ext.lowercased() {
        case "jpg", "jpeg", "heic", "heif", "webp", "avif", "jxl", "jp2", "j2k", "pdf":
            return true
        default:
            return false
        }
    }

    private static func imageFormatSupportsAnimation(_ ext: String) -> Bool {
        switch ext.lowercased() {
        case "gif", "webp", "apng":
            return true
        default:
            return false
        }
    }

    private static func imageFormatSupportsAlpha(_ ext: String) -> Bool {
        switch ext.lowercased() {
        case "jpg", "jpeg", "bmp", "pdf":
            return false
        default:
            return true
        }
    }

    private static func animationFrameMultiplier(forExtension ext: String, frameCount: Int) -> Double {
        guard frameCount > 1 else { return 1.0 }
        let perAdditionalFrame: Double
        switch ext.lowercased() {
        case "gif":
            // Palette + diff_mode=rectangle inter-frame transparency
            perAdditionalFrame = 0.34
        case "webp":
            // libwebp_anim inter-frame prediction
            perAdditionalFrame = 0.40
        case "apng":
            // Lossless frame deltas
            perAdditionalFrame = 0.60
        default:
            perAdditionalFrame = 0.45
        }
        return 1.0 + Double(frameCount - 1) * perAdditionalFrame
    }

    private static func imageEntropySensitivity(forExtension ext: String) -> Double {
        switch ext.lowercased() {
        case "bmp", "tga":
            return 0.0
        case "png", "apng", "tif", "tiff":
            return 0.78
        case "gif":
            return 0.65
        default:
            return 0.85
        }
    }

    private static func imageFormatHeaderBytes(forExtension ext: String) -> Double {
        switch ext.lowercased() {
        case "bmp": return 54.0
        case "ico": return 1_024.0
        case "pdf": return 4_096.0
        default: return 512.0
        }
    }

    private static func pngCompressionMultiplier(forLevel level: Int) -> Double {
        let clamped = max(0, min(9, level))
        // Calibrated against FFmpeg/ImageIO PNG filter+deflate levels: 1(-pred none)~=1.26x, 6(-pred sub)=1.00x, 9(-pred mixed)~=0.92x
        let table: [Double] = [1.32, 1.26, 1.18, 1.12, 1.07, 1.03, 1.00, 0.97, 0.94, 0.92]
        return table[clamped]
    }

    private static func imageFormatBaseBPP(
        extension ext: String,
        qualityPercent: Int,
        pngCompressionLevel: Int,
        hasAlpha: Bool,
        isHighBitDepth: Bool
    ) -> Double {
        let quality = Double(max(1, min(100, qualityPercent)))
        let normalizedQ = quality / 100.0
        // Smooth empirical JPEG curve (with 4:4:4 chroma bump at >=90% matching FFmpeg/ImageIO):
        // 60%->0.10, 75%->0.16, 90%->0.30, 100%->0.58
        let chromaBump = quality >= 90 ? (1.0 + (quality - 90.0) * 0.008) : 1.0
        let jpegBPP = (0.04 + 0.50 * pow(normalizedQ, 3.5)) * chromaBump

        let keepsAlpha = hasAlpha && imageFormatSupportsAlpha(ext)
        let lossyAlphaFactor = keepsAlpha ? 1.15 : 1.0
        let losslessAlphaFactor = keepsAlpha ? 1.28 : 1.0

        switch ext.lowercased() {
        case "jpg", "jpeg":
            return jpegBPP
        case "heic", "heif":
            let bitDepthFactor = (isHighBitDepth || quality >= 90) ? 1.12 : 1.0
            return jpegBPP * 0.54 * lossyAlphaFactor * bitDepthFactor
        case "webp":
            // Engine caps Best(100%) to lossy -quality 96; empirically steeper curve than JPEG (60/75% very small, 96% approaches JPEG)
            let effectiveQ = quality >= 100 ? 0.96 : normalizedQ
            let webpBPP = (0.025 + 0.45 * pow(effectiveQ, 4.3)) * lossyAlphaFactor
            return webpBPP
        case "avif":
            let bitDepthFactor = (isHighBitDepth || quality >= 90) ? 1.10 : 1.0
            return jpegBPP * 0.44 * lossyAlphaFactor * bitDepthFactor
        case "jxl":
            let bitDepthFactor = isHighBitDepth ? 1.14 : 1.0
            return jpegBPP * 0.48 * lossyAlphaFactor * bitDepthFactor
        case "jp2", "j2k":
            let bitDepthFactor = isHighBitDepth ? 1.18 : 1.0
            return jpegBPP * 0.78 * lossyAlphaFactor * bitDepthFactor
        case "png":
            let bitDepthFactor = isHighBitDepth ? 1.82 : 1.0
            return 1.45 * pngCompressionMultiplier(forLevel: pngCompressionLevel) * losslessAlphaFactor * bitDepthFactor
        case "apng":
            let bitDepthFactor = isHighBitDepth ? 1.82 : 1.0
            return 1.45 * losslessAlphaFactor * bitDepthFactor
        case "gif":
            return 0.35
        case "tif", "tiff":
            let bitDepthFactor = isHighBitDepth ? 1.85 : 1.0
            return 2.85 * losslessAlphaFactor * bitDepthFactor
        case "bmp":
            // Opaque 24-bit RGB BMP (flattened to white if source had alpha)
            return 3.00
        case "tga":
            return keepsAlpha ? 4.00 : 3.00
        case "ico":
            return 1.20 * losslessAlphaFactor
        case "pdf":
            return jpegBPP * 1.10
        default:
            return jpegBPP
        }
    }

    private static func imageFormatBaselineSourceBPP(
        extension ext: String,
        hasAlpha: Bool,
        isHighBitDepth: Bool
    ) -> Double {
        let keepsAlpha = hasAlpha && imageFormatSupportsAlpha(ext)
        let lossyAlphaFactor = keepsAlpha ? 1.15 : 1.0
        let losslessAlphaFactor = keepsAlpha ? 1.28 : 1.0

        switch ext.lowercased() {
        case "jpg", "jpeg":
            return 0.25
        case "heic", "heif":
            return 0.14 * lossyAlphaFactor
        case "webp":
            return 0.17 * lossyAlphaFactor
        case "avif":
            return 0.11 * lossyAlphaFactor
        case "jxl":
            return 0.13 * lossyAlphaFactor
        case "jp2", "j2k":
            return 0.22 * lossyAlphaFactor
        case "png", "apng":
            return 1.45 * losslessAlphaFactor * (isHighBitDepth ? 1.82 : 1.0)
        case "gif":
            return 0.35
        case "tif", "tiff":
            return 2.40 * losslessAlphaFactor * (isHighBitDepth ? 1.85 : 1.0)
        case "bmp":
            return 3.00
        case "tga":
            return keepsAlpha ? 4.00 : 3.00
        case "dng", "cr2", "cr3", "nef", "arw", "raf", "orf", "rw2", "raw":
            return 1.85
        default:
            return 0.30
        }
    }

    private static func isEquivalentImageFormat(_ lhs: String, _ rhs: String) -> Bool {
        let a = lhs.lowercased()
        let b = rhs.lowercased()
        if a == b { return true }
        if ["jpg", "jpeg"].contains(a) && ["jpg", "jpeg"].contains(b) { return true }
        if ["heic", "heif"].contains(a) && ["heic", "heif"].contains(b) { return true }
        if ["tif", "tiff"].contains(a) && ["tif", "tiff"].contains(b) { return true }
        if ["jp2", "j2k"].contains(a) && ["jp2", "j2k"].contains(b) { return true }
        return false
    }

    // MARK: - Muxer & Overhead Helpers

    private static func fallbackImageEstimateFromSourceSize(
        source: SourceItem,
        parameters: ImageParameters
    ) -> Int64? {
        guard let sourceBytes = source.sizeBytes, sourceBytes > 0 else { return nil }
        let ext = parameters.outputFileExtension.lowercased()
        let sourceHasAlpha = source.imageHasAlpha == true
        let sourceIsHighBitDepth = (source.imageBitsPerComponent ?? 8) > 8

        let targetBPP = imageFormatBaseBPP(
            extension: ext,
            qualityPercent: parameters.qualityPercent,
            pngCompressionLevel: parameters.pngCompressionLevel,
            hasAlpha: sourceHasAlpha,
            isHighBitDepth: sourceIsHighBitDepth
        )
        let sourceBPP = imageFormatBaselineSourceBPP(
            extension: source.fileExtension,
            hasAlpha: sourceHasAlpha,
            isHighBitDepth: sourceIsHighBitDepth
        )
        let ratio = min(max(targetBPP / max(0.05, sourceBPP), 0.05), 25.0)
        return safeEstimatedBytes(Double(sourceBytes) * ratio)
    }
}
