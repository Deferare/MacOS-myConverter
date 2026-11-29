#if os(iOS)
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
              !batchID.isEmpty else {
            return nil
        }
        return batchID
    }

    static func consumeSharedBatch(
        batchID: String,
        into destinationRootURL: URL
    ) -> [URL] {
        guard let batchDirectory = sharedImportsRootURL?
            .appending(path: batchID, directoryHint: .isDirectory) else {
            return []
        }

        let fileManager = FileManager.default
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
            let destinationURL = itemDirectory
                .appending(path: sourceURL.lastPathComponent, directoryHint: .notDirectory)
            do {
                try fileManager.createDirectory(
                    at: itemDirectory,
                    withIntermediateDirectories: true,
                    attributes: nil
                )
                try fileManager.moveItem(at: sourceURL, to: destinationURL)
                importedURLs.append(destinationURL)
            } catch {
                try? fileManager.removeItem(at: itemDirectory)
            }
        }

        return importedURLs
    }
}
#endif
