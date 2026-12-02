#if os(iOS)
import AVFoundation
import CoreMedia
import Foundation
import Synchronization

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
#endif
