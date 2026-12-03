#if os(iOS)
import AudioToolbox
import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import os
import Synchronization
import VideoToolbox

extension VideoConversionEngine {
    nonisolated private static let iosTranscodeLogger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.deferare.MyConverter",
        category: "VideoConversion"
    )

    nonisolated static func attemptIOSNativeAVAssetTranscode(
        inputURL: URL,
        outputURL: URL,
        outputSettings: VideoOutputSettings,
        inputDurationSeconds: Double?,
        preparedSourceContext: PreparedSourceContext?,
        includeAudio: Bool = true,
        lowMemoryProfile: Bool = false,
        onProgress: @escaping ProgressHandler
    ) async throws -> URL? {
        guard let outputFileType = outputSettings.containerFormat.avFileType,
              !outputSettings.containerFormat.usesGIFPalettePipeline else {
            return nil
        }

        let isPureAutoSettings = outputSettings.isPureAutoSettings

        let asset = AVURLAsset(url: inputURL)
        let tracks: [AVAssetTrack]
        let durationSeconds: Double?
        if let preparedSourceContext {
            if preparedSourceContext.assetTrackProbe.isDRMProtected {
                throw ConversionError.drmProtected
            }
            guard preparedSourceContext.assetTrackProbe.isReadable,
                  preparedSourceContext.assetTrackProbe.hasVideoTrack else {
                return nil
            }
            let loadedSummary: (durationSeconds: Double?, tracks: [AVAssetTrack])
            do {
                loadedSummary = try await loadPlayableAssetSummary(asset)
            } catch ConversionError.drmProtected {
                throw ConversionError.drmProtected
            } catch {
                return nil
            }
            tracks = loadedSummary.tracks
            durationSeconds = inputDurationSeconds ?? loadedSummary.durationSeconds
        } else {
            let loadedSummary: (durationSeconds: Double?, tracks: [AVAssetTrack])
            do {
                loadedSummary = try await loadPlayableAssetSummary(asset)
            } catch ConversionError.drmProtected {
                throw ConversionError.drmProtected
            } catch {
                return nil
            }
            tracks = loadedSummary.tracks
            durationSeconds = inputDurationSeconds ?? loadedSummary.durationSeconds
        }

        guard let videoTrack = tracks.first(where: { $0.mediaType == .video }) else {
            return nil
        }
        let audioTracks = (includeAudio && outputSettings.containerFormat.supportsAudioTrack)
            ? tracks.filter { $0.mediaType == .audio }
            : []

        try Task.checkCancellation()
        try OutputPathUtilities.removeFileIfExists(at: outputURL)

        let (naturalSize, preferredTransform, formatDescriptions, nominalFrameRate, estimatedDataRate, videoTrackTimeRange) = try await videoTrack.load(
            .naturalSize,
            .preferredTransform,
            .formatDescriptions,
            .nominalFrameRate,
            .estimatedDataRate,
            .timeRange
        )
        guard naturalSize.width.isFinite, naturalSize.height.isFinite,
              naturalSize.width > 0, naturalSize.height > 0,
              naturalSize.width <= 65_536, naturalSize.height <= 65_536 else {
            return nil
        }

        // Only defer to FFmpeg lossless stream copy when BOTH the video stream and all audio streams
        // can be remuxed losslessly (or there is no audio). If audio needs transcoding, stay in native
        // AVAssetReader/AVAssetWriter so video passes through bit-for-bit while CoreAudio encodes audio.
        let canStreamCopyVideo = canStreamCopyIOSVideo(formatDescriptions, to: outputFileType)
        var loadedAudioFormatDescriptions: [[CMFormatDescription]] = []
        var loadedAudioTimeRanges: [CMTimeRange?] = []
        var loadedAudioBitRatesBps: [Double?] = []
        loadedAudioFormatDescriptions.reserveCapacity(audioTracks.count)
        loadedAudioTimeRanges.reserveCapacity(audioTracks.count)
        loadedAudioBitRatesBps.reserveCapacity(audioTracks.count)
        for audioTrack in audioTracks {
            if let (descriptions, timeRange, dataRate) = try? await audioTrack.load(.formatDescriptions, .timeRange, .estimatedDataRate) {
                loadedAudioFormatDescriptions.append(descriptions)
                loadedAudioTimeRanges.append(timeRange)
                let rate = Double(dataRate)
                loadedAudioBitRatesBps.append((rate.isFinite && rate > 0) ? rate : nil)
            } else {
                loadedAudioFormatDescriptions.append([])
                loadedAudioTimeRanges.append(nil)
                loadedAudioBitRatesBps.append(nil)
            }
        }
        let allAudioCanPassthrough = loadedAudioFormatDescriptions.allSatisfy {
            canPassthroughIOSAudio(
                outputSettings: outputSettings,
                outputFileType: outputFileType,
                sourceFormatDescriptions: $0
            )
        }
        if isPureAutoSettings && canStreamCopyVideo && allAudioCanPassthrough {
            return nil
        }

        // When video is already compatible with outputFileType and no video transforms are requested,
        // pass the compressed video samples through bit-for-bit while CoreAudio transcodes only audio.
        let usesVideoPassthrough = outputSettings.allowsAutoVideoStreamCopy
            && canStreamCopyVideo
            && !formatDescriptions.isEmpty

        guard canHandleIOSNativeAudioSettings(
            outputSettings,
            outputFileType: outputFileType
        ) else {
            return nil
        }

        let sourceIsHDR = isHDRFormatDescriptions(formatDescriptions)
        let sourceIsTenBit = sourceIsHDR || isTenBitFormatDescriptions(formatDescriptions)
        let sourceHasAlpha = isAlphaFormatDescriptions(formatDescriptions)
        let sourceCodecTier = sourceVideoCodecTier(from: formatDescriptions)
        let sourceExceeds1080p = max(naturalSize.width, naturalSize.height) > 1920

        let resolvedVideoCodecType: AVVideoCodecType?
        let preservesHDR: Bool
        let preservesTenBit: Bool
        let needsHDRToSDRToneMap: Bool
        let targetFPS: Int?
        let effectiveFPS: Double
        let usesVideoComposition: Bool
        let encodedDimensions: (width: Int, height: Int)
        let videoOutputSettings: [String: Any]?

        if usesVideoPassthrough {
            resolvedVideoCodecType = nil
            preservesHDR = false
            preservesTenBit = false
            needsHDRToSDRToneMap = false
            targetFPS = nil
            effectiveFPS = nominalFrameRate > 0 ? Double(nominalFrameRate) : 30.0
            usesVideoComposition = false
            encodedDimensions = (Int(naturalSize.width.rounded()), Int(naturalSize.height.rounded()))
            videoOutputSettings = nil
        } else {
            guard let videoCodecType = resolveIOSNativeVideoCodecType(
                for: outputSettings,
                outputFileType: outputFileType,
                sourceIsTenBitOrHDR: sourceIsTenBit,
                sourceHasAlpha: sourceHasAlpha,
                preferModernHEVC: sourceCodecTier != .h264OrLegacy || sourceExceeds1080p
            ) else {
                return nil
            }

            let isProResCodec = videoCodecType == .proRes422
                || videoCodecType == .proRes422HQ
                || videoCodecType == .proRes422LT
                || videoCodecType == .proRes422Proxy
                || videoCodecType == .proRes4444
            let supportsHDRAndTenBit = videoCodecType == .hevc || isProResCodec
            resolvedVideoCodecType = videoCodecType
            preservesHDR = sourceIsHDR && supportsHDRAndTenBit
            preservesTenBit = sourceIsTenBit && supportsHDRAndTenBit
            needsHDRToSDRToneMap = sourceIsHDR && !preservesHDR
            targetFPS = outputSettings.frameRate.flatMap { $0 > 0 ? $0 : nil }
            let sourceFPS: Double? = nominalFrameRate > 0 ? Double(nominalFrameRate) : nil
            effectiveFPS = targetFPS.map(Double.init) ?? sourceFPS ?? 30.0
            usesVideoComposition = targetFPS != nil || needsHDRToSDRToneMap

            let orientedSize = computeOrientedSize(
                naturalSize: naturalSize,
                preferredTransform: preferredTransform
            )
            let renderBasisSize = usesVideoComposition ? orientedSize : naturalSize
            encodedDimensions = computeEncodedDimensions(
                sourceSize: renderBasisSize,
                targetResolution: outputSettings.resolution
            )

            // On iOS/iPadOS, encoding >4K (e.g. 8K HDR) inside AVAssetWriter shares mediaserverd
            // memory with AVAssetReader's 8K decoder and triggers mediaserverd resets (-11819).
            // Route >4K HEVC/H.264 directly through the in-process VideoToolbox encoder (including
            // FPS change / HDR-to-SDR composition paths) so mediaserverd never crashes and full
            // 8K 10-bit HDR quality is preserved in a single pass.
            let exceeds4K = max(encodedDimensions.width, encodedDimensions.height) > 3840
                || min(encodedDimensions.width, encodedDimensions.height) > 2160
            if exceeds4K,
               (videoCodecType == .hevc || videoCodecType == .h264) {
                return try await runIOSDirectVTTranscode(
                    inputURL: inputURL,
                    outputURL: outputURL,
                    outputFileType: outputFileType,
                    outputSettings: outputSettings,
                    codecType: videoCodecType,
                    inputDurationSeconds: durationSeconds,
                    includeAudio: includeAudio,
                    onProgress: onProgress
                )
            }

            videoOutputSettings = makeIOSVideoWriterSettings(
                codecType: videoCodecType,
                width: encodedDimensions.width,
                height: encodedDimensions.height,
                effectiveFPS: effectiveFPS,
                outputSettings: outputSettings,
                preservesHDR: preservesHDR,
                preservesTenBit: preservesTenBit,
                needsHDRToSDRToneMap: needsHDRToSDRToneMap,
                sourceFormatDescriptions: formatDescriptions,
                sourceWidth: Int(renderBasisSize.width.rounded()),
                sourceHeight: Int(renderBasisSize.height.rounded()),
                sourceFPS: sourceFPS,
                sourceBitRateBps: estimatedDataRate > 0 ? Double(estimatedDataRate) : nil,
                sourceCodecTier: sourceCodecTier,
                lowMemoryProfile: lowMemoryProfile
            )
        }

        struct PreparedAudioTrackConfig {
            let track: AVAssetTrack
            let formatDescriptions: [CMFormatDescription]
            let usesPassthrough: Bool
            let writerConfig: (writerSettings: [String: Any], readerPCMSettings: [String: Any])?
        }

        var preparedAudioTracks: [PreparedAudioTrackConfig] = []
        for index in audioTracks.indices {
            let audioTrack = audioTracks[index]
            let trackFormatDescriptions = loadedAudioFormatDescriptions[index]
            let trackEstimatedBitRateBps = loadedAudioBitRatesBps[index]
            let usesPassthrough = canPassthroughIOSAudio(
                outputSettings: outputSettings,
                outputFileType: outputFileType,
                sourceFormatDescriptions: trackFormatDescriptions
            )
            let writerConfig = usesPassthrough
                ? nil
                : makeIOSAudioWriterSettings(
                    outputSettings: outputSettings,
                    outputFileType: outputFileType,
                    sourceFormatDescriptions: trackFormatDescriptions,
                    sourceEstimatedBitRateBps: trackEstimatedBitRateBps
                )
            preparedAudioTracks.append(PreparedAudioTrackConfig(
                track: audioTrack,
                formatDescriptions: trackFormatDescriptions,
                usesPassthrough: usesPassthrough,
                writerConfig: writerConfig
            ))
        }

        var sessionStartTime = videoTrackTimeRange.start
        if !sessionStartTime.isValid || sessionStartTime.isIndefinite || sessionStartTime < .zero {
            sessionStartTime = .zero
        }
        for audioTimeRange in loadedAudioTimeRanges {
            if let audioStart = audioTimeRange?.start,
               audioStart.isValid, !audioStart.isIndefinite, audioStart >= .zero,
               audioStart < sessionStartTime {
                sessionStartTime = audioStart
            }
        }

        let reader: AVAssetReader
        let writer: AVAssetWriter
        do {
            reader = try AVAssetReader(asset: asset)
            writer = try AVAssetWriter(outputURL: outputURL, fileType: outputFileType)
        } catch {
            return nil
        }
        writer.shouldOptimizeForNetworkUse = outputSettings.containerFormat.supportsFastStart
        let preservedMetadata = await loadPreservedMetadata(from: asset, for: outputFileType)
        if !preservedMetadata.isEmpty {
            writer.metadata = preservedMetadata
        }

        let videoReaderOutput: AVAssetReaderOutput
        let videoWriterInput: AVAssetWriterInput
        if usesVideoPassthrough {
            let trackOutput = AVAssetReaderTrackOutput(
                track: videoTrack,
                outputSettings: nil
            )
            trackOutput.alwaysCopiesSampleData = false
            videoReaderOutput = trackOutput

            videoWriterInput = AVAssetWriterInput(
                mediaType: .video,
                outputSettings: nil,
                sourceFormatHint: formatDescriptions.first
            )
            videoWriterInput.expectsMediaDataInRealTime = false
            videoWriterInput.transform = preferredTransform
        } else {
            let readerPixelFormat: OSType
            if (resolvedVideoCodecType == .proRes4444 || resolvedVideoCodecType == .hevcWithAlpha) && sourceHasAlpha {
                readerPixelFormat = kCVPixelFormatType_32BGRA
            } else if preservesTenBit {
                readerPixelFormat = kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
            } else {
                readerPixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            }
            let readerVideoSettings: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: readerPixelFormat
            ]

            if usesVideoComposition {
                var compositionConfig = AVVideoComposition.Configuration()
                let sourceMinFrameDuration = try? await videoTrack.load(.minFrameDuration)
                compositionConfig.frameDuration = resolvedCompositionFrameDuration(
                    targetFPS: targetFPS,
                    sourceMinFrameDuration: sourceMinFrameDuration,
                    effectiveFPS: effectiveFPS
                )
                compositionConfig.renderSize = CGSize(
                    width: encodedDimensions.width,
                    height: encodedDimensions.height
                )
                if needsHDRToSDRToneMap {
                    compositionConfig.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
                    compositionConfig.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
                    compositionConfig.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
                } else if let sourceColor = resolvedIOSCompositionColorProperties(from: formatDescriptions) {
                    compositionConfig.colorPrimaries = sourceColor.primaries
                    compositionConfig.colorTransferFunction = sourceColor.transfer
                    compositionConfig.colorYCbCrMatrix = sourceColor.matrix
                }

                var layerInstructionConfig = AVVideoCompositionLayerInstruction.Configuration(assetTrack: videoTrack)
                let normalizedTransform = makeNormalizedCompositionTransform(
                    naturalSize: naturalSize,
                    preferredTransform: preferredTransform,
                    targetRenderSize: compositionConfig.renderSize
                )
                layerInstructionConfig.setTransform(normalizedTransform, at: .zero)
                let layerInstruction = AVVideoCompositionLayerInstruction(configuration: layerInstructionConfig)

                var instructionConfig = AVVideoCompositionInstruction.Configuration()
                let fullDuration = await resolvedCompositionDuration(
                    asset: asset,
                    videoTrackTimeRange: videoTrackTimeRange,
                    fallbackDurationSeconds: durationSeconds
                )
                instructionConfig.timeRange = CMTimeRange(start: .zero, duration: fullDuration)
                instructionConfig.layerInstructions = [layerInstruction]
                let instruction = AVVideoCompositionInstruction(configuration: instructionConfig)

                compositionConfig.instructions = [instruction]
                let composition = AVVideoComposition(configuration: compositionConfig)

                let compOutput = AVAssetReaderVideoCompositionOutput(
                    videoTracks: [videoTrack],
                    videoSettings: readerVideoSettings
                )
                compOutput.videoComposition = composition
                compOutput.alwaysCopiesSampleData = false
                videoReaderOutput = compOutput
            } else {
                let trackOutput = AVAssetReaderTrackOutput(
                    track: videoTrack,
                    outputSettings: readerVideoSettings
                )
                trackOutput.alwaysCopiesSampleData = false
                videoReaderOutput = trackOutput
            }

            videoWriterInput = AVAssetWriterInput(
                mediaType: .video,
                outputSettings: videoOutputSettings
            )
            videoWriterInput.expectsMediaDataInRealTime = false
            videoWriterInput.transform = usesVideoComposition ? .identity : preferredTransform
            if nominalFrameRate.isFinite, nominalFrameRate > 0 {
                let clampedFPS = min(nominalFrameRate.rounded(), 10_000)
                videoWriterInput.mediaTimeScale = CMTimeScale(max(600, Int32(clampedFPS) * 100))
            }
        }

        guard reader.canAdd(videoReaderOutput) else { return nil }
        reader.add(videoReaderOutput)
        guard writer.canAdd(videoWriterInput) else { return nil }
        writer.add(videoWriterInput)

        var audioTrackPairs: [(output: AVAssetReaderTrackOutput, input: AVAssetWriterInput)] = []
        for audioConfig in preparedAudioTracks {
            if audioConfig.usesPassthrough {
                // Bit-for-bit audio passthrough preserves original quality, sample rate, and surround channels.
                let aOutput = AVAssetReaderTrackOutput(track: audioConfig.track, outputSettings: nil)
                aOutput.alwaysCopiesSampleData = false
                let aInput = AVAssetWriterInput(
                    mediaType: .audio,
                    outputSettings: nil,
                    sourceFormatHint: audioConfig.formatDescriptions.first
                )
                aInput.expectsMediaDataInRealTime = false

                if reader.canAdd(aOutput) && writer.canAdd(aInput) {
                    reader.add(aOutput)
                    writer.add(aInput)
                    audioTrackPairs.append((aOutput, aInput))
                }
            } else if let audioWriterConfig = audioConfig.writerConfig {
                let aOutput = AVAssetReaderTrackOutput(
                    track: audioConfig.track,
                    outputSettings: audioWriterConfig.readerPCMSettings
                )
                aOutput.alwaysCopiesSampleData = false
                let aInput = AVAssetWriterInput(
                    mediaType: .audio,
                    outputSettings: audioWriterConfig.writerSettings
                )
                aInput.expectsMediaDataInRealTime = false

                if reader.canAdd(aOutput) && writer.canAdd(aInput) {
                    reader.add(aOutput)
                    writer.add(aInput)
                    audioTrackPairs.append((aOutput, aInput))
                }
            }
        }

        try Task.checkCancellation()
        await onProgress(0)
        let videoCodecLabel = resolvedVideoCodecType?.rawValue ?? "passthrough"
        let token = PerformanceSignpost.begin("VideoEncode", message: "AVAssetWriter:\(videoCodecLabel)")

        let (progressStream, progressContinuation) = AsyncStream<Double>.makeStream(
            bufferingPolicy: .bufferingNewest(1)
        )
        let progressConsumer = Task {
            for await value in progressStream {
                if Task.isCancelled { break }
                await onProgress(value)
            }
        }

        let sessionBox = IOSAVTranscodeSessionBox(
            reader: reader,
            writer: writer,
            videoOutput: videoReaderOutput,
            videoInput: videoWriterInput,
            audioTracks: audioTrackPairs,
            sessionStartTime: sessionStartTime,
            durationSeconds: durationSeconds,
            progressContinuation: progressContinuation
        )

        do {
            try await withTaskCancellationHandler {
                try await sessionBox.run()
            } onCancel: {
                sessionBox.cancel()
            }

            progressContinuation.finish()
            await progressConsumer.value
            try verifyNonEmptyIOSOutput(at: outputURL, preset: "AVAssetWriter(\(videoCodecLabel))")
            PerformanceSignpost.end("VideoEncode", token: token, message: "AVAssetWriter")
            await onProgress(1)
            return outputURL
        } catch {
            progressContinuation.finish()
            progressConsumer.cancel()
            await progressConsumer.value
            try? OutputPathUtilities.removeFileIfExists(at: outputURL)
            PerformanceSignpost.end(
                "VideoEncode",
                token: token,
                message: (error is CancellationError || Task.isCancelled) ? "cancelled" : "failed"
            )
            try rethrowIfExportCancelled(error)
            let nsError = error as NSError
            Self.iosTranscodeLogger.error("iOS AVAssetWriter(\(videoCodecLabel, privacy: .public)) failed [\(nsError.domain, privacy: .public):\(nsError.code)]: \(nsError.localizedDescription, privacy: .public)")
            if !lowMemoryProfile,
               !usesVideoPassthrough,
               let codecType = resolvedVideoCodecType,
               (codecType == .hevc || codecType == .h264),
               isMediaServicesResetError(error) {
                Self.iosTranscodeLogger.notice("iOS AVAssetWriter(\(videoCodecLabel, privacy: .public)) hit mediaserverd reset (-11819); retrying with in-process VideoToolbox encoder at full quality")
                try await Task.sleep(for: .milliseconds(1200))
                try Task.checkCancellation()
                return try await runIOSDirectVTTranscode(
                    inputURL: inputURL,
                    outputURL: outputURL,
                    outputFileType: outputFileType,
                    outputSettings: outputSettings,
                    codecType: codecType,
                    inputDurationSeconds: durationSeconds,
                    includeAudio: includeAudio,
                    onProgress: onProgress
                )
            }
            throw ConversionError.exportFailed(underlying: error, preset: "AVAssetWriter(\(videoCodecLabel))")
        }
    }

    nonisolated private static func runIOSDirectVTTranscode(
        inputURL: URL,
        outputURL: URL,
        outputFileType: AVFileType,
        outputSettings: VideoOutputSettings,
        codecType: AVVideoCodecType,
        inputDurationSeconds: Double?,
        includeAudio: Bool,
        onProgress: @escaping ProgressHandler
    ) async throws -> URL {
        try Task.checkCancellation()
        try OutputPathUtilities.removeFileIfExists(at: outputURL)

        let asset = AVURLAsset(url: inputURL)
        let summary = try await loadPlayableAssetSummary(asset)
        guard let videoTrack = summary.tracks.first(where: { $0.mediaType == .video }) else {
            throw ConversionError.noVideoTrackFound
        }
        let durationSeconds = inputDurationSeconds ?? summary.durationSeconds
        let audioTracks = (includeAudio && outputSettings.containerFormat.supportsAudioTrack)
            ? summary.tracks.filter { $0.mediaType == .audio }
            : []

        let (naturalSize, preferredTransform, formatDescriptions, nominalFrameRate, estimatedDataRate, videoTrackTimeRange) = try await videoTrack.load(
            .naturalSize,
            .preferredTransform,
            .formatDescriptions,
            .nominalFrameRate,
            .estimatedDataRate,
            .timeRange
        )
        guard naturalSize.width.isFinite, naturalSize.height.isFinite,
              naturalSize.width > 0, naturalSize.height > 0,
              naturalSize.width <= 65_536, naturalSize.height <= 65_536 else {
            throw ConversionError.unreadableAsset
        }
        let sourceIsHDR = isHDRFormatDescriptions(formatDescriptions)
        let sourceIsTenBit = sourceIsHDR || isTenBitFormatDescriptions(formatDescriptions)
        let preservesHDR = sourceIsHDR && codecType == .hevc
        let preservesTenBit = sourceIsTenBit && codecType == .hevc
        let needsHDRToSDRToneMap = sourceIsHDR && !preservesHDR
        let targetFPS = outputSettings.frameRate.flatMap { $0 > 0 ? $0 : nil }
        let sourceFPS: Double? = nominalFrameRate > 0 ? Double(nominalFrameRate) : nil
        let effectiveFPS = targetFPS.map(Double.init) ?? sourceFPS ?? 30.0
        let orientedSize = computeOrientedSize(naturalSize: naturalSize, preferredTransform: preferredTransform)
        let targetDims = computeEncodedDimensions(sourceSize: orientedSize, targetResolution: outputSettings.resolution)
        let needsScale = outputSettings.resolution != nil
            && (targetDims.width != max(2, (Int(orientedSize.width.rounded()) / 2) * 2)
                || targetDims.height != max(2, (Int(orientedSize.height.rounded()) / 2) * 2))
        let hasOddNaturalDimensions = Int(naturalSize.width.rounded()) % 2 != 0
            || Int(naturalSize.height.rounded()) % 2 != 0
        let usesVideoComposition = targetFPS != nil || needsHDRToSDRToneMap || needsScale || hasOddNaturalDimensions
        let renderBasisSize = usesVideoComposition ? orientedSize : naturalSize
        let encodedDimensions = computeEncodedDimensions(
            sourceSize: renderBasisSize,
            targetResolution: outputSettings.resolution
        )
        let width = encodedDimensions.width
        let height = encodedDimensions.height

        let averageBitRateBps: Int
        if let explicitKbps = outputSettings.videoBitRateKbps, explicitKbps > 0 {
            averageBitRateBps = min(explicitKbps, 2_000_000) * 1000
        } else {
            let kbps = FFmpegVideoEncodingSupport.recommendedIOSHardwareBitRateKbps(
                isHEVC: codecType == .hevc,
                outputWidth: width,
                outputHeight: height,
                outputFPS: effectiveFPS,
                quality: outputSettings.videoQuality,
                preservesHDR: preservesHDR,
                sourceWidth: Int(renderBasisSize.width.rounded()),
                sourceHeight: Int(renderBasisSize.height.rounded()),
                sourceFPS: sourceFPS,
                sourceBitRateBps: estimatedDataRate > 0 ? Double(estimatedDataRate) : nil,
                sourceCodecTier: sourceVideoCodecTier(from: formatDescriptions)
            )
            averageBitRateBps = kbps * 1000
        }

        let colorProps = resolvedIOSWriterColorProperties(
            from: formatDescriptions,
            preservesHDR: preservesHDR,
            needsHDRToSDRToneMap: needsHDRToSDRToneMap
        )
        let videoMediaTimeScale: CMTimeScale? = (nominalFrameRate.isFinite && nominalFrameRate > 0)
            ? CMTimeScale(max(600, Int32(min(nominalFrameRate.rounded(), 10_000)) * 100))
            : nil
        let encoderConfig = IOSDirectVTTranscodeSessionBox.VideoEncoderConfig(
            codecType: codecType == .hevc ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264,
            width: width,
            height: height,
            effectiveFPS: effectiveFPS,
            averageBitRateBps: averageBitRateBps,
            preservesTenBit: preservesTenBit,
            preservesHDR: preservesHDR,
            colorPrimaries: colorProps?[AVVideoColorPrimariesKey] as? String,
            transferFunction: colorProps?[AVVideoTransferFunctionKey] as? String,
            yCbCrMatrix: colorProps?[AVVideoYCbCrMatrixKey] as? String,
            videoTransform: usesVideoComposition ? .identity : preferredTransform,
            videoMediaTimeScale: videoMediaTimeScale
        )

        var sessionStartTime = videoTrackTimeRange.start
        if !sessionStartTime.isValid || sessionStartTime.isIndefinite || sessionStartTime < .zero {
            sessionStartTime = .zero
        }
        var loadedAudioFormatDescriptions: [[CMFormatDescription]] = []
        var loadedAudioBitRatesBps: [Double?] = []
        loadedAudioFormatDescriptions.reserveCapacity(audioTracks.count)
        loadedAudioBitRatesBps.reserveCapacity(audioTracks.count)
        for audioTrack in audioTracks {
            if let (descriptions, audioTimeRange, dataRate) = try? await audioTrack.load(.formatDescriptions, .timeRange, .estimatedDataRate) {
                loadedAudioFormatDescriptions.append(descriptions)
                let rate = Double(dataRate)
                loadedAudioBitRatesBps.append((rate.isFinite && rate > 0) ? rate : nil)
                let audioStart = audioTimeRange.start
                if audioStart.isValid, !audioStart.isIndefinite, audioStart >= .zero,
                   audioStart < sessionStartTime {
                    sessionStartTime = audioStart
                }
            } else {
                loadedAudioFormatDescriptions.append([])
                loadedAudioBitRatesBps.append(nil)
            }
        }

        let reader = try AVAssetReader(asset: asset)
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: outputFileType)
        writer.shouldOptimizeForNetworkUse = outputSettings.containerFormat.supportsFastStart
        let preservedMetadata = await loadPreservedMetadata(from: asset, for: outputFileType)
        if !preservedMetadata.isEmpty {
            writer.metadata = preservedMetadata
        }

        let readerPixelFormat: OSType = preservesTenBit
            ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
            : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        let readerVideoSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: readerPixelFormat
        ]
        let videoReaderOutput: AVAssetReaderOutput
        if usesVideoComposition {
            var compositionConfig = AVVideoComposition.Configuration()
            let sourceMinFrameDuration = try? await videoTrack.load(.minFrameDuration)
            compositionConfig.frameDuration = resolvedCompositionFrameDuration(
                targetFPS: targetFPS,
                sourceMinFrameDuration: sourceMinFrameDuration,
                effectiveFPS: effectiveFPS
            )
            compositionConfig.renderSize = CGSize(width: width, height: height)
            if needsHDRToSDRToneMap {
                compositionConfig.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
                compositionConfig.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
                compositionConfig.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
            } else if let sourceColor = resolvedIOSCompositionColorProperties(from: formatDescriptions) {
                compositionConfig.colorPrimaries = sourceColor.primaries
                compositionConfig.colorTransferFunction = sourceColor.transfer
                compositionConfig.colorYCbCrMatrix = sourceColor.matrix
            }

            var layerInstructionConfig = AVVideoCompositionLayerInstruction.Configuration(assetTrack: videoTrack)
            let normalizedTransform = makeNormalizedCompositionTransform(
                naturalSize: naturalSize,
                preferredTransform: preferredTransform,
                targetRenderSize: compositionConfig.renderSize
            )
            layerInstructionConfig.setTransform(normalizedTransform, at: .zero)
            let layerInstruction = AVVideoCompositionLayerInstruction(configuration: layerInstructionConfig)

            var instructionConfig = AVVideoCompositionInstruction.Configuration()
            let fullDuration = await resolvedCompositionDuration(
                asset: asset,
                videoTrackTimeRange: videoTrackTimeRange,
                fallbackDurationSeconds: durationSeconds
            )
            instructionConfig.timeRange = CMTimeRange(start: .zero, duration: fullDuration)
            instructionConfig.layerInstructions = [layerInstruction]
            let instruction = AVVideoCompositionInstruction(configuration: instructionConfig)

            compositionConfig.instructions = [instruction]
            let composition = AVVideoComposition(configuration: compositionConfig)

            let compOutput = AVAssetReaderVideoCompositionOutput(
                videoTracks: [videoTrack],
                videoSettings: readerVideoSettings
            )
            compOutput.videoComposition = composition
            compOutput.alwaysCopiesSampleData = false
            videoReaderOutput = compOutput
        } else {
            let trackOutput = AVAssetReaderTrackOutput(
                track: videoTrack,
                outputSettings: readerVideoSettings
            )
            trackOutput.alwaysCopiesSampleData = false
            videoReaderOutput = trackOutput
        }

        guard reader.canAdd(videoReaderOutput) else {
            throw ConversionError.exportFailed(underlying: nil, preset: "DirectVT(\(codecType.rawValue))")
        }
        reader.add(videoReaderOutput)

        // Only attach audio outputs to `reader` here; `IOSDirectVTTranscodeSessionBox` attaches
        // both video (with real `sourceFormatHint`) and audio inputs to `writer` on frame 1.
        var audioTrackPairs: [(output: AVAssetReaderTrackOutput, input: AVAssetWriterInput)] = []
        for index in audioTracks.indices {
            let audioTrack = audioTracks[index]
            let trackFormatDescriptions = loadedAudioFormatDescriptions[index]
            let trackEstimatedBitRateBps = loadedAudioBitRatesBps[index]
            let usesPassthrough = canPassthroughIOSAudio(
                outputSettings: outputSettings,
                outputFileType: outputFileType,
                sourceFormatDescriptions: trackFormatDescriptions
            )
            if usesPassthrough {
                let aOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: nil)
                aOutput.alwaysCopiesSampleData = false
                let aInput = AVAssetWriterInput(
                    mediaType: .audio,
                    outputSettings: nil,
                    sourceFormatHint: trackFormatDescriptions.first
                )
                aInput.expectsMediaDataInRealTime = false
                if reader.canAdd(aOutput) && writer.canAdd(aInput) {
                    reader.add(aOutput)
                    audioTrackPairs.append((aOutput, aInput))
                }
            } else {
                let audioWriterConfig = makeIOSAudioWriterSettings(
                    outputSettings: outputSettings,
                    outputFileType: outputFileType,
                    sourceFormatDescriptions: trackFormatDescriptions,
                    sourceEstimatedBitRateBps: trackEstimatedBitRateBps
                )
                let aOutput = AVAssetReaderTrackOutput(
                    track: audioTrack,
                    outputSettings: audioWriterConfig.readerPCMSettings
                )
                aOutput.alwaysCopiesSampleData = false
                let aInput = AVAssetWriterInput(
                    mediaType: .audio,
                    outputSettings: audioWriterConfig.writerSettings
                )
                aInput.expectsMediaDataInRealTime = false
                if reader.canAdd(aOutput) && writer.canAdd(aInput) {
                    reader.add(aOutput)
                    audioTrackPairs.append((aOutput, aInput))
                }
            }
        }

        try Task.checkCancellation()
        await onProgress(0)
        let token = PerformanceSignpost.begin("VideoEncode", message: "DirectVT:\(codecType.rawValue)")

        let (progressStream, progressContinuation) = AsyncStream<Double>.makeStream(
            bufferingPolicy: .bufferingNewest(1)
        )
        let progressConsumer = Task {
            for await value in progressStream {
                if Task.isCancelled { break }
                await onProgress(value)
            }
        }

        let sessionBox = IOSDirectVTTranscodeSessionBox(
            reader: reader,
            writer: writer,
            videoOutput: videoReaderOutput,
            audioTracks: audioTrackPairs,
            encoderConfig: encoderConfig,
            sessionStartTime: sessionStartTime,
            durationSeconds: durationSeconds,
            progressContinuation: progressContinuation
        )

        do {
            try await withTaskCancellationHandler {
                try await sessionBox.run()
            } onCancel: {
                sessionBox.cancel()
            }

            progressContinuation.finish()
            await progressConsumer.value
            try verifyNonEmptyIOSOutput(at: outputURL, preset: "DirectVT(\(codecType.rawValue))")
            PerformanceSignpost.end("VideoEncode", token: token, message: "DirectVT")
            await onProgress(1)
            return outputURL
        } catch {
            progressContinuation.finish()
            progressConsumer.cancel()
            await progressConsumer.value
            try? OutputPathUtilities.removeFileIfExists(at: outputURL)
            PerformanceSignpost.end(
                "VideoEncode",
                token: token,
                message: (error is CancellationError || Task.isCancelled) ? "cancelled" : "failed"
            )
            try rethrowIfExportCancelled(error)
            let nsError = error as NSError
            Self.iosTranscodeLogger.error("iOS DirectVT(\(codecType.rawValue, privacy: .public)) failed [\(nsError.domain, privacy: .public):\(nsError.code)]: \(nsError.localizedDescription, privacy: .public)")
            throw ConversionError.exportFailed(underlying: error, preset: "DirectVT(\(codecType.rawValue))")
        }
    }

    nonisolated private static func verifyNonEmptyIOSOutput(
        at outputURL: URL,
        preset: String
    ) throws {
        let outputPath = outputURL.path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: outputPath),
              let attributes = try? FileManager.default.attributesOfItem(atPath: outputPath),
              let fileSize = (attributes[.size] as? NSNumber)?.int64Value,
              fileSize > 0 else {
            try? OutputPathUtilities.removeFileIfExists(at: outputURL)
            throw ConversionError.exportFailed(underlying: nil, preset: preset)
        }
    }

    nonisolated private static func isMediaServicesResetError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == AVFoundationErrorDomain,
           nsError.code == AVError.Code.mediaServicesWereReset.rawValue {
            return true
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error {
            return isMediaServicesResetError(underlying)
        }
        return false
    }

    nonisolated static func transcodeIOSAV1SourceToIntermediate(
        inputURL: URL,
        outputSettings: VideoOutputSettings,
        targetVideoCodec: String = "hevc_videotoolbox",
        matchesFinalOutputSettings: Bool = false,
        inputDurationSeconds: Double?,
        onProgress: @escaping ProgressHandler
    ) async throws -> URL? {
        let normalizedCodec = targetVideoCodec.lowercased()
        let intermediateFPS = outputSettings.containerFormat.usesGIFPalettePipeline
            ? nil
            : outputSettings.frameRate
        // GIF output caps dimensions to 1920x1920 in makeGIFBaseFilter; cap the AV1
        // intermediate here too so 8K SDR AV1 -> GIF never encodes an unnecessary 8K MOV.
        let intermediateResolution: (width: Int, height: Int)?
        if outputSettings.containerFormat.usesGIFPalettePipeline {
            intermediateResolution = outputSettings.resolution ?? (width: 1920, height: 1920)
        } else {
            intermediateResolution = outputSettings.resolution
        }
        return try await transcodeIOSIntermediateMOV(
            inputURL: inputURL,
            videoCodecCandidate: normalizedCodec,
            useHEVCTag: normalizedCodec == "hevc_videotoolbox",
            resolution: intermediateResolution,
            frameRate: intermediateFPS,
            videoQuality: matchesFinalOutputSettings ? outputSettings.videoQuality : .best,
            videoBitRateKbps: matchesFinalOutputSettings ? outputSettings.videoBitRateKbps : nil,
            inputDurationSeconds: inputDurationSeconds,
            onProgress: onProgress
        )
    }

    nonisolated static func transcodeIOSHDRSourceToIntermediateSDR(
        inputURL: URL,
        outputSettings: VideoOutputSettings,
        matchesFinalOutputSettings: Bool = false,
        inputDurationSeconds: Double?,
        onProgress: @escaping ProgressHandler
    ) async throws -> URL? {
        // GIF output caps dimensions to 1920x1920 in makeGIFBaseFilter; cap the HDR->SDR
        // H.264 intermediate here too so 8K HDR -> GIF never tries to encode 8K H.264.
        let intermediateResolution: (width: Int, height: Int)?
        if outputSettings.containerFormat.usesGIFPalettePipeline {
            intermediateResolution = outputSettings.resolution ?? (width: 1920, height: 1920)
        } else {
            intermediateResolution = outputSettings.resolution
        }
        return try await transcodeIOSIntermediateMOV(
            inputURL: inputURL,
            videoCodecCandidate: "h264_videotoolbox",
            useHEVCTag: false,
            resolution: intermediateResolution,
            frameRate: matchesFinalOutputSettings ? outputSettings.frameRate : nil,
            videoQuality: matchesFinalOutputSettings ? outputSettings.videoQuality : .best,
            videoBitRateKbps: matchesFinalOutputSettings ? outputSettings.videoBitRateKbps : nil,
            inputDurationSeconds: inputDurationSeconds,
            onProgress: onProgress
        )
    }

    nonisolated private static func transcodeIOSIntermediateMOV(
        inputURL: URL,
        videoCodecCandidate: String,
        useHEVCTag: Bool,
        resolution: (width: Int, height: Int)?,
        frameRate: Int?,
        videoQuality: VideoQualityPreset = .best,
        videoBitRateKbps: Int? = nil,
        inputDurationSeconds: Double?,
        onProgress: @escaping ProgressHandler
    ) async throws -> URL? {
        let intermediateURL = OutputPathUtilities.temporaryOutputURL(
            for: inputURL,
            fileExtension: "mov"
        )
        let movFormat = VideoFormatOption.avFoundationDefaultFormats.first(where: { $0.avFileType == .mov })
            ?? VideoFormatOption.fromFFmpegExtension("mov", muxer: "mov")
        let intermediateSettings = VideoOutputSettings(
            containerFormat: movFormat,
            videoCodecCandidates: [videoCodecCandidate],
            prefersStreamCopy: false,
            useHEVCTag: useHEVCTag,
            resolution: resolution,
            frameRate: frameRate,
            gifPlaybackSpeed: nil,
            videoQuality: videoQuality,
            videoBitRateKbps: videoBitRateKbps,
            audioCodecCandidates: [],
            audioChannels: nil,
            sampleRate: nil,
            audioBitRateKbps: nil
        )

        do {
            return try await attemptIOSNativeAVAssetTranscode(
                inputURL: inputURL,
                outputURL: intermediateURL,
                outputSettings: intermediateSettings,
                inputDurationSeconds: inputDurationSeconds,
                preparedSourceContext: nil,
                includeAudio: false,
                onProgress: onProgress
            )
        } catch {
            try? OutputPathUtilities.removeFileIfExists(at: intermediateURL)
            try rethrowIfExportCancelled(error)
            Self.iosTranscodeLogger.error("iOS intermediate AVFoundation transcode failed (\(videoCodecCandidate, privacy: .public)): \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    nonisolated private static func canStreamCopyIOSVideo(
        _ descriptions: [CMFormatDescription],
        to outputFileType: AVFileType
    ) -> Bool {
        guard let first = descriptions.first else { return false }
        let subType = CMFormatDescriptionGetMediaSubType(first)
        switch outputFileType {
        case .mp4:
            // Exclude VP9 from MP4 stream copy to match FFmpegVideoEncodingSupport.canStreamCopyVideo.
            return subType == kCMVideoCodecType_H264
                || subType == kCMVideoCodecType_HEVC
                || subType == kCMVideoCodecType_AV1
                || subType == kCMVideoCodecType_MPEG4Video
        case .mov:
            return subType == kCMVideoCodecType_H264
                || subType == kCMVideoCodecType_HEVC
                || subType == kCMVideoCodecType_HEVCWithAlpha
                || subType == kCMVideoCodecType_AppleProRes422
                || subType == kCMVideoCodecType_AppleProRes422HQ
                || subType == kCMVideoCodecType_AppleProRes422LT
                || subType == kCMVideoCodecType_AppleProRes422Proxy
                || subType == kCMVideoCodecType_AppleProRes4444
                || subType == kCMVideoCodecType_AppleProRes4444XQ
                || subType == kCMVideoCodecType_MPEG4Video
        case .m4v:
            return subType == kCMVideoCodecType_H264
                || subType == kCMVideoCodecType_MPEG4Video
        default:
            return false
        }
    }

    nonisolated private static func resolveIOSNativeVideoCodecType(
        for settings: VideoOutputSettings,
        outputFileType: AVFileType,
        sourceIsTenBitOrHDR: Bool,
        sourceHasAlpha: Bool = false,
        preferModernHEVC: Bool = false
    ) -> AVVideoCodecType? {
        if settings.videoCodecCandidates.isEmpty {
            if sourceHasAlpha && outputFileType == .mov {
                return supportsIOSHardwareProResEncoding() ? .proRes4444 : .hevcWithAlpha
            }
            // Prefer HEVC automatically for 10-bit/HDR, HEVC/AV1/VP9, or >1080p sources when the container supports HEVC.
            if (sourceIsTenBitOrHDR || preferModernHEVC) && (outputFileType == .mp4 || outputFileType == .mov) {
                return .hevc
            }
            return .h264
        }

        for candidate in settings.videoCodecCandidates {
            switch candidate.lowercased() {
            case "hevc_videotoolbox":
                guard outputFileType != .m4v else { continue }
                if sourceHasAlpha && outputFileType == .mov {
                    return .hevcWithAlpha
                }
                return .hevc
            case "h264_videotoolbox":
                return .h264
            case "prores_videotoolbox":
                guard outputFileType == .mov else { continue }
                if sourceHasAlpha {
                    return .proRes4444
                }
                switch settings.videoQuality {
                case .best: return .proRes422HQ
                case .high, .balanced: return .proRes422
                case .compact: return .proRes422LT
                }
            default:
                continue
            }
        }
        return nil
    }

    nonisolated private static func canPassthroughIOSAudio(
        outputSettings: VideoOutputSettings,
        outputFileType: AVFileType,
        sourceFormatDescriptions: [CMFormatDescription]
    ) -> Bool {
        guard outputSettings.audioCodecCandidates.isEmpty,
              outputSettings.audioChannels == nil,
              outputSettings.sampleRate == nil,
              outputSettings.audioBitRateKbps == nil,
              let desc = sourceFormatDescriptions.first,
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee else {
            return false
        }

        switch asbd.mFormatID {
        case kAudioFormatMPEG4AAC, kAudioFormatAppleLossless:
            return outputFileType == .mp4 || outputFileType == .mov || outputFileType == .m4v
        case kAudioFormatLinearPCM:
            return outputFileType == .mov
        default:
            return false
        }
    }

    nonisolated private static func canHandleIOSNativeAudioSettings(
        _ settings: VideoOutputSettings,
        outputFileType: AVFileType
    ) -> Bool {
        guard settings.containerFormat.supportsAudioTrack else { return true }
        if settings.audioCodecCandidates.isEmpty { return true }

        return settings.audioCodecCandidates.contains { candidate in
            let lower = candidate.lowercased()
            if lower == "aac_at" || lower == "aac" { return true }
            if lower == "alac" { return true }
            if lower.hasPrefix("pcm_") && outputFileType == .mov { return true }
            return false
        }
    }

    nonisolated private static func loadPreservedMetadata(
        from asset: AVURLAsset,
        for outputFileType: AVFileType
    ) async -> [AVMetadataItem] {
        let allowedCommonKeys: Set<AVMetadataKey> = [
            .commonKeyCreationDate,
            .commonKeyLocation,
            .commonKeyMake,
            .commonKeyModel,
            .commonKeySoftware,
            .commonKeyTitle,
            .commonKeyDescription,
            .commonKeyArtist,
            .commonKeyAuthor,
            .commonKeyCopyrights
        ]
        let allowedIdentifiers: Set<AVMetadataIdentifier> = [
            .quickTimeMetadataCreationDate,
            .quickTimeMetadataLocationISO6709,
            .quickTimeMetadataMake,
            .quickTimeMetadataModel,
            .quickTimeMetadataSoftware,
            .quickTimeUserDataCreationDate,
            .quickTimeUserDataLocationISO6709
        ]

        let loadedMetadata: [AVMetadataItem]
        let loadedCreationDate: AVMetadataItem?
        if let (metadata, creationDate) = try? await asset.load(.metadata, .creationDate) {
            loadedMetadata = metadata
            loadedCreationDate = creationDate
        } else {
            loadedMetadata = (try? await asset.load(.metadata)) ?? []
            loadedCreationDate = try? await asset.load(.creationDate)
        }

        var preserved: [AVMetadataItem] = []
        var seenIdentifiers: Set<AVMetadataIdentifier> = []
        var hasCreationDate = false

        for item in loadedMetadata {
            if item.keySpace == .id3 {
                continue
            }
            if outputFileType != .mov, item.keySpace == .quickTimeUserData {
                continue
            }
            let matchesCommonKey = item.commonKey.map { allowedCommonKeys.contains($0) } ?? false
            let matchesIdentifier = item.identifier.map { allowedIdentifiers.contains($0) } ?? false
            guard matchesCommonKey || matchesIdentifier else {
                continue
            }
            if let identifier = item.identifier {
                guard seenIdentifiers.insert(identifier).inserted else {
                    continue
                }
            }
            if item.commonKey == .commonKeyCreationDate
                || item.identifier == .quickTimeMetadataCreationDate
                || item.identifier == .quickTimeUserDataCreationDate {
                hasCreationDate = true
            }
            preserved.append(item)
        }

        if !hasCreationDate, let loadedCreationDate {
            preserved.append(loadedCreationDate)
        }

        return preserved
    }

    nonisolated private static func isHDRFormatDescriptions(_ descriptions: [CMFormatDescription]) -> Bool {
        for desc in descriptions {
            guard let extensions = CMFormatDescriptionGetExtensions(desc) as? [String: Any] else { continue }
            if let transfer = extensions[kCVImageBufferTransferFunctionKey as String] as? String {
                if transfer == (kCVImageBufferTransferFunction_ITU_R_2100_HLG as String)
                    || transfer == (kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ as String)
                    || transfer == (kCVImageBufferTransferFunction_SMPTE_ST_428_1 as String) {
                    return true
                }
            }
        }
        return false
    }

    nonisolated private static func isTenBitFormatDescriptions(_ descriptions: [CMFormatDescription]) -> Bool {
        for desc in descriptions {
            let subType = CMFormatDescriptionGetMediaSubType(desc)
            if subType == kCMVideoCodecType_AppleProRes422
                || subType == kCMVideoCodecType_AppleProRes422HQ
                || subType == kCMVideoCodecType_AppleProRes422LT
                || subType == kCMVideoCodecType_AppleProRes422Proxy
                || subType == kCMVideoCodecType_AppleProRes4444
                || subType == kCMVideoCodecType_AppleProRes4444XQ {
                return true
            }
            if let extensions = CMFormatDescriptionGetExtensions(desc) as? [String: Any],
               let bitsPerComponent = extensions[kCMFormatDescriptionExtension_BitsPerComponent as String] as? Int,
               bitsPerComponent >= 10 {
                return true
            }
        }
        return false
    }

    nonisolated private static func isAlphaFormatDescriptions(_ descriptions: [CMFormatDescription]) -> Bool {
        for desc in descriptions {
            let subType = CMFormatDescriptionGetMediaSubType(desc)
            if subType == kCMVideoCodecType_AppleProRes4444
                || subType == kCMVideoCodecType_AppleProRes4444XQ
                || subType == kCMVideoCodecType_HEVCWithAlpha {
                return true
            }
            if let extensions = CMFormatDescriptionGetExtensions(desc) as? [String: Any] {
                if let depth = extensions[kCMFormatDescriptionExtension_Depth as String] as? NSNumber,
                   depth.intValue == 32 {
                    return true
                }
                if let hasAlpha = extensions["ContainsAlphaChannel"] as? Bool, hasAlpha {
                    return true
                }
            }
        }
        return false
    }

    nonisolated private static func computeOrientedSize(
        naturalSize: CGSize,
        preferredTransform: CGAffineTransform
    ) -> CGSize {
        let transformed = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform)
        if transformed.width.isFinite && transformed.height.isFinite {
            return CGSize(
                width: min(abs(transformed.width), 65_536),
                height: min(abs(transformed.height), 65_536)
            )
        }
        let safeW = naturalSize.width.isFinite ? min(abs(naturalSize.width), 65_536) : 0
        let safeH = naturalSize.height.isFinite ? min(abs(naturalSize.height), 65_536) : 0
        return CGSize(width: safeW, height: safeH)
    }

    nonisolated private static func anyURLMatchesConcurrently(
        urls: [URL],
        maxConcurrency: Int = 6,
        predicate: @escaping @Sendable (URL) async -> Bool
    ) async -> Bool {
        guard !urls.isEmpty else { return false }
        if urls.count == 1 {
            return await predicate(urls[0])
        }
        let limit = max(1, min(maxConcurrency, urls.count))
        return await withTaskGroup(of: Bool.self, returning: Bool.self) { group in
            var nextIndex = 0
            while nextIndex < limit {
                let url = urls[nextIndex]
                nextIndex += 1
                group.addTask { await predicate(url) }
            }
            while let matched = await group.next() {
                if matched {
                    group.cancelAll()
                    return true
                }
                if Task.isCancelled {
                    group.cancelAll()
                    return false
                }
                if nextIndex < urls.count {
                    let url = urls[nextIndex]
                    nextIndex += 1
                    group.addTask { await predicate(url) }
                }
            }
            return false
        }
    }

    nonisolated static func inspectIOSOversizedVideoPreflight(
        urls: [URL],
        outputSettings: VideoOutputSettings
    ) async -> (hasOversizedVideo: Bool, requires4KDownscale: Bool) {
        guard !urls.isEmpty else { return (false, false) }

        let checksDownscale = outputSettings.resolution == nil
            && !outputSettings.containerFormat.usesGIFPalettePipeline
        let outputFileType = outputSettings.containerFormat.avFileType
        let allowsAutoVideoCopy = outputSettings.allowsAutoVideoStreamCopy
        let runtime = ffmpegRuntime()
        let limit = max(1, min(6, urls.count))

        return await withTaskGroup(
            of: (oversized: Bool, requiresDownscale: Bool).self,
            returning: (hasOversizedVideo: Bool, requires4KDownscale: Bool).self
        ) { group in
            var nextIndex = 0
            func enqueueNext() {
                guard !Task.isCancelled, nextIndex < urls.count else { return }
                let url = urls[nextIndex]
                nextIndex += 1
                group.addTask {
                    await inspectSingleIOSOversizedVideoPreflight(
                        url: url,
                        outputSettings: outputSettings,
                        checksDownscale: checksDownscale,
                        outputFileType: outputFileType,
                        allowsAutoVideoCopy: allowsAutoVideoCopy,
                        runtime: runtime
                    )
                }
            }

            for _ in 0..<limit {
                enqueueNext()
            }

            var hasOversizedVideo = false
            while let result = await group.next() {
                if result.oversized {
                    hasOversizedVideo = true
                }
                if result.requiresDownscale {
                    group.cancelAll()
                    return (true, true)
                }
                if Task.isCancelled {
                    group.cancelAll()
                    return (hasOversizedVideo, false)
                }
                enqueueNext()
            }
            return (hasOversizedVideo, false)
        }
    }

    nonisolated private static func inspectSingleIOSOversizedVideoPreflight(
        url: URL,
        outputSettings: VideoOutputSettings,
        checksDownscale: Bool,
        outputFileType: AVFileType?,
        allowsAutoVideoCopy: Bool,
        runtime: (any FFmpegRuntime)?
    ) async -> (oversized: Bool, requiresDownscale: Bool) {
        if Task.isCancelled { return (false, false) }
        let didStartAccess = url.startAccessingSecurityScopedResource()
        defer {
            if didStartAccess {
                url.stopAccessingSecurityScopedResource()
            }
        }

        let asset = AVURLAsset(url: url)
        if let videoTrack = try? await asset.loadTracks(withMediaType: .video).first,
           let (naturalSize, preferredTransform, formatDescriptions, nominalFrameRate) = try? await videoTrack.load(
               .naturalSize,
               .preferredTransform,
               .formatDescriptions,
               .nominalFrameRate
           ) {
            let oriented = computeOrientedSize(naturalSize: naturalSize, preferredTransform: preferredTransform)
            let width = max(2, (Int(oriented.width.rounded()) / 2) * 2)
            let height = max(2, (Int(oriented.height.rounded()) / 2) * 2)
            let isOversized = max(width, height) > 3840 || min(width, height) > 2160
            guard isOversized else { return (false, false) }
            guard checksDownscale else { return (true, false) }
            if let outputFileType, allowsAutoVideoCopy, canStreamCopyIOSVideo(formatDescriptions, to: outputFileType) {
                return (true, false)
            }

            let sourceIsHDR = isHDRFormatDescriptions(formatDescriptions)
            let sourceIsTenBitOrHDR = sourceIsHDR || isTenBitFormatDescriptions(formatDescriptions)
            let sourceIsAV1 = formatDescriptions.first.map {
                CMFormatDescriptionGetMediaSubType($0) == kCMVideoCodecType_AV1
            } ?? false

            let videoCodecType: AVVideoCodecType
            if let outputFileType {
                let sourceCodecTier = sourceVideoCodecTier(from: formatDescriptions)
                guard let resolved = resolveIOSNativeVideoCodecType(
                    for: outputSettings,
                    outputFileType: outputFileType,
                    sourceIsTenBitOrHDR: sourceIsTenBitOrHDR,
                    preferModernHEVC: sourceCodecTier != .h264OrLegacy || max(width, height) > 1920
                ), resolved == .h264 || resolved == .hevc else {
                    return (true, false)
                }
                videoCodecType = resolved
            } else if sourceIsAV1 {
                let prefersH264 = outputSettings.videoCodecCandidates.first?.lowercased() == "h264_videotoolbox"
                videoCodecType = prefersH264 ? .h264 : .hevc
            } else {
                return (true, false)
            }

            let preservesTenBit = sourceIsTenBitOrHDR && videoCodecType == .hevc
            let effectiveFPS = outputSettings.frameRate.flatMap { $0 > 0 ? Double($0) : nil }
                ?? (nominalFrameRate > 0 ? Double(nominalFrameRate) : 30.0)
            let requiresDownscale = !supportsIOSHardwareEncoding(
                width: width,
                height: height,
                fps: effectiveFPS,
                codecType: videoCodecType,
                tenBit: preservesTenBit
            )
            return (true, requiresDownscale)
        }

        guard let runtime,
              let metadata = await probeSourceStreamMetadata(runtime: runtime, inputURL: url),
              let oriented = metadata.orientedDimensions else {
            return (false, false)
        }
        let width = max(2, (oriented.width / 2) * 2)
        let height = max(2, (oriented.height / 2) * 2)
        let isOversized = max(width, height) > 3840 || min(width, height) > 2160
        guard isOversized else { return (false, false) }
        guard checksDownscale else { return (true, false) }

        let resolvedMuxer = FFmpegArgumentBuilder.resolveMuxer(
            preferred: outputSettings.containerFormat.preferredFFmpegMuxer,
            required: outputSettings.containerFormat.ffmpegRequiredMuxers,
            availableMuxers: nil
        )
        if allowsAutoVideoCopy,
           FFmpegVideoEncodingSupport.canStreamCopyVideo(sourceCodec: metadata.videoCodec, toMuxer: resolvedMuxer) {
            return (true, false)
        }
        let sourceIsTenBitOrHDR = metadata.isHDR || metadata.isTenBit
        let videoCodecType: AVVideoCodecType
        if let firstCandidate = outputSettings.videoCodecCandidates.first?.lowercased() {
            if firstCandidate == "h264_videotoolbox" {
                videoCodecType = .h264
            } else if firstCandidate == "hevc_videotoolbox" {
                videoCodecType = .hevc
            } else {
                return (true, false)
            }
        } else if let outputFileType {
            let codecTier = FFmpegVideoEncodingSupport.SourceVideoCodecTier.fromFFmpegCodecName(metadata.videoCodec) ?? .h264OrLegacy
            guard let resolved = resolveIOSNativeVideoCodecType(
                for: outputSettings,
                outputFileType: outputFileType,
                sourceIsTenBitOrHDR: sourceIsTenBitOrHDR,
                preferModernHEVC: codecTier != .h264OrLegacy || max(width, height) > 1920
            ), resolved == .h264 || resolved == .hevc else {
                return (true, false)
            }
            videoCodecType = resolved
        } else {
            return (true, false)
        }
        let preservesTenBit = sourceIsTenBitOrHDR && videoCodecType == .hevc
        let effectiveFPS = outputSettings.frameRate.flatMap { $0 > 0 ? Double($0) : nil } ?? metadata.frameRate ?? 30.0
        let requiresDownscale = !supportsIOSHardwareEncoding(
            width: width,
            height: height,
            fps: effectiveFPS,
            codecType: videoCodecType,
            tenBit: preservesTenBit
        )
        return (true, requiresDownscale)
    }

    nonisolated static func anyVideoExceeds4K(urls: [URL]) async -> Bool {
        let runtime = ffmpegRuntime()
        return await anyURLMatchesConcurrently(urls: urls) { url in
            if Task.isCancelled { return false }
            let didStartAccess = url.startAccessingSecurityScopedResource()
            defer {
                if didStartAccess {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            let asset = AVURLAsset(url: url)
            if let videoTrack = try? await asset.loadTracks(withMediaType: .video).first,
               let (naturalSize, preferredTransform) = try? await videoTrack.load(.naturalSize, .preferredTransform) {
                let oriented = computeOrientedSize(naturalSize: naturalSize, preferredTransform: preferredTransform)
                let width = Int(oriented.width.rounded())
                let height = Int(oriented.height.rounded())
                return max(width, height) > 3840 || min(width, height) > 2160
            }
            if let runtime,
               let metadata = await probeSourceStreamMetadata(runtime: runtime, inputURL: url),
               let oriented = metadata.orientedDimensions,
               max(oriented.width, oriented.height) > 3840 || min(oriented.width, oriented.height) > 2160 {
                return true
            }
            return false
        }
    }

    nonisolated static func supportsIOSHardwareProResEncoding() -> Bool {
        HardwareCapabilitySupport.supportsHardwareProResEncoding()
    }

    nonisolated static func anyVideoRequires4KDownscaleForIOSHardwareEncoder(
        urls: [URL],
        outputSettings: VideoOutputSettings
    ) async -> Bool {
        guard outputSettings.resolution == nil,
              !outputSettings.containerFormat.usesGIFPalettePipeline else {
            return false
        }

        let outputFileType = outputSettings.containerFormat.avFileType
        let allowsAutoVideoCopy = outputSettings.allowsAutoVideoStreamCopy
        let runtime = ffmpegRuntime()

        return await anyURLMatchesConcurrently(urls: urls) { url in
            if Task.isCancelled { return false }
            let didStartAccess = url.startAccessingSecurityScopedResource()
            defer {
                if didStartAccess {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            let asset = AVURLAsset(url: url)
            if let videoTrack = try? await asset.loadTracks(withMediaType: .video).first,
               let (naturalSize, preferredTransform, formatDescriptions, nominalFrameRate) = try? await videoTrack.load(
                   .naturalSize,
                   .preferredTransform,
                   .formatDescriptions,
                   .nominalFrameRate
               ) {
                // Auto lossless video stream copy does not invoke the hardware encoder.
                if let outputFileType, allowsAutoVideoCopy, canStreamCopyIOSVideo(formatDescriptions, to: outputFileType) {
                    return false
                }

                let oriented = computeOrientedSize(naturalSize: naturalSize, preferredTransform: preferredTransform)
                let width = max(2, (Int(oriented.width.rounded()) / 2) * 2)
                let height = max(2, (Int(oriented.height.rounded()) / 2) * 2)

                // Only probe VideoToolbox when the source actually exceeds 4K UHD.
                guard max(width, height) > 3840 || min(width, height) > 2160 else {
                    return false
                }

                let sourceIsHDR = isHDRFormatDescriptions(formatDescriptions)
                let sourceIsTenBitOrHDR = sourceIsHDR || isTenBitFormatDescriptions(formatDescriptions)
                let sourceIsAV1 = formatDescriptions.first.map {
                    CMFormatDescriptionGetMediaSubType($0) == kCMVideoCodecType_AV1
                } ?? false

                let videoCodecType: AVVideoCodecType
                if outputSettings.containerFormat.usesGIFPalettePipeline {
                    guard sourceIsHDR else { return false }
                    videoCodecType = .h264
                } else if let outputFileType {
                    let sourceCodecTier = sourceVideoCodecTier(from: formatDescriptions)
                    guard let resolved = resolveIOSNativeVideoCodecType(
                        for: outputSettings,
                        outputFileType: outputFileType,
                        sourceIsTenBitOrHDR: sourceIsTenBitOrHDR,
                        preferModernHEVC: sourceCodecTier != .h264OrLegacy || max(width, height) > 1920
                    ), resolved == .h264 || resolved == .hevc else {
                        return false
                    }
                    videoCodecType = resolved
                } else if sourceIsAV1 {
                    // Non-AVFoundation containers (MKV/WebM/AVI/etc.) transcode AV1 via a direct hardware intermediate.
                    let prefersH264 = outputSettings.videoCodecCandidates.first?.lowercased() == "h264_videotoolbox"
                    videoCodecType = prefersH264 ? .h264 : .hevc
                } else {
                    return false
                }

                let preservesTenBit = sourceIsTenBitOrHDR && videoCodecType == .hevc
                let effectiveFPS = outputSettings.frameRate.flatMap { $0 > 0 ? Double($0) : nil } ?? (nominalFrameRate > 0 ? Double(nominalFrameRate) : 30.0)
                return !supportsIOSHardwareEncoding(
                    width: width,
                    height: height,
                    fps: effectiveFPS,
                    codecType: videoCodecType,
                    tenBit: preservesTenBit
                )
            }

            // Fallback for non-AVFoundation containers (e.g. MKV/WebM) using FFmpeg metadata.
            guard let runtime,
                  let metadata = await probeSourceStreamMetadata(runtime: runtime, inputURL: url),
                  let oriented = metadata.orientedDimensions else {
                return false
            }
            let width = max(2, (oriented.width / 2) * 2)
            let height = max(2, (oriented.height / 2) * 2)
            guard max(width, height) > 3840 || min(width, height) > 2160 else {
                return false
            }
            let resolvedMuxer = FFmpegArgumentBuilder.resolveMuxer(
                preferred: outputSettings.containerFormat.preferredFFmpegMuxer,
                required: outputSettings.containerFormat.ffmpegRequiredMuxers,
                availableMuxers: nil
            )
            if allowsAutoVideoCopy,
               FFmpegVideoEncodingSupport.canStreamCopyVideo(sourceCodec: metadata.videoCodec, toMuxer: resolvedMuxer) {
                return false
            }
            let sourceIsTenBitOrHDR = metadata.isHDR || metadata.isTenBit
            let videoCodecType: AVVideoCodecType
            if let firstCandidate = outputSettings.videoCodecCandidates.first?.lowercased() {
                if firstCandidate == "h264_videotoolbox" {
                    videoCodecType = .h264
                } else if firstCandidate == "hevc_videotoolbox" {
                    videoCodecType = .hevc
                } else {
                    return false
                }
            } else if outputSettings.containerFormat.usesGIFPalettePipeline {
                guard metadata.isHDR else { return false }
                videoCodecType = .h264
            } else if let outputFileType {
                let codecTier = FFmpegVideoEncodingSupport.SourceVideoCodecTier.fromFFmpegCodecName(metadata.videoCodec) ?? .h264OrLegacy
                guard let resolved = resolveIOSNativeVideoCodecType(
                    for: outputSettings,
                    outputFileType: outputFileType,
                    sourceIsTenBitOrHDR: sourceIsTenBitOrHDR,
                    preferModernHEVC: codecTier != .h264OrLegacy || max(width, height) > 1920
                ), resolved == .h264 || resolved == .hevc else {
                    return false
                }
                videoCodecType = resolved
            } else {
                return false
            }
            let preservesTenBit = sourceIsTenBitOrHDR && videoCodecType == .hevc
            let effectiveFPS = outputSettings.frameRate.flatMap { $0 > 0 ? Double($0) : nil } ?? metadata.frameRate ?? 30.0
            return !supportsIOSHardwareEncoding(
                width: width,
                height: height,
                fps: effectiveFPS,
                codecType: videoCodecType,
                tenBit: preservesTenBit
            )
        }
    }

    nonisolated private static func supportsIOSHardwareEncoding(
        width: Int,
        height: Int,
        fps: Double,
        codecType: AVVideoCodecType,
        tenBit: Bool
    ) -> Bool {
        switch codecType {
        case .hevc:
            CloudAndStoragePreflight.supportsHardwareVideoEncoding(
                width: width,
                height: height,
                fps: fps,
                isHEVC: true,
                tenBit: tenBit
            )
        case .h264:
            CloudAndStoragePreflight.supportsHardwareVideoEncoding(
                width: width,
                height: height,
                fps: fps,
                isHEVC: false,
                tenBit: false
            )
        default:
            true
        }
    }

    nonisolated private static func computeEncodedDimensions(
        sourceSize: CGSize,
        targetResolution: (width: Int, height: Int)?
    ) -> (width: Int, height: Int) {
        let srcW = max(2, Int(sourceSize.width.rounded()))
        let srcH = max(2, Int(sourceSize.height.rounded()))

        if let targetResolution, targetResolution.width > 0, targetResolution.height > 0 {
            return FFmpegVideoEncodingSupport.computeEvenPortraitAwareDimensions(
                sourceWidth: srcW,
                sourceHeight: srcH,
                maxDimensions: targetResolution
            )
        }

        return (max(2, (srcW / 2) * 2), max(2, (srcH / 2) * 2))
    }

    nonisolated private static func resolvedCompositionFrameDuration(
        targetFPS: Int?,
        sourceMinFrameDuration: CMTime?,
        effectiveFPS: Double
    ) -> CMTime {
        if let targetFPS, targetFPS > 0 {
            return CMTime(value: 1, timescale: CMTimeScale(targetFPS))
        }
        if let sourceMinFrameDuration,
           sourceMinFrameDuration.isValid,
           !sourceMinFrameDuration.isIndefinite,
           sourceMinFrameDuration > .zero {
            let seconds = CMTimeGetSeconds(sourceMinFrameDuration)
            if seconds.isFinite && seconds > 0 && seconds <= 1.0 {
                return sourceMinFrameDuration
            }
        }
        let clampedFPS = (effectiveFPS.isFinite && effectiveFPS > 0)
            ? min(max(effectiveFPS, 1.0), 1_000.0)
            : 30.0
        let ntscCandidates: [(fps: Double, timescale: CMTimeScale)] = [
            (24_000.0 / 1001.0, 24_000),
            (30_000.0 / 1001.0, 30_000),
            (60_000.0 / 1001.0, 60_000),
            (120_000.0 / 1001.0, 120_000)
        ]
        for candidate in ntscCandidates where abs(clampedFPS - candidate.fps) < 0.02 {
            return CMTime(value: 1001, timescale: candidate.timescale)
        }
        let roundedFPS = clampedFPS.rounded()
        if abs(clampedFPS - roundedFPS) < 0.01 {
            return CMTime(value: 1, timescale: CMTimeScale(max(1, Int(roundedFPS))))
        }
        return CMTime(value: 1000, timescale: CMTimeScale(max(1000, Int((clampedFPS * 1000.0).rounded()))))
    }

    nonisolated private static func resolvedCompositionDuration(
        asset: AVURLAsset,
        videoTrackTimeRange: CMTimeRange,
        fallbackDurationSeconds: Double?
    ) async -> CMTime {
        let assetDuration = try? await asset.load(.duration)
        let validAssetDuration: CMTime? = {
            guard let assetDuration,
                  assetDuration.isValid,
                  !assetDuration.isIndefinite,
                  assetDuration > .zero else {
                return nil
            }
            return assetDuration
        }()
        let trackEnd: CMTime? = {
            guard videoTrackTimeRange.isValid,
                  !videoTrackTimeRange.isIndefinite,
                  videoTrackTimeRange.end > .zero else {
                return nil
            }
            return videoTrackTimeRange.end
        }()
        if let validAssetDuration, let trackEnd {
            return max(validAssetDuration, trackEnd)
        }
        if let resolved = validAssetDuration ?? trackEnd {
            return resolved
        }
        return CMTime(seconds: max(fallbackDurationSeconds ?? 1, 0.1), preferredTimescale: 600)
    }

    nonisolated private static func makeNormalizedCompositionTransform(
        naturalSize: CGSize,
        preferredTransform: CGAffineTransform,
        targetRenderSize: CGSize
    ) -> CGAffineTransform {
        let transformedRect = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform)
        guard transformedRect.origin.x.isFinite,
              transformedRect.origin.y.isFinite,
              transformedRect.width.isFinite,
              transformedRect.height.isFinite,
              abs(transformedRect.width) > 0,
              abs(transformedRect.height) > 0 else {
            let fallbackW = (naturalSize.width.isFinite && naturalSize.width > 0) ? naturalSize.width : max(1, targetRenderSize.width)
            let fallbackH = (naturalSize.height.isFinite && naturalSize.height > 0) ? naturalSize.height : max(1, targetRenderSize.height)
            return CGAffineTransform(
                scaleX: targetRenderSize.width / fallbackW,
                y: targetRenderSize.height / fallbackH
            )
        }
        let originFix = CGAffineTransform(
            translationX: -transformedRect.origin.x,
            y: -transformedRect.origin.y
        )
        let oriented = preferredTransform.concatenating(originFix)
        let orientedW = max(1, abs(transformedRect.width))
        let orientedH = max(1, abs(transformedRect.height))
        let scaleX = targetRenderSize.width / orientedW
        let scaleY = targetRenderSize.height / orientedH
        return oriented.concatenating(CGAffineTransform(scaleX: scaleX, y: scaleY))
    }

    nonisolated private static func sourceVideoCodecTier(
        from descriptions: [CMFormatDescription]
    ) -> FFmpegVideoEncodingSupport.SourceVideoCodecTier {
        guard let first = descriptions.first else { return .h264OrLegacy }
        switch CMFormatDescriptionGetMediaSubType(first) {
        case kCMVideoCodecType_AV1:
            return .av1
        case kCMVideoCodecType_HEVC, kCMVideoCodecType_VP9:
            return .hevcOrVP9
        default:
            return .h264OrLegacy
        }
    }
}
#endif
