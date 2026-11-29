import Foundation
import Synchronization
import Testing
@testable import MyConverterCore

@Suite("ConcurrencyAndCachingSupport")
struct ConcurrencyAndCachingSupportTests {
    private enum SampleError: Error, Equatable {
        case missing
        case buildFailed
        case stagingFailed(Int32, String)
    }

    private struct GroupedCacheState: Sendable {
        var cached: String?
        var inFlight: InFlightGroupedResult<String>?
    }

    private struct CountersState: Sendable {
        var buildCount = 0
        var results: [String] = []
    }

    @Test
    func loadCachedGroupedValueDeduplicatesConcurrentBuilds() {
        let cacheState = Mutex(GroupedCacheState())
        let counters = Mutex(CountersState())
        let buildStarted = DispatchSemaphore(value: 0)
        let allowFinish = DispatchSemaphore(value: 0)
        let concurrentGroup = DispatchGroup()

        for _ in 0..<2 {
            concurrentGroup.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                defer { concurrentGroup.leave() }
                if let value = try? InFlightOperationSupport.loadCachedGroupedValue(
                    using: cacheState,
                    cachedValue: { $0.cached },
                    existingInFlight: { $0.inFlight },
                    storeInFlight: { $0.inFlight = $1 },
                    missingResultError: SampleError.missing,
                    build: {
                        counters.withLock { $0.buildCount += 1 }
                        buildStarted.signal()
                        allowFinish.wait()
                        return "resolved"
                    },
                    storeCachedValue: { $0.cached = $1 }
                ) {
                    counters.withLock { $0.results.append(value) }
                }
            }
        }

        buildStarted.wait()
        Thread.sleep(forTimeInterval: 0.02)
        allowFinish.signal()
        concurrentGroup.wait()

        let counterSnapshot = counters.withLock { $0 }
        let cacheSnapshot = cacheState.withLock { $0 }
        #expect(counterSnapshot.buildCount == 1)
        #expect(counterSnapshot.results == ["resolved", "resolved"])
        #expect(cacheSnapshot.cached == "resolved")
        #expect(cacheSnapshot.inFlight == nil)
    }

    @Test
    func loadCachedGroupedValuePropagatesFailureWithoutCaching() {
        let cacheState = Mutex(GroupedCacheState())
        let buildCount = Mutex(0)

        #expect(throws: SampleError.buildFailed) {
            try InFlightOperationSupport.loadCachedGroupedValue(
                using: cacheState,
                cachedValue: { $0.cached },
                existingInFlight: { $0.inFlight },
                storeInFlight: { $0.inFlight = $1 },
                missingResultError: SampleError.missing,
                build: {
                    buildCount.withLock { $0 += 1 }
                    throw SampleError.buildFailed
                },
                storeCachedValue: { $0.cached = $1 }
            )
        }

        let finalBuildCount = buildCount.withLock { $0 }
        let cacheSnapshot = cacheState.withLock { $0 }
        #expect(finalBuildCount == 1)
        #expect(cacheSnapshot.cached == nil)
        #expect(cacheSnapshot.inFlight == nil)
    }

    @Test
    func ffmpegStagingSupportReusesAndReleasesLeasesCleanly() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "FFmpegStagingSupportTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let inputURL = tempDir.appending(path: "sample.mp4", directoryHint: .notDirectory)
        try Data("sample-media-bytes".utf8).write(to: inputURL)

        let leaseA = try FFmpegStagingSupport.acquireLease(for: inputURL) { code, message in
            SampleError.stagingFailed(code, message)
        }
        let leaseB = try FFmpegStagingSupport.acquireLease(for: inputURL) { code, message in
            SampleError.stagingFailed(code, message)
        }

        #expect(leaseA.id == leaseB.id)
        #expect(leaseA.stagedURL == leaseB.stagedURL)
        #expect(FileManager.default.fileExists(atPath: leaseA.stagedURL.path(percentEncoded: false)))

        FFmpegStagingSupport.releaseLease(leaseA)
        #expect(FileManager.default.fileExists(atPath: leaseA.stagedURL.path(percentEncoded: false)))

        FFmpegStagingSupport.releaseLease(leaseB)
        if leaseA.ownsStagedFile && OutputPathUtilities.isManagedStagingFileURL(leaseA.stagedURL) {
            #expect(!FileManager.default.fileExists(atPath: leaseA.stagedURL.path(percentEncoded: false)))
        }
    }
}
