import Foundation
import XCTest
@testable import MyConverterCore

final class FFmpegParsingAndCacheTests: XCTestCase {
    func testParseEncodersFiltersMediaFlag() {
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

        XCTAssertEqual(videoEncoders, ["h264_videotoolbox", "hevc_videotoolbox"])
        XCTAssertEqual(audioEncoders, ["aac", "libmp3lame"])
    }

    func testParseMuxerDescriptorsAndExtensionsStopsBeforeNextHeader() {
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
        XCTAssertEqual(descriptors.map(\.name), ["mov", "mp4", "m4a", "3gp", "matroska"])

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
        XCTAssertEqual(extensions, ["mp4", "m4v"])
    }

    func testCachedValueSupportRespectsShouldCachePredicate() {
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
        XCTAssertEqual(first, "fallback")
        XCTAssertNil(cached)
        XCTAssertEqual(buildCount, 1)

        let second = CachedValueSupport.resolve(
            readCached: { cached },
            storeCached: { cached = $0 },
            shouldCache: { $0 != "fallback" },
            build: {
                buildCount += 1
                return "resolved"
            }
        )
        XCTAssertEqual(second, "resolved")
        XCTAssertEqual(cached, "resolved")
        XCTAssertEqual(buildCount, 2)

        let third = CachedValueSupport.resolve(
            readCached: { cached },
            storeCached: { cached = $0 },
            shouldCache: { $0 != "fallback" },
            build: {
                buildCount += 1
                return "should-not-run"
            }
        )
        XCTAssertEqual(third, "resolved")
        XCTAssertEqual(buildCount, 2)
    }

    func testInFlightContinuationDeduplicatesConcurrentCalls() async {
        final class Counter: @unchecked Sendable {
            private let lock = NSLock()
            nonisolated(unsafe) var value = 0
            nonisolated init() {}
            nonisolated func increment() -> Int {
                lock.lock()
                defer { lock.unlock() }
                value += 1
                return value
            }
        }

        let queue = DispatchQueue(label: "myconverter.tests.inflight")
        let counter = Counter()
        nonisolated(unsafe) var cache: [String: Int] = [:]
        nonisolated(unsafe) var inFlight: [String: InFlightContinuation<Int>] = [:]

        async let first: Int = InFlightOperationSupport.loadCachedAsyncValue(
            cacheKey: "k",
            on: queue,
            cachedValue: { cache["k"] },
            existingInFlight: { inFlight["k"] },
            storeInFlight: { inFlight["k"] = $0 },
            build: {
                try? await Task.sleep(nanoseconds: 50_000_000)
                return counter.increment()
            },
            storeCachedValue: { cache["k"] = $0 }
        )

        async let second: Int = InFlightOperationSupport.loadCachedAsyncValue(
            cacheKey: "k",
            on: queue,
            cachedValue: { cache["k"] },
            existingInFlight: { inFlight["k"] },
            storeInFlight: { inFlight["k"] = $0 },
            build: {
                try? await Task.sleep(nanoseconds: 50_000_000)
                return counter.increment()
            },
            storeCachedValue: { cache["k"] = $0 }
        )

        let results = await (first, second)
        XCTAssertEqual(results.0, 1)
        XCTAssertEqual(results.1, 1)
    }

    func testFFmpegBinaryLocatorSandboxAndRelativePathHardening() {
        let sandboxed = FFmpegBinaryLocator.resolvePath(
            isSandboxed: true,
            environmentPath: "/custom/bin:./relative",
            isExecutableFile: { $0 == "/opt/homebrew/bin/ffmpeg" || $0 == "/custom/bin/ffmpeg" }
        )
        XCTAssertNil(sandboxed)

        let relativeOnly = FFmpegBinaryLocator.resolvePath(
            isSandboxed: false,
            environmentPath: ".:relative/dir",
            isExecutableFile: { $0 == "./ffmpeg" || $0 == "relative/dir/ffmpeg" }
        )
        XCTAssertNil(relativeOnly)

        let absoluteFromPath = FFmpegBinaryLocator.resolvePath(
            isSandboxed: false,
            environmentPath: ".:/custom/tools",
            isExecutableFile: { $0 == "/custom/tools/ffmpeg" }
        )
        XCTAssertEqual(absoluteFromPath, "/custom/tools/ffmpeg")
    }

    func testBoundedKeyedCacheEvictsLeastRecentlyUsedQuarterInsteadOfWipingAll() {
        var cache = BoundedKeyedCache<Int>(maxEntries: 8)
        for index in 1...8 {
            cache.insert(index, forKey: "k\(index)")
        }
        // Touch k1 and k2 so k3 and k4 become the least recently used entries.
        XCTAssertEqual(cache["k1"], 1)
        XCTAssertEqual(cache["k2"], 2)

        cache.insert(9, forKey: "k9")
        XCTAssertEqual(cache.count, 7)
        XCTAssertNil(cache.peek("k3"))
        XCTAssertNil(cache.peek("k4"))
        XCTAssertEqual(cache.peek("k1"), 1)
        XCTAssertEqual(cache.peek("k2"), 2)
        XCTAssertEqual(cache.peek("k9"), 9)
    }

    func testFFmpegAttemptErrorClassifierAbortsOnlyOnFatalIOErrors() {
        XCTAssertTrue(
            FFmpegAttemptErrorClassifier.shouldAbortCodecFallbackRetries(
                errorDescription: "[v:h264_videotoolbox a:aac_at] No space left on device"
            )
        )
        XCTAssertTrue(
            FFmpegAttemptErrorClassifier.shouldAbortCodecFallbackRetries(
                errorDescription: "Error opening input file /Volumes/SSD/broken.mkv"
            )
        )
        XCTAssertFalse(
            FFmpegAttemptErrorClassifier.shouldAbortCodecFallbackRetries(
                errorDescription: "Error while opening encoder - maybe incorrect parameters"
            )
        )
    }

    #if os(macOS)
    func testProcessCommandRunnerHandlesLaunchFailureAndSeparatesStreams() async throws {
        do {
            _ = try await ProcessCommandRunner.runCommand(
                path: "/nonexistent/myconverter-missing-binary",
                arguments: []
            )
            XCTFail("Expected launch error for nonexistent binary")
        } catch {
            // Expected error; must not trap on unbalanced DispatchGroup.
        }

        let success = try await ProcessCommandRunner.runCommand(
            path: "/bin/sh",
            arguments: ["-c", "echo stdout-ok; echo stderr-noise 1>&2; exit 0"]
        )
        XCTAssertEqual(success.terminationStatus, 0)
        XCTAssertTrue(success.output.contains("stdout-ok"))
        XCTAssertFalse(success.output.contains("stderr-noise"))

        let failure = try await ProcessCommandRunner.runCommand(
            path: "/bin/sh",
            arguments: ["-c", "echo progress-spam; echo real-stderr-error 1>&2; exit 1"]
        )
        XCTAssertEqual(failure.terminationStatus, 1)
        XCTAssertTrue(failure.output.contains("real-stderr-error"))
        XCTAssertFalse(failure.output.contains("progress-spam"))
    }
    #endif
}
