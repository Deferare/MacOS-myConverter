import Foundation

extension OutputPathUtilities {
    nonisolated static func stageInputURL(for sourceURL: URL) throws -> URL {
        let fileManager = FileManager.default
        let stagingDirectory = workingDirectoryURL().appendingPathComponent("FFmpegInput", isDirectory: true)
        do {
            try fileManager.createDirectory(
                at: stagingDirectory,
                withIntermediateDirectories: true,
                attributes: nil
            )
        } catch {
            throw StagedInputError.stagingDirectoryCreationFailed(
                path: stagingDirectory.path,
                message: error.localizedDescription
            )
        }

        let baseName = sourceBaseName(for: sourceURL, fallback: "input")
        let stagedFilename = generatedFilenameComponent(
            baseName: baseName,
            fileExtension: sourceURL.pathExtension,
            suffix: "_\(UUID().uuidString)"
        )
        let stagedURL = stagingDirectory.appendingPathComponent(stagedFilename)

        do {
            return try SecurityScopedResourceAccess.withAccess(to: sourceURL) {
                let resolvedSourceURL = sourceURL.resolvingSymlinksInPath()
                do {
                    // Hard links avoid copying large media files when the source is on the same volume.
                    try fileManager.linkItem(at: resolvedSourceURL, to: stagedURL)
                } catch {
                    if fileManager.fileExists(atPath: stagedURL.path) {
                        try? fileManager.removeItem(at: stagedURL)
                    }
                    do {
                        try fileManager.copyItem(at: resolvedSourceURL, to: stagedURL)
                    } catch {
                        try? fileManager.removeItem(at: stagedURL)
                        throw error
                    }
                }
                return stagedURL
            }
        } catch {
            throw StagedInputError.stagingCopyFailed(
                sourcePath: sourceURL.path,
                destinationPath: stagedURL.path,
                message: error.localizedDescription
            )
        }
    }
}
