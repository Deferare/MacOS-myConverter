import Foundation
import ImageIO

extension ImageConversionEngine {
    nonisolated static func attemptFFmpegConversion(
        inputURL: URL,
        outputURL: URL,
        outputSettings: ImageOutputSettings,
        allowFallbackOnFailure: Bool,
        ffmpegContext: FFmpegExecutionContext? = nil,
        runtimeProvider: any FFmpegRuntimeProviding = DefaultFFmpegRuntimeProvider(),
        onProgress: @escaping ProgressHandler
    ) async throws -> URL? {
        guard let ffmpegContext = ffmpegContext ?? makeFFmpegExecutionContext(using: runtimeProvider) else {
            return nil
        }

        guard isFFmpegFormatSupported(
            outputSettings.containerFormat,
            introspection: ffmpegContext.introspection
        ) else {
            return nil
        }

        do {
            try await runFFmpegConversion(
                ffmpegContext: ffmpegContext,
                inputURL: inputURL,
                outputURL: outputURL,
                outputSettings: outputSettings,
                onProgress: onProgress
            )
            return outputURL
        } catch {
            try? OutputPathUtilities.removeFileIfExists(at: outputURL)
            if error is CancellationError {
                throw error
            }
            if !allowFallbackOnFailure ||
                (outputSettings.sourceIsAnimated && outputSettings.preserveAnimation && outputSettings.containerFormat.supportsAnimation) {
                throw error
            }
            return nil
        }
    }

    nonisolated private static func runFFmpegConversion(
        ffmpegContext: FFmpegExecutionContext,
        inputURL: URL,
        outputURL: URL,
        outputSettings: ImageOutputSettings,
        onProgress: @escaping ProgressHandler
    ) async throws {
        try await withStagedFFmpegInput(inputURL) { stagedInputURL in
            let formatID = outputSettings.containerFormat.normalizedID
            let shouldPreserveAnimation =
                outputSettings.sourceIsAnimated &&
                outputSettings.preserveAnimation &&
                outputSettings.containerFormat.supportsAnimation

            let encoderCandidates: [String]
            if shouldPreserveAnimation && formatID == "org.webmproject.webp" {
                encoderCandidates = ["libwebp_anim"] + outputSettings.containerFormat.ffmpegEncoderCandidates.filter { $0 != "libwebp_anim" }
            } else {
                encoderCandidates = outputSettings.containerFormat.ffmpegEncoderCandidates
            }

            var selectedCodec = encoderCandidates.first(where: {
                ffmpegContext.introspection.videoEncoders.contains($0)
            })

            if !outputSettings.containerFormat.ffmpegEncoderCandidates.isEmpty &&
                selectedCodec == nil &&
                !outputSettings.containerFormat.allowsFFmpegAutomaticCodec {
                throw ImageConversionError.ffmpegUnsupportedFormat(outputSettings.containerFormat)
            }

            var resolvedOutputDimensions: (width: Int, height: Int)? = outputSettings.resolution
            if (selectedCodec == "libsvtav1" || selectedCodec == "libaom-av1"),
               let sourceInfo = readImageDimensionsAndOrientationWithImageIO(stagedInputURL) {
                let geometry = ImageConversionCoreSupport.resolveResizeGeometry(
                    rawWidth: sourceInfo.width,
                    rawHeight: sourceInfo.height,
                    orientation: sourceInfo.orientation,
                    maxDimensions: outputSettings.resolution
                )
                let targetWidth = max(2, (geometry.orientedTargetWidth / 2) * 2)
                let targetHeight = max(2, (geometry.orientedTargetHeight / 2) * 2)
                resolvedOutputDimensions = (width: targetWidth, height: targetHeight)
                if selectedCodec == "libsvtav1", min(targetWidth, targetHeight) < 64 {
                    if ffmpegContext.introspection.videoEncoders.contains("libaom-av1") {
                        selectedCodec = "libaom-av1"
                    } else {
                        throw ImageConversionError.ffmpegFailed(
                            -1,
                            "AVIF (SVT-AV1) requires output dimensions of at least 64x64 pixels."
                        )
                    }
                }
            }

            let resolvedMuxer = resolveImageMuxer(
                for: outputSettings.containerFormat,
                availableMuxers: ffmpegContext.introspection.muxers
            )
            if !outputSettings.containerFormat.ffmpegRequiredMuxers.isEmpty && resolvedMuxer == nil {
                throw ImageConversionError.ffmpegUnsupportedFormat(outputSettings.containerFormat)
            }

            let usesGIFPalette = formatID == "com.compuserve.gif"
            if usesGIFPalette && shouldPreserveAnimation {
                if canUseSinglePassAnimatedGIF(
                    for: stagedInputURL,
                    resolution: outputSettings.resolution
                ) {
                    if try await attemptSinglePassAnimatedGIFConversion(
                        ffmpegContext: ffmpegContext,
                        inputURL: inputURL,
                        stagedInputURL: stagedInputURL,
                        outputURL: outputURL,
                        outputSettings: outputSettings,
                        resolvedMuxer: resolvedMuxer,
                        onProgress: onProgress
                    ) {
                        return
                    }
                    try? OutputPathUtilities.removeFileIfExists(at: outputURL)
                }
                try await runTwoPassAnimatedGIFConversion(
                    ffmpegContext: ffmpegContext,
                    inputURL: inputURL,
                    stagedInputURL: stagedInputURL,
                    outputURL: outputURL,
                    outputSettings: outputSettings,
                    resolvedMuxer: resolvedMuxer,
                    onProgress: onProgress
                )
                return
            }

            var args: [String] = [
                "-y",
                "-hide_banner",
                "-loglevel", "error"
            ]
            args.append(contentsOf: FFmpegExecutionBudget.filterThreadArguments)
            args.append(contentsOf: FFmpegExecutionBudget.threadArguments)
            args.append(contentsOf: ["-i", stagedInputURL.path(percentEncoded: false)])
            args.append(contentsOf: FFmpegExecutionBudget.threadArguments)

            let needsEvenDimensions = ["public.heic", "public.heif", "public.avif"].contains(formatID)
            let needsWhiteAlphaFlatten =
                outputSettings.sourceHasAlpha &&
                ["public.jpeg", "com.microsoft.bmp", "public.avif", "public.heic", "public.heif"].contains(formatID)

            if usesGIFPalette {
                var filterParts: [String] = ["trim=end_frame=1"]
                if let resolution = outputSettings.resolution {
                    filterParts.append(
                        ImageConversionCoreSupport.ffmpegPortraitAwareScaleFilter(
                            resolution: resolution,
                            needsEvenDimensions: false
                        )
                    )
                }
                let baseFilter = filterParts.joined(separator: ",")
                let paletteFilter = "[0:v]\(baseFilter),split[v0][v1];[v0]palettegen=stats_mode=full[p];[v1][p]paletteuse=dither=sierra2_4a"
                args.append(contentsOf: ["-filter_complex", paletteFilter])
            } else if needsWhiteAlphaFlatten {
                var postScale = ""
                if let resolution = outputSettings.resolution {
                    postScale = "," + ImageConversionCoreSupport.ffmpegPortraitAwareScaleFilter(
                        resolution: resolution,
                        needsEvenDimensions: needsEvenDimensions
                    )
                } else if needsEvenDimensions {
                    postScale = ",scale=w='max(2,trunc(iw/2)*2)':h='max(2,trunc(ih/2)*2)'"
                }
                let flattenGraph = "[0:v]format=rgba,split[fg][bg];[bg]drawbox=x=0:y=0:w=iw:h=ih:color=white@1:t=fill,format=rgb24[w];[w][fg]overlay=shortest=1:format=rgb,format=rgb24\(postScale)"
                args.append(contentsOf: ["-filter_complex", flattenGraph])
            } else if let resolution = outputSettings.resolution {
                let scaleFilter = ImageConversionCoreSupport.ffmpegPortraitAwareScaleFilter(
                    resolution: resolution,
                    needsEvenDimensions: needsEvenDimensions
                )
                args.append(contentsOf: ["-vf", scaleFilter])
            } else if needsEvenDimensions {
                args.append(contentsOf: ["-vf", "scale=w='max(2,trunc(iw/2)*2)':h='max(2,trunc(ih/2)*2)'"])
            }

            if !shouldPreserveAnimation {
                args.append(contentsOf: ["-frames:v", "1"])
            }

            if let selectedCodec, !usesGIFPalette {
                args.append(contentsOf: ["-c:v", selectedCodec])
            }
            appendFFmpegFormatArguments(
                &args,
                outputSettings: outputSettings,
                selectedCodec: selectedCodec,
                shouldPreserveAnimation: shouldPreserveAnimation,
                targetDimensions: resolvedOutputDimensions
            )

            if !shouldPreserveAnimation && resolvedMuxer == "image2" {
                args.append(contentsOf: ["-update", "1"])
            }

            if let resolvedMuxer {
                args.append(contentsOf: ["-f", resolvedMuxer])
            }

            args.append(outputURL.path(percentEncoded: false))

            try Task.checkCancellation()
            await reportProgress(0.05, onProgress: onProgress)
            let token = PerformanceSignpost.begin("ImageEncode", message: inputURL.lastPathComponent)
            let result: FFmpegCommandResult
            do {
                result = try await ffmpegContext.runtime.runCommand(
                    arguments: args,
                    outputLineHandler: nil
                )
                PerformanceSignpost.end("ImageEncode", token: token, message: inputURL.lastPathComponent)
            } catch {
                PerformanceSignpost.end("ImageEncode", token: token, message: "failed")
                throw error
            }
            try Task.checkCancellation()

            guard result.terminationStatus == 0 else {
                throw ImageConversionError.ffmpegFailed(result.terminationStatus, result.output)
            }
            try verifyNonEmptyFFmpegImageOutput(at: outputURL)

            await reportProgress(1.0, onProgress: onProgress)
        }
    }

    nonisolated private static func verifyNonEmptyFFmpegImageOutput(at outputURL: URL) throws {
        let path = outputURL.path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: path),
              let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let fileSize = (attributes[.size] as? NSNumber)?.int64Value,
              fileSize > 0 else {
            try? OutputPathUtilities.removeFileIfExists(at: outputURL)
            throw ImageConversionError.encodingFailed
        }
    }

    nonisolated private static func canUseSinglePassAnimatedGIF(
        for inputURL: URL,
        resolution: (width: Int, height: Int)?
    ) -> Bool {
        let options: CFDictionary = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(inputURL as CFURL, options) else {
            return false
        }
        let frameCount = CGImageSourceGetCount(source)
        guard frameCount > 1,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0,
              height > 0 else {
            return false
        }
        let orientation = (props[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value ?? 1
        return ImageConversionCoreSupport.canUseSinglePassAnimatedGIF(
            frameCount: frameCount,
            rawWidth: width,
            rawHeight: height,
            orientation: orientation,
            targetResolution: resolution
        )
    }

    nonisolated private static func attemptSinglePassAnimatedGIFConversion(
        ffmpegContext: FFmpegExecutionContext,
        inputURL: URL,
        stagedInputURL: URL,
        outputURL: URL,
        outputSettings: ImageOutputSettings,
        resolvedMuxer: String?,
        onProgress: @escaping ProgressHandler
    ) async throws -> Bool {
        let scaleFilter: String? = outputSettings.resolution.map { resolution in
            ImageConversionCoreSupport.ffmpegPortraitAwareScaleFilter(
                resolution: resolution,
                needsEvenDimensions: false
            )
        }
        let basePrefix = scaleFilter.map { "[0:v]\($0),split[v0][v1]" } ?? "[0:v]split[v0][v1]"
        let complexFilter = "\(basePrefix);[v0]palettegen=stats_mode=diff[p];[v1][p]paletteuse=dither=sierra2_4a"

        var args = [
            "-y",
            "-hide_banner",
            "-loglevel", "error"
        ]
        args.append(contentsOf: FFmpegExecutionBudget.filterThreadArguments)
        args.append(contentsOf: FFmpegExecutionBudget.threadArguments)
        args.append(contentsOf: [
            "-i", stagedInputURL.path(percentEncoded: false)
        ])
        args.append(contentsOf: FFmpegExecutionBudget.threadArguments)
        args.append(contentsOf: [
            "-filter_complex", complexFilter,
            "-loop", "0"
        ])
        if let resolvedMuxer {
            args.append(contentsOf: ["-f", resolvedMuxer])
        }
        args.append(outputURL.path(percentEncoded: false))

        try Task.checkCancellation()
        await reportProgress(0.05, onProgress: onProgress)
        let token = PerformanceSignpost.begin("ImageEncode", message: inputURL.lastPathComponent)
        do {
            let result = try await ffmpegContext.runtime.runCommand(
                arguments: args,
                outputLineHandler: nil
            )
            try Task.checkCancellation()
            guard result.terminationStatus == 0 else {
                PerformanceSignpost.end("ImageEncode", token: token, message: "1pass-fallback")
                if FFmpegAttemptErrorClassifier.shouldAbortCodecFallbackRetries(errorDescription: result.output) {
                    throw ImageConversionError.ffmpegFailed(result.terminationStatus, result.output)
                }
                return false
            }
            try verifyNonEmptyFFmpegImageOutput(at: outputURL)
            PerformanceSignpost.end("ImageEncode", token: token, message: inputURL.lastPathComponent)
            await reportProgress(1.0, onProgress: onProgress)
            return true
        } catch {
            PerformanceSignpost.end("ImageEncode", token: token, message: "failed")
            throw error
        }
    }

    nonisolated private static func runTwoPassAnimatedGIFConversion(
        ffmpegContext: FFmpegExecutionContext,
        inputURL: URL,
        stagedInputURL: URL,
        outputURL: URL,
        outputSettings: ImageOutputSettings,
        resolvedMuxer: String?,
        onProgress: @escaping ProgressHandler
    ) async throws {
        let paletteURL = OutputPathUtilities.temporaryOutputURL(
            for: inputURL,
            fileExtension: "png"
        )
        defer {
            try? OutputPathUtilities.removeFileIfExists(at: paletteURL)
        }

        let scaleFilter: String? = outputSettings.resolution.map { resolution in
            ImageConversionCoreSupport.ffmpegPortraitAwareScaleFilter(
                resolution: resolution,
                needsEvenDimensions: false
            )
        }

        let paletteFilter = scaleFilter.map { "\($0),palettegen=stats_mode=diff" }
            ?? "palettegen=stats_mode=diff"
        var paletteArgs = [
            "-y",
            "-hide_banner",
            "-loglevel", "error"
        ]
        paletteArgs.append(contentsOf: FFmpegExecutionBudget.filterThreadArguments)
        paletteArgs.append(contentsOf: FFmpegExecutionBudget.threadArguments)
        paletteArgs.append(contentsOf: [
            "-i", stagedInputURL.path(percentEncoded: false)
        ])
        paletteArgs.append(contentsOf: FFmpegExecutionBudget.threadArguments)
        paletteArgs.append(contentsOf: [
            "-vf", paletteFilter,
            "-frames:v", "1",
            "-update", "1",
            "-f", "image2",
            paletteURL.path(percentEncoded: false)
        ])

        let complexFilter = scaleFilter.map {
            "[0:v]\($0)[v];[v][1:v]paletteuse=dither=sierra2_4a"
        } ?? "[0:v][1:v]paletteuse=dither=sierra2_4a"
        var encodeArgs = [
            "-y",
            "-hide_banner",
            "-loglevel", "error"
        ]
        encodeArgs.append(contentsOf: FFmpegExecutionBudget.filterThreadArguments)
        encodeArgs.append(contentsOf: FFmpegExecutionBudget.threadArguments)
        encodeArgs.append(contentsOf: [
            "-i", stagedInputURL.path(percentEncoded: false),
            "-i", paletteURL.path(percentEncoded: false)
        ])
        encodeArgs.append(contentsOf: FFmpegExecutionBudget.threadArguments)
        encodeArgs.append(contentsOf: [
            "-filter_complex", complexFilter,
            "-loop", "0"
        ])
        if let resolvedMuxer {
            encodeArgs.append(contentsOf: ["-f", resolvedMuxer])
        }
        encodeArgs.append(outputURL.path(percentEncoded: false))

        try Task.checkCancellation()
        await reportProgress(0.05, onProgress: onProgress)
        let token = PerformanceSignpost.begin("ImageEncode", message: inputURL.lastPathComponent)
        do {
            let paletteResult = try await ffmpegContext.runtime.runCommand(
                arguments: paletteArgs,
                outputLineHandler: nil
            )
            try Task.checkCancellation()
            guard paletteResult.terminationStatus == 0 else {
                throw ImageConversionError.ffmpegFailed(paletteResult.terminationStatus, paletteResult.output)
            }

            await reportProgress(0.5, onProgress: onProgress)

            let encodeResult = try await ffmpegContext.runtime.runCommand(
                arguments: encodeArgs,
                outputLineHandler: nil
            )
            try Task.checkCancellation()
            guard encodeResult.terminationStatus == 0 else {
                throw ImageConversionError.ffmpegFailed(encodeResult.terminationStatus, encodeResult.output)
            }
            try verifyNonEmptyFFmpegImageOutput(at: outputURL)

            PerformanceSignpost.end("ImageEncode", token: token, message: inputURL.lastPathComponent)
            await reportProgress(1.0, onProgress: onProgress)
        } catch {
            PerformanceSignpost.end("ImageEncode", token: token, message: "failed")
            throw error
        }
    }

    nonisolated private static func resolveImageMuxer(
        for format: ImageFormatOption,
        availableMuxers: Set<String>
    ) -> String? {
        if let preferred = format.preferredFFmpegMuxer, availableMuxers.contains(preferred) {
            return preferred
        }
        return format.ffmpegRequiredMuxers.first(where: { availableMuxers.contains($0) })
    }

    nonisolated private static func readImageDimensionsAndOrientationWithImageIO(
        _ url: URL
    ) -> (width: Int, height: Int, orientation: UInt32)? {
        let options: CFDictionary = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0,
              height > 0 else {
            return nil
        }
        let orientation = (props[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value ?? 1
        return (width, height, orientation)
    }

    nonisolated static func makeFFmpegExecutionContext(
        using runtimeProvider: any FFmpegRuntimeProviding = DefaultFFmpegRuntimeProvider()
    ) -> FFmpegExecutionContext? {
        FFmpegExecutionContextSupport.makeContext(
            using: runtimeProvider,
            inspect: { try inspectFFmpeg(using: $0) }
        )
    }
}
