import Foundation

extension OutputPathUtilities {
    nonisolated private static let maxUniqueCommitAttempts = 128

    nonisolated static func removeFileIfExists(at url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            try FileManager.default.removeItem(at: url)
        }
    }

    nonisolated static func saveOutputError(
        at destinationURL: URL,
        _ error: Error
    ) -> SaveOutputError {
        .outputSaveFailed(
            path: destinationURL.path(percentEncoded: false),
            message: error.localizedDescription
        )
    }

    nonisolated static func isFileExistsError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain && nsError.code == CocoaError.fileWriteFileExists.rawValue {
            return true
        }
        if nsError.domain == NSPOSIXErrorDomain && nsError.code == Int(EEXIST) {
            return true
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error {
            return isFileExistsError(underlying)
        }
        return false
    }

    nonisolated static func isCrossVolumeError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSPOSIXErrorDomain && nsError.code == Int(EXDEV) {
            return true
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error {
            return isCrossVolumeError(underlying)
        }
        return false
    }

    nonisolated static func isNonRetryableStorageOrPermissionError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain {
            switch nsError.code {
            case CocoaError.fileWriteOutOfSpace.rawValue,
                 CocoaError.fileWriteNoPermission.rawValue,
                 CocoaError.fileReadNoPermission.rawValue,
                 CocoaError.fileWriteVolumeReadOnly.rawValue:
                return true
            default:
                break
            }
        }
        if nsError.domain == NSPOSIXErrorDomain {
            switch nsError.code {
            case Int(ENOSPC), Int(EACCES), Int(EPERM), Int(EROFS), Int(EIO), Int(ENXIO), Int(ENODEV):
                return true
            default:
                break
            }
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error {
            return isNonRetryableStorageOrPermissionError(underlying)
        }
        return false
    }

    nonisolated static func nonDestructiveMoveOrCopy(
        from sourceURL: URL,
        to destinationURL: URL,
        using fileManager: FileManager = .default
    ) throws -> URL {
        let directoryURL = destinationURL.deletingLastPathComponent()
        let baseName = sourceBaseName(for: destinationURL, fallback: "output")
        let fileExtension = destinationURL.pathExtension
        var allocator: ReservedOutputAllocator?
        var candidateURL = uniqueNonCollidingDestinationURL(for: destinationURL)

        func nextCandidateAfterCollision(_ collidingURL: URL) -> URL {
            if allocator == nil {
                allocator = ReservedOutputAllocator.preloaded(for: directoryURL)
            }
            allocator?.markOccupied(collidingURL)
            return allocator!.reserveUniqueOutputURL(
                forBaseName: baseName,
                fileExtension: fileExtension
            )
        }

        for attempt in 0..<maxUniqueCommitAttempts {
            do {
                try fileManager.moveItem(at: sourceURL, to: candidateURL)
                return candidateURL
            } catch where isFileExistsError(error) {
                guard attempt + 1 < maxUniqueCommitAttempts else {
                    throw CocoaError(.fileWriteFileExists)
                }
                candidateURL = nextCandidateAfterCollision(candidateURL)
                continue
            } catch where isCrossVolumeError(error) {
                // Cross-volume move: stage via sibling temp copy first so destination is never damaged.
                let stagedTempURL = directoryURL.appending(
                    path: hiddenWorkingFilename(for: candidateURL),
                    directoryHint: .notDirectory
                )
                do {
                    try fileManager.copyItem(at: sourceURL, to: stagedTempURL)
                } catch {
                    try? fileManager.removeItem(at: stagedTempURL)
                    throw error
                }

                do {
                    var finalTargetURL = candidateURL
                    for renameAttempt in 0..<maxUniqueCommitAttempts {
                        do {
                            try fileManager.moveItem(at: stagedTempURL, to: finalTargetURL)
                            try? fileManager.removeItem(at: sourceURL)
                            return finalTargetURL
                        } catch where isFileExistsError(error) {
                            guard renameAttempt + 1 < maxUniqueCommitAttempts else {
                                throw CocoaError(.fileWriteFileExists)
                            }
                            finalTargetURL = nextCandidateAfterCollision(finalTargetURL)
                            continue
                        }
                    }
                    try? fileManager.removeItem(at: stagedTempURL)
                    throw CocoaError(.fileWriteFileExists)
                } catch {
                    try? fileManager.removeItem(at: stagedTempURL)
                    throw error
                }
            }
        }

        throw CocoaError(.fileWriteFileExists)
    }

    nonisolated static func saveConvertedOutput(from sourceURL: URL, to destinationURL: URL) throws(SaveOutputError) -> URL {
        let resolvedSource = sourceURL.resolvingSymlinksInPath().standardizedFileURL
        let resolvedDestination = destinationURL.resolvingSymlinksInPath().standardizedFileURL
        if resolvedSource == resolvedDestination {
            return destinationURL
        }

        #if os(iOS)
        let targetURL = uniqueNonCollidingDestinationURL(for: destinationURL)
        var coordinationError: NSError?
        var fileOperationError: Error?
        var committedURL = targetURL
        let coordinator = NSFileCoordinator(filePresenter: nil)

        coordinator.coordinate(writingItemAt: targetURL, options: [], error: &coordinationError) { coordinatedDestinationURL in
            do {
                committedURL = try nonDestructiveMoveOrCopy(
                    from: sourceURL,
                    to: coordinatedDestinationURL
                )
            } catch where !isFileExistsError(error) && !isNonRetryableStorageOrPermissionError(error) {
                // External iOS File Providers (iCloud Drive, SMB, USB, third-party storage) may reject
                // cross-container `moveItem` or hidden dotfile staging with non-EXDEV errors; fall back
                // to a direct coordinated copy and remove the temporary working file afterward.
                let fallbackDirectory = coordinatedDestinationURL.deletingLastPathComponent()
                let fallbackBaseName = sourceBaseName(for: coordinatedDestinationURL, fallback: "output")
                let fallbackExt = coordinatedDestinationURL.pathExtension
                var fallbackAllocator: ReservedOutputAllocator?
                var fallbackURL = uniqueNonCollidingDestinationURL(for: coordinatedDestinationURL)
                var didCopy = false
                for attempt in 0..<maxUniqueCommitAttempts {
                    do {
                        try FileManager.default.copyItem(at: sourceURL, to: fallbackURL)
                        try? FileManager.default.removeItem(at: sourceURL)
                        committedURL = fallbackURL
                        didCopy = true
                        break
                    } catch where isFileExistsError(error) {
                        guard attempt + 1 < maxUniqueCommitAttempts else {
                            fileOperationError = CocoaError(.fileWriteFileExists)
                            break
                        }
                        if fallbackAllocator == nil {
                            fallbackAllocator = ReservedOutputAllocator.preloaded(for: fallbackDirectory)
                        }
                        fallbackAllocator?.markOccupied(fallbackURL)
                        fallbackURL = fallbackAllocator!.reserveUniqueOutputURL(
                            forBaseName: fallbackBaseName,
                            fileExtension: fallbackExt
                        )
                    } catch {
                        try? FileManager.default.removeItem(at: fallbackURL)
                        fileOperationError = error
                        break
                    }
                }
                if !didCopy && fileOperationError == nil {
                    fileOperationError = CocoaError(.fileWriteFileExists)
                }
            } catch {
                fileOperationError = error
            }
        }

        if let coordinationError {
            throw saveOutputError(at: targetURL, coordinationError)
        }

        if let fileOperationError {
            throw saveOutputError(at: targetURL, fileOperationError)
        }

        return committedURL
        #else
        do {
            return try nonDestructiveMoveOrCopy(from: sourceURL, to: destinationURL)
        } catch {
            throw saveOutputError(at: destinationURL, error)
        }
        #endif
    }
}

// MARK: - Commit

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

        let probeURL = outputDirectoryURL.appending(
            path: ".myconverter-probe-\(UUID().uuidString)",
            directoryHint: .notDirectory
        )
        do {
            let created = FileManager.default.createFile(
                atPath: probeURL.path(percentEncoded: false),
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
                let tempURL = outputDirectoryURL.appending(
                    path: hiddenWorkingFilename(for: destinationURL),
                    directoryHint: .notDirectory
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
    ) throws(SaveOutputError) -> URL {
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

        let tempURL = outputDirectoryURL.appending(
            path: hiddenWorkingFilename(for: destinationURL),
            directoryHint: .notDirectory
        )

        do {
            let created = FileManager.default.createFile(
                atPath: tempURL.path(percentEncoded: false),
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
    ) throws(SaveOutputError) -> URL {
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
