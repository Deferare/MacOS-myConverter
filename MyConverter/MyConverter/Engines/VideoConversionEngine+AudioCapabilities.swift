import Foundation

extension VideoConversionEngine {
    @concurrent static func sourceCapabilitiesForAudio(
        for inputURL: URL,
        runtimeProvider: any FFmpegRuntimeProviding = DefaultFFmpegRuntimeProvider()
    ) async -> AudioSourceCapabilities {
        let runtime = ffmpegRuntime(using: runtimeProvider)
        let cacheKey = makeSourceCapabilityCacheKey(for: inputURL, runtimeIdentity: runtime?.cacheIdentity)
        return await InFlightOperationSupport.loadCachedAsyncValue(
            cacheKey: cacheKey,
            on: sourceCapabilityCacheQueue,
            cachedValue: { audioSourceCapabilitiesCache[cacheKey] },
            existingInFlight: { audioSourceCapabilitiesInFlight[cacheKey] },
            storeInFlight: { audioSourceCapabilitiesInFlight[cacheKey] = $0 },
            build: {
                await resolveAudioSourceCapabilities(for: inputURL, runtime: runtime)
            },
            shouldCache: { $0.errorMessage == nil },
            storeCachedValue: {
                storeBoundedCacheValue($0, forKey: cacheKey, in: &audioSourceCapabilitiesCache)
            }
        )
    }

    nonisolated static func resolveAudioSourceCapabilities(
        for inputURL: URL,
        runtime: (any FFmpegRuntime)?
    ) async -> AudioSourceCapabilities {
        guard let runtime else {
            return makeAudioCapabilities(
                availableOutputFormats: [],
                errorMessage: String(localized: "Audio conversion requires ffmpeg, but ffmpeg was not found.")
            )
        }

        let defaultFormats = defaultAudioOutputFormats(using: runtime)
        guard !defaultFormats.isEmpty else {
            return makeAudioCapabilities(
                availableOutputFormats: [],
                errorMessage: String(localized: "No compatible audio output format is available with the current ffmpeg build.")
            )
        }

        let assetTrackProbe = await assetTrackProbe(for: inputURL)
        if assetTrackProbe.isReadable {
            if assetTrackProbe.hasAudioTrack {
                return makeAudioCapabilities(availableOutputFormats: defaultFormats)
            }

            return makeAudioCapabilities(
                availableOutputFormats: [],
                errorMessage: String(localized: "No audio track found in this source.")
            )
        }

        let hasAudioTrack = await ffmpegCanReadMappedStream(
            runtime: runtime,
            inputURL: inputURL,
            mapSpecifier: "0:a:0",
            frameArguments: ["-frames:a", "1"]
        )

        if hasAudioTrack {
            return makeAudioCapabilities(availableOutputFormats: defaultFormats)
        }

        return makeAudioCapabilities(
            availableOutputFormats: [],
            errorMessage: String(localized: "No readable audio track found in this source.")
        )
    }
}

// MARK: - AudioOutputCapabilities

extension VideoConversionEngine {
    nonisolated static func defaultAudioOutputFormats(
        using providedRuntime: (any FFmpegRuntime)? = nil
    ) -> [AudioFormatOption] {
        let knownFormats = AudioFormatOption.ffmpegKnownFormats

        guard let runtime = providedRuntime ?? ffmpegRuntime() else {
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
