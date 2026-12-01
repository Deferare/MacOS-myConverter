import AVFoundation
import Foundation
import Synchronization

extension VideoConversionEngine {
    nonisolated static func ffmpegIntrospection(using runtime: any FFmpegRuntime) -> FFmpegIntrospection? {
        try? inspectFFmpeg(using: runtime)
    }

    nonisolated static func supportedIntrospection(
        using runtime: any FFmpegRuntime,
        for format: VideoFormatOption
    ) -> FFmpegIntrospection? {
        guard let introspection = ffmpegIntrospection(using: runtime),
              isFFmpegFormatSupported(format, introspection: introspection) else {
            return nil
        }

        return introspection
    }

    nonisolated static func supportedIntrospection(
        using runtime: any FFmpegRuntime,
        for format: AudioFormatOption
    ) -> FFmpegIntrospection? {
        guard let introspection = ffmpegIntrospection(using: runtime),
              isFFmpegAudioFormatSupported(format, introspection: introspection) else {
            return nil
        }

        return introspection
    }

    nonisolated static func automaticOptionIfEnabled<Option>(
        _ option: Option,
        enabled: Bool
    ) -> [Option] {
        enabled ? [option] : []
    }

    nonisolated static func availableEncoderOptions<Option: CaseIterable & Equatable>(
        availableEncoders: Set<String>,
        allowsAutomatic: Bool,
        automaticOption: Option,
        isCompatible: (Option) -> Bool,
        codecCandidates: (Option) -> [String]
    ) -> [Option] {
        let explicitOptions = Array(Option.allCases).filter { option in
            guard option != automaticOption else { return false }
            return isCompatible(option) &&
                codecCandidates(option).contains(where: availableEncoders.contains)
        }

        return resolvedEncoderOptions(
            explicitOptions: explicitOptions,
            allowsAutomatic: allowsAutomatic,
            automaticOption: automaticOption
        )
    }

    nonisolated static func resolvedEncoderOptions<Option: Equatable>(
        explicitOptions: [Option],
        allowsAutomatic: Bool,
        automaticOption: Option
    ) -> [Option] {
        guard allowsAutomatic, !explicitOptions.isEmpty else {
            return explicitOptions
        }
        return [automaticOption] + explicitOptions
    }

    nonisolated static func makeCapabilityCacheKey(path: String, normalizedID: String) -> String {
        "\(path)|\(normalizedID)"
    }
}

// MARK: - SourceCapabilitySupport

extension VideoConversionEngine {
    nonisolated static func makeSourceCapabilityCacheKey(for inputURL: URL, runtimeIdentity: String?) -> String {
        let fingerprint = SecurityScopedResourceAccess.withAccess(to: inputURL) {
            OutputPathUtilities.fileFingerprint(for: inputURL)
        }
        return "\(fingerprint)|\(runtimeIdentity ?? "none")"
    }

    nonisolated static func makeVideoCapabilities(
        availableOutputFormats: [VideoFormatOption],
        warningMessage: String? = nil,
        errorMessage: String? = nil
    ) -> VideoSourceCapabilities {
        VideoSourceCapabilities(
            availableOutputFormats: availableOutputFormats,
            warningMessage: warningMessage,
            errorMessage: errorMessage
        )
    }

    nonisolated static func makeAudioCapabilities(
        availableOutputFormats: [AudioFormatOption],
        warningMessage: String? = nil,
        errorMessage: String? = nil
    ) -> AudioSourceCapabilities {
        AudioSourceCapabilities(
            availableOutputFormats: availableOutputFormats,
            warningMessage: warningMessage,
            errorMessage: errorMessage
        )
    }
}

// MARK: - SourceCapabilities

extension VideoConversionEngine {
    @concurrent static func sourceCapabilities(
        for inputURL: URL,
        stagedInputLease: FFmpegStagingSupport.StagedInputLease? = nil,
        runtimeProvider: any FFmpegRuntimeProviding = DefaultFFmpegRuntimeProvider()
    ) async -> VideoSourceCapabilities {
        let runtime = ffmpegRuntime(using: runtimeProvider)
        let cacheKey = makeSourceCapabilityCacheKey(for: inputURL, runtimeIdentity: runtime?.cacheIdentity)
        return await InFlightOperationSupport.loadCachedAsyncValue(
            using: sourceCapabilityCache,
            cachedValue: { $0.videoCapabilities[cacheKey] },
            existingInFlight: { $0.videoCapabilitiesInFlight[cacheKey] },
            storeInFlight: { $0.videoCapabilitiesInFlight[cacheKey] = $1 },
            build: {
                await resolveVideoSourceCapabilities(
                    for: inputURL,
                    runtime: runtime,
                    stagedInputLease: stagedInputLease
                )
            },
            shouldCache: { $0.errorMessage == nil },
            storeCachedValue: { state, value in
                storeBoundedCacheValue(value, forKey: cacheKey, in: &state.videoCapabilities)
            }
        )
    }

    nonisolated static func resolveVideoSourceCapabilities(
        for inputURL: URL,
        runtime: (any FFmpegRuntime)?,
        stagedInputLease: FFmpegStagingSupport.StagedInputLease?
    ) async -> VideoSourceCapabilities {
        let ffmpegAvailable = runtime != nil
        let defaultFormats = defaultOutputFormats(using: runtime)
        let assetTrackProbe = await assetTrackProbe(for: inputURL)

        if assetTrackProbe.isDRMProtected {
            return makeVideoCapabilities(
                availableOutputFormats: [],
                errorMessage: String(localized: "This file is DRM-protected and cannot be converted.")
            )
        }

        if assetTrackProbe.isReadable {
            guard assetTrackProbe.hasVideoTrack else {
                return makeVideoCapabilities(
                    availableOutputFormats: [],
                    errorMessage: String(localized: "No video track found in this source.")
                )
            }

            if ffmpegAvailable {
                return makeVideoCapabilities(availableOutputFormats: defaultFormats)
            }

            let asset = AVURLAsset(url: inputURL)
            let avSupported = await supportedOutputFormatsWithAVFoundation(for: asset)
            if avSupported.isEmpty {
                return makeVideoCapabilities(
                    availableOutputFormats: [],
                    errorMessage: String(localized: "No compatible output container is available for this source.")
                )
            }

            return makeVideoCapabilities(availableOutputFormats: avSupported)
        }

        if let runtime {
            let hasVideoTrack = await ffmpegCanReadMappedStream(
                runtime: runtime,
                inputURL: inputURL,
                stagedInputLease: stagedInputLease,
                mapSpecifier: "0:V:0",
                frameArguments: ["-frames:v", "1"]
            )

            if !hasVideoTrack {
                return makeVideoCapabilities(
                    availableOutputFormats: [],
                    errorMessage: String(localized: "No readable video track found in this source.")
                )
            }

            return makeVideoCapabilities(availableOutputFormats: defaultFormats)
        }

        return makeVideoCapabilities(
            availableOutputFormats: [],
            errorMessage: String(localized: "This source cannot be opened by AVFoundation and ffmpeg is unavailable.")
        )
    }
}

// MARK: - VideoOutputCapabilities

extension VideoConversionEngine {
    nonisolated static func defaultOutputFormats(
        runtimeProvider: any FFmpegRuntimeProviding = DefaultFFmpegRuntimeProvider()
    ) -> [VideoFormatOption] {
        defaultOutputFormats(using: ffmpegRuntime(using: runtimeProvider))
    }

    nonisolated static func defaultOutputFormats(
        using providedRuntime: (any FFmpegRuntime)?
    ) -> [VideoFormatOption] {
        let avFormats = VideoFormatOption.avFoundationDefaultFormats

        guard let runtime = providedRuntime else {
            return avFormats
        }

        if let cached = capabilityCache.withLock({ $0.defaultVideoFormats[runtime.cacheIdentity] }) {
            return cached
        }

        guard let introspection = ffmpegIntrospection(using: runtime) else {
            return avFormats
        }

        let discovered = ffmpegDiscoveredFormats(from: introspection)
        let candidates = VideoFormatOption.deduplicatedAndSorted(avFormats + VideoFormatOption.ffmpegKnownFormats + discovered)
        let supportedFFmpegFormats = candidates.filter { isFFmpegFormatSupported($0, introspection: introspection) }
        let resolved = VideoFormatOption.deduplicatedAndSorted(supportedFFmpegFormats + avFormats)
        capabilityCache.withLock {
            $0.defaultVideoFormats[runtime.cacheIdentity] = resolved
        }
        return resolved
    }

    nonisolated static func availableVideoEncoders(
        for format: VideoFormatOption,
        runtimeProvider: any FFmpegRuntimeProviding = DefaultFFmpegRuntimeProvider()
    ) -> [VideoEncoderOption] {
        if !format.supportsVideoEncoderSelection {
            return [.auto]
        }

        guard let runtime = ffmpegRuntime(using: runtimeProvider) else {
            return automaticOptionIfEnabled(.auto, enabled: true)
        }

        let cacheKey = makeCapabilityCacheKey(path: runtime.cacheIdentity, normalizedID: format.normalizedID)
        if let cached = capabilityCache.withLock({ $0.videoEncoderOptions[cacheKey] }) {
            return cached
        }

        guard let introspection = ffmpegIntrospection(using: runtime) else {
            return automaticOptionIfEnabled(.auto, enabled: format.avFileType != nil)
        }

        var resolved: [VideoEncoderOption]
        if isFFmpegFormatSupported(format, introspection: introspection) {
            resolved = availableEncoderOptions(
                availableEncoders: introspection.videoEncoders,
                allowsAutomatic: format.allowsFFmpegAutomaticVideoCodec,
                automaticOption: .auto,
                isCompatible: { $0.isCompatible(with: format) },
                codecCandidates: { $0.codecCandidates }
            )
        } else {
            resolved = automaticOptionIfEnabled(.auto, enabled: format.avFileType != nil)
        }
        #if os(iOS)
        if !VideoConversionEngine.supportsIOSHardwareProResEncoding() {
            resolved.removeAll { $0 == .proresGPU }
        }
        #endif

        capabilityCache.withLock {
            $0.videoEncoderOptions[cacheKey] = resolved
        }
        return resolved
    }

    nonisolated static func availableAudioEncoders(
        for format: VideoFormatOption,
        runtimeProvider: any FFmpegRuntimeProviding = DefaultFFmpegRuntimeProvider()
    ) -> [AudioEncoderOption] {
        if !format.supportsAudioTrack {
            return []
        }

        guard let runtime = ffmpegRuntime(using: runtimeProvider) else {
            return automaticOptionIfEnabled(.auto, enabled: true)
        }

        let cacheKey = makeCapabilityCacheKey(path: runtime.cacheIdentity, normalizedID: format.normalizedID)
        if let cached = capabilityCache.withLock({ $0.videoFormatAudioEncoderOptions[cacheKey] }) {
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

        capabilityCache.withLock {
            $0.videoFormatAudioEncoderOptions[cacheKey] = resolved
        }
        return resolved
    }
}
