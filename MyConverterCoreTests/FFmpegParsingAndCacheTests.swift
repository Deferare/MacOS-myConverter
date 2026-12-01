import Foundation
import Synchronization
import Testing
@testable import MyConverterCore

@Suite("FFmpegParsingAndCache")
struct FFmpegParsingAndCacheTests {
    @Test
    func parseEncodersFiltersMediaFlag() {
        let sample = """
         Encoders:
         V..... = Video
         ------
         V....D h264_videotoolbox    VideoToolbox H.264 Encoder
         V....D hevc_videotoolbox    VideoToolbox H.265 Encoder
         A....D aac                  AAC (Advanced Audio Coding)
         A....D libmp3lame           libmp3lame MP3
         S..... mov_text             3GPP Timed Text subtitle
        """

        let videoEncoders = FFmpegParsingSupport.parseEncoders(from: sample, mediaFlag: "V")
        let audioEncoders = FFmpegParsingSupport.parseEncoders(from: sample, mediaFlag: "A")

        #expect(videoEncoders == ["h264_videotoolbox", "hevc_videotoolbox"])
        #expect(audioEncoders == ["aac", "libmp3lame"])
    }

    @Test
    func parseMuxerDescriptorsAndExtensionsStopsBeforeNextHeader() {
        let muxersSample = """
         File formats:
          E = Muxing supported
         --
          E mov,mp4,m4a,3gp   QuickTime / MOV
          E matroska          Matroska
        """
        let descriptors = FFmpegParsingSupport.parseMuxerDescriptors(
            from: muxersSample,
            lowercaseDescription: true
        )
        #expect(descriptors.map(\.name) == ["mov", "mp4", "m4a", "3gp", "matroska"])

        let helpSample = """
        Muxer mp4 [MP4 (MPEG-4 Part 14)]:
            Common extensions: mp4, m4v
            Default video codec: h264.
            Default audio codec: aac.
        """
        let extensions = FFmpegParsingSupport.parseMuxerExtensions(
            from: helpSample,
            maxTokenLength: nil
        )
        #expect(extensions == ["mp4", "m4v"])
    }

    @Test
    func cachedValueSupportRespectsShouldCachePredicate() {
        var cached: String?
        var buildCount = 0

        let first = CachedValueSupport.resolve(
            readCached: { cached },
            storeCached: { cached = $0 },
            shouldCache: { $0 != "fallback" },
            build: {
                buildCount += 1
                return "fallback"
            }
        )
        #expect(first == "fallback")
        #expect(cached == nil)
        #expect(buildCount == 1)

        let second = CachedValueSupport.resolve(
            readCached: { cached },
            storeCached: { cached = $0 },
            shouldCache: { $0 != "fallback" },
            build: {
                buildCount += 1
                return "resolved"
            }
        )
        #expect(second == "resolved")
        #expect(cached == "resolved")
        #expect(buildCount == 2)

        let third = CachedValueSupport.resolve(
            readCached: { cached },
            storeCached: { cached = $0 },
            shouldCache: { $0 != "fallback" },
            build: {
                buildCount += 1
                return "should-not-run"
            }
        )
        #expect(third == "resolved")
        #expect(buildCount == 2)
    }

    @Test
    func inFlightContinuationDeduplicatesConcurrentCalls() async {
        final class Counter: Sendable {
            private let value = Mutex(0)
            nonisolated init() {}
            nonisolated func increment() -> Int {
                value.withLock { current in
                    current += 1
                    return current
                }
            }
        }

        struct AsyncCacheState: Sendable {
            var cache: [String: Int] = [:]
            var inFlight: [String: InFlightContinuation<Int>] = [:]
        }

        let state = Mutex(AsyncCacheState())
        let counter = Counter()

        async let first: Int = InFlightOperationSupport.loadCachedAsyncValue(
            using: state,
            cachedValue: { $0.cache["k"] },
            existingInFlight: { $0.inFlight["k"] },
            storeInFlight: { $0.inFlight["k"] = $1 },
            build: {
                try? await Task.sleep(for: .milliseconds(50))
                return counter.increment()
            },
            storeCachedValue: { $0.cache["k"] = $1 }
        )

        async let second: Int = InFlightOperationSupport.loadCachedAsyncValue(
            using: state,
            cachedValue: { $0.cache["k"] },
            existingInFlight: { $0.inFlight["k"] },
            storeInFlight: { $0.inFlight["k"] = $1 },
            build: {
                try? await Task.sleep(for: .milliseconds(50))
                return counter.increment()
            },
            storeCachedValue: { $0.cache["k"] = $1 }
        )

        let results = await (first, second)
        #expect(results.0 == 1)
        #expect(results.1 == 1)
    }

    @Test
    func ffmpegBinaryLocatorSandboxAndRelativePathHardening() {
        let sandboxed = FFmpegBinaryLocator.resolvePath(
            isSandboxed: true,
            environmentPath: "/custom/bin:./relative",
            isExecutableFile: { $0 == "/opt/homebrew/bin/ffmpeg" || $0 == "/custom/bin/ffmpeg" }
        )
        #expect(sandboxed == nil)

        let relativeOnly = FFmpegBinaryLocator.resolvePath(
            isSandboxed: false,
            environmentPath: ".:relative/dir",
            isExecutableFile: { $0 == "./ffmpeg" || $0 == "relative/dir/ffmpeg" }
        )
        #expect(relativeOnly == nil)

        let absoluteFromPath = FFmpegBinaryLocator.resolvePath(
            isSandboxed: false,
            environmentPath: ".:/custom/tools",
            isExecutableFile: { $0 == "/custom/tools/ffmpeg" }
        )
        #expect(absoluteFromPath == "/custom/tools/ffmpeg")
    }

    @Test
    func boundedKeyedCacheEvictsLeastRecentlyUsedQuarterInsteadOfWipingAll() {
        var cache = BoundedKeyedCache<Int>(maxEntries: 8)
        for index in 1...8 {
            cache.insert(index, forKey: "k\(index)")
        }
        // Touch k1 and k2 so k3 and k4 become the least recently used entries.
        #expect(cache["k1"] == 1)
        #expect(cache["k2"] == 2)

        cache.insert(9, forKey: "k9")
        #expect(cache.count == 7)
        #expect(cache.peek("k3") == nil)
        #expect(cache.peek("k4") == nil)
        #expect(cache.peek("k1") == 1)
        #expect(cache.peek("k2") == 2)
        #expect(cache.peek("k9") == 9)
    }

    @Test
    func ffmpegAttemptErrorClassifierAbortsOnlyOnFatalIOErrors() {
        #expect(
            FFmpegAttemptErrorClassifier.shouldAbortCodecFallbackRetries(
                errorDescription: "[v:h264_videotoolbox a:aac_at] No space left on device"
            )
        )
        #expect(
            FFmpegAttemptErrorClassifier.shouldAbortCodecFallbackRetries(
                errorDescription: "Error opening input file /Volumes/SSD/broken.mkv"
            )
        )
        #expect(
            !FFmpegAttemptErrorClassifier.shouldAbortCodecFallbackRetries(
                errorDescription: "Error while opening encoder - maybe incorrect parameters"
            )
        )
        #expect(
            !FFmpegAttemptErrorClassifier.shouldAbortCodecFallbackRetries(
                errorDescription: "Failed to get pixel format for videotoolbox encoder"
            )
        )
        #expect(
            !FFmpegAttemptErrorClassifier.shouldAbortCodecFallbackRetries(
                errorDescription: "Device doesn't support hardware accelerated encoding"
            )
        )
        #expect(
            FFmpegAttemptErrorClassifier.shouldAbortCodecFallbackRetries(
                errorDescription: "Your Mac doesn't support hardware accelerated AV1 decoding"
            )
        )
    }

    #if os(macOS)
    @Test
    func processCommandRunnerHandlesLaunchFailureAndSeparatesStreams() async throws {
        await #expect(throws: (any Error).self) {
            _ = try await ProcessCommandRunner.runCommand(
                path: "/nonexistent/myconverter-missing-binary",
                arguments: []
            )
        }

        let success = try await ProcessCommandRunner.runCommand(
            path: "/bin/sh",
            arguments: ["-c", "echo stdout-ok; echo stderr-noise 1>&2; exit 0"]
        )
        #expect(success.terminationStatus == 0)
        #expect(success.output.contains("stdout-ok"))
        #expect(!success.output.contains("stderr-noise"))

        let failure = try await ProcessCommandRunner.runCommand(
            path: "/bin/sh",
            arguments: ["-c", "echo progress-spam; echo real-stderr-error 1>&2; exit 1"]
        )
        #expect(failure.terminationStatus == 1)
        #expect(failure.output.contains("real-stderr-error"))
        #expect(!failure.output.contains("progress-spam"))
    }
    #endif
}
