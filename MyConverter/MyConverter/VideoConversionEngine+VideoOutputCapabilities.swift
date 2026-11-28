import Foundation

extension VideoConversionEngine {
    nonisolated static func defaultOutputFormats() -> [VideoFormatOption] {
        let avFormats = VideoFormatOption.avFoundationDefaultFormats

        guard let runtime = ffmpegRuntime() else {
            return avFormats
        }

        if let cached = capabilityCacheQueue.sync(execute: { defaultVideoFormatsCache[runtime.cacheIdentity] }) {
            return cached
        }

        guard let introspection = ffmpegIntrospection(using: runtime) else {
            return avFormats
        }

        let discovered = ffmpegDiscoveredFormats(from: introspection)
        let candidates = VideoFormatOption.deduplicatedAndSorted(avFormats + VideoFormatOption.ffmpegKnownFormats + discovered)
        let supportedFFmpegFormats = candidates.filter { isFFmpegFormatSupported($0, introspection: introspection) }
        let resolved = VideoFormatOption.deduplicatedAndSorted(supportedFFmpegFormats + avFormats)
        capabilityCacheQueue.sync {
            defaultVideoFormatsCache[runtime.cacheIdentity] = resolved
        }
        return resolved
    }

    nonisolated static func availableVideoEncoders(for format: VideoFormatOption) -> [VideoEncoderOption] {
        if !format.supportsVideoEncoderSelection {
            return [.auto]
        }

        guard let runtime = ffmpegRuntime() else {
            return automaticOptionIfEnabled(.auto, enabled: true)
        }

        let cacheKey = makeCapabilityCacheKey(path: runtime.cacheIdentity, normalizedID: format.normalizedID)
        if let cached = capabilityCacheQueue.sync(execute: { videoEncoderOptionsCache[cacheKey] }) {
            return cached
        }

        guard let introspection = ffmpegIntrospection(using: runtime) else {
            return automaticOptionIfEnabled(.auto, enabled: format.avFileType != nil)
        }

        let resolved: [VideoEncoderOption]
        if isFFmpegFormatSupported(format, introspection: introspection) {
            var options: [VideoEncoderOption] = availableEncoderOptions(
                availableEncoders: introspection.videoEncoders,
                allowsAutomatic: format.allowsFFmpegAutomaticVideoCodec,
                automaticOption: .auto,
                isCompatible: { $0.isCompatible(with: format) },
                codecCandidates: { $0.codecCandidates }
            )
            if VideoEncoderOption.remux.isCompatible(with: format), !options.contains(.remux) {
                let insertIndex = options.first == .auto ? 1 : 0
                options.insert(.remux, at: min(insertIndex, options.count))
            }
            resolved = options
        } else {
            resolved = automaticOptionIfEnabled(.auto, enabled: format.avFileType != nil)
        }

        capabilityCacheQueue.sync {
            videoEncoderOptionsCache[cacheKey] = resolved
        }
        return resolved
    }

    nonisolated static func availableAudioEncoders(for format: VideoFormatOption) -> [AudioEncoderOption] {
        if !format.supportsAudioTrack {
            return []
        }

        guard let runtime = ffmpegRuntime() else {
            return automaticOptionIfEnabled(.auto, enabled: true)
        }

        let cacheKey = makeCapabilityCacheKey(path: runtime.cacheIdentity, normalizedID: format.normalizedID)
        if let cached = capabilityCacheQueue.sync(execute: { videoFormatAudioEncoderOptionsCache[cacheKey] }) {
            return cached
        }

        guard let introspection = ffmpegIntrospection(using: runtime) else {
            return automaticOptionIfEnabled(.auto, enabled: format.avFileType != nil)
        }

        let resolved: [AudioEncoderOption]
        if isFFmpegFormatSupported(format, introspection: introspection) {
            resolved = availableEncoderOptions(
                availableEncoders: introspection.audioEncoders,
                allowsAutomatic: format.allowsFFmpegAutomaticAudioCodec,
                automaticOption: .auto,
                isCompatible: { $0.isCompatible(with: format) },
                codecCandidates: { $0.codecCandidates }
            )
        } else {
            resolved = automaticOptionIfEnabled(.auto, enabled: format.avFileType != nil)
        }

        capabilityCacheQueue.sync {
            videoFormatAudioEncoderOptionsCache[cacheKey] = resolved
        }
        return resolved
    }
}
