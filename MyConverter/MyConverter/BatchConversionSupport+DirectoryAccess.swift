import Foundation

extension BatchConversionSupport {
    nonisolated static func startBatchDirectoryAccess(
        outputDirectoryURL: URL,
        outputDirectoryAccessURL: URL? = nil
    ) -> (batchDirectoryURL: URL, shouldStopAccessing: Bool) {
        let accessURL = outputDirectoryAccessURL ?? outputDirectoryURL
        let shouldStopAccessing = accessURL.startAccessingSecurityScopedResource()
        return (accessURL, shouldStopAccessing)
    }

    nonisolated static func prepareBatchDirectoryAccess(
        sourceURLs: [URL],
        destinationURLsBySourceID: [String: URL],
        outputDirectoryAccessURL: URL? = nil
    ) -> PreparedBatchDirectoryAccess? {
        guard let firstSourceURL = sourceURLs.first else {
            return nil
        }
        let firstSourceID = ContentViewModelSupport.sourceIdentifier(for: firstSourceURL)
        guard let firstDestinationURL = destinationURLsBySourceID[firstSourceID] else {
            return nil
        }

        let initialDirectoryURL = firstDestinationURL.deletingLastPathComponent()
        let accessURL = outputDirectoryAccessURL ?? initialDirectoryURL
        let initialAccess = accessURL.startAccessingSecurityScopedResource()
        return .init(
            destinationURLsBySourceID: destinationURLsBySourceID,
            batchDirectoryURL: accessURL,
            shouldStopAccessing: initialAccess
        )
    }
}
