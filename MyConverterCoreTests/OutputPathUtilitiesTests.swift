import Foundation
import Synchronization
import Testing
@testable import MyConverterCore

@Suite("OutputPathUtilities")
final class OutputPathUtilitiesTests {
    private let tempDirectory: URL

    init() throws {
        tempDirectory = URL.temporaryDirectory
            .appending(path: "MyConverterCoreTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: tempDirectory)
    }

    @Test
    func generatedFilenameComponentRespectsUTF8ByteLimit() {
        let longKoreanName = String(repeating: "가나다라마바사아자차", count: 20)
        let generated = OutputPathUtilities.generatedFilenameComponent(
            baseName: longKoreanName,
            fileExtension: "mp4",
            suffix: "_converted_1"
        )

        #expect(generated.hasSuffix("_converted_1.mp4"))
        #expect(generated.utf8.count <= 255)
    }

    @Test
    func reservedOutputAllocatorAvoidsCaseInsensitiveCollisions() {
        var allocator = OutputPathUtilities.ReservedOutputAllocator(
            outputDirectory: tempDirectory,
            checksDirectoryContents: false,
            isCaseSensitive: false
        )

        let first = allocator.reserveUniqueOutputURL(forBaseName: "Photo", fileExtension: "mp4")
        let second = allocator.reserveUniqueOutputURL(forBaseName: "photo", fileExtension: "MP4")
        let third = allocator.reserveUniqueOutputURL(forBaseName: "PHOTO", fileExtension: "mp4")

        #expect(first.lastPathComponent == "Photo.mp4")
        #expect(second.lastPathComponent == "photo_converted_1.MP4")
        #expect(third.lastPathComponent == "PHOTO_converted_2.mp4")
    }

    @Test
    func reservedOutputAllocatorJumpsPastPreexistingConvertedSuffixes() {
        let existingPaths: Set<String> = [
            tempDirectory.appending(path: "clip.mp4", directoryHint: .notDirectory).path(percentEncoded: false),
            tempDirectory.appending(path: "clip_converted_1.mp4", directoryHint: .notDirectory).path(percentEncoded: false),
            tempDirectory.appending(path: "clip_converted_42.mp4", directoryHint: .notDirectory).path(percentEncoded: false)
        ]
        var allocator = OutputPathUtilities.ReservedOutputAllocator(
            outputDirectory: tempDirectory,
            reservedPaths: existingPaths,
            checksDirectoryContents: false,
            isCaseSensitive: false
        )

        let next = allocator.reserveUniqueOutputURL(forBaseName: "clip", fileExtension: "mp4")
        #expect(next.lastPathComponent == "clip_converted_43.mp4")
    }

    @Test
    func nonDestructiveMoveOrCopyPreservesExistingFile() throws {
        let existing = tempDirectory.appending(path: "clip.mp4", directoryHint: .notDirectory)
        let source = tempDirectory.appending(path: ".working-clip.mp4", directoryHint: .notDirectory)
        try Data("original".utf8).write(to: existing)
        try Data("converted".utf8).write(to: source)

        let committed = try OutputPathUtilities.nonDestructiveMoveOrCopy(
            from: source,
            to: existing
        )

        #expect(committed.standardizedFileURL != existing.standardizedFileURL)
        #expect(try Data(contentsOf: existing) == Data("original".utf8))
        #expect(try Data(contentsOf: committed) == Data("converted".utf8))
        #expect(!FileManager.default.fileExists(atPath: source.path(percentEncoded: false)))
    }

    @Test
    func stageInputResolvesRelativeSymlinkAndReferenceCountsLease() throws {
        let mediaDir = tempDirectory.appending(path: "Media", directoryHint: .isDirectory)
        let linksDir = tempDirectory.appending(path: "Links", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: mediaDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: linksDir, withIntermediateDirectories: true)

        let realFile = mediaDir.appending(path: "sample.bin", directoryHint: .notDirectory)
        let payload = Data("hello-ffmpeg-staging".utf8)
        try payload.write(to: realFile)

        let relativeSymlink = linksDir.appending(path: "linked.bin", directoryHint: .notDirectory)
        try FileManager.default.createSymbolicLink(
            atPath: relativeSymlink.path(percentEncoded: false),
            withDestinationPath: "../Media/sample.bin"
        )

        let makeError: (Int32, String) -> Error = { _, message in
            FFmpegRuntimeError.unavailable(message)
        }
        let lease1 = try FFmpegStagingSupport.acquireLease(for: relativeSymlink, makeError: makeError)
        let lease2 = try FFmpegStagingSupport.acquireLease(for: relativeSymlink, makeError: makeError)

        #expect(lease1.stagedURL == lease2.stagedURL)
        #expect(try Data(contentsOf: lease1.stagedURL) == payload)

        FFmpegStagingSupport.releaseLease(lease1)
        #expect(FileManager.default.fileExists(atPath: lease1.stagedURL.path(percentEncoded: false)))

        FFmpegStagingSupport.releaseLease(lease2)
        #expect(!FileManager.default.fileExists(atPath: lease1.stagedURL.path(percentEncoded: false)))
    }

    @Test
    func cleanupOrphanedWorkingFilesPreservesCurrentSession() throws {
        let currentSessionDir = OutputPathUtilities.workingDirectoryURL()
        let activeFile = currentSessionDir.appending(path: "active-test-\(UUID().uuidString).tmp", directoryHint: .notDirectory)
        try Data("active".utf8).write(to: activeFile)
        defer { try? FileManager.default.removeItem(at: activeFile) }

        let workingRoot = currentSessionDir.deletingLastPathComponent()
        let staleSibling = workingRoot.appending(path: "session-stale-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: staleSibling, withIntermediateDirectories: true)

        OutputPathUtilities.cleanupOrphanedWorkingFiles()

        #expect(FileManager.default.fileExists(atPath: activeFile.path(percentEncoded: false)))
        #expect(!FileManager.default.fileExists(atPath: staleSibling.path(percentEncoded: false)))
    }

    @Test
    func directLeaseNeverDeletesUnmanagedSourceFileOnRelease() throws {
        let externalLikeFile = tempDirectory.appending(path: "external_movie.mkv", directoryHint: .notDirectory)
        try Data("precious-source-data".utf8).write(to: externalLikeFile)

        #expect(!OutputPathUtilities.isManagedStagingFileURL(externalLikeFile))

        let directLease = FFmpegStagingSupport.StagedInputLease(
            cacheKey: "direct-test-\(UUID().uuidString)",
            stagedURL: externalLikeFile,
            ownsStagedFile: false
        )
        FFmpegStagingSupport.leaseStore.withLock { store in
            store.activeLeases[directLease.cacheKey] = FFmpegStagingSupport.ActiveLease(
                lease: directLease,
                referenceCount: 1,
                retainedSecurityScopedURL: nil
            )
        }
        FFmpegStagingSupport.releaseLease(directLease)

        #expect(FileManager.default.fileExists(atPath: externalLikeFile.path(percentEncoded: false)))
    }

    @Test
    func nonRetryableStorageAndPermissionErrorsAreDetectedThroughUnderlyingChain() {
        let outOfSpace = CocoaError(.fileWriteOutOfSpace)
        let posixNoSpace = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))
        let wrappedPermission = NSError(
            domain: NSCocoaErrorDomain,
            code: CocoaError.fileWriteUnknown.rawValue,
            userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))]
        )
        let crossVolume = NSError(domain: NSPOSIXErrorDomain, code: Int(EXDEV))

        #expect(OutputPathUtilities.isNonRetryableStorageOrPermissionError(outOfSpace))
        #expect(OutputPathUtilities.isNonRetryableStorageOrPermissionError(posixNoSpace))
        #expect(OutputPathUtilities.isNonRetryableStorageOrPermissionError(wrappedPermission))
        #expect(!OutputPathUtilities.isNonRetryableStorageOrPermissionError(crossVolume))
    }
}
