import Foundation

extension VideoConversionEngine {
    nonisolated static func defaultAudioOutputFormats() -> [AudioFormatOption] {
        let knownFormats = AudioFormatOption.ffmpegKnownFormats

        guard let runtime = ffmpegRuntime() else {
            return knownFormats
        }

        if let cached = capabilityCacheQueue.sync(execute: { defaultAudioFormatsCache[runtime.cacheIdentity] }) {
            return cached
        }

        guard let introspection = ffmpegIntrospection(using: runtime) else {
            return knownFormats
        }

        let discovered = ffmpegDiscoveredAudioFormats(from: introspection)
        let candidates = AudioFormatOption.deduplicatedAndSorted(knownFormats + discovered)
        let resolved = candidates.filter { isFFmpegAudioFormatSupported($0, introspection: introspection) }
        capabilityCacheQueue.sync {
            defaultAudioFormatsCache[runtime.cacheIdentity] = resolved
        }
        return resolved
    }

    nonisolated static func availableAudioEncoders(for format: AudioFormatOption) -> [AudioEncoderOption] {
        guard let runtime = ffmpegRuntime() else {
            return automaticOptionIfEnabled(.auto, enabled: format.allowsFFmpegAutomaticAudioCodec)
        }

        let cacheKey = makeCapabilityCacheKey(path: runtime.cacheIdentity, normalizedID: format.normalizedID)
        if let cached = capabilityCacheQueue.sync(execute: { audioFormatEncoderOptionsCache[cacheKey] }) {
            return cached
        }

        guard let introspection = ffmpegIntrospection(using: runtime) else {
            return []
        }

        let resolved: [AudioEncoderOption]
        if isFFmpegAudioFormatSupported(format, introspection: introspection) {
            resolved = availableEncoderOptions(
                availableEncoders: introspection.audioEncoders,
                allowsAutomatic: format.allowsFFmpegAutomaticAudioCodec,
                automaticOption: .auto,
                isCompatible: { $0.isCompatible(with: format) },
                codecCandidates: { $0.codecCandidates(for: format) }
            )
        } else {
            resolved = []
        }

        capabilityCacheQueue.sync {
            audioFormatEncoderOptionsCache[cacheKey] = resolved
        }
        return resolved
    }
}
