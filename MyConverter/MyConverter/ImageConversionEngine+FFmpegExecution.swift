import Foundation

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

            let selectedCodec = encoderCandidates.first(where: {
                ffmpegContext.introspection.videoEncoders.contains($0)
            })

            if !outputSettings.containerFormat.ffmpegEncoderCandidates.isEmpty &&
                selectedCodec == nil &&
                !outputSettings.containerFormat.allowsFFmpegAutomaticCodec {
                throw ImageConversionError.ffmpegUnsupportedFormat(outputSettings.containerFormat)
            }

            let resolvedMuxer = resolveImageMuxer(
                for: outputSettings.containerFormat,
                availableMuxers: ffmpegContext.introspection.muxers
            )
            if !outputSettings.containerFormat.ffmpegRequiredMuxers.isEmpty && resolvedMuxer == nil {
                throw ImageConversionError.ffmpegUnsupportedFormat(outputSettings.containerFormat)
            }

            var args: [String] = [
                "-y",
                "-hide_banner",
                "-loglevel", "error",
                "-i", stagedInputURL.path
            ]

            let usesGIFPalette = formatID == "com.compuserve.gif"
            let needsEvenDimensions = ["public.heic", "public.avif"].contains(formatID)

            if usesGIFPalette {
                var filterParts: [String] = []
                if let resolution = outputSettings.resolution {
                    filterParts.append("scale=w=\(resolution.width):h=\(resolution.height):force_original_aspect_ratio=decrease:flags=lanczos")
                }
                let baseFilter = filterParts.isEmpty ? "null" : filterParts.joined(separator: ",")
                let paletteFilter = "[0:v]\(baseFilter),split[v0][v1];[v0]palettegen=stats_mode=diff[p];[v1][p]paletteuse=dither=sierra2_4a"
                args.append(contentsOf: ["-filter_complex", paletteFilter])
            } else if let resolution = outputSettings.resolution {
                let scaleFilter = needsEvenDimensions
                    ? "scale=w=\(resolution.width):h=\(resolution.height):force_original_aspect_ratio=decrease:force_divisible_by=2:flags=lanczos"
                    : "scale=w=\(resolution.width):h=\(resolution.height):force_original_aspect_ratio=decrease:flags=lanczos"
                args.append(contentsOf: ["-vf", scaleFilter])
            } else if needsEvenDimensions {
                args.append(contentsOf: ["-vf", "scale=trunc(iw/2)*2:trunc(ih/2)*2"])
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
                shouldPreserveAnimation: shouldPreserveAnimation
            )

            if !shouldPreserveAnimation && resolvedMuxer == "image2" {
                args.append(contentsOf: ["-update", "1"])
            }

            if let resolvedMuxer {
                args.append(contentsOf: ["-f", resolvedMuxer])
            }

            args.append(outputURL.path)

            try Task.checkCancellation()
            reportProgress(0.05, onProgress: onProgress)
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

            reportProgress(1.0, onProgress: onProgress)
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

    nonisolated static func makeFFmpegExecutionContext(
        using runtimeProvider: any FFmpegRuntimeProviding = DefaultFFmpegRuntimeProvider()
    ) -> FFmpegExecutionContext? {
        FFmpegExecutionContextSupport.makeContext(
            using: runtimeProvider,
            inspect: { try inspectFFmpeg(using: $0) }
        )
    }
}
