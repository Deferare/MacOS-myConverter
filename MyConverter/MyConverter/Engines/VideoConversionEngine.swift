import AVFoundation
import Foundation
import Synchronization

enum VideoConversionEngine {
    typealias ProgressHandler = @Sendable (Double) async -> Void

    struct FFmpegIntrospectionCacheState: Sendable {
        var cache: [String: FFmpegIntrospection] = [:]
        var inFlight: [String: InFlightGroupedResult<FFmpegIntrospection>] = [:]
    }

    struct CapabilityCacheState: Sendable {
        var defaultVideoFormats: [String: [VideoFormatOption]] = [:]
        var defaultAudioFormats: [String: [AudioFormatOption]] = [:]
        var videoEncoderOptions: [String: [VideoEncoderOption]] = [:]
        var videoFormatAudioEncoderOptions: [String: [AudioEncoderOption]] = [:]
        var audioFormatEncoderOptions: [String: [AudioEncoderOption]] = [:]
    }

    struct ExportPresetCompatibilityCacheState: Sendable {
        var compatibility = BoundedKeyedCache<[String]>(maxEntries: maxPerFileCacheEntries)
        var compatibilityInFlight: [String: InFlightContinuation<[String]>] = [:]
        var availability = BoundedKeyedCache<Bool>(maxEntries: maxPerFileCacheEntries)
        var availabilityInFlight: [String: InFlightContinuation<Bool>] = [:]
    }

    struct SourceCapabilityCacheState: Sendable {
        var videoCapabilities = BoundedKeyedCache<VideoSourceCapabilities>(maxEntries: maxPerFileCacheEntries)
        var audioCapabilities = BoundedKeyedCache<AudioSourceCapabilities>(maxEntries: maxPerFileCacheEntries)
        var assetTrackProbe = BoundedKeyedCache<AssetTrackProbe>(maxEntries: maxPerFileCacheEntries)
        var videoCapabilitiesInFlight: [String: InFlightContinuation<VideoSourceCapabilities>] = [:]
        var audioCapabilitiesInFlight: [String: InFlightContinuation<AudioSourceCapabilities>] = [:]
        var assetTrackProbeInFlight: [String: InFlightContinuation<AssetTrackProbe>] = [:]
    }

    nonisolated private static let maxPerFileCacheEntries = 512
    nonisolated static let ffmpegIntrospectionCache = Mutex(FFmpegIntrospectionCacheState())
    nonisolated static let capabilityCache = Mutex(CapabilityCacheState())
    nonisolated static let exportPresetCompatibilityCache = Mutex(ExportPresetCompatibilityCacheState())
    nonisolated static let sourceCapabilityCache = Mutex(SourceCapabilityCacheState())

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
        let isDRMProtected: Bool

        nonisolated init(
            isReadable: Bool,
            hasVideoTrack: Bool,
            hasAudioTrack: Bool,
            durationSeconds: Double? = nil,
            isDRMProtected: Bool = false
        ) {
            self.isReadable = isReadable
            self.hasVideoTrack = hasVideoTrack
            self.hasAudioTrack = hasAudioTrack
            self.durationSeconds = durationSeconds
            self.isDRMProtected = isDRMProtected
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
                outputURL.path(percentEncoded: false),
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
