import Foundation

extension ImageConversionEngine {
    @concurrent static func convert(
        inputURL: URL,
        outputURL: URL,
        outputSettings: ImageOutputSettings,
        ffmpegContext: FFmpegExecutionContext? = nil,
        onProgress: @escaping ProgressHandler
    ) async throws -> URL {
        try OutputPathUtilities.removeFileIfExists(at: outputURL)

        let requiresAnimatedOutput =
            outputSettings.sourceIsAnimated &&
            outputSettings.preserveAnimation &&
            outputSettings.containerFormat.supportsAnimation
        let imageIOCanEncode = canEncodeWithImageIO(outputSettings.containerFormat)
        let imageIOCanRead = canReadWithImageIO(inputURL)

        // Prefer ImageIO for static images when both decode and encode are natively supported
        // to preserve EXIF metadata, Display P3 / ICC color profiles, orientation, and HDR bit depth.
        if !requiresAnimatedOutput && imageIOCanEncode && imageIOCanRead {
            do {
                return try await throwingDetachedTaskValue(priority: .userInitiated) {
                    try convertSyncUsingImageIO(
                        inputURL: inputURL,
                        outputURL: outputURL,
                        outputSettings: outputSettings,
                        onProgress: onProgress
                    )
                }
            } catch is CancellationError {
                try? OutputPathUtilities.removeFileIfExists(at: outputURL)
                throw CancellationError()
            } catch {
                try? OutputPathUtilities.removeFileIfExists(at: outputURL)
                if let ffmpegOutput = try await attemptFFmpegConversion(
                    inputURL: inputURL,
                    outputURL: outputURL,
                    outputSettings: outputSettings,
                    allowFallbackOnFailure: false,
                    ffmpegContext: ffmpegContext,
                    onProgress: onProgress
                ) {
                    return ffmpegOutput
                }
                throw error
            }
        }

        if let ffmpegOutput = try await attemptFFmpegConversion(
            inputURL: inputURL,
            outputURL: outputURL,
            outputSettings: outputSettings,
            allowFallbackOnFailure: !requiresAnimatedOutput && imageIOCanEncode && imageIOCanRead,
            ffmpegContext: ffmpegContext,
            onProgress: onProgress
        ) {
            return ffmpegOutput
        }

        if requiresAnimatedOutput {
            throw ImageConversionError.ffmpegUnavailableForAnimatedOutput
        }

        if !imageIOCanEncode {
            throw ImageConversionError.unsupportedOutputFormat(outputSettings.containerFormat)
        }

        return try await throwingDetachedTaskValue(priority: .userInitiated) {
            try convertSyncUsingImageIO(
                inputURL: inputURL,
                outputURL: outputURL,
                outputSettings: outputSettings,
                onProgress: onProgress
            )
        }
    }
}
