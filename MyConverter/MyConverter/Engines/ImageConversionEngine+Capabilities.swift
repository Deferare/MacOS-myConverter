import CoreGraphics
import Foundation
import ImageIO
import Synchronization

extension ImageConversionEngine {
    nonisolated static func imageIODestinationTypeIdentifiers() -> Set<String> {
        CachedValueSupport.resolve(
            readCached: { outputFormatCache.withLock { $0.imageIODestinationTypes } },
            storeCached: { resolved in
                outputFormatCache.withLock {
                    $0.imageIODestinationTypes = resolved
                }
            }
        ) {
            Set((CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []).map { $0.lowercased() })
        }
    }

    nonisolated static func canEncodeWithImageIO(_ format: ImageFormatOption) -> Bool {
        guard let identifier = format.imageIOUTTypeIdentifier?.lowercased() else {
            return false
        }
        return imageIODestinationTypeIdentifiers().contains(identifier)
    }

    nonisolated static func canReadWithImageIO(_ inputURL: URL) -> Bool {
        let options: CFDictionary = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(inputURL as CFURL, options) else {
            return false
        }
        return CGImageSourceGetCount(source) > 0
    }
}

// MARK: - SourceCapabilities

extension ImageConversionEngine {
    @concurrent static func sourceCapabilities(
        for inputURL: URL,
        runtimeProvider: any FFmpegRuntimeProviding = DefaultFFmpegRuntimeProvider()
    ) async -> ImageSourceCapabilities {
        let runtime = ffmpegRuntime(using: runtimeProvider)
        let cacheKey = makeSourceCapabilityCacheKey(for: inputURL, runtime: runtime)
        return await InFlightOperationSupport.loadCachedAsyncValue(
            using: sourceCapabilityCache,
            cachedValue: { $0.cache[cacheKey] },
            existingInFlight: { $0.inFlight[cacheKey] },
            storeInFlight: { $0.inFlight[cacheKey] = $1 },
            build: {
                await SecurityScopedResourceAccess.withAccess(to: inputURL) {
                    await resolveSourceCapabilities(for: inputURL, runtime: runtime)
                }
            },
            shouldCache: { $0.errorMessage == nil },
            storeCachedValue: { state, value in
                ImageConversionEngine.storeBoundedCacheValue(
                    value,
                    forKey: cacheKey,
                    in: &state.cache
                )
            }
        )
    }

    nonisolated private static func makeSourceCapabilityCacheKey(
        for inputURL: URL,
        runtime: (any FFmpegRuntime)?
    ) -> String {
        let fingerprint = SecurityScopedResourceAccess.withAccess(to: inputURL) {
            OutputPathUtilities.fileFingerprint(for: inputURL)
        }
        return "\(fingerprint)|\(runtime?.cacheIdentity ?? "none")"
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

    nonisolated private static func resolveSourceCapabilities(
        for inputURL: URL,
        runtime: (any FFmpegRuntime)?
    ) async -> ImageSourceCapabilities {
        let availableOutputFormats = defaultOutputFormats(using: runtime)
        let sourceOptions: CFDictionary = [kCGImageSourceShouldCache: false] as CFDictionary
        let source = CGImageSourceCreateWithURL(inputURL as CFURL, sourceOptions)
        let frameCount = source.map { CGImageSourceGetCount($0) } ?? 0

        guard let source, frameCount > 0 else {
            if let runtime {
                let ffmpegProbe = await ffmpegProbeDecodedImage(runtime: runtime, inputURL: inputURL)
                if ffmpegProbe.canDecode {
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
                            errorMessage: String(localized: "No ffmpeg-supported output format is available for this source."),
                            frameCount: 0,
                            hasAlpha: false
                        )
                    }

                    return makeSourceCapabilities(
                        availableOutputFormats: ffmpegOnlyFormats,
                        warningMessage: String(localized: "Image metadata could not be read by ImageIO. Conversion will rely on ffmpeg."),
                        errorMessage: nil,
                        frameCount: 1,
                        hasAlpha: ffmpegProbe.hasAlpha
                    )
                }
            }

            return makeSourceCapabilities(
                availableOutputFormats: [],
                warningMessage: nil,
                errorMessage: source == nil
                    ? String(localized: "Could not parse input image file.")
                    : String(localized: "No image frame found in source file."),
                frameCount: 0,
                hasAlpha: false
            )
        }

        let hasAlpha = detectHasAlpha(in: source)

        if availableOutputFormats.isEmpty {
            return makeSourceCapabilities(
                availableOutputFormats: [],
                warningMessage: nil,
                errorMessage: String(localized: "No compatible output format is available on this system."),
                frameCount: frameCount,
                hasAlpha: hasAlpha
            )
        }

        let isAnimated = isAnimatedImageSource(source, frameCount: frameCount)
        let effectiveFrameCount = isAnimated ? frameCount : 1

        var warnings: [String] = []
        if isAnimated {
            warnings.append(String(localized: "Animated image detected."))
            if runtime == nil {
                warnings.append(String(localized: "ffmpeg is unavailable, so only the first frame can be exported."))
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

    nonisolated static func isAnimatedImageSource(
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
                   delayKeys.contains(where: { key in
                       guard let delay = (dict[key] as? NSNumber)?.doubleValue, delay.isFinite else {
                           return false
                       }
                       return delay > 0
                   }) {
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
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let hasAlpha = properties[kCGImagePropertyHasAlpha] as? Bool else {
            return false
        }
        return hasAlpha
    }
}

// MARK: - OutputFormats

extension ImageConversionEngine {
    nonisolated static func defaultOutputFormats() -> [ImageFormatOption] {
        defaultOutputFormats(using: ffmpegRuntime())
    }

    nonisolated static func defaultOutputFormats(
        using runtime: (any FFmpegRuntime)?
    ) -> [ImageFormatOption] {
        let imageIOFormats = imageIOAvailableFormats()

        guard let runtime else {
            return imageIOFormats
        }

        let cacheKey = runtime.cacheIdentity
        if let cached = outputFormatCache.withLock({ $0.defaultOutputFormats[cacheKey] }) {
            return cached
        }

        guard let introspection = try? inspectFFmpeg(using: runtime) else {
            return imageIOFormats
        }

        let discoveredFFmpegFormats = ffmpegDiscoveredFormats(from: introspection)
        let candidates = ImageFormatOption.deduplicatedAndSorted(
            imageIOFormats + ImageFormatOption.ffmpegKnownFormats + discoveredFFmpegFormats
        )
        let ffmpegFormats = detectFFmpegSupportedOutputFormats(
            candidateFormats: candidates,
            introspection: introspection
        )
        let resolved = mergedFormats(primary: ffmpegFormats, secondary: imageIOFormats)
        outputFormatCache.withLock {
            $0.defaultOutputFormats[cacheKey] = resolved
        }
        return resolved
    }

    nonisolated private static func mergedFormats(
        primary: [ImageFormatOption],
        secondary: [ImageFormatOption]
    ) -> [ImageFormatOption] {
        ImageFormatOption.deduplicatedAndSorted(primary + secondary)
    }

    nonisolated private static func ffmpegDiscoveredFormats(from introspection: FFmpegIntrospection) -> [ImageFormatOption] {
        ImageFormatOption.deduplicatedAndSorted(
            FFmpegParsingSupport.discoveredFormats(
                from: introspection,
                includeExtension: ImageFormatOption.isLikelyImageFileExtension(_:),
                makeFormat: ImageFormatOption.fromFFmpegExtension(_:muxer:)
            )
        )
    }

    nonisolated private static let excludedImageIODestinationIDs: Set<String> = [
        "com.microsoft.dds",
        "public.pvr",
        "org.khronos.ktx",
        "org.khronos.ktx2",
        "org.khronos.astc",
        "com.apple.atx",
        "com.apple.icns",
        "com.microsoft.ico"
    ]

    nonisolated private static func imageIOAvailableFormats() -> [ImageFormatOption] {
        CachedValueSupport.resolve(
            readCached: { outputFormatCache.withLock { $0.imageIOAvailableFormats } },
            storeCached: { resolved in
                outputFormatCache.withLock {
                    $0.imageIOAvailableFormats = resolved
                }
            }
        ) {
            let identifiers = (CGImageDestinationCopyTypeIdentifiers() as? [String] ?? [])
                .filter { !excludedImageIODestinationIDs.contains($0.lowercased()) }
            let options = identifiers.map { ImageFormatOption.fromImageIOTypeIdentifier($0) }
            return ImageFormatOption.deduplicatedAndSorted(options)
        }
    }

    nonisolated private static func detectFFmpegSupportedOutputFormats(
        candidateFormats: [ImageFormatOption],
        introspection: FFmpegIntrospection
    ) -> [ImageFormatOption] {
        ImageFormatOption.deduplicatedAndSorted(candidateFormats).filter { format in
            isFFmpegFormatSupported(format, introspection: introspection)
        }
    }

    nonisolated static func isFFmpegFormatSupported(
        _ format: ImageFormatOption,
        introspection: FFmpegIntrospection
    ) -> Bool {
        let hasMuxer =
            format.ffmpegRequiredMuxers.isEmpty ||
            format.ffmpegRequiredMuxers.contains(where: { introspection.muxers.contains($0) })

        guard hasMuxer else { return false }

        if format.ffmpegEncoderCandidates.isEmpty {
            return format.allowsFFmpegAutomaticCodec
        }

        let hasEncoder = format.ffmpegEncoderCandidates.contains { introspection.videoEncoders.contains($0) }
        return hasEncoder || format.allowsFFmpegAutomaticCodec
    }
}
