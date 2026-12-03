import AudioToolbox
import AVFoundation
import CoreMedia
import Foundation
import ImageIO
import Synchronization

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
        let videoProResProfile: String?
        let videoBitRateBps: Double?
        let audioCodec: String?
        let audioBitRateBps: Double?
        let audioSampleRateHz: Int?
        let audioChannelCount: Int?
        let audioBitsPerChannel: Int?
        let hasAudioTrack: Bool?
        let audioTrackCount: Int?
        let audioCodecs: [String]?
        let videoIsHDR: Bool?
        let videoIsTenBit: Bool?
        let videoHasAlpha: Bool?
        let audioIsFloatPCM: Bool?
        let attachedPictureBytes: Int64?
        let imageHasAlpha: Bool?
        let imageBitsPerComponent: Int?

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
            videoProResProfile: String? = nil,
            videoBitRateBps: Double? = nil,
            audioCodec: String? = nil,
            audioBitRateBps: Double? = nil,
            audioSampleRateHz: Int? = nil,
            audioChannelCount: Int? = nil,
            audioBitsPerChannel: Int? = nil,
            hasAudioTrack: Bool? = nil,
            audioTrackCount: Int? = nil,
            audioCodecs: [String]? = nil,
            videoIsHDR: Bool? = nil,
            videoIsTenBit: Bool? = nil,
            videoHasAlpha: Bool? = nil,
            audioIsFloatPCM: Bool? = nil,
            attachedPictureBytes: Int64? = nil,
            imageHasAlpha: Bool? = nil,
            imageBitsPerComponent: Int? = nil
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
            self.videoProResProfile = videoProResProfile
            self.videoBitRateBps = videoBitRateBps
            self.audioCodec = audioCodec
            self.audioBitRateBps = audioBitRateBps
            self.audioSampleRateHz = audioSampleRateHz
            self.audioChannelCount = audioChannelCount
            self.audioBitsPerChannel = audioBitsPerChannel
            self.hasAudioTrack = hasAudioTrack
            self.audioTrackCount = audioTrackCount
            self.audioCodecs = audioCodecs
            self.videoIsHDR = videoIsHDR
            self.videoIsTenBit = videoIsTenBit
            self.videoHasAlpha = videoHasAlpha
            self.audioIsFloatPCM = audioIsFloatPCM
            self.attachedPictureBytes = attachedPictureBytes
            self.imageHasAlpha = imageHasAlpha
            self.imageBitsPerComponent = imageBitsPerComponent
        }

        var detailParts: [String] {
            [dimensionsText, durationText].compactMap(\.self)
        }
    }

    private struct CacheState: Sendable {
        var cache = BoundedKeyedCache<SourceMetadata>(maxEntries: 512)
        var inFlight: [String: InFlightContinuation<SourceMetadata>] = [:]
    }

    private static let cacheState = Mutex(CacheState())

    static func fileSizeBytes(for url: URL) -> Int64? {
        SecurityScopedResourceAccess.withAccess(to: url) {
            let path = url.path(percentEncoded: false)
            if let attributes = try? FileManager.default.attributesOfItem(atPath: path),
               let fileSize = attributes[.size] as? NSNumber {
                return fileSize.int64Value
            }
            var mutableURL = url
            mutableURL.removeCachedResourceValue(forKey: .fileSizeKey)
            guard let size = try? mutableURL.resourceValues(forKeys: [.fileSizeKey]).fileSize else {
                return nil
            }
            return Int64(size)
        }
    }

    @concurrent
    static func loadFileSizeBytes(for url: URL) async -> Int64? {
        fileSizeBytes(for: url)
    }

    @concurrent
    static func loadSourceMetadata(for url: URL) async -> SourceMetadata {
        let cacheKey = SecurityScopedResourceAccess.withAccess(to: url) {
            OutputPathUtilities.fileFingerprint(for: url)
        }
        return await InFlightOperationSupport.loadCachedAsyncValue(
            using: cacheState,
            cachedValue: { $0.cache[cacheKey] },
            existingInFlight: { $0.inFlight[cacheKey] },
            storeInFlight: { $0.inFlight[cacheKey] = $1 },
            build: {
                let task = Task.detached(priority: .userInitiated) {
                    await extractMetadata(for: url)
                }
                return await withTaskCancellationHandler {
                    await task.value
                } onCancel: {
                    task.cancel()
                }
            },
            shouldCache: {
                $0.pixelWidth != nil
                    || $0.durationSeconds != nil
                    || $0.videoCodec != nil
                    || $0.audioCodec != nil
            },
            storeCachedValue: { $0.cache[cacheKey] = $1 }
        )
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
                imageFrameCount: imageInfo.frameCount,
                imageHasAlpha: imageInfo.hasAlpha,
                imageBitsPerComponent: imageInfo.bitsPerComponent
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
        var videoProResProfile: String?
        var videoBitRateBps: Double?
        var audioCodec: String?
        var audioBitRateBps: Double?
        var audioSampleRateHz: Int?
        var audioChannelCount: Int?
        var audioBitsPerChannel: Int?
        var hasAudioTrack: Bool?
        var audioTrackCount: Int?
        var audioCodecs: [String]?
        var videoIsHDR: Bool?
        var videoIsTenBit: Bool?
        var videoHasAlpha: Bool?
        var audioIsFloatPCM: Bool?
        var attachedPictureBytes: Int64?

        let loadedTracks: [AVAssetTrack]?
        if let (duration, tracks) = try? await asset.load(.duration, .tracks) {
            let seconds = CMTimeGetSeconds(duration)
            if seconds.isFinite, seconds > 0 {
                durationSeconds = seconds
            }
            durationText = FileRowMetadataFormatter.formatDuration(seconds)
            loadedTracks = tracks
        } else {
            if let duration = try? await asset.load(.duration) {
                let seconds = CMTimeGetSeconds(duration)
                if seconds.isFinite, seconds > 0 {
                    durationSeconds = seconds
                }
                durationText = FileRowMetadataFormatter.formatDuration(seconds)
            }
            loadedTracks = try? await asset.load(.tracks)
        }

        let loadedVideoTracks = loadedTracks?.filter { $0.mediaType == .video }
        if let videoTrack = loadedVideoTracks?.first,
           let (naturalSize, transform, fps, dataRate, formatDescriptions) = try? await videoTrack.load(
               .naturalSize,
               .preferredTransform,
               .nominalFrameRate,
               .estimatedDataRate,
               .formatDescriptions
           ) {
            let transformed = CGRect(origin: .zero, size: naturalSize).applying(transform)
            let rawW = abs(transformed.width)
            let rawH = abs(transformed.height)
            if rawW.isFinite, rawH.isFinite, rawW > 0, rawH > 0, rawW <= 65_536, rawH <= 65_536 {
                let width = Int(rawW.rounded())
                let height = Int(rawH.rounded())
                if width > 0, height > 0 {
                    pixelWidth = width
                    pixelHeight = height
                    dimensionsText = FileRowMetadataFormatter.formatDimensions(width: width, height: height)
                }
            }
            if fps.isFinite, fps > 0 {
                nominalFrameRate = Double(fps)
            }
            if dataRate.isFinite, dataRate > 0 {
                videoBitRateBps = Double(dataRate)
            }
            if let description = formatDescriptions.first {
                let subType = CMFormatDescriptionGetMediaSubType(description)
                videoCodec = videoCodecName(from: subType)
                videoProResProfile = proResProfileName(from: subType)
                let traits = videoFormatTraits(from: description, subType: subType)
                videoIsHDR = traits.isHDR
                videoIsTenBit = traits.isTenBit
                videoHasAlpha = traits.hasAlpha
            }
        }

        if let loadedAudioTracks = loadedTracks?.filter({ $0.mediaType == .audio }) {
            if durationSeconds != nil || !(loadedVideoTracks?.isEmpty ?? true) || !loadedAudioTracks.isEmpty {
                hasAudioTrack = !loadedAudioTracks.isEmpty
                audioTrackCount = loadedAudioTracks.count
            }

            var collectedAudioCodecs: [String] = []
            for (index, audioTrack) in loadedAudioTracks.enumerated() {
                guard let (dataRate, formatDescriptions) = try? await audioTrack.load(
                    .estimatedDataRate,
                    .formatDescriptions
                ) else {
                    continue
                }
                if index == 0, dataRate.isFinite, dataRate > 0 {
                    audioBitRateBps = Double(dataRate)
                }
                if let description = formatDescriptions.first,
                   let asbdPointer = CMAudioFormatDescriptionGetStreamBasicDescription(description) {
                    let asbd = asbdPointer.pointee
                    let codecName = audioCodecName(from: asbd)
                    if let codecName {
                        collectedAudioCodecs.append(codecName)
                    }
                    if index == 0 {
                        audioCodec = codecName
                        if asbd.mSampleRate.isFinite, asbd.mSampleRate > 0, asbd.mSampleRate <= 1_000_000 {
                            audioSampleRateHz = Int(asbd.mSampleRate.rounded())
                        }
                        if asbd.mChannelsPerFrame > 0 {
                            audioChannelCount = Int(asbd.mChannelsPerFrame)
                        }
                        if asbd.mBitsPerChannel > 0 {
                            audioBitsPerChannel = Int(asbd.mBitsPerChannel)
                        } else if asbd.mFormatID == kAudioFormatAppleLossless || asbd.mFormatID == kAudioFormatFLAC {
                            switch asbd.mFormatFlags {
                            case kAppleLosslessFormatFlag_16BitSourceData:
                                audioBitsPerChannel = 16
                            case kAppleLosslessFormatFlag_20BitSourceData, kAppleLosslessFormatFlag_24BitSourceData:
                                audioBitsPerChannel = 24
                            case kAppleLosslessFormatFlag_32BitSourceData:
                                audioBitsPerChannel = 32
                            default:
                                break
                            }
                        }
                        if asbd.mFormatID == kAudioFormatLinearPCM {
                            audioIsFloatPCM = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
                        }
                    }
                }
            }
            if !collectedAudioCodecs.isEmpty {
                audioCodecs = collectedAudioCodecs
            }
        }

        // For audio-only assets, measure embedded artwork size so muxers that preserve or drop cover art reflect it accurately.
        if !Task.isCancelled,
           (loadedVideoTracks?.isEmpty ?? true),
           hasAudioTrack == true,
           let commonMetadata = try? await asset.load(.commonMetadata) {
            var artworkTotal: Int64 = 0
            for item in commonMetadata where item.commonKey == .commonKeyArtwork {
                if Task.isCancelled { break }
                if let data = try? await item.load(.dataValue), !data.isEmpty {
                    artworkTotal += Int64(data.count)
                }
            }
            if artworkTotal > 0 {
                attachedPictureBytes = artworkTotal
            }
        }

        // Lightweight binary header fallback for containers AVFoundation cannot probe (MKV, WebM, OGG, Opus, FLAC).
        if !Task.isCancelled, durationSeconds == nil || (videoCodec == nil && audioCodec == nil) {
            if let probed = LightweightContainerHeaderProbe.probe(url: url, fileSizeBytes: sizeBytes) {
                if durationSeconds == nil, let secs = probed.durationSeconds, secs.isFinite, secs > 0 {
                    durationSeconds = secs
                    durationText = FileRowMetadataFormatter.formatDuration(secs)
                }
                if pixelWidth == nil, let w = probed.pixelWidth, let h = probed.pixelHeight, w > 0, h > 0 {
                    pixelWidth = w
                    pixelHeight = h
                    dimensionsText = FileRowMetadataFormatter.formatDimensions(width: w, height: h)
                }
                if nominalFrameRate == nil {
                    nominalFrameRate = probed.nominalFrameRate
                }
                if videoCodec == nil {
                    videoCodec = probed.videoCodec
                }
                if audioCodec == nil {
                    audioCodec = probed.audioCodec
                }
                if audioBitRateBps == nil {
                    audioBitRateBps = probed.audioBitRateBps
                }
                if audioSampleRateHz == nil {
                    audioSampleRateHz = probed.audioSampleRateHz
                }
                if audioChannelCount == nil {
                    audioChannelCount = probed.audioChannelCount
                }
                if audioBitsPerChannel == nil {
                    audioBitsPerChannel = probed.audioBitsPerChannel
                }
                if hasAudioTrack == nil {
                    hasAudioTrack = probed.hasAudioTrack
                }
                if audioTrackCount == nil {
                    audioTrackCount = probed.audioTrackCount
                }
                if audioCodecs == nil {
                    audioCodecs = probed.audioCodecs
                }
                if videoIsHDR == nil {
                    videoIsHDR = probed.videoIsHDR
                }
                if videoIsTenBit == nil {
                    videoIsTenBit = probed.videoIsTenBit
                }
                if videoHasAlpha == nil {
                    videoHasAlpha = probed.videoHasAlpha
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
            videoProResProfile: videoProResProfile,
            videoBitRateBps: videoBitRateBps,
            audioCodec: audioCodec,
            audioBitRateBps: audioBitRateBps,
            audioSampleRateHz: audioSampleRateHz,
            audioChannelCount: audioChannelCount,
            audioBitsPerChannel: audioBitsPerChannel,
            hasAudioTrack: hasAudioTrack,
            audioTrackCount: audioTrackCount,
            audioCodecs: audioCodecs,
            videoIsHDR: videoIsHDR,
            videoIsTenBit: videoIsTenBit,
            videoHasAlpha: videoHasAlpha,
            audioIsFloatPCM: audioIsFloatPCM,
            attachedPictureBytes: attachedPictureBytes
        )
    }

    private static func videoFormatTraits(
        from description: CMFormatDescription,
        subType: FourCharCode
    ) -> (isHDR: Bool, isTenBit: Bool, hasAlpha: Bool) {
        let transferFunction = CMFormatDescriptionGetExtension(
            description,
            extensionKey: kCMFormatDescriptionExtension_TransferFunction
        ) as? String
        let isHDR: Bool = {
            guard let transferFunction else { return false }
            return transferFunction == (kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String)
                || transferFunction == (kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String)
                || transferFunction == (kCMFormatDescriptionTransferFunction_SMPTE_ST_428_1 as String)
        }()

        let bitsPerComponent = (CMFormatDescriptionGetExtension(
            description,
            extensionKey: kCMFormatDescriptionExtension_BitsPerComponent
        ) as? NSNumber)?.intValue
        let depth = (CMFormatDescriptionGetExtension(
            description,
            extensionKey: kCMFormatDescriptionExtension_Depth
        ) as? NSNumber)?.intValue

        let isProRes = proResProfileName(from: subType) != nil
        let isTenBit = isHDR
            || isProRes
            || (bitsPerComponent ?? 0) >= 10
            || (depth ?? 0) >= 30

        let hasAlpha = subType == kCMVideoCodecType_HEVCWithAlpha
            || subType == kCMVideoCodecType_AppleProRes4444
            || subType == kCMVideoCodecType_AppleProRes4444XQ
            || depth == 32

        return (isHDR, isTenBit, hasAlpha)
    }

    private static func proResProfileName(from subType: FourCharCode) -> String? {
        switch subType {
        case kCMVideoCodecType_AppleProRes422Proxy:
            return "proxy"
        case kCMVideoCodecType_AppleProRes422LT:
            return "lt"
        case kCMVideoCodecType_AppleProRes422:
            return "standard"
        case kCMVideoCodecType_AppleProRes422HQ:
            return "hq"
        case kCMVideoCodecType_AppleProRes4444:
            return "4444"
        case kCMVideoCodecType_AppleProRes4444XQ:
            return "4444xq"
        default:
            return nil
        }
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
        case 0x56503830: // 'VP80'
            return "vp8"
        case kCMVideoCodecType_MPEG4Video:
            return "mpeg4"
        case kCMVideoCodecType_MPEG2Video:
            return "mpeg2video"
        case kCMVideoCodecType_H263:
            return "h263"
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

    private static func audioCodecName(from asbd: AudioStreamBasicDescription) -> String? {
        switch asbd.mFormatID {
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
        case kAudioFormatAMR:
            return "amr_nb"
        case kAudioFormatAMR_WB:
            return "amr_wb"
        case kAudioFormatLinearPCM:
            let bits = Int(asbd.mBitsPerChannel)
            let isBigEndian = (asbd.mFormatFlags & kAudioFormatFlagIsBigEndian) != 0
            let isFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
            let endian = isBigEndian ? "be" : "le"
            if isFloat {
                return bits >= 64 ? "pcm_f64\(endian)" : "pcm_f32\(endian)"
            }
            if bits >= 32 {
                return "pcm_s32\(endian)"
            }
            if bits >= 24 {
                return "pcm_s24\(endian)"
            }
            return "pcm_s16\(endian)"
        default:
            return nil
        }
    }

    private static func extractImageInfo(
        for url: URL
    ) -> (width: Int, height: Int, frameCount: Int, hasAlpha: Bool?, bitsPerComponent: Int?)? {
        let options: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options as CFDictionary) as? [CFString: Any],
              let pixelWidth = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let pixelHeight = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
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
        let hasAlpha = properties[kCGImagePropertyHasAlpha] as? Bool
        let bitsPerComponent = (properties[kCGImagePropertyDepth] as? NSNumber)?.intValue
        return (width, height, frameCount, hasAlpha, bitsPerComponent)
    }
}
