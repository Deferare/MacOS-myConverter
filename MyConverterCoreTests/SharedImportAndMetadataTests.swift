import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import MyConverterCore

@Suite("SharedImportAndMetadata")
struct SharedImportAndMetadataTests {
    @Test
    func stripOrderingPrefixRemovesThreeDigitSharePrefix() {
        #expect(SharedImportBridge.stripOrderingPrefix(from: "000_IMG_1234.MOV") == "IMG_1234.MOV")
        #expect(SharedImportBridge.stripOrderingPrefix(from: "042_clip.mp4") == "clip.mp4")
        #expect(SharedImportBridge.stripOrderingPrefix(from: "1234_keep.mp4") == "1234_keep.mp4")
        #expect(SharedImportBridge.stripOrderingPrefix(from: "plain.png") == "plain.png")
    }

    @Test
    func consumeBatchDirectoryPreservesOrderAndRestoresOriginalNames() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appending(path: "SharedImportTest-\(UUID().uuidString)", directoryHint: .isDirectory)
        let batchDir = tempRoot.appending(path: "batch", directoryHint: .isDirectory)
        let destDir = tempRoot.appending(path: "dest", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: batchDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        try Data("b".utf8).write(to: batchDir.appending(path: "001_alpha.mp4"))
        try Data("a".utf8).write(to: batchDir.appending(path: "000_zebra.mp4"))

        let consumed = SharedImportBridge.consumeBatchDirectory(batchDir, into: destDir)
        #expect(consumed.map(\.lastPathComponent) == ["zebra.mp4", "alpha.mp4"])
        #expect(!FileManager.default.fileExists(atPath: batchDir.path(percentEncoded: false)))
    }

    @Test
    func cleanupOrphanedSharedBatchesRemovesOnlyStaleEntries() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appending(path: "SharedCleanupTest-\(UUID().uuidString)", directoryHint: .isDirectory)
        let staleDir = tempRoot.appending(path: "stale", directoryHint: .isDirectory)
        let freshDir = tempRoot.appending(path: "fresh", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: staleDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: freshDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let now = Date()
        let oldDate = now.addingTimeInterval(-3600)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: staleDir.path(percentEncoded: false))

        SharedImportBridge.cleanupOrphanedSharedBatches(in: tempRoot, olderThan: 1800, now: now)

        #expect(!FileManager.default.fileExists(atPath: staleDir.path(percentEncoded: false)))
        #expect(FileManager.default.fileExists(atPath: freshDir.path(percentEncoded: false)))
    }

    @Test
    func expandImportedURLsRecursivelyExpandsDirectoriesAndSkipsHiddenFiles() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appending(path: "FolderExpandTest-\(UUID().uuidString)", directoryHint: .isDirectory)
        let nestedDir = tempRoot.appending(path: "sub", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: nestedDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let topFile = tempRoot.appending(path: "clip1.mp4")
        let nestedFile = nestedDir.appending(path: "clip2.mov")
        let hiddenFile = tempRoot.appending(path: ".hidden.mp4")
        try Data("1".utf8).write(to: topFile)
        try Data("2".utf8).write(to: nestedFile)
        try Data("3".utf8).write(to: hiddenFile)

        let expanded = OutputPathUtilities.expandImportedURLs([tempRoot])
        #expect(expanded.expandedDirectories.count == 1)
        #expect(expanded.files.map(\.lastPathComponent) == ["clip1.mp4", "clip2.mov"])
    }

    @Test
    func fileRowMetadataFormatterFormatsSizeComparisonAndDuration() {
        let reduced = FileRowMetadataFormatter.formatSizeComparison(
            sourceBytes: 10_000_000,
            outputBytes: 2_500_000
        )
        #expect(reduced?.contains("→") == true)
        #expect(reduced?.contains("%") == false)

        let increased = FileRowMetadataFormatter.formatSizeComparison(
            sourceBytes: 1_000_000,
            outputBytes: 1_200_000
        )
        #expect(increased?.contains("→") == true)
        #expect(increased?.contains("%") == false)

        #expect(FileRowMetadataFormatter.formatDuration(42) == "0:42")
        #expect(FileRowMetadataFormatter.formatDuration(3665) == "1:01:05")
        #expect(FileRowMetadataFormatter.formatDuration(0.2) == nil)
        #expect(FileRowMetadataFormatter.formatDimensions(width: 1920, height: 1080) == "1920×1080")
    }

    @Test
    func multiAudioStreamMetadataBlocksIncompatibleStreamCopy() {
        let probeOutput = """
        Input #0, matroska,webm, from 'movie.mkv':
          Stream #0:0: Video: h264 (High), yuv420p, 1920x1080, 24 fps
          Stream #0:1(eng): Audio: aac (LC), 48000 Hz, stereo, fltp, 192 kb/s
          Stream #0:2(jpn): Audio: dts (DTS-HD MA), 48000 Hz, 5.1(side), s32p
        """

        let metadata = FFmpegVideoEncodingSupport.parseSourceStreamMetadata(from: probeOutput)
        #expect(metadata.audioCodec == "aac")
        #expect(metadata.audioCodecs == ["aac", "dts"])
        #expect(FFmpegVideoEncodingSupport.canStreamCopyAudio(sourceCodec: metadata.audioCodec, toMuxer: "mp4"))
        #expect(!FFmpegVideoEncodingSupport.canStreamCopyAllAudio(sourceCodecs: metadata.audioCodecs, toMuxer: "mp4"))
        #expect(FFmpegVideoEncodingSupport.canStreamCopyAllAudio(sourceCodecs: metadata.audioCodecs, toMuxer: "matroska"))
    }

    @Test
    func diskSpacePreflightEvaluatesSufficiencyAgainstTempDirectory() throws {
        let tempFile = FileManager.default.temporaryDirectory
            .appending(path: "DiskPreflightTest-\(UUID().uuidString).bin")
        try Data(repeating: 0, count: 1024).write(to: tempFile)
        defer { try? FileManager.default.removeItem(at: tempFile) }

        let result = CloudAndStoragePreflight.checkDiskSpaceSufficiency(
            sourceURLs: [tempFile],
            outputDirectory: FileManager.default.temporaryDirectory,
            estimatedOutputMultiplier: 1.5,
            minimumHeadroomBytes: 1024
        )
        #expect(result.isSufficient)
        #expect(result.requiredBytes >= 2560)
    }

    @Test
    func extractBatchIDRejectsPathTraversalAndAcceptsValidUUID() throws {
        let validID = UUID().uuidString
        let validURL = try #require(SharedImportBridge.makeImportTriggerURL(batchID: validID))
        #expect(SharedImportBridge.extractBatchID(from: validURL) == validID)

        let traversalURL = try #require(SharedImportBridge.makeImportTriggerURL(batchID: "../etc"))
        #expect(SharedImportBridge.extractBatchID(from: traversalURL) == nil)

        let nonUUIDURL = try #require(SharedImportBridge.makeImportTriggerURL(batchID: "not-a-uuid"))
        #expect(SharedImportBridge.extractBatchID(from: nonUUIDURL) == nil)
    }

    @Test
    func fileRowMetadataLoaderAppliesEXIFOrientationForPortraitImageDimensions() async throws {
        let colorSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(
            CGContext(
                data: nil,
                width: 80,
                height: 40,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            )
        )
        let image = try #require(context.makeImage())

        let fileURL = FileManager.default.temporaryDirectory
            .appending(path: "PortraitOrientationTest-\(UUID().uuidString).jpg")
        defer { try? FileManager.default.removeItem(at: fileURL) }

        let destination = try #require(
            CGImageDestinationCreateWithURL(fileURL as CFURL, "public.jpeg" as CFString, 1, nil)
        )
        let properties: [CFString: Any] = [
            kCGImagePropertyOrientation: 6
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))

        let metadata = await FileRowMetadataLoader.loadSourceMetadata(for: fileURL)
        #expect(metadata.dimensionsText == "40×80")
    }
}
