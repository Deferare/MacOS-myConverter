import Foundation
import XCTest
@testable import MyConverterCore

final class OutputPathUtilitiesTests: XCTestCase {
    private var tempDirectory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MyConverterCoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDirectory {
            try? FileManager.default.removeItem(at: tempDirectory)
        }
        try super.tearDownWithError()
    }

    func testGeneratedFilenameComponentRespectsUTF8ByteLimit() {
        let longKoreanName = String(repeating: "가나다라마바사아자차", count: 20)
        let generated = OutputPathUtilities.generatedFilenameComponent(
            baseName: longKoreanName,
            fileExtension: "mp4",
            suffix: "_converted_1"
        )

        XCTAssertTrue(generated.hasSuffix("_converted_1.mp4"))
        XCTAssertLessThanOrEqual(generated.utf8.count, 255)
    }

    func testReservedOutputAllocatorAvoidsCaseInsensitiveCollisions() {
        var allocator = OutputPathUtilities.ReservedOutputAllocator(
            outputDirectory: tempDirectory,
            checksDirectoryContents: false,
            isCaseSensitive: false
        )

        let first = allocator.reserveUniqueOutputURL(forBaseName: "Photo", fileExtension: "mp4")
        let second = allocator.reserveUniqueOutputURL(forBaseName: "photo", fileExtension: "MP4")
        let third = allocator.reserveUniqueOutputURL(forBaseName: "PHOTO", fileExtension: "mp4")

        XCTAssertEqual(first.lastPathComponent, "Photo.mp4")
        XCTAssertEqual(second.lastPathComponent, "photo_converted_1.MP4")
        XCTAssertEqual(third.lastPathComponent, "PHOTO_converted_2.mp4")
    }

    func testNonDestructiveMoveOrCopyPreservesExistingFile() throws {
        let existing = tempDirectory.appendingPathComponent("clip.mp4")
        let source = tempDirectory.appendingPathComponent(".working-clip.mp4")
        try Data("original".utf8).write(to: existing)
        try Data("converted".utf8).write(to: source)

        let committed = try OutputPathUtilities.nonDestructiveMoveOrCopy(
            from: source,
            to: existing
        )

        XCTAssertNotEqual(committed.standardizedFileURL, existing.standardizedFileURL)
        XCTAssertEqual(try Data(contentsOf: existing), Data("original".utf8))
        XCTAssertEqual(try Data(contentsOf: committed), Data("converted".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
    }

    func testStageInputResolvesRelativeSymlinkAndReferenceCountsLease() throws {
        let mediaDir = tempDirectory.appendingPathComponent("Media", isDirectory: true)
        let linksDir = tempDirectory.appendingPathComponent("Links", isDirectory: true)
        try FileManager.default.createDirectory(at: mediaDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: linksDir, withIntermediateDirectories: true)

        let realFile = mediaDir.appendingPathComponent("sample.bin")
        let payload = Data("hello-ffmpeg-staging".utf8)
        try payload.write(to: realFile)

        let relativeSymlink = linksDir.appendingPathComponent("linked.bin")
        try FileManager.default.createSymbolicLink(
            atPath: relativeSymlink.path,
            withDestinationPath: "../Media/sample.bin"
        )

        let makeError: (Int32, String) -> Error = { _, message in
            FFmpegRuntimeError.unavailable(message)
        }
        let lease1 = try FFmpegStagingSupport.acquireLease(for: relativeSymlink, makeError: makeError)
        let lease2 = try FFmpegStagingSupport.acquireLease(for: relativeSymlink, makeError: makeError)

        XCTAssertEqual(lease1.stagedURL, lease2.stagedURL)
        XCTAssertEqual(try Data(contentsOf: lease1.stagedURL), payload)

        FFmpegStagingSupport.releaseLease(lease1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: lease1.stagedURL.path))

        FFmpegStagingSupport.releaseLease(lease2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: lease1.stagedURL.path))
    }

    func testCleanupOrphanedWorkingFilesPreservesCurrentSession() throws {
        let currentSessionDir = OutputPathUtilities.workingDirectoryURL()
        let activeFile = currentSessionDir.appendingPathComponent("active-test-\(UUID().uuidString).tmp")
        try Data("active".utf8).write(to: activeFile)
        defer { try? FileManager.default.removeItem(at: activeFile) }

        let workingRoot = currentSessionDir.deletingLastPathComponent()
        let staleSibling = workingRoot.appendingPathComponent("session-stale-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staleSibling, withIntermediateDirectories: true)

        OutputPathUtilities.cleanupOrphanedWorkingFiles()

        XCTAssertTrue(FileManager.default.fileExists(atPath: activeFile.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: staleSibling.path))
    }

    func testDirectLeaseNeverDeletesUnmanagedSourceFileOnRelease() throws {
        let externalLikeFile = tempDirectory.appendingPathComponent("external_movie.mkv")
        try Data("precious-source-data".utf8).write(to: externalLikeFile)

        XCTAssertFalse(OutputPathUtilities.isManagedStagingFileURL(externalLikeFile))

        let directLease = FFmpegStagingSupport.StagedInputLease(
            cacheKey: "direct-test-\(UUID().uuidString)",
            stagedURL: externalLikeFile,
            ownsStagedFile: false
        )
        FFmpegStagingSupport.leaseQueue.sync {
            FFmpegStagingSupport.activeLeases[directLease.cacheKey] = FFmpegStagingSupport.ActiveLease(
                lease: directLease,
                referenceCount: 1,
                retainedSecurityScopedURL: nil
            )
        }
        FFmpegStagingSupport.releaseLease(directLease)

        XCTAssertTrue(FileManager.default.fileExists(atPath: externalLikeFile.path))
    }
}
