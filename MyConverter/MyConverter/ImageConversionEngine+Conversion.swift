import Foundation
import ImageIO

extension ImageConversionEngine {
    nonisolated private static func canPassthroughSourceImage(
        inputURL: URL,
        outputSettings: ImageOutputSettings
    ) -> Bool {
        guard outputSettings.resolution == nil else { return false }
        guard !outputSettings.containerFormat.supportsPNGCompressionLevel else { return false }
        if outputSettings.containerFormat.supportsCompressionQuality {
            guard (outputSettings.compressionQuality ?? 0) >= 0.999 else { return false }
        }
        if outputSettings.sourceIsAnimated && !outputSettings.preserveAnimation {
            return false
        }

        let targetFormatID = outputSettings.containerFormat.normalizedID
        let sourceOptions: CFDictionary = [kCGImageSourceShouldCache: false] as CFDictionary
        if let source = CGImageSourceCreateWithURL(inputURL as CFURL, sourceOptions),
           let sourceType = (CGImageSourceGetType(source) as String?)?.lowercased() {
            return sourceType == targetFormatID
        }

        let normalizedSourceExt = inputURL.pathExtension.lowercased()
        let normalizedTargetExt = outputSettings.containerFormat.fileExtension.lowercased()
        if normalizedSourceExt == normalizedTargetExt {
            return true
        }
        if (normalizedSourceExt == "jpeg" && normalizedTargetExt == "jpg")
            || (normalizedSourceExt == "jpg" && normalizedTargetExt == "jpeg")
            || (normalizedSourceExt == "tif" && normalizedTargetExt == "tiff")
            || (normalizedSourceExt == "tiff" && normalizedTargetExt == "tif") {
            return true
        }
        return false
    }

    @concurrent static func convert(
        inputURL: URL,
        outputURL: URL,
        outputSettings: ImageOutputSettings,
        ffmpegContext: FFmpegExecutionContext? = nil,
        onProgress: @escaping ProgressHandler
    ) async throws -> URL {
        let resolvedInput = inputURL.resolvingSymlinksInPath().standardizedFileURL
        let resolvedOutput = outputURL.resolvingSymlinksInPath().standardizedFileURL
        if resolvedInput == resolvedOutput {
            throw ImageConversionError.encodingFailed
        }

        try OutputPathUtilities.removeFileIfExists(at: outputURL)

        if canPassthroughSourceImage(inputURL: inputURL, outputSettings: outputSettings) {
            try Task.checkCancellation()
            await onProgress(0)
            try FileManager.default.copyItem(at: inputURL, to: outputURL)
            await onProgress(1)
            return outputURL
        }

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
                await onProgress(0)
                let result = try convertSyncUsingImageIO(
                    inputURL: inputURL,
                    outputURL: outputURL,
                    outputSettings: outputSettings
                )
                await onProgress(1)
                return result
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
            allowFallbackOnFailure: false,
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

        throw ImageConversionError.unreadableImage
    }
}
