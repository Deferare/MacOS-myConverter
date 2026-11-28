import UniformTypeIdentifiers

extension ContentViewModelSupport {
    nonisolated private static func isRegularFileCandidate(_ url: URL) -> Bool {
        guard !url.hasDirectoryPath else { return false }
        if let isDirectory = try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory,
           isDirectory {
            return false
        }
        return true
    }

    nonisolated static func inferredUTType(for url: URL) -> UTType? {
        let fileExtension = url.pathExtension.trimmingCharacters(in: .whitespacesAndNewlines)
        if !fileExtension.isEmpty,
           let byExtension = FormatOptionUtilities.cachedUTType(forFilenameExtension: fileExtension) {
            return byExtension
        }
        return try? url.resourceValues(forKeys: [.contentTypeKey]).contentType
    }

    nonisolated static func isVideoInputURL(_ url: URL) -> Bool {
        guard isRegularFileCandidate(url) else { return false }
        if let type = inferredUTType(for: url),
           type.conforms(to: .movie) || type.conforms(to: .video) {
            return true
        }
        return VideoFormatOption.isLikelyVideoFileExtension(url.pathExtension)
    }

    nonisolated static func isImageInputURL(_ url: URL) -> Bool {
        guard isRegularFileCandidate(url) else { return false }
        if let type = inferredUTType(for: url),
           type.conforms(to: .image) {
            return true
        }
        return ImageFormatOption.isLikelyImageFileExtension(url.pathExtension)
    }

    nonisolated static func isAudioInputURL(_ url: URL) -> Bool {
        guard isRegularFileCandidate(url) else { return false }
        if let type = inferredUTType(for: url),
           type.conforms(to: .audio) ||
            type.conforms(to: .movie) ||
            type.conforms(to: .video) ||
            type.conforms(to: .audiovisualContent) {
            return true
        }
        return AudioFormatOption.isLikelyAudioFileExtension(url.pathExtension) ||
            VideoFormatOption.isLikelyVideoFileExtension(url.pathExtension)
    }
}
