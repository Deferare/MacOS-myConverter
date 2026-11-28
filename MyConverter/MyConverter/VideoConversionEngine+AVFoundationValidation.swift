import AVFoundation
import Foundation

extension VideoConversionEngine {
    nonisolated static func supportedOutputFormatsWithAVFoundation(for asset: AVURLAsset) async -> [VideoFormatOption] {
        await withTaskGroup(
            of: (Int, VideoFormatOption)?.self,
            returning: [VideoFormatOption].self
        ) { group in
            for (index, format) in VideoFormatOption.avFoundationDefaultFormats.enumerated() {
                guard let fileType = format.avFileType else { continue }
                group.addTask {
                    let isSupported = await hasCompatibleExportPreset(
                        for: asset,
                        preferredPresets: preferredExportPresets,
                        outputFileType: fileType
                    )
                    guard isSupported else { return nil }
                    return (index, format)
                }
            }

            var supported: [(Int, VideoFormatOption)] = []
            for await result in group {
                guard let result else { continue }
                supported.append(result)
            }

            return supported
                .sorted { $0.0 < $1.0 }
                .map(\.1)
        }
    }

    nonisolated static func ensureAssetReadable(_ asset: AVURLAsset) async throws {
        let (_, tracks) = try await loadPlayableAssetSummary(asset)
        let hasMediaTrack = tracks.contains { $0.mediaType == .video || $0.mediaType == .audio }
        if !hasMediaTrack {
            throw ConversionError.noTracksFound
        }
    }

    nonisolated static func loadPlayableAssetSummary(
        _ asset: AVURLAsset
    ) async throws -> (durationSeconds: Double?, tracks: [AVAssetTrack]) {
        let (isPlayable, duration, tracks) = try await asset.load(.isPlayable, .duration, .tracks)
        guard isPlayable else {
            throw ConversionError.unreadableAsset
        }
        let seconds = CMTimeGetSeconds(duration)
        let validDuration = (seconds.isFinite && seconds > 0) ? seconds : nil
        return (validDuration, tracks)
    }

    nonisolated static func validatePlayableAsset(_ asset: AVURLAsset) async throws {
        _ = try await loadPlayableAssetSummary(asset)
    }
}
