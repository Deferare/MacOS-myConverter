import Foundation
import Testing
@testable import MyConverterCore

@Suite("ConcurrencyAndCachingSupport")
struct ConcurrencyAndCachingSupportTests {
    private enum SampleError: Error, Equatable {
        case missing
        case buildFailed
        case stagingFailed(Int32, String)
    }

    private final class GroupedState: @unchecked Sendable {
        nonisolated(unsafe) var cached: String?
        nonisolated(unsafe) var inFlight: InFlightGroupedResult<String>?
        nonisolated(unsafe) var buildCount = 0
        nonisolated(unsafe) var results: [String] = []

        nonisolated init() {}
    }

    @Test
    func loadCachedGroupedValueDeduplicatesConcurrentBuilds() {
        let queue = DispatchQueue(label: "test.grouped.cache")
        let resultsQueue = DispatchQueue(label: "test.grouped.results")
        let state = GroupedState()
        let buildStarted = DispatchSemaphore(value: 0)
        let allowFinish = DispatchSemaphore(value: 0)
        let concurrentGroup = DispatchGroup()

        for _ in 0..<2 {
            concurrentGroup.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                defer { concurrentGroup.leave() }
                if let value = try? InFlightOperationSupport.loadCachedGroupedValue(
                    cacheKey: "key",
                    on: queue,
                    cachedValue: { state.cached },
                    existingInFlight: { state.inFlight },
                    storeInFlight: { state.inFlight = $0 },
                    missingResultError: SampleError.missing,
                    build: {
                        state.buildCount += 1
                        buildStarted.signal()
                        allowFinish.wait()
                        return "resolved"
                    },
                    storeCachedValue: { state.cached = $0 }
                ) {
                    resultsQueue.sync { state.results.append(value) }
                }
            }
        }

        buildStarted.wait()
        Thread.sleep(forTimeInterval: 0.02)
        allowFinish.signal()
        concurrentGroup.wait()

        #expect(state.buildCount == 1)
        #expect(state.results == ["resolved", "resolved"])
        #expect(state.cached == "resolved")
        #expect(state.inFlight == nil)
    }

    @Test
    func loadCachedGroupedValuePropagatesFailureWithoutCaching() {
        let queue = DispatchQueue(label: "test.grouped.failure")
        let state = GroupedState()

        #expect(throws: SampleError.buildFailed) {
            try InFlightOperationSupport.loadCachedGroupedValue(
                cacheKey: "failing-key",
                on: queue,
                cachedValue: { state.cached },
                existingInFlight: { state.inFlight },
                storeInFlight: { state.inFlight = $0 },
                missingResultError: SampleError.missing,
                build: {
                    state.buildCount += 1
                    throw SampleError.buildFailed
                },
                storeCachedValue: { state.cached = $0 }
            )
        }

        #expect(state.buildCount == 1)
        #expect(state.cached == nil)
        #expect(state.inFlight == nil)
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
