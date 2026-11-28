import Foundation

extension VideoConversionEngine {
    nonisolated static func runFFmpeg(
        runtime: any FFmpegRuntime,
        inputURL: URL,
        outputURL: URL,
        outputSettings: VideoOutputSettings,
        videoCodec: String?,
        audioCodec: String?,
        availableMuxers: Set<String>? = nil,
        inputDurationSeconds: Double?,
        onProgress: @escaping ProgressHandler
    ) async throws {
        if outputSettings.containerFormat.usesGIFPalettePipeline {
            try await runTwoPassGIF(
                runtime: runtime,
                inputURL: inputURL,
                outputURL: outputURL,
                outputSettings: outputSettings,
                videoCodec: videoCodec,
                audioCodec: audioCodec,
                inputDurationSeconds: inputDurationSeconds,
                onProgress: onProgress
            )
            return
        }

        let args = FFmpegArgumentBuilder.makeVideoArguments(
            inputURL: inputURL,
            outputURL: outputURL,
            settings: outputSettings,
            videoCodec: videoCodec,
            audioCodec: audioCodec,
            availableMuxers: availableMuxers
        )

        let result = try await runFFmpegCommandWithProgress(
            runtime: runtime,
            arguments: args,
            inputDurationSeconds: inputDurationSeconds,
            playbackSpeedMultiplier: nil,
            onProgress: onProgress
        )

        guard result.terminationStatus == 0 else {
            let videoCodecLabel = videoCodec ?? "auto"
            let audioCodecLabel = audioCodec ?? "auto"
            throw ConversionError.ffmpegFailed(
                result.terminationStatus,
                "[v:\(videoCodecLabel) a:\(audioCodecLabel)] \(result.output)"
            )
        }

        await onProgress(1)
    }

    nonisolated private static func runTwoPassGIF(
        runtime: any FFmpegRuntime,
        inputURL: URL,
        outputURL: URL,
        outputSettings: VideoOutputSettings,
        videoCodec: String?,
        audioCodec: String?,
        inputDurationSeconds: Double?,
        onProgress: @escaping ProgressHandler
    ) async throws {
        let paletteURL = OutputPathUtilities.temporaryOutputURL(
            for: inputURL,
            fileExtension: "png"
        )
        defer {
            try? OutputPathUtilities.removeFileIfExists(at: paletteURL)
        }

        let playbackSpeed = outputSettings.gifPlaybackSpeed
        let videoCodecLabel = videoCodec ?? "auto"
        let audioCodecLabel = audioCodec ?? "auto"

        let paletteArgs = FFmpegArgumentBuilder.makeGIFPaletteGenerationArguments(
            inputURL: inputURL,
            paletteURL: paletteURL,
            settings: outputSettings
        )
        let paletteResult = try await runFFmpegCommandWithProgress(
            runtime: runtime,
            arguments: paletteArgs,
            inputDurationSeconds: inputDurationSeconds,
            playbackSpeedMultiplier: playbackSpeed
        ) { progress in
            await onProgress(progress * 0.5)
        }

        guard paletteResult.terminationStatus == 0 else {
            throw ConversionError.ffmpegFailed(
                paletteResult.terminationStatus,
                "[v:\(videoCodecLabel) a:\(audioCodecLabel) gif-pass1] \(paletteResult.output)"
            )
        }

        let encodeArgs = FFmpegArgumentBuilder.makeGIFPaletteUseArguments(
            inputURL: inputURL,
            paletteURL: paletteURL,
            outputURL: outputURL,
            settings: outputSettings
        )
        let encodeResult = try await runFFmpegCommandWithProgress(
            runtime: runtime,
            arguments: encodeArgs,
            inputDurationSeconds: inputDurationSeconds,
            playbackSpeedMultiplier: playbackSpeed
        ) { progress in
            await onProgress(0.5 + (progress * 0.5))
        }

        guard encodeResult.terminationStatus == 0 else {
            throw ConversionError.ffmpegFailed(
                encodeResult.terminationStatus,
                "[v:\(videoCodecLabel) a:\(audioCodecLabel) gif-pass2] \(encodeResult.output)"
            )
        }

        await onProgress(1)
    }

    nonisolated static func runAudioFFmpeg(
        runtime: any FFmpegRuntime,
        inputURL: URL,
        outputURL: URL,
        outputSettings: AudioOutputSettings,
        audioCodec: String?,
        availableMuxers: Set<String>? = nil,
        inputDurationSeconds: Double?,
        onProgress: @escaping ProgressHandler
    ) async throws {
        let attemptsAttachedPicture = FFmpegArgumentBuilder.canMapAttachedPicture(
            for: outputSettings,
            availableMuxers: availableMuxers
        )
        let primaryArgs = FFmpegArgumentBuilder.makeAudioArguments(
            inputURL: inputURL,
            outputURL: outputURL,
            settings: outputSettings,
            audioCodec: audioCodec,
            availableMuxers: availableMuxers,
            includeAttachedPicture: attemptsAttachedPicture
        )

        var result = try await runFFmpegCommandWithProgress(
            runtime: runtime,
            arguments: primaryArgs,
            inputDurationSeconds: inputDurationSeconds,
            onProgress: onProgress
        )

        if result.terminationStatus != 0 && attemptsAttachedPicture {
            // Retry without attached picture copy if source artwork uses an incompatible image codec.
            try? OutputPathUtilities.removeFileIfExists(at: outputURL)
            let fallbackArgs = FFmpegArgumentBuilder.makeAudioArguments(
                inputURL: inputURL,
                outputURL: outputURL,
                settings: outputSettings,
                audioCodec: audioCodec,
                availableMuxers: availableMuxers,
                includeAttachedPicture: false
            )
            result = try await runFFmpegCommandWithProgress(
                runtime: runtime,
                arguments: fallbackArgs,
                inputDurationSeconds: inputDurationSeconds,
                onProgress: onProgress
            )
        }

        guard result.terminationStatus == 0 else {
            let audioCodecLabel = audioCodec ?? "auto"
            throw ConversionError.ffmpegFailed(
                result.terminationStatus,
                "[a:\(audioCodecLabel)] \(result.output)"
            )
        }

        await onProgress(1)
    }
}
