import Foundation
import Synchronization

extension VideoConversionEngine {
    private final class FFmpegProgressTracker: Sendable {
        private struct ProgressState: Sendable {
            var effectiveDuration: Double?
            var lastReportedProgress = 0.0
            var lastReportTime: ContinuousClock.Instant = .now
        }

        private let state: Mutex<ProgressState>
        private let validSpeedMultiplier: Double
        private let continuation: AsyncStream<Double>.Continuation

        nonisolated init(
            inputDurationSeconds: Double?,
            playbackSpeedMultiplier: Double?,
            continuation: AsyncStream<Double>.Continuation
        ) {
            let speed = (playbackSpeedMultiplier.flatMap { ($0.isFinite && $0 > 0) ? $0 : nil }) ?? 1.0
            self.validSpeedMultiplier = speed
            self.continuation = continuation
            let effectiveDuration: Double?
            if let duration = inputDurationSeconds, duration.isFinite, duration > 0 {
                effectiveDuration = duration / speed
            } else {
                effectiveDuration = nil
            }
            self.state = Mutex(ProgressState(effectiveDuration: effectiveDuration))
        }

        nonisolated func processOutputLine(_ line: String) {
            let emittedProgress: Double? = state.withLock { current in
                if current.effectiveDuration == nil,
                   let parsedDuration = VideoConversionEngine.parseFFmpegDurationSeconds(from: line),
                   parsedDuration.isFinite,
                   parsedDuration > 0 {
                    current.effectiveDuration = parsedDuration / validSpeedMultiplier
                }

                if line == "progress=end" {
                    guard current.lastReportedProgress > 0 else { return nil }
                    return nextEmittedProgress(0.99, force: true, state: &current)
                }

                guard
                    let outTimeSeconds = VideoConversionEngine.parseFFmpegOutTimeSeconds(from: line),
                    outTimeSeconds.isFinite,
                    outTimeSeconds >= 0,
                    let duration = current.effectiveDuration,
                    duration.isFinite,
                    duration > 0
                else {
                    return nil
                }

                return nextEmittedProgress(min(outTimeSeconds / duration, 0.99), force: false, state: &current)
            }

            if let emittedProgress {
                continuation.yield(emittedProgress)
            }
        }

        nonisolated private func nextEmittedProgress(
            _ progress: Double,
            force: Bool,
            state current: inout ProgressState
        ) -> Double? {
            let clamped = min(max(progress, 0), 1)
            if clamped <= current.lastReportedProgress {
                return nil
            }

            let now = ContinuousClock.now
            let intervalElapsed = current.lastReportTime.duration(to: now) >= .milliseconds(33)
            let stepAdvanced = clamped - current.lastReportedProgress >= 0.002
            guard force || stepAdvanced || intervalElapsed else { return nil }

            current.lastReportedProgress = clamped
            current.lastReportTime = now
            return clamped
        }
    }

    nonisolated static func runFFmpegCommandWithProgress(
        runtime: any FFmpegRuntime,
        arguments: [String],
        inputDurationSeconds: Double?,
        playbackSpeedMultiplier: Double? = nil,
        onProgress: @escaping ProgressHandler
    ) async throws -> FFmpegCommandResult {
        try Task.checkCancellation()
        await onProgress(0)

        let token = PerformanceSignpost.begin("VideoEncode", message: runtime.displayName)
        let (progressStream, progressContinuation) = AsyncStream<Double>.makeStream(
            bufferingPolicy: .bufferingNewest(1)
        )
        let progressConsumer = Task {
            for await value in progressStream {
                if Task.isCancelled {
                    break
                }
                await onProgress(value)
            }
        }
        let tracker = FFmpegProgressTracker(
            inputDurationSeconds: inputDurationSeconds,
            playbackSpeedMultiplier: playbackSpeedMultiplier,
            continuation: progressContinuation
        )

        let result: FFmpegCommandResult
        do {
            result = try await runtime.runCommand(arguments: arguments) { line in
                tracker.processOutputLine(line)
            }
            progressContinuation.finish()
            await progressConsumer.value
            PerformanceSignpost.end(
                "VideoEncode",
                token: token,
                message: Task.isCancelled ? "cancelled" : "ffmpeg"
            )
        } catch {
            progressContinuation.finish()
            progressConsumer.cancel()
            await progressConsumer.value
            PerformanceSignpost.end(
                "VideoEncode",
                token: token,
                message: (error is CancellationError || Task.isCancelled) ? "cancelled" : "failed"
            )
            throw error
        }
        try Task.checkCancellation()
        return result
    }

    nonisolated static func parseFFmpegDurationSeconds(from line: String) -> Double? {
        guard let markerRange = line.range(of: "Duration: ") else { return nil }
        let remaining = line[markerRange.upperBound...]
        guard let commaIndex = remaining.firstIndex(of: ",") else { return nil }
        let timestamp = String(remaining[..<commaIndex])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return parseFFmpegTimestampSeconds(timestamp)
    }

    nonisolated static func parseFFmpegOutTimeSeconds(from line: String) -> Double? {
        if line.hasPrefix("out_time=") {
            let value = String(line.dropFirst("out_time=".count))
            return parseFFmpegTimestampSeconds(value)
        }

        if let seconds = parseFFmpegProgressTimeValue(from: line, key: "out_time_us=") {
            return seconds
        }

        if let seconds = parseFFmpegProgressTimeValue(from: line, key: "out_time_ms=") {
            return seconds
        }

        if let timeRange = line.range(of: "time=") {
            let remaining = line[timeRange.upperBound...]
            let token = remaining.prefix(while: { !$0.isWhitespace })
            if !token.isEmpty {
                return parseFFmpegTimestampSeconds(String(token))
            }
        }

        return nil
    }

    nonisolated static func parseFFmpegProgressTimeValue(from line: String, key: String) -> Double? {
        guard line.hasPrefix(key) else { return nil }
        let raw = String(line.dropFirst(key.count))
        guard let value = Double(raw), value.isFinite, value >= 0 else { return nil }
        return value / 1_000_000
    }

    nonisolated static func parseFFmpegTimestampSeconds(_ timestamp: String) -> Double? {
        let normalized = timestamp
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacing(",", with: ".")
        guard !normalized.hasPrefix("-") else { return nil }
        let components = normalized.split(separator: ":")
        guard components.count == 3 else { return nil }
        guard let hours = Double(components[0]),
              let minutes = Double(components[1]),
              let seconds = Double(components[2]),
              hours.isFinite,
              minutes.isFinite,
              seconds.isFinite,
              hours >= 0,
              minutes >= 0,
              seconds >= 0 else {
            return nil
        }
        let total = (hours * 3600) + (minutes * 60) + seconds
        return total.isFinite ? total : nil
    }
}
