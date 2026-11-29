import Foundation
import XCTest
@testable import MyConverterCore

final class ConcurrencyAndCachingSupportTests: XCTestCase {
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

    func testLoadCachedGroupedValueDeduplicatesConcurrentBuilds() {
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

        XCTAssertEqual(state.buildCount, 1)
        XCTAssertEqual(state.results, ["resolved", "resolved"])
        XCTAssertEqual(state.cached, "resolved")
        XCTAssertNil(state.inFlight)
    }

    func testLoadCachedGroupedValuePropagatesFailureWithoutCaching() {
        let queue = DispatchQueue(label: "test.grouped.failure")
        let state = GroupedState()

        XCTAssertThrowsError(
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
        ) { error in
            XCTAssertEqual(error as? SampleError, .buildFailed)
        }

        XCTAssertEqual(state.buildCount, 1)
        XCTAssertNil(state.cached)
        XCTAssertNil(state.inFlight)
    }

    func testFFmpegStagingSupportReusesAndReleasesLeasesCleanly() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("FFmpegStagingSupportTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let inputURL = tempDir.appendingPathComponent("sample.mp4")
        try Data("sample-media-bytes".utf8).write(to: inputURL)

        let leaseA = try FFmpegStagingSupport.acquireLease(for: inputURL) { code, message in
            SampleError.stagingFailed(code, message)
        }
        let leaseB = try FFmpegStagingSupport.acquireLease(for: inputURL) { code, message in
            SampleError.stagingFailed(code, message)
        }

        XCTAssertEqual(leaseA.id, leaseB.id)
        XCTAssertEqual(leaseA.stagedURL, leaseB.stagedURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: leaseA.stagedURL.path))

        FFmpegStagingSupport.releaseLease(leaseA)
        XCTAssertTrue(FileManager.default.fileExists(atPath: leaseA.stagedURL.path))

        FFmpegStagingSupport.releaseLease(leaseB)
        if leaseA.ownsStagedFile && OutputPathUtilities.isManagedStagingFileURL(leaseA.stagedURL) {
            XCTAssertFalse(FileManager.default.fileExists(atPath: leaseA.stagedURL.path))
        }
    }
}
