#if os(iOS)
import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import Synchronization

extension VideoConversionEngine {
    nonisolated static func attemptIOSNativeAVAssetTranscode(
        inputURL: URL,
        outputURL: URL,
        outputSettings: VideoOutputSettings,
        inputDurationSeconds: Double?,
        preparedSourceContext: PreparedSourceContext?,
        onProgress: @escaping ProgressHandler
    ) async throws -> URL? {
        guard let outputFileType = outputSettings.containerFormat.avFileType,
              !outputSettings.containerFormat.usesGIFPalettePipeline else {
            return nil
        }

        // Preserve fast FFmpeg stream copy when Auto encoder has no transforms or custom encoding requests.
        let isPureAutoPassthroughCandidate =
            outputSettings.videoCodecCandidates.isEmpty
            && outputSettings.resolution == nil
            && outputSettings.frameRate == nil
            && outputSettings.videoBitRateKbps == nil
            && (outputSettings.videoQuality == .best || outputSettings.videoQuality == .high)
            && outputSettings.audioCodecCandidates.isEmpty
            && outputSettings.audioChannels == nil
            && outputSettings.sampleRate == nil
            && outputSettings.audioBitRateKbps == nil
        if isPureAutoPassthroughCandidate {
            return nil
        }

        let asset = AVURLAsset(url: inputURL)
        let tracks: [AVAssetTrack]
        let durationSeconds: Double?
        if let preparedSourceContext {
            guard preparedSourceContext.assetTrackProbe.isReadable,
                  preparedSourceContext.assetTrackProbe.hasVideoTrack else {
                return nil
            }
            let loadedSummary = try? await loadPlayableAssetSummary(asset)
            guard let loadedSummary else { return nil }
            tracks = loadedSummary.tracks
            durationSeconds = inputDurationSeconds ?? loadedSummary.durationSeconds
        } else {
            guard let loadedSummary = try? await loadPlayableAssetSummary(asset) else {
                return nil
            }
            tracks = loadedSummary.tracks
            durationSeconds = inputDurationSeconds ?? loadedSummary.durationSeconds
        }

        guard let videoTrack = tracks.first(where: { $0.mediaType == .video }) else {
            return nil
        }
        let audioTrack = outputSettings.containerFormat.supportsAudioTrack
            ? tracks.first(where: { $0.mediaType == .audio })
            : nil

        try Task.checkCancellation()
        try OutputPathUtilities.removeFileIfExists(at: outputURL)

        let (naturalSize, preferredTransform, formatDescriptions, nominalFrameRate) = try await videoTrack.load(
            .naturalSize,
            .preferredTransform,
            .formatDescriptions,
            .nominalFrameRate
        )
        guard naturalSize.width > 0, naturalSize.height > 0 else {
            return nil
        }

        let sourceIsHDR = isHDRFormatDescriptions(formatDescriptions)
        guard let videoCodecType = resolveIOSNativeVideoCodecType(
            for: outputSettings,
            outputFileType: outputFileType,
            sourceIsHDR: sourceIsHDR
        ) else {
            return nil
        }

        guard canHandleIOSNativeAudioSettings(
            outputSettings,
            outputFileType: outputFileType
        ) else {
            return nil
        }

        let preservesHDR = sourceIsHDR && videoCodecType == .hevc
        let targetFPS = outputSettings.frameRate.flatMap { $0 > 0 ? $0 : nil }
        let effectiveFPS = Double(targetFPS ?? 0) > 0
            ? Double(targetFPS!)
            : (nominalFrameRate > 0 ? Double(nominalFrameRate) : 30.0)
        let usesVideoComposition = targetFPS != nil

        let orientedSize = computeOrientedSize(
            naturalSize: naturalSize,
            preferredTransform: preferredTransform
        )
        let renderBasisSize = usesVideoComposition ? orientedSize : naturalSize
        let encodedDimensions = computeEncodedDimensions(
            sourceSize: renderBasisSize,
            targetResolution: outputSettings.resolution
        )

        let videoOutputSettings = makeIOSVideoWriterSettings(
            codecType: videoCodecType,
            width: encodedDimensions.width,
            height: encodedDimensions.height,
            effectiveFPS: effectiveFPS,
            outputSettings: outputSettings,
            preservesHDR: preservesHDR,
            sourceFormatDescriptions: formatDescriptions
        )

        let audioFormatDescriptions: [CMFormatDescription]
        if let audioTrack {
            audioFormatDescriptions = (try? await audioTrack.load(.formatDescriptions)) ?? []
        } else {
            audioFormatDescriptions = []
        }
        let usesAudioPassthrough = audioTrack != nil && canPassthroughIOSAudio(
            outputSettings: outputSettings,
            outputFileType: outputFileType,
            sourceFormatDescriptions: audioFormatDescriptions
        )
        let audioWriterSettings: [String: Any]?
        if audioTrack != nil && !usesAudioPassthrough {
            audioWriterSettings = makeIOSAudioWriterSettings(
                outputSettings: outputSettings,
                outputFileType: outputFileType,
                sourceFormatDescriptions: audioFormatDescriptions
            )
        } else {
            audioWriterSettings = nil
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

        let readerPixelFormat: OSType = preservesHDR
            ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
            : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        let readerVideoSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: readerPixelFormat
        ]

        let videoReaderOutput: AVAssetReaderOutput
        if let targetFPS {
            let composition = AVMutableVideoComposition()
            composition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(targetFPS))
            composition.renderSize = CGSize(
                width: encodedDimensions.width,
                height: encodedDimensions.height
            )

            let instruction = AVMutableVideoCompositionInstruction()
            let fullDuration = (try? await asset.load(.duration)) ?? CMTime(
                seconds: max(durationSeconds ?? 1, 0.1),
                preferredTimescale: 600
            )
            instruction.timeRange = CMTimeRange(start: .zero, duration: fullDuration)

            let layerInstruction = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTrack)
            let normalizedTransform = makeNormalizedCompositionTransform(
                naturalSize: naturalSize,
                preferredTransform: preferredTransform,
                targetRenderSize: composition.renderSize
            )
            layerInstruction.setTransform(normalizedTransform, at: .zero)
            instruction.layerInstructions = [layerInstruction]
            composition.instructions = [instruction]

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

        guard reader.canAdd(videoReaderOutput) else { return nil }
        reader.add(videoReaderOutput)

        let videoWriterInput = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: videoOutputSettings
        )
        videoWriterInput.expectsMediaDataInRealTime = false
        videoWriterInput.transform = usesVideoComposition ? .identity : preferredTransform
        if nominalFrameRate > 0 {
            videoWriterInput.mediaTimeScale = CMTimeScale(max(600, Int32(nominalFrameRate.rounded()) * 100))
        }
        guard writer.canAdd(videoWriterInput) else { return nil }
        writer.add(videoWriterInput)

        var audioReaderOutput: AVAssetReaderTrackOutput?
        var audioWriterInput: AVAssetWriterInput?
        if let audioTrack {
            if usesAudioPassthrough {
                // Bit-for-bit audio passthrough preserves original quality, sample rate, and surround channels.
                let aOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: nil)
                aOutput.alwaysCopiesSampleData = false
                let aInput = AVAssetWriterInput(
                    mediaType: .audio,
                    outputSettings: nil,
                    sourceFormatHint: audioFormatDescriptions.first
                )
                aInput.expectsMediaDataInRealTime = false

                if reader.canAdd(aOutput) && writer.canAdd(aInput) {
                    reader.add(aOutput)
                    writer.add(aInput)
                    audioReaderOutput = aOutput
                    audioWriterInput = aInput
                }
            } else if let audioWriterSettings {
                let pcmSettings: [String: Any] = [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVLinearPCMBitDepthKey: 16,
                    AVLinearPCMIsFloatKey: false,
                    AVLinearPCMIsBigEndianKey: false,
                    AVLinearPCMIsNonInterleaved: false
                ]
                let aOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: pcmSettings)
                aOutput.alwaysCopiesSampleData = false
                let aInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioWriterSettings)
                aInput.expectsMediaDataInRealTime = false

                if reader.canAdd(aOutput) && writer.canAdd(aInput) {
                    reader.add(aOutput)
                    writer.add(aInput)
                    audioReaderOutput = aOutput
                    audioWriterInput = aInput
                }
            }
        }

        try Task.checkCancellation()
        await onProgress(0)
        let token = PerformanceSignpost.begin("VideoEncode", message: "AVAssetWriter:\(videoCodecType.rawValue)")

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
            audioOutput: audioReaderOutput,
            audioInput: audioWriterInput,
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
            throw ConversionError.exportFailed(underlying: error, preset: "AVAssetWriter(\(videoCodecType.rawValue))")
        }
    }

    nonisolated static func transcodeIOSAV1SourceToIntermediateHEVC(
        inputURL: URL,
        outputSettings: VideoOutputSettings,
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
            videoCodecCandidates: ["hevc_videotoolbox"],
            prefersStreamCopy: false,
            useHEVCTag: true,
            resolution: outputSettings.resolution,
            frameRate: outputSettings.frameRate,
            gifPlaybackSpeed: nil,
            videoQuality: .best,
            videoBitRateKbps: nil,
            audioCodecCandidates: ["aac_at"],
            audioChannels: nil,
            sampleRate: nil,
            audioBitRateKbps: 256
        )

        do {
            return try await attemptIOSNativeAVAssetTranscode(
                inputURL: inputURL,
                outputURL: intermediateURL,
                outputSettings: intermediateSettings,
                inputDurationSeconds: inputDurationSeconds,
                preparedSourceContext: nil,
                onProgress: onProgress
            )
        } catch {
            try? OutputPathUtilities.removeFileIfExists(at: intermediateURL)
            try rethrowIfExportCancelled(error)
            return nil
        }
    }

    nonisolated private static func resolveIOSNativeVideoCodecType(
        for settings: VideoOutputSettings,
        outputFileType: AVFileType,
        sourceIsHDR: Bool
    ) -> AVVideoCodecType? {
        if settings.videoCodecCandidates.isEmpty {
            // Preserve 10-bit HDR automatically on Auto re-encodes when the container supports HEVC.
            if sourceIsHDR && (outputFileType == .mp4 || outputFileType == .mov) {
                return .hevc
            }
            return .h264
        }

        for candidate in settings.videoCodecCandidates {
            switch candidate.lowercased() {
            case "hevc_videotoolbox":
                return .hevc
            case "h264_videotoolbox":
                return .h264
            case "prores_videotoolbox":
                guard outputFileType == .mov else { continue }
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

    nonisolated private static func computeOrientedSize(
        naturalSize: CGSize,
        preferredTransform: CGAffineTransform
    ) -> CGSize {
        let transformed = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform)
        return CGSize(width: abs(transformed.width), height: abs(transformed.height))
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

    nonisolated private static func makeNormalizedCompositionTransform(
        naturalSize: CGSize,
        preferredTransform: CGAffineTransform,
        targetRenderSize: CGSize
    ) -> CGAffineTransform {
        let transformedRect = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform)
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

    nonisolated private static func makeIOSVideoWriterSettings(
        codecType: AVVideoCodecType,
        width: Int,
        height: Int,
        effectiveFPS: Double,
        outputSettings: VideoOutputSettings,
        preservesHDR: Bool,
        sourceFormatDescriptions: [CMFormatDescription]
    ) -> [String: Any] {
        var settings: [String: Any] = [
            AVVideoCodecKey: codecType,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoScalingModeKey: AVVideoScalingModeResizeAspectFill
        ]

        let isProRes = codecType == .proRes422
            || codecType == .proRes422HQ
            || codecType == .proRes422LT
            || codecType == .proRes422Proxy
            || codecType == .proRes4444

        if !isProRes {
            var compression: [String: Any] = [:]
            if let explicitKbps = outputSettings.videoBitRateKbps, explicitKbps > 0 {
                compression[AVVideoAverageBitRateKey] = explicitKbps * 1000
            } else {
                compression[AVVideoAverageBitRateKey] = recommendedIOSVideoBitRate(
                    codecType: codecType,
                    width: width,
                    height: height,
                    effectiveFPS: effectiveFPS,
                    quality: outputSettings.videoQuality
                )
            }
            if codecType == .h264 {
                compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
            }
            settings[AVVideoCompressionPropertiesKey] = compression
        }

        if preservesHDR {
            var colorProps: [String: Any] = [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020
            ]
            if let desc = sourceFormatDescriptions.first,
               let ext = CMFormatDescriptionGetExtensions(desc) as? [String: Any] {
                if let primaries = ext[kCVImageBufferColorPrimariesKey as String] as? String {
                    colorProps[AVVideoColorPrimariesKey] = primaries
                }
                if let transfer = ext[kCVImageBufferTransferFunctionKey as String] as? String {
                    colorProps[AVVideoTransferFunctionKey] = transfer
                }
                if let matrix = ext[kCVImageBufferYCbCrMatrixKey as String] as? String {
                    colorProps[AVVideoYCbCrMatrixKey] = matrix
                }
            }
            settings[AVVideoColorPropertiesKey] = colorProps
        }

        return settings
    }

    nonisolated private static func recommendedIOSVideoBitRate(
        codecType: AVVideoCodecType,
        width: Int,
        height: Int,
        effectiveFPS: Double,
        quality: VideoQualityPreset
    ) -> Int {
        let base1080p30Kbps: Double
        if codecType == .hevc {
            switch quality {
            case .best: base1080p30Kbps = 14_000
            case .high: base1080p30Kbps = 9_000
            case .balanced: base1080p30Kbps = 5_500
            case .compact: base1080p30Kbps = 2_800
            }
        } else {
            switch quality {
            case .best: base1080p30Kbps = 18_000
            case .high: base1080p30Kbps = 12_000
            case .balanced: base1080p30Kbps = 7_500
            case .compact: base1080p30Kbps = 3_800
            }
        }

        let pixelRatio = Double(max(1, width * height)) / Double(1920 * 1080)
        let resolutionFactor = min(max(pixelRatio, 0.35), 10.0)
        let normalizedFPS = (effectiveFPS.isFinite && effectiveFPS > 0) ? effectiveFPS : 30.0
        let fpsFactor = min(max(pow(normalizedFPS / 30.0, 0.75), 0.75), 2.8)
        return Int((base1080p30Kbps * resolutionFactor * fpsFactor).rounded()) * 1000
    }

    nonisolated private static func makeIOSAudioWriterSettings(
        outputSettings: VideoOutputSettings,
        outputFileType: AVFileType,
        sourceFormatDescriptions: [CMFormatDescription]
    ) -> [String: Any] {
        var sourceSampleRate: Double = 48_000
        var sourceChannels: Int = 2
        if let desc = sourceFormatDescriptions.first,
           let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee {
            if asbd.mSampleRate > 0 {
                sourceSampleRate = asbd.mSampleRate
            }
            if asbd.mChannelsPerFrame > 0 {
                sourceChannels = Int(asbd.mChannelsPerFrame)
            }
        }

        let channels = max(1, min(outputSettings.audioChannels ?? sourceChannels, 2))
        let requestedSampleRate = outputSettings.sampleRate.map(Double.init) ?? sourceSampleRate
        let candidates = outputSettings.audioCodecCandidates.map { $0.lowercased() }

        if candidates.contains("alac") {
            return [
                AVFormatIDKey: kAudioFormatAppleLossless,
                AVSampleRateKey: requestedSampleRate,
                AVNumberOfChannelsKey: channels,
                AVEncoderBitDepthHintKey: 16
            ]
        }

        if outputFileType == .mov, candidates.contains(where: { $0.hasPrefix("pcm_") }) {
            return [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: requestedSampleRate,
                AVNumberOfChannelsKey: channels,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
        }

        let clampedAACRate = min(max(requestedSampleRate, 8_000), 48_000)
        let bitRateBps: Int
        if let explicitKbps = outputSettings.audioBitRateKbps, explicitKbps > 0 {
            bitRateBps = explicitKbps * 1000
        } else {
            bitRateBps = channels <= 1 ? 160_000 : 256_000
        }

        return [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: clampedAACRate,
            AVNumberOfChannelsKey: channels,
            AVEncoderBitRateKey: bitRateBps
        ]
    }
}

private final class IOSAVTranscodeSessionBox: @unchecked Sendable {
    nonisolated private struct State: Sendable {
        var isCancelled = false
        var didStartPumping = false
        var videoFinished = false
        var audioFinished = false
        var lastReportedProgress = 0.0
        var lastReportTime: UInt64 = DispatchTime.now().uptimeNanoseconds
    }

    nonisolated(unsafe) private let reader: AVAssetReader
    nonisolated(unsafe) private let writer: AVAssetWriter
    nonisolated(unsafe) private let videoOutput: AVAssetReaderOutput
    nonisolated(unsafe) private let videoInput: AVAssetWriterInput
    nonisolated(unsafe) private let audioOutput: AVAssetReaderTrackOutput?
    nonisolated(unsafe) private let audioInput: AVAssetWriterInput?
    nonisolated private let durationSeconds: Double?
    nonisolated private let progressContinuation: AsyncStream<Double>.Continuation
    nonisolated private let state = Mutex(State())
    nonisolated private let videoQueue = DispatchQueue(label: "myconverter.ios.avtranscode.video")
    nonisolated private let audioQueue = DispatchQueue(label: "myconverter.ios.avtranscode.audio")
    nonisolated private let pumpGroup = DispatchGroup()

    nonisolated init(
        reader: AVAssetReader,
        writer: AVAssetWriter,
        videoOutput: AVAssetReaderOutput,
        videoInput: AVAssetWriterInput,
        audioOutput: AVAssetReaderTrackOutput?,
        audioInput: AVAssetWriterInput?,
        durationSeconds: Double?,
        progressContinuation: AsyncStream<Double>.Continuation
    ) {
        self.reader = reader
        self.writer = writer
        self.videoOutput = videoOutput
        self.videoInput = videoInput
        self.audioOutput = audioOutput
        self.audioInput = audioInput
        self.durationSeconds = durationSeconds
        self.progressContinuation = progressContinuation
    }

    nonisolated func cancel() {
        let shouldWakePumps = state.withLock { current -> Bool in
            guard !current.isCancelled else { return false }
            current.isCancelled = true
            return current.didStartPumping
        }
        guard shouldWakePumps else { return }
        abortActivePumps()
    }

    nonisolated private func abortActivePumps() {
        videoQueue.async { [self] in
            if reader.status == .reading {
                reader.cancelReading()
            }
            if writer.status == .writing {
                writer.cancelWriting()
            }
            finishTrack(input: videoInput, isVideo: true)
        }
        if audioInput != nil {
            audioQueue.async { [self] in
                if let audioInput = self.audioInput {
                    finishTrack(input: audioInput, isVideo: false)
                }
            }
        }
    }

    nonisolated func run() async throws {
        guard !state.withLock({ $0.isCancelled }) else {
            throw CancellationError()
        }

        guard writer.startWriting() else {
            throw writer.error ?? ConversionError.exportFailed(underlying: nil, preset: "AVAssetWriter")
        }
        guard reader.startReading() else {
            writer.cancelWriting()
            throw reader.error ?? ConversionError.exportFailed(underlying: nil, preset: "AVAssetReader")
        }
        writer.startSession(atSourceTime: .zero)

        let hasAudio = audioOutput != nil && audioInput != nil
        pumpGroup.enter()
        if hasAudio {
            pumpGroup.enter()
        }

        let alreadyCancelled = state.withLock { current -> Bool in
            current.didStartPumping = true
            return current.isCancelled
        }

        videoInput.requestMediaDataWhenReady(on: videoQueue) { [weak self] in
            guard let self else { return }
            self.pumpVideoSamples()
        }

        if hasAudio, let audioInput {
            audioInput.requestMediaDataWhenReady(on: audioQueue) { [weak self] in
                guard let self else { return }
                self.pumpAudioSamples()
            }
        }

        if alreadyCancelled {
            abortActivePumps()
        }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            pumpGroup.notify(queue: DispatchQueue.global(qos: .userInitiated)) {
                continuation.resume()
            }
        }

        if state.withLock({ $0.isCancelled }) || Task.isCancelled {
            if reader.status == .reading {
                reader.cancelReading()
            }
            if writer.status == .writing {
                writer.cancelWriting()
            }
            throw CancellationError()
        }

        if reader.status == .failed {
            writer.cancelWriting()
            throw reader.error ?? ConversionError.exportFailed(underlying: nil, preset: "AVAssetReader")
        }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            writer.finishWriting {
                continuation.resume()
            }
        }

        if state.withLock({ $0.isCancelled }) || Task.isCancelled {
            throw CancellationError()
        }

        guard writer.status == .completed else {
            throw writer.error ?? ConversionError.exportFailed(underlying: nil, preset: "AVAssetWriter")
        }
    }

    nonisolated private func pumpVideoSamples() {
        while videoInput.isReadyForMoreMediaData {
            if state.withLock({ $0.isCancelled }) {
                finishTrack(input: videoInput, isVideo: true)
                return
            }

            guard let sampleBuffer = videoOutput.copyNextSampleBuffer() else {
                finishTrack(input: videoInput, isVideo: true)
                return
            }

            if !videoInput.append(sampleBuffer) {
                finishTrack(input: videoInput, isVideo: true)
                return
            }

            let pts = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
            reportVideoProgressIfNeeded(ptsSeconds: pts)
        }
    }

    nonisolated private func pumpAudioSamples() {
        guard let output = audioOutput, let input = audioInput else { return }
        while input.isReadyForMoreMediaData {
            if state.withLock({ $0.isCancelled }) {
                finishTrack(input: input, isVideo: false)
                return
            }

            guard let sampleBuffer = output.copyNextSampleBuffer() else {
                finishTrack(input: input, isVideo: false)
                return
            }

            if !input.append(sampleBuffer) {
                finishTrack(input: input, isVideo: false)
                return
            }
        }
    }

    nonisolated private func finishTrack(
        input: AVAssetWriterInput,
        isVideo: Bool
    ) {
        let shouldFinish = state.withLock { current -> Bool in
            if isVideo {
                guard !current.videoFinished else { return false }
                current.videoFinished = true
                return true
            } else {
                guard !current.audioFinished else { return false }
                current.audioFinished = true
                return true
            }
        }
        guard shouldFinish else { return }
        input.markAsFinished()
        pumpGroup.leave()
    }

    nonisolated private func reportVideoProgressIfNeeded(ptsSeconds: Double) {
        guard ptsSeconds.isFinite,
              ptsSeconds >= 0,
              let duration = durationSeconds,
              duration.isFinite,
              duration > 0 else {
            return
        }

        let candidate = min(max(ptsSeconds / duration, 0), 0.99)
        let emitted: Double? = state.withLock { current in
            guard !current.isCancelled else { return nil }
            guard candidate > current.lastReportedProgress else { return nil }
            let now = DispatchTime.now().uptimeNanoseconds
            let intervalElapsed = now >= current.lastReportTime + 33_000_000
            let stepAdvanced = candidate - current.lastReportedProgress >= 0.002
            guard stepAdvanced || intervalElapsed else { return nil }
            current.lastReportedProgress = candidate
            current.lastReportTime = now
            return candidate
        }

        if let emitted {
            progressContinuation.yield(emitted)
        }
    }
}
#endif
