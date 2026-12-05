#if os(iOS)
import CoreTransferable
import Foundation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

nonisolated enum IPadPhotoLibraryImporter {
    nonisolated struct ImportedMediaFile: Transferable, Sendable {
        let url: URL

        nonisolated static var transferRepresentation: some TransferRepresentation {
            FileRepresentation(importedContentType: .movie) { received in
                try Self.copyReceivedFile(received.file, fallbackExtension: "mov")
            }
            FileRepresentation(importedContentType: .video) { received in
                try Self.copyReceivedFile(received.file, fallbackExtension: "mov")
            }
            FileRepresentation(importedContentType: .audiovisualContent) { received in
                try Self.copyReceivedFile(received.file, fallbackExtension: "mov")
            }
            FileRepresentation(importedContentType: .image) { received in
                try Self.copyReceivedFile(received.file, fallbackExtension: "jpg")
            }
            FileRepresentation(importedContentType: .audio) { received in
                try Self.copyReceivedFile(received.file, fallbackExtension: "m4a")
            }
            FileRepresentation(importedContentType: .folder) { received in
                try Self.copyReceivedFile(received.file, fallbackExtension: "")
            }
            FileRepresentation(importedContentType: .item) { received in
                try Self.copyReceivedFile(received.file, fallbackExtension: "bin")
            }
            ProxyRepresentation { (url: URL) in
                guard url.isFileURL else {
                    throw CocoaError(.fileReadUnsupportedScheme)
                }
                return Self(url: url)
            }
        }

        private static func copyReceivedFile(
            _ sourceURL: URL,
            fallbackExtension: String
        ) throws -> Self {
            try SecurityScopedResourceAccess.withAccess(to: sourceURL) {
                let isDirectory = (try? sourceURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? sourceURL.hasDirectoryPath
                let destinationURL: URL
                if isDirectory {
                    destinationURL = try IPadPhotoLibraryImporter.makeTemporaryImportDirectoryURL(
                        sourceURL: sourceURL
                    )
                } else {
                    destinationURL = try IPadPhotoLibraryImporter.makeTemporaryImportURL(
                        sourceURL: sourceURL,
                        fallbackExtension: fallbackExtension
                    )
                }
                do {
                    try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
                    return Self(url: destinationURL)
                } catch {
                    try? FileManager.default.removeItem(at: destinationURL.deletingLastPathComponent())
                    throw error
                }
            }
        }
    }

    @concurrent static func resolveTemporaryURLs(
        from items: [PhotosPickerItem],
        fallbackExtension: String
    ) async -> [URL] {
        guard !items.isEmpty else { return [] }

        let maxConcurrentImports = min(max(4, ProcessInfo.processInfo.activeProcessorCount), 6)
        return await withTaskGroup(
            of: (Int, URL?).self,
            returning: [URL].self
        ) { group in
            var nextIndex = 0
            var resolved: [(Int, URL)] = []
            resolved.reserveCapacity(items.count)

            func enqueueNext() {
                guard !Task.isCancelled, nextIndex < items.count else { return }
                let index = nextIndex
                let item = items[index]
                nextIndex += 1
                group.addTask {
                    let url = await loadTemporaryURL(
                        from: item,
                        fallbackExtension: fallbackExtension
                    )
                    return (index, url)
                }
            }

            for _ in 0..<min(maxConcurrentImports, items.count) {
                enqueueNext()
            }

            for await (index, url) in group {
                if let url {
                    resolved.append((index, url))
                }
                enqueueNext()
            }

            return resolved
                .sorted { $0.0 < $1.0 }
                .map(\.1)
        }
    }

    private static func loadTemporaryURL(
        from item: PhotosPickerItem,
        fallbackExtension: String
    ) async -> URL? {
        if let imported = try? await item.loadTransferable(type: ImportedMediaFile.self) {
            return imported.url
        }

        // Fallback to in-memory Data only for images when FileRepresentation is unavailable.
        let isImageLike = item.supportedContentTypes.contains { $0.conforms(to: .image) }
        guard isImageLike,
              let data = try? await item.loadTransferable(type: Data.self) else {
            return nil
        }

        let preferredExtension = item.supportedContentTypes
            .compactMap(\.preferredFilenameExtension)
            .first ?? fallbackExtension

        var destinationURL: URL?
        do {
            let targetURL = try makeTemporaryImportURL(
                sourceURL: nil,
                fallbackExtension: preferredExtension
            )
            destinationURL = targetURL
            try data.write(to: targetURL, options: .atomic)
            return targetURL
        } catch {
            if let destinationURL {
                try? FileManager.default.removeItem(at: destinationURL.deletingLastPathComponent())
            }
            return nil
        }
    }

    static func makeTemporaryImportURL(
        sourceURL: URL?,
        fallbackExtension: String
    ) throws -> URL {
        let fileManager = FileManager.default
        let itemDirectory = ContentViewModel.managedPhotoLibraryImportRootURL
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)

        try fileManager.createDirectory(
            at: itemDirectory,
            withIntermediateDirectories: true,
            attributes: nil
        )

        let existingExtension = sourceURL?.pathExtension.trimmingCharacters(in: .whitespacesAndNewlines)
        let fileExtension = if let existingExtension, !existingExtension.isEmpty {
            existingExtension
        } else {
            fallbackExtension
        }
        let preferredStem = resolvedBaseName(sourceURL: sourceURL)
        let filename = OutputPathUtilities.generatedFilenameComponent(
            baseName: preferredStem,
            fileExtension: fileExtension
        )

        return itemDirectory.appending(path: filename, directoryHint: .notDirectory)
    }

    static func makeTemporaryImportDirectoryURL(sourceURL: URL) throws -> URL {
        let fileManager = FileManager.default
        let itemDirectory = ContentViewModel.managedPhotoLibraryImportRootURL
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)

        try fileManager.createDirectory(
            at: itemDirectory,
            withIntermediateDirectories: true,
            attributes: nil
        )

        let directoryName = resolvedBaseName(sourceURL: sourceURL)
        return itemDirectory.appending(path: directoryName, directoryHint: .isDirectory)
    }

    private static func resolvedBaseName(sourceURL: URL?) -> String {
        if let candidate = sourceURL?.deletingPathExtension().lastPathComponent {
            let sanitized = candidate
                .replacing("/", with: "_")
                .replacing(":", with: "_")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !sanitized.isEmpty, sanitized != ".", sanitized != ".." {
                return OutputPathUtilities.normalizedGeneratedBaseName(
                    sanitized,
                    fallback: UUID().uuidString
                )
            }
        }

        return UUID().uuidString
    }
}
#endif
