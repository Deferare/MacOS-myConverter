import AudioToolbox
import AVFoundation
import CoreMedia
import Foundation
import ImageIO
import Synchronization

nonisolated enum FileRowMetadataFormatter {
    static func formatByteCount(_ byteCount: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, byteCount), countStyle: .file)
    }

    static func formatSizeComparison(
        sourceBytes: Int64?,
        outputBytes: Int64?
    ) -> String? {
        guard let sourceBytes, sourceBytes >= 0 else {
            return outputBytes.map(formatByteCount)
        }

        let sourceText = formatByteCount(sourceBytes)
        guard let outputBytes, outputBytes >= 0 else {
            return sourceText
        }

        let outputText = formatByteCount(outputBytes)
        return "\(sourceText) → \(outputText)"
    }

    static func formatEstimatedSizeComparison(
        sourceBytes: Int64?,
        estimatedOutputBytes: Int64?
    ) -> String? {
        guard let sourceBytes, sourceBytes >= 0 else {
            return estimatedOutputBytes.flatMap { $0 > 0 ? "~\(formatByteCount($0))" : nil }
        }

        let sourceText = formatByteCount(sourceBytes)
        guard let estimatedOutputBytes, estimatedOutputBytes > 0 else {
            return sourceText
        }

        return "\(sourceText) → ~\(formatByteCount(estimatedOutputBytes))"
    }

    static func formatDuration(_ seconds: Double) -> String? {
        guard seconds.isFinite, seconds >= 0.5 else { return nil }
        let totalSeconds = Int(seconds.rounded())
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let secs = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }

    static func formatDimensions(width: Int, height: Int) -> String? {
        guard width > 0, height > 0 else { return nil }
        return "\(width)×\(height)"
    }
}

nonisolated enum FileRowMetadataLoader {
    struct SourceMetadata: Equatable, Sendable {
        let sizeBytes: Int64?
        let dimensionsText: String?
        let durationText: String?
        let pixelWidth: Int?
        let pixelHeight: Int?
        let durationSeconds: Double?
        let nominalFrameRate: Double?
        let imageFrameCount: Int?
        let videoCodec: String?
        let videoBitRateBps: Double?
        let audioCodec: String?
        let audioBitRateBps: Double?
        let audioSampleRateHz: Int?
        let audioChannelCount: Int?
        let audioBitsPerChannel: Int?

        init(
            sizeBytes: Int64?,
            dimensionsText: String?,
            durationText: String?,
            pixelWidth: Int? = nil,
            pixelHeight: Int? = nil,
            durationSeconds: Double? = nil,
            nominalFrameRate: Double? = nil,
            imageFrameCount: Int? = nil,
            videoCodec: String? = nil,
            videoBitRateBps: Double? = nil,
            audioCodec: String? = nil,
            audioBitRateBps: Double? = nil,
            audioSampleRateHz: Int? = nil,
            audioChannelCount: Int? = nil,
            audioBitsPerChannel: Int? = nil
        ) {
            self.sizeBytes = sizeBytes
            self.dimensionsText = dimensionsText
            self.durationText = durationText
            self.pixelWidth = pixelWidth
            self.pixelHeight = pixelHeight
            self.durationSeconds = durationSeconds
            self.nominalFrameRate = nominalFrameRate
            self.imageFrameCount = imageFrameCount
            self.videoCodec = videoCodec
            self.videoBitRateBps = videoBitRateBps
            self.audioCodec = audioCodec
            self.audioBitRateBps = audioBitRateBps
            self.audioSampleRateHz = audioSampleRateHz
            self.audioChannelCount = audioChannelCount
            self.audioBitsPerChannel = audioBitsPerChannel
        }

        var detailParts: [String] {
            [dimensionsText, durationText].compactMap { $0 }
        }
    }

    private static let cache = Mutex(BoundedKeyedCache<SourceMetadata>(maxEntries: 512))

    static func fileSizeBytes(for url: URL) -> Int64? {
        SecurityScopedResourceAccess.withAccess(to: url) {
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else {
                return nil
            }
            return Int64(size)
        }
    }

    static func loadSourceMetadata(for url: URL) async -> SourceMetadata {
        let cacheKey = SecurityScopedResourceAccess.withAccess(to: url) {
            OutputPathUtilities.fileFingerprint(for: url)
        }
        if let cached = cache.withLock({ $0[cacheKey] }) {
            return cached
        }

        let metadata = await Task.detached(priority: .utility) {
            await extractMetadata(for: url)
        }.value

        cache.withLock { $0[cacheKey] = metadata }
        return metadata
    }

    private static func extractMetadata(for url: URL) async -> SourceMetadata {
        let didStartAccess = url.startAccessingSecurityScopedResource()
        defer {
            if didStartAccess {
                url.stopAccessingSecurityScopedResource()
            }
        }

        let sizeBytes: Int64? = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)

        if let imageInfo = extractImageInfo(for: url) {
            return SourceMetadata(
                sizeBytes: sizeBytes,
                dimensionsText: FileRowMetadataFormatter.formatDimensions(
                    width: imageInfo.width,
                    height: imageInfo.height
                ),
                durationText: nil,
                pixelWidth: imageInfo.width,
                pixelHeight: imageInfo.height,
                durationSeconds: nil,
                nominalFrameRate: nil,
                imageFrameCount: imageInfo.frameCount
            )
        }

        let asset = AVURLAsset(url: url)
        var dimensionsText: String?
        var durationText: String?
        var pixelWidth: Int?
        var pixelHeight: Int?
        var durationSeconds: Double?
        var nominalFrameRate: Double?
        var videoCodec: String?
        var videoBitRateBps: Double?
        var audioCodec: String?
        var audioBitRateBps: Double?
        var audioSampleRateHz: Int?
        var audioChannelCount: Int?
        var audioBitsPerChannel: Int?

        if let duration = try? await asset.load(.duration) {
            let seconds = CMTimeGetSeconds(duration)
            if seconds.isFinite, seconds > 0 {
                durationSeconds = seconds
            }
            durationText = FileRowMetadataFormatter.formatDuration(seconds)
        }

        if let videoTrack = try? await asset.loadTracks(withMediaType: .video).first,
           let (naturalSize, transform, fps, dataRate, formatDescriptions) = try? await videoTrack.load(
               .naturalSize,
               .preferredTransform,
               .nominalFrameRate,
               .estimatedDataRate,
               .formatDescriptions
           ) {
            let transformed = CGRect(origin: .zero, size: naturalSize).applying(transform)
            let width = Int(abs(transformed.width).rounded())
            let height = Int(abs(transformed.height).rounded())
            if width > 0, height > 0 {
                pixelWidth = width
                pixelHeight = height
                dimensionsText = FileRowMetadataFormatter.formatDimensions(width: width, height: height)
            }
            if fps.isFinite, fps > 0 {
                nominalFrameRate = Double(fps)
            }
            if dataRate.isFinite, dataRate > 0 {
                videoBitRateBps = Double(dataRate)
            }
            if let description = formatDescriptions.first {
                videoCodec = videoCodecName(from: CMFormatDescriptionGetMediaSubType(description))
            }
        }

        if let audioTrack = try? await asset.loadTracks(withMediaType: .audio).first,
           let (dataRate, formatDescriptions) = try? await audioTrack.load(
               .estimatedDataRate,
               .formatDescriptions
           ) {
            if dataRate.isFinite, dataRate > 0 {
                audioBitRateBps = Double(dataRate)
            }
            if let description = formatDescriptions.first,
               let asbdPointer = CMAudioFormatDescriptionGetStreamBasicDescription(description) {
                let asbd = asbdPointer.pointee
                audioCodec = audioCodecName(from: asbd.mFormatID, bitsPerChannel: Int(asbd.mBitsPerChannel))
                if asbd.mSampleRate.isFinite, asbd.mSampleRate > 0 {
                    audioSampleRateHz = Int(asbd.mSampleRate.rounded())
                }
                if asbd.mChannelsPerFrame > 0 {
                    audioChannelCount = Int(asbd.mChannelsPerFrame)
                }
                if asbd.mBitsPerChannel > 0 {
                    audioBitsPerChannel = Int(asbd.mBitsPerChannel)
                }
            }
        }

        return SourceMetadata(
            sizeBytes: sizeBytes,
            dimensionsText: dimensionsText,
            durationText: durationText,
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight,
            durationSeconds: durationSeconds,
            nominalFrameRate: nominalFrameRate,
            imageFrameCount: nil,
            videoCodec: videoCodec,
            videoBitRateBps: videoBitRateBps,
            audioCodec: audioCodec,
            audioBitRateBps: audioBitRateBps,
            audioSampleRateHz: audioSampleRateHz,
            audioChannelCount: audioChannelCount,
            audioBitsPerChannel: audioBitsPerChannel
        )
    }

    private static func videoCodecName(from subType: FourCharCode) -> String? {
        switch subType {
        case kCMVideoCodecType_H264:
            return "h264"
        case kCMVideoCodecType_HEVC, kCMVideoCodecType_HEVCWithAlpha:
            return "hevc"
        case kCMVideoCodecType_AV1:
            return "av1"
        case kCMVideoCodecType_VP9:
            return "vp9"
        case kCMVideoCodecType_MPEG4Video:
            return "mpeg4"
        case kCMVideoCodecType_MPEG2Video:
            return "mpeg2video"
        case kCMVideoCodecType_AppleProRes422,
             kCMVideoCodecType_AppleProRes422HQ,
             kCMVideoCodecType_AppleProRes422LT,
             kCMVideoCodecType_AppleProRes422Proxy,
             kCMVideoCodecType_AppleProRes4444,
             kCMVideoCodecType_AppleProRes4444XQ:
            return "prores"
        case kCMVideoCodecType_JPEG, kCMVideoCodecType_JPEG_OpenDML:
            return "mjpeg"
        default:
            return nil
        }
    }

    private static func audioCodecName(from formatID: AudioFormatID, bitsPerChannel: Int) -> String? {
        switch formatID {
        case kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2, kAudioFormatMPEG4AAC_LD:
            return "aac"
        case kAudioFormatAppleLossless:
            return "alac"
        case kAudioFormatFLAC:
            return "flac"
        case kAudioFormatMPEGLayer3:
            return "mp3"
        case kAudioFormatOpus:
            return "opus"
        case kAudioFormatAC3:
            return "ac3"
        case kAudioFormatEnhancedAC3:
            return "eac3"
        case kAudioFormatLinearPCM:
            return bitsPerChannel >= 24 ? "pcm_s24le" : "pcm_s16le"
        default:
            return nil
        }
    }

    private static func extractImageInfo(
        for url: URL
    ) -> (width: Int, height: Int, frameCount: Int)? {
        let options: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options as CFDictionary) as? [CFString: Any],
              let pixelWidth = properties[kCGImagePropertyPixelWidth] as? Int,
              let pixelHeight = properties[kCGImagePropertyPixelHeight] as? Int,
              pixelWidth > 0,
              pixelHeight > 0 else {
            return nil
        }

        let orientation: UInt32
        if let orientationNumber = properties[kCGImagePropertyOrientation] as? NSNumber {
            orientation = orientationNumber.uint32Value
        } else if let tiffProperties = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any],
                  let orientationNumber = tiffProperties[kCGImagePropertyTIFFOrientation] as? NSNumber {
            orientation = orientationNumber.uint32Value
        } else {
            orientation = 1
        }
        let swapsDimensions = orientation >= 5 && orientation <= 8
        let width = swapsDimensions ? pixelHeight : pixelWidth
        let height = swapsDimensions ? pixelWidth : pixelHeight
        let frameCount = max(1, CGImageSourceGetCount(source))
        return (width, height, frameCount)
    }
}
