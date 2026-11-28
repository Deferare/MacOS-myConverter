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
}
