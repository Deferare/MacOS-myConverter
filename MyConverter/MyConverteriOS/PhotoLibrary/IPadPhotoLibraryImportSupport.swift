#if os(iOS)
import Foundation
import PhotosUI
import Synchronization
import UniformTypeIdentifiers

private nonisolated struct UncheckedSendableItemProvider: @unchecked Sendable {
    let provider: NSItemProvider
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
        completion: @escaping @MainActor ([URL]) -> Void
    ) {
        let group = DispatchGroup()
        let resolvedURLs = Mutex<[URL?]>(Array(repeating: nil, count: results.count))
        let isVideoKind = kind == .video || kind == .audio
        let fallbackExtension = kind.temporaryImportFallbackFileExtension

        for (index, result) in results.enumerated() {
            group.enter()
            let provider = result.itemProvider
            let typeIdentifier = preferredTypeIdentifier(for: provider)
            let sendableProvider = UncheckedSendableItemProvider(provider: provider)
            Self.resolveTemporaryURL(
                from: sendableProvider,
                typeIdentifier: typeIdentifier,
                isVideoKind: isVideoKind,
                fallbackExtension: fallbackExtension
            ) { url in
                if let url {
                    resolvedURLs.withLock { urls in
                        urls[index] = url
                    }
                }
                group.leave()
            }
        }

        group.notify(queue: .main) {
            let urls = resolvedURLs.withLock { urls in
                urls.compactMap { $0 }
            }
            Task { @MainActor in
                completion(urls)
            }
        }
    }

    nonisolated private static func resolveTemporaryURL(
        from itemProvider: UncheckedSendableItemProvider,
        typeIdentifier: String?,
        isVideoKind: Bool,
        fallbackExtension: String,
        completion: @escaping @Sendable (URL?) -> Void
    ) {
        guard let typeIdentifier else {
            completion(nil)
            return
        }

        let suggestedName = itemProvider.provider.suggestedName
        copyFileRepresentation(
            from: itemProvider.provider,
            typeIdentifier: typeIdentifier,
            suggestedName: suggestedName,
            fallbackExtension: fallbackExtension
        ) { copiedURL in
            if let copiedURL {
                completion(copiedURL)
                return
            }

            copyInPlaceFileRepresentation(
                from: itemProvider.provider,
                typeIdentifier: typeIdentifier,
                suggestedName: suggestedName,
                fallbackExtension: fallbackExtension
            ) { inPlaceCopiedURL in
                if let inPlaceCopiedURL {
                    completion(inPlaceCopiedURL)
                    return
                }

                // Avoid loading multi-hundred-MB videos completely into RAM via loadDataRepresentation.
                guard !isVideoKind else {
                    completion(nil)
                    return
                }

                copyDataRepresentation(
                    from: itemProvider.provider,
                    typeIdentifier: typeIdentifier,
                    suggestedName: suggestedName,
                    fallbackExtension: fallbackExtension,
                    completion: completion
                )
            }
        }
    }

    nonisolated private static func copyFileRepresentation(
        from provider: NSItemProvider,
        typeIdentifier: String,
        suggestedName: String?,
        fallbackExtension: String,
        completion: @escaping @Sendable (URL?) -> Void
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
                    typeIdentifier: typeIdentifier,
                    fallbackExtension: fallbackExtension
                )
                try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
                completion(destinationURL)
            } catch {
                completion(nil)
            }
        }
    }

    nonisolated private static func copyInPlaceFileRepresentation(
        from provider: NSItemProvider,
        typeIdentifier: String,
        suggestedName: String?,
        fallbackExtension: String,
        completion: @escaping @Sendable (URL?) -> Void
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
                    typeIdentifier: typeIdentifier,
                    fallbackExtension: fallbackExtension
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

    nonisolated private static func copyDataRepresentation(
        from provider: NSItemProvider,
        typeIdentifier: String,
        suggestedName: String?,
        fallbackExtension: String,
        completion: @escaping @Sendable (URL?) -> Void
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
                    typeIdentifier: typeIdentifier,
                    fallbackExtension: fallbackExtension
                )
                try data.write(to: destinationURL, options: .atomic)
                completion(destinationURL)
            } catch {
                completion(nil)
            }
        }
    }

    nonisolated private static func makeTemporaryImportURL(
        sourceURL: URL?,
        suggestedName: String?,
        typeIdentifier: String,
        fallbackExtension: String
    ) throws -> URL {
        let fileManager = FileManager.default
        let itemDirectory = ContentViewModel.managedPhotoLibraryImportRootURL
            .appendingPathComponent(UUID().uuidString, isDirectory: true)

        try fileManager.createDirectory(
            at: itemDirectory,
            withIntermediateDirectories: true,
            attributes: nil
        )

        let fileExtension = resolvedFileExtension(
            for: sourceURL,
            typeIdentifier: typeIdentifier,
            fallbackExtension: fallbackExtension
        )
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

    nonisolated private static func resolvedBaseName(sourceURL: URL?, suggestedName: String?) -> String {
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

    nonisolated private static func resolvedFileExtension(
        for sourceURL: URL?,
        typeIdentifier: String,
        fallbackExtension: String
    ) -> String? {
        let existingExtension = sourceURL?.pathExtension.trimmingCharacters(in: .whitespacesAndNewlines)
        if let existingExtension, !existingExtension.isEmpty {
            return existingExtension
        }

        return UTType(typeIdentifier)?.preferredFilenameExtension ?? fallbackExtension
    }
}
#endif
