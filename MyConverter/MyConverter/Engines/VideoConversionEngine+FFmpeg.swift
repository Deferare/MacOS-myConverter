import AVFoundation
import Foundation

extension VideoConversionEngine {
    nonisolated static func isFFmpegAvailable(
        using runtimeProvider: any FFmpegRuntimeProviding = DefaultFFmpegRuntimeProvider()
    ) -> Bool {
        ffmpegRuntime(using: runtimeProvider) != nil
    }

    @concurrent static func convertAudio(
        inputURL: URL,
        outputURL: URL,
        outputSettings: AudioOutputSettings,
        inputDurationSeconds: Double?,
        ffmpegContext: FFmpegExecutionContext? = nil,
        runtimeProvider: any FFmpegRuntimeProviding = DefaultFFmpegRuntimeProvider(),
        onProgress: @escaping ProgressHandler
    ) async throws -> URL {
        try ensureDistinctInputAndOutput(inputURL: inputURL, outputURL: outputURL)
        try OutputPathUtilities.removeFileIfExists(at: outputURL)

        #if os(iOS)
        var nativeAudioError: Error?
        do {
            if let nativeConverted = try await attemptIOSNativeAudioTranscode(
                inputURL: inputURL,
                outputURL: outputURL,
                outputSettings: outputSettings,
                inputDurationSeconds: inputDurationSeconds,
                onProgress: onProgress
            ) {
                return nativeConverted
            }
        } catch {
            try? OutputPathUtilities.removeFileIfExists(at: outputURL)
            try rethrowIfExportCancelled(error)
            if OutputPathUtilities.isNonRetryableStorageOrPermissionError(error)
                || !shouldFallbackToFFmpeg(after: error) {
                throw error
            }
            nativeAudioError = error
        }
        #endif

        guard let ffmpegContext = ffmpegContext ?? makeFFmpegExecutionContext(using: runtimeProvider) else {
            #if os(iOS)
            if let nativeAudioError {
                throw nativeAudioError
            }
            #endif
            throw ConversionError.ffmpegUnavailable
        }

        guard isFFmpegAudioFormatSupported(
            outputSettings.containerFormat,
            introspection: ffmpegContext.introspection
        ) else {
            throw ConversionError.ffmpegFailed(-1, "Selected audio container is not supported by this ffmpeg build.")
        }

        try await convertAudioWithFFmpeg(
            introspection: ffmpegContext.introspection,
            runtime: ffmpegContext.runtime,
            inputURL: inputURL,
            outputURL: outputURL,
            outputSettings: outputSettings,
            inputDurationSeconds: inputDurationSeconds,
            onProgress: onProgress
        )
        return outputURL
    }

    nonisolated static func attemptFFmpegConversionOrThrowUnavailable(
        inputURL: URL,
        outputURL: URL,
        outputSettings: VideoOutputSettings,
        inputDurationSeconds: Double?,
        ffmpegContext: FFmpegExecutionContext? = nil,
        stagedInputLease: FFmpegStagingSupport.StagedInputLease? = nil,
        onProgress: @escaping ProgressHandler
    ) async throws -> URL {
        if let converted = try await attemptFFmpegConversion(
            inputURL: inputURL,
            outputURL: outputURL,
            outputSettings: outputSettings,
            inputDurationSeconds: inputDurationSeconds,
            ffmpegContext: ffmpegContext,
            stagedInputLease: stagedInputLease,
            onProgress: onProgress
        ) {
            return converted
        }
        throw ConversionError.ffmpegUnavailable
    }

    nonisolated static func attemptFFmpegConversion(
        inputURL: URL,
        outputURL: URL,
        outputSettings: VideoOutputSettings,
        inputDurationSeconds: Double?,
        ffmpegContext: FFmpegExecutionContext? = nil,
        runtimeProvider: any FFmpegRuntimeProviding = DefaultFFmpegRuntimeProvider(),
        stagedInputLease: FFmpegStagingSupport.StagedInputLease? = nil,
        onProgress: @escaping ProgressHandler
    ) async throws -> URL? {
        let didConvert = try await convertWithFFmpegIfAvailable(
            inputURL: inputURL,
            outputURL: outputURL,
            outputSettings: outputSettings,
            inputDurationSeconds: inputDurationSeconds,
            ffmpegContext: ffmpegContext,
            runtimeProvider: runtimeProvider,
            stagedInputLease: stagedInputLease,
            onProgress: onProgress
        )
        return didConvert ? outputURL : nil
    }

    nonisolated static func makeFFmpegExecutionContext(
        using runtimeProvider: any FFmpegRuntimeProviding = DefaultFFmpegRuntimeProvider()
    ) -> FFmpegExecutionContext? {
        FFmpegExecutionContextSupport.makeContext(
            using: runtimeProvider,
            inspect: { try inspectFFmpeg(using: $0) }
        )
    }

    nonisolated static func ffmpegCanReadMappedStream(
        runtime: any FFmpegRuntime,
        inputURL: URL,
        stagedInputLease: FFmpegStagingSupport.StagedInputLease? = nil,
        mapSpecifier: String,
        frameArguments: [String]
    ) async -> Bool {
        guard !Task.isCancelled else { return false }

        let probeArguments = [
            "-map", mapSpecifier
        ] + frameArguments + [
            "-f", "null",
            "-"
        ]

        let runProbe: (URL) async -> Bool = { stagedInputURL in
            guard let result = try? await runtime.runCommand(
                arguments: [
                    "-hide_banner",
                    "-loglevel", "error",
                    "-i", stagedInputURL.path(percentEncoded: false)
                ] + probeArguments,
                outputLineHandler: nil
            ) else {
                return false
            }

            if result.terminationStatus == 0 {
                return true
            }

            #if os(iOS)
            // Bundled FFmpeg-iOS lacks libdav1d, so decoding an AV1 frame fails even when the stream
            // is readable for lossless stream copy; confirm stream presence via `-c copy`.
            if mapSpecifier.lowercased().contains(":v") {
                let copyResult = try? await runtime.runCommand(
                    arguments: [
                        "-hide_banner",
                        "-loglevel", "error",
                        "-i", stagedInputURL.path(percentEncoded: false),
                        "-map", mapSpecifier,
                        "-c", "copy"
                    ] + frameArguments + [
                        "-f", "null",
                        "-"
                    ],
                    outputLineHandler: nil
                )
                return copyResult?.terminationStatus == 0
            }
            #endif

            return false
        }

        if let stagedInputLease {
            return await runProbe(stagedInputLease.stagedURL)
        }

        return (try? await FFmpegStagingSupport.withStagedInput(
            for: inputURL,
            makeError: { code, message in
                ConversionError.ffmpegFailed(code, message)
            },
            operation: runProbe
        )) ?? false
    }
}

// MARK: - FFmpegAttemptSupport

extension VideoConversionEngine {
    nonisolated static func withStagedFFmpegInput<T>(
        for inputURL: URL,
        stagedInputLease: FFmpegStagingSupport.StagedInputLease? = nil,
        operation: (URL) async throws -> T
    ) async throws -> T {
        if let stagedInputLease {
            return try await operation(stagedInputLease.stagedURL)
        }

        return try await FFmpegStagingSupport.withStagedInput(
            for: inputURL,
            makeError: { code, message in
                ConversionError.ffmpegFailed(code, message)
            },
            operation: operation
        )
    }

    nonisolated static func performFFmpegAttempts(
        codecPairs: [(video: String?, audio: String?)],
        outputURL: URL,
        operation: (String?, String?) async throws -> Void,
        fallbackErrorMessage: String
    ) async throws {
        var lastError: Error?
        for codecPair in codecPairs {
            if let error = try await attemptFFmpegOperation(
                outputURL: outputURL,
                operation: {
                    try await operation(codecPair.video, codecPair.audio)
                }
            ) {
                lastError = error
                if case let ConversionError.ffmpegFailed(_, detail) = error,
                   FFmpegAttemptErrorClassifier.shouldAbortCodecFallbackRetries(errorDescription: detail) {
                    throw error
                }
                continue
            }

            return
        }

        throw lastError ?? ConversionError.ffmpegFailed(-1, fallbackErrorMessage)
    }

    nonisolated static func attemptFFmpegOperation(
        outputURL: URL,
        operation: () async throws -> Void
    ) async throws -> Error? {
        try Task.checkCancellation()

        do {
            try await operation()
            return nil
        } catch {
            try? OutputPathUtilities.removeFileIfExists(at: outputURL)
            try rethrowIfExportCancelled(error)
            return error
        }
    }
}

// MARK: - FallbackDecision

extension VideoConversionEngine {
    nonisolated static func shouldFallbackToFFmpeg(after error: Error) -> Bool {
        if let conversionError = error as? ConversionError {
            switch conversionError {
            case .drmProtected,
                    .invalidCustomVideoBitRate,
                    .exportCancelled,
                    .ffmpegUnavailable,
                    .ffmpegFailed,
                    .outputSaveFailed,
                    .noTracksFound,
                    .noVideoTrackFound:
                return false
            case let .exportFailed(underlying, _):
                if let underlying {
                    if OutputPathUtilities.isNonRetryableStorageOrPermissionError(underlying) {
                        return false
                    }
                    let nsError = underlying as NSError
                    if nsError.domain == AVFoundationErrorDomain {
                        switch nsError.code {
                        case AVError.Code.contentIsProtected.rawValue,
                             AVError.Code.contentIsNotAuthorized.rawValue,
                             AVError.Code.applicationIsNotAuthorized.rawValue:
                            return false
                        default:
                            break
                        }
                    }
                }
                return true
            default:
                return true
            }
        }

        if isUnsupportedMediaFormatError(error) {
            return true
        }

        let nsError = error as NSError
        if nsError.domain == AVFoundationErrorDomain || nsError.domain == NSOSStatusErrorDomain {
            return true
        }

        if error is AVError {
            return true
        }

        return false
    }

    nonisolated static func isUnsupportedMediaFormatError(_ error: Error) -> Bool {
        if let conversionError = error as? ConversionError {
            if case let .exportFailed(underlying: underlying, _) = conversionError {
                if let underlying {
                    return isUnsupportedMediaFormatError(underlying)
                }
            }
            if case .unreadableAsset = conversionError {
                return true
            }
            if case .ffmpegFailed = conversionError {
                return false
            }
            return false
        }

        if let avError = error as? AVError {
            return avError.code == .fileFormatNotRecognized ||
                avError.code == .decoderNotFound
        }

        let nsError = error as NSError
        if nsError.domain == AVFoundationErrorDomain {
            if nsError.code == -11828 ||
                nsError.code == AVError.fileFormatNotRecognized.rawValue ||
                nsError.code == AVError.decoderNotFound.rawValue {
                return true
            }

            if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error,
               isUnsupportedMediaFormatError(underlying) {
                return true
            }

            if let dependencies = nsError.userInfo["AVErrorFailedDependenciesKey"] as? [Any],
               dependencies.contains(where: { item in
                guard let depError = item as? Error else { return false }
                return isUnsupportedMediaFormatError(depError)
            }) {
                return true
            }
        }

        if nsError.domain == NSOSStatusErrorDomain && (nsError.code == -12847 || nsError.code == -12894) {
            return true
        }

        return false
    }
}

// MARK: - OutputSettings

struct VideoOutputSettings: Sendable {
    let containerFormat: VideoFormatOption
    let videoCodecCandidates: [String]
    let prefersStreamCopy: Bool
    let useHEVCTag: Bool
    let resolution: (width: Int, height: Int)?
    let frameRate: Int?
    let gifPlaybackSpeed: Double?
    let videoQuality: VideoQualityPreset
    let videoBitRateKbps: Int?
    let audioCodecCandidates: [String]
    let audioChannels: Int?
    let sampleRate: Int?
    let audioBitRateKbps: Int?

    nonisolated init(
        containerFormat: VideoFormatOption,
        videoCodecCandidates: [String],
        prefersStreamCopy: Bool = false,
        useHEVCTag: Bool,
        resolution: (width: Int, height: Int)?,
        frameRate: Int?,
        gifPlaybackSpeed: Double?,
        videoQuality: VideoQualityPreset = .best,
        videoBitRateKbps: Int?,
        audioCodecCandidates: [String],
        audioChannels: Int?,
        sampleRate: Int?,
        audioBitRateKbps: Int?
    ) {
        self.containerFormat = containerFormat
        self.videoCodecCandidates = videoCodecCandidates
        self.prefersStreamCopy = prefersStreamCopy
        self.useHEVCTag = useHEVCTag
        self.resolution = resolution
        self.frameRate = frameRate
        self.gifPlaybackSpeed = gifPlaybackSpeed
        self.videoQuality = videoQuality
        self.videoBitRateKbps = videoBitRateKbps
        self.audioCodecCandidates = audioCodecCandidates
        self.audioChannels = audioChannels
        self.sampleRate = sampleRate
        self.audioBitRateKbps = audioBitRateKbps
    }

    nonisolated var allowsAutoVideoStreamCopy: Bool {
        prefersStreamCopy
            || (videoCodecCandidates.isEmpty
                && resolution == nil
                && frameRate == nil
                && videoBitRateKbps == nil
                && (videoQuality == .best || videoQuality == .high)
                && !containerFormat.usesGIFPalettePipeline)
    }

    nonisolated var isPureAutoSettings: Bool {
        videoCodecCandidates.isEmpty
            && resolution == nil
            && frameRate == nil
            && videoBitRateKbps == nil
            && (videoQuality == .best || videoQuality == .high)
            && audioCodecCandidates.isEmpty
            && audioChannels == nil
            && sampleRate == nil
            && audioBitRateKbps == nil
    }
}

struct VideoSourceCapabilities: Sendable {
    let availableOutputFormats: [VideoFormatOption]
    let warningMessage: String?
    let errorMessage: String?
}

struct AudioOutputSettings: Sendable {
    let containerFormat: AudioFormatOption
    let audioCodecCandidates: [String]
    let prefersStreamCopy: Bool
    let audioChannels: Int?
    let sampleRate: Int?
    let audioBitRateKbps: Int?

    nonisolated init(
        containerFormat: AudioFormatOption,
        audioCodecCandidates: [String],
        prefersStreamCopy: Bool = false,
        audioChannels: Int?,
        sampleRate: Int?,
        audioBitRateKbps: Int?
    ) {
        self.containerFormat = containerFormat
        self.audioCodecCandidates = audioCodecCandidates
        self.prefersStreamCopy = prefersStreamCopy
        self.audioChannels = audioChannels
        self.sampleRate = sampleRate
        self.audioBitRateKbps = audioBitRateKbps
    }
}

struct AudioSourceCapabilities: Sendable {
    let availableOutputFormats: [AudioFormatOption]
    let warningMessage: String?
    let errorMessage: String?
}
