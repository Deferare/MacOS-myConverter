#if os(iOS)
import Foundation
import PhotosUI
import UniformTypeIdentifiers

private final class ResolvedPhotoImportStorage: @unchecked Sendable {
    nonisolated(unsafe) var urls: [URL?]

    nonisolated init(count: Int) {
        self.urls = Array(repeating: nil, count: count)
    }
}

extension IPadPhotoLibraryPicker {
    func preferredTypeIdentifier(for provider: NSItemProvider) -> String? {
        if let matchingIdentifier = kind.preferredPhotoLibraryItemTypeIdentifiers.first(
            where: { provider.hasItemConformingToTypeIdentifier($0) }
        ) {
            return matchingIdentifier
        }

        return provider.registeredTypeIdentifiers.first
    }

    func resolveTemporaryURLs(
        from results: [PHPickerResult],
        completion: @escaping ([URL]) -> Void
    ) {
        let group = DispatchGroup()
        let lock = NSLock()
        let storage = ResolvedPhotoImportStorage(count: results.count)

        for (index, result) in results.enumerated() {
            group.enter()
            resolveTemporaryURL(from: result.itemProvider) { url in
                if let url {
                    lock.lock()
                    storage.urls[index] = url
                    lock.unlock()
                }
                group.leave()
            }
        }

        group.notify(queue: .main) {
            completion(storage.urls.compactMap { $0 })
        }
    }

    func resolveTemporaryURL(from provider: NSItemProvider, completion: @escaping (URL?) -> Void) {
        guard let typeIdentifier = preferredTypeIdentifier(for: provider) else {
            completion(nil)
            return
        }

        let suggestedName = provider.suggestedName
        copyFileRepresentation(
            from: provider,
            typeIdentifier: typeIdentifier,
            suggestedName: suggestedName
        ) { copiedURL in
            if let copiedURL {
                completion(copiedURL)
                return
            }

            copyInPlaceFileRepresentation(
                from: provider,
                typeIdentifier: typeIdentifier,
                suggestedName: suggestedName
            ) { inPlaceCopiedURL in
                if let inPlaceCopiedURL {
                    completion(inPlaceCopiedURL)
                    return
                }

                // Avoid loading multi-hundred-MB videos completely into RAM via loadDataRepresentation.
                guard kind != .video else {
                    completion(nil)
                    return
                }

                copyDataRepresentation(
                    from: provider,
                    typeIdentifier: typeIdentifier,
                    suggestedName: suggestedName,
                    completion: completion
                )
            }
        }
    }

    func copyFileRepresentation(
        from provider: NSItemProvider,
        typeIdentifier: String,
        suggestedName: String?,
        completion: @escaping (URL?) -> Void
    ) {
        provider.loadFileRepresentation(forTypeIdentifier: typeIdentifier) { sourceURL, error in
            guard let sourceURL else {
                _ = error
                completion(nil)
                return
            }

            do {
                let destinationURL = try makeTemporaryImportURL(
                    sourceURL: sourceURL,
                    suggestedName: suggestedName,
                    typeIdentifier: typeIdentifier
                )
                try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
                completion(destinationURL)
            } catch {
                completion(nil)
            }
        }
    }

    func copyInPlaceFileRepresentation(
        from provider: NSItemProvider,
        typeIdentifier: String,
        suggestedName: String?,
        completion: @escaping (URL?) -> Void
    ) {
        provider.loadInPlaceFileRepresentation(forTypeIdentifier: typeIdentifier) { sourceURL, _, error in
            guard let sourceURL else {
                _ = error
                completion(nil)
                return
            }

            do {
                let destinationURL = try makeTemporaryImportURL(
                    sourceURL: sourceURL,
                    suggestedName: suggestedName,
                    typeIdentifier: typeIdentifier
                )
                try SecurityScopedResourceAccess.withAccess(to: sourceURL) {
                    try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
                }
                completion(destinationURL)
            } catch {
                completion(nil)
            }
        }
    }

    func copyDataRepresentation(
        from provider: NSItemProvider,
        typeIdentifier: String,
        suggestedName: String?,
        completion: @escaping (URL?) -> Void
    ) {
        provider.loadDataRepresentation(forTypeIdentifier: typeIdentifier) { data, error in
            guard let data else {
                _ = error
                completion(nil)
                return
            }

            do {
                let destinationURL = try makeTemporaryImportURL(
                    sourceURL: nil,
                    suggestedName: suggestedName,
                    typeIdentifier: typeIdentifier
                )
                try data.write(to: destinationURL, options: .atomic)
                completion(destinationURL)
            } catch {
                completion(nil)
            }
        }
    }

    func makeTemporaryImportURL(
        sourceURL: URL?,
        suggestedName: String?,
        typeIdentifier: String
    ) throws -> URL {
        let fileManager = FileManager.default
        let itemDirectory = ContentViewModel.managedPhotoLibraryImportRootURL
            .appendingPathComponent(UUID().uuidString, isDirectory: true)

        try fileManager.createDirectory(
            at: itemDirectory,
            withIntermediateDirectories: true,
            attributes: nil
        )

        let fileExtension = resolvedFileExtension(for: sourceURL, typeIdentifier: typeIdentifier)
        let preferredStem = resolvedBaseName(
            sourceURL: sourceURL,
            suggestedName: suggestedName
        )
        let filename = OutputPathUtilities.generatedFilenameComponent(
            baseName: preferredStem,
            fileExtension: fileExtension ?? ""
        )

        return itemDirectory.appendingPathComponent(filename)
    }

    func resolvedBaseName(sourceURL: URL?, suggestedName: String?) -> String {
        let candidates: [String?] = [
            suggestedName,
            sourceURL?.deletingPathExtension().lastPathComponent
        ]

        for candidate in candidates {
            guard let candidate else { continue }
            let sanitized = candidate
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: ":", with: "_")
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

    func resolvedFileExtension(for sourceURL: URL?, typeIdentifier: String) -> String? {
        let existingExtension = sourceURL?.pathExtension.trimmingCharacters(in: .whitespacesAndNewlines)
        if let existingExtension, !existingExtension.isEmpty {
            return existingExtension
        }

        return UTType(typeIdentifier)?.preferredFilenameExtension ??
            kind.temporaryImportFallbackFileExtension
    }
}
#endif
