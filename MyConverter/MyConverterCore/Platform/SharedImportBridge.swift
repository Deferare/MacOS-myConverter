import Foundation

nonisolated enum SharedImportBridge {
    static let appGroupIdentifier = "group.com.deferare.MyConverter"
    static let urlScheme = "myconverter"
    static let importHost = "import-shared"
    static let batchQueryItemName = "batch"

    static var sharedImportsRootURL: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)?
            .appending(path: "SharedImports", directoryHint: .isDirectory)
    }

    static func makeImportTriggerURL(batchID: String) -> URL? {
        var components = URLComponents()
        components.scheme = urlScheme
        components.host = importHost
        components.queryItems = [
            URLQueryItem(name: batchQueryItemName, value: batchID)
        ]
        return components.url
    }

    static func extractBatchID(from url: URL) -> String? {
        guard url.scheme?.lowercased() == urlScheme,
              url.host?.lowercased() == importHost,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let batchID = components.queryItems?.first(where: { $0.name == batchQueryItemName })?.value,
              UUID(uuidString: batchID) != nil else {
            return nil
        }
        return batchID
    }

    static func stripOrderingPrefix(from filename: String) -> String {
        let orderingPrefixPattern = /^\d{3,6}_(?=.+)/
        guard let match = filename.firstMatch(of: orderingPrefixPattern) else {
            return filename
        }
        let stripped = String(filename[match.range.upperBound...])
        return stripped.isEmpty ? filename : stripped
    }

    @concurrent
    static func consumeSharedBatchAsync(
        batchID: String,
        into destinationRootURL: URL
    ) async -> [URL] {
        consumeSharedBatch(batchID: batchID, into: destinationRootURL)
    }

    static func consumeSharedBatch(
        batchID: String,
        into destinationRootURL: URL
    ) -> [URL] {
        guard UUID(uuidString: batchID) != nil,
              let rootURL = sharedImportsRootURL?.standardizedFileURL else {
            return []
        }

        let batchDirectory = rootURL
            .appending(path: batchID, directoryHint: .isDirectory)
            .standardizedFileURL
        let rootPath = rootURL.path(percentEncoded: false)
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        guard batchDirectory.path(percentEncoded: false).hasPrefix(prefix) else {
            return []
        }

        return consumeBatchDirectory(batchDirectory, into: destinationRootURL)
    }

    static func consumeBatchDirectory(
        _ batchDirectory: URL,
        into destinationRootURL: URL,
        fileManager: FileManager = .default
    ) -> [URL] {
        defer {
            try? fileManager.removeItem(at: batchDirectory)
        }

        guard let entries = try? fileManager.contentsOfDirectory(
            at: batchDirectory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let sortedEntries = entries.sorted { $0.lastPathComponent < $1.lastPathComponent }
        var importedURLs: [URL] = []

        for sourceURL in sortedEntries {
            let itemDirectory = destinationRootURL
                .appending(path: UUID().uuidString, directoryHint: .isDirectory)
            let rawRestored = stripOrderingPrefix(from: sourceURL.lastPathComponent)
            let restoredFilename = (rawRestored == "." || rawRestored == ".." || rawRestored.contains("/"))
                ? sourceURL.lastPathComponent
                : rawRestored
            let isDirectory = (try? sourceURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory)
                ?? sourceURL.hasDirectoryPath
            let destinationURL = itemDirectory
                .appending(path: restoredFilename, directoryHint: isDirectory ? .isDirectory : .notDirectory)
            do {
                try fileManager.createDirectory(
                    at: itemDirectory,
                    withIntermediateDirectories: true,
                    attributes: nil
                )
                do {
                    try fileManager.moveItem(at: sourceURL, to: destinationURL)
                } catch {
                    try fileManager.copyItem(at: sourceURL, to: destinationURL)
                    try? fileManager.removeItem(at: sourceURL)
                }
                importedURLs.append(destinationURL)
            } catch {
                try? fileManager.removeItem(at: itemDirectory)
            }
        }

        return importedURLs
    }

    static func cleanupOrphanedSharedBatches(
        in rootURL: URL? = sharedImportsRootURL,
        olderThan maxAge: TimeInterval = 60 * 30,
        now: Date = Date(),
        fileManager: FileManager = .default
    ) {
        guard let rootURL,
              let entries = try? fileManager.contentsOfDirectory(
                  at: rootURL,
                  includingPropertiesForKeys: [.contentModificationDateKey, .creationDateKey],
                  options: [.skipsHiddenFiles]
              ) else {
            return
        }

        for entry in entries {
            let values = try? entry.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey])
            let timestamp = values?.contentModificationDate ?? values?.creationDate ?? .distantPast
            if now.timeIntervalSince(timestamp) >= maxAge {
                try? fileManager.removeItem(at: entry)
            }
        }
    }
}
