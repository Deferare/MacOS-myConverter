import AVFoundation
import Foundation

enum VideoConversionEngine {
    typealias ProgressHandler = @Sendable (Double) async -> Void

    nonisolated static let ffmpegIntrospectionCacheQueue = DispatchQueue(label: "myconverter.video.ffmpeg.introspection.cache")
    nonisolated(unsafe) static var ffmpegIntrospectionCache: [String: FFmpegIntrospection] = [:]
    nonisolated(unsafe) static var ffmpegIntrospectionInFlight: [String: InFlightGroupedResult<FFmpegIntrospection>] = [:]
    nonisolated static let capabilityCacheQueue = DispatchQueue(label: "myconverter.video.ffmpeg.capability.cache")
    nonisolated(unsafe) static var defaultVideoFormatsCache: [String: [VideoFormatOption]] = [:]
    nonisolated(unsafe) static var defaultAudioFormatsCache: [String: [AudioFormatOption]] = [:]
    nonisolated(unsafe) static var videoEncoderOptionsCache: [String: [VideoEncoderOption]] = [:]
    nonisolated(unsafe) static var videoFormatAudioEncoderOptionsCache: [String: [AudioEncoderOption]] = [:]
    nonisolated(unsafe) static var audioFormatEncoderOptionsCache: [String: [AudioEncoderOption]] = [:]
    nonisolated static let exportPresetCompatibilityCacheQueue = DispatchQueue(label: "myconverter.video.exportpreset.cache")
    nonisolated(unsafe) static var exportPresetCompatibilityCache = BoundedKeyedCache<[String]>(
        maxEntries: maxPerFileCacheEntries
    )
    nonisolated(unsafe) static var exportPresetCompatibilityInFlight: [String: InFlightContinuation<[String]>] = [:]
    nonisolated(unsafe) static var exportPresetAvailabilityCache = BoundedKeyedCache<Bool>(
        maxEntries: maxPerFileCacheEntries
    )
    nonisolated(unsafe) static var exportPresetAvailabilityInFlight: [String: InFlightContinuation<Bool>] = [:]
    nonisolated static let sourceCapabilityCacheQueue = DispatchQueue(label: "myconverter.video.source.capability.cache")
    nonisolated private static let maxPerFileCacheEntries = 512
    nonisolated(unsafe) static var videoSourceCapabilitiesCache = BoundedKeyedCache<VideoSourceCapabilities>(
        maxEntries: maxPerFileCacheEntries
    )
    nonisolated(unsafe) static var audioSourceCapabilitiesCache = BoundedKeyedCache<AudioSourceCapabilities>(
        maxEntries: maxPerFileCacheEntries
    )
    nonisolated(unsafe) static var assetTrackProbeCache = BoundedKeyedCache<AssetTrackProbe>(
        maxEntries: maxPerFileCacheEntries
    )
    nonisolated(unsafe) static var videoSourceCapabilitiesInFlight: [String: InFlightContinuation<VideoSourceCapabilities>] = [:]
    nonisolated(unsafe) static var audioSourceCapabilitiesInFlight: [String: InFlightContinuation<AudioSourceCapabilities>] = [:]
    nonisolated(unsafe) static var assetTrackProbeInFlight: [String: InFlightContinuation<AssetTrackProbe>] = [:]

    nonisolated static func storeBoundedCacheValue<Value>(
        _ value: Value,
        forKey key: String,
        in cache: inout BoundedKeyedCache<Value>
    ) {
        cache.insert(value, forKey: key)
    }
    nonisolated static let preferredExportPresets = [
        AVAssetExportPresetPassthrough,
        AVAssetExportPresetHighestQuality,
        AVAssetExportPresetMediumQuality,
        AVAssetExportPresetLowQuality
    ]

    struct PreparedSourceContext: Sendable {
        let sourceCapabilities: VideoSourceCapabilities
        let assetTrackProbe: AssetTrackProbe
        let candidatePresets: [String]?
        let stagedInputLease: FFmpegStagingSupport.StagedInputLease?
    }

    struct AssetTrackProbe: Sendable {
        let isReadable: Bool
        let hasVideoTrack: Bool
        let hasAudioTrack: Bool
        let durationSeconds: Double?

        nonisolated init(
            isReadable: Bool,
            hasVideoTrack: Bool,
            hasAudioTrack: Bool,
            durationSeconds: Double? = nil
        ) {
            self.isReadable = isReadable
            self.hasVideoTrack = hasVideoTrack
            self.hasAudioTrack = hasAudioTrack
            self.durationSeconds = durationSeconds
        }
    }

    nonisolated static func ffmpegRuntime(
        using runtimeProvider: any FFmpegRuntimeProviding = DefaultFFmpegRuntimeProvider()
    ) -> (any FFmpegRuntime)? {
        runtimeProvider.makeRuntime()
    }

    nonisolated static func ensureDistinctInputAndOutput(
        inputURL: URL,
        outputURL: URL
    ) throws {
        let resolvedInput = inputURL.resolvingSymlinksInPath().standardizedFileURL
        let resolvedOutput = outputURL.resolvingSymlinksInPath().standardizedFileURL
        if resolvedInput == resolvedOutput {
            throw ConversionError.outputSaveFailed(
                outputURL.path,
                "Output path cannot overwrite the input file in place."
            )
        }
    }

    nonisolated static func rethrowIfExportCancelled(_ error: Error) throws {
        if Task.isCancelled || error is CancellationError {
            throw ConversionError.exportCancelled
        }

        if case ConversionError.exportCancelled = error {
            throw ConversionError.exportCancelled
        }
    }
}
