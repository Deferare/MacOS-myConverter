#if os(iOS)
import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import Synchronization
import VideoToolbox

final class IOSAVTranscodeSessionBox: @unchecked Sendable {
    nonisolated private struct State: Sendable {
        var isCancelled = false
        var didFail = false
        var didStartPumping = false
        var videoFinished = false
        var finishedAudioIndices: Set<Int> = []
        var lastReportedProgress = 0.0
        var lastReportTime: ContinuousClock.Instant = .now
    }

    nonisolated(unsafe) private let reader: AVAssetReader
    nonisolated(unsafe) private let writer: AVAssetWriter
    nonisolated(unsafe) private let videoOutput: AVAssetReaderOutput
    nonisolated(unsafe) private let videoInput: AVAssetWriterInput
    nonisolated(unsafe) private let audioTracks: [(output: AVAssetReaderTrackOutput, input: AVAssetWriterInput)]
    nonisolated private let sessionStartTime: CMTime
    nonisolated private let sessionStartSeconds: Double
    nonisolated private let durationSeconds: Double?
    nonisolated private let progressContinuation: AsyncStream<Double>.Continuation
    nonisolated private let state = Mutex(State())
    nonisolated private let videoQueue = DispatchQueue(label: "myconverter.ios.avtranscode.video", qos: .userInitiated)
    nonisolated private let audioQueue = DispatchQueue(label: "myconverter.ios.avtranscode.audio", qos: .userInitiated)
    nonisolated private let pumpGroup = DispatchGroup()

    nonisolated init(
        reader: AVAssetReader,
        writer: AVAssetWriter,
        videoOutput: AVAssetReaderOutput,
        videoInput: AVAssetWriterInput,
        audioTracks: [(output: AVAssetReaderTrackOutput, input: AVAssetWriterInput)],
        sessionStartTime: CMTime,
        durationSeconds: Double?,
        progressContinuation: AsyncStream<Double>.Continuation
    ) {
        self.reader = reader
        self.writer = writer
        self.videoOutput = videoOutput
        self.videoInput = videoInput
        self.audioTracks = audioTracks
        self.sessionStartTime = sessionStartTime
        let rawStartSeconds = CMTimeGetSeconds(sessionStartTime)
        self.sessionStartSeconds = (rawStartSeconds.isFinite && rawStartSeconds > 0) ? rawStartSeconds : 0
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

    nonisolated private func abortDueToFailure() {
        let shouldWakePumps = state.withLock { current -> Bool in
            guard !current.didFail && !current.isCancelled else { return false }
            current.didFail = true
            return current.didStartPumping
        }
        guard shouldWakePumps else { return }
        abortActivePumps()
    }

    nonisolated private func abortActivePumps() {
        videoQueue.async { [self] in
            finishVideoTrack(markInputFinished: false)
        }
        if !audioTracks.isEmpty {
            audioQueue.async { [self] in
                for index in audioTracks.indices {
                    finishAudioTrack(at: index, markInputFinished: false)
                }
            }
        }
    }

    nonisolated private func drainPumpQueues() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            videoQueue.async {
                continuation.resume()
            }
        }
        if !audioTracks.isEmpty {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                audioQueue.async {
                    continuation.resume()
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
        writer.startSession(atSourceTime: sessionStartTime)

        pumpGroup.enter()
        for _ in audioTracks.indices {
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

        for (index, pair) in audioTracks.enumerated() {
            pair.input.requestMediaDataWhenReady(on: audioQueue) { [weak self] in
                guard let self else { return }
                self.pumpAudioSamples(at: index)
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

        // Ensure all in-flight pump callbacks on both serial queues have returned
        // before cancelling or finishing AVAssetReader / AVAssetWriter.
        await drainPumpQueues()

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
            if writer.status == .writing {
                writer.cancelWriting()
            }
            throw reader.error ?? ConversionError.exportFailed(underlying: nil, preset: "AVAssetReader")
        }

        if writer.status != .writing {
            if reader.status == .reading {
                reader.cancelReading()
            }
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

    nonisolated private func pumpVideoSamples() {
        if state.withLock({ $0.isCancelled || $0.didFail || $0.videoFinished }) {
            finishVideoTrack(markInputFinished: false)
            return
        }

        var shouldContinue = true
        while shouldContinue && videoInput.isReadyForMoreMediaData {
            autoreleasepool {
                if state.withLock({ $0.isCancelled || $0.didFail || $0.videoFinished }) {
                    finishVideoTrack(markInputFinished: false)
                    shouldContinue = false
                    return
                }
                if writer.status != .writing {
                    abortDueToFailure()
                    finishVideoTrack(markInputFinished: false)
                    shouldContinue = false
                    return
                }

                guard let sampleBuffer = videoOutput.copyNextSampleBuffer() else {
                    if reader.status == .failed {
                        abortDueToFailure()
                        finishVideoTrack(markInputFinished: false)
                    } else {
                        finishVideoTrack(markInputFinished: true)
                    }
                    shouldContinue = false
                    return
                }

                if !videoInput.append(sampleBuffer) {
                    abortDueToFailure()
                    finishVideoTrack(markInputFinished: false)
                    shouldContinue = false
                    return
                }

                let pts = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
                reportVideoProgressIfNeeded(ptsSeconds: pts)
            }
        }
    }

    nonisolated private func pumpAudioSamples(at index: Int) {
        if state.withLock({ $0.isCancelled || $0.didFail || $0.finishedAudioIndices.contains(index) }) {
            finishAudioTrack(at: index, markInputFinished: false)
            return
        }

        let pair = audioTracks[index]
        var shouldContinue = true
        while shouldContinue && pair.input.isReadyForMoreMediaData {
            autoreleasepool {
                if state.withLock({ $0.isCancelled || $0.didFail || $0.finishedAudioIndices.contains(index) }) {
                    finishAudioTrack(at: index, markInputFinished: false)
                    shouldContinue = false
                    return
                }
                if writer.status != .writing {
                    abortDueToFailure()
                    finishAudioTrack(at: index, markInputFinished: false)
                    shouldContinue = false
                    return
                }

                guard let sampleBuffer = pair.output.copyNextSampleBuffer() else {
                    if reader.status == .failed {
                        abortDueToFailure()
                        finishAudioTrack(at: index, markInputFinished: false)
                    } else {
                        finishAudioTrack(at: index, markInputFinished: true)
                    }
                    shouldContinue = false
                    return
                }

                if !pair.input.append(sampleBuffer) {
                    abortDueToFailure()
                    finishAudioTrack(at: index, markInputFinished: false)
                    shouldContinue = false
                    return
                }
            }
        }
    }

    nonisolated private func finishVideoTrack(markInputFinished: Bool) {
        let shouldFinish = state.withLock { current -> Bool in
            guard !current.videoFinished else { return false }
            current.videoFinished = true
            return true
        }
        guard shouldFinish else { return }
        if markInputFinished && !state.withLock({ $0.isCancelled || $0.didFail }) && writer.status == .writing {
            videoInput.markAsFinished()
        }
        pumpGroup.leave()
    }

    nonisolated private func finishAudioTrack(at index: Int, markInputFinished: Bool) {
        let shouldFinish = state.withLock { current -> Bool in
            current.finishedAudioIndices.insert(index).inserted
        }
        guard shouldFinish else { return }
        if markInputFinished && !state.withLock({ $0.isCancelled || $0.didFail }) && writer.status == .writing {
            audioTracks[index].input.markAsFinished()
        }
        pumpGroup.leave()
    }

    nonisolated private func reportVideoProgressIfNeeded(ptsSeconds: Double) {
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

/// Transcodes video using an in-process hardware `VTCompressionSession` and muxes the already-compressed
/// sample buffers through `AVAssetWriterInput(outputSettings: nil, sourceFormatHint:)`.
///
/// Deferring `AVAssetWriterInput` creation until the first encoded `CMSampleBuffer` provides the exact
/// `CMVideoFormatDescription` (`hvcC`/`avcC` + HDR VUI/SEI) required by `.mp4` and `.mov` muxers in a
/// single pass, keeping the 8K/10-bit hardware encoder out of `mediaserverd` so simultaneous 8K AV1
/// decoding + 8K HEVC encoding does not trigger `AVErrorMediaServicesWereReset (-11819)` on iPadOS.
final class IOSDirectVTTranscodeSessionBox: @unchecked Sendable {
    struct VideoEncoderConfig: Sendable {
        let codecType: CMVideoCodecType
        let width: Int
        let height: Int
        let effectiveFPS: Double
        let averageBitRateBps: Int
        let preservesTenBit: Bool
        let preservesHDR: Bool
        let colorPrimaries: String?
        let transferFunction: String?
        let yCbCrMatrix: String?
        let videoTransform: CGAffineTransform
        let videoMediaTimeScale: CMTimeScale?
    }

    nonisolated private struct State: Sendable {
        var isCancelled = false
        var didFail = false
        var failureError: Error?
        var didStartWriter = false
        var didStartPumping = false
        var addedAudioIndices: [Int] = []
        var finishedAudioIndices: Set<Int> = []
        var lastReportedProgress = 0.0
        var lastReportTime: ContinuousClock.Instant = .now
    }

    nonisolated(unsafe) private let reader: AVAssetReader
    nonisolated(unsafe) private let writer: AVAssetWriter
    nonisolated(unsafe) private let videoOutput: AVAssetReaderOutput
    nonisolated(unsafe) private var videoInput: AVAssetWriterInput?
    nonisolated(unsafe) private let audioTracks: [(output: AVAssetReaderTrackOutput, input: AVAssetWriterInput)]
    nonisolated private let encoderConfig: VideoEncoderConfig
    nonisolated private let sessionStartTime: CMTime
    nonisolated private let sessionStartSeconds: Double
    nonisolated private let durationSeconds: Double?
    nonisolated private let progressContinuation: AsyncStream<Double>.Continuation
    nonisolated private let state = Mutex(State())
    nonisolated private let videoEncodeQueue = DispatchQueue(label: "myconverter.ios.directvt.encode", qos: .userInitiated)
    nonisolated private let videoWriteQueue = DispatchQueue(label: "myconverter.ios.directvt.write", qos: .userInitiated)
    nonisolated private let audioQueue = DispatchQueue(label: "myconverter.ios.directvt.audio", qos: .userInitiated)
    nonisolated private let pumpGroup = DispatchGroup()

    nonisolated init(
        reader: AVAssetReader,
        writer: AVAssetWriter,
        videoOutput: AVAssetReaderOutput,
        audioTracks: [(output: AVAssetReaderTrackOutput, input: AVAssetWriterInput)],
        encoderConfig: VideoEncoderConfig,
        sessionStartTime: CMTime,
        durationSeconds: Double?,
        progressContinuation: AsyncStream<Double>.Continuation
    ) {
        self.reader = reader
        self.writer = writer
        self.videoOutput = videoOutput
        self.audioTracks = audioTracks
        self.encoderConfig = encoderConfig
        self.sessionStartTime = sessionStartTime
        let rawStartSeconds = CMTimeGetSeconds(sessionStartTime)
        self.sessionStartSeconds = (rawStartSeconds.isFinite && rawStartSeconds > 0) ? rawStartSeconds : 0
        self.durationSeconds = durationSeconds
        self.progressContinuation = progressContinuation
    }

    nonisolated func cancel() {
        let shouldWakeAudio = state.withLock { current -> Bool in
            guard !current.isCancelled else { return false }
            current.isCancelled = true
            return current.didStartWriter
        }
        guard shouldWakeAudio else { return }
        abortActiveAudioPumps()
    }

    nonisolated private func recordFailure(_ error: Error?) {
        let shouldWakeAudio = state.withLock { current -> Bool in
            if current.failureError == nil, let error {
                current.failureError = error
            }
            guard !current.didFail && !current.isCancelled else { return false }
            current.didFail = true
            return current.didStartWriter
        }
        guard shouldWakeAudio else { return }
        abortActiveAudioPumps()
    }

    nonisolated private func abortActiveAudioPumps() {
        let activeIndices = state.withLock { $0.addedAudioIndices }
        if !activeIndices.isEmpty {
            audioQueue.async { [self] in
                for index in activeIndices {
                    finishAudioTrack(at: index, markInputFinished: false)
                }
            }
        }
    }

    nonisolated private func drainQueues() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            videoWriteQueue.async {
                continuation.resume()
            }
        }
        if !audioTracks.isEmpty {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                audioQueue.async {
                    continuation.resume()
                }
            }
        }
    }

    nonisolated private func makeCompressionSession(width: Int, height: Int) throws -> VTCompressionSession {
        var session: VTCompressionSession?
        let createStatus = VTCompressionSessionCreate(
            allocator: nil,
            width: Int32(width),
            height: Int32(height),
            codecType: encoderConfig.codecType,
            encoderSpecification: nil,
            imageBufferAttributes: nil,
            compressedDataAllocator: nil,
            outputCallback: nil,
            refcon: nil,
            compressionSessionOut: &session
        )
        guard createStatus == noErr, let session else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(createStatus))
        }

        _ = VTSessionSetProperty(session, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanFalse)
        // Run the Media Engine at full clock/priority instead of power-saving background throttling.
        _ = VTSessionSetProperty(session, key: kVTCompressionPropertyKey_MaximizePowerEfficiency, value: kCFBooleanFalse)
        let profileLevel: CFString
        if encoderConfig.codecType == kCMVideoCodecType_HEVC {
            profileLevel = encoderConfig.preservesTenBit
                ? kVTProfileLevel_HEVC_Main10_AutoLevel
                : kVTProfileLevel_HEVC_Main_AutoLevel
        } else {
            profileLevel = kVTProfileLevel_H264_High_AutoLevel
        }
        let profileStatus = VTSessionSetProperty(
            session,
            key: kVTCompressionPropertyKey_ProfileLevel,
            value: profileLevel
        )
        guard profileStatus == noErr else {
            VTCompressionSessionInvalidate(session)
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(profileStatus))
        }

        _ = VTSessionSetProperty(
            session,
            key: kVTCompressionPropertyKey_AverageBitRate,
            value: NSNumber(value: encoderConfig.averageBitRateBps)
        )
        let fps = (encoderConfig.effectiveFPS.isFinite && encoderConfig.effectiveFPS > 0)
            ? min(max(encoderConfig.effectiveFPS, 1.0), 1_000.0)
            : 30.0
        _ = VTSessionSetProperty(
            session,
            key: kVTCompressionPropertyKey_ExpectedFrameRate,
            value: NSNumber(value: fps)
        )
        _ = VTSessionSetProperty(
            session,
            key: kVTCompressionPropertyKey_AllowFrameReordering,
            value: kCFBooleanTrue
        )
        _ = VTSessionSetProperty(
            session,
            key: kVTCompressionPropertyKey_MaxFrameDelayCount,
            value: NSNumber(value: 4)
        )
        if let primaries = encoderConfig.colorPrimaries {
            _ = VTSessionSetProperty(
                session,
                key: kVTCompressionPropertyKey_ColorPrimaries,
                value: primaries as CFString
            )
        }
        if let transfer = encoderConfig.transferFunction {
            _ = VTSessionSetProperty(
                session,
                key: kVTCompressionPropertyKey_TransferFunction,
                value: transfer as CFString
            )
        }
        if let matrix = encoderConfig.yCbCrMatrix {
            _ = VTSessionSetProperty(
                session,
                key: kVTCompressionPropertyKey_YCbCrMatrix,
                value: matrix as CFString
            )
        }
        if encoderConfig.preservesHDR {
            _ = VTSessionSetProperty(
                session,
                key: kVTCompressionPropertyKey_HDRMetadataInsertionMode,
                value: kVTHDRMetadataInsertionMode_Auto
            )
        }

        let prepareStatus = VTCompressionSessionPrepareToEncodeFrames(session)
        guard prepareStatus == noErr else {
            VTCompressionSessionInvalidate(session)
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(prepareStatus))
        }
        return session
    }

    nonisolated func run() async throws {
        guard !state.withLock({ $0.isCancelled }) else {
            throw CancellationError()
        }

        guard reader.startReading() else {
            throw reader.error ?? ConversionError.exportFailed(underlying: nil, preset: "AVAssetReader")
        }

        pumpGroup.enter()
        state.withLock { $0.didStartPumping = true }

        videoEncodeQueue.async { [self] in
            self.runVideoEncodeLoop()
        }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            pumpGroup.notify(queue: DispatchQueue.global(qos: .userInitiated)) {
                continuation.resume()
            }
        }

        await drainQueues()

        if state.withLock({ $0.isCancelled }) || Task.isCancelled {
            if reader.status == .reading {
                reader.cancelReading()
            }
            if writer.status == .writing {
                writer.cancelWriting()
            }
            throw CancellationError()
        }

        if let failureError = state.withLock({ $0.failureError }) {
            if reader.status == .reading {
                reader.cancelReading()
            }
            if writer.status == .writing {
                writer.cancelWriting()
            }
            throw failureError
        }

        if reader.status == .failed {
            if writer.status == .writing {
                writer.cancelWriting()
            }
            throw reader.error ?? ConversionError.exportFailed(underlying: nil, preset: "AVAssetReader")
        }

        guard state.withLock({ $0.didStartWriter }) else {
            throw ConversionError.noVideoTrackFound
        }

        if writer.status != .writing {
            if reader.status == .reading {
                reader.cancelReading()
            }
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

    private final class BoundedPermitLimiter: Sendable {
        nonisolated private let semaphore: DispatchSemaphore
        nonisolated private let outstanding = Mutex(0)

        nonisolated init(limit: Int) {
            self.semaphore = DispatchSemaphore(value: limit)
        }

        nonisolated func wait(timeout: DispatchTime) -> DispatchTimeoutResult {
            let result = semaphore.wait(timeout: timeout)
            if result == .success {
                outstanding.withLock { $0 += 1 }
            }
            return result
        }

        nonisolated func release() {
            let shouldSignal = outstanding.withLock { count -> Bool in
                guard count > 0 else { return false }
                count -= 1
                return true
            }
            if shouldSignal {
                semaphore.signal()
            }
        }

        /// Balances any un-released permits before deallocation so `libdispatch` never traps on
        /// `Semaphore object deallocated while in use` after an early cancel or failure.
        nonisolated func releaseAllRemaining() {
            let remaining = outstanding.withLock { count -> Int in
                let snapshot = count
                count = 0
                return snapshot
            }
            for _ in 0..<remaining {
                semaphore.signal()
            }
        }
    }

    nonisolated private func runVideoEncodeLoop() {
        var session: VTCompressionSession?
        // Must exceed MaxFrameDelayCount + B-frame reorder window so VideoToolbox can emit
        // frames continuously without stalling the Media Engine.
        let inFlightLimiter = BoundedPermitLimiter(limit: 10)
        // Decouples AVAssetWriter muxing from VideoToolbox's hardware callback thread so
        // disk I/O never stalls the encoder pipeline while keeping compressed queue memory tiny.
        let writeQueueLimiter = BoundedPermitLimiter(limit: 24)
        var shouldMarkFinished = false

        defer {
            if let session {
                VTCompressionSessionInvalidate(session)
            }
            videoWriteQueue.sync {
                if shouldMarkFinished,
                   let activeVideoInput = videoInput,
                   !state.withLock({ $0.isCancelled || $0.didFail }),
                   writer.status == .writing {
                    activeVideoInput.markAsFinished()
                }
            }
            inFlightLimiter.releaseAllRemaining()
            writeQueueLimiter.releaseAllRemaining()
            pumpGroup.leave()
        }

        while true {
            if state.withLock({ $0.isCancelled || $0.didFail }) {
                return
            }
            if state.withLock({ $0.didStartWriter }) && writer.status != .writing {
                recordFailure(writer.error)
                return
            }

            let sampleBuffer: CMSampleBuffer? = autoreleasepool {
                videoOutput.copyNextSampleBuffer()
            }

            guard let sampleBuffer else {
                if reader.status == .failed {
                    recordFailure(reader.error)
                    return
                }
                break
            }

            guard let imageBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
                continue
            }

            if session == nil {
                let actualW = CVPixelBufferGetWidth(imageBuffer)
                let actualH = CVPixelBufferGetHeight(imageBuffer)
                let targetW = actualW > 0 ? actualW : encoderConfig.width
                let targetH = actualH > 0 ? actualH : encoderConfig.height
                do {
                    session = try makeCompressionSession(width: targetW, height: targetH)
                } catch {
                    recordFailure(error)
                    return
                }
            }

            guard let activeSession = session else { return }

            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            let duration = CMSampleBufferGetDuration(sampleBuffer)

            while inFlightLimiter.wait(timeout: .now() + .milliseconds(50)) == .timedOut {
                if state.withLock({ $0.isCancelled || $0.didFail }) {
                    return
                }
                if state.withLock({ $0.didStartWriter }) && writer.status != .writing {
                    recordFailure(writer.error)
                    return
                }
            }

            if state.withLock({ $0.isCancelled || $0.didFail }) {
                inFlightLimiter.release()
                return
            }

            let encodeStatus = VTCompressionSessionEncodeFrame(
                activeSession,
                imageBuffer: imageBuffer,
                presentationTimeStamp: pts,
                duration: duration,
                frameProperties: nil,
                infoFlagsOut: nil
            ) { [weak self] status, _, encodedSampleBuffer in
                defer { inFlightLimiter.release() }
                guard let self else { return }
                if status != noErr {
                    self.recordFailure(NSError(domain: NSOSStatusErrorDomain, code: Int(status)))
                    return
                }
                guard let encodedSampleBuffer else { return }
                while writeQueueLimiter.wait(timeout: .now() + .milliseconds(50)) == .timedOut {
                    if self.state.withLock({ $0.isCancelled || $0.didFail }) {
                        return
                    }
                    if self.state.withLock({ $0.didStartWriter }) && self.writer.status != .writing {
                        self.recordFailure(self.writer.error)
                        return
                    }
                }
                nonisolated(unsafe) let sampleBuffer = encodedSampleBuffer
                self.videoWriteQueue.async {
                    defer { writeQueueLimiter.release() }
                    self.appendCompressedVideoSample(sampleBuffer)
                }
            }

            if encodeStatus != noErr {
                inFlightLimiter.release()
                recordFailure(NSError(domain: NSOSStatusErrorDomain, code: Int(encodeStatus)))
                return
            }
        }

        if let activeSession = session {
            let completeStatus = VTCompressionSessionCompleteFrames(
                activeSession,
                untilPresentationTimeStamp: .invalid
            )
            if completeStatus != noErr && !state.withLock({ $0.isCancelled || $0.didFail }) {
                recordFailure(NSError(domain: NSOSStatusErrorDomain, code: Int(completeStatus)))
                return
            }
        }

        if !state.withLock({ $0.isCancelled || $0.didFail }) {
            shouldMarkFinished = true
        }
    }

    /// Runs exclusively on `videoWriteQueue`. Starts `AVAssetWriter` on the first compressed
    /// video frame using its exact `CMFormatDescription` as `sourceFormatHint`, then starts audio pumps.
    nonisolated private func startWriterIfNeeded(for firstSampleBuffer: CMSampleBuffer) -> AVAssetWriterInput? {
        if let existing = videoInput {
            return existing
        }
        guard !state.withLock({ $0.isCancelled || $0.didFail }) else { return nil }

        guard let formatDescription = CMSampleBufferGetFormatDescription(firstSampleBuffer) else {
            recordFailure(ConversionError.exportFailed(underlying: nil, preset: "DirectVT(missingFormatDescription)"))
            return nil
        }

        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: nil,
            sourceFormatHint: formatDescription
        )
        input.expectsMediaDataInRealTime = false
        input.transform = encoderConfig.videoTransform
        if let timeScale = encoderConfig.videoMediaTimeScale {
            input.mediaTimeScale = timeScale
        }

        guard writer.canAdd(input) else {
            recordFailure(writer.error ?? ConversionError.exportFailed(underlying: nil, preset: "DirectVT(canAddVideo)"))
            return nil
        }
        writer.add(input)

        var addedAudioIndices: [Int] = []
        for (index, pair) in audioTracks.enumerated() {
            if writer.canAdd(pair.input) {
                writer.add(pair.input)
                addedAudioIndices.append(index)
            }
        }

        guard writer.startWriting() else {
            recordFailure(writer.error ?? ConversionError.exportFailed(underlying: nil, preset: "AVAssetWriter"))
            return nil
        }

        let firstVideoPTS = CMSampleBufferGetPresentationTimeStamp(firstSampleBuffer)
        let effectiveStartTime: CMTime
        if firstVideoPTS.isValid, !firstVideoPTS.isIndefinite, firstVideoPTS >= .zero,
           firstVideoPTS < sessionStartTime {
            effectiveStartTime = firstVideoPTS
        } else {
            effectiveStartTime = sessionStartTime
        }
        writer.startSession(atSourceTime: effectiveStartTime)
        videoInput = input

        for _ in addedAudioIndices {
            pumpGroup.enter()
        }
        let cancelledDuringStart = state.withLock { current -> Bool in
            current.addedAudioIndices = addedAudioIndices
            current.didStartWriter = true
            return current.isCancelled || current.didFail
        }

        for index in addedAudioIndices {
            audioTracks[index].input.requestMediaDataWhenReady(on: audioQueue) { [weak self] in
                guard let self else { return }
                self.pumpAudioSamples(at: index)
            }
        }

        if cancelledDuringStart {
            abortActiveAudioPumps()
            return nil
        }

        return input
    }

    nonisolated private func appendCompressedVideoSample(_ sampleBuffer: CMSampleBuffer) {
        guard let activeVideoInput = startWriterIfNeeded(for: sampleBuffer) else {
            return
        }
        while !activeVideoInput.isReadyForMoreMediaData {
            if state.withLock({ $0.isCancelled || $0.didFail }) {
                return
            }
            if writer.status != .writing {
                recordFailure(writer.error)
                return
            }
            Thread.sleep(forTimeInterval: 0.001)
        }
        if state.withLock({ $0.isCancelled || $0.didFail }) {
            return
        }
        if writer.status != .writing {
            recordFailure(writer.error)
            return
        }
        if !activeVideoInput.append(sampleBuffer) {
            recordFailure(writer.error)
            return
        }
        let pts = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
        reportVideoProgressIfNeeded(ptsSeconds: pts)
    }

    nonisolated private func pumpAudioSamples(at index: Int) {
        if state.withLock({ $0.isCancelled || $0.didFail || $0.finishedAudioIndices.contains(index) }) {
            finishAudioTrack(at: index, markInputFinished: false)
            return
        }

        let pair = audioTracks[index]
        var shouldContinue = true
        while shouldContinue && pair.input.isReadyForMoreMediaData {
            autoreleasepool {
                if state.withLock({ $0.isCancelled || $0.didFail || $0.finishedAudioIndices.contains(index) }) {
                    finishAudioTrack(at: index, markInputFinished: false)
                    shouldContinue = false
                    return
                }
                if writer.status != .writing {
                    recordFailure(writer.error)
                    finishAudioTrack(at: index, markInputFinished: false)
                    shouldContinue = false
                    return
                }

                guard let sampleBuffer = pair.output.copyNextSampleBuffer() else {
                    if reader.status == .failed {
                        recordFailure(reader.error)
                        finishAudioTrack(at: index, markInputFinished: false)
                    } else {
                        finishAudioTrack(at: index, markInputFinished: true)
                    }
                    shouldContinue = false
                    return
                }

                if !pair.input.append(sampleBuffer) {
                    recordFailure(writer.error)
                    finishAudioTrack(at: index, markInputFinished: false)
                    shouldContinue = false
                    return
                }
            }
        }
    }

    nonisolated private func finishAudioTrack(at index: Int, markInputFinished: Bool) {
        let shouldFinish = state.withLock { current -> Bool in
            current.finishedAudioIndices.insert(index).inserted
        }
        guard shouldFinish else { return }
        if markInputFinished && !state.withLock({ $0.isCancelled || $0.didFail }) && writer.status == .writing {
            audioTracks[index].input.markAsFinished()
        }
        pumpGroup.leave()
    }

    nonisolated private func reportVideoProgressIfNeeded(ptsSeconds: Double) {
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
