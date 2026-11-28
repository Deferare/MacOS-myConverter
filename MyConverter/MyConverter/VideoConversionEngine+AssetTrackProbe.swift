import AVFoundation
import Foundation

extension VideoConversionEngine {
    @concurrent static func assetTrackProbe(for inputURL: URL) async -> AssetTrackProbe {
        let cacheKey = assetTrackProbeCacheKey(for: inputURL)
        return await InFlightOperationSupport.loadCachedAsyncValue(
            cacheKey: cacheKey,
            on: sourceCapabilityCacheQueue,
            cachedValue: { assetTrackProbeCache[cacheKey] },
            existingInFlight: { assetTrackProbeInFlight[cacheKey] },
            storeInFlight: { assetTrackProbeInFlight[cacheKey] = $0 },
            build: {
                await loadAssetTrackProbe(for: inputURL)
            },
            shouldCache: { $0.isReadable },
            storeCachedValue: {
                storeBoundedCacheValue($0, forKey: cacheKey, in: &assetTrackProbeCache)
            }
        )
    }

    nonisolated private static func assetTrackProbeCacheKey(for inputURL: URL) -> String {
        OutputPathUtilities.fileFingerprint(for: inputURL)
    }

    nonisolated private static func loadAssetTrackProbe(for inputURL: URL) async -> AssetTrackProbe {
        let asset = AVURLAsset(url: inputURL)

        do {
            let (durationSeconds, tracks) = try await loadPlayableAssetSummary(asset)
            let hasVideoTrack = tracks.contains { $0.mediaType == .video }
            let hasAudioTrack = tracks.contains { $0.mediaType == .audio }
            return AssetTrackProbe(
                isReadable: true,
                hasVideoTrack: hasVideoTrack,
                hasAudioTrack: hasAudioTrack,
                durationSeconds: durationSeconds
            )
        } catch {
            return AssetTrackProbe(
                isReadable: false,
                hasVideoTrack: false,
                hasAudioTrack: false,
                durationSeconds: nil
            )
        }
    }
}
