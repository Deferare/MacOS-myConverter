import Foundation
import ImageIO
import Synchronization

extension ImageConversionEngine {
    // Dedicated concurrent user-initiated queue keeps blocking ImageIO / vImage work off
    // Swift Concurrency's cooperative thread pool while saturating all P-cores.
    nonisolated private static let imageIOWorkQueue = DispatchQueue(
        label: "myconverter.image.imageio.work",
        qos: .userInitiated,
        attributes: .concurrent
    )

    nonisolated private static func convertUsingImageIOOffCooperativePool(
        inputURL: URL,
        outputURL: URL,
        outputSettings: ImageOutputSettings
    ) async throws -> URL {
        try Task.checkCancellation()
        let cancellationState = Mutex(false)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                imageIOWorkQueue.async {
                    do {
                        if cancellationState.withLock({ $0 }) {
                            throw CancellationError()
                        }
                        let result = try convertSyncUsingImageIO(
                            inputURL: inputURL,
                            outputURL: outputURL,
                            outputSettings: outputSettings,
                            isCancelled: { cancellationState.withLock { $0 } }
                        )
                        continuation.resume(returning: result)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            cancellationState.withLock { $0 = true }
        }
    }

    nonisolated private static func canPassthroughSourceImage(
        inputURL: URL,
        outputSettings: ImageOutputSettings
    ) -> Bool {
        guard outputSettings.resolution == nil else { return false }
        guard !outputSettings.containerFormat.supportsPNGCompressionLevel else { return false }
        if outputSettings.containerFormat.supportsCompressionQuality {
            guard (outputSettings.compressionQuality ?? 0) >= 0.999 else { return false }
        }
        if outputSettings.sourceIsAnimated
            && (!outputSettings.preserveAnimation || !outputSettings.containerFormat.supportsAnimation) {
            return false
        }

        let targetFormatID = outputSettings.containerFormat.normalizedID
        let sourceOptions: CFDictionary = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(inputURL as CFURL, sourceOptions),
              CGImageSourceGetCount(source) > 0,
              let sourceType = (CGImageSourceGetType(source) as String?)?.lowercased() else {
            return false
        }

        if targetFormatID == "public.apng" {
            return sourceType == "public.png" && outputSettings.sourceIsAnimated
        }
        return sourceType == targetFormatID
    }

    nonisolated private static func runOnImageIOWorkQueue<T: Sendable>(
        _ operation: @escaping @Sendable () throws -> T
    ) async throws -> T {
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { continuation in
            imageIOWorkQueue.async {
                do {
                    continuation.resume(returning: try operation())
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    @concurrent static func convert(
        inputURL: URL,
        outputURL: URL,
        outputSettings: ImageOutputSettings,
        ffmpegContext: FFmpegExecutionContext? = nil,
        onProgress: @escaping ProgressHandler
    ) async throws -> URL {
        try Task.checkCancellation()
        let resolvedInput = inputURL.resolvingSymlinksInPath().standardizedFileURL
        let resolvedOutput = outputURL.resolvingSymlinksInPath().standardizedFileURL
        if resolvedInput == resolvedOutput {
            throw ImageConversionError.encodingFailed
        }

        try await runOnImageIOWorkQueue {
            try OutputPathUtilities.removeFileIfExists(at: outputURL)
        }

        let canPassthrough = try await runOnImageIOWorkQueue {
            canPassthroughSourceImage(inputURL: resolvedInput, outputSettings: outputSettings)
        }
        if canPassthrough {
            try Task.checkCancellation()
            await onProgress(0)
            do {
                try await runOnImageIOWorkQueue {
                    try FileManager.default.copyItem(at: resolvedInput, to: outputURL)
                }
                try Task.checkCancellation()
            } catch is CancellationError {
                try? OutputPathUtilities.removeFileIfExists(at: outputURL)
                throw CancellationError()
            } catch {
                try? OutputPathUtilities.removeFileIfExists(at: outputURL)
                throw OutputPathUtilities.SaveOutputError.outputSaveFailed(
                    path: outputURL.path(percentEncoded: false),
                    message: error.localizedDescription
                )
            }
            await onProgress(1)
            return outputURL
        }

        let requiresAnimatedOutput =
            outputSettings.sourceIsAnimated &&
            outputSettings.preserveAnimation &&
            outputSettings.containerFormat.supportsAnimation
        let imageIOCanEncode = canEncodeWithImageIO(outputSettings.containerFormat)
        let imageIOCanRead: Bool
        if !requiresAnimatedOutput && imageIOCanEncode {
            imageIOCanRead = try await runOnImageIOWorkQueue {
                canReadWithImageIO(inputURL)
            }
        } else {
            imageIOCanRead = false
        }

        // Prefer ImageIO for static images when both decode and encode are natively supported
        // to preserve EXIF metadata, Display P3 / ICC color profiles, orientation, and HDR bit depth.
        if !requiresAnimatedOutput && imageIOCanEncode && imageIOCanRead {
            do {
                await onProgress(0)
                let result = try await convertUsingImageIOOffCooperativePool(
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
                if OutputPathUtilities.isNonRetryableStorageOrPermissionError(error) {
                    throw error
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
