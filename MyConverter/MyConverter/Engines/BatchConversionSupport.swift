import Foundation

enum BatchConversionSupport {
    static func skippedFilesSummary(prefix: String, entries: [String]) -> String? {
        guard !entries.isEmpty else { return nil }
        return ([prefix] + entries).joined(separator: "\n")
    }

    nonisolated static func prepareContext(
        sourceURLs: [URL],
        fileExtension: String,
        outputDirectoryURL: URL,
        outputDirectoryAccessURL: URL? = nil
    ) -> PreparedBatchConversionContext? {
        guard !sourceURLs.isEmpty else {
            return nil
        }

        let directoryAccess = startBatchDirectoryAccess(
            outputDirectoryURL: outputDirectoryURL,
            outputDirectoryAccessURL: outputDirectoryAccessURL
        )
        let stopAccessingBatchDirectory: @Sendable () -> Void = {
            if directoryAccess.shouldStopAccessing {
                directoryAccess.batchDirectoryURL.stopAccessingSecurityScopedResource()
            }
        }

        var destinationURLsBySourceID: [String: URL] = [:]
        var allocator = OutputPathUtilities.ReservedOutputAllocator.preloaded(for: outputDirectoryURL)
        for sourceURL in sourceURLs {
            let destinationURL = allocator.reserveUniqueOutputURL(
                forBaseName: OutputPathUtilities.sourceBaseName(for: sourceURL, fallback: "output"),
                fileExtension: fileExtension
            )
            destinationURLsBySourceID[ContentViewModelSupport.sourceIdentifier(for: sourceURL)] =
                destinationURL
        }

        let canUseDestinationAdjacent = OutputPathUtilities.canWriteDestinationAdjacentFiles(
            in: outputDirectoryURL
        )
        let preparedSources = sourceURLs.compactMap { sourceURL -> PreparedSourceConversion? in
            let sourceID = ContentViewModelSupport.sourceIdentifier(for: sourceURL)
            guard let destinationURL = destinationURLsBySourceID[sourceID] else {
                return nil
            }

            let preparedWorkingOutput = OutputPathUtilities.prepareWorkingOutput(
                for: sourceURL,
                destinationURL: destinationURL,
                canUseDestinationAdjacent: canUseDestinationAdjacent
            )

            return PreparedSourceConversion(
                sourceURL: sourceURL,
                sourceID: sourceID,
                destinationURL: destinationURL,
                destinationDirectoryAccessURL: directoryAccess.batchDirectoryURL,
                workingOutputURL: preparedWorkingOutput.url,
                workingOutputStrategy: preparedWorkingOutput.strategy
            )
        }

        guard preparedSources.count == sourceURLs.count else {
            stopAccessingBatchDirectory()
            return nil
        }

        return PreparedBatchConversionContext(
            preparedSources: preparedSources,
            outputDirectoryURL: directoryAccess.batchDirectoryURL,
            stopAccessingBatchDirectory: stopAccessingBatchDirectory
        )
    }

    nonisolated static func cleanupWorkingOutputIfNeeded(_ workingOutputURL: URL) {
        if FileManager.default.fileExists(atPath: workingOutputURL.path(percentEncoded: false)) {
            try? FileManager.default.removeItem(at: workingOutputURL)
        }
    }

    nonisolated static func savePreparedConvertedOutput(
        from sourceURL: URL,
        preparedSource: PreparedSourceConversion
    ) throws -> URL {
        return try SecurityScopedResourceAccess.withAccess(to: preparedSource.destinationDirectoryAccessURL) {
            try OutputPathUtilities.commitPreparedOutput(
                from: sourceURL,
                to: preparedSource.destinationURL,
                strategy: preparedSource.workingOutputStrategy
            )
        }
    }
}

// MARK: - DirectoryAccess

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
