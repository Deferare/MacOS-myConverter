import AVFoundation
import Foundation

extension VideoConversionEngine {
    @concurrent static func convert(
        inputURL: URL,
        outputURL: URL,
        outputSettings: VideoOutputSettings,
        inputDurationSeconds: Double?,
        ffmpegContext: FFmpegExecutionContext? = nil,
        preparedSourceContext: PreparedSourceContext? = nil,
        onProgress: @escaping ProgressHandler
    ) async throws -> URL {
        try ensureDistinctInputAndOutput(inputURL: inputURL, outputURL: outputURL)
        try OutputPathUtilities.removeFileIfExists(at: outputURL)
        let effectiveDurationSeconds = inputDurationSeconds ?? preparedSourceContext?.assetTrackProbe.durationSeconds
        let outputFileType = outputSettings.containerFormat.avFileType

        if outputFileType == nil {
            return try await attemptFFmpegConversionOrThrowUnavailable(
                inputURL: inputURL,
                outputURL: outputURL,
                outputSettings: outputSettings,
                inputDurationSeconds: effectiveDurationSeconds,
                ffmpegContext: ffmpegContext,
                stagedInputLease: preparedSourceContext?.stagedInputLease,
                onProgress: onProgress
            )
        }

        if let converted = try await attemptFFmpegConversion(
            inputURL: inputURL,
            outputURL: outputURL,
            outputSettings: outputSettings,
            inputDurationSeconds: effectiveDurationSeconds,
            ffmpegContext: ffmpegContext,
            stagedInputLease: preparedSourceContext?.stagedInputLease,
            onProgress: onProgress
        ) {
            return converted
        }

        // FFmpeg was either unavailable or did not support this container format; fall back to AVFoundation.
        let ffmpegMissing = ffmpegContext == nil && !isFFmpegAvailable()
        let asset = AVURLAsset(url: inputURL)
        if let preparedSourceContext {
            guard preparedSourceContext.assetTrackProbe.isReadable else {
                throw ffmpegMissing
                    ? ConversionError.ffmpegUnavailable
                    : ConversionError.unsupportedOutputType(outputSettings.containerFormat)
            }
        } else {
            do {
                try await ensureAssetReadable(asset)
            } catch {
                if isUnsupportedMediaFormatError(error) {
                    throw ffmpegMissing
                        ? ConversionError.ffmpegUnavailable
                        : ConversionError.unsupportedOutputType(outputSettings.containerFormat)
                }
                throw error
            }
        }

        guard let outputFileType else {
            throw ConversionError.unsupportedOutputType(outputSettings.containerFormat)
        }

        let candidatePresets: [String]
        if let preparedCandidatePresets = preparedSourceContext?.candidatePresets {
            candidatePresets = preparedCandidatePresets
        } else {
            candidatePresets = await compatibleExportPresets(
                for: asset,
                preferredPresets: preferredExportPresets,
                outputFileType: outputFileType
            )
        }

        guard !candidatePresets.isEmpty else {
            throw ffmpegMissing
                ? ConversionError.ffmpegUnavailable
                : ConversionError.unsupportedOutputType(outputSettings.containerFormat)
        }

        var lastError: Error?
        for preset in candidatePresets {
            try Task.checkCancellation()
            try OutputPathUtilities.removeFileIfExists(at: outputURL)

            guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
                lastError = ConversionError.cannotCreateExportSession(preset)
                continue
            }

            guard session.supportedFileTypes.contains(outputFileType) else {
                lastError = ConversionError.unsupportedOutputType(outputSettings.containerFormat)
                continue
            }

            session.shouldOptimizeForNetworkUse = true

            do {
                try await export(
                    session,
                    to: outputURL,
                    as: outputFileType,
                    preset: preset,
                    onProgress: onProgress
                )
                if FileManager.default.fileExists(atPath: outputURL.path) {
                    return outputURL
                }
                lastError = ConversionError.exportFailed(
                    underlying: nil,
                    preset: preset
                )
            } catch {
                try? OutputPathUtilities.removeFileIfExists(at: outputURL)
                try rethrowIfExportCancelled(error)
                lastError = error
                if isUnsupportedMediaFormatError(error) {
                    break
                }
            }
        }

        if let lastError, isUnsupportedMediaFormatError(lastError), ffmpegMissing {
            throw ConversionError.ffmpegUnavailable
        }

        throw lastError ?? ConversionError.unsupportedSource
    }
}
