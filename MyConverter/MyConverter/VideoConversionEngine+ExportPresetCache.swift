import AVFoundation
import Foundation

extension VideoConversionEngine {
    @concurrent static func compatibleExportPresets(
        for asset: AVURLAsset,
        preferredPresets: [String],
        outputFileType: AVFileType
    ) async -> [String] {
        let cacheKey = exportPresetCompatibilityCacheKey(
            for: asset.url,
            preferredPresets: preferredPresets,
            outputFileType: outputFileType
        )
        return await InFlightOperationSupport.loadCachedAsyncValue(
            cacheKey: cacheKey,
            on: exportPresetCompatibilityCacheQueue,
            cachedValue: { exportPresetCompatibilityCache[cacheKey] },
            existingInFlight: { exportPresetCompatibilityInFlight[cacheKey] },
            storeInFlight: { exportPresetCompatibilityInFlight[cacheKey] = $0 },
            build: {
                await withTaskGroup(
                    of: (Int, String)?.self,
                    returning: [String].self
                ) { group in
                    for (index, preset) in preferredPresets.enumerated() {
                        group.addTask {
                            guard !Task.isCancelled else { return nil }
                            let isCompatible = await AVAssetExportSession.compatibility(
                                ofExportPreset: preset,
                                with: asset,
                                outputFileType: outputFileType
                            )
                            guard !Task.isCancelled, isCompatible else { return nil }
                            return (index, preset)
                        }
                    }

                    var compatible: [(Int, String)] = []
                    for await result in group {
                        guard let result else { continue }
                        compatible.append(result)
                    }

                    return compatible
                        .sorted { $0.0 < $1.0 }
                        .map(\.1)
                }
            },
            storeCachedValue: { presets in
                storeBoundedCacheValue(presets, forKey: cacheKey, in: &exportPresetCompatibilityCache)
                storeBoundedCacheValue(!presets.isEmpty, forKey: cacheKey, in: &exportPresetAvailabilityCache)
            }
        )
    }

    @concurrent static func hasCompatibleExportPreset(
        for asset: AVURLAsset,
        preferredPresets: [String],
        outputFileType: AVFileType
    ) async -> Bool {
        let cacheKey = exportPresetCompatibilityCacheKey(
            for: asset.url,
            preferredPresets: preferredPresets,
            outputFileType: outputFileType
        )

        return await InFlightOperationSupport.loadCachedAsyncValue(
            cacheKey: cacheKey,
            on: exportPresetCompatibilityCacheQueue,
            cachedValue: {
                if let cachedAvailability = exportPresetAvailabilityCache[cacheKey] {
                    return cachedAvailability
                }
                if let cachedPresets = exportPresetCompatibilityCache[cacheKey] {
                    return !cachedPresets.isEmpty
                }
                return nil
            },
            existingInFlight: { exportPresetAvailabilityInFlight[cacheKey] },
            storeInFlight: { exportPresetAvailabilityInFlight[cacheKey] = $0 },
            build: {
                for preset in preferredPresets {
                    guard !Task.isCancelled else { return false }
                    let isCompatible = await AVAssetExportSession.compatibility(
                        ofExportPreset: preset,
                        with: asset,
                        outputFileType: outputFileType
                    )
                    if isCompatible {
                        return true
                    }
                }
                return false
            },
            storeCachedValue: { isCompatible in
                storeBoundedCacheValue(isCompatible, forKey: cacheKey, in: &exportPresetAvailabilityCache)
            }
        )
    }

    nonisolated static func exportPresetCompatibilityCacheKey(
        for inputURL: URL,
        preferredPresets: [String] = VideoConversionEngine.preferredExportPresets,
        outputFileType: AVFileType
    ) -> String {
        let presetKey = preferredPresets.joined(separator: ",")
        return "\(OutputPathUtilities.fileFingerprint(for: inputURL))|\(outputFileType.rawValue)|\(presetKey)"
    }
}
