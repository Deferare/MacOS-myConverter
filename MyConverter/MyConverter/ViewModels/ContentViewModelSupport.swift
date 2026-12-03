import Foundation
import UniformTypeIdentifiers

enum ContentViewModelSupport {
    private static let cachedFallbackVideoFormat = VideoFormatOption.fromFFmpegExtension("mp4", muxer: "mp4")
    private static let placeholderVideoEncoderCandidates: [VideoEncoderOption] = [.auto, .h264GPU, .h264CPU, .mpeg4CPU]
    private static let placeholderAudioEncoderCandidates: [AudioEncoderOption] = [.auto, .aac, .mp3]
    private static let cachedPlaceholderVideoFormats: [VideoFormatOption] = {
        let formats = VideoFormatOption.deduplicatedAndSorted(VideoFormatOption.avFoundationDefaultFormats)
        return formats.isEmpty ? [cachedFallbackVideoFormat] : formats
    }()
    private static let cachedDefaultVideoFormat: VideoFormatOption = {
        VideoFormatOption.defaultSelection(from: cachedPlaceholderVideoFormats) ?? cachedFallbackVideoFormat
    }()
    private static let cachedPlaceholderImageFormats = ImageFormatOption.deduplicatedAndSorted([
        ImageFormatOption.fromImageIOTypeIdentifier("public.png"),
        ImageFormatOption.fromImageIOTypeIdentifier("public.jpeg"),
        ImageFormatOption.fromImageIOTypeIdentifier("public.tiff")
    ])
    private static let cachedFallbackAudioFormat = AudioFormatOption.fromFFmpegExtension("m4a", muxer: "ipod")
    private static let cachedPlaceholderAudioFormats: [AudioFormatOption] = {
        let formats = AudioFormatOption.deduplicatedAndSorted(AudioFormatOption.ffmpegKnownFormats)
        return formats.isEmpty ? [cachedFallbackAudioFormat] : formats
    }()
    private static let cachedDefaultAudioFormat: AudioFormatOption = {
        AudioFormatOption.defaultSelection(from: cachedPlaceholderAudioFormats) ?? cachedFallbackAudioFormat
    }()

    static func placeholderVideoFormats() -> [VideoFormatOption] {
        cachedPlaceholderVideoFormats
    }

    static func defaultVideoFormat() -> VideoFormatOption {
        cachedDefaultVideoFormat
    }

    private static func placeholderEncoderOptions<Option: Equatable>(
        candidates: [Option],
        automaticOption: Option,
        isCompatible: (Option) -> Bool
    ) -> [Option] {
        let options = candidates.filter(isCompatible)
        return options.isEmpty ? [automaticOption] : options
    }

    static func placeholderVideoEncoders(for format: VideoFormatOption) -> [VideoEncoderOption] {
        if !format.supportsVideoEncoderSelection {
            return [.auto]
        }

        return placeholderEncoderOptions(
            candidates: placeholderVideoEncoderCandidates,
            automaticOption: .auto,
            isCompatible: { $0.isCompatible(with: format) }
        )
    }

    static func placeholderVideoAudioEncoders(for format: VideoFormatOption) -> [AudioEncoderOption] {
        guard format.supportsAudioTrack else { return [] }

        return placeholderEncoderOptions(
            candidates: placeholderAudioEncoderCandidates,
            automaticOption: .auto,
            isCompatible: { $0.isCompatible(with: format) }
        )
    }

    static func placeholderImageFormats() -> [ImageFormatOption] {
        cachedPlaceholderImageFormats
    }

    static func placeholderAudioFormats() -> [AudioFormatOption] {
        cachedPlaceholderAudioFormats
    }

    static func defaultAudioFormat() -> AudioFormatOption {
        cachedDefaultAudioFormat
    }

    static func placeholderAudioOutputEncoders(for format: AudioFormatOption) -> [AudioEncoderOption] {
        placeholderEncoderOptions(
            candidates: placeholderAudioEncoderCandidates,
            automaticOption: .auto,
            isCompatible: { $0.isCompatible(with: format) }
        )
    }
}

// MARK: - Analysis

extension ContentViewModelSupport {
    nonisolated static func labeledCapabilityMessage(_ message: String, for sourceURL: URL, totalCount: Int) -> String {
        guard totalCount > 1 else { return message }
        return "\(sourceURL.lastPathComponent): \(message)"
    }

    nonisolated static func joinedCapabilityMessages(_ messages: [String]) -> String? {
        var seen = Set<String>()
        var uniqueMessages: [String] = []

        for message in messages {
            let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if seen.insert(trimmed).inserted {
                uniqueMessages.append(trimmed)
            }
        }

        guard !uniqueMessages.isEmpty else { return nil }
        return uniqueMessages.joined(separator: "\n")
    }

    nonisolated static func intersectFormats<Format>(
        _ lhs: [Format],
        _ rhs: [Format],
        normalizedID: (Format) -> String
    ) -> [Format] {
        let rhsIDs = Set(rhs.map(normalizedID))
        return lhs.filter { rhsIDs.contains(normalizedID($0)) }
    }

    nonisolated static func clampedProgress(_ rawProgress: Double) -> Double {
        guard rawProgress.isFinite else { return 0 }
        return min(max(rawProgress, 0), 1)
    }
}

// MARK: - SourceSelection

extension ContentViewModelSupport {
    nonisolated static func sourceIdentifier(for url: URL) -> String {
        url.standardizedFileURL.path(percentEncoded: false)
    }

    nonisolated static func uniqueStandardizedURLs(_ urls: [URL]) -> [URL] {
        var seen = Set<String>()
        var unique: [URL] = []

        for url in urls {
            // Preserve the original URL object to keep any attached security scope.
            let key = sourceIdentifier(for: url)
            if seen.insert(key).inserted {
                unique.append(url)
            }
        }

        return unique
    }

    nonisolated static func reorderedURLsByMoving(_ draggedURL: URL, to targetURL: URL, in urls: [URL]) -> [URL]? {
        let draggedID = sourceIdentifier(for: draggedURL)
        let targetID = sourceIdentifier(for: targetURL)
        guard draggedID != targetID else { return nil }

        var reordered = urls
        var indicesBySourceID: [String: Int] = [:]
        indicesBySourceID.reserveCapacity(reordered.count)

        for (index, url) in reordered.enumerated() {
            indicesBySourceID[sourceIdentifier(for: url)] = index
        }

        guard
            let sourceIndex = indicesBySourceID[draggedID],
            let destinationIndex = indicesBySourceID[targetID],
            sourceIndex != destinationIndex
        else {
            return nil
        }

        let movedURL = reordered.remove(at: sourceIndex)
        reordered.insert(movedURL, at: destinationIndex)
        return reordered
    }
}

// MARK: - EncoderPreferences

extension ContentViewModelSupport {
    private static func firstPreferredOption<Option: Equatable>(
        in options: [Option],
        preferredOrder: [Option]
    ) -> Option? {
        guard !options.isEmpty else { return nil }
        return preferredOrder.first(where: options.contains) ?? options.first
    }

    private static func preferredAudioOutputEncoderOrder(for format: AudioFormatOption) -> [AudioEncoderOption] {
        switch format.fileExtension.lowercased() {
        case "m4a":
            return [.auto, .aac, .alac, .mp3]
        case "aac":
            return [.auto, .aac, .mp3]
        case "mp3":
            return [.auto, .mp3, .aac]
        case "caf":
            return [.auto, .pcm, .alac, .mp3]
        case "wav", "aiff", "aif":
            return [.auto, .pcm, .aac, .mp3]
        case "flac":
            return [.auto, .flac, .alac, .aac, .mp3]
        case "opus":
            return [.auto, .opus, .aac, .mp3]
        case "ogg", "oga":
            return [.auto, .opus, .vorbis, .flac]
        default:
            return [.auto, .aac, .alac, .mp3]
        }
    }

    static func preferredVideoEncoder(from options: [VideoEncoderOption]) -> VideoEncoderOption? {
        firstPreferredOption(in: options, preferredOrder: [.auto, .h264GPU, .h264CPU])
    }

    static func preferredAudioEncoder(from options: [AudioEncoderOption]) -> AudioEncoderOption? {
        firstPreferredOption(in: options, preferredOrder: [.auto, .aac])
    }

    static func preferredAudioOutputEncoder(
        for format: AudioFormatOption,
        from options: [AudioEncoderOption]
    ) -> AudioEncoderOption? {
        firstPreferredOption(
            in: options,
            preferredOrder: preferredAudioOutputEncoderOrder(for: format)
        )
    }
}

// MARK: - InputClassification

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
