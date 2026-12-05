#if os(iOS)
import AudioToolbox
import AVFoundation
import CoreMedia
import Foundation
import os
import Synchronization

extension VideoConversionEngine {
    nonisolated private static let iosAudioTranscodeLogger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.deferare.MyConverter",
        category: "AudioConversion"
    )

    nonisolated static func resolveIOSNativeAudioFileType(for format: AudioFormatOption) -> AVFileType? {
        let ext = format.fileExtension.lowercased()
        let muxer = format.preferredFFmpegMuxer?.lowercased()
        if ext == "m4a" || ext == "m4b" || ext == "m4r" || muxer == "ipod" {
            return .m4a
        }
        if ext == "wav" || muxer == "wav" {
            return .wav
        }
        if ext == "aiff" || ext == "aif" || muxer == "aiff" {
            return .aiff
        }
        if ext == "caf" || muxer == "caf" {
            return .caf
        }
        return nil
    }

    nonisolated static func supportsIOSNativeParallelAudioConversion(
        format: AudioFormatOption,
        encoder: AudioEncoderOption
    ) -> Bool {
        guard let fileType = resolveIOSNativeAudioFileType(for: format) else {
            return false
        }
        switch fileType {
        case .m4a:
            return encoder == .auto || encoder == .aac || encoder == .alac
        case .wav, .aiff:
            return encoder == .auto || encoder == .pcm
        case .caf:
            return encoder == .auto || encoder == .alac || encoder == .pcm
        default:
            return false
        }
    }

    nonisolated static func attemptIOSNativeAudioTranscode(
        inputURL: URL,
        outputURL: URL,
        outputSettings: AudioOutputSettings,
        inputDurationSeconds: Double?,
        onProgress: @escaping ProgressHandler
    ) async throws -> URL? {
        guard let outputFileType = resolveIOSNativeAudioFileType(for: outputSettings.containerFormat) else {
            return nil
        }
        guard canHandleIOSNativeStandaloneAudioSettings(outputSettings, outputFileType: outputFileType) else {
            return nil
        }

        let asset = AVURLAsset(url: inputURL)
        let loadedSummary: (durationSeconds: Double?, tracks: [AVAssetTrack])
        do {
            loadedSummary = try await loadPlayableAssetSummary(asset)
        } catch ConversionError.drmProtected {
            throw ConversionError.drmProtected
        } catch {
            return nil
        }
        guard let audioTrack = loadedSummary.tracks.first(where: { $0.mediaType == .audio }) else {
            return nil
        }
        let durationSeconds = inputDurationSeconds ?? loadedSummary.durationSeconds

        try Task.checkCancellation()
        try OutputPathUtilities.removeFileIfExists(at: outputURL)

        let loadedAudioProperties = try? await audioTrack.load(.formatDescriptions, .timeRange, .estimatedDataRate)
        let formatDescriptions = loadedAudioProperties?.0 ?? []
        let sourceEstimatedBitRateBps: Double? = loadedAudioProperties.flatMap { props in
            let rate = Double(props.2)
            return (rate.isFinite && rate > 0) ? rate : nil
        }
        let usesPassthrough = canPassthroughIOSStandaloneAudio(
            outputSettings: outputSettings,
            outputFileType: outputFileType,
            sourceFormatDescriptions: formatDescriptions
        )

        var sessionStartTime = loadedAudioProperties?.1.start ?? .zero
        if !sessionStartTime.isValid || sessionStartTime.isIndefinite || sessionStartTime < .zero {
            sessionStartTime = .zero
        }

        let reader: AVAssetReader
        let writer: AVAssetWriter
        do {
            reader = try AVAssetReader(asset: asset)
            writer = try AVAssetWriter(outputURL: outputURL, fileType: outputFileType)
        } catch {
            return nil
        }
        writer.shouldOptimizeForNetworkUse = (outputFileType == .m4a)

        let preservedMetadata = await loadPreservedAudioMetadata(from: asset, for: outputFileType)
        if !preservedMetadata.isEmpty {
            writer.metadata = preservedMetadata
        }

        let audioOutput: AVAssetReaderTrackOutput
        let audioInput: AVAssetWriterInput
        if usesPassthrough {
            audioOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: nil)
            audioOutput.alwaysCopiesSampleData = false
            audioInput = AVAssetWriterInput(
                mediaType: .audio,
                outputSettings: nil,
                sourceFormatHint: formatDescriptions.first
            )
            audioInput.expectsMediaDataInRealTime = false
        } else {
            guard let config = makeIOSStandaloneAudioWriterSettings(
                outputSettings: outputSettings,
                outputFileType: outputFileType,
                sourceFormatDescriptions: formatDescriptions,
                sourceEstimatedBitRateBps: sourceEstimatedBitRateBps
            ) else {
                return nil
            }
            audioOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: config.readerPCMSettings)
            audioOutput.alwaysCopiesSampleData = false
            audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: config.writerSettings)
            audioInput.expectsMediaDataInRealTime = false
        }

        guard reader.canAdd(audioOutput), writer.canAdd(audioInput) else {
            return nil
        }
        reader.add(audioOutput)
        writer.add(audioInput)

        try Task.checkCancellation()
        await onProgress(0)
        let token = PerformanceSignpost.begin("AudioEncode", message: "AVAssetWriter:\(outputFileType.rawValue)")

        let (progressStream, progressContinuation) = AsyncStream<Double>.makeStream(
            bufferingPolicy: .bufferingNewest(1)
        )
        let progressConsumer = Task {
            for await value in progressStream {
                if Task.isCancelled { break }
                await onProgress(value)
            }
        }

        let sessionBox = IOSAVAudioTranscodeSessionBox(
            reader: reader,
            writer: writer,
            audioOutput: audioOutput,
            audioInput: audioInput,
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
            let outputPath = outputURL.path(percentEncoded: false)
            guard FileManager.default.fileExists(atPath: outputPath),
                  let attributes = try? FileManager.default.attributesOfItem(atPath: outputPath),
                  let fileSize = (attributes[.size] as? NSNumber)?.int64Value,
                  fileSize > 0 else {
                try? OutputPathUtilities.removeFileIfExists(at: outputURL)
                throw ConversionError.exportFailed(underlying: nil, preset: "AVAssetWriter(\(outputFileType.rawValue))")
            }
            PerformanceSignpost.end("AudioEncode", token: token, message: "AVAssetWriter")
            await onProgress(1)
            return outputURL
        } catch {
            progressContinuation.finish()
            progressConsumer.cancel()
            await progressConsumer.value
            try? OutputPathUtilities.removeFileIfExists(at: outputURL)
            PerformanceSignpost.end(
                "AudioEncode",
                token: token,
                message: (error is CancellationError || Task.isCancelled) ? "cancelled" : "failed"
            )
            try rethrowIfExportCancelled(error)
            let nsError = error as NSError
            Self.iosAudioTranscodeLogger.error(
                "iOS AVAssetWriter audio(\(outputFileType.rawValue, privacy: .public)) failed [\(nsError.domain, privacy: .public):\(nsError.code)]: \(nsError.localizedDescription, privacy: .public)"
            )
            throw ConversionError.exportFailed(underlying: error, preset: "AVAssetWriter(\(outputFileType.rawValue))")
        }
    }

    nonisolated private static func canHandleIOSNativeStandaloneAudioSettings(
        _ settings: AudioOutputSettings,
        outputFileType: AVFileType
    ) -> Bool {
        if settings.audioCodecCandidates.isEmpty {
            return true
        }
        let lowered = settings.audioCodecCandidates.map { $0.lowercased() }
        switch outputFileType {
        case .m4a:
            return lowered.contains { $0 == "aac_at" || $0 == "aac" || $0 == "alac" || $0 == "alac_at" }
        case .wav:
            return lowered.contains { $0.hasPrefix("pcm_") && $0.hasSuffix("le") }
        case .aiff:
            return lowered.contains { $0.hasPrefix("pcm_") && $0.hasSuffix("be") }
        case .caf:
            return lowered.contains { $0 == "alac" || $0 == "alac_at" || $0.hasPrefix("pcm_") }
        default:
            return false
        }
    }

    nonisolated private static func canPassthroughIOSStandaloneAudio(
        outputSettings: AudioOutputSettings,
        outputFileType: AVFileType,
        sourceFormatDescriptions: [CMFormatDescription]
    ) -> Bool {
        let allowsStreamCopy = outputSettings.prefersStreamCopy
            || (outputSettings.audioCodecCandidates.isEmpty
                && outputSettings.audioChannels == nil
                && outputSettings.sampleRate == nil
                && outputSettings.audioBitRateKbps == nil)
        guard allowsStreamCopy,
              let desc = sourceFormatDescriptions.first,
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee else {
            return false
        }

        switch outputFileType {
        case .m4a:
            return asbd.mFormatID == kAudioFormatMPEG4AAC || asbd.mFormatID == kAudioFormatAppleLossless
        case .wav:
            let isBigEndian = (asbd.mFormatFlags & kAudioFormatFlagIsBigEndian) != 0
            let isNonInterleaved = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
            return asbd.mFormatID == kAudioFormatLinearPCM && !isBigEndian && !isNonInterleaved
        case .aiff:
            let isBigEndian = (asbd.mFormatFlags & kAudioFormatFlagIsBigEndian) != 0
            let isNonInterleaved = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
            let isFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
            return asbd.mFormatID == kAudioFormatLinearPCM && isBigEndian && !isNonInterleaved && !isFloat
        case .caf:
            return asbd.mFormatID == kAudioFormatAppleLossless || asbd.mFormatID == kAudioFormatLinearPCM
        default:
            return false
        }
    }

    nonisolated private static func makeIOSStandaloneAudioWriterSettings(
        outputSettings: AudioOutputSettings,
        outputFileType: AVFileType,
        sourceFormatDescriptions: [CMFormatDescription],
        sourceEstimatedBitRateBps: Double? = nil
    ) -> (writerSettings: [String: Any], readerPCMSettings: [String: Any])? {
        var sourceSampleRate: Double = 48_000
        var sourceChannels: Int = 2
        var sourceBitDepth: Int = 16
        var sourceIsFloat = false
        var sourceIsLossless = false
        if let desc = sourceFormatDescriptions.first,
           let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee {
            if asbd.mSampleRate.isFinite, asbd.mSampleRate > 0, asbd.mSampleRate <= 1_000_000 {
                sourceSampleRate = asbd.mSampleRate
            }
            if asbd.mChannelsPerFrame > 0 { sourceChannels = Int(asbd.mChannelsPerFrame) }
            sourceBitDepth = resolvedLosslessSourceBitDepth(from: asbd)
            sourceIsFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
            sourceIsLossless = asbd.mFormatID == kAudioFormatAppleLossless
                || asbd.mFormatID == kAudioFormatLinearPCM
                || asbd.mFormatID == kAudioFormatFLAC
        }

        let channels = max(1, min(outputSettings.audioChannels ?? sourceChannels, 8))
        let requestedSampleRate = outputSettings.sampleRate.map(Double.init) ?? sourceSampleRate
        let candidates = outputSettings.audioCodecCandidates.map { $0.lowercased() }

        let wantsALAC = candidates.contains("alac") || candidates.contains("alac_at")
            || (candidates.isEmpty && outputSettings.audioBitRateKbps == nil && sourceIsLossless && (outputFileType == .m4a || outputFileType == .caf))
        if wantsALAC && (outputFileType == .m4a || outputFileType == .caf) {
            let alacBitDepth = sourceBitDepth > 16 ? 24 : 16
            let channelLayoutData = makeAudioChannelLayoutData(
                channelCount: channels,
                sourceChannels: sourceChannels,
                sourceFormatDescriptions: sourceFormatDescriptions,
                targetFormatID: kAudioFormatAppleLossless
            )
            var writerSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatAppleLossless,
                AVSampleRateKey: requestedSampleRate,
                AVNumberOfChannelsKey: channels,
                AVEncoderBitDepthHintKey: alacBitDepth
            ]
            var readerPCMSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: requestedSampleRate,
                AVNumberOfChannelsKey: channels,
                AVLinearPCMBitDepthKey: alacBitDepth,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
            if let channelLayoutData {
                writerSettings[AVChannelLayoutKey] = channelLayoutData
                readerPCMSettings[AVChannelLayoutKey] = channelLayoutData
            }
            return (writerSettings, readerPCMSettings)
        }

        if outputFileType == .wav || outputFileType == .aiff || outputFileType == .caf {
            let isBigEndian = (outputFileType == .aiff)
            let prefersExplicitFloat32 = candidates.first.map { $0.hasPrefix("pcm_f32") || $0.hasPrefix("pcm_f64") } ?? false
            let prefersExplicitSixteenBit = candidates.first.map { $0.hasPrefix("pcm_s16") } ?? false
            let prefersExplicitTwentyFourBit = candidates.first.map { $0.hasPrefix("pcm_s24") } ?? false
            let prefersExplicitThirtyTwoBit = candidates.first.map { $0.hasPrefix("pcm_s32") } ?? false
            let wantsFloat32 = !isBigEndian && (prefersExplicitFloat32 || (candidates.isEmpty && sourceIsFloat && sourceBitDepth >= 32))
            let pcmBitDepth: Int
            if wantsFloat32 {
                pcmBitDepth = 32
            } else if prefersExplicitSixteenBit {
                pcmBitDepth = 16
            } else if prefersExplicitTwentyFourBit {
                pcmBitDepth = 24
            } else if prefersExplicitThirtyTwoBit && !isBigEndian {
                pcmBitDepth = 32
            } else if sourceIsLossless && sourceBitDepth <= 16 {
                pcmBitDepth = 16
            } else if sourceBitDepth >= 32 && sourceIsLossless && !isBigEndian {
                pcmBitDepth = 32
            } else {
                pcmBitDepth = 24
            }
            let channelLayoutData = makeAudioChannelLayoutData(
                channelCount: channels,
                sourceChannels: sourceChannels,
                sourceFormatDescriptions: sourceFormatDescriptions,
                targetFormatID: kAudioFormatLinearPCM
            )
            var pcmSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: requestedSampleRate,
                AVNumberOfChannelsKey: channels,
                AVLinearPCMBitDepthKey: pcmBitDepth,
                AVLinearPCMIsFloatKey: wantsFloat32,
                AVLinearPCMIsBigEndianKey: isBigEndian,
                AVLinearPCMIsNonInterleaved: false
            ]
            var readerPCMSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: requestedSampleRate,
                AVNumberOfChannelsKey: channels,
                AVLinearPCMBitDepthKey: pcmBitDepth,
                AVLinearPCMIsFloatKey: wantsFloat32,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
            if let channelLayoutData {
                pcmSettings[AVChannelLayoutKey] = channelLayoutData
                readerPCMSettings[AVChannelLayoutKey] = channelLayoutData
            }
            return (pcmSettings, readerPCMSettings)
        }

        guard outputFileType == .m4a else {
            return nil
        }

        let clampedAACRate = nearestSupportedCoreAudioAACSampleRate(for: requestedSampleRate)
        let rawBitRateBps: Int
        if let explicitKbps = outputSettings.audioBitRateKbps, explicitKbps > 0 {
            rawBitRateBps = min(explicitKbps, 2_000) * 1000
        } else {
            rawBitRateBps = recommendedIOSAutoAACBitRateBps(
                channels: channels,
                sourceIsLossless: sourceIsLossless,
                sourceEstimatedBitRateBps: sourceEstimatedBitRateBps
            )
        }
        let bitRateBps = clampedCoreAudioAACBitRateBps(
            requestedBps: rawBitRateBps,
            sampleRate: clampedAACRate,
            channelCount: channels
        )
        let channelLayoutData = makeAudioChannelLayoutData(
            channelCount: channels,
            sourceChannels: sourceChannels,
            sourceFormatDescriptions: sourceFormatDescriptions,
            targetFormatID: kAudioFormatMPEG4AAC
        )

        var writerSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: clampedAACRate,
            AVNumberOfChannelsKey: channels,
            AVEncoderBitRateKey: bitRateBps,
            AVEncoderAudioQualityKey: AVAudioQuality.max.rawValue
        ]
        var readerPCMSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: clampedAACRate,
            AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        if let channelLayoutData {
            writerSettings[AVChannelLayoutKey] = channelLayoutData
            readerPCMSettings[AVChannelLayoutKey] = channelLayoutData
        }
        return (writerSettings, readerPCMSettings)
    }

    nonisolated private static func loadPreservedAudioMetadata(
        from asset: AVURLAsset,
        for outputFileType: AVFileType
    ) async -> [AVMetadataItem] {
        guard outputFileType == .m4a || outputFileType == .aiff else {
            return []
        }
        let allowedCommonKeys: Set<AVMetadataKey> = [
            .commonKeyTitle,
            .commonKeyArtist,
            .commonKeyAlbumName,
            .commonKeyArtwork,
            .commonKeyAuthor,
            .commonKeyCreator,
            .commonKeyCreationDate,
            .commonKeyDescription,
            .commonKeyCopyrights,
            .commonKeyType
        ]
        let loaded = (try? await asset.load(.metadata)) ?? []
        var preserved: [AVMetadataItem] = []
        for item in loaded {
            if let commonKey = item.commonKey, allowedCommonKeys.contains(commonKey) {
                preserved.append(item)
            }
        }
        return preserved
    }
}

private final class IOSAVAudioTranscodeSessionBox: @unchecked Sendable {
    nonisolated private struct State: Sendable {
        var isCancelled = false
        var didFail = false
        var didStartPumping = false
        var audioFinished = false
        var lastReportedProgress = 0.0
        var lastReportTime: ContinuousClock.Instant = .now
    }

    nonisolated(unsafe) private let reader: AVAssetReader
    nonisolated(unsafe) private let writer: AVAssetWriter
    nonisolated(unsafe) private let audioOutput: AVAssetReaderTrackOutput
    nonisolated(unsafe) private let audioInput: AVAssetWriterInput
    nonisolated private let sessionStartTime: CMTime
    nonisolated private let sessionStartSeconds: Double
    nonisolated private let durationSeconds: Double?
    nonisolated private let progressContinuation: AsyncStream<Double>.Continuation
    nonisolated private let state = Mutex(State())
    nonisolated private let audioQueue = DispatchQueue(label: "myconverter.ios.avaudiotranscode.audio", qos: .userInitiated)
    nonisolated private let pumpGroup = DispatchGroup()

    nonisolated init(
        reader: AVAssetReader,
        writer: AVAssetWriter,
        audioOutput: AVAssetReaderTrackOutput,
        audioInput: AVAssetWriterInput,
        sessionStartTime: CMTime,
        durationSeconds: Double?,
        progressContinuation: AsyncStream<Double>.Continuation
    ) {
        self.reader = reader
        self.writer = writer
        self.audioOutput = audioOutput
        self.audioInput = audioInput
        self.sessionStartTime = sessionStartTime
        let rawStartSeconds = CMTimeGetSeconds(sessionStartTime)
        self.sessionStartSeconds = (rawStartSeconds.isFinite && rawStartSeconds > 0) ? rawStartSeconds : 0
        self.durationSeconds = durationSeconds
        self.progressContinuation = progressContinuation
    }

    nonisolated func cancel() {
        let shouldWake = state.withLock { current -> Bool in
            guard !current.isCancelled else { return false }
            current.isCancelled = true
            return current.didStartPumping
        }
        guard shouldWake else { return }
        audioQueue.async { [self] in
            finishAudioTrack(markInputFinished: false)
        }
    }

    nonisolated private func abortDueToFailure() {
        let shouldWake = state.withLock { current -> Bool in
            guard !current.didFail && !current.isCancelled else { return false }
            current.didFail = true
            return current.didStartPumping
        }
        guard shouldWake else { return }
        audioQueue.async { [self] in
            finishAudioTrack(markInputFinished: false)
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
        writer.startSession(atSourceTime: sessionStartTime)

        pumpGroup.enter()
        let alreadyCancelled = state.withLock { current -> Bool in
            current.didStartPumping = true
            return current.isCancelled
        }

        audioInput.requestMediaDataWhenReady(on: audioQueue) { [weak self] in
            self?.pumpAudioSamples()
        }
        if alreadyCancelled {
            audioQueue.async { [self] in
                finishAudioTrack(markInputFinished: false)
            }
        }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            pumpGroup.notify(queue: DispatchQueue.global(qos: .userInitiated)) {
                continuation.resume()
            }
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            audioQueue.async {
                continuation.resume()
            }
        }

        if state.withLock({ $0.isCancelled }) || Task.isCancelled {
            if reader.status == .reading { reader.cancelReading() }
            if writer.status == .writing { writer.cancelWriting() }
            throw CancellationError()
        }
        if reader.status == .failed {
            if writer.status == .writing { writer.cancelWriting() }
            throw reader.error ?? ConversionError.exportFailed(underlying: nil, preset: "AVAssetReader")
        }
        if writer.status != .writing {
            if reader.status == .reading { reader.cancelReading() }
            throw writer.error ?? ConversionError.exportFailed(underlying: nil, preset: "AVAssetWriter")
        }

        await writer.finishWriting()

        if state.withLock({ $0.isCancelled }) || Task.isCancelled {
            throw CancellationError()
        }
        guard writer.status == .completed else {
            throw writer.error ?? ConversionError.exportFailed(underlying: nil, preset: "AVAssetWriter")
        }
    }

    nonisolated private func pumpAudioSamples() {
        if state.withLock({ $0.isCancelled || $0.didFail || $0.audioFinished }) {
            finishAudioTrack(markInputFinished: false)
            return
        }

        var shouldContinue = true
        while shouldContinue && audioInput.isReadyForMoreMediaData {
            autoreleasepool {
                if state.withLock({ $0.isCancelled || $0.didFail || $0.audioFinished }) {
                    finishAudioTrack(markInputFinished: false)
                    shouldContinue = false
                    return
                }
                if writer.status != .writing {
                    abortDueToFailure()
                    finishAudioTrack(markInputFinished: false)
                    shouldContinue = false
                    return
                }
                guard let sampleBuffer = audioOutput.copyNextSampleBuffer() else {
                    if reader.status == .failed {
                        abortDueToFailure()
                        finishAudioTrack(markInputFinished: false)
                    } else {
                        finishAudioTrack(markInputFinished: true)
                    }
                    shouldContinue = false
                    return
                }
                if !audioInput.append(sampleBuffer) {
                    abortDueToFailure()
                    finishAudioTrack(markInputFinished: false)
                    shouldContinue = false
                    return
                }
                let pts = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
                reportProgressIfNeeded(ptsSeconds: pts)
            }
        }
    }

    nonisolated private func finishAudioTrack(markInputFinished: Bool) {
        let shouldFinish = state.withLock { current -> Bool in
            guard !current.audioFinished else { return false }
            current.audioFinished = true
            return true
        }
        guard shouldFinish else { return }
        if markInputFinished && !state.withLock({ $0.isCancelled || $0.didFail }) && writer.status == .writing {
            audioInput.markAsFinished()
        }
        pumpGroup.leave()
    }

    nonisolated private func reportProgressIfNeeded(ptsSeconds: Double) {
        guard ptsSeconds.isFinite,
              let duration = durationSeconds,
              duration.isFinite,
              duration > 0 else {
            return
        }
        let elapsedSeconds = max(0, ptsSeconds - sessionStartSeconds)
        let candidate = min(max(elapsedSeconds / duration, 0), 0.99)
        let emitted: Double? = state.withLock { current in
            guard !current.isCancelled else { return nil }
            guard candidate > current.lastReportedProgress else { return nil }
            let now = ContinuousClock.now
            let intervalElapsed = current.lastReportTime.duration(to: now) >= .milliseconds(33)
            let stepAdvanced = candidate - current.lastReportedProgress >= 0.005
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
