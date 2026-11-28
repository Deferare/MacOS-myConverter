import Foundation

extension OutputPathUtilities {
    nonisolated static func canWriteDestinationAdjacentFiles(
        in outputDirectoryURL: URL
    ) -> Bool {
        #if os(iOS)
        return false
        #else
        guard ensureDirectoryExists(outputDirectoryURL) else {
            return false
        }

        let probeURL = outputDirectoryURL.appendingPathComponent(
            ".myconverter-probe-\(UUID().uuidString)"
        )
        do {
            let created = FileManager.default.createFile(
                atPath: probeURL.path,
                contents: Data(),
                attributes: nil
            )
            guard created else { return false }
            try removeFileIfExists(at: probeURL)
            return true
        } catch {
            try? removeFileIfExists(at: probeURL)
            return false
        }
        #endif
    }

    nonisolated static func prepareWorkingOutput(
        for sourceURL: URL,
        destinationURL: URL,
        canUseDestinationAdjacent: Bool? = nil
    ) -> PreparedWorkingOutput {
        #if os(iOS)
        return PreparedWorkingOutput(
            url: temporaryOutputURL(
                for: sourceURL,
                fileExtension: destinationURL.pathExtension
            ),
            strategy: .workingDirectoryFallback
        )
        #else
        if let canUseDestinationAdjacent {
            if canUseDestinationAdjacent {
                let outputDirectoryURL = destinationURL.deletingLastPathComponent()
                let tempURL = outputDirectoryURL.appendingPathComponent(
                    hiddenWorkingFilename(for: destinationURL)
                )
                return PreparedWorkingOutput(
                    url: tempURL,
                    strategy: .destinationAdjacent
                )
            }
        } else if let destinationAdjacent = destinationAdjacentTemporaryOutputURL(for: destinationURL) {
            return PreparedWorkingOutput(
                url: destinationAdjacent,
                strategy: .destinationAdjacent
            )
        }

        return PreparedWorkingOutput(
            url: temporaryOutputURL(
                for: sourceURL,
                fileExtension: destinationURL.pathExtension
            ),
            strategy: .workingDirectoryFallback
        )
        #endif
    }

    nonisolated static func commitPreparedOutput(
        from sourceURL: URL,
        to destinationURL: URL,
        strategy: WorkingOutputStrategy
    ) throws -> URL {
        let token = PerformanceSignpost.begin("FinalizeOutput", message: destinationURL.lastPathComponent)
        defer {
            PerformanceSignpost.end("FinalizeOutput", token: token, message: destinationURL.lastPathComponent)
        }

        let usesDestinationAdjacentRename =
            strategy == .destinationAdjacent &&
            sourceURL.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL ==
            destinationURL.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL

        if usesDestinationAdjacentRename {
            return try commitDestinationAdjacentOutput(
                from: sourceURL,
                to: destinationURL
            )
        }

        return try saveConvertedOutput(from: sourceURL, to: destinationURL)
    }

    nonisolated static func destinationAdjacentTemporaryOutputURL(
        for destinationURL: URL
    ) -> URL? {
        let outputDirectoryURL = destinationURL.deletingLastPathComponent()
        guard ensureDirectoryExists(outputDirectoryURL) else {
            return nil
        }

        let tempURL = outputDirectoryURL.appendingPathComponent(
            hiddenWorkingFilename(for: destinationURL)
        )

        do {
            let created = FileManager.default.createFile(
                atPath: tempURL.path,
                contents: Data(),
                attributes: nil
            )
            guard created else {
                return nil
            }
            try removeFileIfExists(at: tempURL)
            return tempURL
        } catch {
            try? removeFileIfExists(at: tempURL)
            return nil
        }
    }

    nonisolated static func commitDestinationAdjacentOutput(
        from sourceURL: URL,
        to destinationURL: URL
    ) throws -> URL {
        let fileManager = FileManager.default
        do {
            return try nonDestructiveMoveOrCopy(
                from: sourceURL,
                to: destinationURL,
                using: fileManager
            )
        } catch {
            throw saveOutputError(at: destinationURL, error)
        }
    }
}
