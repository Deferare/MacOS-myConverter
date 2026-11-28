import CoreGraphics
import Foundation
import ImageIO

extension ImageConversionEngine {
    nonisolated static func sourceCapabilities(for inputURL: URL) async -> ImageSourceCapabilities {
        let runtime = ffmpegRuntime()
        let cacheKey = makeSourceCapabilityCacheKey(for: inputURL, runtime: runtime)
        return await InFlightOperationSupport.loadCachedAsyncValue(
            cacheKey: cacheKey,
            on: sourceCapabilityCacheQueue,
            cachedValue: { sourceCapabilitiesCache[cacheKey] },
            existingInFlight: { sourceCapabilitiesInFlight[cacheKey] },
            storeInFlight: { sourceCapabilitiesInFlight[cacheKey] = $0 },
            build: {
                await detachedTaskValue(priority: .userInitiated) {
                    sourceCapabilitiesSync(for: inputURL, runtime: runtime)
                }
            },
            storeCachedValue: { sourceCapabilitiesCache[cacheKey] = $0 }
        )
    }

    nonisolated private static func makeSourceCapabilityCacheKey(
        for inputURL: URL,
        runtime: (any FFmpegRuntime)?
    ) -> String {
        "\(OutputPathUtilities.fileFingerprint(for: inputURL))|\(runtime?.cacheIdentity ?? "none")"
    }

    nonisolated private static func makeSourceCapabilities(
        availableOutputFormats: [ImageFormatOption],
        warningMessage: String?,
        errorMessage: String?,
        frameCount: Int,
        hasAlpha: Bool
    ) -> ImageSourceCapabilities {
        ImageSourceCapabilities(
            availableOutputFormats: availableOutputFormats,
            warningMessage: warningMessage,
            errorMessage: errorMessage,
            frameCount: frameCount,
            hasAlpha: hasAlpha
        )
    }

    nonisolated private static func sourceCapabilitiesSync(
        for inputURL: URL,
        runtime: (any FFmpegRuntime)?
    ) -> ImageSourceCapabilities {
        let availableOutputFormats = defaultOutputFormats(using: runtime)
        let source = CGImageSourceCreateWithURL(inputURL as CFURL, nil)
        let frameCount = source.map { CGImageSourceGetCount($0) } ?? 0

        guard let source, frameCount > 0 else {
            if let runtime,
               ffmpegCanDecodeSource(runtime: runtime, inputURL: inputURL) {
                let ffmpegOnlyFormats: [ImageFormatOption]
                if let introspection = try? inspectFFmpeg(using: runtime) {
                    ffmpegOnlyFormats = availableOutputFormats.filter {
                        isFFmpegFormatSupported($0, introspection: introspection)
                    }
                } else {
                    ffmpegOnlyFormats = []
                }

                guard !ffmpegOnlyFormats.isEmpty else {
                    return makeSourceCapabilities(
                        availableOutputFormats: [],
                        warningMessage: nil,
                        errorMessage: "No ffmpeg-supported output format is available for this source.",
                        frameCount: 0,
                        hasAlpha: false
                    )
                }

                return makeSourceCapabilities(
                    availableOutputFormats: ffmpegOnlyFormats,
                    warningMessage: "Image metadata could not be read by ImageIO. Conversion will rely on ffmpeg.",
                    errorMessage: nil,
                    frameCount: 1,
                    hasAlpha: false
                )
            }

            return makeSourceCapabilities(
                availableOutputFormats: [],
                warningMessage: nil,
                errorMessage: source == nil
                    ? "Could not parse input image file."
                    : "No image frame found in source file.",
                frameCount: 0,
                hasAlpha: false
            )
        }

        let hasAlpha = detectHasAlpha(in: source)

        if availableOutputFormats.isEmpty {
            return makeSourceCapabilities(
                availableOutputFormats: [],
                warningMessage: nil,
                errorMessage: "No compatible output format is available on this system.",
                frameCount: frameCount,
                hasAlpha: hasAlpha
            )
        }

        let isAnimated = isAnimatedImageSource(source, frameCount: frameCount)
        let effectiveFrameCount = isAnimated ? frameCount : 1

        var warnings: [String] = []
        if isAnimated {
            warnings.append("Animated image detected.")
            if runtime == nil {
                warnings.append("ffmpeg is unavailable, so only the first frame can be exported.")
            }
        }

        return makeSourceCapabilities(
            availableOutputFormats: availableOutputFormats,
            warningMessage: warnings.isEmpty ? nil : warnings.joined(separator: " "),
            errorMessage: nil,
            frameCount: effectiveFrameCount,
            hasAlpha: hasAlpha
        )
    }

    nonisolated private static func isAnimatedImageSource(
        _ source: CGImageSource,
        frameCount: Int
    ) -> Bool {
        guard frameCount > 1 else { return false }

        // Multi-page TIFF and multi-resolution ICO/ICNS have >1 images but are not animations.
        if let sourceType = (CGImageSourceGetType(source) as String?)?.lowercased() {
            let staticMultiImageTypes: Set<String> = [
                "public.tiff",
                "com.microsoft.ico",
                "com.apple.icns",
                "com.adobe.pdf"
            ]
            if staticMultiImageTypes.contains(sourceType) {
                return false
            }
        }

        let animatedDictionaries: [(CFString, [CFString])] = [
            (kCGImagePropertyGIFDictionary, [kCGImagePropertyGIFDelayTime, kCGImagePropertyGIFUnclampedDelayTime]),
            (kCGImagePropertyPNGDictionary, [kCGImagePropertyAPNGDelayTime, kCGImagePropertyAPNGUnclampedDelayTime]),
            (kCGImagePropertyWebPDictionary, [kCGImagePropertyWebPDelayTime, kCGImagePropertyWebPUnclampedDelayTime]),
            (kCGImagePropertyHEICSDictionary, [kCGImagePropertyHEICSDelayTime, kCGImagePropertyHEICSUnclampedDelayTime])
        ]

        let sampleLimit = min(frameCount, 3)
        for index in 0..<sampleLimit {
            guard let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] else {
                continue
            }
            for (dictKey, delayKeys) in animatedDictionaries {
                if let dict = props[dictKey] as? [CFString: Any],
                   delayKeys.contains(where: { (dict[$0] as? Double ?? 0) > 0 }) {
                    return true
                }
            }
        }

        if let sourceType = (CGImageSourceGetType(source) as String?)?.lowercased(),
           ["com.compuserve.gif", "org.webmproject.webp", "public.heics"].contains(sourceType) {
            return true
        }

        return false
    }

    nonisolated private static func detectHasAlpha(in source: CGImageSource) -> Bool {
        if let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let hasAlpha = properties[kCGImagePropertyHasAlpha] as? Bool {
            return hasAlpha
        }

        let options: CFDictionary = [
            kCGImageSourceShouldCache: false
        ] as CFDictionary
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, options) else {
            return false
        }

        switch image.alphaInfo {
        case .first, .last, .premultipliedFirst, .premultipliedLast, .alphaOnly:
            return true
        case .none, .noneSkipFirst, .noneSkipLast:
            return false
        @unknown default:
            return false
        }
    }
}
